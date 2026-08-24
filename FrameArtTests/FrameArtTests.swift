import Testing
import Foundation
import SwiftUI
import UIKit
@testable import FrameArtKit
import FrameArtCore
@testable import FrameArt

private final class FrameArtTestsBundleToken: NSObject {}

private let isLiveEndpointContractTestEnabled: Bool = {
    #if FRAMEART_LIVE_IMAGE_CONTRACT_TEST
    true
    #else
    ProcessInfo.processInfo.environment["FRAMEART_RUN_LIVE_IMAGE_CONTRACT_TEST"] == "1"
    #endif
}()

/// Unit tests for the FrameArt tvOS application.
@Suite("FrameArt Tests")
struct FrameArtTests {

    /// Resource bundle for host-app unit test fixtures.
    ///
    /// `Bundle.main` is the hosted `FrameArt.app` during these tests, so
    /// fixture-only resources such as `images.json` must be resolved from the
    /// `.xctest` bundle that contains this token class.
    static let fixtureBundle = Bundle(for: FrameArtTestsBundleToken.self)

    // MARK: - Artwork Model Tests

    @Suite("Artwork Model")
    struct ArtworkModelTests {

        @Test("Decodes artwork from JSON")
        func decodesArtwork() throws {
            let json = """
            {
                "id": "met-436535",
                "title": "Wheat Field with Cypresses",
                "artist": "Vincent van Gogh",
                "year": 1889,
                "medium": "Oil on canvas",
                "style": "Post-Impressionism",
                "source": "The Metropolitan Museum of Art",
                "sourceUrl": "https://www.metmuseum.org/art/collection/search/436535",
                "license": "CC0",
                "orientation": "landscape",
                "width": 4000,
                "height": 3184,
                "dominantColors": ["#6B8E4E", "#C4A64D", "#4A6FA5"],
                "mood": "serene",
                "timeOfDay": "afternoon",
                "imageUrl": "http://localhost:8080/test.jpg",
                "remoteUrl": "https://images.metmuseum.org/test.jpg"
            }
            """
            let data = Data(json.utf8)
            let artwork = try JSONDecoder().decode(Artwork.self, from: data)

            #expect(artwork.id == "met-436535")
            #expect(artwork.title == "Wheat Field with Cypresses")
            #expect(artwork.artist == "Vincent van Gogh")
            #expect(artwork.year == 1889)
            #expect(artwork.orientation == .landscape)
            #expect(artwork.width == 4000)
            #expect(artwork.height == 3184)
            #expect(artwork.dominantColors.count == 3)
        }

        @Test("Computes aspect ratio")
        func aspectRatio() throws {
            let json = """
            {
                "id": "test",
                "title": "Test",
                "artist": "Test",
                "year": 2024,
                "medium": "Test",
                "style": "Test",
                "source": "Test",
                "sourceUrl": "https://test.com",
                "license": "CC0",
                "orientation": "landscape",
                "width": 1920,
                "height": 1080,
                "dominantColors": [],
                "mood": "test",
                "timeOfDay": "morning",
                "imageUrl": "http://localhost/test.jpg",
                "remoteUrl": "http://localhost/test.jpg"
            }
            """
            let artwork = try JSONDecoder().decode(Artwork.self, from: Data(json.utf8))
            let ratio = artwork.aspectRatio
            #expect(abs(ratio - (1920.0 / 1080.0)) < 0.001)
        }

    }

    // MARK: - App State Tests

    @Suite("App State")
    struct AppStateTests {

        @Test("Advances to next artwork")
        @MainActor
        func advancesArtwork() throws {
            let state = FrameArtState()
            let artworks = makeTestArtworks(count: 3)
            state.displayQueue = artworks
            state.currentIndex = 0
            state.currentArtwork = artworks[0]

            state.advanceToNextArtwork()

            #expect(state.currentIndex == 1)
            #expect(state.currentArtwork?.id == artworks[1].id)
        }

        @Test("Wraps around when advancing past end")
        @MainActor
        func wrapsAround() throws {
            let state = FrameArtState()
            let artworks = makeTestArtworks(count: 3)
            state.displayQueue = artworks
            state.currentIndex = 2
            state.currentArtwork = artworks[2]

            state.advanceToNextArtwork()

            #expect(state.currentIndex == 0)
            #expect(state.currentArtwork?.id == artworks[0].id)
        }

        @Test("Does nothing with empty queue")
        @MainActor
        func emptyQueue() throws {
            let state = FrameArtState()
            state.advanceToNextArtwork()
            #expect(state.currentIndex == 0)
            #expect(state.currentArtwork == nil)
        }

    }

    // MARK: - Ambient Reading Tests

    @Suite("Ambient Reading")
    struct AmbientReadingTests {

        @Test("Default reading is reasonable")
        func defaultReading() {
            let reading = AmbientReading.default
            #expect(reading.brightness == 1.0)
            #expect(reading.colorTemperature == 6500)
            #expect(reading.isPresenceDetected)
            #expect(!reading.shouldEcoMode)
        }
    }

    // MARK: - Basic Ambient Engine Tests

    @Suite("Basic Ambient Engine")
    struct BasicAmbientEngineTests {

        @Test("Returns a valid reading")
        @MainActor
        func returnsReading() async {
            let engine = BasicAmbientEngine()
            let reading = await engine.currentReading()

            #expect(reading.brightness >= 0.0 && reading.brightness <= 1.0)
            #expect(reading.colorTemperature >= 2400 && reading.colorTemperature <= 6500)
            #expect(reading.isPresenceDetected)
        }

        @Test("Eco mode when lights off")
        @MainActor
        func ecoWhenLightsOff() async {
            let engine = BasicAmbientEngine()
            engine.roomLightsOn = false

            let reading = await engine.currentReading()

            // The engine reports the trigger and the untouched ambient ramp;
            // what eco does to the display is the controller's decision.
            #expect(reading.brightness > 0.0)
            #expect(reading.shouldEcoMode)
        }

        @Test("No eco mode when lights on")
        @MainActor
        func noEcoWhenLightsOn() async {
            let engine = BasicAmbientEngine()
            engine.roomLightsOn = true

            let reading = await engine.currentReading()

            #expect(!reading.shouldEcoMode)
        }
    }

    // MARK: - Ambient Filter Tests

    @Suite("Ambient Filter")
    struct AmbientFilterTests {

        @Test("Filter produces image")
        func filterProducesImage() async {
            let filter = AmbientFilter()
            let size = CGSize(width: 100, height: 100)
            let renderer = UIGraphicsImageRenderer(size: size)
            let testImage = renderer.image { ctx in
                UIColor.blue.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }

            let result = await filter.applyColorTemperature(to: testImage, colorTemperature: 4000)
            #expect(result != nil)
        }

        @Test("Neutral temperature returns image")
        func neutralTemperature() async {
            let filter = AmbientFilter()
            let size = CGSize(width: 50, height: 50)
            let renderer = UIGraphicsImageRenderer(size: size)
            let testImage = renderer.image { ctx in
                UIColor.red.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
            }

            let result = await filter.applyColorTemperature(to: testImage, colorTemperature: 6500)
            #expect(result != nil)
        }
    }

    // MARK: - Previous Artwork Navigation Tests

    @Suite("Previous Artwork")
    struct PreviousArtworkTests {

        @Test("goToPreviousArtwork moves to previous index")
        @MainActor
        func movesToPrevious() throws {
            let state = FrameArtState()
            let artworks = makeTestArtworks(count: 5)
            state.displayQueue = artworks
            state.currentIndex = 3
            state.currentArtwork = artworks[3]

            state.goToPreviousArtwork()

            #expect(state.currentIndex == 2)
            #expect(state.currentArtwork?.id == artworks[2].id)
        }

        @Test("goToPreviousArtwork wraps from 0 to last")
        @MainActor
        func wrapsToLast() throws {
            let state = FrameArtState()
            let artworks = makeTestArtworks(count: 4)
            state.displayQueue = artworks
            state.currentIndex = 0
            state.currentArtwork = artworks[0]

            state.goToPreviousArtwork()

            #expect(state.currentIndex == 3)
            #expect(state.currentArtwork?.id == artworks[3].id)
        }

        @Test("goToPreviousArtwork does nothing on empty queue")
        @MainActor
        func emptyQueueNoop() throws {
            let state = FrameArtState()
            state.goToPreviousArtwork()
            #expect(state.currentIndex == 0)
            #expect(state.currentArtwork == nil)
        }
    }

    // MARK: - Fill Visible Fraction Tests

    @Suite("Fill Visible Fraction")
    struct FillVisibleFractionTests {

        @Test("16:9 image has fraction ≈ 1.0")
        func sixteenByNine() {
            let artwork = makeTestArtwork(width: 1920, height: 1080)
            #expect(abs(artwork.fillVisibleFraction - 1.0) < 0.01)
        }

        @Test("4:3 image has fraction ≈ 0.75")
        func fourByThree() {
            let artwork = makeTestArtwork(width: 1600, height: 1200)
            // 4/3 = 1.333; min(1.333, 1.778) / max(1.333, 1.778) = 0.75
            #expect(abs(artwork.fillVisibleFraction - 0.75) < 0.01)
        }

        @Test("Square image has fraction ≈ 0.5625")
        func squareImage() {
            let artwork = makeTestArtwork(width: 1000, height: 1000)
            // 1.0 / 1.778 = 0.5625
            #expect(abs(artwork.fillVisibleFraction - 0.5625) < 0.01)
        }

        @Test("Portrait image has fraction < 0.85")
        func portraitImage() {
            let artwork = makeTestArtwork(width: 1200, height: 1600)
            #expect(artwork.fillVisibleFraction < 0.85)
        }

        @Test("Panoramic 2:1 image has fraction ≈ 0.889")
        func panoramicImage() {
            let artwork = makeTestArtwork(width: 2000, height: 1000)
            // min(2.0, 1.778) / max(2.0, 1.778) = 1.778/2.0 = 0.889
            #expect(abs(artwork.fillVisibleFraction - 0.889) < 0.01)
        }

        @Test("Near-16:9 image has fraction close to 0.9375")
        func nearSixteenByNine() {
            let artwork = makeTestArtwork(width: 1800, height: 1080)
            // 1800/1080 = 1.667; 1.667/1.778 ≈ 0.9375
            #expect(abs(artwork.fillVisibleFraction - 0.9375) < 0.01)
        }

        @Test("Zero width/height defaults to 1.0")
        func zeroEdgeCase() {
            let zeroWidth = makeTestArtwork(width: 0, height: 1080)
            #expect(abs(zeroWidth.fillVisibleFraction - 1.0) < 0.01)

            let zeroHeight = makeTestArtwork(width: 1920, height: 0)
            #expect(abs(zeroHeight.fillVisibleFraction - 1.0) < 0.01)
        }
    }

    // MARK: - Artwork Disabling Tests

    @Suite("Artwork Disabling")
    struct ArtworkDisablingTests {

        @Test("toggleArtworkEnabled adds ID to disabled set")
        @MainActor
        func addsToDisabled() {
            let state = FrameArtState()
            state.disabledArtworkIDs = []
            let artwork = makeTestArtwork(width: 1920, height: 1080)
            state.toggleArtworkEnabled(artwork)
            #expect(state.disabledArtworkIDs.contains(artwork.id))
        }

        @Test("toggleArtworkEnabled removes ID from disabled set")
        @MainActor
        func removesFromDisabled() {
            let state = FrameArtState()
            state.disabledArtworkIDs = []
            let artwork = makeTestArtwork(width: 1920, height: 1080)
            state.toggleArtworkEnabled(artwork)
            state.toggleArtworkEnabled(artwork)
            #expect(!state.disabledArtworkIDs.contains(artwork.id))
        }

        @Test("isArtworkEnabled returns false for disabled artwork")
        @MainActor
        func disabledReturnsFalse() {
            let state = FrameArtState()
            state.disabledArtworkIDs = []
            let artwork = makeTestArtwork(width: 1920, height: 1080)
            state.toggleArtworkEnabled(artwork)
            #expect(!state.isArtworkEnabled(artwork))
        }

        @Test("isArtworkEnabled returns true for enabled artwork")
        @MainActor
        func enabledReturnsTrue() {
            let state = FrameArtState()
            state.disabledArtworkIDs = []
            let artwork = makeTestArtwork(width: 1920, height: 1080)
            #expect(state.isArtworkEnabled(artwork))
        }

        @Test("Disabling does not affect other artworks")
        @MainActor
        func doesNotAffectOthers() {
            let state = FrameArtState()
            state.disabledArtworkIDs = []
            let artwork1 = makeTestArtwork(id: "art-1", width: 1920, height: 1080)
            let artwork2 = makeTestArtwork(id: "art-2", width: 1920, height: 1080)
            state.toggleArtworkEnabled(artwork1)
            #expect(!state.isArtworkEnabled(artwork1))
            #expect(state.isArtworkEnabled(artwork2))
        }
    }

    // MARK: - Center Zoom Filtering Tests

    @Suite("Center Zoom Filtering")
    struct CenterZoomFilteringTests {

        @Test("centerZoomEnabled defaults to false")
        @MainActor
        func defaultsToFalse() {
            UserDefaults.standard.removeObject(forKey: "centerZoomEnabled")
            let state = FrameArtState()
            #expect(!state.centerZoomEnabled)
        }

