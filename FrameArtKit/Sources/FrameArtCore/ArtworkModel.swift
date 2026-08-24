import Foundation

// MARK: - Artwork

/// A single artwork entry with full metadata for display and ambient matching.
///
/// Artwork instances are decoded from the catalog JSON and contain all information
/// needed to fetch, display, and contextually match artwork to room conditions.
public struct Artwork: Codable, Identifiable, Sendable, Hashable {
    /// Unique identifier (e.g., "met-436535").
    public let id: String
    /// Artwork title.
    public let title: String
    /// Artist name.
    public let artist: String
    /// Year of creation.
    public let year: Int
    /// Medium (e.g., "Oil on canvas").
    public let medium: String
    /// Art movement or style.
    public let style: String
    /// Source museum name.
    public let source: String
    /// URL to the artwork page on the museum website.
    public let sourceUrl: String
    /// License (e.g., "CC0").
    public let license: String
    /// Image orientation.
    public let orientation: Orientation
    /// Native image width in pixels.
    public let width: Int
    /// Native image height in pixels.
    public let height: Int
    /// Hex color strings for dominant palette.
    public let dominantColors: [String]
    /// Mood descriptor (e.g., "serene", "dramatic").
    public let mood: String
    /// Suggested time of day for display.
    public let timeOfDay: String
    /// Resolved full-size image URL.
    ///
    /// ``ArtworkCatalogStore`` restores this value from the downloaded or cached
    /// image configuration before presentation.
    public let imageUrl: String

    /// Compatibility alias for callers that previously used a separate remote URL.
    public var remoteUrl: String { imageUrl }
    /// Low-resolution derivative used for grids, lists, and Top Shelf.
    ///
    /// Full-resolution museum originals are 2–18 MB and decode to roughly
    /// 20–50 MB of bitmap each, which is far too expensive for thumbnail-sized
    /// presentation. When present this points at a ~600 px derivative
    /// (~100 KB). Decoded lazily via ``thumbnail``, which falls back to
    /// ``imageUrl`` for catalogs that predate this field.
    public let thumbnailUrl: String?

    /// The best available URL for thumbnail-sized presentation.
    ///
    /// Prefers ``thumbnailUrl`` and falls back to ``imageUrl`` so older
    /// catalogs keep rendering, at the cost of decoding the original.
    public var thumbnail: String { thumbnailUrl ?? imageUrl }

    /// Image orientation classification.
    public enum Orientation: String, Codable, Sendable {
        case landscape
        case portrait
        case square
    }

    /// Aspect ratio (width / height).
    public var aspectRatio: Double {
        guard width > 0, height > 0 else { return 16.0 / 9.0 }
        return Double(width) / Double(height)
    }

    /// Fraction of the image that would remain visible when center-cropped
    /// to fill a 16:9 screen (Apple TV).
    ///
    /// Returns a value between 0.0 and 1.0. A value of 1.0 means the image
    /// perfectly matches the screen aspect ratio and no content is lost.
    /// A value of 0.5 means half the image area would be cropped away.
    ///
    /// Formula: `min(imageAR, screenAR) / max(imageAR, screenAR)`
    ///
    /// Examples:
    /// - 16:9 image → 1.0 (perfect fit)
    /// - 4:3 image → ~0.84 (16% cropped)
    /// - 1:1 square → ~0.56 (44% cropped)
    /// - 2:1 panoramic → ~0.89 (11% cropped)
    public var fillVisibleFraction: Double {
        let screenAR = 16.0 / 9.0
        let imageAR = aspectRatio
        guard imageAR > 0, screenAR > 0 else { return 1.0 }
        return min(imageAR, screenAR) / max(imageAR, screenAR)
    }

    public init(
        id: String, title: String, artist: String, year: Int,
        medium: String, style: String, source: String, sourceUrl: String,
        license: String, orientation: Orientation, width: Int, height: Int,
        dominantColors: [String], mood: String, timeOfDay: String,
        imageUrl: String = "", remoteUrl: String? = nil, thumbnailUrl: String? = nil
    ) {
        self.id = id; self.title = title; self.artist = artist; self.year = year
        self.medium = medium; self.style = style; self.source = source
        self.sourceUrl = sourceUrl; self.license = license
        self.orientation = orientation; self.width = width; self.height = height
        self.dominantColors = dominantColors; self.mood = mood
        self.timeOfDay = timeOfDay; self.imageUrl = remoteUrl ?? imageUrl
        self.thumbnailUrl = thumbnailUrl
    }

    /// Returns a copy resolved to the supplied image source.
    ///
    /// - Parameter imageSource: Full-size and thumbnail URLs for this artwork.
    /// - Returns: A copy with the supplied URLs.
    public func applying(imageSource: ArtworkImageSource) -> Artwork {
        Artwork(
            id: id, title: title, artist: artist, year: year,
            medium: medium, style: style, source: source, sourceUrl: sourceUrl,
            license: license, orientation: orientation, width: width, height: height,
            dominantColors: dominantColors, mood: mood, timeOfDay: timeOfDay,
            imageUrl: imageSource.full, thumbnailUrl: imageSource.thumbnail
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, artist, year, medium, style, source, sourceUrl, license
        case orientation, width, height, dominantColors, mood, timeOfDay
        case imageUrl, remoteUrl, thumbnailUrl
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        artist = try container.decode(String.self, forKey: .artist)
        year = try container.decode(Int.self, forKey: .year)
        medium = try container.decode(String.self, forKey: .medium)
        style = try container.decode(String.self, forKey: .style)
        source = try container.decode(String.self, forKey: .source)
        sourceUrl = try container.decode(String.self, forKey: .sourceUrl)
        license = try container.decode(String.self, forKey: .license)
        orientation = try container.decode(Orientation.self, forKey: .orientation)
        width = try container.decode(Int.self, forKey: .width)
        height = try container.decode(Int.self, forKey: .height)
        dominantColors = try container.decode([String].self, forKey: .dominantColors)
        mood = try container.decode(String.self, forKey: .mood)
        timeOfDay = try container.decode(String.self, forKey: .timeOfDay)
        imageUrl = try container.decodeIfPresent(String.self, forKey: .remoteUrl)
            ?? container.decodeIfPresent(String.self, forKey: .imageUrl)
            ?? ""
        thumbnailUrl = try container.decodeIfPresent(String.self, forKey: .thumbnailUrl)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(artist, forKey: .artist)
        try container.encode(year, forKey: .year)
        try container.encode(medium, forKey: .medium)
        try container.encode(style, forKey: .style)
        try container.encode(source, forKey: .source)
        try container.encode(sourceUrl, forKey: .sourceUrl)
        try container.encode(license, forKey: .license)
        try container.encode(orientation, forKey: .orientation)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(dominantColors, forKey: .dominantColors)
        try container.encode(mood, forKey: .mood)
        try container.encode(timeOfDay, forKey: .timeOfDay)
        if !imageUrl.isEmpty {
            try container.encode(imageUrl, forKey: .imageUrl)
        }
        try container.encodeIfPresent(thumbnailUrl, forKey: .thumbnailUrl)
    }
}
