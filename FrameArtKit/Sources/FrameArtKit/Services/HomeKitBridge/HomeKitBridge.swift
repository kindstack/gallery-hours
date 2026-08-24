import Foundation
import HomeKit

// MARK: - HomeKitBridgeProtocol

/// Protocol defining the interface for reading HomeKit sensor data.
///
/// Conforming types provide ambient light level, occupancy detection, and
/// light-on/off state for a monitored room. All read methods return optional
/// values — `nil` indicates the data is unavailable (e.g., no sensor found,
/// HomeKit not authorized, or running in Simulator).
///
/// ``AmbientController`` and ``SensorAmbientEngine`` both depend on this
/// abstraction rather than on ``HomeKitBridge`` directly, because the concrete
/// bridge wraps `HMHomeManager`, which has no Simulator runtime and so cannot
/// be exercised by tests.
protocol HomeKitBridgeProtocol: AnyObject, Sendable {

    /// The room whose accessories should be monitored.
    ///
    /// All sensor reads are scoped to this room; while it is `nil` there are no
    /// accessories to query and every read returns `nil`.
    @MainActor var selectedRoomName: String? { get set }

    /// Initializes HomeKit discovery, triggering the authorization prompt.
    @MainActor func requestAuthorization()

    /// Rooms exposing at least one characteristic FrameArt can read.
    ///
    /// Used to validate and auto-select ``selectedRoomName``; rooms with
    /// neither an ambient light nor an occupancy characteristic cannot drive
    /// sensor mode.
    @MainActor var availableSensorRooms: [SensorRoom] { get }

    /// Returns the current ambient light level in lux from a light sensor.
    ///
    /// - Returns: The lux value, or `nil` if no light sensor is available.
    @MainActor func currentLux() async -> Double?

    /// Returns whether the monitored room is currently occupied.
    ///
    /// - Returns: `true` if occupancy is detected, `false` if not, or `nil`
    ///   if no occupancy sensor is available.
    @MainActor func isOccupied() async -> Bool?

    /// Begins delivering occupancy changes for the selected room via HomeKit
    /// event notifications instead of polling.
    ///
    /// - Parameter onChange: Closure invoked on the main actor with each pushed
    ///   occupancy value.
    @MainActor func startOccupancyMonitoring(onChange: @escaping @MainActor (Bool) -> Void)

    /// Stops occupancy change notifications and releases the delegate.
    @MainActor func stopOccupancyMonitoring()

    /// Checks whether any of the specified lights are currently powered on.
    ///
    /// - Parameter ids: A set of `HomeKitLight` identifiers to check.
    /// - Returns: `true` if at least one power-state read succeeds and reports
    ///   on, `false` if at least one power-state read succeeds and every
    ///   successful read is off, or `nil` if no matching accessory exists or no
    ///   matching light's power state could be read.
    @MainActor func areLightsOn(ids: Set<String>) async -> Bool?

    /// Returns the average brightness of the specified lights on a 0–1 scale.
    ///
    /// - Parameter ids: A set of `HomeKitLight` identifiers to average.
    /// - Returns: The mean brightness (0.0–1.0), counting successfully read
    ///   powered-off lights as `0`, or `nil` if no matching accessory exists or
    ///   no matching light produced a usable brightness contribution.
    @MainActor func averageBrightness(ids: Set<String>) async -> Double?
}

// MARK: - HomeKitBridge

/// HomeKit integration service that reads sensor data from a selected room.
///
/// `HomeKitBridge` wraps `HMHomeManager` to discover rooms and read sensor
/// values (light level, occupancy, light power state) from HomeKit accessories.
/// It uses an internal delegate helper to handle `HMHomeManagerDelegate` callbacks.
///
/// ## Setup
///
/// 1. Call ``requestAuthorization()`` to initialize the `HMHomeManager` and
///    begin home discovery.
/// 2. Once ``isAuthorized`` becomes `true`, ``availableRooms`` will be populated.
/// 3. Set ``selectedRoomName`` to filter which room's accessories are queried.
/// 4. Call ``currentLux()`` or ``isOccupied()`` as needed.
///
/// ## Simulator Safety
///
/// HomeKit is unavailable in the Simulator. All read methods gracefully return
/// `nil` when the home manager has no homes or accessories.
///
/// ## Usage
///
/// ```swift
/// let bridge = HomeKitBridge()
/// bridge.requestAuthorization()
/// bridge.selectedRoomName = "Living Room"
/// let lux = await bridge.currentLux()
/// ```
@Observable
@MainActor
public final class HomeKitBridge: HomeKitBridgeProtocol {

