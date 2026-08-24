@preconcurrency import TVServices
import FrameArtCore
import Foundation
import OSLog

// MARK: - ContentProvider

/// Provides featured artwork thumbnails for the Apple TV Top Shelf area.
final class ContentProvider: TVTopShelfContentProvider {

    private static let lastRefreshKey = "artworkSources.lastSuccessfulRefresh"
    private static let logger = Logger(
        subsystem: "net.codekind.frameart.TopShelf",
        category: "ArtworkSources"
    )

    override func loadTopShelfContent() async -> TVTopShelfContent? {
        let artworks: [Artwork]
        do {
            let schemaData = try ArtworkImageConfigurationResourceLoader.schemaData()
            let store = try TopShelfArtworkStore(
                schemaData: schemaData,
                cacheURL: try configurationCacheURL(),
                lastRefreshKey: Self.lastRefreshKey
            )
            artworks = await store.loadResolvedArtworks()
        } catch {
            Self.logger.error("Unable to load Top Shelf artwork sources: \(error.localizedDescription)")
            return nil
        }

        let featured = Array(
            artworks
                .filter { $0.orientation == .landscape }
                .prefix(10)
        )
        guard !featured.isEmpty else { return nil }

        let items: [TVTopShelfItem] = featured.compactMap { artwork in
            guard let imageURL = URL(string: artwork.imageUrl) else { return nil }

            let item = TVTopShelfItem(identifier: artwork.id)
            item.title = artwork.title
            // 1x panels (Apple TV HD) are served the ~600 px derivative when the
            // catalog provides one; 2x panels still get the full-resolution
            // original so 4K home screens stay sharp.
            item.setImageURL(URL(string: artwork.thumbnail) ?? imageURL, for: .screenScale1x)
            item.setImageURL(imageURL, for: .screenScale2x)

            // Without an action the panel is inert: tvOS renders it, focuses it,
            // and then does nothing when the user clicks. Both actions point at
            // the same deep link so that either the Select button (display) or
            // the Play/Pause button (play) hangs the artwork immediately.
            if let deepLink = TopShelfDeepLink.url(forArtworkID: artwork.id) {
                let action = TVTopShelfAction(url: deepLink)
                item.displayAction = action
                item.playAction = action
            }

            return item
        }

        return TVTopShelfInsetContent(items: items)
    }

    private func configurationCacheURL() throws -> URL {
        let directory = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return directory
            .appendingPathComponent("net.codekind.frameart.sources", isDirectory: true)
            .appendingPathComponent("images.json", isDirectory: false)
    }
}
