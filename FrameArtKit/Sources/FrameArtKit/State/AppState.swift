import Foundation
import SwiftUI

// MARK: - Ambient Mode

/// The ambient adaptation strategy used to adjust artwork display.
public enum AmbientMode: String, CaseIterable, Codable, Sendable {
    /// No ambient adaptation — static display.
    case off = "Off"
    /// Time-of-day color temperature + HomeKit light state.
    case basic = "Basic"
    /// Aqara FP2 lux + presence with fallback to basic.
    case sensor = "Sensor"
}

// MARK: - Matte Style

/// Digital frame border style surrounding the artwork.
public enum MatteStyle: String, CaseIterable, Codable, Sendable {
    case none = "None"
    case thin = "Thin"
    case wide = "Wide"
    case shadowbox = "Shadowbox"
}

// MARK: - Matte Color

/// Color of the digital matte border.
public enum MatteColor: String, CaseIterable, Codable, Sendable {
    case white = "White"
    case black = "Black"
    case cream = "Cream"
    case gray = "Gray"
}

// MARK: - Frame Style

/// Picture frame style surrounding the artwork.
public enum FrameStyle: String, CaseIterable, Codable, Sendable {
    case none = "None"
    case classic = "Classic"
    case modern = "Modern"
    case ornate = "Ornate"
}

public extension FrameStyle {

    /// Inset applied to the artwork when this frame style is active.
    var inset: CGFloat {
        switch self {
        case .none: 0
        case .classic: 50
        case .modern: 24
        case .ornate: 70
        }
    }
}

// MARK: - Rotation Interval

/// Time interval between automatic artwork changes.
public enum RotationInterval: Int, CaseIterable, Codable, Sendable {
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case thirtyMinutes = 1800
    case oneHour = 3600
    case fourHours = 14400

    public var displayName: String {
        switch self {
        case .fiveMinutes: "5 minutes"
        case .fifteenMinutes: "15 minutes"
        case .thirtyMinutes: "30 minutes"
        case .oneHour: "1 hour"
        case .fourHours: "4 hours"
        }
    }

    /// Abbreviated name for segmented picker controls.
    public var shortName: String {
        switch self {
        case .fiveMinutes: "5m"
        case .fifteenMinutes: "15m"
        case .thirtyMinutes: "30m"
        case .oneHour: "1h"
        case .fourHours: "4h"
        }
    }
}

// MARK: - Brightness Limits

/// The dimmest brightness the display is allowed to use while someone is
/// present (i.e. not in eco mode).
///
/// This is the *floor* of the sensor brightness ramp: in a fully dark room
/// (but with presence still detected) the display settles to this level
/// instead of going black. It is also where an empty room settles when eco
/// mode is switched off; only eco mode itself goes below this floor.
public enum MinBrightness: Double, CaseIterable, Codable, Sendable {
    case p5 = 0.05
    case p10 = 0.10
    case p15 = 0.15
    case p20 = 0.20
    case p30 = 0.30

    /// Human-readable percentage label for UI controls.
    public var displayName: String { "\(Int((rawValue * 100).rounded()))%" }
}

/// The brightest brightness the display is allowed to use.
///
/// This is the *ceiling* of the sensor brightness ramp: in a bright / daylit
/// room the display rises to this level. Lowering it prevents the artwork
/// from ever reaching full-panel brightness, which is gentler on OLED panels
/// and in dark viewing environments.
public enum MaxBrightness: Double, CaseIterable, Codable, Sendable {
    case p70 = 0.70
    case p80 = 0.80
    case p90 = 0.90
    case p100 = 1.00

    /// Human-readable percentage label for UI controls.
    public var displayName: String { "\(Int((rawValue * 100).rounded()))%" }
}

// MARK: - App State

/// Root observable state for the FrameArt application.
///
/// `FrameArtState` is the single source of truth for all UI state. It is injected
/// into the SwiftUI environment at the app root and consumed by all views.
///
/// User-configurable settings are automatically persisted to `UserDefaults`
/// and restored on initialization.
@Observable
@MainActor
public final class FrameArtState {

    // MARK: UserDefaults Keys

    private enum DefaultsKey {
        static let ambientMode = "ambientMode"
        static let ecoModeEnabled = "ecoModeEnabled"
        static let matteStyle = "matteStyle"
        static let matteColor = "matteColor"
        static let frameStyle = "frameStyle"
        static let rotationInterval = "rotationInterval"
        static let centerZoomEnabled = "centerZoomEnabled"
        static let minBrightness = "minBrightness"
        static let maxBrightness = "maxBrightness"
        static let selectedRoomName = "selectedRoomName"
        static let selectedLightIDs = "selectedLightIDs"
        static let disabledArtworkIDs = "disabledArtworkIDs"
        static let isDebugMode = "isDebugMode"
    }

