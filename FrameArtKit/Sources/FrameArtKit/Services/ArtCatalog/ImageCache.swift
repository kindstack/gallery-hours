import Foundation
import ImageIO
import UIKit

// MARK: - ImageCacheError

/// Errors that can occur during image fetching and caching.
enum ImageCacheError: LocalizedError, Sendable {

    /// The URL string on the artwork could not be parsed.
    case invalidURL(String)

    /// The HTTP response returned a non-success status code.
    case httpError(statusCode: Int)

    /// The downloaded data could not be decoded into a `UIImage`.
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL(let urlString):
            "Invalid image URL: \(urlString)"
        case .httpError(let statusCode):
            "Image download failed with HTTP status \(statusCode)."
        case .decodingFailed:
            "Failed to decode downloaded data into an image."
        }
    }
}

// MARK: - ImageCache

/// Actor-isolated HTTP + memory cache for 4K artwork images.
///
/// `ImageCache` provides a two-tier caching strategy:
/// 1. **Memory** — An `NSCache` bounded to 5 decoded `UIImage` instances and a
///    200 MB byte budget, sized for a handful of downsampled 4K frames.
/// 2. **HTTP** — A `URLCache` that stores raw HTTP responses on disk with a
///    forced 1-year `Cache-Control` header, ensuring art images persist across
///    launches regardless of server-provided cache headers.
///
/// Images are downsampled to the display bound during decode (see
/// ``decodeDownsampled(_:)``), so an oversized museum original never allocates
/// a full-size bitmap.
///
/// When a cache miss occurs, the image is fetched via `URLSession` (which
/// consults the `URLCache` automatically), the response is stored with a
/// long-lived cache policy, the decoded image is placed in the `NSCache`,
/// and the result is returned. All operations are actor-isolated for thread
/// safety.
///
/// At initialization the actor also sets `URLCache.shared` so SwiftUI
/// `AsyncImage` and other URL-loading code benefit from HTTP-level caching.
///
/// ## Usage
///
/// ```swift
/// let image = try await ImageCache.shared.image(for: artwork)
/// ```
public actor ImageCache {

    // MARK: - Singleton

    /// Shared instance used throughout the app.
    public static let shared = ImageCache()

    // MARK: - Constants

    /// One year expressed in seconds, used for forced cache headers.
    private static let oneYearInSeconds = 31_536_000

    /// Memory capacity (50 MB) allocated to `URLCache` for raw HTTP responses.
    private static let urlCacheMemoryCapacity = 50 * 1024 * 1024

    /// The largest pixel buffer worth decoding for full-screen presentation.
    ///
    /// Apple TV renders at 1920 × 1080 points, so 3840 × 2160 pixels covers a
    /// 2x panel exactly. Museum originals routinely exceed this (4000 px wide
    /// and up), and every excess pixel costs 4 bytes of resident memory for
    /// detail the display cannot resolve.
    private static let maxDisplayPixelSize = CGSize(width: 3840, height: 2160)

    /// The largest pixel buffer worth decoding for grid-sized presentation.
    ///
    /// Manage Gallery cards are roughly 400 × 220 points, so 960 px on
    /// the long edge is already generous on a 2x panel. Decoding grid images to
    /// the full-screen bound instead would put ~30 MB bitmaps behind every visible
    /// card and evict the gallery's own frames from memory for no visible gain.
    private static let maxThumbnailPixelSize = CGSize(width: 960, height: 960)

    // MARK: - Private Properties

    /// In-memory cache for decoded `UIImage` instances backed by `NSCache`.
    ///
    /// Bounded by both an entry count and a byte budget. The byte budget is
    /// only meaningful because ``image(for:)`` supplies an explicit cost per
    /// entry — `NSCache` treats a cost-less `setObject` as zero and would
    /// otherwise ignore `totalCostLimit` entirely.
    private let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 5
        // Ceiling for 5 downsampled 4K frames (~25–45 MB each).
        cache.totalCostLimit = 200 * 1024 * 1024
        return cache
    }()

    /// In-memory cache for decoded grid thumbnails.
    ///
    /// Kept separate from ``memoryCache`` on purpose. That cache is deliberately
    /// tiny — five entries — because it holds full-screen 4K frames. Sharing it
    /// would mean a single swipe through the Manage Gallery grid evicts the
    /// artwork that is currently hanging on the wall, forcing a re-download the
    /// moment the user dismisses settings.
    private let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 240
        // ~600 px museum derivatives decode to roughly 1 MB apiece, so this holds
        // several screenfuls of cards without crowding out the gallery frames.
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    /// HTTP-level disk cache used by ``session``.
    private let urlCache: URLCache

    /// Reusable `URLSession` configured with ``urlCache``.
    private let session: URLSession

    /// In-flight download tasks keyed by artwork ID and resolved URL.
    private var inFlightTasks: [String: Task<UIImage, any Error>] = [:]

    /// In-flight thumbnail download tasks keyed by artwork ID and thumbnail URL.
    private var inFlightThumbnailTasks: [String: Task<UIImage, any Error>] = [:]

    // MARK: - Recommended Cache Size

    /// Computes a disk cache capacity appropriate for the device's available storage.
    ///
    /// The heuristic allocates 5 % of the volume's available capacity, clamped to
    /// a minimum of 200 MB and a maximum of 2 GB. If the available space cannot be
    /// determined, a conservative fallback of 500 MB is returned.
    ///
    /// - Returns: The recommended disk cache capacity in bytes.
    static func recommendedCacheSize() -> Int {
        let minBytes = 200 * 1024 * 1024   // 200 MB
        let maxBytes = 2048 * 1024 * 1024   // 2 GB
        let fallback = 500 * 1024 * 1024    // 500 MB

        do {
            let homeURL = URL(fileURLWithPath: NSHomeDirectory())
            let values = try homeURL.resourceValues(forKeys: [.volumeAvailableCapacityKey])
            guard let freeSpace = values.volumeAvailableCapacity else {
                return fallback
            }
            let fivePercent = Int(freeSpace) / 20
            return min(max(fivePercent, minBytes), maxBytes)
        } catch {
            return fallback
        }
    }

    // MARK: - Initialization

    /// Creates a new image cache instance.
    ///
    /// During initialization the actor:
    /// 1. Creates a dedicated `URLCache` with a dynamic disk capacity based on
    ///    available device storage.
    /// 2. Configures a private `URLSession` that uses this cache.
    /// 3. Overwrites `URLCache.shared` so SwiftUI `AsyncImage` and other
    ///    URL-loading code also benefit from HTTP-level caching.
    ///
    /// Normally you should use ``shared`` instead of creating your own instance.
    public init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let cacheDirectory = caches.appendingPathComponent("net.codekind.frameart.imagecache", isDirectory: true)

        let diskCapacity = Self.recommendedCacheSize()

        let cache = URLCache(
            memoryCapacity: Self.urlCacheMemoryCapacity,
            diskCapacity: diskCapacity,
            directory: cacheDirectory
        )
        self.urlCache = cache

        let config = URLSessionConfiguration.default
        config.urlCache = cache
        config.requestCachePolicy = .useProtocolCachePolicy
        self.session = URLSession(configuration: config)

        // Share the same instance so other subsystems benefit from HTTP caching.
        URLCache.shared = cache
    }

    // MARK: - Public API

    /// Returns the image for the given artwork, loading from cache or network as needed.
    ///
    /// Resolution order:
    /// 1. In-memory `NSCache` (decoded `UIImage`)
    /// 2. `URLCache` via `URLSession` (HTTP-level disk cache)
    /// 3. Network fetch → stored to both `URLCache` (with 1-year max-age) and `NSCache`
    ///
    /// If another call for the same artwork is already in flight, this method
    /// awaits the existing task rather than starting a duplicate download.
    ///
    /// - Parameter artwork: The artwork whose image should be loaded.
    /// - Returns: The decoded `UIImage`.
    /// - Throws: ``ImageCacheError`` if the URL is invalid, the download fails,
    ///   or the data cannot be decoded.
    public func image(for artwork: Artwork) async throws -> UIImage {
        let key = "\(artwork.id)|\(artwork.imageUrl)"

        // 1. Memory cache (decoded UIImage)
        if let cached = memoryCache.object(forKey: key as NSString) {
            return cached
        }

        // 2. Coalesce in-flight requests
        if let existing = inFlightTasks[key] {
            return try await existing.value
        }

        let task = Task<UIImage, any Error> {
            let image = try await fetchRemoteImage(for: artwork)
            return image
        }

        inFlightTasks[key] = task

        do {
            let image = try await task.value
            inFlightTasks[key] = nil
            memoryCache.setObject(image, forKey: key as NSString, cost: Self.decodedByteCount(of: image))
            return image
        } catch {
            inFlightTasks[key] = nil
            throw error
        }
    }

    /// Prefetches images for the given artworks into both memory and HTTP cache.
    ///
    /// Downloads proceed concurrently in a `TaskGroup`. Errors for individual
    /// artworks are silently ignored so that one failure does not cancel the batch.
    ///
    /// - Parameter artworks: The artworks to prefetch.
    public func prefetch(_ artworks: [Artwork]) async {
        await withTaskGroup(of: Void.self) { group in
            for artwork in artworks {
                group.addTask {
                    _ = try? await self.image(for: artwork)
                }
            }
        }
    }

    // MARK: - Thumbnails

    /// Returns a grid-sized thumbnail for the given artwork.
    ///
    /// This exists because SwiftUI's `AsyncImage` cannot be used for a scrolling
    /// catalog on tvOS. It keeps no decoded-image cache, and — critically — its
    /// download is a structured child of the view's lifetime, so scrolling a cell
    /// out of a `LazyVGrid` cancels the transfer outright. Flicking through the
    /// catalog grid therefore leaves a screen of permanently blank cards until the
    /// entire grid is torn down and rebuilt.
    ///
    /// The download here runs in an *unstructured* `Task`, which does not inherit
    /// cancellation from whichever view happened to ask first. A cell scrolling
    /// away no longer kills work that is already in flight: the bytes still land
    /// in ``thumbnailCache``, and the next appearance renders straight from
    /// memory. Concurrent requests for the same artwork are coalesced onto that
    /// single task rather than racing.
    ///
    /// Resolution order mirrors ``image(for:)`` — memory, then `URLCache`, then
    /// network — but decodes to ``maxThumbnailPixelSize`` and reads
    /// ``Artwork/thumbnail`` so a card costs about 1 MB rather than 30 MB.
    ///
    /// - Parameter artwork: The artwork whose thumbnail should be loaded.
    /// - Returns: The decoded thumbnail image.
    /// - Throws: ``ImageCacheError`` if the URL is invalid, the download fails,
    ///   or the data cannot be decoded.
    public func thumbnail(for artwork: Artwork) async throws -> UIImage {
        let key = "thumbnail|\(artwork.id)|\(artwork.thumbnail)"

        if let cached = thumbnailCache.object(forKey: key as NSString) {
            return cached
        }

        if let existing = inFlightThumbnailTasks[key] {
            return try await existing.value
        }

        let task = Task<UIImage, any Error> {
            try await self.fetchRemoteThumbnail(for: artwork)
        }

        inFlightThumbnailTasks[key] = task

        do {
            let image = try await task.value
            inFlightThumbnailTasks[key] = nil
            thumbnailCache.setObject(
                image,
                forKey: key as NSString,
                cost: Self.decodedByteCount(of: image)
            )
            return image
        } catch {
            inFlightThumbnailTasks[key] = nil
            throw error
        }
    }

    /// Downloads the thumbnail derivative for the given artwork.
    ///
    /// - Parameter artwork: The artwork to fetch.
    /// - Returns: The decoded thumbnail image.
    /// - Throws: ``ImageCacheError`` if the download fails.
    private func fetchRemoteThumbnail(for artwork: Artwork) async throws -> UIImage {
        do {
            return try await downloadImage(
                from: artwork.thumbnail,
                bound: Self.maxThumbnailPixelSize
            )
        } catch {
            guard !Task.isCancelled else { throw error }
            throw error
        }
    }

    // MARK: - Private Helpers

    /// Downloads the image for the given artwork from its `imageUrl`.
    ///
    /// Cancellation is always propagated through the existing error path.
    ///
    /// - Parameter artwork: The artwork to fetch.
    /// - Returns: The decoded `UIImage`.
    /// - Throws: ``ImageCacheError`` if the download fails.
    private func fetchRemoteImage(for artwork: Artwork) async throws -> UIImage {
        do {
            return try await downloadImage(from: artwork.imageUrl, bound: Self.maxDisplayPixelSize)
        } catch {
            guard !Task.isCancelled else { throw error }
            throw error
        }
    }

    /// Downloads and decodes an image from the given URL string.
    ///
    /// The request uses `.returnCacheDataElseLoad` so that `URLSession` serves
    /// a previously-cached response when available without hitting the network.
    /// After a successful network download the response is re-stored in the
    /// `URLCache` with a forced `Cache-Control: public, max-age=31536000`
    /// header, ensuring art images remain cached for one year regardless of
    /// the origin server's cache headers.
    ///
    /// - Parameters:
    ///   - urlString: The URL to download from.
    ///   - bound: The pixel budget to decode within.
    /// - Returns: The decoded `UIImage`.
    /// - Throws: ``ImageCacheError`` on invalid URL, HTTP error, or decoding failure.
    private func downloadImage(from urlString: String, bound: CGSize) async throws -> UIImage {
        guard let url = URL(string: urlString) else {
            throw ImageCacheError.invalidURL(urlString)
        }

        var request = URLRequest(url: url)
        request.cachePolicy = .returnCacheDataElseLoad

        let (data, response) = try await session.data(for: request)

        if let httpResponse = response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            throw ImageCacheError.httpError(statusCode: httpResponse.statusCode)
        }

        guard let image = Self.decodeDownsampled(data, bound: bound) else {
            throw ImageCacheError.decodingFailed
        }

        storeLongLivedResponse(data: data, response: response, for: request)

        return image
    }

    // MARK: - Decoding

    /// Decodes image data, downsampling anything larger than the display can show.
    ///
    /// Museum originals are typically 4000 px on the long edge, which decodes to
    /// roughly 50 MB of bitmap. Scaling to ``maxDisplayPixelSize`` during decode
    /// — rather than after, as `UIImage(data:)` would — means the oversized
    /// buffer is never allocated in the first place.
    ///
    /// - Parameter data: Raw encoded image data.
    /// - Returns: The decoded image, or `nil` if the data is not a valid image.
    static func decodeDownsampled(_ data: Data) -> UIImage? {
        decodeDownsampled(data, bound: maxDisplayPixelSize)
    }

    /// Decodes image data, downsampling anything larger than `bound`.
    ///
    /// The scale factor uses the *fill* rule (`max` of the two axis ratios) so
    /// that Center Zoom, which crops the artwork to fill the screen, still has
    /// enough pixels to stay sharp. Images already at or below the bound are
    /// never upscaled.
    ///
    /// - Parameters:
    ///   - data: Raw encoded image data.
    ///   - bound: The pixel budget to decode within.
    /// - Returns: The decoded image, or `nil` if the data is not a valid image.
    private static func decodeDownsampled(_ data: Data, bound: CGSize) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        guard let maxPixelSize = downsampleTargetPixelSize(for: source, bound: bound) else {
            // Already within the bound, or dimensions unavailable — decode as-is
            // rather than risk a needless resample.
            return UIImage(data: data)
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }

        return UIImage(cgImage: cgImage)
    }

    /// Computes the long-edge pixel size to decode at, or `nil` to decode as-is.
    ///
    /// - Parameters:
    ///   - source: The image source to inspect.
    ///   - bound: The pixel budget to decode within.
    /// - Returns: The value for `kCGImageSourceThumbnailMaxPixelSize`, or `nil`
    ///   when the image already fits within `bound`.
    private static func downsampleTargetPixelSize(for source: CGImageSource, bound: CGSize) -> Int? {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let pixelWidth = properties[kCGImagePropertyPixelWidth] as? Double,
            let pixelHeight = properties[kCGImagePropertyPixelHeight] as? Double,
            pixelWidth > 0, pixelHeight > 0
        else {
            return nil
        }

        let scale = max(bound.width / pixelWidth, bound.height / pixelHeight)
        guard scale < 1.0 else { return nil }

        return Int((max(pixelWidth, pixelHeight) * scale).rounded(.up))
    }

    /// Returns the resident bitmap size of a decoded image, in bytes.
    ///
    /// Used as the `NSCache` cost so ``memoryCache``'s `totalCostLimit` is
    /// actually enforced. Without an explicit cost every entry counts as zero
    /// and the byte budget is silently ignored, leaving only `countLimit` to
    /// bound memory.
    ///
    /// - Parameter image: The decoded image to measure.
    /// - Returns: The bitmap size in bytes, falling back to a 4-bytes-per-pixel
    ///   estimate when the backing `CGImage` is unavailable.
    private static func decodedByteCount(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else {
            let size = image.size
            let scale = image.scale
            return Int(size.width * scale * size.height * scale * 4)
        }
        return cgImage.bytesPerRow * cgImage.height
    }

    /// Stores a `CachedURLResponse` with a forced 1-year `Cache-Control` header.
    ///
    /// This ensures that art images remain in the HTTP cache for the maximum
    /// useful lifetime, even when the origin server provides shorter (or no)
    /// cache directives.
    ///
    /// - Parameters:
    ///   - data: The raw response body.
    ///   - response: The original `URLResponse` received from the server.
    ///   - request: The `URLRequest` used to initiate the download.
    private func storeLongLivedResponse(data: Data, response: URLResponse, for request: URLRequest) {
        guard let httpResponse = response as? HTTPURLResponse,
              let url = httpResponse.url else {
            return
        }

        var headers = httpResponse.allHeaderFields as? [String: String] ?? [:]
        headers["Cache-Control"] = "public, max-age=\(Self.oneYearInSeconds)"

        guard let cachedHTTPResponse = HTTPURLResponse(
            url: url,
            statusCode: httpResponse.statusCode,
            httpVersion: nil,
            headerFields: headers
        ) else {
            return
        }

        let cachedResponse = CachedURLResponse(
            response: cachedHTTPResponse,
            data: data,
            storagePolicy: .allowed
        )
        urlCache.storeCachedResponse(cachedResponse, for: request)
    }
}