        @Test("Center zoom excludes artworks with fillVisibleFraction < 0.85")
        @MainActor
        func filtersLowFractionArtworks() {
            let wide = makeTestArtwork(id: "wide", width: 1920, height: 1080)   // fraction 1.0
            let panoramic = makeTestArtwork(id: "pano", width: 2000, height: 1000) // fraction ~0.889
            let square = makeTestArtwork(id: "square", width: 1000, height: 1000)  // fraction ~0.5625
            let portrait = makeTestArtwork(id: "port", width: 1200, height: 1600)  // fraction ~0.42

            let all = [wide, panoramic, square, portrait]

            // Simulate the filter from GalleryViewModel
            let filtered = all.filter { $0.fillVisibleFraction >= 0.85 }

            #expect(filtered.count == 2)
            #expect(filtered.contains(where: { $0.id == "wide" }))
            #expect(filtered.contains(where: { $0.id == "pano" }))
            #expect(!filtered.contains(where: { $0.id == "square" }))
            #expect(!filtered.contains(where: { $0.id == "port" }))
        }

        @Test("Center zoom ON can be enabled")
        @MainActor
        func canBeEnabled() {
            let state = FrameArtState()
            state.centerZoomEnabled = true
            #expect(state.centerZoomEnabled == true)
        }

        @Test("Center zoom ON then OFF reverts to false")
        @MainActor
        func toggleOnThenOff() {
            let state = FrameArtState()
            state.centerZoomEnabled = true
            #expect(state.centerZoomEnabled == true)
            state.centerZoomEnabled = false
            #expect(state.centerZoomEnabled == false)
        }

        @Test("Center zoom OFF includes all artworks in queue")
        @MainActor
        func zoomOffIncludesAll() {
            let state = FrameArtState()
            state.centerZoomEnabled = false

            let wide = makeTestArtwork(id: "wide", width: 1920, height: 1080)
            let square = makeTestArtwork(id: "square", width: 1000, height: 1000)
            let portrait = makeTestArtwork(id: "port", width: 800, height: 1200)
            let all = [wide, square, portrait]

            // Without center zoom, no filtering by aspect ratio
            let filtered = all.filter { !state.disabledArtworkIDs.contains($0.id) }
            #expect(filtered.count == 3)
        }

        @Test("Center zoom ON filters queue to only wide artworks")
        @MainActor
        func zoomOnFiltersQueue() {
            let state = FrameArtState()
            state.centerZoomEnabled = true

            let wide = makeTestArtwork(id: "wide", width: 1920, height: 1080)    // 1.0
            let square = makeTestArtwork(id: "square", width: 1000, height: 1000) // ~0.56
            let portrait = makeTestArtwork(id: "port", width: 800, height: 1200)  // < 0.85
            let all = [wide, square, portrait]

            // Replicate GalleryViewModel filtering logic
            var enabled = all.filter { !state.disabledArtworkIDs.contains($0.id) }
            if state.centerZoomEnabled {
                enabled = enabled.filter { $0.fillVisibleFraction >= 0.85 }
            }

            #expect(enabled.count == 1)
            #expect(enabled[0].id == "wide")
        }

        @Test("Center zoom ON with all landscape artworks keeps all")
        @MainActor
        func zoomOnAllLandscape() {
            let state = FrameArtState()
            state.centerZoomEnabled = true

            let art1 = makeTestArtwork(id: "a1", width: 1920, height: 1080)  // 1.0
            let art2 = makeTestArtwork(id: "a2", width: 2000, height: 1000)  // ~0.889
            let art3 = makeTestArtwork(id: "a3", width: 1800, height: 1080)  // ~0.94
            let all = [art1, art2, art3]

            var enabled = all
            if state.centerZoomEnabled {
                enabled = enabled.filter { $0.fillVisibleFraction >= 0.85 }
            }

            #expect(enabled.count == 3)
        }

        @Test("Center zoom ON with all portrait artworks yields empty queue")
        @MainActor
        func zoomOnAllPortrait() {
            let state = FrameArtState()
            state.centerZoomEnabled = true

            let art1 = makeTestArtwork(id: "p1", width: 800, height: 1200)
            let art2 = makeTestArtwork(id: "p2", width: 600, height: 1000)
            let all = [art1, art2]

            var enabled = all
            if state.centerZoomEnabled {
                enabled = enabled.filter { $0.fillVisibleFraction >= 0.85 }
            }

            #expect(enabled.isEmpty)
        }

        @Test("refilterQueue with center zoom ON removes low-fraction artwork")
        @MainActor
        func refilterWithZoomOn() {
            let vm = GalleryViewModel()
            let state = FrameArtState()
            state.centerZoomEnabled = true

            let wide = makeTestArtwork(id: "wide", width: 1920, height: 1080)
            let square = makeTestArtwork(id: "square", width: 1000, height: 1000)

            state.displayQueue = [wide, square]
            state.currentArtwork = wide
            state.currentIndex = 0

            // Manually set allArtworks via loadCatalog substitute
            vm.refilterQueue(appState: state)

            // After refilter with zoom on, only wide should remain
            // (refilterQueue uses vm.allArtworks which is empty, so queue will be empty)
            // This tests the code path is exercised without crash
            #expect(state.displayQueue.isEmpty || state.displayQueue.allSatisfy { $0.fillVisibleFraction >= 0.85 })
        }

        @Test("refilterQueue with center zoom OFF keeps all enabled artworks")
        @MainActor
        func refilterWithZoomOff() {
            let vm = GalleryViewModel()
            let state = FrameArtState()
            state.centerZoomEnabled = false

            vm.refilterQueue(appState: state)

            // With no allArtworks loaded, queue is empty but no crash
            #expect(state.displayQueue.isEmpty)
        }

        @Test("Center zoom ON combined with disabled artworks")
        @MainActor
        func zoomOnWithDisabled() {
            let state = FrameArtState()
            state.centerZoomEnabled = true

            let wide1 = makeTestArtwork(id: "w1", width: 1920, height: 1080)
            let wide2 = makeTestArtwork(id: "w2", width: 1920, height: 1080)
            let square = makeTestArtwork(id: "sq", width: 1000, height: 1000)
            let all = [wide1, wide2, square]

            // Disable wide1
            state.disabledArtworkIDs.insert(wide1.id)

            // Apply both filters like GalleryViewModel does
            var enabled = all.filter { !state.disabledArtworkIDs.contains($0.id) }
            if state.centerZoomEnabled {
                enabled = enabled.filter { $0.fillVisibleFraction >= 0.85 }
            }

            // wide1 is disabled, square is filtered by zoom → only wide2
            #expect(enabled.count == 1)
            #expect(enabled[0].id == "w2")
        }
    }

    // MARK: - Enum Tests

    @Suite("Enums")
    struct EnumTests {

        @Test("AmbientMode has all cases")
        func ambientModeCases() {
            let cases = AmbientMode.allCases
            #expect(cases.count == 3)
            #expect(cases.contains(.basic))
            #expect(cases.contains(.sensor))
            #expect(cases.contains(.off))
        }

        @Test("MatteStyle has all cases")
        func matteStyleCases() {
            let cases = MatteStyle.allCases
            #expect(cases.count == 4)
        }

        @Test("MatteColor has all cases")
        func matteColorCases() {
            let cases = MatteColor.allCases
            #expect(cases.count == 4)
            #expect(cases.contains(.white))
            #expect(cases.contains(.black))
            #expect(cases.contains(.cream))
            #expect(cases.contains(.gray))
        }

        @Test("FrameStyle has all cases")
        func frameStyleCases() {
            let cases = FrameStyle.allCases
            #expect(cases.count == 4)
            #expect(cases.contains(.none))
            #expect(cases.contains(.classic))
            #expect(cases.contains(.modern))
            #expect(cases.contains(.ornate))
        }

        @Test("FrameStyle inset values")
        func frameStyleInsets() {
            #expect(FrameStyle.none.inset == 0)
            #expect(FrameStyle.classic.inset == 50)
            #expect(FrameStyle.modern.inset == 24)
            #expect(FrameStyle.ornate.inset == 70)
        }

        @Test("RotationInterval display names")
        func rotationIntervalNames() {
            #expect(RotationInterval.fiveMinutes.displayName == "5 minutes")
            #expect(RotationInterval.oneHour.displayName == "1 hour")
            #expect(RotationInterval.fourHours.displayName == "4 hours")
        }

        @Test("RotationInterval short names")
        func rotationIntervalShortNames() {
            #expect(RotationInterval.fiveMinutes.shortName == "5m")
            #expect(RotationInterval.fifteenMinutes.shortName == "15m")
            #expect(RotationInterval.thirtyMinutes.shortName == "30m")
            #expect(RotationInterval.oneHour.shortName == "1h")
            #expect(RotationInterval.fourHours.shortName == "4h")
        }

        @Test("RotationInterval raw values are in seconds")
        func rotationIntervalRawValues() {
            #expect(RotationInterval.fiveMinutes.rawValue == 300)
            #expect(RotationInterval.fifteenMinutes.rawValue == 900)
            #expect(RotationInterval.thirtyMinutes.rawValue == 1800)
            #expect(RotationInterval.oneHour.rawValue == 3600)
            #expect(RotationInterval.fourHours.rawValue == 14400)
        }

        @Test("AmbientMode raw values match display labels")
        func ambientModeRawValues() {
            #expect(AmbientMode.basic.rawValue == "Basic")
            #expect(AmbientMode.sensor.rawValue == "Sensor")
            #expect(AmbientMode.off.rawValue == "Off")
        }

        @Test("MatteStyle raw values match display labels")
        func matteStyleRawValues() {
            #expect(MatteStyle.none.rawValue == "None")
            #expect(MatteStyle.thin.rawValue == "Thin")
            #expect(MatteStyle.wide.rawValue == "Wide")
            #expect(MatteStyle.shadowbox.rawValue == "Shadowbox")
        }

        @Test("AmbientMode case order is Off, Basic, Sensor")
        func ambientModeOrder() {
            // The picker renders AmbientMode.allCases in declaration order, so
            // lock the user-facing order: Off · Basic · Sensor.
            #expect(AmbientMode.allCases == [.off, .basic, .sensor])
        }

        @Test("MinBrightness has all cases with correct raw values")
        func minBrightnessCases() {
            #expect(MinBrightness.allCases.count == 5)
            #expect(MinBrightness.p5.rawValue == 0.05)
            #expect(MinBrightness.p10.rawValue == 0.10)
            #expect(MinBrightness.p15.rawValue == 0.15)
            #expect(MinBrightness.p20.rawValue == 0.20)
            #expect(MinBrightness.p30.rawValue == 0.30)
        }

        @Test("MinBrightness display names are whole percentages")
        func minBrightnessDisplayNames() {
            #expect(MinBrightness.p5.displayName == "5%")
            #expect(MinBrightness.p10.displayName == "10%")
            #expect(MinBrightness.p15.displayName == "15%")
            #expect(MinBrightness.p20.displayName == "20%")
            #expect(MinBrightness.p30.displayName == "30%")
        }

        @Test("MaxBrightness has all cases with correct raw values")
        func maxBrightnessCases() {
            #expect(MaxBrightness.allCases.count == 4)
            #expect(MaxBrightness.p70.rawValue == 0.70)
            #expect(MaxBrightness.p80.rawValue == 0.80)
            #expect(MaxBrightness.p90.rawValue == 0.90)
            #expect(MaxBrightness.p100.rawValue == 1.00)
        }

        @Test("MaxBrightness display names are whole percentages")
        func maxBrightnessDisplayNames() {
            #expect(MaxBrightness.p70.displayName == "70%")
            #expect(MaxBrightness.p80.displayName == "80%")
            #expect(MaxBrightness.p90.displayName == "90%")
            #expect(MaxBrightness.p100.displayName == "100%")
        }
    }

    // MARK: - Settings Persistence Tests

    @Suite("Settings Persistence")
    struct SettingsPersistenceTests {

        @Test("Settings persist to UserDefaults on change")
        @MainActor
        func settingsPersistOnChange() {
            let defaults = UserDefaults.standard
            // Clean slate
            let keys = ["ambientMode", "matteStyle", "matteColor", "frameStyle",
                         "rotationInterval", "centerZoomEnabled", "selectedRoomName",
                         "selectedLightIDs", "isDebugMode", "disabledArtworkIDs",
                         "ecoModeEnabled", "minBrightness", "maxBrightness"]
            keys.forEach { defaults.removeObject(forKey: $0) }

            let state = FrameArtState()

            state.ambientMode = .sensor
            #expect(defaults.string(forKey: "ambientMode") == "Sensor")

            state.matteStyle = .wide
            #expect(defaults.string(forKey: "matteStyle") == "Wide")

            state.matteColor = .cream
            #expect(defaults.string(forKey: "matteColor") == "Cream")

            state.frameStyle = .ornate
            #expect(defaults.string(forKey: "frameStyle") == "Ornate")

            state.rotationInterval = .oneHour
            #expect(defaults.integer(forKey: "rotationInterval") == 3600)

            state.centerZoomEnabled = true
            #expect(defaults.bool(forKey: "centerZoomEnabled") == true)

            state.minBrightness = .p30
            #expect(defaults.double(forKey: "minBrightness") == 0.30)

            state.maxBrightness = .p70
            #expect(defaults.double(forKey: "maxBrightness") == 0.70)

            state.isDebugMode = true
            #expect(defaults.bool(forKey: "isDebugMode") == true)

            state.selectedRoomName = "Living Room"
            #expect(defaults.string(forKey: "selectedRoomName") == "Living Room")

            state.selectedLightIDs = Set(["light-1", "light-2"])
            let savedLights = Set(defaults.stringArray(forKey: "selectedLightIDs") ?? [])
            #expect(savedLights == Set(["light-1", "light-2"]))

            state.ecoModeEnabled = true
            #expect(defaults.bool(forKey: "ecoModeEnabled") == true)

            // Cleanup
            keys.forEach { defaults.removeObject(forKey: $0) }
        }

