import SwiftUI
import UIKit

// MARK: - Displayed Artwork

/// An artwork paired with the bitmap currently being drawn for it.
///
/// Binding the two into one value is the point: SwiftUI applies a single
/// `@State` mutation atomically, so the view can never observe a new artwork
/// alongside the previous artwork's image. That pairing is what removes the
/// visible jump when the displayed piece changes.
private struct DisplayedArtwork: Equatable {

    /// The artwork being shown.
    let artwork: Artwork

    /// The decoded, ambient-adjusted bitmap for ``artwork``.
    let image: UIImage
}

// MARK: - Gallery Placeholder State

/// User-facing state for the fullscreen placeholder shown when no artwork bitmap is ready.
///
/// The gallery can temporarily lack a paintable image for several very different
/// reasons: first-load preparation, a fatal catalog failure, user filtering that
/// leaves nothing eligible, or an unexpectedly empty catalog. Keeping those
/// states explicit prevents release builds from falling back to developer
/// diagnostics or misleading loading copy.
private enum GalleryPlaceholderState {

    /// The catalog or an artwork image is still being prepared.
    case loading

    /// The catalog could not be downloaded or restored before any artwork could be shown.
    case loadFailure

    /// The user has hidden every currently eligible artwork.
    case allArtworkHidden

    /// Center Zoom alone filtered out every artwork.
    case centerZoomFiltered

    /// A mix of hidden artwork and Center Zoom filtering left nothing eligible.
    case filteredOut

    /// The catalog finished loading but did not contain displayable artwork.
    case emptyCatalog

    /// SF Symbol used as the placeholder illustration.
    var symbolName: String {
        switch self {
        case .loading:
            "photo.artframe"
        case .loadFailure:
            "exclamationmark.triangle"
        case .allArtworkHidden, .centerZoomFiltered, .filteredOut, .emptyCatalog:
            "photo.on.rectangle.angled"
        }
    }

    /// Primary headline shown in the placeholder.
    var title: String {
        switch self {
        case .loading:
            "Loading Gallery…"
        case .loadFailure:
            "Gallery Unavailable"
        case .allArtworkHidden, .filteredOut:
            "No Artwork to Show"
        case .centerZoomFiltered:
            "No Artwork Fits Center Zoom"
        case .emptyCatalog:
            "No Artwork Available"
        }
    }

    /// Short recovery guidance shown below the headline when action is useful.
    var message: String? {
        switch self {
        case .loading:
            nil
        case .loadFailure:
            "The gallery couldn't load. Try again later."
        case .allArtworkHidden:
            "Open Settings > Manage Gallery > Reset All to show your artwork again."
        case .centerZoomFiltered:
            "Turn off Center Zoom in Settings to show the full gallery."
        case .filteredOut:
            "Open Settings > Manage Gallery > Reset All, or turn off Center Zoom."
        case .emptyCatalog:
            "The gallery doesn't have artwork to display right now."
        }
    }

    /// Spoken label combining the visible copy with punctuation that VoiceOver reads naturally.
    var accessibilityLabel: String {
        switch self {
        case .allArtworkHidden:
            "No Artwork to Show. Open Settings, Manage Gallery, Reset All to show your artwork again."
        case .filteredOut:
            "No Artwork to Show. Open Settings, Manage Gallery, Reset All, or turn off Center Zoom."
        default:
            [title, message].compactMap { $0 }.joined(separator: ". ")
        }
    }

    /// Spoken hint that preserves the fullscreen Select gesture for Settings.
    var accessibilityHint: String {
        switch self {
        case .loading:
            "The gallery is preparing artwork. Press Select to open Settings."
        case .loadFailure, .allArtworkHidden, .centerZoomFiltered, .filteredOut, .emptyCatalog:
            "Press Select to open Settings."
        }
    }

    /// Stable identifier used by UI automation to assert the exact placeholder state.
    var accessibilityIdentifier: String {
        switch self {
        case .loading:
            "galleryLoadingPlaceholder"
        case .loadFailure:
            "galleryLoadFailurePlaceholder"
        case .allArtworkHidden:
            "galleryAllArtworkHiddenPlaceholder"
        case .centerZoomFiltered:
            "galleryCenterZoomFilteredPlaceholder"
        case .filteredOut:
            "galleryFilteredOutPlaceholder"
        case .emptyCatalog:
            "galleryEmptyCatalogPlaceholder"
        }
    }
}

