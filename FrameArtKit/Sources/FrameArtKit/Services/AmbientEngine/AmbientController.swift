import Foundation
import Observation

// MARK: - AmbientController

/// Central coordinator for the FrameArt ambient adaptation system.
///
/// `AmbientController` orchestrates the two ambient engines —
/// ``BasicAmbientEngine`` (time-of-day) and ``SensorAmbientEngine``
/// (lux/presence) — and bridges their output into the shared ``FrameArtState``.
/// It manages engine lifecycles, HomeKit light polling, and debug override
/// forwarding.
///
/// ## Architecture
///
/// The controller sits between the engines and the app state:
///
/// ```
/// HomeKitBridge ──┐
///                 ├──▶ AmbientController ──▶ FrameArtState
/// Engines ────────┘
/// ```
///
/// Only one engine runs at a time, determined by ``FrameArtState/ambientMode``.
/// Mode switches cleanly stop the outgoing engine before starting the
/// incoming one.
///
/// ## Basic Mode
///
/// Uses ``BasicAmbientEngine`` with 60-second polling. The controller
/// periodically queries HomeKit for the selected lights' power state and
/// average brightness, then modulates the engine's time-of-day brightness
/// by the light brightness factor. When selected lights are off, eco mode
/// activates.
///
/// ## Sensor Mode
///
/// Uses ``SensorAmbientEngine``. Ambient lux is polled every 30 seconds
/// (light changes gradually), while presence is **event-driven**: the
/// controller subscribes to HomeKit occupancy change notifications via
/// ``HomeKitBridge/startOccupancyMonitoring(onChange:)`` so the display reacts
/// the instant someone enters or leaves, rather than waiting for a poll. The
/// controller wires the ``HomeKitBridge`` and debug lux override into the
/// engine, and forwards lux and presence readings to ``FrameArtState``.
///
/// ## Off Mode
///
/// Stops all engines and resets ``FrameArtState`` to full brightness, neutral
/// color temperature, and eco mode disabled.
///
/// ## Usage
///
/// ```swift
/// let controller = AmbientController()
/// controller.configure(appState: appState, homeKitBridge: homeKitBridge)
/// await controller.start()
/// ```
@Observable
@MainActor
public final class AmbientController {

    // MARK: - Engine Instances

    /// Time-of-day ambient engine (Mode 1).
    private let basicEngine = BasicAmbientEngine()

    /// Sensor-driven ambient engine (Mode 2).
    private let sensorEngine = SensorAmbientEngine()

    // MARK: - Dependencies

    /// Shared application state. Set via ``configure(appState:homeKitBridge:)``.
    private var appState: FrameArtState?

    /// Shared HomeKit bridge. Set via ``configure(appState:homeKitBridge:)``.
    ///
    /// Declared as the protocol existential so the controller's room-scoping
    /// and override-forwarding behaviour can be verified in tests.
    private var homeKitBridge: (any HomeKitBridgeProtocol)?

    // MARK: - Observable State

    /// The currently active ambient mode.
    ///
    /// Updated whenever ``switchMode(to:)`` completes. Views can observe
    /// this to display the active engine status.
    public private(set) var activeMode: AmbientMode = .off

    /// Number of engine readings that have been applied to ``FrameArtState``.
    ///
    /// Engines deliver their first reading from a detached task, so there is
    /// no synchronous moment at which "this mode is running *and* a reading
    /// has landed" becomes observable. This counter gives callers — tests in
    /// particular — something concrete to wait on instead of sleeping for an
    /// arbitrary interval and hoping.
    public private(set) var appliedReadingCount = 0

    // MARK: - Internal State

    /// Light brightness factor from HomeKit selected lights (0.0–1.0).
    ///
    /// Used in basic mode to modulate time-of-day brightness by the actual
    /// brightness of the monitored room lights. It starts at `1.0` (full
    /// brightness) and is updated only when HomeKit returns a successful
    /// brightness average; failed reads leave the previous factor intact.
    private var lightBrightnessFactor: Double = 1.0

    /// Background task that periodically polls HomeKit light state in basic mode.
    private var lightPollTask: Task<Void, Never>?

    /// Delayed task that fires after the presence timeout to trigger eco mode.
    ///
    /// Started when presence changes to absent; cancelled if presence returns
    /// before the timeout elapses.
    private var presenceTimeoutTask: Task<Void, Never>?