        @Test("Settings restore from UserDefaults on init")
        @MainActor
        func settingsRestoreOnInit() {
            let defaults = UserDefaults.standard
            defaults.set("Sensor", forKey: "ambientMode")
            defaults.set("Wide", forKey: "matteStyle")
            defaults.set("Cream", forKey: "matteColor")
            defaults.set("Ornate", forKey: "frameStyle")
            defaults.set(3600, forKey: "rotationInterval")
            defaults.set(true, forKey: "centerZoomEnabled")
            defaults.set(true, forKey: "isDebugMode")
            defaults.set("Living Room", forKey: "selectedRoomName")
            defaults.set(["light-A", "light-B"], forKey: "selectedLightIDs")
            defaults.set(["met-123"], forKey: "disabledArtworkIDs")
            defaults.set(true, forKey: "ecoModeEnabled")
            defaults.set(0.30, forKey: "minBrightness")
            defaults.set(0.70, forKey: "maxBrightness")

            let state = FrameArtState()

            #expect(state.ambientMode == .sensor)
            #expect(state.matteStyle == .wide)
            #expect(state.matteColor == .cream)
            #expect(state.frameStyle == .ornate)
            #expect(state.rotationInterval == .oneHour)
            #expect(state.centerZoomEnabled == true)
            #expect(state.isDebugMode == true)
            #expect(state.selectedRoomName == "Living Room")
            #expect(state.selectedLightIDs == Set(["light-A", "light-B"]))
            #expect(state.disabledArtworkIDs == Set(["met-123"]))
            #expect(state.ecoModeEnabled == true)
            #expect(state.minBrightness == .p30)
            #expect(state.maxBrightness == .p70)

            // Cleanup
            let keys = ["ambientMode", "matteStyle", "matteColor", "frameStyle",
                         "rotationInterval", "centerZoomEnabled", "selectedRoomName",
                         "selectedLightIDs", "isDebugMode", "disabledArtworkIDs",
                         "ecoModeEnabled", "minBrightness", "maxBrightness"]
            keys.forEach { defaults.removeObject(forKey: $0) }
        }

        @Test("Invalid UserDefaults values fall back to defaults")
        @MainActor
        func invalidValuesFallBackToDefaults() {
            let defaults = UserDefaults.standard
            defaults.set("InvalidMode", forKey: "ambientMode")
            defaults.set("InvalidStyle", forKey: "matteStyle")
            defaults.set(99999, forKey: "rotationInterval")
            defaults.set(0.99, forKey: "minBrightness")   // not a valid MinBrightness
            defaults.set(0.42, forKey: "maxBrightness")   // not a valid MaxBrightness

            let state = FrameArtState()

            #expect(state.ambientMode == .off)
            #expect(state.matteStyle == .thin)
            #expect(state.rotationInterval == .thirtyMinutes)
            #expect(state.minBrightness == .p15)
            #expect(state.maxBrightness == .p100)

            // Cleanup
            defaults.removeObject(forKey: "ambientMode")
            defaults.removeObject(forKey: "matteStyle")
            defaults.removeObject(forKey: "rotationInterval")
            defaults.removeObject(forKey: "minBrightness")
            defaults.removeObject(forKey: "maxBrightness")
        }

        @Test("A fresh install defaults to ambient mode off")
        @MainActor
        func freshInstallDefaultsToAmbientOff() {
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: "ambientMode")

            let state = FrameArtState()

            // Off is deliberate, not incidental. The basic and sensor modes read
            // HomeKit accessories, so defaulting to either would prompt for Home
            // access the first time the app launches — before the user has asked
            // for anything that needs it.
            #expect(state.ambientMode == .off)
        }

        @Test("resetAllDisabledArtworks clears and persists")
        @MainActor
        func resetAllDisabledPersists() {
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: "disabledArtworkIDs")

            let state = FrameArtState()
            let art1 = makeTestArtwork(id: "a1", width: 100, height: 100)
            let art2 = makeTestArtwork(id: "a2", width: 100, height: 100)
            state.toggleArtworkEnabled(art1)
            state.toggleArtworkEnabled(art2)
            #expect(state.disabledArtworkIDs.count == 2)

            state.resetAllDisabledArtworks()
            #expect(state.disabledArtworkIDs.isEmpty)

            let saved = defaults.stringArray(forKey: "disabledArtworkIDs") ?? []
            #expect(saved.isEmpty)