    // MARK: - Published State

    /// Names of all rooms discovered across all homes.
    ///
    /// Includes rooms with no sensors; use ``availableSensorRooms`` for the
    /// subset that is actually usable in sensor mode. Retained so the UI can
    /// distinguish "HomeKit hasn't loaded yet" from "you have rooms, but none
    /// of them contain a sensor".
    private(set) var availableRooms: [String] = []

    /// Rooms that expose at least one characteristic FrameArt can read.
    ///
    /// Sensor mode only understands ambient light level and occupancy, so a
    /// room containing neither cannot drive anything. Offering such rooms in
    /// the picker invites a selection that silently does nothing, so the
    /// picker is limited to this list.
    ///
    /// Populated by ``discoverSensorRooms()`` whenever the home manager
    /// reports updated homes.
    private(set) var availableSensorRooms: [SensorRoom] = []

    /// All discovered HomeKit lightbulb accessories across all homes.
    ///
    /// Populated by ``discoverLights()`` which is called automatically
    /// whenever the home manager reports updated homes. Each entry
    /// represents a single lightbulb service found on an accessory.
    private(set) var availableLights: [HomeKitLight] = []

    /// The room whose accessories should be monitored.
    ///
    /// Changing this while occupancy monitoring is active re-targets the
    /// HomeKit change notifications to the newly selected room's sensors.
    var selectedRoomName: String? {
        didSet {
            guard isMonitoringOccupancy, selectedRoomName != oldValue else { return }
            refreshOccupancyNotifications()
        }
    }

    /// Whether the HomeKit home manager has been initialized and has at least one home.
    private(set) var isAuthorized = false

    // MARK: - Private Properties

    /// The underlying HomeKit home manager.
    private var homeManager: HMHomeManager?

    /// Delegate helper that bridges `HMHomeManagerDelegate` callbacks.
    private var delegateHelper: HomeManagerDelegateHelper?

    /// Strong reference to the accessory delegate helper that receives
    /// occupancy change notifications.
    ///
    /// `HMAccessory.delegate` is a weak reference, so the helper must be
    /// retained here or notifications would silently stop.
    @ObservationIgnored
    private var accessoryDelegateHelper: AccessoryDelegateHelper?

    /// Occupancy characteristics that currently have event notifications enabled.
    ///
    /// Tracked so ``disableOccupancyNotifications()`` can turn them back off
    /// when monitoring stops or the selected room changes.
    @ObservationIgnored
    private var notifyingOccupancyCharacteristics: [HMCharacteristic] = []

    /// Callback invoked on the main actor when a selected-room occupancy sensor
    /// pushes a new value via HomeKit change notifications.
    @ObservationIgnored
    private var onOccupancyChange: (@MainActor (Bool) -> Void)?

    /// Whether occupancy change notifications are currently active.
    @ObservationIgnored
    private var isMonitoringOccupancy = false

    // MARK: - Initialization

    /// Creates a new HomeKit bridge.
    ///
    /// Call ``requestAuthorization()`` after initialization to begin
    /// HomeKit discovery.
    public init() {}

    // MARK: - Authorization

    /// Initializes the `HMHomeManager` and begins home/room discovery.
    ///
    /// This triggers the HomeKit authorization prompt on first launch.
    /// Once the manager finishes discovering homes, ``isAuthorized`` and
    /// ``availableRooms`` are updated.
    public func requestAuthorization() {
        guard homeManager == nil else { return }

        let helper = HomeManagerDelegateHelper { [weak self] manager in
            guard let self else { return }
            Task { @MainActor in
                self.handleHomesUpdated(manager)
            }
        }

        delegateHelper = helper
        let manager = HMHomeManager()
        manager.delegate = helper
        homeManager = manager
    }