    /// The in-flight immediate recompute, if any.
    ///
    /// Held so a newer request can supersede an older one — see
    /// ``scheduleRecompute()``. Covers both the sensor and basic recompute
    /// paths, since only one of them can be relevant at a time and either must
    /// lose to a mode switch.
    private var recomputeTask: Task<Void, Never>?

    /// Monotonically increasing identifier for ambient mode transitions.
    ///
    /// `@MainActor` prevents simultaneous execution only until a method reaches
    /// an `await`. Mode changes perform HomeKit reads and engine start/stop work
    /// that can suspend, so an older transition can otherwise resume after a
    /// newer one and restart polling or overwrite the off-mode display state.
    /// Every transition captures the current generation and revalidates it
    /// after each suspension before starting tasks or mutating app state.
    private var transitionGeneration: UInt64 = 0

    // MARK: - Initializer

    /// Creates a new ambient controller.
    ///
    /// The controller starts in an unconfigured state. Call
    /// ``configure(appState:homeKitBridge:)`` followed by ``start()``
    /// to begin ambient adaptation.
    public init() {}

    // MARK: - Configuration

    /// Connects the controller to the shared app state and HomeKit bridge.
    ///
    /// Must be called before ``start()``. Both objects are expected to
    /// outlive the controller — typically they are `@State` properties on
    /// the `App` struct and remain alive for the entire application lifetime.
    ///
    /// - Parameters:
    ///   - appState: The shared application state to write readings into.
    ///   - homeKitBridge: The HomeKit bridge for sensor and light data.
    public func configure(appState: FrameArtState, homeKitBridge: HomeKitBridge) {
        self.appState = appState
        self.homeKitBridge = homeKitBridge
    }

    /// Connects the controller to the shared app state and an arbitrary bridge.
    ///
    /// Exposed as `internal` so tests can substitute a fake bridge; production
    /// code uses the ``configure(appState:homeKitBridge:)`` overload above.
    ///
    /// - Parameters:
    ///   - appState: The shared application state to write readings into.
    ///   - bridge: Any conforming HomeKit bridge.
    func configure(appState: FrameArtState, bridge: any HomeKitBridgeProtocol) {
        self.appState = appState
        self.homeKitBridge = bridge
    }

    // MARK: - Lifecycle

    /// Starts ambient adaptation using the current mode from ``FrameArtState/ambientMode``.
    ///
    /// HomeKit authorization is requested only when the user's configuration
    /// actually depends on it — that is, when ambient adaptation is enabled
    /// *and* a room or at least one light has been selected. A fresh install
    /// has neither, so the first thing a new user sees is artwork rather than a
    /// permission alert for a feature they have not opted into. The in-context
    /// prompt still happens the moment they open Sensor Setup, which requests
    /// authorization on appear.
    ///
    /// This method is safe to call multiple times; subsequent calls restart
    /// the system with the current mode.
    public func start() async {
        guard let appState, let homeKitBridge else { return }
        if Self.requiresHomeKit(appState: appState) {
            homeKitBridge.requestAuthorization()
        }
        syncSelectedRoom()
        await switchMode(to: appState.ambientMode)
    }

    /// Whether the current configuration needs HomeKit data to function.
    ///
    /// Both ambient engines degrade gracefully without HomeKit — basic mode
    /// falls back to a pure time-of-day curve and sensor mode falls back to
    /// basic — so authorization is worth prompting for only when the user has
    /// pointed the app at specific accessories.
    ///
    /// - Parameter appState: The state holding the user's ambient configuration.
    /// - Returns: `true` when authorization should be requested at startup.
    static func requiresHomeKit(appState: FrameArtState) -> Bool {
        guard appState.ambientMode != .off else { return false }
        return appState.selectedRoomName != nil || !appState.selectedLightIDs.isEmpty
    }

    /// Copies the user's selected room from ``FrameArtState`` into the bridge.
    ///
    /// ``HomeKitBridge`` scopes every sensor read — lux, occupancy, and the
    /// occupancy change notifications — to its own `selectedRoomName`. Without
    /// this the bridge's room stays `nil`, `accessoriesInSelectedRoom()` returns
    /// an empty array, and sensor mode silently degrades to the time-of-day
    /// fallback with presence pinned on.
    private func syncSelectedRoom() {
        guard let appState, let homeKitBridge else { return }
        homeKitBridge.selectedRoomName = appState.selectedRoomName
    }

