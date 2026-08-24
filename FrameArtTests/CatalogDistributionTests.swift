import Foundation
import FrameArtCore
@testable import FrameArtKit
import Testing

@Suite("Catalog Distribution")
struct CatalogDistributionTests {

    @Test("External published catalog validates against the bundled schema")
    func externalCatalogValidates() throws {
        let configuration = try ArtworkImageConfiguration.validated(
            data: Self.externalData(named: "images.json"),
            schemaData: Self.schemaData()
        )

        #expect(configuration.schemaVersion == 2)
        #expect(configuration.artworks.count == 149)
    }

    @Test("External schema stays synchronized with the bundled schema")
    func externalSchemaMatchesBundledSchema() throws {
        #expect(try Self.externalData(named: "images.schema.json") == Self.schemaData())
    }

    @Test("Unknown artwork metadata is accepted for forward compatibility")
    func unknownArtworkFieldValidates() throws {
        var object = try Self.configurationObject()
        var artworks = try #require(object["artworks"] as? [String: Any])
        var artwork = try #require(artworks["met-436535"] as? [String: Any])
        artwork["curatorialNote"] = "New metadata older clients ignore."
        artworks["met-436535"] = artwork
        object["artworks"] = artworks

        try Self.validate(object)
    }

    @Test("Unknown top-level metadata is accepted by policy")
    func unknownTopLevelFieldValidates() throws {
        var object = try Self.configurationObject()
        object["publisher"] = [
            "name": "FrameArt Catalog Publisher",
            "generatedAt": "2026-08-15T19:00:00Z"
        ]

        try Self.validate(object)
    }

    @Test("Relaxed artwork identifiers accept other sources but reject malformed keys")
    func relaxedArtworkIdentifierPattern() throws {
        var object = try Self.configurationObject()
        var artworks = try #require(object["artworks"] as? [String: Any])
        let sample = try #require(artworks["met-436535"] as? [String: Any])
        artworks["rijks-sk-c-5"] = sample
        object["artworks"] = artworks

        try Self.validate(object)

        artworks["bad key!"] = sample
        object["artworks"] = artworks
        #expect(throws: JSONSchemaValidationError.self) {
            try Self.validate(object)
        }
    }

    @Test("Breaking future schema versions are rejected")
    func futureBreakingSchemaVersionRejected() throws {
        var object = try Self.configurationObject()
        object["schemaVersion"] = 3

        #expect(throws: JSONSchemaValidationError.self) {
            try Self.validate(object)
        }
    }

    @Test("Protective schema constraints still reject unsafe payloads")
    func protectiveSchemaConstraints() throws {
        let base = try Self.configurationObject()

        var httpObject = base
        try Self.updateArtwork(in: &httpObject, id: "met-436535") { artwork in
            artwork["full"] = "http://example.com/full.jpg"
        }
        #expect(throws: JSONSchemaValidationError.self) {
            try Self.validate(httpObject)
        }

        var missingObject = base
        try Self.updateArtwork(in: &missingObject, id: "met-436535") { artwork in
            artwork.removeValue(forKey: "thumbnail")
        }
        #expect(throws: JSONSchemaValidationError.self) {
            try Self.validate(missingObject)
        }

        var colourObject = base
        try Self.updateArtwork(in: &colourObject, id: "met-436535") { artwork in
            artwork["dominantColors"] = ["#12GG45"]
        }
        #expect(throws: JSONSchemaValidationError.self) {
            try Self.validate(colourObject)
        }

        var emptyObject = base
        emptyObject["artworks"] = [String: Any]()
        #expect(throws: JSONSchemaValidationError.self) {
            try Self.validate(emptyObject)
        }
    }

    @Test("Catalog store starts empty without a cached configuration")
    @MainActor
    func offlineFirstLaunchStartsEmptyAndRefreshDue() throws {
        let context = try TestContext()
        defer { context.cleanUp() }

        let store = ArtworkCatalogStore(
            defaults: context.defaults,
            cacheDirectory: context.directoryURL
        )

        #expect(store.loadError == nil)
        #expect(store.artworks.isEmpty)
        #expect(store.refreshStatus == .idle)
        #expect(store.isRefreshDue())
    }

    private static func schemaData() throws -> Data {
        try ArtworkImageConfigurationResourceLoader.schemaData()
    }

    private static func configurationObject() throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: externalData(named: "images.json")) as? [String: Any])
    }

    private static func validate(_ object: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        _ = try ArtworkImageConfiguration.validated(data: data, schemaData: schemaData())
    }

    private static func updateArtwork(
        in object: inout [String: Any],
        id: String,
        mutate: (inout [String: Any]) -> Void
    ) throws {
        var artworks = try #require(object["artworks"] as? [String: Any])
        var artwork = try #require(artworks[id] as? [String: Any])
        mutate(&artwork)
        artworks[id] = artwork
        object["artworks"] = artworks
    }

    private static func externalData(named name: String) throws -> Data {
        try Data(
            contentsOf: repositoryRoot
                .appendingPathComponent("external", isDirectory: true)
                .appendingPathComponent(name, isDirectory: false)
        )
    }

    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private struct TestContext {
        let directoryURL: URL
        let defaults: UserDefaults
        let suiteName: String

        init() throws {
            let identifier = UUID().uuidString
            directoryURL = CatalogDistributionTests.repositoryRoot
                .appendingPathComponent(".build/CatalogDistributionTests-\(identifier)", isDirectory: true)
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true
            )
            suiteName = "CatalogDistributionTests.\(identifier)"
            defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.removePersistentDomain(forName: suiteName)
        }

        func cleanUp() {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directoryURL)
        }
    }
}
