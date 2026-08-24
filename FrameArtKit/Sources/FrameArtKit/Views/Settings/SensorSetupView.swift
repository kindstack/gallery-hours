import SwiftUI

// MARK: - Sensor Setup View

/// Configuration view for selecting HomeKit lights and monitoring sensor status.
///
/// `SensorSetupView` displays all discovered HomeKit lightbulb accessories
/// grouped by room. The user toggles individual lights to monitor; selected
/// light IDs are persisted in ``FrameArtState/selectedLightIDs``. The view also
/// shows live sensor connection status and setup instructions.
///
/// ## HomeKit Integration
///
/// The view reads a shared ``HomeKitBridge`` from the SwiftUI environment
/// (injected at the app root). On appear, it calls
/// ``HomeKitBridge/requestAuthorization()`` to trigger HomeKit discovery.
/// Once ``HomeKitBridge/availableLights`` populates, lights are displayed
/// grouped by their ``HomeKitLight/roomName``.
///
/// ## tvOS Design
///
/// All interactive elements participate in the tvOS focus engine. The layout
/// uses a clean sectioned list matching Apple TV system settings style.
struct SensorSetupView: View {

    // MARK: Environment

    @Environment(FrameArtState.self) private var appState
    @Environment(HomeKitBridge.self) private var homeKitBridge

    // MARK: Body

    var body: some View {
        Form {
            switch appState.ambientMode {
            case .sensor:
                roomPickerSection
                sensorStatusSection
                sensorInstructionsSection
            case .basic:
                lightPickerSections
                lightStatusSection
                lightInstructionsSection
            case .off:
                ambientOffSection
            }
        }
        .navigationTitle(navigationTitle)
        .onAppear {
            homeKitBridge.requestAuthorization()
        }
    }

    /// Title reflecting what this screen configures in the active mode.
    private var navigationTitle: String {
        switch appState.ambientMode {
        case .sensor: "Sensor Setup"
        case .basic: "Light Setup"
        case .off: "Ambient Setup"
        }
    }

    // MARK: - Ambient Off