    /// Selects the only sensor room automatically when there is exactly one.
    ///
    /// With a single sensor in the home there is no meaningful choice to make,
    /// and leaving the selection empty silently disables sensor mode. Only
    /// applies when nothing is selected yet, so it never overrides the user.
    ///
    /// Safe to call repeatedly: HomeKit discovery is asynchronous, so this runs
    /// both when sensor mode starts and again whenever the discovered room list
    /// changes.
    ///
    /// - Returns: `true` if a room was selected by this call.
    @discardableResult
    func autoSelectSensorRoomIfNeeded() -> Bool {
        guard let appState, let homeKitBridge else { return false }
        guard appState.selectedRoomName == nil else { return false }

        let rooms = homeKitBridge.availableSensorRooms
        guard rooms.count == 1, let only = rooms.first else { return false }

        appState.selectedRoomName = only.name
        homeKitBridge.selectedRoomName = only.name
        return true
    }

    /// Re-runs auto-selection after HomeKit finishes discovering rooms.
    ///
    /// Discovery completes asynchronously, often after sensor mode has already
    /// started, so the initial attempt in ``startSensorMode()`` may run against
    /// an empty list. Observed from `FrameArtContentView`.
    public func sensorRoomsDidChange() {
        guard autoSelectSensorRoomIfNeeded(), activeMode == .sensor else { return }
        sensorEngine.resetPresenceState()
        scheduleRecompute()
    }

    /// Re-targets HomeKit sensor reads at a newly selected room.
    ///
    /// Call this when the user picks a different room in Settings. The bridge
    /// re-registers its occupancy notifications automatically, and an immediate
    /// recompute picks up the new room's lux while sensor mode is active.
    ///
    /// - Parameter roomName: The newly selected room, or `nil` to clear it.
    public func updateSelectedRoom(_ roomName: String?) {
        guard let homeKitBridge else { return }
        homeKitBridge.selectedRoomName = roomName
        guard activeMode == .sensor else { return }
        // The previous room's confirmed vacancy must not carry over — the new
        // room may expose no occupancy sensor at all, which would otherwise
        // leave the display latched black.
        sensorEngine.resetPresenceState()
        scheduleRecompute()
    }

    /// Stops all engines and resets the active mode to ``AmbientMode/off``.
    ///
    /// Call this when the ambient system should be fully shut down, such as
    /// during app termination or when navigating away from the gallery.
    public func stop() async {
        let generation = nextTransitionGeneration()
        await stopAllEngines()
        guard isCurrentTransition(generation) else { return }
        activeMode = .off
    }

    /// Switches to a new ambient mode, stopping the previous engine and
    /// starting the new one.
    ///
    /// This method performs a clean transition:
    /// 1. Stops all running engines and polling tasks.
    /// 2. Activates the engine corresponding to `mode`.
    /// 3. Delivers an initial reading immediately.
    ///
    /// For ``AmbientMode/off``, engines are stopped and ``FrameArtState`` is
    /// reset to sensible defaults (full brightness, neutral color, no eco).
    ///
    /// - Parameter mode: The new ``AmbientMode`` to activate.
    public func switchMode(to mode: AmbientMode) async {
        let generation = nextTransitionGeneration()

        await stopAllEngines()
        guard isCurrentTransition(generation) else { return }

        activeMode = mode

        switch mode {
        case .basic:
            await startBasicMode(generation: generation)
        case .sensor:
            await startSensorMode(generation: generation)
        case .off:
            applyOffMode()
        }
    }

    /// Forwards a debug lux override value to the sensor engine and triggers
    /// an immediate brightness recompute.
    ///
    /// When set to a non-nil value, the sensor engine uses this synthetic
    /// lux level instead of the live HomeKit reading. Pass `nil` to resume
    /// using real sensor data.
    ///
    /// If sensor mode is currently active, the new value takes effect
    /// immediately — there is no need to wait for the next polling tick.
    ///
    /// - Parameter value: The debug lux level, or `nil` to disable the override.
    public func updateDebugLux(_ value: Double?) {
        sensorEngine.debugLuxOverride = value
        if activeMode == .sensor {
            scheduleRecompute()
        }
    }

