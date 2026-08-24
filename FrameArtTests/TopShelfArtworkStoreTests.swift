import Foundation
import FrameArtCore
import Testing

@Suite("Top Shelf Artwork Store")
struct TopShelfArtworkStoreTests {

    actor FetchStub {
        private let data: Data?
        private let statusCode: Int
        private let errorCode: URLError.Code?
        private(set) var requestCount = 0

        init(data: Data? = nil, statusCode: Int = 200, errorCode: URLError.Code? = nil) {
            self.data = data
            self.statusCode = statusCode
            self.errorCode = errorCode
        }

        func fetch(_ request: URLRequest) throws -> (Data, URLResponse) {
            requestCount += 1
            if let errorCode {
                throw URLError(errorCode)
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            return (data ?? Data(), response)
        }
    }

    @Test("Successful refresh supersedes initial data and persists the response")
    func successfulRefreshPersistsResponse() async throws {
        let context = try TestContext()
        defer { context.cleanUp() }
        let now = Date(timeIntervalSince1970: 2_000_000)
        let refreshedData = Self.configurationData(
            id: "remote",
            updatedAt: "2026-02-01T00:00:00Z"
        )
        let fetchStub = FetchStub(data: refreshedData)
        let store = try Self.makeStore(
            context: context,
            initialData: Self.configurationData(
                id: "initial",
                updatedAt: "2026-01-01T00:00:00Z"
            ),
            now: now,
            fetchStub: fetchStub
        )

        let artworks = await store.loadResolvedArtworks()

        #expect(artworks.map { $0.id } == ["remote"])
        #expect(try Data(contentsOf: context.cacheURL) == refreshedData)
        #expect(context.defaults.object(forKey: context.refreshKey) as? Date == now)
        #expect(await fetchStub.requestCount == 1)
    }

    @Test("Fresh cache is used without another network refresh")
    func freshCacheThrottlesRefresh() async throws {
        let context = try TestContext()
        defer { context.cleanUp() }
        let now = Date(timeIntervalSince1970: 2_000_000)
        let cachedData = Self.configurationData(
            id: "cached",
            updatedAt: "2026-02-01T00:00:00Z"
        )
        try cachedData.write(to: context.cacheURL)
        context.defaults.set(now.addingTimeInterval(-60), forKey: context.refreshKey)
        let fetchStub = FetchStub(errorCode: .notConnectedToInternet)
        let store = try Self.makeStore(
            context: context,
            initialData: Self.configurationData(
                id: "initial",
                updatedAt: "2026-01-01T00:00:00Z"
            ),
            now: now,
            fetchStub: fetchStub
        )

        let artworks = await store.loadResolvedArtworks()

        #expect(artworks.map { $0.id } == ["cached"])
        #expect(await fetchStub.requestCount == 0)
    }

    @Test("Network failure with no cache returns no artwork")
    func failedRefreshWithoutCacheReturnsNoArtwork() async throws {
        let context = try TestContext()
        defer { context.cleanUp() }
        let fetchStub = FetchStub(errorCode: .notConnectedToInternet)
        let store = try Self.makeStore(
            context: context,
            initialData: nil,
            now: Date(),
            fetchStub: fetchStub
        )

        let artworks = await store.loadResolvedArtworks()

        #expect(artworks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: context.cacheURL.path))
        #expect(context.defaults.object(forKey: context.refreshKey) == nil)
        #expect(await fetchStub.requestCount == 1)
    }

    @Test("HTTP error with no cache returns no artwork")
    func HTTPErrorWithoutCacheReturnsNoArtwork() async throws {
        let context = try TestContext()
        defer { context.cleanUp() }
        let fetchStub = FetchStub(statusCode: 503)
        let store = try Self.makeStore(
            context: context,
            initialData: nil,
            now: Date(),
            fetchStub: fetchStub
        )

        let artworks = await store.loadResolvedArtworks()

        #expect(artworks.isEmpty)
        #expect(context.defaults.object(forKey: context.refreshKey) == nil)
        #expect(await fetchStub.requestCount == 1)
    }

    @Test("Malformed cache is removed before using initial artwork")
    func malformedCacheIsRemoved() async throws {
        let context = try TestContext()
        defer { context.cleanUp() }
        try Data("not-json".utf8).write(to: context.cacheURL)
        context.defaults.set(Date(), forKey: context.refreshKey)
        let fetchStub = FetchStub(errorCode: .notConnectedToInternet)
        let store = try Self.makeStore(
            context: context,
            initialData: Self.configurationData(
                id: "initial",
                updatedAt: "2026-01-01T00:00:00Z"
            ),
            now: Date(),
            fetchStub: fetchStub
        )

        let artworks = await store.loadResolvedArtworks()

        #expect(artworks.map { $0.id } == ["initial"])
        #expect(!FileManager.default.fileExists(atPath: context.cacheURL.path))
        #expect(context.defaults.object(forKey: context.refreshKey) == nil)
    }

    @Test("Stale cache is removed before falling back to initial artwork")
    func staleCacheIsRemoved() async throws {
        let context = try TestContext()
        defer { context.cleanUp() }
        try Self.configurationData(
            id: "stale",
            updatedAt: "2025-01-01T00:00:00Z"
        ).write(to: context.cacheURL)
        context.defaults.set(Date(), forKey: context.refreshKey)
        let fetchStub = FetchStub(errorCode: .notConnectedToInternet)
        let store = try Self.makeStore(
            context: context,
            initialData: Self.configurationData(
                id: "initial",
                updatedAt: "2026-01-01T00:00:00Z"
            ),
            now: Date(),
            fetchStub: fetchStub
        )

        let artworks = await store.loadResolvedArtworks()

        #expect(artworks.map { $0.id } == ["initial"])
        #expect(!FileManager.default.fileExists(atPath: context.cacheURL.path))
        #expect(context.defaults.object(forKey: context.refreshKey) == nil)
        #expect(await fetchStub.requestCount == 1)
    }

    @Test("Outdated network configuration does not replace active artwork")
    func outdatedRefreshIsRejected() async throws {
        let context = try TestContext()
        defer { context.cleanUp() }
        let fetchStub = FetchStub(
            data: Self.configurationData(
                id: "outdated",
                updatedAt: "2025-01-01T00:00:00Z"
            )
        )
        let store = try Self.makeStore(
            context: context,
            initialData: Self.configurationData(
                id: "initial",
                updatedAt: "2026-01-01T00:00:00Z"
            ),
            now: Date(),
            fetchStub: fetchStub
        )

        let artworks = await store.loadResolvedArtworks()

        #expect(artworks.map { $0.id } == ["initial"])
        #expect(!FileManager.default.fileExists(atPath: context.cacheURL.path))
        #expect(context.defaults.object(forKey: context.refreshKey) == nil)
    }

    private static func makeStore(
        context: TestContext,
        initialData: Data?,
        now: Date,
        fetchStub: FetchStub
    ) throws -> TopShelfArtworkStore {
        try TopShelfArtworkStore(
            initialConfigurationData: initialData,
            schemaData: Data("{}".utf8),
            cacheURL: context.cacheURL,
            userDefaultsSuiteName: context.suiteName,
            lastRefreshKey: context.refreshKey,
            now: { now },
            fetch: { request in
                try await fetchStub.fetch(request)
            }
        )
    }

    private static func configurationData(id: String, updatedAt: String) -> Data {
        Data(
            """
            {
              "schemaVersion": 2,
              "updatedAt": "\(updatedAt)",
              "artworks": {
                "\(id)": {
                  "title": "Test Artwork",
                  "artist": "Test Artist",
                  "year": 2026,
                  "medium": "Oil on canvas",
                  "style": "Modern",
                  "source": "Test Museum",
                  "sourceUrl": "https://example.com/art/\(id)",
                  "license": "CC0",
                  "orientation": "landscape",
                  "width": 1920,
                  "height": 1080,
                  "dominantColors": ["#000000"],
                  "mood": "calm",
                  "timeOfDay": "day",
                  "full": "https://example.com/images/\(id).jpg",
                  "thumbnail": "https://example.com/images/\(id)-thumb.jpg"
                }
              }
            }
            """.utf8
        )
    }

    private struct TestContext {
        let directoryURL: URL
        let cacheURL: URL
        let defaults: UserDefaults
        let suiteName: String
        let refreshKey = "lastRefresh"

        init() throws {
            let identifier = UUID().uuidString
            directoryURL = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent(".build/TopShelfArtworkStoreTests-\(identifier)", isDirectory: true)
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true
            )
            cacheURL = directoryURL.appendingPathComponent("images.json")
            suiteName = "TopShelfArtworkStoreTests.\(identifier)"
            defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
        }

        func cleanUp() {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directoryURL)
        }
    }
}
