import Foundation
import FrameArtCore
import Observation

// MARK: - Refresh State

/// Current state of the remote artwork-source refresh operation.
public enum ArtworkSourceRefreshStatus: Equatable, Sendable {
    case idle
    case refreshing
    case succeeded(Date)
    case failed(String)
}

/// Errors produced while downloading remote artwork image configuration.
public enum ArtworkSourceRefreshError: Error, LocalizedError, Sendable {
    case invalidResponse
    case httpError(statusCode: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            "The artwork source server returned an invalid response."
        case .httpError(let statusCode):
            "Artwork source refresh failed with HTTP status \(statusCode)."
        }
    }
}

// MARK: - Artwork Catalog Store

/// Shared source of resolved artwork metadata for every app view.
///
/// A validated last-known-good remote configuration is restored from disk when
/// present. Without a cache the store starts empty, which is a normal first-run
/// state until ``refreshIfNeeded(force:now:)`` downloads the published
/// configuration. Refresh checks run on first launch and after 30 days, while
/// Settings can force an immediate refresh.
@Observable
@MainActor
public final class ArtworkCatalogStore {

    /// Production image-configuration endpoint.
    public nonisolated static let defaultEndpoint = ArtworkImageConfiguration.productionURL

    /// Successful refresh interval.
    public nonisolated static let refreshInterval: TimeInterval = 30 * 24 * 60 * 60

    /// Resolved artworks currently available to the UI.
    public private(set) var artworks: [Artwork] = []

    /// Monotonically increasing value changed whenever resolved URLs are replaced.
    public private(set) var revision = 0

    /// Most recent successful remote refresh date.
    public private(set) var lastSuccessfulRefresh: Date?

    /// Current refresh operation state.
    public private(set) var refreshStatus: ArtworkSourceRefreshStatus = .idle

    /// Fatal schema or cache loading error, if any.
    public private(set) var loadError: String?

    private enum DefaultsKey {
        static let lastSuccessfulRefresh = "artworkSources.lastSuccessfulRefresh"
    }

    private let endpoint: URL
    private let bundle: Bundle?
    private let session: URLSession
    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let cacheURL: URL

    private var schemaData: Data?
    private var activeConfigurationDate: Date?

    /// Creates the shared artwork catalog store.
    ///
    /// - Parameters:
    ///   - endpoint: Published configuration endpoint.
    ///   - bundle: Preferred bundle containing the schema. Pass `nil` for
    ///     FrameArtCore package resources.
    ///   - session: URL session used for refreshes.
    ///   - defaults: Preference store for the successful refresh date.
    ///   - fileManager: File manager used for last-known-good persistence.
    ///   - cacheDirectory: Optional cache directory override, primarily for tests.
    public init(
        endpoint: URL = ArtworkCatalogStore.defaultEndpoint,
        bundle: Bundle? = nil,
        session: URLSession = .shared,
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        cacheDirectory: URL? = nil
    ) {
        self.endpoint = endpoint
        self.bundle = bundle
        self.session = session
        self.defaults = defaults
        self.fileManager = fileManager

        let directory = cacheDirectory ?? Self.defaultCacheDirectory(using: fileManager)
        self.cacheURL = directory.appendingPathComponent("images.json", isDirectory: false)
        self.lastSuccessfulRefresh = defaults.object(forKey: DefaultsKey.lastSuccessfulRefresh) as? Date

        loadCachedConfiguration()
    }