    /// Forwards updated brightness range limits to the sensor engine and
    /// triggers an immediate recompute.
    ///
    /// Called when the user changes the dimmest/brightest limits in Settings.
    /// If sensor mode is active the new range takes effect immediately rather
    /// than waiting for the next 30-second poll.
    ///
    /// - Parameters:
    ///   - min: The dimmest allowed brightness (ramp floor).
    ///   - max: The brightest allowed brightness (ramp ceiling).
    public func updateBrightnessRange(min: Double, max: Double) {
        sensorEngine.minBrightness = min
        sensorEngine.maxBrightness = max
        if activeMode == .sensor {
            scheduleRecompute()
        }
    }

    /// Recomputes the display after the user toggles ``FrameArtState/ecoModeEnabled``.
    ///
    /// Eco is resolved when a reading is applied, so without this the new
    /// preference would sit idle until the next 30- or 60-second poll — long
    /// enough for a user switching eco off in front of a black screen to
    /// conclude the setting does nothing.
    public func ecoModeDidChange() {
        switch activeMode {
        case .sensor:
            scheduleRecompute()
        case .basic:
            // Tracked and mode-guarded for the same reason ``scheduleRecompute()``
            // is: the reading is produced on a later main-actor turn, so a mode
            // switch in between would otherwise let this write land *after*
            // ``applyOffMode()`` and undo the reset until the next mode change.
            recomputeTask?.cancel()
            let generation = transitionGeneration
            recomputeTask = Task { [weak self] in
                guard let self else { return }
                let reading = await self.basicEngine.currentReading()
                guard !Task.isCancelled, self.isCurrentTransition(generation, mode: .basic) else { return }
                self.applyBasicReading(reading, generation: generation)
            }
        case .off:
            break
        }
    }

    /// Recomputes the sensor reading and applies it, superseding any in-flight
    /// recompute.
    ///
    /// Several settings can each trigger an immediate recompute, and every
    /// recompute suspends on HomeKit characteristic reads whose latency varies
    /// widely. Without serialization a task started earlier can finish later and
    /// overwrite ``FrameArtState`` with a stale reading, which then persists
    /// until the next 30-second poll. Holding a single handle and cancelling the
    /// previous task keeps the most recent request authoritative.
    private func scheduleRecompute() {
        recomputeTask?.cancel()
        let generation = transitionGeneration
        recomputeTask = Task { [weak self] in
            guard let self else { return }
            let reading = await self.sensorEngine.currentReading()
            guard !Task.isCancelled, self.isCurrentTransition(generation, mode: .sensor) else { return }
            await self.applySensorReading(reading, generation: generation)
        }
    }

    /// Triggers an immediate sensor recompute after a debug presence override change.
    ///
    /// When presence becomes absent, schedules a delayed recompute after the
    /// sensor engine's presence timeout so eco mode activates precisely.
    /// When presence returns, cancels any pending timeout and recomputes
    /// immediately to restore normal brightness.
    public func refreshDebugPresence() {
        guard activeMode == .sensor, let appState else { return }

        // Cancel any pending presence timeout
        presenceTimeoutTask?.cancel()
        presenceTimeoutTask = nil

        let previousOverride = sensorEngine.debugPresenceOverride
        let newOverride = appState.debugPresenceOverride

        // Push the override into the engine so it actually drives the absence
        // timer and eco-mode decision, rather than only relabelling the
        // presence indicator after the fact.
        sensorEngine.debugPresenceOverride = newOverride

        // Clearing the override hands control back to the live sensor. A
        // simulated absence must not outlive it: with no real occupancy sensor
        // every later read returns nil and would retain the simulated `false`,
        // latching eco mode on until the app is relaunched.
        if previousOverride != nil, newOverride == nil {
            sensorEngine.resetPresenceState()
        }

        let isAbsent = newOverride == false

        // Immediate recompute to update state
        scheduleRecompute()

        if isAbsent {
            // Schedule a recompute after the presence timeout so eco triggers
            // at the right moment instead of waiting for the next polling tick.
            schedulePresenceTimeoutRecompute()
        }
    }

    // MARK: - Basic Mode