    // MARK: Navigation

    /// Whether the settings screen is covering the gallery.
    ///
    /// Settings is the gallery's only modal: clicking the Siri Remote from the
    /// artwork opens it directly. There is no separate browser — picking a
    /// specific piece is done by swiping left/right on the gallery, or from
    /// Manage Gallery, and everything else about the frame is a setting.
    public var isShowingSettings = false

    // MARK: Gallery

    /// The currently displayed artwork.
    public var currentArtwork: Artwork?

    /// Identifier of an artwork requested by a Top Shelf deep link that has not
    /// been applied yet.
    ///
    /// A deep link routinely arrives before the catalog is ready — tapping a Top
    /// Shelf panel from the Home screen cold-launches the app, and `onOpenURL`
    /// fires long before artwork metadata has been resolved. Parking the request
    /// here rather than dropping it lets ``GalleryViewModel`` apply it the moment
    /// a display queue exists, so the tap is honoured instead of silently losing
    /// out to whichever artwork the queue happened to open on.
    public var pendingDeepLinkArtworkID: String?

    /// Index into the display queue.
    public var currentIndex: Int = 0

    /// Ordered list of artwork to rotate through.
    public var displayQueue: [Artwork] = []

    // MARK: Ambient

    /// Active ambient adaptation mode.
    ///
    /// Defaults to ``AmbientMode/off`` so a fresh install hangs the artwork and
    /// nothing else. The other modes read HomeKit accessories, which would
    /// otherwise prompt for Home access on first launch before the user has
    /// asked for anything that needs it.
    public var ambientMode: AmbientMode = .off {
        didSet { UserDefaults.standard.set(ambientMode.rawValue, forKey: DefaultsKey.ambientMode) }
    }

    /// Whether the frame blanks itself once the room is confirmed empty.
    ///
    /// Eco mode is *triggered* by the environment — a vacancy that outlasts the
    /// grace period, or a lights-off empty room — but whether the frame acts on
    /// that trigger is the user's call, because the consequence reaches beyond
    /// the app:
    ///
    /// - `false` — the artwork stays up, holding the dimmest brightness the
    ///   configured range allows, and the Apple TV is kept awake.
    /// - `true` — the screen goes black and the idle timer is released so the
    ///   Apple TV can sleep. Most televisions respond to the dropped HDMI
    ///   signal by powering off, and because the app is suspended at that point
    ///   the sensor can no longer wake it — only the remote can.
    ///
    /// Defaults to `false`. Blanking is an energy-saving opt-in; a picture
    /// frame that switches the television off is not what someone expects from
    /// simply enabling ambient adaptation.
    public var ecoModeEnabled: Bool = false {
        didSet { UserDefaults.standard.set(ecoModeEnabled, forKey: DefaultsKey.ecoModeEnabled) }
    }

    /// Current computed brightness (0.0–1.0).
    public var brightness: Double = 1.0

    /// Current color temperature in Kelvin-like units (2400–6500).
    public var colorTemperature: Double = 5000

    /// Whether a person is detected in the room.
    public var isPresenceDetected: Bool = true

    /// Whether eco mode (screen black) is currently active.
    ///
    /// Only ever `true` while ``ecoModeEnabled`` is set, so this doubles as the
    /// signal that the app should release the idle timer and let the Apple TV
    /// sleep.
    public var isEcoMode: Bool = false

    /// Raw lux reading from sensor.
    public var luxLevel: Double = 500

    // MARK: Settings

    /// Matte border style.
    public var matteStyle: MatteStyle = .thin {
        didSet { UserDefaults.standard.set(matteStyle.rawValue, forKey: DefaultsKey.matteStyle) }
    }

    /// Matte border color.
    public var matteColor: MatteColor = .black {
        didSet { UserDefaults.standard.set(matteColor.rawValue, forKey: DefaultsKey.matteColor) }
    }

    /// Picture frame style surrounding the artwork.
    public var frameStyle: FrameStyle = .none {
        didSet { UserDefaults.standard.set(frameStyle.rawValue, forKey: DefaultsKey.frameStyle) }
    }

    /// Auto-rotation interval.
    public var rotationInterval: RotationInterval = .thirtyMinutes {
        didSet { UserDefaults.standard.set(rotationInterval.rawValue, forKey: DefaultsKey.rotationInterval) }
    }

    /// Dimmest brightness allowed while presence is detected (ramp floor).
    ///
    /// Drives the low end of the sensor-mode lux → brightness ramp. In a dark
    /// room the display settles here rather than going black, whether or not
    /// anyone is present. Only ``ecoModeEnabled`` takes it lower.
    public var minBrightness: MinBrightness = .p15 {
        didSet { UserDefaults.standard.set(minBrightness.rawValue, forKey: DefaultsKey.minBrightness) }
    }