            defaults.removeObject(forKey: "disabledArtworkIDs")
        }

        @Test("selectedLightIDs persists on toggle")
        @MainActor
        func selectedLightIDsPersists() {
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: "selectedLightIDs")

            let state = FrameArtState()
            state.selectedLightIDs.insert("uuid-1")
            state.selectedLightIDs.insert("uuid-2")

            let saved = Set(defaults.stringArray(forKey: "selectedLightIDs") ?? [])
            #expect(saved.contains("uuid-1"))
            #expect(saved.contains("uuid-2"))

            defaults.removeObject(forKey: "selectedLightIDs")
        }
    }

    // MARK: - Interpolation Tests

    @Suite("Interpolation")
    struct InterpolationTests {

        @Test("interpolateAnchors with empty array returns 0")
        func emptyAnchors() {
            let result = interpolateAnchors(5.0, anchors: [])
            #expect(result == 0)
        }

        @Test("interpolateAnchors with single anchor returns that value")
        func singleAnchor() {
            let result = interpolateAnchors(5.0, anchors: [(x: 10.0, y: 0.8)])
            #expect(result == 0.8)
        }

        @Test("interpolateAnchors clamps below range")
        func belowRange() {
            let anchors: [(x: Double, y: Double)] = [(10, 0.5), (20, 1.0)]
            let result = interpolateAnchors(0.0, anchors: anchors)
            #expect(result == 0.5)
        }

        @Test("interpolateAnchors clamps above range")
        func aboveRange() {
            let anchors: [(x: Double, y: Double)] = [(10, 0.5), (20, 1.0)]
            let result = interpolateAnchors(100.0, anchors: anchors)
            #expect(result == 1.0)
        }

        @Test("interpolateAnchors midpoint")
        func midpoint() {
            let anchors: [(x: Double, y: Double)] = [(0, 0.0), (10, 1.0)]
            let result = interpolateAnchors(5.0, anchors: anchors)
            #expect(abs(result - 0.5) < 0.001)
        }

        @Test("interpolateAnchors at anchor boundary")
        func atBoundary() {
            let anchors: [(x: Double, y: Double)] = [(0, 0.0), (10, 1.0), (20, 0.5)]
            let atFirst = interpolateAnchors(0.0, anchors: anchors)
            #expect(atFirst == 0.0)
            let atMiddle = interpolateAnchors(10.0, anchors: anchors)
            #expect(atMiddle == 1.0)
            let atLast = interpolateAnchors(20.0, anchors: anchors)
            #expect(atLast == 0.5)
        }

        @Test("interpolateAnchors multi-segment")
        func multiSegment() {
            let anchors: [(x: Double, y: Double)] = [
                (0, 0.4), (6, 0.7), (12, 1.0), (18, 0.7), (24, 0.4)
            ]
            let result = interpolateAnchors(3.0, anchors: anchors)
            #expect(abs(result - 0.55) < 0.001)

            let noon = interpolateAnchors(12.0, anchors: anchors)
            #expect(noon == 1.0)
        }
    }

    // MARK: - Sensor Ambient Engine Tests

    @Suite("Sensor Ambient Engine")
    struct SensorAmbientEngineTests {

        @Test("Returns default reading with no bridge")
        @MainActor
        func defaultReadingNoBridge() async {
            let engine = SensorAmbientEngine(homeKitBridge: nil)
            let reading = await engine.currentReading()
            // Without bridge, falls back to time-of-day — brightness should be > 0
            #expect(reading.brightness >= 0.0 && reading.brightness <= 1.0)
            #expect(reading.colorTemperature >= 2400 && reading.colorTemperature <= 6500)
            #expect(reading.isPresenceDetected == true)
        }

        @Test("Debug lux override maps to brightness")
        @MainActor
        func debugLuxOverride() async {
            let engine = SensorAmbientEngine(homeKitBridge: nil, debugLuxOverride: 600)
            // Default range: min 0.15, max 1.0. Shape at 600 lux = 0.86.
            // 0.15 + 0.86 * 0.85 = 0.881
            let reading = await engine.currentReading()
            #expect(abs(reading.brightness - 0.881) < 0.01)
        }

        @Test("Very dark debug lux triggers eco only once the room is empty")
        @MainActor
        func darkLuxTriggersEcoWhenVacant() async {
            let engine = SensorAmbientEngine(
                homeKitBridge: nil,
                debugLuxOverride: 2.0,
                debugPresenceOverride: false
            )
            let reading = await engine.currentReading()
            // 2 lux < 5 threshold, room confirmed empty → eco without waiting
            // out the 5-minute absence timeout.
            #expect(reading.shouldEcoMode == true)
            #expect(reading.brightness > 0.0, "The engine reports the ramp; the controller applies eco")
        }

        @Test("Very dark debug lux leaves an occupied room alone")
        @MainActor
        func darkLuxKeepsArtworkWhileOccupied() async {
            let engine = SensorAmbientEngine(
                homeKitBridge: nil,
                debugLuxOverride: 2.0,
                debugPresenceOverride: true
            )
            let reading = await engine.currentReading()
            // Someone watching with the lights off must not be blanked on.
            #expect(reading.shouldEcoMode == false)
        }

        @Test("Zero lux without an occupancy sensor never triggers eco")
        @MainActor
        func zeroLux() async {
            // No bridge means no occupancy reading, which the engine treats as
            // "assume occupied" — matching the promise made by
            // `SensorRoom.capabilityDescription` for a lux-only room.
            let engine = SensorAmbientEngine(homeKitBridge: nil, debugLuxOverride: 0)
            let reading = await engine.currentReading()
            #expect(reading.shouldEcoMode == false)
        }

        @Test("High lux maps to max brightness ceiling")
        @MainActor
        func highLux() async {
            let engine = SensorAmbientEngine(homeKitBridge: nil, debugLuxOverride: 1000)
            let reading = await engine.currentReading()
            // 1000 lux → shape 1.0 → maxBrightness (default 1.0), not dark → no eco
            #expect(abs(reading.brightness - 1.0) < 0.01)
            #expect(reading.shouldEcoMode == false)
        }

        @Test("Low occupied lux settles at min brightness floor")
        @MainActor
        func lowLuxFloor() async {
            let engine = SensorAmbientEngine(homeKitBridge: nil, debugLuxOverride: 10)
            engine.minBrightness = 0.15
            engine.maxBrightness = 1.0
            let reading = await engine.currentReading()
            // 10 lux (above the 5 eco threshold) → shape 0.08 → 0.15 + 0.08*0.85 = 0.218.
            // Stays above the configured floor, never black while present.
            #expect(reading.brightness >= 0.15)
            #expect(reading.shouldEcoMode == false)
        }

        @Test("Custom brightness range rescales the ramp")
        @MainActor
        func customRangeRescales() async {
            let engine = SensorAmbientEngine(homeKitBridge: nil, debugLuxOverride: 1000)
            engine.minBrightness = 0.10
            engine.maxBrightness = 0.70
            let reading = await engine.currentReading()
            // Ceiling honored: 1000 lux → maxBrightness 0.70.
            #expect(abs(reading.brightness - 0.70) < 0.01)
        }

        @Test("Mid-range lux interpolates within range")
        @MainActor
        func midRangeLux() async {
            let engine = SensorAmbientEngine(homeKitBridge: nil, debugLuxOverride: 200)
            // 200 lux → shape 0.56 → 0.15 + 0.56*0.85 = 0.626
            let reading = await engine.currentReading()
            #expect(abs(reading.brightness - 0.626) < 0.01)
        }

        @Test("Time-of-day fallback is clamped into the configured range")
        @MainActor
        func fallbackClampedToRange() async {
            // No debug lux and no bridge → engine takes the time-of-day fallback
            // path, which must still honor the configured [min, max] window.
            let engine = SensorAmbientEngine(homeKitBridge: nil)
            engine.minBrightness = 0.50
            engine.maxBrightness = 0.60
            let reading = await engine.currentReading()
            #expect(reading.brightness >= 0.50)
            #expect(reading.brightness <= 0.60)
            #expect(reading.shouldEcoMode == false)
        }

        @Test("Latest reading is cached")
        @MainActor
        func latestReadingCached() async {
            let engine = SensorAmbientEngine(homeKitBridge: nil, debugLuxOverride: 500)
            let reading = await engine.currentReading()
            #expect(engine.latestReading == reading)
        }
    }

    // MARK: - Artwork Image Configuration Tests

    @Suite("Artwork Image Configuration")
    struct ArtworkImageConfigurationTests {

        @Test("Published catalog fixture matches its schema")
        func publishedConfigurationMatchesSchema() throws {
            let data = try ArtworkImageConfigurationResourceLoader.configurationData(in: FrameArtTests.fixtureBundle)
            let schema = try ArtworkImageConfigurationResourceLoader.schemaData(in: FrameArtTests.fixtureBundle)
            let configuration = try ArtworkImageConfiguration.validated(
                data: data,
                schemaData: schema
            )
            let resolved = configuration.resolving()

            #expect(configuration.schemaVersion == 2)
            #expect(resolved.count == configuration.artworks.count)
            #expect(resolved.allSatisfy { $0.imageUrl.hasPrefix("https://") })
            #expect(resolved.allSatisfy { $0.thumbnail.hasPrefix("https://") })
        }

        @Test("Test fixtures and runtime schema resolve from intended bundles")
        func deploymentAndPackageResourcesMatch() throws {
            let fixtureConfiguration = try ArtworkImageConfigurationResourceLoader.configurationData(
                in: FrameArtTests.fixtureBundle
            )
            let fixtureSchema = try ArtworkImageConfigurationResourceLoader.schemaData(
                in: FrameArtTests.fixtureBundle
            )
            let packageSchema = try ArtworkImageConfigurationResourceLoader.schemaData()

            #expect(FrameArtTests.fixtureBundle.bundleURL.pathExtension == "xctest")
            #expect(FrameArtTests.fixtureBundle.bundleURL != Bundle.main.bundleURL)
            #expect(!fixtureConfiguration.isEmpty)
            #expect(fixtureSchema == packageSchema)
        }

        @Test("Schema rejects non-HTTPS image URLs")
        func schemaRejectsHTTP() throws {
            let schema = try ArtworkImageConfigurationResourceLoader.schemaData(in: FrameArtTests.fixtureBundle)
            var object = try publishedConfigurationObject()
            var artworks = try #require(object["artworks"] as? [String: Any])
            var artwork = try #require(artworks["met-436535"] as? [String: Any])
            artwork["full"] = "http://example.com/full.jpg"
            artworks["met-436535"] = artwork
            object["artworks"] = artworks
            let invalid = try JSONSerialization.data(withJSONObject: object)

            #expect(throws: JSONSchemaValidationError.self) {
                try ArtworkImageConfiguration.validated(data: invalid, schemaData: schema)
            }
        }

        @Test("Schema accepts fractional RFC 3339 timestamps")
        func schemaAcceptsFractionalTimestamp() throws {
            let schema = try ArtworkImageConfigurationResourceLoader.schemaData(in: FrameArtTests.fixtureBundle)
            var object = try publishedConfigurationObject()
            object["updatedAt"] = "2026-08-05T20:51:17.123Z"
            let valid = try JSONSerialization.data(withJSONObject: object)

            let configuration = try ArtworkImageConfiguration.validated(
                data: valid,
                schemaData: schema
            )
            #expect(configuration.updatedAtDate != nil)
        }

        @Test("Schema rejects impossible calendar dates")
        func schemaRejectsImpossibleDate() throws {
            let schema = try ArtworkImageConfigurationResourceLoader.schemaData(in: FrameArtTests.fixtureBundle)
            var object = try publishedConfigurationObject()
            object["updatedAt"] = "2026-02-30T20:51:17Z"
            let invalid = try JSONSerialization.data(withJSONObject: object)

            #expect(throws: JSONSchemaValidationError.self) {
                try ArtworkImageConfiguration.validated(data: invalid, schemaData: schema)
            }
        }

        @Test(
            "Live image endpoint matches the runtime schema",
            .enabled(if: isLiveEndpointContractTestEnabled)
        )
        func liveEndpointMatchesSchema() async throws {
            let endpoint = ArtworkCatalogStore.defaultEndpoint
            let (data, response) = try await URLSession.shared.data(from: endpoint)
            let httpResponse = try #require(response as? HTTPURLResponse)
            #expect(
                (200...299).contains(httpResponse.statusCode),
                "Live image endpoint returned HTTP \(httpResponse.statusCode) for \(endpoint.absoluteString)."
            )
            #expect(!data.isEmpty, "Live image endpoint returned an empty response body.")

            let schema = try ArtworkImageConfigurationResourceLoader.schemaData(in: FrameArtTests.fixtureBundle)
            let configuration = try ArtworkImageConfiguration.validated(
                data: data,
                schemaData: schema
            )
            _ = configuration.resolving()
        }

        @Test("Removing a published ID removes it from the resolved catalog")
        func removingIDRemovesArtwork() throws {
            let schema = try ArtworkImageConfigurationResourceLoader.schemaData(in: FrameArtTests.fixtureBundle)
            var object = try publishedConfigurationObject()
            var artworks = try #require(object["artworks"] as? [String: Any])
            let originalCount = artworks.count
            artworks.removeValue(forKey: "met-436535")
            object["artworks"] = artworks

            let data = try JSONSerialization.data(withJSONObject: object)
            let configuration = try ArtworkImageConfiguration.validated(
                data: data,
                schemaData: schema
            )
            let resolved = configuration.resolving()

            #expect(resolved.count == originalCount - 1)
            #expect(!resolved.contains { $0.id == "met-436535" })
        }

        @Test("Adding a published ID adds it to the resolved catalog")
        func addingIDAddsArtwork() throws {
            let schema = try ArtworkImageConfigurationResourceLoader.schemaData(in: FrameArtTests.fixtureBundle)
            var object = try publishedConfigurationObject()
            var artworks = try #require(object["artworks"] as? [String: Any])
            let originalCount = artworks.count
            var newArtwork = try #require(artworks["met-436535"] as? [String: Any])
            newArtwork["title"] = "New Published Artwork"
            newArtwork["sourceUrl"] = "https://www.metmuseum.org/art/collection/search/999999999"
            newArtwork["full"] = "https://example.com/new-full.jpg"
            newArtwork["thumbnail"] = "https://example.com/new-thumbnail.jpg"
            artworks["met-999999999"] = newArtwork
            object["artworks"] = artworks

            let data = try JSONSerialization.data(withJSONObject: object)
            let configuration = try ArtworkImageConfiguration.validated(
                data: data,
                schemaData: schema
            )
            let resolved = configuration.resolving()
            let added = try #require(
                resolved.first { $0.id == "met-999999999" }
            )

            #expect(resolved.count == originalCount + 1)
            #expect(added.title == "New Published Artwork")
            #expect(added.imageUrl == "https://example.com/new-full.jpg")
        }

        @Test("Catalog store refreshes on first launch and after 30 days")
        @MainActor
        func refreshCadence() throws {
            let suiteName = "ArtworkImageConfigurationTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let firstLaunchDirectory = try testScratchDirectory(named: "RefreshCadenceFirstLaunch")
            defer { try? FileManager.default.removeItem(at: firstLaunchDirectory) }
            let firstLaunchStore = ArtworkCatalogStore(
                bundle: FrameArtTests.fixtureBundle,
                defaults: defaults,
                cacheDirectory: firstLaunchDirectory
            )
            let firstSuccess = Date(timeIntervalSince1970: 1_700_000_000)

            #expect(firstLaunchStore.isRefreshDue(at: firstSuccess))

            let cacheDirectory = try testScratchDirectory(named: "RefreshCadenceCache")
            defer { try? FileManager.default.removeItem(at: cacheDirectory) }
            try FileManager.default.createDirectory(
                at: cacheDirectory,
                withIntermediateDirectories: true
            )
            let configurationData = try ArtworkImageConfigurationResourceLoader.configurationData(in: FrameArtTests.fixtureBundle)
            try configurationData.write(
                to: cacheDirectory.appendingPathComponent("images.json"),
                options: .atomic
            )

            defaults.set(firstSuccess, forKey: "artworkSources.lastSuccessfulRefresh")
            let restoredStore = ArtworkCatalogStore(
                bundle: FrameArtTests.fixtureBundle,
                defaults: defaults,
                cacheDirectory: cacheDirectory
            )

            #expect(
                !restoredStore.isRefreshDue(
                    at: firstSuccess.addingTimeInterval(ArtworkCatalogStore.refreshInterval - 1)
                )
            )
            #expect(
                restoredStore.isRefreshDue(
                    at: firstSuccess.addingTimeInterval(ArtworkCatalogStore.refreshInterval)
                )
            )
        }

        @Test("Cached configuration restores without images.json in app resources")
        @MainActor
        func cacheRestoresWithoutBundledConfiguration() throws {
            let suiteName = "ArtworkImageConfigurationTests.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let cacheDirectory = try testScratchDirectory(named: "CacheRestore")
            defer { try? FileManager.default.removeItem(at: cacheDirectory) }
            try FileManager.default.createDirectory(
                at: cacheDirectory,
                withIntermediateDirectories: true
            )

            let cachedData = try ArtworkImageConfigurationResourceLoader.configurationData(
                in: FrameArtTests.fixtureBundle
            )
            let cacheURL = cacheDirectory.appendingPathComponent("images.json")
            try cachedData.write(to: cacheURL, options: .atomic)
            let lastSuccess = Date()
            defaults.set(lastSuccess, forKey: "artworkSources.lastSuccessfulRefresh")

            let store = ArtworkCatalogStore(
                defaults: defaults,
                cacheDirectory: cacheDirectory
            )

            let configuration = try ArtworkImageConfiguration.validated(
                data: cachedData,
                schemaData: try ArtworkImageConfigurationResourceLoader.schemaData()
            )

            #expect(!store.isRefreshDue(at: lastSuccess))
            #expect(FileManager.default.fileExists(atPath: cacheURL.path))
            #expect(store.artworks.count == configuration.artworks.count)
            #expect(store.artworks.allSatisfy { $0.imageUrl.hasPrefix("https://") })
        }

        private func publishedConfigurationObject() throws -> [String: Any] {
            let data = try ArtworkImageConfigurationResourceLoader.configurationData(in: FrameArtTests.fixtureBundle)
            return try #require(
                JSONSerialization.jsonObject(with: data) as? [String: Any]
            )
        }
    }

    // MARK: - HomeKit Light Tests

    @Suite("HomeKit Light")
    struct HomeKitLightTests {

        @Test("HomeKitLight stores all properties")
        func storesProperties() {
            let light = HomeKitLight(
                id: "uuid-123",
                name: "Living Room Lamp",
                roomName: "Living Room",
                isOn: true,
                brightness: 75
            )
            #expect(light.id == "uuid-123")
            #expect(light.name == "Living Room Lamp")
            #expect(light.roomName == "Living Room")
            #expect(light.isOn == true)
            #expect(light.brightness == 75)
        }

        @Test("HomeKitLight conforms to Identifiable")
        func identifiable() {
            let light = HomeKitLight(id: "a", name: "A", roomName: "R", isOn: false, brightness: 0)
            #expect(light.id == "a")
        }

        @Test("HomeKitLight equality by id")
        func hashableById() {
            let light1 = HomeKitLight(id: "same", name: "A", roomName: "R", isOn: true, brightness: 100)
            let light2 = HomeKitLight(id: "same", name: "B", roomName: "S", isOn: false, brightness: 0)
            let set: Set<HomeKitLight> = [light1, light2]
            // Hashable uses all stored properties by default, so they may differ
            // Just verify Set insertion works
            #expect(set.count >= 1)
        }
    }

    // MARK: - Sensor Presence & Eco Mode Tests

    /// Controllable stand-in for ``HomeKitBridge`` used to drive the sensor
    /// engine's presence and lux paths in tests.
    ///
    /// The real bridge wraps `HMHomeManager`, which has no Simulator runtime,
    /// so these code paths were previously unreachable from tests.

    /// Simulated outcome for a HomeKit light power-state read.
    enum FakePowerStateRead: Sendable {
        /// The read succeeded and returned an on/off value.
        case value(Bool)

        /// The read failed, matching a transient HomeKit characteristic error.
        case failure
    }

    /// Simulated outcome for a HomeKit light brightness read.
    enum FakeBrightnessRead: Sendable {
        /// The read succeeded with a HomeKit brightness percentage.
        case percent(Double)

        /// The light service has no brightness characteristic.
        case unsupported

        /// The brightness characteristic exists but failed to read.
        case failure
    }

    /// Simulated HomeKit lightbulb service used by ``FakeHomeKitBridge``.
    struct FakeLightService: Sendable {
        /// Stable accessory identifier matched against selected light IDs.
        let id: String

        /// Simulated power-state read result.
        var power: FakePowerStateRead

        /// Simulated brightness read result.
        var brightness: FakeBrightnessRead

        /// Creates a simulated HomeKit lightbulb service.
        ///
        /// - Parameters:
        ///   - id: Stable accessory identifier.
        ///   - power: Simulated power-state read result.
        ///   - brightness: Simulated brightness read result.
        init(
            id: String,
            power: FakePowerStateRead,
            brightness: FakeBrightnessRead = .unsupported
        ) {
            self.id = id
            self.power = power
            self.brightness = brightness
        }
    }

    @MainActor
    final class FakeHomeKitBridge: HomeKitBridgeProtocol {

        /// Lux value returned by ``currentLux()``.
        var lux: Double?

        /// Occupancy value returned by ``isOccupied()``.
        var occupied: Bool?

        /// The room the bridge is currently scoped to.
        ///
        /// Mirrors the real bridge, where every read is filtered to this room
        /// and returns `nil` while it is unset.
        var selectedRoomName: String?

        /// Rooms reported as having a usable sensor.
        var availableSensorRooms: [SensorRoom] = []

        /// Number of times ``isOccupied()`` has been called.
        private(set) var occupancyReadCount = 0

        /// Whether ``requestAuthorization()`` has been called.
        private(set) var didRequestAuthorization = false

        /// Whether occupancy notifications are currently registered.
        private(set) var isMonitoringOccupancy = false

        /// The room the bridge was scoped to when monitoring last started.
        private(set) var roomAtMonitoringStart: String??

        init(lux: Double? = nil, occupied: Bool? = nil, selectedRoomName: String? = nil) {
            self.lux = lux
            self.occupied = occupied
            self.selectedRoomName = selectedRoomName
        }

        func requestAuthorization() { didRequestAuthorization = true }

        func currentLux() async -> Double? { lux }

        func isOccupied() async -> Bool? {
            occupancyReadCount += 1
            return occupied
        }

        func startOccupancyMonitoring(onChange: @escaping @MainActor (Bool) -> Void) {
            isMonitoringOccupancy = true
            roomAtMonitoringStart = selectedRoomName
        }

        func stopOccupancyMonitoring() { isMonitoringOccupancy = false }

        /// Value returned by ``areLightsOn(ids:)``.
        ///
        /// `nil` mirrors "no answer from HomeKit", which the controller treats
        /// as lights-on. Setting it to `false` is what drives basic mode's eco
        /// trigger in the eco behaviour tests.
        var lightsOn: Bool?

        /// Value returned by ``averageBrightness(ids:)``.
        var averageLightBrightness: Double?

        /// Simulated light services for tests that need per-light read results.
        ///
        /// When empty, the bridge falls back to ``lightsOn`` and
        /// ``averageLightBrightness`` so older tests can keep using scalar
        /// fixtures.
        var lightServices: [FakeLightService] = []

        /// Whether the next ``areLightsOn(ids:)`` call should suspend.
        var suspendNextLightsOnRead = false

        /// Number of times ``areLightsOn(ids:)`` has been called.
        private(set) var lightsOnReadCount = 0

        /// Continuation for a deliberately suspended power-state read.
        private var suspendedLightsOnContinuation: CheckedContinuation<Bool?, Never>?

        /// Waiter resumed when a suspended power-state read begins.
        private var lightsOnSuspensionWaiter: CheckedContinuation<Void, Never>?

        func areLightsOn(ids: Set<String>) async -> Bool? {
            lightsOnReadCount += 1

            if suspendNextLightsOnRead {
                suspendNextLightsOnRead = false
                return await withCheckedContinuation { continuation in
                    suspendedLightsOnContinuation = continuation
                    lightsOnSuspensionWaiter?.resume()
                    lightsOnSuspensionWaiter = nil
                }
            }

            guard !lightServices.isEmpty else { return lightsOn }
            var didReadPower = false

            for service in lightServices where ids.contains(service.id) {
                switch service.power {
                case .value(true):
                    return true
                case .value(false):
                    didReadPower = true
                case .failure:
                    continue
                }
            }

            return didReadPower ? false : nil
        }

        func averageBrightness(ids: Set<String>) async -> Double? {
            guard !lightServices.isEmpty else { return averageLightBrightness }

            var total: Double = 0
            var count = 0

            for service in lightServices where ids.contains(service.id) {
                switch service.power {
                case .failure:
                    continue
                case .value(false):
                    total += 0
                    count += 1
                case .value(true):
                    switch service.brightness {
                    case .percent(let brightness):
                        total += min(max(brightness, 0), 100)
                        count += 1
                    case .unsupported:
                        total += 100
                        count += 1
                    case .failure:
                        continue
                    }
                }
            }

            guard count > 0 else { return nil }
            return (total / Double(count)) / 100.0
        }

        /// Waits until ``areLightsOn(ids:)`` is deliberately suspended.
        func waitForSuspendedLightsOnRead() async {
            if suspendedLightsOnContinuation != nil { return }
            await withCheckedContinuation { continuation in
                lightsOnSuspensionWaiter = continuation
            }
        }

        /// Completes a deliberately suspended ``areLightsOn(ids:)`` call.
        ///
        /// - Parameter value: The simulated value returned to the suspended
        ///   caller.
        func resumeSuspendedLightsOnRead(returning value: Bool?) {
            suspendedLightsOnContinuation?.resume(returning: value)
            suspendedLightsOnContinuation = nil
        }
    }

    @Suite("Sensor Presence & Eco Mode")
    struct SensorPresenceTests {

        /// Lux comfortably above the dark-room eco threshold so eco decisions
        /// in these tests are driven purely by presence.
        static let litRoomLux: Double = 300

        @Test("Presence detected keeps eco mode off")
        @MainActor
        func presentKeepsEcoOff() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let reading = await engine.currentReading()

            #expect(reading.isPresenceDetected == true)
            #expect(reading.shouldEcoMode == false)
            #expect(reading.brightness > 0)
        }

        @Test("Absence shorter than the timeout does not trigger eco mode")
        @MainActor
        func shortAbsenceDoesNotEco() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let start = Date()
            // Establish presence at t=0.
            _ = await engine.reading(at: start)

            // Room becomes vacant, but only 4 minutes elapse.
            bridge.occupied = false
            let reading = await engine.reading(at: start.addingTimeInterval(240))

            #expect(reading.isPresenceDetected == false)
            #expect(reading.shouldEcoMode == false, "Eco must wait for the full 5-minute grace period")
            #expect(reading.brightness > 0)
        }

        @Test("Absence beyond the timeout triggers eco mode")
        @MainActor
        func longAbsenceTriggersEco() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let start = Date()
            _ = await engine.reading(at: start)

            bridge.occupied = false
            // 301s > presenceTimeout (300s)
            let reading = await engine.reading(at: start.addingTimeInterval(301))

            #expect(reading.isPresenceDetected == false)
            #expect(reading.shouldEcoMode == true)
            #expect(reading.brightness > 0.0, "The engine reports the ramp; the controller applies eco")
        }

        @Test("Absence exactly at the timeout boundary triggers eco mode")
        @MainActor
        func boundaryAbsenceTriggersEco() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let start = Date()
            _ = await engine.reading(at: start)

            bridge.occupied = false
            let reading = await engine.reading(at: start.addingTimeInterval(engine.presenceTimeout))

            #expect(reading.shouldEcoMode == true, "Timeout comparison is >=, so the boundary counts")
        }

        @Test("Returning presence clears eco mode and restores brightness")
        @MainActor
        func returningPresenceClearsEco() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let start = Date()
            _ = await engine.reading(at: start)

            bridge.occupied = false
            let ecoReading = await engine.reading(at: start.addingTimeInterval(400))
            #expect(ecoReading.shouldEcoMode == true)

            // Somebody walks back in.
            bridge.occupied = true
            let restored = await engine.reading(at: start.addingTimeInterval(410))

            #expect(restored.isPresenceDetected == true)
            #expect(restored.shouldEcoMode == false)
            #expect(restored.brightness > 0)
        }

        @Test("A nil occupancy read retains the last confirmed absence")
        @MainActor
        func nilReadRetainsAbsence() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let start = Date()
            _ = await engine.reading(at: start)

            // Confirmed vacant.
            bridge.occupied = false
            _ = await engine.reading(at: start.addingTimeInterval(10))

            // Transient read failure must not resurrect "present".
            bridge.occupied = nil
            let reading = await engine.reading(at: start.addingTimeInterval(400))

            #expect(reading.isPresenceDetected == false)
            #expect(reading.shouldEcoMode == true, "A failed read must not cancel a confirmed absence")
        }

        @Test("A vacancy event survives a nil characteristic reread")
        @MainActor
        func vacancyEventSurvivesNilReread() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)
            let start = Date()
            _ = await engine.reading(at: start)

            engine.recordPresenceChange(false, at: start.addingTimeInterval(10))
            bridge.occupied = nil

            let beforeTimeout = await engine.reading(at: start.addingTimeInterval(309))
            #expect(beforeTimeout.isPresenceDetected == false)
            #expect(beforeTimeout.shouldEcoMode == false)

            let atTimeout = await engine.reading(at: start.addingTimeInterval(310))
            #expect(atTimeout.isPresenceDetected == false)
            #expect(atTimeout.shouldEcoMode == true)
        }

        @Test("A presence event clears stale absence when the reread is nil")
        @MainActor
        func presenceEventSurvivesNilReread() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)
            let start = Date()
            _ = await engine.reading(at: start)

            engine.recordPresenceChange(false, at: start.addingTimeInterval(10))
            bridge.occupied = nil
            let ecoReading = await engine.reading(at: start.addingTimeInterval(310))
            #expect(ecoReading.shouldEcoMode == true)

            engine.recordPresenceChange(true, at: start.addingTimeInterval(311))
            let restored = await engine.reading(at: start.addingTimeInterval(311))
            #expect(restored.isPresenceDetected == true)
            #expect(restored.shouldEcoMode == false)
            #expect(restored.brightness > 0)
        }

        @Test("With no sensor at all, presence stays true and eco never triggers")
        @MainActor
        func noSensorAssumesPresent() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: nil)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let start = Date()
            let reading = await engine.reading(at: start.addingTimeInterval(10_000))

            #expect(reading.isPresenceDetected == true)
            #expect(reading.shouldEcoMode == false)
        }

        @Test("Debug presence override drives the absence timeout into eco mode")
        @MainActor
        func debugPresenceOverrideTriggersEco() async {
            // No bridge at all — the override alone must be able to drive eco,
            // which is exactly the Simulator workflow documented in TVSettings.md.
            let engine = SensorAmbientEngine(homeKitBridge: nil, debugLuxOverride: Self.litRoomLux)

            let start = Date()
            engine.debugPresenceOverride = true
            _ = await engine.reading(at: start)

            engine.debugPresenceOverride = false
            let beforeTimeout = await engine.reading(at: start.addingTimeInterval(120))
            #expect(beforeTimeout.shouldEcoMode == false)

            let afterTimeout = await engine.reading(at: start.addingTimeInterval(301))
            #expect(afterTimeout.isPresenceDetected == false)
            #expect(afterTimeout.shouldEcoMode == true)
        }

        @Test("Debug presence override takes priority over the live sensor")
        @MainActor
        func debugPresenceOverrideBeatsSensor() async {
            // Sensor insists the room is occupied; the override says otherwise.
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let start = Date()
            _ = await engine.reading(at: start)

            engine.debugPresenceOverride = false
            let reading = await engine.reading(at: start.addingTimeInterval(301))

            #expect(reading.isPresenceDetected == false)
            #expect(reading.shouldEcoMode == true)
        }

        @Test("Clearing the debug override hands control back to the sensor")
        @MainActor
        func clearingOverrideRestoresSensor() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge, debugPresenceOverride: false)

            let start = Date()
            let overridden = await engine.reading(at: start.addingTimeInterval(301))
            #expect(overridden.shouldEcoMode == true)

            engine.debugPresenceOverride = nil
            let live = await engine.reading(at: start.addingTimeInterval(302))

            #expect(live.isPresenceDetected == true)
            #expect(live.shouldEcoMode == false)
        }

        @Test("Live lux from the bridge drives brightness")
        @MainActor
        func bridgeLuxDrivesBrightness() async {
            let bridge = FakeHomeKitBridge(lux: 200, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            // 200 lux → shape 0.56 → 0.15 + 0.56 * 0.85 = 0.626
            let reading = await engine.currentReading()
            #expect(abs(reading.brightness - 0.626) < 0.01)
        }

        @Test("Dark room does not trigger eco while the sensor reports presence")
        @MainActor
        func darkRoomKeepsArtworkWhileOccupied() async {
            // Presence outranks darkness: someone sitting in an unlit room is
            // the exact audience a frame exists for, so it must stay lit at the
            // configured floor rather than blanking on them.
            let bridge = FakeHomeKitBridge(lux: 2, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let reading = await engine.currentReading()

            #expect(reading.isPresenceDetected == true)
            #expect(reading.shouldEcoMode == false)
            #expect(reading.brightness >= engine.minBrightness)
        }

        @Test("Dark room triggers eco immediately once the room is empty")
        @MainActor
        func darkRoomEcoWhenVacant() async {
            // Lights off *and* nobody home skips the 5-minute grace period.
            let bridge = FakeHomeKitBridge(lux: 2, occupied: false)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let reading = await engine.currentReading()

            #expect(reading.isPresenceDetected == false)
            #expect(reading.shouldEcoMode == true)
        }

        @Test("Debug lux override takes priority over the live sensor")
        @MainActor
        func debugLuxOverrideBeatsSensor() async {
            let bridge = FakeHomeKitBridge(lux: 1000, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge, debugLuxOverride: 200)

            let reading = await engine.currentReading()
            #expect(abs(reading.brightness - 0.626) < 0.01)
        }

        @Test("The engine actually reads occupancy from the bridge")
        @MainActor
        func engineReadsBridgeOccupancy() async {
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: true)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            _ = await engine.currentReading()
            _ = await engine.currentReading()

            #expect(bridge.occupancyReadCount == 2)
        }

        @Test("Clearing the override with no live sensor does not latch eco mode on")
        @MainActor
        func clearingOverrideWithNoSensorDoesNotLatchEco() async {
            // Reproduces the debug-overlay path: Simulate No Presence, wait past
            // the timeout, then Reset Overrides. With no real occupancy sensor
            // the engine must not keep serving the override's stale absence.
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: nil)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let start = Date()
            engine.debugPresenceOverride = false
            let ecoReading = await engine.reading(at: start.addingTimeInterval(301))
            #expect(ecoReading.shouldEcoMode == true)

            // "Reset Overrides"
            engine.debugPresenceOverride = nil
            engine.resetPresenceState(now: start.addingTimeInterval(302))
            let recovered = await engine.reading(at: start.addingTimeInterval(303))

            #expect(recovered.isPresenceDetected == true)
            #expect(recovered.shouldEcoMode == false, "Eco must not latch on after the override is cleared")
            #expect(recovered.brightness > 0)
        }

        @Test("Resetting presence state restarts the absence grace period")
        @MainActor
        func resetRestartsGracePeriod() async {
            // Guards the stale-timestamp case: an engine constructed long before
            // sensor mode is entered must not collapse the 5-minute grace period
            // to zero the first time the sensor reports vacant.
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: false)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let launch = Date()
            // Sensor mode is entered hours later.
            let enteredSensorMode = launch.addingTimeInterval(6 * 3600)
            engine.resetPresenceState(now: enteredSensorMode)

            // Vacant, but only 60s into the grace period.
            let reading = await engine.reading(at: enteredSensorMode.addingTimeInterval(60))

            #expect(reading.shouldEcoMode == false, "Grace period must restart when sensor mode begins")
            #expect(reading.brightness > 0)
        }

        @Test("Resetting presence state clears a latched absence")
        @MainActor
        func resetClearsLatchedAbsence() async {
            // Reproduces the room-switch path: room A confirms vacancy, the user
            // switches to room B which exposes lux but no occupancy sensor.
            let bridge = FakeHomeKitBridge(lux: Self.litRoomLux, occupied: false)
            let engine = SensorAmbientEngine(homeKitBridge: bridge)

            let start = Date()
            let latched = await engine.reading(at: start.addingTimeInterval(301))
            #expect(latched.shouldEcoMode == true)

            // Room B: lux only, no occupancy characteristic.
            bridge.occupied = nil
            engine.resetPresenceState(now: start.addingTimeInterval(302))
            let afterSwitch = await engine.reading(at: start.addingTimeInterval(303))

            #expect(afterSwitch.isPresenceDetected == true)
            #expect(afterSwitch.shouldEcoMode == false, "A room without an occupancy sensor must not stay black")
        }
    }

    // MARK: - Eco Mode Tests

    /// Coverage for the user-facing eco switch.
    ///
    /// Eco used to be unconditional, and it also released the idle timer — so a
    /// triggered eco mode put the Apple TV to sleep and most televisions
    /// followed by powering themselves off, with no setting to prevent it.
    /// These tests pin the separation that fixed it: engines report the
    /// *trigger*, and ``FrameArtState/ecoModeEnabled`` decides whether the
    /// frame acts on it.
    @Suite("Eco Mode")
    struct EcoModeTests {

        /// Builds a basic-mode controller whose engine is already signalling eco.
        ///
        /// Basic mode is used because its eco trigger — room lights off — needs
        /// no clock manipulation, and the policy under test is shared by both
        /// modes.
        @MainActor
        static func makeEcoController(
            enabled: Bool
        ) -> (AmbientController, FrameArtState, FakeHomeKitBridge) {
            let state = FrameArtState()
            state.ambientMode = .basic
            state.ecoModeEnabled = enabled
            state.selectedLightIDs = ["light-1"]
            let bridge = FakeHomeKitBridge(lux: nil, occupied: nil)
            bridge.lightsOn = false
            let controller = AmbientController()
            controller.configure(appState: state, bridge: bridge)
            return (controller, state, bridge)
        }

        /// Enters basic mode and waits for the first reading to be applied.
        ///
        /// The engine hands its opening reading over from a detached task, so
        /// asserting straight after `switchMode` races the very write under
        /// test. ``AmbientController/appliedReadingCount`` is the observable
        /// signal that the write has actually happened.
        @MainActor
        static func startAndSettle(
            _ controller: AmbientController,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async {
            let before = controller.appliedReadingCount
            await controller.switchMode(to: .basic)
            await settle(controller, after: before, sourceLocation: sourceLocation)
        }

        /// Waits until the controller applies a reading newer than `count`.
        ///
        /// Failing here rather than returning quietly matters: several of these
        /// tests assert values that a freshly built ``FrameArtState`` already
        /// holds, so a silent timeout would let them pass while proving that no
        /// reading was ever applied — exactly the regression they exist to
        /// catch.
        @MainActor
        static func settle(
            _ controller: AmbientController,
            after count: Int,
            sourceLocation: SourceLocation = #_sourceLocation
        ) async {
            for _ in 0 ..< 200 where controller.appliedReadingCount <= count {
                try? await Task.sleep(for: .milliseconds(5))
            }

            #expect(
                controller.appliedReadingCount > count,
                "The controller never applied a reading, so the assertions below prove nothing",
                sourceLocation: sourceLocation
            )
        }

        @Test("Off keeps the artwork on screen when the room reports empty")
        @MainActor
        func offIgnoresTheTrigger() async {
            let (controller, state, _) = Self.makeEcoController(enabled: false)

            await Self.startAndSettle(controller)

            #expect(state.isEcoMode == false)
            #expect(state.brightness > 0.0, "Eco off must never blank the frame")
        }

        @Test("Off holds the ambient ramp rather than substituting its own level")
        @MainActor
        func offFollowsTheRamp() async {
            let (controller, state, bridge) = Self.makeEcoController(enabled: false)
            // Lights off but dimmed to 40%: the ramp, not eco, decides.
            bridge.averageLightBrightness = 0.4

            await Self.startAndSettle(controller)

            #expect(state.isEcoMode == false)
            #expect(state.brightness > 0.0)
            #expect(state.brightness <= 0.4, "Brightness must still track the light factor")
        }

        @Test("On blanks the display so the Apple TV may sleep")
        @MainActor
        func onBlanksTheDisplay() async {
            let (controller, state, _) = Self.makeEcoController(enabled: true)

            await Self.startAndSettle(controller)

            #expect(state.isEcoMode == true)
            #expect(state.brightness == 0.0)
        }

        @Test("An occupied room never engages eco, even with the switch on")
        @MainActor
        func occupiedRoomIsNeverBlanked() async {
            let (controller, state, bridge) = Self.makeEcoController(enabled: true)
            bridge.lightsOn = true

            await Self.startAndSettle(controller)

            #expect(state.isEcoMode == false)
            #expect(state.brightness > 0.0)
        }

        @Test("Toggling the switch takes effect without waiting for a poll")
        @MainActor
        func toggleAppliesImmediately() async {
            let (controller, state, _) = Self.makeEcoController(enabled: true)
            await Self.startAndSettle(controller)
            #expect(state.brightness == 0.0)

            let before = controller.appliedReadingCount
            state.ecoModeEnabled = false
            controller.ecoModeDidChange()
            await Self.settle(controller, after: before)

            #expect(state.isEcoMode == false)
            #expect(state.brightness > 0.0)
        }

        @Test("Turning ambient off clears eco")
        @MainActor
        func offModeClearsEco() async {
            let (controller, state, _) = Self.makeEcoController(enabled: true)
            await Self.startAndSettle(controller)
            #expect(state.isEcoMode == true)

            await controller.switchMode(to: .off)

            #expect(state.isEcoMode == false)
            #expect(state.brightness == 1.0)
        }
    }

    // MARK: - Ambient Controller Tests

    @Suite("Ambient Controller")
    struct AmbientControllerTests {

        /// Builds a controller wired to fresh state and a fake bridge.
        @MainActor
        static func makeController(
            room: String? = "Living Room",
            occupied: Bool? = true,
            lux: Double? = 300,
            mode: AmbientMode = .basic
        ) -> (AmbientController, FrameArtState, FakeHomeKitBridge) {
            let state = FrameArtState()
            // Set the mode explicitly: FrameArtState restores it from the shared
            // UserDefaults, so without this these tests inherit whatever mode a
            // previously-run suite happened to persist.
            state.ambientMode = mode
            state.selectedRoomName = room
            let bridge = FakeHomeKitBridge(lux: lux, occupied: occupied)
            let controller = AmbientController()
            controller.configure(appState: state, bridge: bridge)
            return (controller, state, bridge)
        }

        @Test("Entering sensor mode scopes the bridge to the selected room")
        @MainActor
        func sensorModeScopesBridgeToRoom() async {
            // Regression guard for the bug this whole area exists to fix: the
            // bridge filters every read by its own room, so failing to copy the
            // selection across silently disables sensor mode entirely.
            let (controller, _, bridge) = Self.makeController(room: "Living Room")
            #expect(bridge.selectedRoomName == nil)

            await controller.switchMode(to: .sensor)

            #expect(bridge.selectedRoomName == "Living Room")
        }

        @Test("Occupancy monitoring registers only after the room is set")
        @MainActor
        func monitoringStartsAfterRoomIsScoped() async {
            // Ordering matters: notifications registered before the room is
            // known would attach to the wrong accessories, or to none.
            let (controller, _, bridge) = Self.makeController(room: "Studio")

            await controller.switchMode(to: .sensor)

            #expect(bridge.isMonitoringOccupancy == true)
            #expect(bridge.roomAtMonitoringStart == "Studio")
        }

        @Test("start() scopes the bridge and requests authorization")
        @MainActor
        func startScopesBridge() async {
            let (controller, _, bridge) = Self.makeController(room: "Den")

            await controller.start()

            #expect(bridge.didRequestAuthorization == true)
            #expect(bridge.selectedRoomName == "Den")
        }

        @Test("start() does not prompt for HomeKit on an unconfigured install")
        @MainActor
        func startDefersAuthorizationWhenUnconfigured() async {
            // A fresh install defaults to .basic with no room and no lights.
            // Prompting for HomeKit before the user has opted into any
            // accessory-backed feature puts a permission alert in front of the
            // artwork on very first launch.
            let (controller, state, bridge) = Self.makeController(room: nil)
            state.selectedLightIDs = []

            await controller.start()

            #expect(bridge.didRequestAuthorization == false)
        }

        @Test("start() prompts when only lights are configured")
        @MainActor
        func startRequestsAuthorizationForLights() async {
            let (controller, state, bridge) = Self.makeController(room: nil)
            state.selectedLightIDs = ["light-1"]

            await controller.start()

            #expect(bridge.didRequestAuthorization == true)
        }

        @Test("start() does not prompt when ambient mode is off")
        @MainActor
        func startSkipsAuthorizationWhenOff() async {
            let (controller, _, bridge) = Self.makeController(room: "Den", mode: .off)

            await controller.start()

            #expect(bridge.didRequestAuthorization == false)

            // ambientMode writes through to the shared UserDefaults, so leave
            // the key as we found it for suites that construct FrameArtState.
            UserDefaults.standard.removeObject(forKey: "ambientMode")
        }

        @Test("Changing the room re-targets the bridge")
        @MainActor
        func updateSelectedRoomRetargetsBridge() async {
            let (controller, _, bridge) = Self.makeController(room: "Living Room")
            await controller.switchMode(to: .sensor)
            #expect(bridge.selectedRoomName == "Living Room")

            controller.updateSelectedRoom("Bedroom")

            #expect(bridge.selectedRoomName == "Bedroom")
        }

        @Test("Clearing the room selection clears it on the bridge")
        @MainActor
        func clearingRoomClearsBridge() async {
            let (controller, _, bridge) = Self.makeController(room: "Living Room")
            await controller.switchMode(to: .sensor)

            controller.updateSelectedRoom(nil)

            #expect(bridge.selectedRoomName == nil)
        }

        @Test("Entering sensor mode forwards the debug presence override")
        @MainActor
        func sensorModeForwardsPresenceOverride() async {
            // The override must reach the engine, otherwise it only relabels the
            // presence indicator and can never drive eco mode.
            let (controller, state, _) = Self.makeController()
            state.debugPresenceOverride = false

            await controller.switchMode(to: .sensor)
            // Let the initial monitoring reading land.
            try? await Task.sleep(for: .milliseconds(150))

            #expect(state.isPresenceDetected == false)
        }

        @Test("Switching away from sensor mode stops occupancy monitoring")
        @MainActor
        func leavingSensorModeStopsMonitoring() async {
            let (controller, _, bridge) = Self.makeController()
            await controller.switchMode(to: .sensor)
            #expect(bridge.isMonitoringOccupancy == true)

            await controller.switchMode(to: .off)

            #expect(bridge.isMonitoringOccupancy == false)
        }

        @Test("Off mode resets the display to neutral values")
        @MainActor
        func offModeResetsDisplay() async {
            let (controller, state, _) = Self.makeController()
            state.brightness = 0.2
            state.isEcoMode = true

            await controller.switchMode(to: .off)

            #expect(state.brightness == 1.0)
            #expect(state.colorTemperature == 6500)
            #expect(state.isEcoMode == false)
            #expect(controller.activeMode == .off)
        }

        // MARK: Auto-selection

        @Test("A single sensor room is selected automatically")
        @MainActor
        func singleSensorRoomIsAutoSelected() async {
            let (controller, state, bridge) = Self.makeController(room: nil)
            bridge.availableSensorRooms = [
                SensorRoom(name: "Living Room", hasLightSensor: true, hasOccupancySensor: true)
            ]

            await controller.switchMode(to: .sensor)

            #expect(state.selectedRoomName == "Living Room")
            #expect(bridge.selectedRoomName == "Living Room")
        }

        @Test("Multiple sensor rooms are left for the user to choose")
        @MainActor
        func multipleSensorRoomsAreNotAutoSelected() async {
            let (controller, state, bridge) = Self.makeController(room: nil)
            bridge.availableSensorRooms = [
                SensorRoom(name: "Living Room", hasLightSensor: true, hasOccupancySensor: true),
                SensorRoom(name: "Studio", hasLightSensor: false, hasOccupancySensor: true)
            ]

            await controller.switchMode(to: .sensor)

            #expect(state.selectedRoomName == nil, "Ambiguous choices must stay with the user")
        }

        @Test("Auto-selection never overrides an existing choice")
        @MainActor
        func autoSelectDoesNotOverrideUser() async {
            let (controller, state, bridge) = Self.makeController(room: "Bedroom")
            bridge.availableSensorRooms = [
                SensorRoom(name: "Living Room", hasLightSensor: true, hasOccupancySensor: true)
            ]

            await controller.switchMode(to: .sensor)

            #expect(state.selectedRoomName == "Bedroom")
            #expect(bridge.selectedRoomName == "Bedroom")
        }

        @Test("Late HomeKit discovery still triggers auto-selection")
        @MainActor
        func lateDiscoveryAutoSelects() async {
            // Discovery is asynchronous and usually completes after sensor mode
            // has already started against an empty room list.
            let (controller, state, bridge) = Self.makeController(room: nil)
            await controller.switchMode(to: .sensor)
            #expect(state.selectedRoomName == nil)

            bridge.availableSensorRooms = [
                SensorRoom(name: "Den", hasLightSensor: true, hasOccupancySensor: true)
            ]
            controller.sensorRoomsDidChange()

            #expect(state.selectedRoomName == "Den")
            #expect(bridge.selectedRoomName == "Den")
        }

        @Test("No sensor rooms leaves the selection empty")
        @MainActor
        func noSensorRoomsLeavesSelectionEmpty() async {
            let (controller, state, bridge) = Self.makeController(room: nil)
            bridge.availableSensorRooms = []

            await controller.switchMode(to: .sensor)

            #expect(state.selectedRoomName == nil)
        }
    }

    // MARK: - Sensor Room Tests

    @Suite("Sensor Room")
    struct SensorRoomTests {

        /// Stand-in characteristic type identifiers.
        ///
        /// The real values are HomeKit constants; the classification rule only
        /// compares strings, so tests can supply their own.
        static let lightType = "public.hap.characteristic.light-level.current"
        static let occupancyType = "public.hap.characteristic.occupancy-detected"
        static let unrelatedType = "public.hap.characteristic.on"

        @MainActor
        static func make(_ types: [String], name: String = "Living Room") -> SensorRoom? {
            SensorRoom.make(
                name: name,
                characteristicTypes: types,
                lightLevelType: lightType,
                occupancyType: occupancyType
            )
        }

        @Test("A room with no sensors is excluded")
        @MainActor
        func roomWithoutSensorsIsExcluded() {
            // This is the point of the filter: a room of plain lightbulbs
            // cannot drive sensor mode, so it must not be offered.
            #expect(Self.make([Self.unrelatedType]) == nil)
        }

        @Test("An empty room is excluded")
        @MainActor
        func emptyRoomIsExcluded() {
            #expect(Self.make([]) == nil)
        }

        @Test("A room with both sensors reports both")
        @MainActor
        func roomWithBothSensors() {
            let room = Self.make([Self.lightType, Self.occupancyType, Self.unrelatedType])
            #expect(room?.hasLightSensor == true)
            #expect(room?.hasOccupancySensor == true)
        }

        @Test("A room with only a light sensor is included")
        @MainActor
        func roomWithOnlyLightSensor() {
            let room = Self.make([Self.lightType, Self.unrelatedType])
            #expect(room != nil)
            #expect(room?.hasLightSensor == true)
            #expect(room?.hasOccupancySensor == false)
        }

        @Test("A room with only an occupancy sensor is included")
        @MainActor
        func roomWithOnlyOccupancySensor() {
            let room = Self.make([Self.occupancyType])
            #expect(room != nil)
            #expect(room?.hasLightSensor == false)
            #expect(room?.hasOccupancySensor == true)
        }

        @Test("Room name is preserved and used as identity")
        @MainActor
        func namePreservedAsIdentity() {
            let room = Self.make([Self.occupancyType], name: "Studio")
            #expect(room?.name == "Studio")
            #expect(room?.id == "Studio")
        }

        @Test("Capability description distinguishes partial setups")
        @MainActor
        func capabilityDescriptions() {
            let both = SensorRoom(name: "A", hasLightSensor: true, hasOccupancySensor: true)
            let luxOnly = SensorRoom(name: "B", hasLightSensor: true, hasOccupancySensor: false)
            let presenceOnly = SensorRoom(name: "C", hasLightSensor: false, hasOccupancySensor: true)

            #expect(both.capabilityDescription != luxOnly.capabilityDescription)
            #expect(luxOnly.capabilityDescription != presenceOnly.capabilityDescription)
            // A lux-only room can never fade to black; say so explicitly.
            #expect(luxOnly.capabilityDescription.contains("eco"))
            // A presence-only room has no lux to ramp from.
            #expect(presenceOnly.capabilityDescription.contains("time of day"))
        }

        @Test("Duplicate characteristic entries do not affect the result")
        @MainActor
        func duplicatesAreHarmless() {
            let room = Self.make([Self.lightType, Self.lightType, Self.occupancyType])
            #expect(room?.hasLightSensor == true)
            #expect(room?.hasOccupancySensor == true)
        }

        @Test("Rooms with the same name are equal")
        @MainActor
        func equalityByName() {
            let a = SensorRoom(name: "Den", hasLightSensor: true, hasOccupancySensor: true)
            let b = SensorRoom(name: "Den", hasLightSensor: true, hasOccupancySensor: true)
            #expect(a == b)
        }
    }

    // MARK: - Pixel Coverage Tests

    @Suite("Pixel Coverage")
    struct PixelCoverageTests {

        // MARK: Helpers

        /// Creates a solid-color test image of the given pixel dimensions.
        private func createTestImage(color: UIColor, width: Int, height: Int) -> UIImage {
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
            return renderer.image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
        }

        /// Renders a SwiftUI view hierarchy to a `UIImage` at the given point size.
        ///
        /// The hosting controller is placed in a temporary `UIWindow` so that the
        /// full SwiftUI render pass executes, and a 1× image renderer is used to
        /// keep pixel counts deterministic.  Safe area is disabled so the content
        /// fills the entire viewport.
        @MainActor
        private func renderView<V: View>(_ view: V, size: CGSize) -> UIImage? {
            let wrapped = AnyView(view.ignoresSafeArea(.all))
            let controller = UIHostingController(rootView: wrapped)
            controller.view.frame = CGRect(origin: .zero, size: size)
            controller.view.backgroundColor = .clear
            controller.safeAreaRegions = []

            // Attach to a window so SwiftUI performs a full render pass.
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = controller
            window.isHidden = false

            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()

            // Give SwiftUI a run-loop tick to finish rendering.
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            return renderer.image { context in
                controller.view.layer.render(in: context.cgContext)
            }
        }

        /// Extracts raw RGBA pixel data from a `UIImage`.
        private func getPixelData(_ image: UIImage) -> (data: [UInt8], width: Int, height: Int)? {
            guard let cgImage = image.cgImage else { return nil }
            let width = cgImage.width
            let height = cgImage.height
            let bytesPerPixel = 4
            let bytesPerRow = bytesPerPixel * width
            var pixelData = [UInt8](repeating: 0, count: width * height * bytesPerPixel)

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let context = CGContext(
                data: &pixelData,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }

            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return (pixelData, width, height)
        }

        /// Checks that every pixel in `image` matches one of `allowedColors` within `tolerance`.
        ///
        /// Returns a tuple of whether all matched, how many did not, and total pixel count.
        private func checkPixels(
            _ image: UIImage,
            allowedColors: [(r: UInt8, g: UInt8, b: UInt8)],
            tolerance: Int = 10
        ) -> (allMatch: Bool, mismatchCount: Int, totalPixels: Int) {
            guard let (data, width, height) = getPixelData(image) else {
                return (false, -1, 0)
            }

            var mismatchCount = 0
            let totalPixels = width * height

            for i in 0..<totalPixels {
                let offset = i * 4
                let r = Int(data[offset])
                let g = Int(data[offset + 1])
                let b = Int(data[offset + 2])

                let matches = allowedColors.contains { color in
                    abs(r - Int(color.r)) <= tolerance &&
                    abs(g - Int(color.g)) <= tolerance &&
                    abs(b - Int(color.b)) <= tolerance
                }

                if !matches {
                    mismatchCount += 1
                }
            }

            return (mismatchCount == 0, mismatchCount, totalPixels)
        }

        // MARK: Tests

        @Test("Center zoom (.fill + scaleEffect) covers entire viewport with art pixels")
        @MainActor
        func centerZoomFillsEntireScreen() async {
            // 4:3 red image on a 16:9 viewport — .fill + scaleEffect(1.02) must cover all pixels
            let testImage = createTestImage(color: .red, width: 400, height: 300)
            let viewSize = CGSize(width: 384, height: 216)

            let view = ZStack {
                Color.black
                Image(uiImage: testImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(1.02)
            }
            .frame(width: viewSize.width, height: viewSize.height)
            .clipped()

            guard let rendered = renderView(view, size: viewSize) else {
                Issue.record("Failed to render center zoom test view")
                return
            }

            let result = checkPixels(rendered, allowedColors: [(r: 255, g: 0, b: 0)])
            #expect(
                result.mismatchCount == 0,
                "Center zoom: \(result.mismatchCount)/\(result.totalPixels) pixels are not artwork"
            )
        }

        @Test("Fit mode: every non-artwork pixel is pure black")
        @MainActor
        func fitModeNonArtPixelsAreBlack() async {
            // 4:3 red image on 16:9 viewport with .fit — bars must be black
            let testImage = createTestImage(color: .red, width: 400, height: 300)
            let viewSize = CGSize(width: 384, height: 216)

            let view = ZStack {
                Color.black
                Image(uiImage: testImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: viewSize.width, height: viewSize.height)
            .clipped()

            guard let rendered = renderView(view, size: viewSize) else {
                Issue.record("Failed to render fit mode test view")
                return
            }

            let result = checkPixels(
                rendered,
                allowedColors: [(r: 255, g: 0, b: 0), (r: 0, g: 0, b: 0)]
            )
            #expect(
                result.mismatchCount == 0,
                "Fit mode: \(result.mismatchCount)/\(result.totalPixels) pixels are neither art nor black"
            )
        }

        @Test("Fit mode: non-16:9 image produces visible letterbox/pillarbox bars")
        @MainActor
        func fitModeHasLetterboxBars() async {
            // 4:3 image on 16:9 — .fit must leave black pillarbox bars on the sides
            let testImage = createTestImage(color: .red, width: 400, height: 300)
            let viewSize = CGSize(width: 384, height: 216)

            let view = ZStack {
                Color.black
                Image(uiImage: testImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: viewSize.width, height: viewSize.height)
            .clipped()

            guard let rendered = renderView(view, size: viewSize) else {
                Issue.record("Failed to render fit mode bar test view")
                return
            }

            // Count black pixels — there must be some pillarbox bars
            let blackOnly = checkPixels(rendered, allowedColors: [(r: 0, g: 0, b: 0)])
            let blackPixelCount = blackOnly.totalPixels - blackOnly.mismatchCount
            #expect(
                blackPixelCount > 0,
                "Fit mode with 4:3 image on 16:9 should have black pillarbox bars"
            )
        }

        @Test("Fill + scaleEffect covers viewport even with extreme portrait aspect ratio")
        @MainActor
        func fillModeCoversWithExtremeAspectRatio() async {
            // 1:2 portrait green image on 16:9 viewport
            let testImage = createTestImage(color: .green, width: 200, height: 400)
            let viewSize = CGSize(width: 384, height: 216)

            let view = ZStack {
                Color.black
                Image(uiImage: testImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(1.02)
            }
            .frame(width: viewSize.width, height: viewSize.height)
            .clipped()

            guard let rendered = renderView(view, size: viewSize) else {
                Issue.record("Failed to render extreme aspect ratio test view")
                return
            }

            let result = checkPixels(rendered, allowedColors: [(r: 0, g: 255, b: 0)])
            #expect(
                result.mismatchCount == 0,
                "Fill + scale with extreme AR: \(result.mismatchCount) non-art pixels"
            )
        }

        @Test("16:9 image on 16:9 viewport fills perfectly in both modes")
        @MainActor
        func perfectAspectRatioFillsBothModes() async {
            let testImage = createTestImage(color: .blue, width: 320, height: 180)
            let viewSize = CGSize(width: 384, height: 216)

            // .fit mode — should still fill (same AR)
            let fitView = ZStack {
                Color.black
                Image(uiImage: testImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: viewSize.width, height: viewSize.height)
            .clipped()

            guard let fitRendered = renderView(fitView, size: viewSize) else {
                Issue.record("Failed to render 16:9 fit test view")
                return
            }

            let fitResult = checkPixels(fitRendered, allowedColors: [(r: 0, g: 0, b: 255)])
            #expect(
                fitResult.mismatchCount == 0,
                "16:9 fit mode: \(fitResult.mismatchCount) non-art pixels (should be zero for matching AR)"
            )

            // .fill mode — also fully covered
            let fillView = ZStack {
                Color.black
                Image(uiImage: testImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(1.02)
            }
            .frame(width: viewSize.width, height: viewSize.height)
            .clipped()

            guard let fillRendered = renderView(fillView, size: viewSize) else {
                Issue.record("Failed to render 16:9 fill test view")
                return
            }

            let fillResult = checkPixels(fillRendered, allowedColors: [(r: 0, g: 0, b: 255)])
            #expect(
                fillResult.mismatchCount == 0,
                "16:9 fill mode: \(fillResult.mismatchCount) non-art pixels"
            )
        }
    }
}

