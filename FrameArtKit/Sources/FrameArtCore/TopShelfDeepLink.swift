import Foundation

// MARK: - Top Shelf Deep Link

/// The deep-link contract shared by the FrameArt app and its Top Shelf extension.
///
/// Selecting a panel in the Apple TV Home screen's Top Shelf has to launch the app
/// and immediately display the artwork that was tapped. tvOS delivers that intent
/// as a URL open, which means the extension (which builds the link) and the app
/// (which consumes it) must agree on a scheme, a host, and a payload format.
///
/// Both targets link `FrameArtCore`, so this is the natural home for that
/// agreement — duplicating the string literals across two modules is precisely how
/// deep links rot silently, with no compiler error and no crash, just a panel that
/// stops responding.
///
/// The canonical form is:
///
/// ```
/// frameart://artwork?id=met-436535
/// ```
///
/// - Important: ``scheme`` must stay in sync with the `CFBundleURLSchemes` entry
///   in the app target's `Info.plist`. tvOS will not route the URL without it.
public enum TopShelfDeepLink: Sendable {

    // MARK: Constants

    /// Custom URL scheme registered by the FrameArt app.
    public static let scheme = "frameart"

    /// Host component identifying an "open this artwork" request.
    public static let artworkHost = "artwork"

    /// Query-item name carrying the ``Artwork/id`` to display.
    public static let artworkIDQueryItem = "id"

    // MARK: - Building

    /// Builds the deep link that opens the app directly on a specific artwork.
    ///
    /// Percent-encoding is handled by `URLComponents`, so identifiers containing
    /// reserved characters round-trip correctly through ``artworkID(from:)``.
    ///
    /// - Parameter artworkID: The ``Artwork/id`` the app should display.
    /// - Returns: The deep link, or `nil` when `artworkID` is blank.
    public static func url(forArtworkID artworkID: String) -> URL? {
        let trimmed = artworkID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var components = URLComponents()
        components.scheme = scheme
        components.host = artworkHost
        components.queryItems = [URLQueryItem(name: artworkIDQueryItem, value: trimmed)]
        return components.url
    }

    // MARK: - Parsing

    /// Extracts the artwork identifier from an incoming deep link.
    ///
    /// Scheme and host are compared case-insensitively because URL schemes are
    /// case-insensitive by definition and the value that reaches `onOpenURL` is
    /// not guaranteed to preserve the casing the extension emitted.
    ///
    /// - Parameter url: The URL delivered to the app.
    /// - Returns: The requested ``Artwork/id``, or `nil` when `url` is not a
    ///   FrameArt artwork link.
    public static func artworkID(from url: URL) -> String? {
        guard
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.caseInsensitiveCompare(scheme) == .orderedSame,
            components.host?.caseInsensitiveCompare(artworkHost) == .orderedSame,
            let value = components.queryItems?
                .first(where: { $0.name == artworkIDQueryItem })?
                .value
        else {
            return nil
        }

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