    /// Brightest brightness allowed (ramp ceiling).
    ///
    /// Drives the high end of the sensor-mode lux → brightness ramp, reached
    /// in a bright / daylit room.
    public var maxBrightness: MaxBrightness = .p100 {
        didSet { UserDefaults.standard.set(maxBrightness.rawValue, forKey: DefaultsKey.maxBrightness) }
    }

    /// Whether Center Zoom mode is active.
    ///
    /// When enabled, artwork is displayed with `.fill` content mode (center-cropped
    /// to fill the entire screen). Images that would lose more than 15% of their
    /// visible area when cropped to a 16:9 screen are automatically excluded from
    /// the display queue. When disabled, artwork is displayed with `.fit` content
    /// mode showing the full image with letterboxing.
    public var centerZoomEnabled: Bool = false {
        didSet { UserDefaults.standard.set(centerZoomEnabled, forKey: DefaultsKey.centerZoomEnabled) }
    }

    /// Selected HomeKit room name for monitoring.
    public var selectedRoomName: String? {
        didSet { UserDefaults.standard.set(selectedRoomName, forKey: DefaultsKey.selectedRoomName) }
    }

    /// IDs of HomeKit lights the user selected for ambient monitoring.
    ///
    /// Each entry is a ``HomeKitLight/id`` (UUID string) corresponding to an
    /// `HMAccessory.uniqueIdentifier`. The app monitors these lights to
    /// determine room lighting state and average brightness for ambient
    /// adaptation. An empty set means no specific lights are monitored.
    public var selectedLightIDs: Set<String> = [] {
        didSet { UserDefaults.standard.set(Array(selectedLightIDs), forKey: DefaultsKey.selectedLightIDs) }
    }

    /// Stable IDs of artworks excluded from the display rotation.
    ///
    /// Keying this preference by ``Artwork/id`` keeps it intact when a remote
    /// image location changes.
    public var disabledArtworkIDs: Set<String> = [] {
        didSet { persistDisabledArtworkIDs() }
    }

    // MARK: Debug

    /// Whether debug mode is active (shows debug overlay).
    public var isDebugMode: Bool = false {
        didSet { UserDefaults.standard.set(isDebugMode, forKey: DefaultsKey.isDebugMode) }
    }

    /// Optional lux override for testing. When set, ambient engines use this instead of real sensor data.
    public var debugLuxOverride: Double?

    /// Whether to simulate presence detection in debug mode.
    public var debugPresenceOverride: Bool?

    // MARK: - Methods

    /// Records a Top Shelf deep link so the gallery can jump to the tapped artwork.
    ///
    /// The request is only *recorded* here, never resolved: `FrameArtState` holds
    /// the display queue but not the full catalog, and on a cold launch neither
    /// exists yet. ``GalleryViewModel/resolvePendingDeepLink(appState:)`` performs
    /// the lookup as soon as artwork metadata is available.
    ///
    /// Any open settings screen is dismissed, because the user asked for a
    /// specific picture and expects to land on the gallery showing it.
    ///
    /// - Parameter url: The URL delivered by SwiftUI's `onOpenURL`.
    /// - Returns: `true` when `url` was a recognised FrameArt artwork link.
    @discardableResult
    public func handleDeepLink(_ url: URL) -> Bool {
        guard let artworkID = TopShelfDeepLink.artworkID(from: url) else {
            return false
        }

        isShowingSettings = false
        pendingDeepLinkArtworkID = artworkID
        return true
    }

    /// Hangs the given artwork immediately and returns to the gallery.
    ///
    /// When the piece is part of the display queue its index is adopted too, so
    /// automatic rotation, prefetching, and left/right navigation all continue
    /// from the user's choice rather than resuming wherever the queue happened
    /// to be. A piece outside the queue — one hidden in Manage Gallery, or one
    /// Center Zoom filtered out — is still honoured, but as a one-off display
    /// that does not re-enter the rotation.
    ///
    /// - Parameter artwork: The artwork to display.
    public func displayArtwork(_ artwork: Artwork) {
        if let index = displayQueue.firstIndex(where: { $0.id == artwork.id }) {
            currentIndex = index
            currentArtwork = displayQueue[index]
        } else {
            currentArtwork = artwork
        }

        // A newer explicit choice supersedes any Top Shelf tap still queued up.
        pendingDeepLinkArtworkID = nil
        isShowingSettings = false
    }

    /// Advances to the next artwork in the display queue.
    ///
    /// Captures the queue locally to avoid an out-of-bounds crash if
    /// ``refilterQueue`` replaces `displayQueue` between the count check
    /// and the subscript access.
    public func advanceToNextArtwork() {
        let queue = displayQueue
        guard !queue.isEmpty else { return }
        currentIndex = (currentIndex + 1) % queue.count
        currentArtwork = queue[currentIndex]
    }

