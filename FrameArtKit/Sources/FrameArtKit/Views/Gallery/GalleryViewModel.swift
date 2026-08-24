import Foundation
import FrameArtCore
import SwiftUI

// MARK: - Gallery View Model

/// Manages artwork catalog loading and automatic rotation for the gallery display.
///
/// `GalleryViewModel` is the presentation-layer coordinator for ``GalleryView``.
/// It applies the resolved art catalog, populates the display queue in
/// ``FrameArtState``, and maintains a structured-concurrency timer that advances to the
/// next artwork at the configured ``RotationInterval``.
///
/// ## Lifecycle
/// - Call ``applyCatalog(_:appState:)`` when resolved artwork metadata is available.
/// - Call ``startRotation(appState:)`` to begin the automatic timer.
/// - Call ``stopRotation()`` when the gallery disappears.
///
/// ## Concurrency
/// All public API is `@MainActor`-isolated. The rotation timer runs as a
/// cooperative `Task` that is cancelled on stop.
@Observable
@MainActor
final class GalleryViewModel {

    // MARK: Private State

    /// The active rotation task, if any.
    private var rotationTask: Task<Void, Never>?

    /// The active prefetch task, if any.
    private var prefetchTask: Task<Void, Never>?

    /// Number of images to prefetch ahead of the current position.
    private let lookaheadCount = 3

    /// All artworks from the catalog, unfiltered. Used for re-filtering when
    /// the disabled set changes.
    private var allArtworks: [Artwork] = []

    /// Whether the catalog has been loaded at least once.
    private(set) var catalogLoaded = false

    /// Any error encountered during catalog loading.
    private(set) var loadError: String?

    // MARK: - Catalog Loading

    /// Applies resolved artwork metadata and populates the display queue.
    ///
    /// - Parameters:
    ///   - artworks: Resolved artwork metadata from ``ArtworkCatalogStore``.
    ///   - appState: Root app state to populate.
    func applyCatalog(_ artworks: [Artwork], appState: FrameArtState) {
        allArtworks = artworks
        let currentID = appState.currentArtwork?.id

        var enabled = artworks.filter { !appState.disabledArtworkIDs.contains($0.id) }
        if appState.centerZoomEnabled {
            enabled = enabled.filter { $0.fillVisibleFraction >= 0.85 }
        }

        appState.displayQueue = Self.orderedForDisplay(enabled)

        if let currentID,
           let index = appState.displayQueue.firstIndex(where: { $0.id == currentID }) {
            appState.currentIndex = index
            appState.currentArtwork = appState.displayQueue[index]
        } else if let first = appState.displayQueue.first {
            appState.currentIndex = 0
            appState.currentArtwork = first
        } else {
            appState.currentIndex = 0
            appState.currentArtwork = nil
        }

        catalogLoaded = true
        loadError = nil

        // A Top Shelf tap that arrived before the catalog was ready outranks the
        // queue's own choice of opening artwork, so resolve it before prefetching
        // — otherwise the lookahead would warm images around the wrong position.
        resolvePendingDeepLink(appState: appState)

        prefetchUpcoming(appState: appState)
    }

    // MARK: - Deep Linking

    /// Applies a pending Top Shelf deep link when the requested artwork is known.
    ///
    /// Resolution happens in two tiers:
    ///
    /// 1. **In the display queue** — the normal case. The queue index is updated so
    ///    rotation, prefetching, and left/right navigation all continue from the
    ///    artwork the user picked.
    /// 2. **In the catalog but filtered out** — the user hid the piece in Manage
    ///    Gallery, or Center Zoom excluded it for cropping too aggressively. The
    ///    Top Shelf extension has no visibility into those preferences, so its
    ///    panels can advertise artwork the rotation skips. Clicking one is an
    ///    explicit request, so it is honoured as a one-off display without
    ///    silently re-enabling the piece for the rotation.
    ///
    /// When neither tier matches, the catalog simply has not loaded yet. The
    /// request is deliberately left pending so ``applyCatalog(_:appState:)`` can
    /// retry once metadata arrives.
    ///
    /// - Parameter appState: The root app state holding the pending request.
    /// - Returns: `true` when a pending request was resolved and cleared.
    @discardableResult
    func resolvePendingDeepLink(appState: FrameArtState) -> Bool {
        guard let artworkID = appState.pendingDeepLinkArtworkID else { return false }

        if let index = appState.displayQueue.firstIndex(where: { $0.id == artworkID }) {
            appState.currentIndex = index
            appState.currentArtwork = appState.displayQueue[index]
            appState.pendingDeepLinkArtworkID = nil
            prefetchUpcoming(appState: appState)
            return true
        }

        if let artwork = allArtworks.first(where: { $0.id == artworkID }) {
            appState.currentArtwork = artwork
            appState.pendingDeepLinkArtworkID = nil
            return true
        }

        return false
    }