    // MARK: - HomeKitBridgeProtocol

    /// Returns the current ambient light level in lux from a light sensor in the selected room.
    ///
    /// Searches for an `HMCharacteristicTypeCurrentLightLevel` characteristic
    /// across all accessories in the selected room.
    ///
    /// - Returns: The lux value, or `nil` if unavailable.
    func currentLux() async -> Double? {
        await readCharacteristicValue(
            type: HMCharacteristicTypeCurrentLightLevel
        ) as? Double
    }

    /// Returns whether the selected room is currently occupied.
    ///
    /// Searches for an `HMCharacteristicTypeOccupancyDetected` characteristic
    /// across all accessories in the selected room.
    ///
    /// - Returns: `true` if occupancy is detected, `false` if not, or `nil` if unavailable.
    func isOccupied() async -> Bool? {
        guard let value = await readCharacteristicValue(
            type: HMCharacteristicTypeOccupancyDetected
        ) else { return nil }

        // HMCharacteristicTypeOccupancyDetected reports 0 or 1
        if let intValue = value as? Int {
            return intValue != 0
        }
        if let boolValue = value as? Bool {
            return boolValue
        }
        return nil
    }

    // MARK: - Occupancy Change Notifications

    /// Begins delivering occupancy changes for the selected room via HomeKit
    /// event notifications instead of polling.
    ///
    /// HomeKit pushes a callback the moment an occupancy sensor (such as the
    /// Aqara FP2) changes state, which is far more responsive and efficient
    /// than periodically calling ``isOccupied()``. The `onChange` closure is
    /// invoked on the main actor with the new occupancy value.
    ///
    /// Notifications are scoped to ``selectedRoomName``; changing the selected
    /// room while monitoring automatically re-targets the notifications. Call
    /// ``stopOccupancyMonitoring()`` to tear everything down.
    ///
    /// - Parameter onChange: Closure invoked on the main actor with each pushed
    ///   occupancy value (`true` = occupied, `false` = vacant).
    func startOccupancyMonitoring(onChange: @escaping @MainActor (Bool) -> Void) {
        onOccupancyChange = onChange
        isMonitoringOccupancy = true
        refreshOccupancyNotifications()
    }

    /// Stops occupancy change notifications and releases the delegate.
    ///
    /// Disables event notifications on every previously registered occupancy
    /// characteristic and clears the change callback. Safe to call when no
    /// monitoring is active.
    func stopOccupancyMonitoring() {
        isMonitoringOccupancy = false
        disableOccupancyNotifications()
        onOccupancyChange = nil
    }

    /// Re-registers occupancy notifications for the currently selected room.
    ///
    /// Turns off any existing registrations, then enables notifications for the
    /// occupancy sensors in the selected room. Used both when monitoring starts
    /// and whenever the selected room or the home configuration changes.
    private func refreshOccupancyNotifications() {
        disableOccupancyNotifications()
        enableOccupancyNotifications()
    }

    /// Enables HomeKit event notifications on the selected room's occupancy sensors.
    ///
    /// Iterates the accessories in ``selectedRoomName`` and, for every occupancy
    /// characteristic that advertises `HMCharacteristicPropertySupportsEventNotification`,
    /// enables notifications and installs the shared ``accessoryDelegateHelper``
    /// as the accessory delegate. Does nothing unless monitoring is active.
    private func enableOccupancyNotifications() {
        guard isMonitoringOccupancy else { return }

        let helper = accessoryDelegateHelper ?? AccessoryDelegateHelper { [weak self] occupied in
            self?.onOccupancyChange?(occupied)
        }
        accessoryDelegateHelper = helper

        var enabled: [HMCharacteristic] = []
        for accessory in accessoriesInSelectedRoom() {
            var hasOccupancyCharacteristic = false
            for service in accessory.services {
                for characteristic in service.characteristics
                    where characteristic.characteristicType == HMCharacteristicTypeOccupancyDetected {
                    guard characteristic.properties.contains(HMCharacteristicPropertySupportsEventNotification) else {
                        continue
                    }
                    hasOccupancyCharacteristic = true
                    characteristic.enableNotification(true) { _ in }
                    enabled.append(characteristic)
                }
            }
            if hasOccupancyCharacteristic {
                accessory.delegate = helper
            }
        }

        notifyingOccupancyCharacteristics = enabled
    }