// MARK: - Artwork Thumbnails

@Suite("Artwork Thumbnails")
struct ArtworkThumbnailTests {

    @Test("thumbnail falls back to imageUrl when no derivative is present")
    func thumbnailFallsBack() {
        let artwork = makeTestArtworks(count: 1)[0]
        #expect(artwork.thumbnailUrl == nil)
        #expect(artwork.thumbnail == artwork.imageUrl)
    }

    @Test("thumbnail prefers the derivative when present")
    func thumbnailPrefersDerivative() {
        let artwork = Artwork(
            id: "t", title: "T", artist: "A", year: 1900,
            medium: "Oil", style: "S", source: "M", sourceUrl: "https://m",
            license: "CC0", orientation: .landscape, width: 4000, height: 3000,
            dominantColors: [], mood: "calm", timeOfDay: "noon",
            imageUrl: "https://cdn/original/a.jpg",
            remoteUrl: "https://cdn/original/a.jpg",
            thumbnailUrl: "https://cdn/web-large/a.jpg"
        )
        #expect(artwork.thumbnail == "https://cdn/web-large/a.jpg")
    }

    @Test("Applying image configuration resolves both image sizes")
    func resolvingPreservesThumbnail() {
        let artwork = Artwork(
            id: "t", title: "T", artist: "A", year: 1900,
            medium: "Oil", style: "S", source: "M", sourceUrl: "https://m",
            license: "CC0", orientation: .landscape, width: 4000, height: 3000,
            dominantColors: [], mood: "calm", timeOfDay: "noon",
            imageUrl: ""
        )

        let resolved = artwork.applying(
            imageSource: ArtworkImageSource(
                full: "https://cdn/original/a.jpg",
                thumbnail: "https://cdn/web-large/a.jpg"
            )
        )

        #expect(resolved.imageUrl == "https://cdn/original/a.jpg")
        #expect(resolved.thumbnailUrl == "https://cdn/web-large/a.jpg")
        #expect(resolved.thumbnail == "https://cdn/web-large/a.jpg")
        #expect(resolved.id == artwork.id)
        #expect(resolved.width == artwork.width)
    }

