import Foundation

// MARK: - SensorRoom

/// A HomeKit room that exposes at least one sensor FrameArt can read.
///
/// Sensor mode scopes every read to a single room and only understands two
/// characteristics: ambient light level (lux) and occupancy. A room containing
/// neither is useless for ambient adaptation, so only rooms represented by a
/// `SensorRoom` are offered in Settings → Sensor Setup → Sensor Room.
///
/// ## Identification
///
/// Rooms are identified by name because that is what ``HomeKitBridge``
/// filters on and what is persisted in ``FrameArtState/selectedRoomName``.
/// Names are unique within a HomeKit home; where multiple homes contain rooms
/// with the same name, their sensors are merged into a single entry, matching
/// the bridge's own name-based lookup.
///
/// ## Thread Safety
///
/// `SensorRoom` conforms to `Sendable` and is safe to pass across concurrency
/// boundaries. All properties are value types.
public struct SensorRoom: Identifiable, Hashable, Sendable {

    /// Room name, which is also its stable identity.
    public let name: String

    /// Whether the room exposes an ambient light level characteristic.
    ///
    /// Drives ``SensorAmbientEngine``'s lux → brightness ramp. Without it the
    /// engine falls back to the time-of-day curve.
    public let hasLightSensor: Bool

    /// Whether the room exposes an occupancy characteristic.
    ///
    /// Drives presence detection and, after the absence timeout, eco mode.
    /// Without it presence is assumed present and the display never fades.
    public let hasOccupancySensor: Bool

    public var id: String { name }

    public init(name: String, hasLightSensor: Bool, hasOccupancySensor: Bool) {
        self.name = name
        self.hasLightSensor = hasLightSensor
        self.hasOccupancySensor = hasOccupancySensor
    }

    /// Short human-readable summary of what the room can provide.
    ///
    /// Used as the subtitle in the room picker so the consequences of a
    /// partial setup are visible before the room is selected.
    public var capabilityDescription: String {
        switch (hasLightSensor, hasOccupancySensor) {
        case (true, true):
            "Ambient light · Presence"
        case (true, false):
            "Ambient light only — no presence, so eco mode stays off"
        case (false, true):
            "Presence only — brightness follows time of day"
        case (false, false):
            // ``make(name:characteristicTypes:lightLevelType:occupancyType:)``
            // never yields this, but the picker synthesises it to keep a stale
            // selection visible after its sensor disappears from HomeKit.
            "Sensor unavailable — select another room"
        }
    }
}

// MARK: - Classification

public extension SensorRoom {

    /// Builds a ``SensorRoom`` from the characteristic types found in a room.
    ///
    /// Returns `nil` when the room exposes neither characteristic FrameArt can
    /// use, which is what filters roomless-sensor entries out of the picker.
    ///
    /// Kept free of HomeKit types so the classification rule can be tested
    /// without an `HMHomeManager`, which has no Simulator runtime.
    ///
    /// - Parameters:
    ///   - name: The room name.
    ///   - characteristicTypes: Every characteristic type string found on the
    ///     accessories in that room.
    ///   - lightLevelType: The characteristic type identifying ambient light.
    ///   - occupancyType: The characteristic type identifying occupancy.
    /// - Returns: A populated ``SensorRoom``, or `nil` if the room has neither.
    static func make(
        name: String,
        characteristicTypes: some Sequence<String>,
        lightLevelType: String,
        occupancyType: String
    ) -> SensorRoom? {
        var hasLight = false
        var hasOccupancy = false

        for type in characteristicTypes {
            if type == lightLevelType { hasLight = true }
            if type == occupancyType { hasOccupancy = true }
            if hasLight && hasOccupancy { break }
        }

        guard hasLight || hasOccupancy else { return nil }

        return SensorRoom(
            name: name,
            hasLightSensor: hasLight,
            hasOccupancySensor: hasOccupancy
        )
    }
}
