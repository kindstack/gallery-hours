import XCTest

/// UI tests for the FrameArt tvOS application.
///
/// The smoke test launches with clean preferences so persisted HomeKit
/// selections cannot trigger a permission prompt ahead of the gallery.
final class FrameArtUITests: XCTestCase {

    /// Verifies the app launches and the gallery opens Settings.
    ///
    /// Clicking the artwork goes straight to Settings — there is no browse
    /// screen in between — so this also guards the one-click contract.
    @MainActor
    func testAppLaunchesAndOpensSettings() throws {
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launchArguments = ["-resetUserDefaults"]
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        dismissHomeKitPermissionIfNeeded()

        let gallery = app.buttons["galleryView"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 5), "Gallery view should appear on launch")

        XCUIRemote.shared.press(.select)

        let settings = app.navigationBars["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "Selecting the gallery should open Settings")

        let ecoToggle = app.switches["ecoModeToggle"]
        XCTAssertTrue(ecoToggle.waitForExistence(timeout: 5), "Eco Mode must be reachable in one click")
    }

    /// Verifies that moving focus across a settings row changes nothing.
    ///
    /// tvOS's segmented picker commits its selection as focus moves, which made
    /// simply crossing the panel destructive: sliding the remote from the left
    /// column to the right dragged the frame style, rotation interval, and
    /// brightness limits along with it, and there was no way to look at an
    /// option without also choosing it.
    ///
    /// The options are now focusable buttons that only commit on click. This
    /// walks focus onto an *unselected* option, proves the selection did not
    /// follow, and then clicks to prove the control still works — so the test
    /// cannot pass merely because focus never arrived.
    ///
    /// The Frame row is used rather than Ambient Mode because selecting a
    /// sensor-backed ambient mode would raise a HomeKit permission prompt.
    @MainActor
    func testMovingFocusDoesNotChangeSettings() throws {
        continueAfterFailure = false

        let app = XCUIApplication()
        app.launchArguments = ["-resetUserDefaults"]
        app.launch()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        dismissHomeKitPermissionIfNeeded()

        let gallery = app.buttons["galleryView"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 5), "Gallery view should appear on launch")

        XCUIRemote.shared.press(.select)

        let frameRow = app.otherElements["frameStylePicker"]
        XCTAssertTrue(frameRow.waitForExistence(timeout: 5), "Frame row should appear")

        let selectionBefore = frameRow.value as? String
        XCTAssertNotNil(selectionBefore, "Option rows must publish their selection as an accessibility value")

        // Walk right until an option that is *not* the current selection holds
        // focus. Crossing the whole left column first is the exact gesture that
        // used to mutate everything it passed over.
        let classic = app.buttons["Classic"]
        XCTAssertTrue(classic.waitForExistence(timeout: 5), "Frame options should be individually focusable")

        var pressesRemaining = 10
        while !classic.hasFocus && pressesRemaining > 0 {
            XCUIRemote.shared.press(.right)
            pressesRemaining -= 1
        }
        XCTAssertTrue(classic.hasFocus, "Focus should be able to reach an unselected Frame option")

        XCTAssertEqual(
            frameRow.value as? String,
            selectionBefore,
            "Moving focus onto an option must not select it"
        )

        // The control must still be usable — otherwise "nothing changed" would
        // be trivially true.
        XCUIRemote.shared.press(.select)
        XCTAssertEqual(frameRow.value as? String, "Classic", "Clicking an option must select it")
    }

    @MainActor
    private func dismissHomeKitPermissionIfNeeded() {
        let systemApplications = [
            XCUIApplication(bundleIdentifier: "com.apple.TVSystemUIService"),
            XCUIApplication(bundleIdentifier: "com.apple.PineBoard"),
        ]
        guard let denyButton = systemApplications.lazy
            .map({ $0.buttons["Don’t Allow"].firstMatch })
            .first(where: { $0.waitForExistence(timeout: 1) })
        else {
            return
        }

        XCUIRemote.shared.press(.down)
        XCUIRemote.shared.press(.left)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(denyButton.waitForNonExistence(timeout: 5), "HomeKit permission alert should dismiss")
    }
}