    /// Disables event notifications on all currently registered occupancy characteristics.
    private func disableOccupancyNotifications() {
        for characteristic in notifyingOccupancyCharacteristics {
            characteristic.enableNotification(false) { _ in }
        }
        notifyingOccupancyCharacteristics = []
    }

    /// Checks whether any of the specified lights (by ID) are currently powered on.
    ///
    /// Iterates through all homes and accessories to find lightbulbs whose
    /// `uniqueIdentifier` matches an entry in `ids`. Reads the power state
    /// characteristic live from each matching accessory.
    ///
    /// A failed HomeKit read is not the same thing as a real "off" value. The
    /// method therefore records whether any power-state characteristic was
    /// actually read and returns `nil` when every matching read failed, allowing
    /// callers to keep their last known display state instead of blanking the
    /// frame on transient accessory unreachability.
    ///
    /// - Parameter ids: A set of ``HomeKitLight/id`` values to check.
    /// - Returns: `true` if at least one successful power-state read is on,
    ///   `false` if at least one read succeeds and all successful reads are off,
    ///   or `nil` if no matching accessories were found or no matching
    ///   power-state characteristic could be read.
    func areLightsOn(ids: Set<String>) async -> Bool? {
        let accessories = accessoriesForIDs(ids)
        guard !accessories.isEmpty else { return nil }

        var didReadPowerState = false

        for accessory in accessories {
            for service in accessory.services where service.serviceType == HMServiceTypeLightbulb {
                for characteristic in service.characteristics
                    where characteristic.characteristicType == HMCharacteristicTypePowerState {
                    guard let isOn = await readPowerState(characteristic) else {
                        continue
                    }

                    didReadPowerState = true
                    if isOn {
                        return true
                    }
                }
            }
        }

        return didReadPowerState ? false : nil
    }

    /// Returns the average brightness of the specified lights on a 0–1 scale.
    ///
    /// Reads each matching lightbulb service's power state and brightness
    /// together. A service whose power-state read succeeds and reports off
    /// contributes `0`, even if HomeKit retained a non-zero brightness value
    /// from the last time the bulb was on.
    ///
    /// A powered-on service that lacks a brightness characteristic contributes
    /// the HomeKit-light model default of `100`. A powered-on service whose
    /// brightness characteristic exists but cannot be read is skipped, because
    /// reusing a stale value would again turn a read failure into adaptation.
    ///
    /// - Parameter ids: A set of ``HomeKitLight/id`` values to query.
    /// - Returns: The mean brightness (0.0–1.0), or `nil` if no matching
    ///   accessories were found or no service produced a usable contribution.
    func averageBrightness(ids: Set<String>) async -> Double? {
        let accessories = accessoriesForIDs(ids)
        guard !accessories.isEmpty else { return nil }

        var total: Double = 0
        var count: Int = 0

        for accessory in accessories {
            for service in accessory.services where service.serviceType == HMServiceTypeLightbulb {
                guard let powerCharacteristic = service.characteristics.first(
                    where: { $0.characteristicType == HMCharacteristicTypePowerState }
                ),
                      let isOn = await readPowerState(powerCharacteristic) else {
                    continue
                }

                guard isOn else {
                    total += 0
                    count += 1
                    continue
                }

                guard let brightnessCharacteristic = service.characteristics.first(
                    where: { $0.characteristicType == HMCharacteristicTypeBrightness }
                ) else {
                    total += 100
                    count += 1
                    continue
                }

                guard let brightness = await readBrightness(brightnessCharacteristic) else {
                    continue
                }

                total += brightness
                count += 1
            }
        }

        guard count > 0 else { return nil }
        return (total / Double(count)) / 100.0
    }