    /// Activates basic (time-of-day) ambient mode.
    ///
    /// Performs an initial HomeKit light poll so the first engine reading
    /// has accurate light state data, then starts a periodic light polling
    /// loop (every 60 seconds) and the basic engine monitoring (also every
    /// 60 seconds).
    ///
    /// Engine readings are modulated by the average brightness of the
    /// user's selected HomeKit lights before being written to ``FrameArtState``.
    private func startBasicMode(generation: UInt64) async {
        guard appState != nil, homeKitBridge != nil else { return }

        // Poll lights once so the first engine reading uses accurate data.
        await pollLightState(generation: generation)
        guard isCurrentTransition(generation, mode: .basic) else { return }

        // Start periodic light polling on a 60-second cadence.
        startLightPolling(generation: generation)
        guard isCurrentTransition(generation, mode: .basic) else { return }

        // Start the engine's monitoring loop.
        await basicEngine.startMonitoring(interval: 60) { [weak self] reading in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrentTransition(generation, mode: .basic) else { return }
                self.applyBasicReading(reading, generation: generation)
            }
        }
        guard isCurrentTransition(generation, mode: .basic) else {
            await basicEngine.stopMonitoring()
            return
        }
    }

    /// Applies a basic engine reading to ``FrameArtState``, modulated by the
    /// light brightness factor.
    ///
    /// The time-of-day brightness from the engine is multiplied by
    /// ``lightBrightnessFactor`` to reflect the actual brightness of the
    /// monitored room lights, then handed to ``applyEco(_:ambientBrightness:to:)``
    /// which decides whether the user's eco preference overrides it.
    ///
    /// - Parameter reading: The raw reading from ``BasicAmbientEngine``.
    private func applyBasicReading(_ reading: AmbientReading, generation: UInt64? = nil) {
        if let generation {
            guard isCurrentTransition(generation, mode: .basic) else { return }
        }
        guard let appState else { return }

        let adjustedBrightness = reading.brightness * lightBrightnessFactor
        appState.colorTemperature = reading.colorTemperature
        appState.isPresenceDetected = reading.isPresenceDetected
        applyEco(reading, ambientBrightness: adjustedBrightness, to: appState)
    }

    // MARK: - Eco Policy

    /// Applies the user's eco preference to an engine reading.
    ///
    /// Engines report *what the room is doing* — the ambient brightness ramp
    /// plus an ``AmbientReading/shouldEcoMode`` trigger. This method turns that
    /// into *what the display does*, which is the user's call:
    ///
    /// - ``FrameArtState/ecoModeEnabled`` off ignores the trigger, so the frame
    ///   keeps showing artwork on the ambient ramp — which in an empty, unlit
    ///   room means the configured dimmest level.
    /// - On, the display goes black. ``FrameArtState/isEcoMode`` is what the
    ///   app shell watches to release the idle timer.
    ///
    /// - Parameters:
    ///   - reading: The engine reading carrying the eco trigger.
    ///   - ambientBrightness: The brightness to use when eco is not engaged.
    ///   - appState: The state to write the resolved values into.
    private func applyEco(
        _ reading: AmbientReading,
        ambientBrightness: Double,
        to appState: FrameArtState
    ) {
        appliedReadingCount += 1

        guard reading.shouldEcoMode, appState.ecoModeEnabled else {
            appState.isEcoMode = false
            appState.brightness = ambientBrightness
            return
        }

        appState.isEcoMode = true
        appState.brightness = 0.0
    }

    /// Starts a periodic task that polls HomeKit light state every 60 seconds.
    ///
    /// Each poll updates:
    /// - ``BasicAmbientEngine/roomLightsOn`` — whether any selected light is on.
    /// - ``lightBrightnessFactor`` — average brightness of selected lights (0–1).
    ///
    /// The initial poll is already performed by ``startBasicMode()`` before
    /// this loop starts, so the first iteration sleeps before polling.
    private func startLightPolling(generation: UInt64) {
        lightPollTask?.cancel()
        lightPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { break }
                guard let self else { break }
                guard self.isCurrentTransition(generation, mode: .basic) else { break }
                await self.pollLightState(generation: generation)
            }
        }
    }

    /// Polls HomeKit for the current state of the user's selected lights.
    ///
    /// Updates ``BasicAmbientEngine/roomLightsOn`` from
    /// ``HomeKitBridge/areLightsOn(ids:)`` and ``lightBrightnessFactor``
    /// from ``HomeKitBridge/averageBrightness(ids:)``.
    ///
    /// A `nil` value means HomeKit did not produce new information, so the
    /// existing engine state and brightness factor are left untouched. This is
    /// deliberately different from a successful `false`, which still represents
    /// a real "all selected lights are off" condition and may trigger eco mode.
    private func pollLightState(generation: UInt64) async {
        guard let homeKitBridge, let appState else { return }
        let ids = appState.selectedLightIDs

        let lightsOn = await homeKitBridge.areLightsOn(ids: ids)
        guard isCurrentTransition(generation, mode: .basic) else { return }
        if let lightsOn {
            basicEngine.roomLightsOn = lightsOn
        }

        let avgBrightness = await homeKitBridge.averageBrightness(ids: ids)
        guard isCurrentTransition(generation, mode: .basic) else { return }
        if let avgBrightness {
            lightBrightnessFactor = avgBrightness
        }
    }

    /// Immediately polls selected HomeKit lights for the active transition.
    ///
    /// Production code normally reaches this through the initial basic-mode
    /// startup poll and the periodic polling task. Keeping this as an internal
    /// diagnostic hook lets tests exercise transient `nil` reads without
    /// sleeping for the 60-second production cadence.
    func pollLightStateNow() async {
        guard activeMode == .basic else { return }
        await pollLightState(generation: transitionGeneration)
    }

    // MARK: - Sensor Mode

    /// Activates sensor-driven ambient mode.
    ///
    /// Configures the sensor engine with the HomeKit bridge and any active
    /// debug lux override, subscribes to push-based HomeKit occupancy change
    /// notifications for instant presence response, then starts monitoring at a
    /// 30-second interval for ambient lux (which changes gradually). Each
    /// reading updates ``FrameArtState`` including the raw lux level for debug
    /// display.
    private func startSensorMode(generation: UInt64) async {
        guard let appState, let homeKitBridge else { return }

        // Scope the bridge's sensor reads to the user's selected room before
        // any lux/occupancy query or notification registration happens. When
        // exactly one sensor room exists, adopt it rather than leaving sensor
        // mode inert waiting for a choice that has only one answer.
        autoSelectSensorRoomIfNeeded()
        syncSelectedRoom()

        sensorEngine.homeKitBridge = homeKitBridge
        sensorEngine.debugLuxOverride = appState.debugLuxOverride
        sensorEngine.debugPresenceOverride = appState.debugPresenceOverride
        sensorEngine.minBrightness = appState.minBrightness.rawValue
        sensorEngine.maxBrightness = appState.maxBrightness.rawValue

        // The engine may have been constructed at app launch, long before sensor
        // mode was entered, and may carry a stale absence from a previous
        // session in this mode. Start the grace period fresh.
        sensorEngine.resetPresenceState()

        // Presence is event-driven: HomeKit pushes occupancy changes the moment
        // they happen rather than waiting for the next poll tick.
        homeKitBridge.startOccupancyMonitoring { [weak self] occupied in
            self?.handlePresenceChange(occupied: occupied, generation: generation)
        }
        guard isCurrentTransition(generation, mode: .sensor) else {
            homeKitBridge.stopOccupancyMonitoring()
            return
        }

        await sensorEngine.startMonitoring(interval: 30) { [weak self] reading in
            Task { @MainActor [weak self] in
                guard let self, self.isCurrentTransition(generation, mode: .sensor) else { return }
                await self.applySensorReading(reading, generation: generation)
            }
        }
        guard isCurrentTransition(generation, mode: .sensor) else {
            await sensorEngine.stopMonitoring()
            homeKitBridge.stopOccupancyMonitoring()
            return
        }
    }

    /// Reacts immediately to a HomeKit occupancy change notification.
    ///
    /// Recomputes the sensor reading right away so the display responds without
    /// waiting for the next 30-second lux poll. When the room becomes vacant, a
    /// follow-up recompute is scheduled after the engine's presence timeout so
    /// eco mode activates precisely when the grace period elapses. When the room
    /// becomes occupied, any pending timeout is cancelled.
    ///
    /// - Parameter occupied: The occupancy value pushed by the sensor.
    private func handlePresenceChange(occupied: Bool, generation: UInt64? = nil) {
        if let generation {
            guard isCurrentTransition(generation, mode: .sensor) else { return }
        } else {
            guard activeMode == .sensor else { return }
        }

        sensorEngine.recordPresenceChange(occupied)
        presenceTimeoutTask?.cancel()
        presenceTimeoutTask = nil

        scheduleRecompute()

        if !occupied {
            schedulePresenceTimeoutRecompute()
        }
    }

    /// Schedules a delayed sensor recompute aligned to the engine's presence
    /// timeout.
    ///
    /// This makes eco mode activate exactly when the absence grace period
    /// elapses, rather than waiting for the next periodic poll. Any previously
    /// scheduled recompute is cancelled first.
    private func schedulePresenceTimeoutRecompute() {
        presenceTimeoutTask?.cancel()
        let generation = transitionGeneration
        presenceTimeoutTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(self.sensorEngine.presenceTimeout))
            guard !Task.isCancelled, self.isCurrentTransition(generation, mode: .sensor) else { return }
            let reading = await self.sensorEngine.currentReading()
            guard !Task.isCancelled, self.isCurrentTransition(generation, mode: .sensor) else { return }
            await self.applySensorReading(reading, generation: generation)
        }
    }

    /// Applies a sensor engine reading to ``FrameArtState``.
    ///
    /// In addition to the standard brightness, color temperature, and eco mode
    /// fields, this method updates ``FrameArtState/luxLevel`` from either the
    /// debug lux override or the live HomeKit lux sensor.
    ///
    /// Presence comes straight from the reading: ``FrameArtState/debugPresenceOverride``
    /// is pushed into the engine (see ``refreshDebugPresence()``), so the
    /// reading already reflects it — including its effect on the absence timer
    /// and eco mode.
    ///
    /// - Parameter reading: The raw reading from ``SensorAmbientEngine``.
    private func applySensorReading(_ reading: AmbientReading, generation: UInt64? = nil) async {
        if let generation {
            guard isCurrentTransition(generation, mode: .sensor) else { return }
        }
        guard let appState else { return }

        let luxLevel: Double?
        if let override = appState.debugLuxOverride {
            luxLevel = override
        } else {
            luxLevel = await homeKitBridge?.currentLux()
            if let generation {
                guard isCurrentTransition(generation, mode: .sensor) else { return }
            }
        }

        appState.colorTemperature = reading.colorTemperature
        appState.isPresenceDetected = reading.isPresenceDetected
        applyEco(reading, ambientBrightness: reading.brightness, to: appState)
        if let luxLevel {
            appState.luxLevel = luxLevel
        }
    }

    // MARK: - Off Mode

    /// Resets ``FrameArtState`` to default display values.
    ///
    /// Called when ambient adaptation is disabled. Sets full brightness,
    /// the filter's neutral 6500 K color temperature, and disables eco mode
    /// so the display renders at its normal appearance.
    private func applyOffMode() {
        guard let appState else { return }
        appState.brightness = 1.0
        appState.colorTemperature = AmbientFilter.neutralColorTemperature
        appState.isEcoMode = false
    }

    // MARK: - Engine Lifecycle

    /// Stops all engines and cancels any polling tasks.
    ///
    /// Resets basic light state to the safe "lights on, full brightness"
    /// baseline and ensures both engines are fully stopped before returning.
    /// Called during mode switches to guarantee a clean slate for the incoming
    /// engine.
    private func stopAllEngines() async {
        homeKitBridge?.stopOccupancyMonitoring()
        lightPollTask?.cancel()
        lightPollTask = nil
        presenceTimeoutTask?.cancel()
        presenceTimeoutTask = nil
        recomputeTask?.cancel()
        recomputeTask = nil
        lightBrightnessFactor = 1.0
        basicEngine.roomLightsOn = true
        await basicEngine.stopMonitoring()
        await sensorEngine.stopMonitoring()
    }

    /// Advances and returns the ambient transition generation.
    ///
    /// Every public mode switch calls this before the first suspension point.
    /// Any asynchronous work that captured an older value must treat itself as
    /// stale and avoid starting tasks or writing ``FrameArtState``.
    ///
    /// - Returns: The generation assigned to the new transition.
    private func nextTransitionGeneration() -> UInt64 {
        transitionGeneration &+= 1
        return transitionGeneration
    }

    /// Returns whether asynchronous work still belongs to the active transition.
    ///
    /// - Parameter generation: The generation captured before an awaited
    ///   operation.
    /// - Returns: `true` when no newer transition has superseded the work.
    private func isCurrentTransition(_ generation: UInt64) -> Bool {
        transitionGeneration == generation
    }

    /// Returns whether asynchronous work still belongs to the active mode.
    ///
    /// - Parameters:
    ///   - generation: The generation captured before an awaited operation.
    ///   - mode: The mode the work intends to serve.
    /// - Returns: `true` only when the generation has not been superseded and
    ///   the requested mode is still active.
    private func isCurrentTransition(_ generation: UInt64, mode: AmbientMode) -> Bool {
        transitionGeneration == generation && activeMode == mode
    }
}