// MARK: - Gallery View

/// The primary fullscreen art display view for the FrameArt application.
///
/// `GalleryView` renders the current artwork from the display queue at full screen
/// with ambient brightness adaptation, digital matte overlays, and cinematic
/// crossfade transitions between pieces. It manages an info overlay that appears
/// on user interaction and fades after a short delay.
///
/// ## tvOS Focus
/// The view participates in the tvOS focus engine via `.focusable()`, allowing
/// the Siri Remote to trigger info display and navigation.
///
/// ## Eco Mode
/// Eco mode is expressed purely through ``FrameArtState/brightness``: the
/// ambient controller drives brightness to zero and ``brightnessOverlay`` fades
/// the artwork out over two seconds. Keeping the artwork mounted underneath
/// rather than swapping in a black view means the same fade covers every
/// brightness change, and the picture is already decoded when someone walks
/// back in.
public struct GalleryView: View {

    // MARK: Environment

    @Environment(FrameArtState.self) private var appState
    @Environment(ArtworkCatalogStore.self) private var catalogStore

    // MARK: Properties

    /// Callback invoked when the user presses the invisible select button.
    var onOpenSettings: () -> Void

    // MARK: State

    @State private var viewModel = GalleryViewModel()
    @State private var showInfo = false
    @State private var infoHideTask: Task<Void, Never>?

    /// The artwork currently on screen, paired with the bitmap being drawn.
    ///
    /// This is deliberately *not* derived from ``FrameArtState/currentArtwork``.
    /// `currentArtwork` is a **request**; this is what has actually been decoded
    /// and is safe to paint. Committing the two together means a new piece never
    /// appears before its pixels exist, so the crossfade always runs between two
    /// real images instead of snapping through a stale one.
    @State private var displayed: DisplayedArtwork?

    /// The unfiltered decode backing ``displayed``, kept so ambient colour
    /// temperature can be re-applied without another download.
    @State private var sourceImage: UIImage?

    @State private var imageLoadError: Bool = false
    @State private var imageLoadTask: Task<Void, Never>?
    @State private var filterTask: Task<Void, Never>?

    /// Whether the first frame may be painted yet.
    ///
    /// A Top Shelf tap cold-launches the app, and the URL arrives on a different
    /// code path from catalog loading — the two can land in either order. Holding
    /// the opening frame for a moment lets a deep link win that race, so the
    /// gallery fades up on the tapped picture instead of showing whatever the
    /// rotation picked and then jumping. The gate opens early the instant a
    /// pending link resolves, so nothing waits longer than it must.
    @State private var isLaunchGateOpen = false

    /// ID of the artwork a Top Shelf deep link is currently waiting to display,
    /// or `nil` when no deep link is in flight.
    ///
    /// A warm resume (the app already running with something on screen) has
    /// its own version of the launch-gate problem: `displayed` isn't replaced
    /// until the requested artwork's image finishes downloading and decoding,
    /// so without this the viewer would see whatever the rotation had up
    /// before the tapped picture snaps in. Setting this the instant the tap
    /// is recognised swaps ``displayed`` out for ``deepLinkLoadingView``
    /// immediately, so the only artwork ever visible is the one picked.
    @State private var deepLinkResolutionArtworkID: String?

    /// Safety-net timeout that force-clears ``deepLinkResolutionArtworkID``.
    ///
    /// Guards two cases that would otherwise leave the spinner up forever:
    /// a Top Shelf link whose artwork ID no longer exists in the catalog
    /// (`resolvePendingDeepLink` returns `false` indefinitely, so nothing
    /// ever triggers `loadImage`), and any other unforeseen path that sets
    /// the gate without a matching load completing.
    ///
    /// Deliberately **not** cancelled in `onDisappear` (unlike the other
    /// tracked tasks): Settings and Manage Gallery present over this view in a
    /// `fullScreenCover`, which keeps it alive rather than tearing it down, so
    /// a bad deep link tapped just before covering it would otherwise lose
    /// its only safety net — cancelled on disappear, never rescheduled on
    /// reappear — and leave the gate stuck the next time this view is shown.
    @State private var deepLinkTimeoutTask: Task<Void, Never>?