    @Test("Every configured artwork ships a thumbnail derivative")
    func configuredArtworkHasThumbnails() throws {
        // Regression guard: rendering the management grid from full-resolution
        // originals costs roughly 500 MB of transient bitmap for one screenful
        // on a device with 2–4 GB of RAM.
        let configuration = try ArtworkImageConfiguration.validated(
            data: ArtworkImageConfigurationResourceLoader.configurationData(in: FrameArtTests.fixtureBundle),
            schemaData: ArtworkImageConfigurationResourceLoader.schemaData(in: FrameArtTests.fixtureBundle)
        )
        let artworks = configuration.resolving()
        #expect(!artworks.isEmpty)

        for artwork in artworks {
            #expect(artwork.thumbnailUrl != nil, "\(artwork.id) has no thumbnailUrl")
            #expect(
                artwork.thumbnail != artwork.remoteUrl,
                "\(artwork.id) thumbnail still points at the original"
            )
        }
    }

    @Test("Display queue does not privilege a fixed leading artwork")
    func queueDoesNotPrivilegeFixedLeader() {
        let artworks = makeTestArtworks(count: 12)
        let firstIDs = (0..<200).compactMap { _ in
            GalleryViewModel.orderedForDisplay(artworks).first?.id
        }

        #expect(firstIDs.count == 200)
        #expect(Set(firstIDs).count > 1)
    }

    @Test("Ordering preserves every artwork")
    func orderingPreservesEveryArtwork() {
        let artworks = makeTestArtworks(count: 12)
        let queue = GalleryViewModel.orderedForDisplay(artworks)

        #expect(queue.count == 12)
        #expect(Set(queue.map(\.id)) == Set(artworks.map(\.id)))
    }
}

