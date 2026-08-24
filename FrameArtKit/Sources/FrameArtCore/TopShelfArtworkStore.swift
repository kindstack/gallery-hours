import Foundation
import OSLog

/// Initialization failures for ``TopShelfArtworkStore``.
public enum TopShelfArtworkStoreError: Error, LocalizedError, Sendable {
    /// The requested isolated defaults suite could not be created.
    case defaultsSuiteUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .defaultsSuiteUnavailable(let name):
            "UserDefaults suite '\(name)' is unavailable."
        }
    }
}

/// Loads, caches, and refreshes artwork metadata used by the Top Shelf extension.
///
/// The store starts from a valid cache when one exists, otherwise it downloads
/// the published configuration. Tests may inject an initial fixture, but
/// production targets do not ship `images.json`. Cache and refresh failures are
/// logged and fall back to the newest configuration that has already been
/// validated; without any configuration, the extension returns no panels.
@available(macOS 12.0, tvOS 18.0, *)
public actor TopShelfArtworkStore {

    /// Asynchronous transport used to retrieve an artwork configuration.
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private static let logger = Logger(
        subsystem: "net.codekind.frameart.TopShelf",
        category: "ArtworkStore"
    )

    private let initialConfiguration: ArtworkImageConfiguration?
    private let schemaData: Data
    private let cacheURL: URL
    private let userDefaults: UserDefaults
    private let lastRefreshKey: String
    private let refreshInterval: TimeInterval
    private let refreshURL: URL
    private let now: @Sendable () -> Date
    private let fetch: Fetch

    /// Creates a Top Shelf artwork store.
    ///
    /// - Parameters:
    ///   - initialConfigurationData: Optional configuration fixture for tests.
    ///     Production passes `nil` because `images.json` is downloaded at runtime.
    ///   - schemaData: JSON Schema used to validate initial, cached, and fetched data.
    ///   - cacheURL: File URL where a last-known-good configuration is persisted.
    ///   - userDefaultsSuiteName: Optional isolated defaults suite. Pass `nil`
    ///     to use standard defaults in production.
    ///   - lastRefreshKey: Defaults key for the last successful refresh date.
    ///   - refreshInterval: Minimum interval between successful network refreshes.
    ///   - refreshURL: Endpoint that publishes the current configuration.
    ///   - now: Clock used for refresh throttling.
    ///   - fetch: Network transport used for refresh requests.
    /// - Throws: If the optional initial configuration fails schema validation
    ///   or decoding.
    public init(
        initialConfigurationData: Data? = nil,
        schemaData: Data,
        cacheURL: URL,
        userDefaultsSuiteName: String? = nil,
        lastRefreshKey: String,
        refreshInterval: TimeInterval = 30 * 24 * 60 * 60,
        refreshURL: URL = ArtworkImageConfiguration.productionURL,
        now: @escaping @Sendable () -> Date = Date.init,
        fetch: @escaping Fetch = { request in
            try await URLSession.shared.data(for: request)
        }
    ) throws {
        initialConfiguration = try initialConfigurationData.map {
            try ArtworkImageConfiguration.validated(data: $0, schemaData: schemaData)
        }
        self.schemaData = schemaData
        self.cacheURL = cacheURL
        if let userDefaultsSuiteName {
            guard let defaults = UserDefaults(suiteName: userDefaultsSuiteName) else {
                throw TopShelfArtworkStoreError.defaultsSuiteUnavailable(userDefaultsSuiteName)
            }
            userDefaults = defaults
        } else {
            userDefaults = .standard
        }
        self.lastRefreshKey = lastRefreshKey
        self.refreshInterval = max(0, refreshInterval)
        self.refreshURL = refreshURL
        self.now = now
        self.fetch = fetch
    }

    /// Resolves the newest valid artwork configuration available.
    ///
    /// Invalid caches and unsuccessful refreshes do not prevent Top Shelf from
    /// displaying any already-valid configuration. If no configuration has ever
    /// been cached or downloaded, an empty array is returned.
    ///
    /// - Returns: Artwork resolved from the newest valid configuration.
    public func loadResolvedArtworks() async -> [Artwork] {
        var active = loadCachedConfiguration() ?? initialConfiguration
        let currentDate = now()
        let lastRefresh = userDefaults.object(forKey: lastRefreshKey) as? Date
        let isRefreshDue = lastRefresh.map {
            currentDate.timeIntervalSince($0) >= refreshInterval
        } ?? true

        if isRefreshDue {
            do {
                active = try await refreshConfiguration(active: active)
                userDefaults.set(currentDate, forKey: lastRefreshKey)
            } catch {
                Self.logger.error("Top Shelf source refresh failed: \(error.localizedDescription)")
            }
        }

        return active?.resolving() ?? []
    }

    private func loadCachedConfiguration() -> ArtworkImageConfiguration? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: cacheURL.path) else {
            userDefaults.removeObject(forKey: lastRefreshKey)
            return nil
        }

        do {
            let data = try Data(contentsOf: cacheURL)
            let cached = try ArtworkImageConfiguration.validated(
                data: data,
                schemaData: schemaData
            )
            guard let cachedDate = cached.updatedAtDate else {
                removeCachedConfiguration()
                return nil
            }
            if let initialDate = initialConfiguration?.updatedAtDate,
               cachedDate < initialDate {
                removeCachedConfiguration()
                return nil
            }
            return cached
        } catch {
            Self.logger.error("Ignoring invalid Top Shelf source cache: \(error.localizedDescription)")
            removeCachedConfiguration()
            return nil
        }
    }

    private func refreshConfiguration(
        active: ArtworkImageConfiguration?
    ) async throws -> ArtworkImageConfiguration {
        var request = URLRequest(url: refreshURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30

        let (data, response) = try await fetch(request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let refreshed = try ArtworkImageConfiguration.validated(
            data: data,
            schemaData: schemaData
        )
        guard let refreshedDate = refreshed.updatedAtDate,
              active?.updatedAtDate.map({ refreshedDate >= $0 }) ?? true else {
            throw ArtworkImageConfigurationError.outdatedConfiguration
        }

        _ = refreshed.resolving()
        try FileManager.default.createDirectory(
            at: cacheURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: cacheURL, options: .atomic)
        return refreshed
    }

    private func removeCachedConfiguration() {
        userDefaults.removeObject(forKey: lastRefreshKey)
        guard FileManager.default.fileExists(atPath: cacheURL.path) else { return }

        do {
            try FileManager.default.removeItem(at: cacheURL)
        } catch {
            Self.logger.error("Unable to remove Top Shelf source cache: \(error.localizedDescription)")
        }
    }
}