    /// Current anti-burn-in pixel-shift offset applied to the framed artwork.
    ///
    /// Non-zero only when a picture frame is active. The offset advances by one
    /// step each time the artwork changes (see ``advanceJitter()``), nudging the
    /// static high-contrast frame/matte edges onto different pixels over time so
    /// they don't risk OLED burn-in. It stays put between image changes — there
    /// is no timer-based movement.
    @State private var jitterOffset: CGSize = .zero

    /// Index into ``Self/jitterPositions`` for the current pixel-shift step.
    @State private var jitterIndex: Int = 0

    // MARK: Initializer

    public init(onOpenSettings: @escaping () -> Void = {}) {
        self.onOpenSettings = onOpenSettings
    }

    // MARK: Body

    public var body: some View {
        ZStack {
            Color.black

            if deepLinkResolutionArtworkID != nil {
                deepLinkLoadingView
            } else if let displayed, isLaunchGateOpen {
                artworkDisplay(displayed)
            } else if imageLoadError, let artwork = appState.currentArtwork {
                artworkErrorView(artwork)
            } else {
                placeholderView
            }

            brightnessOverlay

            // Invisible button for tvOS focus/select handling.
            // Hidden when debug mode is active so the debug overlay's
            // buttons can receive focus from the tvOS focus engine.
            if !appState.isDebugMode {
                Button {
                    onOpenSettings()
                } label: {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(TransparentButtonStyle())
                .accessibilityLabel("Settings")
                .accessibilityHint("Opens Gallery Hours settings")
            }
        }
        .ignoresSafeArea()
        .accessibilityIdentifier("galleryView")
        .onAppear {
            if !catalogStore.artworks.isEmpty {
                viewModel.applyCatalog(catalogStore.artworks, appState: appState)
            }
            viewModel.startRotation(appState: appState)
            if let artwork = appState.currentArtwork {
                loadImage(for: artwork)
            }
        }
        .task {
            // Upper bound on the launch hold. Decoding the opening 4K image
            // normally outlasts this, so in practice the gate costs nothing.
            try? await Task.sleep(for: .milliseconds(600))
            isLaunchGateOpen = true
        }
        .onDisappear {
            viewModel.stopRotation()
            infoHideTask?.cancel()
            imageLoadTask?.cancel()
            filterTask?.cancel()
            // deepLinkTimeoutTask intentionally survives — see its property
            // doc comment for why.
        }
        .onMoveCommand { direction in
            guard !appState.isDebugMode else { return }
            switch direction {
            case .left:
                appState.goToPreviousArtwork()
            case .right:
                appState.advanceToNextArtwork()
            default:
                break
            }
        }
        .onChange(of: appState.currentArtwork) { _, newArtwork in
            // Jitter and the info panel are deliberately *not* advanced here.
            // Nothing has changed on screen yet — they follow the commit in
            // `loadImage(for:)`, once the new image is actually being drawn.
            if let artwork = newArtwork {
                loadImage(for: artwork)
            } else {
                displayed = nil
                sourceImage = nil
            }
        }
        .onChange(of: appState.colorTemperature) { _, _ in
            applyAmbientColorTemperature()
        }
        .onChange(of: appState.frameStyle) { _, newStyle in
            // No frame → no static edges to protect, so recenter immediately.
            if newStyle == .none {
                jitterOffset = .zero
            }
        }
        .onChange(of: appState.disabledArtworkIDs) { _, _ in
            viewModel.refilterQueue(appState: appState)
        }
        .onChange(of: catalogStore.revision) { _, _ in
            viewModel.applyCatalog(catalogStore.artworks, appState: appState)
        }
        .onChange(of: appState.pendingDeepLinkArtworkID) { oldValue, newValue in
            // A Top Shelf tap while the app is already running: the catalog is
            // loaded, so resolve immediately rather than waiting for the next
            // catalog refresh. Recording the target ID here, before
            // resolution, is what swaps the currently displayed artwork out
            // for the loading indicator instantly rather than after the new
            // image has already started downloading.
            if let newValue {
                deepLinkResolutionArtworkID = newValue
                let resolved = viewModel.resolvePendingDeepLink(appState: appState)

                // Tapping the panel for the artwork already on screen resolves
                // `currentArtwork` to an equal value, which `Equatable`-gated
                // `onChange` below never reports as a change — so `loadImage`
                // never runs and never clears this gate. Nothing needs to
                // load in that case, so clear it immediately instead of
                // leaving the spinner up forever.
                if resolved, appState.currentArtwork?.id == displayed?.artwork.id {
                    deepLinkResolutionArtworkID = nil
                    deepLinkTimeoutTask?.cancel()
                } else {
                    scheduleDeepLinkResolutionTimeout(for: newValue)
                }
                return
            }

            // The launch-time link resolved, so there is nothing left to wait
            // for — release the opening frame without burning the rest of the
            // hold.
            if oldValue != nil {
                isLaunchGateOpen = true
            }
        }
        .onChange(of: appState.centerZoomEnabled) { _, _ in
            viewModel.refilterQueue(appState: appState)
        }
        .onChange(of: appState.rotationInterval) { _, _ in
            // The rotation task sleeps for the interval it read when it started,
            // so without an explicit restart a change from "4 hours" to
            // "5 minutes" would not take effect for up to four hours.
            viewModel.startRotation(appState: appState)
        }
        .onPlayPauseCommand {
            appState.advanceToNextArtwork()
        }
    }

    // MARK: - Subviews

    /// Fullscreen artwork display with info overlay.
    ///
    /// When center zoom is enabled the image uses `.fill` content mode with a
    /// 2 % scale-up so the rendered pixels extend ~10 pt past every screen edge,
    /// eliminating local-dimming halos on OLED / mini-LED panels.  The frame
    /// overlay stretches to screen edges in this mode.
    ///
    /// When center zoom is disabled the image uses `.fit` to display the full
    /// artwork. The frame is sized to wrap the actual rendered image rect so
    /// there are no black bars between the artwork and frame.
    @ViewBuilder
    private func artworkDisplay(_ frame: DisplayedArtwork) -> some View {
        ZStack {
            if appState.centerZoomEnabled {
                fillModeDisplay(frame.image)
            } else {
                fitModeDisplay(frame.image)
            }

            MatteOverlay(style: appState.matteStyle, color: appState.matteColor)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        // Anti-burn-in pixel shift: nudge the framed unit onto different pixels
        // per image change. The small overscan hides the few-pixel gap the
        // offset would otherwise expose at the screen edge in fill mode.
        .scaleEffect(appState.frameStyle == .none ? 1.0 : 1.02)
        .offset(jitterOffset)
        .id(frame.artwork.id)
        .transition(.opacity)
        .animation(.easeInOut(duration: 1.5), value: frame.artwork.id)
        .overlay(alignment: .bottomLeading) {
            if showInfo {
                artworkInfoPanel(frame.artwork)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.5), value: showInfo)
    }

    /// Fill-mode display: image fills the screen, frame at screen edges.
    ///
    /// Uses `GeometryReader` to obtain the exact container size so the image
    /// is given a precise fixed frame equal to the frame cavity (container
    /// minus the frame inset on each side).  `.clipped()` then clips the
    /// `.fill`-mode overflow to those exact pixel bounds, preventing artwork
    /// from bleeding beneath the frame overlay.
    ///
    /// The `FrameOverlayView` fills the full container so its `strokeBorder`
    /// sits at the screen edges.  The 2 % scale-up (OLED halo elimination)
    /// is applied only when no frame is active.
    @ViewBuilder
    private func fillModeDisplay(_ image: UIImage) -> some View {
        GeometryReader { geo in
            let inset = appState.frameStyle.inset

            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(
                        width: geo.size.width - inset * 2,
                        height: geo.size.height - inset * 2
                    )
                    .clipped()

                if appState.frameStyle != .none {
                    FrameOverlayView(style: appState.frameStyle)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .scaleEffect(appState.frameStyle == .none ? 1.02 : 1.0)
    }

    /// Fit-mode display: image + frame sized as a self-contained unit.
    ///
    /// Uses `GeometryReader` to determine the available screen area, calculates
    /// the actual rendered image size based on its aspect ratio, then creates
    /// a fixed-size container where the frame wraps the image exactly.
    @ViewBuilder
    private func fitModeDisplay(_ image: UIImage) -> some View {
        GeometryReader { geo in
            let inset = appState.frameStyle.inset
            let imageAspect = image.size.width / image.size.height
            let fitArea = CGSize(
                width: max(geo.size.width - inset * 2, 1),
                height: max(geo.size.height - inset * 2, 1)
            )
            let fitAspect = fitArea.width / fitArea.height

            let renderedSize: CGSize = if imageAspect > fitAspect {
                CGSize(width: fitArea.width, height: fitArea.width / imageAspect)
            } else {
                CGSize(width: fitArea.height * imageAspect, height: fitArea.height)
            }

            let unitWidth = renderedSize.width + inset * 2
            let unitHeight = renderedSize.height + inset * 2

            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: renderedSize.width, height: renderedSize.height)

                if appState.frameStyle != .none {
                    FrameOverlayView(style: appState.frameStyle)
                }
            }
            .frame(width: unitWidth, height: unitHeight)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    /// Ambient brightness dimming overlay.
    ///
    /// Covers the full screen edge-to-edge via `.ignoresSafeArea()`.
    private var brightnessOverlay: some View {
        Color.black
            .opacity(1.0 - appState.brightness)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            // Ambient brightness changes are gradual by nature, but eco mode
            // steps the value in one jump. Animating the overlay turns that
            // step into the slow fade a frame should have, and covers the
            // sensor's 30-second poll granularity for free.
            .animation(.easeInOut(duration: 2.0), value: appState.brightness)
    }

    /// Neutral loading state shown while a Top Shelf deep link is being
    /// resolved into a downloaded, decoded image.
    ///
    /// Deliberately plain — no title, no "Loading Gallery…" copy — because
    /// this is a brief in-between state for a viewer who already knows what
    /// they tapped, not the first-launch empty state ``placeholderView``
    /// covers. A spinner alone confirms the request registered without
    /// implying anything went wrong.
    private var deepLinkLoadingView: some View {
        ProgressView()
            .tint(.white)
            .scaleEffect(1.4)
            .transition(.opacity)
    }

    /// Fatal catalog-loading message from either the view model or shared catalog store.
    ///
    /// A failed refresh is only treated as a fullscreen catalog failure when the
    /// store has no cached artwork to show. If cached artwork exists, the
    /// gallery can continue displaying it while Settings reports the refresh
    /// failure.
    private var catalogLoadError: String? {
        if let loadError = viewModel.loadError ?? catalogStore.loadError {
            return loadError
        }

        if catalogStore.artworks.isEmpty,
           case .failed(let error) = catalogStore.refreshStatus {
            return error
        }

        return nil
    }

    /// Placeholder state that explains why no artwork is currently paintable.
    ///
    /// A non-empty queue with no decoded bitmap is still a genuine loading
    /// moment. The "nothing to show" recovery copy is reserved for the condition
    /// that drives it: the catalog has loaded, no artwork is selected, and the
    /// display queue is empty after the user's filters are applied.
    private var placeholderState: GalleryPlaceholderState {
        if catalogLoadError != nil {
            return .loadFailure
        }

        if catalogStore.artworks.isEmpty,
           case .refreshing = catalogStore.refreshStatus {
            return .loading
        }

        guard viewModel.catalogLoaded else {
            return .loading
        }

        guard appState.currentArtwork == nil, appState.displayQueue.isEmpty else {
            return .loading
        }

        if appState.centerZoomEnabled, !appState.disabledArtworkIDs.isEmpty {
            return .filteredOut
        }

        if !appState.disabledArtworkIDs.isEmpty {
            return .allArtworkHidden
        }

        if appState.centerZoomEnabled {
            return .centerZoomFiltered
        }

        return .emptyCatalog
    }

    /// Placeholder displayed when no artwork image is ready for the screen.
    private var placeholderView: some View {
        let state = placeholderState

        return VStack(spacing: 16) {
            Image(systemName: state.symbolName)
                .font(.system(size: 80))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(state.title)
                .font(.headline)
                .foregroundStyle(.secondary)

            if let message = state.message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 760)
                    .padding(.top, 2)
                    .accessibilityIdentifier("\(state.accessibilityIdentifier).message")
            }

            #if DEBUG
            if let error = catalogLoadError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding()
            }

            Text("Queue: \(appState.displayQueue.count) items")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            #endif
        }
        .padding(.horizontal, 80)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.accessibilityLabel)
        .accessibilityHint(state.accessibilityHint)
        .accessibilityIdentifier(state.accessibilityIdentifier)
        .allowsHitTesting(false)
    }