    /// Returns to the previous artwork in the display queue.
    ///
    /// Decrements ``currentIndex`` with wrap-around so that moving back
    /// from the first item lands on the last item in the queue, then
    /// updates ``currentArtwork`` to the newly selected entry.
    ///
    /// The queue is captured locally to avoid an out-of-bounds crash if
    /// ``refilterQueue`` replaces `displayQueue` concurrently.
    public func goToPreviousArtwork() {
        let queue = displayQueue
        guard !queue.isEmpty else { return }
        currentIndex = (currentIndex - 1 + queue.count) % queue.count
        currentArtwork = queue[currentIndex]
    }

    /// Returns whether the given artwork is enabled (not in the disabled set).
    ///
    /// - Parameter artwork: The artwork to check.
    /// - Returns: `true` if the artwork is enabled for display.
    public func isArtworkEnabled(_ artwork: Artwork) -> Bool {
        !disabledArtworkIDs.contains(artwork.id)
    }

    /// Toggles whether the given artwork is excluded from display rotation.
    ///
    /// If the artwork's ID is currently in ``disabledArtworkIDs``,
    /// it is removed (re-enabled). Otherwise it is added (disabled).
    ///
    /// - Parameter artwork: The artwork to toggle.
    public func toggleArtworkEnabled(_ artwork: Artwork) {
        if disabledArtworkIDs.contains(artwork.id) {
            disabledArtworkIDs.remove(artwork.id)
        } else {
            disabledArtworkIDs.insert(artwork.id)
        }
    }

    /// Clears all disabled artwork URLs and persists the change.
    ///
    /// After calling this method, every artwork in the catalog will be
    /// eligible for display rotation.
    public func resetAllDisabledArtworks() {
        disabledArtworkIDs.removeAll()
    }

    // MARK: - Initialization

    public init() {
        let defaults = UserDefaults.standard

        if let raw = defaults.string(forKey: DefaultsKey.ambientMode),
           let value = AmbientMode(rawValue: raw) {
            ambientMode = value
        }

        if defaults.object(forKey: DefaultsKey.ecoModeEnabled) != nil {
            ecoModeEnabled = defaults.bool(forKey: DefaultsKey.ecoModeEnabled)
        }

        if let raw = defaults.string(forKey: DefaultsKey.matteStyle),
           let value = MatteStyle(rawValue: raw) {
            matteStyle = value
        }

        if let raw = defaults.string(forKey: DefaultsKey.matteColor),
           let value = MatteColor(rawValue: raw) {
            matteColor = value
        }

        if let raw = defaults.string(forKey: DefaultsKey.frameStyle),
           let value = FrameStyle(rawValue: raw) {
            frameStyle = value
        }

        let intervalRaw = defaults.integer(forKey: DefaultsKey.rotationInterval)
        if intervalRaw != 0, let value = RotationInterval(rawValue: intervalRaw) {
            rotationInterval = value
        }

        if defaults.object(forKey: DefaultsKey.centerZoomEnabled) != nil {
            centerZoomEnabled = defaults.bool(forKey: DefaultsKey.centerZoomEnabled)
        }

        if defaults.object(forKey: DefaultsKey.minBrightness) != nil,
           let value = MinBrightness(rawValue: defaults.double(forKey: DefaultsKey.minBrightness)) {
            minBrightness = value
        }

        if defaults.object(forKey: DefaultsKey.maxBrightness) != nil,
           let value = MaxBrightness(rawValue: defaults.double(forKey: DefaultsKey.maxBrightness)) {
            maxBrightness = value
        }

        selectedRoomName = defaults.string(forKey: DefaultsKey.selectedRoomName)

        let savedLightIDs = defaults.stringArray(forKey: DefaultsKey.selectedLightIDs) ?? []
        selectedLightIDs = Set(savedLightIDs)

        let savedDisabledIDs = defaults.stringArray(forKey: DefaultsKey.disabledArtworkIDs) ?? []
        disabledArtworkIDs = Set(savedDisabledIDs)

        #if DEBUG
        if defaults.object(forKey: DefaultsKey.isDebugMode) != nil {
            isDebugMode = defaults.bool(forKey: DefaultsKey.isDebugMode)
        }
        #else
        // Debug tooling is compiled out of release builds, so a `true` value
        // left behind by a development install on the same device must not be
        // restored: ``GalleryView`` hides its fullscreen settings button while
        // debug mode is active, and with no debug overlay compiled in to
        // replace it the user would be left with no way to reach Settings.
        isDebugMode = false
        #endif
    }

    // MARK: - Persistence

    /// Saves the disabled artwork ID set to UserDefaults.
    private func persistDisabledArtworkIDs() {
        UserDefaults.standard.set(
            Array(disabledArtworkIDs).sorted(),
            forKey: DefaultsKey.disabledArtworkIDs
        )
    }
}