    // MARK: - Queue Ordering

    /// Shuffles the queue without privileging any artwork.
    ///
    /// - Parameter artworks: The filtered set of artworks eligible for display.
    /// - Returns: A uniformly shuffled queue.
    nonisolated static func orderedForDisplay(_ artworks: [Artwork]) -> [Artwork] {
        artworks.shuffled()
    }

    // MARK: - Rotation Timer

    /// Starts the automatic artwork rotation timer.
    ///
    /// Each tick advances the display queue by calling ``FrameArtState/advanceToNextArtwork()``.
    /// The interval is read from ``FrameArtState/rotationInterval`` at each iteration so
    /// changes take effect without restarting.
    ///
    /// Calling this method cancels any previously running rotation task.
    ///
    /// - Parameter appState: The root app state used for interval and advancement.
    func startRotation(appState: FrameArtState) {
        stopRotation()

        rotationTask = Task { [weak appState] in
            while !Task.isCancelled {
                guard let appState else { break }
                let seconds = appState.rotationInterval.rawValue
                try? await Task.sleep(for: .seconds(seconds))

                guard !Task.isCancelled else { break }

                if !appState.isEcoMode {
                    appState.advanceToNextArtwork()
                    prefetchUpcoming(appState: appState)
                }
            }
        }
    }

    /// Prefetches the next few images in the display queue.
    ///
    /// Called after each artwork advance to ensure upcoming images are
    /// cached and ready for seamless transitions. Cancels any previously
    /// running prefetch to avoid unnecessary network and disk churn.
    ///
    /// - Parameter appState: The root app state containing the display queue.
    func prefetchUpcoming(appState: FrameArtState) {
        let queue = appState.displayQueue
        guard !queue.isEmpty else { return }

        let currentIdx = appState.currentIndex
        let count = min(lookaheadCount, queue.count - 1)
        guard count > 0 else { return }
        var upcoming: [Artwork] = []

        for offset in 1...count {
            let idx = (currentIdx + offset) % queue.count
            upcoming.append(queue[idx])
        }

        prefetchTask?.cancel()
        prefetchTask = Task {
            await ImageCache.shared.prefetch(upcoming)
        }
    }

    /// Stops the automatic artwork rotation timer.
    ///
    /// Safe to call even if no rotation is active.
    func stopRotation() {
        rotationTask?.cancel()
        rotationTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    // MARK: - Queue Filtering

    /// Re-filters the display queue based on the current disabled set.
    ///
    /// Removes any artwork whose ID is in
    /// ``FrameArtState/disabledArtworkIDs`` from the display queue. Preserves
    /// the existing shuffle order. If the current artwork was disabled,
    /// advances to the next available artwork.
    ///
    /// - Parameter appState: The root app state to update.
    func refilterQueue(appState: FrameArtState) {
        let disabled = appState.disabledArtworkIDs
        var filtered = allArtworks.filter { !disabled.contains($0.id) }
        if appState.centerZoomEnabled {
            filtered = filtered.filter { $0.fillVisibleFraction >= 0.85 }
        }

        // Preserve current artwork if still enabled
        let currentArtwork = appState.currentArtwork

        appState.displayQueue = Self.orderedForDisplay(filtered)

        let currentPassesZoom = !appState.centerZoomEnabled || (currentArtwork?.fillVisibleFraction ?? 0) >= 0.85
        if let current = currentArtwork, !disabled.contains(current.id),
           currentPassesZoom,
           let newIndex = appState.displayQueue.firstIndex(where: { $0.id == current.id }) {
            appState.currentIndex = newIndex
            appState.currentArtwork = appState.displayQueue[newIndex]
        } else if let first = appState.displayQueue.first {
            appState.currentIndex = 0
            appState.currentArtwork = first
        } else {
            appState.currentArtwork = nil
            appState.currentIndex = 0
        }
    }
}