    /// Shown when ambient adaptation is disabled.
    ///
    /// Neither the room picker nor the light picker affects anything in this
    /// mode, so showing them would imply an effect that does not exist.
    private var ambientOffSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Label("Ambient Mode is Off", systemImage: "moon.zzz")
                    .font(.headline)
                Text("The display stays at full brightness with a neutral colour temperature. Choose Basic or Sensor in Settings → Ambient Mode to configure HomeKit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
        } header: {
            Label("Ambient", systemImage: "sun.max")
        }
    }

    // MARK: - Room Picker Section

    /// Lets the user choose which HomeKit room supplies lux and presence data.
    ///
    /// Sensor mode scopes every read — ambient lux, occupancy, and the
    /// occupancy change notifications — to a single room. Until a room is
    /// chosen there are no accessories to query, so sensor mode falls back to
    /// the time-of-day curve and eco mode never triggers. Selecting a room
    /// writes ``FrameArtState/selectedRoomName``; ``FrameArtContentView``
    /// observes that and re-targets ``HomeKitBridge`` through
    /// ``AmbientController/updateSelectedRoom(_:)``.
    ///
    /// Only rooms exposing an ambient light or occupancy characteristic are
    /// listed. Selecting a room without either would silently do nothing, so
    /// offering it is worse than hiding it.
    @ViewBuilder
    private var roomPickerSection: some View {
        Section {
            if selectableRooms.isEmpty {
                emptyRoomState
            } else {
                ForEach(selectableRooms) { room in
                    roomRow(room)
                }
            }
        } header: {
            Label("Sensor Room", systemImage: "sensor")
        } footer: {
            Text("Choose the room containing your presence and light sensors. Sensor mode reads lux and occupancy only from this room. Rooms without either sensor aren't listed.")
        }
    }

    /// Rooms offered in the picker.
    ///
    /// Normally the sensor-bearing rooms reported by ``HomeKitBridge``. If the
    /// user has a room selected whose sensor has since disappeared, it is
    /// appended so the selection stays visible and clearable rather than
    /// silently vanishing while still driving the bridge.
    ///
    /// The fallback entry is only synthesised once discovery has actually run.
    /// Before then every room looks sensorless, so appending it would label a
    /// perfectly good saved selection as broken and suppress the "Connecting to
    /// HomeKit…" state that explains the real situation.
    private var selectableRooms: [SensorRoom] {
        let rooms = homeKitBridge.availableSensorRooms
        guard homeKitBridge.isAuthorized,
              let selected = appState.selectedRoomName,
              !rooms.contains(where: { $0.name == selected }) else {
            return rooms
        }
        return rooms + [SensorRoom(name: selected, hasLightSensor: false, hasOccupancySensor: false)]
    }

    /// Explains why no rooms are offered, distinguishing the possible causes.
    @ViewBuilder
    private var emptyRoomState: some View {
        if !homeKitBridge.isAuthorized {
            Label("Connecting to HomeKit…", systemImage: "hourglass")
                .foregroundStyle(.secondary)
        } else if homeKitBridge.availableRooms.isEmpty {
            Label("No rooms found in your HomeKit setup.", systemImage: "square.slash")
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    "None of your \(homeKitBridge.availableRooms.count) rooms has a compatible sensor.",
                    systemImage: "sensor.slash"
                )
                Text("Gallery Hours needs an ambient light or occupancy sensor, such as the Aqara FP2, assigned to a room in the Home app.")
                    .font(.caption)
            }
            .foregroundStyle(.secondary)
        }
    }

    /// A single selectable room row.
    ///
    /// - Parameter room: The sensor-bearing room to display.
    /// - Returns: A focusable button row that selects the room.
    private func roomRow(_ room: SensorRoom) -> some View {
        let isSelected = appState.selectedRoomName == room.name

        return Button {
            // Tapping the selected room clears the selection.
            appState.selectedRoomName = isSelected ? nil : room.name
        } label: {
            HStack {
                Image(systemName: roomIcon(for: room.name))
                    .foregroundStyle(isSelected ? .blue : .secondary)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(room.name)
                    Text(room.capabilityDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.blue)
                        .font(.title3)
                }
            }
        }
    }

    // MARK: - Light Picker Sections

    /// One section per room, each containing toggleable light rows.
    ///
    /// When no lights are discovered, a single placeholder section is shown
    /// explaining that HomeKit is either not configured or still loading.
    @ViewBuilder
    private var lightPickerSections: some View {
        let grouped = lightsByRoom

        if grouped.isEmpty {
            Section {
                if homeKitBridge.isAuthorized {
                    Label("No lightbulbs found in your HomeKit setup.", systemImage: "lightbulb.slash")
                        .foregroundStyle(.secondary)
                } else {
                    Label("Connecting to HomeKit…", systemImage: "hourglass")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Label("Select Lights", systemImage: "lightbulb.2")
            } footer: {
                Text("Ensure your lights are added to the Home app and exposed via HomeKit.")
            }
        } else {
            ForEach(grouped, id: \.roomName) { group in
                Section {
                    ForEach(group.lights) { light in
                        lightRow(light)
                    }
                } header: {
                    Label(group.roomName, systemImage: roomIcon(for: group.roomName))
                }
            }
        }
    }

    /// A single toggleable light row.
    ///
    /// Shows the light name, its current state (on/off and brightness),
    /// and a checkmark when selected. Tapping toggles membership in
    /// ``FrameArtState/selectedLightIDs``.
    ///
    /// - Parameter light: The HomeKit light to display.
    /// - Returns: A focusable button row for the light.
    private func lightRow(_ light: HomeKitLight) -> some View {
        let isSelected = appState.selectedLightIDs.contains(light.id)

        return Button {
            if isSelected {
                appState.selectedLightIDs.remove(light.id)
            } else {
                appState.selectedLightIDs.insert(light.id)
            }
        } label: {
            HStack {
                Image(systemName: light.isOn ? "lightbulb.fill" : "lightbulb")
                    .foregroundStyle(light.isOn ? .yellow : .secondary)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(light.name)
                    Text(lightStatusText(light))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.blue)
                        .font(.title3)
                }
            }
        }
    }

    /// Human-readable status string for a light (e.g., "On · 75%").
    ///
    /// - Parameter light: The light to describe.
    /// - Returns: A status string combining power state and brightness.
    private func lightStatusText(_ light: HomeKitLight) -> String {
        if light.isOn {
            "On · \(light.brightness)%"
        } else {
            "Off"
        }
    }

    /// Groups available lights by room name, sorted alphabetically.
    private var lightsByRoom: [RoomLightGroup] {
        let dict = Dictionary(grouping: homeKitBridge.availableLights, by: \.roomName)
        return dict.keys.sorted().map { roomName in
            RoomLightGroup(roomName: roomName, lights: dict[roomName] ?? [])
        }
    }

    /// Returns an appropriate SF Symbol name for common room names.
    ///
    /// - Parameter name: The room name.
    /// - Returns: An SF Symbols system image name.
    private func roomIcon(for name: String) -> String {
        switch name.lowercased() {
        case let n where n.contains("living"):
            "sofa"
        case let n where n.contains("bed"):
            "bed.double"
        case let n where n.contains("office"):
            "desktopcomputer"
        case let n where n.contains("kitchen"):
            "refrigerator"
        case let n where n.contains("bath"):
            "shower"
        case let n where n.contains("dining"):
            "fork.knife"
        default:
            "door.left.hand.open"
        }
    }

    // MARK: - Sensor Status Section

    /// Connection status for the sensors that drive Sensor mode.
    private var sensorStatusSection: some View {
        Section {
            statusRow(
                title: "HomeKit",
                status: homeKitBridge.isAuthorized
                    ? .connected
                    : .disconnected
            )
            statusRow(
                title: "Sensor Room",
                status: selectedSensorRoom != nil ? .connected : .disconnected
            )
            statusRow(
                title: "Presence Detection",
                status: presenceSensorStatus
            )
            statusRow(
                title: "Lux Sensor",
                status: selectedSensorRoom?.hasLightSensor == true
                    ? .connected
                    : .disconnected
            )
        } header: {
            Label("Sensor Status", systemImage: "antenna.radiowaves.left.and.right")
        }
    }

    /// Connection status for the lights that drive Basic mode.
    ///
    /// Basic mode reads only the selected lights' power state and brightness,
    /// so presence and lux rows would be meaningless here.
    private var lightStatusSection: some View {
        Section {
            statusRow(
                title: "HomeKit",
                status: homeKitBridge.isAuthorized
                    ? .connected
                    : .disconnected
            )
            statusRow(
                title: "Selected Lights",
                status: selectedLightsStatus
            )
        } header: {
            Label("Light Status", systemImage: "antenna.radiowaves.left.and.right")
        }
    }

    /// The sensor-bearing room matching the current selection, if any.
    ///
    /// Resolves against ``HomeKitBridge/availableSensorRooms`` rather than
    /// trusting the stored name, so a room whose sensor has since been removed
    /// correctly reports as disconnected.
    private var selectedSensorRoom: SensorRoom? {
        guard let selected = appState.selectedRoomName else { return nil }
        return homeKitBridge.availableSensorRooms.first { $0.name == selected }
    }

    /// Status for the presence row.
    ///
    /// Reports disconnected when the selected room has no occupancy sensor at
    /// all — otherwise the row would read "Connected" purely because presence
    /// defaults to `true` in the absence of any sensor.
    private var presenceSensorStatus: SensorConnectionStatus {
        guard selectedSensorRoom?.hasOccupancySensor == true else { return .disconnected }
        return appState.isPresenceDetected ? .connected : .idle
    }

    /// Computed status for the light selection row.
    private var selectedLightsStatus: SensorConnectionStatus {
        if appState.selectedLightIDs.isEmpty {
            .disconnected
        } else {
            .connected
        }
    }

    /// A single sensor status indicator row.
    ///
    /// - Parameters:
    ///   - title: The sensor or capability name.
    ///   - status: The current connection status.
    /// - Returns: A row displaying the title and a coloured status badge.
    private func statusRow(title: String, status: SensorConnectionStatus) -> some View {
        HStack {
            Text(title)
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(status.color)
                    .frame(width: 10, height: 10)
                Text(status.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Setup Instructions Sections

    /// Guidance for configuring a sensor room for Sensor mode.
    private var sensorInstructionsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                Text("Sensor Setup Guide")
                    .font(.headline)

                instructionStep(
                    number: 1,
                    text: "Add an ambient light or presence sensor, such as the Aqara FP2, to the Home app."
                )
                instructionStep(
                    number: 2,
                    text: "Assign it to the room containing your Apple TV."
                )
                instructionStep(
                    number: 3,
                    text: "Pick that room above. Only rooms with a compatible sensor are listed, and a single one is selected for you."
                )
                instructionStep(
                    number: 4,
                    text: "FrameArt reads ambient light to set brightness, and presence to fade to black after five minutes of absence."
                )
            }
            .padding(.vertical, 8)
        } header: {
            Label("Instructions", systemImage: "info.circle")
        }
    }

    /// Guidance for selecting HomeKit lights for Basic mode.
    private var lightInstructionsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                Text("Light Selection Guide")
                    .font(.headline)

                instructionStep(
                    number: 1,
                    text: "Add your smart lights to the Home app and assign them to rooms."
                )
                instructionStep(
                    number: 2,
                    text: "Ensure each light exposes Lightbulb services via HomeKit (most smart bulbs do)."
                )
                instructionStep(
                    number: 3,
                    text: "Select the lights above that are in the same room as your Apple TV."
                )
                instructionStep(
                    number: 4,
                    text: "Basic mode follows the time of day, scaled by those lights' brightness, and fades to black when they are all off."
                )
            }
            .padding(.vertical, 8)
        } header: {
            Label("Instructions", systemImage: "info.circle")
        }
    }

    /// A single numbered instruction step.
    ///
    /// - Parameters:
    ///   - number: The step number.
    ///   - text: The instruction text.
    /// - Returns: A horizontal layout with the step number badge and instruction.
    private func instructionStep(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(.blue))

            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Room Light Group

/// A grouping of HomeKit lights belonging to the same room.
///
/// Used internally by ``SensorSetupView`` to display lights organized
/// by their room name in sectioned UI.
private struct RoomLightGroup {
    /// The room name for this group.
    let roomName: String
    /// The lights in this room.
    let lights: [HomeKitLight]
}

// MARK: - Sensor Connection Status

/// Represents the connection state of a HomeKit sensor.
private enum SensorConnectionStatus {
    /// The sensor is connected and actively reporting.
    case connected
    /// The sensor is not connected or not found.
    case disconnected
    /// The sensor is paired but not actively reporting.
    case idle

    /// The indicator colour for this status.
    var color: Color {
        switch self {
        case .connected: .green
        case .disconnected: .red
        case .idle: .orange
        }
    }

    /// Human-readable label for this status.
    var label: String {
        switch self {
        case .connected: "Connected"
        case .disconnected: "Disconnected"
        case .idle: "Idle"
        }
    }
}

// MARK: - Preview

#Preview {
    NavigationStack {
        SensorSetupView()
    }
    .environment(FrameArtState())
    .environment(HomeKitBridge())
}