    // MARK: - Light Discovery

    /// Discovers all lightbulb accessories across all HomeKit homes and rooms.
    ///
    /// Iterates through every home, room, and accessory in the home manager.
    /// For each accessory that contains an `HMServiceTypeLightbulb` service,
    /// a ``HomeKitLight`` is created with the current power state and brightness.
    ///
    /// This method is called automatically from ``handleHomesUpdated(_:)``
    /// whenever the home configuration changes.
    func discoverLights() {
        guard let manager = homeManager else {
            availableLights = []
            return
        }

        var lights: [HomeKitLight] = []

        for home in manager.homes {
            for room in home.rooms {
                for accessory in room.accessories {
                    for service in accessory.services where service.serviceType == HMServiceTypeLightbulb {
                        let powerState = readCachedBool(
                            service: service,
                            characteristicType: HMCharacteristicTypePowerState
                        )
                        let brightness = readCachedInt(
                            service: service,
                            characteristicType: HMCharacteristicTypeBrightness
                        )

                        let light = HomeKitLight(
                            id: accessory.uniqueIdentifier.uuidString,
                            name: accessory.name,
                            roomName: room.name,
                            isOn: powerState ?? false,
                            brightness: brightness ?? (powerState == true ? 100 : 0)
                        )
                        lights.append(light)
                        break // One HomeKitLight per accessory (even if multiple lightbulb services)
                    }
                }
            }
        }

        availableLights = lights.sorted { ($0.roomName, $0.name) < ($1.roomName, $1.name) }
    }

    // MARK: - Private Helpers

    /// Handles the delegate callback when homes are updated.
    ///
    /// - Parameter manager: The home manager whose homes changed.
    private func handleHomesUpdated(_ manager: HMHomeManager) {
        let allRooms = manager.homes.flatMap { home in
            home.rooms.map { $0.name }
        }
        availableRooms = Array(Set(allRooms)).sorted()
        isAuthorized = !manager.homes.isEmpty
        discoverLights()
        discoverSensorRooms()

        // Accessories may only become available after authorization completes,
        // so (re)register occupancy notifications now if monitoring is active.
        if isMonitoringOccupancy {
            refreshOccupancyNotifications()
        }
    }

    /// Discovers which rooms expose sensors FrameArt can actually read.
    ///
    /// Walks every home, room, accessory, service and characteristic looking
    /// for ambient light level and occupancy. Only the characteristic's
    /// *existence* is inspected — no value is read — so this stays cheap enough
    /// to run on every home-manager update, exactly like ``discoverLights()``.
    ///
    /// Rooms sharing a name across homes are merged, matching
    /// ``accessoriesInSelectedRoom()``, which also looks rooms up by name.
    func discoverSensorRooms() {
        guard let manager = homeManager else {
            availableSensorRooms = []
            return
        }

        // Merge by name so a room split across homes reports the union of its
        // sensors, consistent with how the bridge later resolves accessories.
        var typesByRoom: [String: Set<String>] = [:]

        for home in manager.homes {
            for room in home.rooms {
                var types = typesByRoom[room.name] ?? []
                for accessory in room.accessories {
                    for service in accessory.services {
                        for characteristic in service.characteristics {
                            types.insert(characteristic.characteristicType)
                        }
                    }
                }
                typesByRoom[room.name] = types
            }
        }

        availableSensorRooms = typesByRoom
            .compactMap { name, types in
                SensorRoom.make(
                    name: name,
                    characteristicTypes: types,
                    lightLevelType: HMCharacteristicTypeCurrentLightLevel,
                    occupancyType: HMCharacteristicTypeOccupancyDetected
                )
            }
            .sorted { $0.name < $1.name }
    }

    /// Returns all `HMAccessory` objects in the currently selected room.
    ///
    /// - Returns: An array of accessories, empty if no room is selected or found.
    private func accessoriesInSelectedRoom() -> [HMAccessory] {
        guard let roomName = selectedRoomName,
              let manager = homeManager else { return [] }

        for home in manager.homes {
            for room in home.rooms where room.name == roomName {
                return room.accessories
            }
        }
        return []
    }