    /// Error fallback when an artwork image fails to load.
    ///
    /// Shows user-facing guidance rather than the underlying CDN URL, which is
    /// meaningless to a viewer sitting across the room and reads as leaked
    /// debug output in a shipping build.
    private func artworkErrorView(_ artwork: Artwork) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            Text(artwork.title)
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Couldn't load this artwork. Check your network connection.")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
    }

    /// Semi-transparent info panel showing artwork metadata.
    ///
    /// Includes the source museum and license alongside title and artist. The
    /// catalog is drawn from The Met's Open Access collection, which asks that
    /// provenance travel with the image even though CC0 does not require it.
    ///
    /// - Parameter artwork: The artwork whose metadata to display.
    /// - Returns: A view showing title, artist, year, source, and license.
    private func artworkInfoPanel(_ artwork: Artwork) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(artwork.title)
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
            Text("\(artwork.artist), \(String(artwork.year))")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.8))
            Text("\(artwork.source) · \(artwork.license)")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(32)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
        )
        .padding(60)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(artwork.title) by \(artwork.artist), \(String(artwork.year)). \(artwork.source)."
        )
    }

    // MARK: - Image Loading

    /// Loads an artwork image and commits it to the screen once it is ready.
    ///
    /// Nothing visible changes until the bitmap exists. The previously displayed
    /// piece stays on screen for the whole download and decode, and only then is
    /// swapped in a single commit that carries the artwork and its image
    /// together — which is what lets the crossfade run properly instead of the
    /// old picture snapping to the new one.
    ///
    /// A failure part-way through a rotation leaves the current picture hanging
    /// rather than replacing a painting with an error card; the next rotation
    /// tick moves on. The error is only surfaced when there is nothing on screen
    /// to preserve.
    ///
    /// Any in-flight load is cancelled so a slow earlier request cannot land
    /// after a newer one and leave the wrong picture up.
    ///
    /// - Parameter artwork: The artwork whose image should be loaded.
    private func loadImage(for artwork: Artwork) {
        // A failure recorded for the *previous* artwork must not be inherited by
        // this one. Without the reset the error card stays up, now captioned with
        // the new artwork's title, while that artwork is still downloading
        // perfectly happily — claiming a failure that has not happened.
        imageLoadError = false
        imageLoadTask?.cancel()
        filterTask?.cancel()
        let artworkID = artwork.id
        imageLoadTask = Task {
            do {
                let image = try await ImageCache.shared.image(for: artwork)
                guard !Task.isCancelled, appState.currentArtwork?.id == artworkID else { return }
                sourceImage = image
                imageLoadError = false
                commit(DisplayedArtwork(artwork: artwork, image: image))
                applyAmbientColorTemperature()
                clearDeepLinkResolution(for: artworkID)
            } catch {
                guard !Task.isCancelled, appState.currentArtwork?.id == artworkID else { return }
                clearDeepLinkResolution(for: artworkID)
                guard displayed == nil else { return }
                sourceImage = nil
                imageLoadError = true
            }
        }
    }

    /// Clears the deep-link loading gate once the artwork it was waiting on
    /// has either committed or failed to load.
    ///
    /// Guarded by ID so a slow, now-superseded load (the user tapped a second
    /// Top Shelf panel before the first request finished) cannot clear a gate
    /// that a newer request just set for itself.
    ///
    /// - Parameter artworkID: The artwork whose load just completed.
    private func clearDeepLinkResolution(for artworkID: String) {
        if deepLinkResolutionArtworkID == artworkID {
            deepLinkResolutionArtworkID = nil
            deepLinkTimeoutTask?.cancel()
        }
    }

    /// Starts (replacing any prior) safety-net timeout for a deep-link gate.
    ///
    /// A stale or deleted Top Shelf entry can name an artwork ID the catalog
    /// will never contain, in which case ``GalleryViewModel/resolvePendingDeepLink(appState:)``
    /// keeps returning `false` forever and no load ever runs to clear the
    /// gate. Falling back to whatever is already loaded after a few seconds
    /// beats leaving the viewer looking at a spinner indefinitely.
    ///
    /// - Parameter artworkID: The artwork the gate is currently waiting on.
    private func scheduleDeepLinkResolutionTimeout(for artworkID: String) {
        deepLinkTimeoutTask?.cancel()
        deepLinkTimeoutTask = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            clearDeepLinkResolution(for: artworkID)
        }
    }

    /// Puts a decoded frame on screen and advances everything keyed to a change
    /// of picture.
    ///
    /// Pixel shift and the info panel are driven from here rather than from
    /// ``FrameArtState/currentArtwork`` so they stay in step with what the viewer
    /// can actually see — a request that is still downloading has not changed
    /// the screen and must not move the frame or announce a new title.
    ///
    /// - Parameter frame: The artwork and bitmap to display.
    private func commit(_ frame: DisplayedArtwork) {
        let isNewArtwork = displayed?.artwork.id != frame.artwork.id
        displayed = frame

        guard isNewArtwork else { return }
        advanceJitter()
        revealInfo()
    }

    /// Re-renders the loaded source image for the latest ambient color temperature.
    ///
    /// Brightness remains a lightweight compositing overlay so sensor updates do
    /// not repeatedly process a 4K bitmap. Only white balance uses Core Image.
    private func applyAmbientColorTemperature() {
        guard let sourceImage, let frame = displayed else { return }
        let artworkID = frame.artwork.id

        filterTask?.cancel()
        let colorTemperature = appState.colorTemperature
        filterTask = Task {
            let filteredImage = await AmbientFilter.shared.applyColorTemperature(
                to: sourceImage,
                colorTemperature: colorTemperature
            )
            guard !Task.isCancelled, displayed?.artwork.id == artworkID else { return }
            commit(DisplayedArtwork(artwork: frame.artwork, image: filteredImage ?? sourceImage))
        }
    }

    // MARK: - Info Reveal

    /// Shows the artwork info panel and schedules auto-hide after 4 seconds.
    private func revealInfo() {
        showInfo = true
        infoHideTask?.cancel()
        infoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            showInfo = false
        }
    }

    // MARK: - Anti-Burn-In Pixel Shift

    /// Discrete pixel-shift positions (in points) cycled through on each image
    /// change while a frame is active.
    ///
    /// The set spreads the static frame/matte edges across an 8-point square so
    /// no edge lingers on the same physical pixels. Amplitude is kept small
    /// enough to stay hidden by the 2 % overscan applied in ``artworkDisplay``.
    private static let jitterPositions: [CGSize] = [
        CGSize(width: -5, height: -5),
        CGSize(width:  5, height: -5),
        CGSize(width:  5, height:  5),
        CGSize(width: -5, height:  5),
        CGSize(width:  0, height: -5),
        CGSize(width:  5, height:  0),
        CGSize(width:  0, height:  5),
        CGSize(width: -5, height:  0),
    ]

    /// Advances the pixel shift by one step on an artwork change.
    ///
    /// Only shifts when a picture frame is present — with no frame there are no
    /// fixed high-contrast edges to protect, so the artwork stays centered. The
    /// artwork itself rotates, so its own pixels already change; this protects
    /// the otherwise-static frame and matte borders.
    private func advanceJitter() {
        guard appState.frameStyle != .none else {
            jitterOffset = .zero
            return
        }
        jitterIndex = (jitterIndex + 1) % Self.jitterPositions.count
        jitterOffset = Self.jitterPositions[jitterIndex]
    }
}

// MARK: - Preview

#Preview {
    GalleryView()
        .environment(FrameArtState())
        .environment(ArtworkCatalogStore())
}