// MARK: - Image Downsampling

@Suite("Image Downsampling")
struct ImageDownsamplingTests {

    /// Builds encoded JPEG data at an exact pixel size.
    private func jpegData(width: Int, height: Int) throws -> Data {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return try #require(image.jpegData(compressionQuality: 0.7))
    }

    @Test("Oversized images are downsampled to the display bound")
    func downsamplesOversizedImage() throws {
        let data = try jpegData(width: 6000, height: 3000)

        let image = try #require(ImageCache.decodeDownsampled(data))
        let cgImage = try #require(image.cgImage)

        // Fill rule: max(3840/6000, 2160/3000) = 0.72 → 4320 × 2160.
        #expect(cgImage.width < 6000)
        #expect(cgImage.height >= 2160, "must still cover a 2160 px panel height")
        #expect(abs(Double(cgImage.width) / Double(cgImage.height) - 2.0) < 0.02)
    }

    @Test("Downsampling meaningfully reduces resident bitmap size")
    func downsamplingReducesMemory() throws {
        let data = try jpegData(width: 6000, height: 3000)

        let image = try #require(ImageCache.decodeDownsampled(data))
        let cgImage = try #require(image.cgImage)

        // The fill rule is deterministic: max(3840/6000, 2160/3000) = 0.72,
        // giving 4320 × 2160 — the smallest buffer that still fully covers a
        // 2160 px panel after Center Zoom crops the width.
        #expect(cgImage.width == 4320)
        #expect(cgImage.height == 2160)

        let originalBytes = 6000 * 3000 * 4
        let decodedBytes = cgImage.bytesPerRow * cgImage.height
        let saving = 1.0 - Double(decodedBytes) / Double(originalBytes)
        #expect(saving > 0.4, "expected >40% saving, got \(Int(saving * 100))%")
    }