    /// Reads and returns the value of the first matching characteristic in the selected room.
    ///
    /// Iterates through all accessories and their services in the selected room,
    /// looking for a characteristic with the given type. Triggers a live read
    /// from the accessory.
    ///
    /// - Parameter type: The `HMCharacteristicType` to search for.
    /// - Returns: The characteristic value, or `nil` if not found.
    @MainActor
    private func readCharacteristicValue(type: String) async -> Any? {
        let accessories = accessoriesInSelectedRoom()
        guard !accessories.isEmpty else { return nil }

        for accessory in accessories {
            for service in accessory.services {
                for characteristic in service.characteristics
                    where characteristic.characteristicType == type {
                    do {
                        try await characteristic.readValue()
                        return characteristic.value
                    } catch {
                        // Characteristic read failed; try the next one
                    }
                }
            }
        }

        return nil
    }

    /// Reads a HomeKit power-state characteristic and normalizes its value.
    ///
    /// HomeKit normally reports light power as `Bool`, but some bridges expose
    /// integer-like values. Returning `nil` for both failed reads and
    /// unrecognized payloads keeps callers from treating an unavailable value as
    /// a real off state.
    ///
    /// - Parameter characteristic: The `HMCharacteristicTypePowerState`
    ///   characteristic to read.
    /// - Returns: The normalized on/off value, or `nil` if the read failed or
    ///   the payload could not be interpreted.
    private func readPowerState(_ characteristic: HMCharacteristic) async -> Bool? {
        do {
            try await characteristic.readValue()
        } catch {
            return nil
        }

        if let isOn = characteristic.value as? Bool {
            return isOn
        }
        if let intValue = characteristic.value as? Int {
            return intValue != 0
        }
        return nil
    }

    /// Reads a HomeKit brightness characteristic and normalizes it to percent.
    ///
    /// The returned value remains on HomeKit's `0...100` scale so callers can
    /// average multiple lights before converting to FrameArt's normalized
    /// `0...1` display factor.
    ///
    /// - Parameter characteristic: The `HMCharacteristicTypeBrightness`
    ///   characteristic to read.
    /// - Returns: A clamped brightness percentage, or `nil` if the read failed
    ///   or the payload could not be interpreted numerically.
    private func readBrightness(_ characteristic: HMCharacteristic) async -> Double? {
        do {
            try await characteristic.readValue()
        } catch {
            return nil
        }

        let value: Double?
        if let intValue = characteristic.value as? Int {
            value = Double(intValue)
        } else if let doubleValue = characteristic.value as? Double {
            value = doubleValue
        } else {
            value = nil
        }

        guard let value else { return nil }
        return min(max(value, 0), 100)
    }

    /// Returns all `HMAccessory` objects matching the specified light IDs.
    ///
    /// Searches across all homes for accessories whose `uniqueIdentifier`
    /// UUID string is contained in the provided set.
    ///
    /// - Parameter ids: A set of ``HomeKitLight/id`` strings to match.
    /// - Returns: An array of matching `HMAccessory` objects.
    private func accessoriesForIDs(_ ids: Set<String>) -> [HMAccessory] {
        guard let manager = homeManager, !ids.isEmpty else { return [] }

        var result: [HMAccessory] = []
        for home in manager.homes {
            for room in home.rooms {
                for accessory in room.accessories {
                    if ids.contains(accessory.uniqueIdentifier.uuidString) {
                        result.append(accessory)
                    }
                }
            }
        }
        return result
    }

