import FrameArtCore
import SwiftUI
import UIKit

// MARK: - Artwork Thumbnail View

/// A grid-sized artwork image backed by the shared ``ImageCache``.
///
/// This replaces `AsyncImage` everywhere artwork appears in a scrolling grid.
/// `AsyncImage` is a poor fit inside a `LazyVGrid` on tvOS for two reasons that
/// compound each other:
///
/// - It keeps no cache of decoded images, so every reappearance re-decodes.
/// - Its download is a structured child of the view's lifetime, so scrolling a
///   cell off screen cancels the transfer outright.
///
/// Together those produce the "half the thumbnails never load, but they're all
/// there if I leave and come back" behaviour: flicking down the catalog cancels
/// each in-flight request before it finishes, and nothing retries until the whole
/// grid is torn down and rebuilt from a warm `URLCache`.
///
/// Routing through ``ImageCache/thumbnail(for:)`` fixes both halves. The cache
/// owns the download in an unstructured task that survives the cell disappearing,
/// coalesces duplicate requests for the same artwork, and serves later
/// appearances from memory. Because this view's `task` is keyed to the artwork,
/// a cell that scrolls back into view re-reads the cache immediately rather than
/// waiting on the network a second time.
struct ArtworkThumbnailView: View {

    // MARK: Properties

    /// The artwork whose thumbnail should be displayed.
    let artwork: Artwork

    /// How the image is scaled to fit its container.
    ///
    /// Defaults to `.fit` so every tile letterboxes its artwork rather than
    /// cropping it. Grid cells share one fixed height, but artworks span
    /// portrait, landscape, and square aspect ratios — `.fill` would crop
    /// whichever dimension overflows, and differently for every piece, so
    /// tiles read as inconsistently framed. `.fit` keeps the whole image
    /// visible and letterboxed against ``letterboxColor``, which is what
    /// makes every tile in the grid feel the same size.
    var contentMode: ContentMode = .fit

    // MARK: State

    /// The decoded thumbnail, once resolved.
    @State private var image: UIImage?

    /// Whether the most recent load attempt failed.
    @State private var didFail = false

    // MARK: Body

    var body: some View {
        ZStack {
            if let image {
                // The fill rectangle is the letterbox: it occupies the full
                // cell so the space `.fit` leaves on either side of a
                // non-matching aspect ratio reads as an intentional mat
                // rather than empty background.
                Rectangle()
                    .fill(Self.letterboxColor)

                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if didFail {
                errorPlaceholder
            } else {
                loadingPlaceholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.easeOut(duration: 0.2), value: image == nil)
        // Keyed to the artwork so a recycled cell reloads for its new content,
        // and so returning to a previously-visible cell re-reads the cache.
        .task(id: artwork.id) {
            await loadThumbnail()
        }
    }

    // MARK: - Loading

    /// Resolves the thumbnail through the shared cache.
    ///
    /// Cancellation is checked before publishing so a cell that scrolled away
    /// mid-flight does not write into state SwiftUI has already discarded. The
    /// underlying download is unaffected — it completes into the cache regardless,
    /// which is what makes the next appearance instant.
    private func loadThumbnail() async {
        didFail = false

        do {
            let loaded = try await ImageCache.shared.thumbnail(for: artwork)
            guard !Task.isCancelled else { return }
            image = loaded
        } catch {
            guard !Task.isCancelled else { return }
            image = nil
            didFail = true
        }
    }

    // MARK: - Placeholders

    /// Placeholder shown while the thumbnail is loading.
    private var loadingPlaceholder: some View {
        Rectangle()
            .fill(Self.letterboxColor)
            .overlay {
                ProgressView()
                    .tint(.white)
            }
    }

    /// Placeholder shown when the thumbnail could not be loaded.
    private var errorPlaceholder: some View {
        Rectangle()
            .fill(Self.letterboxColor)
            .overlay {
                Image(systemName: "photo")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
            }
    }

    // MARK: - Constants

    /// Backdrop shown behind a letterboxed thumbnail and in both placeholder
    /// states, so a cell's background reads the same whether it is loading,
    /// failed, or holding a fitted image with mat space on either side.
    private static let letterboxColor = Color(white: 0.15)
}
