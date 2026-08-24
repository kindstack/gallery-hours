import Foundation

// MARK: - HomeKitLight

/// A lightweight value type representing a HomeKit lightbulb accessory.
///
/// `HomeKitLight` captures the essential identifying and state information
/// from an `HMAccessory` whose services include `HMServiceTypeLightbulb`.
/// It is used to display a list of available lights for the user to select
/// which ones FrameArt should monitor for ambient adaptation.
///
/// ## Identification
///
/// The ``id`` property corresponds to the `HMAccessory.uniqueIdentifier`
/// UUID string. This remains stable across app launches and HomeKit
/// reconfigurations, making it safe to persist in user preferences.
///
/// ## Thread Safety
///
/// `HomeKitLight` conforms to `Sendable` and is safe to pass across
/// concurrency boundaries. All properties are value types.
public struct HomeKitLight: Identifiable, Hashable, Sendable {

    /// Stable unique identifier derived from `HMAccessory.uniqueIdentifier`.
    ///
    /// This UUID string persists across app launches and can be saved in
    /// user preferences to remember which lights the user selected.
    public let id: String

    /// Human-readable name of the accessory (e.g., "Living Room Lamp").
    public let name: String

    /// Name of the HomeKit room the accessory is assigned to.
    public let roomName: String

    /// Whether the lightbulb is currently powered on.
    public var isOn: Bool

    /// Current brightness level as a percentage (0–100).
    ///
    /// A value of `0` means the light is at its dimmest (or off),
    /// while `100` means full brightness. Accessories that do not
    /// support brightness report a default of `100` when on and `0`
    /// when off.
    public var brightness: Int

    public init(id: String, name: String, roomName: String, isOn: Bool, brightness: Int) {
        self.id = id
        self.name = name
        self.roomName = roomName
        self.isOn = isOn
        self.brightness = brightness
    }
}