    /// Reads a cached boolean value from a characteristic on a service.
    ///
    /// Uses the last-known `characteristic.value` without triggering a
    /// network read. This is suitable for populating the ``availableLights``
    /// array during discovery where live reads for every accessory would
    /// be prohibitively slow.
    ///
    /// - Parameters:
    ///   - service: The `HMService` to search within.
    ///   - characteristicType: The characteristic type to find.
    /// - Returns: The cached boolean value, or `nil` if not found.
    private func readCachedBool(service: HMService, characteristicType: String) -> Bool? {
        for characteristic in service.characteristics where characteristic.characteristicType == characteristicType {
            if let boolValue = characteristic.value as? Bool {
                return boolValue
            }
            if let intValue = characteristic.value as? Int {
                return intValue != 0
            }
        }
        return nil
    }

    /// Reads a cached integer value from a characteristic on a service.
    ///
    /// Uses the last-known `characteristic.value` without triggering a
    /// network read. Suitable for reading brightness during discovery.
    ///
    /// - Parameters:
    ///   - service: The `HMService` to search within.
    ///   - characteristicType: The characteristic type to find.
    /// - Returns: The cached integer value, or `nil` if not found.
    private func readCachedInt(service: HMService, characteristicType: String) -> Int? {
        for characteristic in service.characteristics where characteristic.characteristicType == characteristicType {
            if let intValue = characteristic.value as? Int {
                return intValue
            }
            if let doubleValue = characteristic.value as? Double {
                return Int(doubleValue)
            }
        }
        return nil
    }
}

// MARK: - HomeManagerDelegateHelper

/// Non-isolated helper that bridges `HMHomeManagerDelegate` to an async callback.
///
/// This class exists because `HMHomeManagerDelegate` methods are called on
/// arbitrary threads and cannot be directly satisfied by a `@MainActor`-isolated
/// type. The helper forwards events via a closure.
private final class HomeManagerDelegateHelper: NSObject, HMHomeManagerDelegate, @unchecked Sendable {

    /// Closure invoked when the home manager finishes updating its homes.
    private let onHomesUpdated: @MainActor (HMHomeManager) -> Void

    /// Creates a delegate helper with the given callback.
    ///
    /// - Parameter onHomesUpdated: Closure called on the main actor when
    ///   `homeManagerDidUpdateHomes(_:)` fires.
    init(onHomesUpdated: @escaping @MainActor (HMHomeManager) -> Void) {
        self.onHomesUpdated = onHomesUpdated
        super.init()
    }

    func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        let callback = onHomesUpdated
        Task { @MainActor in
            callback(manager)
        }
    }
}

// MARK: - AccessoryDelegateHelper

/// Non-isolated helper that bridges `HMAccessoryDelegate` occupancy updates to
/// an async, main-actor callback.
///
/// Like ``HomeManagerDelegateHelper``, this exists because `HMAccessoryDelegate`
/// methods are invoked on arbitrary threads and cannot be satisfied directly by
/// a `@MainActor`-isolated type. The delegate callback parses the occupancy
/// value synchronously (so no non-`Sendable` HomeKit object crosses an actor
/// boundary) and forwards only the resulting `Bool` to the main actor.
private final class AccessoryDelegateHelper: NSObject, HMAccessoryDelegate, @unchecked Sendable {

    /// Closure invoked on the main actor with each pushed occupancy value.
    private let onOccupancyChange: @MainActor (Bool) -> Void

    /// Creates a delegate helper with the given occupancy callback.
    ///
    /// - Parameter onOccupancyChange: Closure called on the main actor when an
    ///   occupancy characteristic pushes a new value.
    init(onOccupancyChange: @escaping @MainActor (Bool) -> Void) {
        self.onOccupancyChange = onOccupancyChange
        super.init()
    }

    func accessory(
        _ accessory: HMAccessory,
        service: HMService,
        didUpdateValueFor characteristic: HMCharacteristic
    ) {
        guard characteristic.characteristicType == HMCharacteristicTypeOccupancyDetected else { return }

        // Parse synchronously here; only the Sendable Bool crosses to the main actor.
        let occupied: Bool
        if let intValue = characteristic.value as? Int {
            occupied = intValue != 0
        } else if let boolValue = characteristic.value as? Bool {
            occupied = boolValue
        } else {
            return
        }

        let callback = onOccupancyChange
        Task { @MainActor in
            callback(occupied)
        }
    }
}