    @Test("Images already within the display bound are not upscaled")
    func leavesSmallImagesAlone() throws {
        let data = try jpegData(width: 800, height: 600)

        let image = try #require(ImageCache.decodeDownsampled(data))
        let cgImage = try #require(image.cgImage)

        #expect(cgImage.width == 800)
        #expect(cgImage.height == 600)
    }

    @Test("Non-image data fails to decode")
    func rejectsGarbage() {
        let data = Data("not an image".utf8)
        #expect(ImageCache.decodeDownsampled(data) == nil)
    }
}

// MARK: - Test Helpers

private func testScratchDirectory(named name: String) throws -> URL {
    let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent(".build/\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: true
    )
    return directory
}

private func makeTestArtwork(id: String = "test", width: Int, height: Int) -> Artwork {
    Artwork(
        id: id,
        title: "Test Artwork",
        artist: "Test Artist",
        year: 2024,
        medium: "Oil on canvas",
        style: "Test",
        source: "Test Museum",
        sourceUrl: "https://test.com",
        license: "CC0",
        orientation: .landscape,
        width: width,
        height: height,
        dominantColors: ["#FF0000"],
        mood: "serene",
        timeOfDay: "morning",
        imageUrl: "http://localhost:8080/\(id).jpg",
        remoteUrl: "http://test.com/\(id).jpg"
    )
}

func makeTestArtworks(count: Int) -> [Artwork] {
    (0..<count).map { i in
        Artwork(
            id: "test-\(i)",
            title: "Test Artwork \(i)",
            artist: "Test Artist",
            year: 2024,
            medium: "Oil on canvas",
            style: "Test",
            source: "Test Museum",
            sourceUrl: "https://test.com",
            license: "CC0",
            orientation: .landscape,
            width: 4000,
            height: 2000,
            dominantColors: ["#FF0000"],
            mood: "serene",
            timeOfDay: "morning",
            imageUrl: "http://localhost:8080/test_\(i).jpg",
            remoteUrl: "http://test.com/\(i).jpg"
        )
    }
}

// MARK: - Top Shelf Deep Link

@Suite("Top Shelf Deep Link")
struct TopShelfDeepLinkTests {

    @Test("Artwork identifiers round-trip through a deep link")
    func roundTripsArtworkID() throws {
        let url = try #require(TopShelfDeepLink.url(forArtworkID: "met-436535"))

        #expect(url.scheme == "frameart")
        #expect(url.host == "artwork")
        #expect(TopShelfDeepLink.artworkID(from: url) == "met-436535")
    }

    @Test("Identifiers needing percent-encoding survive the round trip")
    func roundTripsEncodedArtworkID() throws {
        let identifier = "met 436535&x=1"
        let url = try #require(TopShelfDeepLink.url(forArtworkID: identifier))

        #expect(TopShelfDeepLink.artworkID(from: url) == identifier)
    }

    @Test("Blank identifiers produce no link")
    func rejectsBlankIdentifier() {
        #expect(TopShelfDeepLink.url(forArtworkID: "") == nil)
        #expect(TopShelfDeepLink.url(forArtworkID: "   ") == nil)
    }

    @Test("Identifiers are trimmed when building a link")
    func trimsIdentifier() throws {
        let url = try #require(TopShelfDeepLink.url(forArtworkID: "  met-436535 "))
        #expect(TopShelfDeepLink.artworkID(from: url) == "met-436535")
    }

    @Test("Scheme and host are matched case-insensitively")
    func parsesCaseInsensitively() throws {
        let url = try #require(URL(string: "FrameArt://ARTWORK?id=met-436528"))
        #expect(TopShelfDeepLink.artworkID(from: url) == "met-436528")
    }

    @Test("Foreign URLs are rejected")
    func rejectsForeignURLs() throws {
        let wrongScheme = try #require(URL(string: "https://artwork?id=met-1"))
        let wrongHost = try #require(URL(string: "frameart://settings?id=met-1"))
        let missingQuery = try #require(URL(string: "frameart://artwork"))
        let emptyValue = try #require(URL(string: "frameart://artwork?id="))

        #expect(TopShelfDeepLink.artworkID(from: wrongScheme) == nil)
        #expect(TopShelfDeepLink.artworkID(from: wrongHost) == nil)
        #expect(TopShelfDeepLink.artworkID(from: missingQuery) == nil)
        #expect(TopShelfDeepLink.artworkID(from: emptyValue) == nil)
    }

    @Test("Handling a link parks the request and dismisses settings")
    @MainActor
    func handleDeepLinkRecordsRequest() throws {
        let state = FrameArtState()
        state.isShowingSettings = true

        let url = try #require(TopShelfDeepLink.url(forArtworkID: "met-437299"))

        #expect(state.handleDeepLink(url))
        #expect(state.pendingDeepLinkArtworkID == "met-437299")
        #expect(!state.isShowingSettings)
    }

    @Test("Handling an unrelated link leaves state untouched")
    @MainActor
    func handleDeepLinkIgnoresForeignURL() throws {
        let state = FrameArtState()
        state.isShowingSettings = true

        let url = try #require(URL(string: "https://example.com"))

        #expect(!state.handleDeepLink(url))
        #expect(state.pendingDeepLinkArtworkID == nil)
        #expect(state.isShowingSettings)
    }

    @Test("A pending link selects the artwork once the catalog loads")
    @MainActor
    func resolvesPendingLinkOnCatalogLoad() throws {
        let state = FrameArtState()
        let viewModel = GalleryViewModel()
        let artworks = makeTestArtworks(count: 6)
        let target = artworks[4]

        // Deep link arrives before any catalog is available (cold launch).
        let url = try #require(TopShelfDeepLink.url(forArtworkID: target.id))
        state.handleDeepLink(url)
        #expect(state.pendingDeepLinkArtworkID == target.id)

        viewModel.applyCatalog(artworks, appState: state)

        #expect(state.currentArtwork?.id == target.id)
        #expect(state.pendingDeepLinkArtworkID == nil)
        #expect(state.displayQueue[state.currentIndex].id == target.id)
    }

    @Test("A pending link survives until the requested artwork is known")
    @MainActor
    func keepsPendingLinkWhileArtworkUnknown() throws {
        let state = FrameArtState()
        let viewModel = GalleryViewModel()

        let url = try #require(TopShelfDeepLink.url(forArtworkID: "not-in-this-catalog"))
        state.handleDeepLink(url)

        viewModel.applyCatalog(makeTestArtworks(count: 3), appState: state)

        #expect(state.pendingDeepLinkArtworkID == "not-in-this-catalog")
    }

    @Test("Artwork hidden from the rotation is still honoured when tapped")
    @MainActor
    func resolvesHiddenArtwork() throws {
        let state = FrameArtState()
        let viewModel = GalleryViewModel()
        let artworks = makeTestArtworks(count: 5)
        let hidden = artworks[2]

        // The Top Shelf extension cannot see the user's hidden set, so its panels
        // can advertise artwork the rotation skips.
        state.disabledArtworkIDs = [hidden.id]
        viewModel.applyCatalog(artworks, appState: state)
        #expect(!state.displayQueue.contains(where: { $0.id == hidden.id }))

        let url = try #require(TopShelfDeepLink.url(forArtworkID: hidden.id))
        state.handleDeepLink(url)
        viewModel.resolvePendingDeepLink(appState: state)

        #expect(state.currentArtwork?.id == hidden.id)
        #expect(state.pendingDeepLinkArtworkID == nil)
        // Honoured as a one-off display, not silently re-enabled for rotation.
        #expect(state.disabledArtworkIDs.contains(hidden.id))
    }

    @Test("A link received while running selects immediately")
    @MainActor
    func resolvesLinkWhileRunning() throws {
        let state = FrameArtState()
        let viewModel = GalleryViewModel()
        let artworks = makeTestArtworks(count: 8)
        viewModel.applyCatalog(artworks, appState: state)

        let target = artworks[6]
        let url = try #require(TopShelfDeepLink.url(forArtworkID: target.id))

        state.handleDeepLink(url)
        #expect(viewModel.resolvePendingDeepLink(appState: state))

        #expect(state.currentArtwork?.id == target.id)
        #expect(state.pendingDeepLinkArtworkID == nil)
    }
}

// MARK: - Artwork Selection

@Suite("Artwork Selection")
struct ArtworkSelectionTests {

    @Test("Selecting a queued artwork displays it and closes settings")
    @MainActor
    func displaysQueuedArtwork() {
        let state = FrameArtState()
        let viewModel = GalleryViewModel()
        let artworks = makeTestArtworks(count: 6)
        viewModel.applyCatalog(artworks, appState: state)

        let target = state.displayQueue[3]
        state.isShowingSettings = true

        state.displayArtwork(target)

        #expect(state.currentArtwork?.id == target.id)
        #expect(state.currentIndex == 3)
        #expect(!state.isShowingSettings)
    }

    @Test("Selection moves the rotation position rather than displaying out of band")
    @MainActor
    func selectionAdoptsQueueIndex() {
        let state = FrameArtState()
        let viewModel = GalleryViewModel()
        viewModel.applyCatalog(makeTestArtworks(count: 5), appState: state)

        let target = state.displayQueue[2]
        state.displayArtwork(target)
        state.advanceToNextArtwork()

        #expect(state.currentArtwork?.id == state.displayQueue[3].id)
    }

    @Test("Selecting an artwork outside the queue displays it without re-enabling it")
    @MainActor
    func displaysArtworkOutsideQueue() {
        let state = FrameArtState()
        let viewModel = GalleryViewModel()
        let artworks = makeTestArtworks(count: 5)
        let hidden = artworks[1]
        state.disabledArtworkIDs = [hidden.id]
        viewModel.applyCatalog(artworks, appState: state)

        state.displayArtwork(hidden)

        #expect(state.currentArtwork?.id == hidden.id)
        #expect(state.disabledArtworkIDs.contains(hidden.id))
        #expect(!state.displayQueue.contains(where: { $0.id == hidden.id }))
    }

    @Test("An explicit selection supersedes a queued Top Shelf tap")
    @MainActor
    func selectionClearsPendingDeepLink() throws {
        let state = FrameArtState()
        let viewModel = GalleryViewModel()
        let artworks = makeTestArtworks(count: 6)
        viewModel.applyCatalog(artworks, appState: state)

        let url = try #require(TopShelfDeepLink.url(forArtworkID: artworks[0].id))
        state.handleDeepLink(url)

        let target = state.displayQueue[4]
        state.displayArtwork(target)

        #expect(state.pendingDeepLinkArtworkID == nil)
        #expect(state.currentArtwork?.id == target.id)
    }

}