    /// Refreshes remote configuration when due or when explicitly forced.
    ///
    /// Failed downloads or validation never replace the active configuration.
    /// Only a fully validated and atomically persisted response advances the
    /// successful-refresh date.
    ///
    /// - Parameters:
    ///   - force: Bypasses the 30-day throttle when `true`.
    ///   - now: Current date, injectable for deterministic tests.
    /// - Returns: `true` when a new remote configuration was applied.
    @discardableResult
    public func refreshIfNeeded(force: Bool = false, now: Date = Date()) async -> Bool {
        guard force || isRefreshDue(at: now) else { return false }
        guard refreshStatus != .refreshing else { return false }
        guard let schemaData else {
            let error = ArtworkImageConfigurationError.resourceNotFound("images.schema.json")
            refreshStatus = .failed(error.localizedDescription)
            return false
        }

        refreshStatus = .refreshing

        do {
            var request = URLRequest(url: endpoint)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 30

            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()

            guard let httpResponse = response as? HTTPURLResponse else {
                throw ArtworkSourceRefreshError.invalidResponse
            }
            guard (200...299).contains(httpResponse.statusCode) else {
                throw ArtworkSourceRefreshError.httpError(statusCode: httpResponse.statusCode)
            }

            let configuration = try ArtworkImageConfiguration.validated(
                data: data,
                schemaData: schemaData
            )
            guard let configurationDate = configuration.updatedAtDate,
                  activeConfigurationDate.map({ configurationDate >= $0 }) ?? true else {
                throw ArtworkImageConfigurationError.outdatedConfiguration
            }
            let resolved = configuration.resolving()

            try fileManager.createDirectory(
                at: cacheURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: cacheURL, options: .atomic)

            artworks = resolved
            activeConfigurationDate = configurationDate
            revision &+= 1
            lastSuccessfulRefresh = now
            defaults.set(now, forKey: DefaultsKey.lastSuccessfulRefresh)
            refreshStatus = .succeeded(now)
            loadError = nil
            return true
        } catch is CancellationError {
            refreshStatus = .idle
            return false
        } catch {
            refreshStatus = .failed(error.localizedDescription)
            return false
        }
    }

    /// Returns whether the 30-day successful-refresh interval has elapsed.
    ///
    /// - Parameter date: Date at which the check occurs.
    /// - Returns: `true` on first launch or when the last success is at least 30 days old.
    public func isRefreshDue(at date: Date = Date()) -> Bool {
        guard let lastSuccessfulRefresh else { return true }
        return date.timeIntervalSince(lastSuccessfulRefresh) >= Self.refreshInterval
    }

    private func loadCachedConfiguration() {
        do {
            schemaData = try ArtworkImageConfigurationResourceLoader.schemaData(in: bundle)
            artworks = []
            activeConfigurationDate = nil
            loadError = nil
        } catch {
            loadError = error.localizedDescription
            refreshStatus = .failed(error.localizedDescription)
            return
        }

        guard fileManager.fileExists(atPath: cacheURL.path),
              let schemaData else {
            lastSuccessfulRefresh = nil
            defaults.removeObject(forKey: DefaultsKey.lastSuccessfulRefresh)
            return
        }

        do {
            let cachedData = try Data(contentsOf: cacheURL)
            let cachedConfiguration = try ArtworkImageConfiguration.validated(
                data: cachedData,
                schemaData: schemaData
            )
            guard let cachedDate = cachedConfiguration.updatedAtDate,
                  activeConfigurationDate.map({ cachedDate >= $0 }) ?? true else {
                discardCachedConfiguration()
                return
            }
            artworks = cachedConfiguration.resolving()
            activeConfigurationDate = cachedDate
        } catch {
            lastSuccessfulRefresh = nil
            defaults.removeObject(forKey: DefaultsKey.lastSuccessfulRefresh)
            refreshStatus = .failed("Cached artwork sources were invalid: \(error.localizedDescription)")
        }

    }

    private func discardCachedConfiguration() {
        lastSuccessfulRefresh = nil
        defaults.removeObject(forKey: DefaultsKey.lastSuccessfulRefresh)

        do {
            if fileManager.fileExists(atPath: cacheURL.path) {
                try fileManager.removeItem(at: cacheURL)
            }
        } catch {
            refreshStatus = .failed(
                "Outdated artwork-source cache could not be removed: \(error.localizedDescription)"
            )
        }
    }

    private static func defaultCacheDirectory(using fileManager: FileManager) -> URL {
        if let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            return caches.appendingPathComponent("net.codekind.frameart.sources", isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent("net.codekind.frameart.sources", isDirectory: true)
    }
}
