import Foundation
import Observation

// MARK: - SensorAmbientEngine

/// Sensor-driven ambient adaptation engine (Mode 2).
///
/// `SensorAmbientEngine` reads real environmental data from HomeKit sensors
/// (such as the Aqara FP2 mmWave presence/lux sensor) to drive display
/// brightness adaptation. Color temperature still follows the time-of-day
/// curve from ``TimeOfDayConstants`` since consumer lux sensors do not
/// measure spectral color.
///
/// ## Lux → Brightness Mapping
///
/// Ambient lux drives a dense, eased ramp (``luxBrightnessShape``) expressed
/// on a normalized `0...1` scale. That normalized fraction is then rescaled
/// into the user-configurable `[minBrightness, maxBrightness]` window, so a
/// dark-but-occupied room settles at the configured floor and a bright room
/// rises to the configured ceiling:
///
/// | Lux Level | Normalized | Scene               |
/// |-----------|------------|---------------------|
/// | 0         | 0.00 → min | Very dark room      |
/// | 50        | 0.25       | Dim room            |
/// | 200       | 0.56       | Normal indoor       |
/// | 600       | 0.86       | Well-lit room       |
/// | 1000+     | 1.00 → max | Bright / daylight   |
///
/// Intermediate values are smoothly interpolated using
/// ``interpolateAnchors(_:anchors:)``. While presence is detected the result
/// never drops below ``minBrightness`` — only eco mode goes lower.
///
/// ## Presence Detection
///
/// Occupancy data from HomeKit drives a presence timeout. When the sensor
/// reports no occupancy, a 5-minute grace period prevents premature dimming
/// (e.g., when someone briefly leaves the room). After the timeout expires,
/// eco mode activates.
///
/// ## Eco Mode
///
/// The engine signals eco mode when the room is confirmed empty *and* either:
/// - No presence has been detected for 5+ minutes, or
/// - The ambient lux is below 5, meaning the lights are off in an empty room.
///
/// Presence always wins: someone sitting in a dark room keeps the artwork on
/// screen at the ``minBrightness`` floor. A room with no occupancy sensor is
/// treated as permanently occupied, so it never enters eco mode — which is
/// exactly what ``SensorRoom/capabilityDescription`` promises.
///
/// Whether eco mode *does* anything is the user's
/// ``FrameArtState/ecoModeEnabled`` preference, applied by
/// ``AmbientController``, not here.
///
/// ## Fallback
///
/// When the HomeKit lux reading is unavailable (`nil`), the engine falls
/// back to ``BasicAmbientEngine``'s time-of-day brightness curve via
/// ``TimeOfDayConstants/brightnessAnchors``.
///
/// ## Debug Override
///
/// Set ``debugLuxOverride`` to inject a synthetic lux value for testing
/// the brightness response without a physical sensor.
///
/// ## Usage
///
/// ```swift
/// let bridge = HomeKitBridge()
/// let engine = SensorAmbientEngine(homeKitBridge: bridge)
/// let reading = await engine.currentReading()
/// print(reading.brightness) // Driven by real lux data
/// ```
@Observable
@MainActor
final class SensorAmbientEngine: AmbientEngineProtocol {

    // MARK: - Observable State

    /// The most recently computed ambient reading.
    ///
    /// Updated each time ``currentReading()`` is called or the monitoring
    /// loop produces a new value. SwiftUI views can observe this property
    /// to reactively adjust the display.
    var latestReading: AmbientReading = .default

    /// Whether continuous monitoring is currently active.
    var isMonitoring: Bool = false

    // MARK: - Injected Dependencies

    /// The HomeKit bridge used to read sensor data.
    ///
    /// Declared as the ``HomeKitBridgeProtocol`` existential rather than the
    /// concrete ``HomeKitBridge`` so the presence and eco-mode logic can be
    /// exercised in tests with a fake — the real bridge needs `HMHomeManager`,
    /// which is unavailable in the Simulator.
    ///
    /// When `nil`, the engine falls back to time-of-day brightness for all
    /// readings. Set this after initialization if the bridge is not yet ready.
    var homeKitBridge: (any HomeKitBridgeProtocol)?

    /// Optional debug override for the ambient lux value.
    ///
    /// When set to a non-nil value, this lux level is used instead of the
    /// live HomeKit reading. Useful for testing brightness response curves
    /// in the Simulator or without a physical sensor.
    var debugLuxOverride: Double?

    /// Optional debug override for presence detection.
    ///
    /// When set, this value replaces the live occupancy reading, so the
    /// absence timeout and eco-mode transition can be exercised without a
    /// physical presence sensor. Setting it to `false` starts the absence
    /// timer exactly as a real vacancy would.
    var debugPresenceOverride: Bool?

    // MARK: - Brightness Range

    /// The dimmest brightness produced by the ramp while presence is detected.
    ///
    /// Maps to the low end of ``luxBrightnessShape`` (a dark, occupied room).
    /// Configurable via ``FrameArtState/minBrightness``. Only eco mode takes
    /// the display below this floor, and only when the user enabled it.
    var minBrightness: Double = 0.15

    /// The brightest brightness produced by the ramp.
    ///
    /// Maps to the high end of ``luxBrightnessShape`` (a bright / daylit room).
    /// Configurable via ``FrameArtState/maxBrightness``.
    var maxBrightness: Double = 1.0

    // MARK: - Presence Timeout Tracking

    /// The last time presence was positively detected.
    ///
    /// Initialized to the current date so the engine doesn't immediately
    /// trigger eco mode on startup.
    private var lastPresenceTime: Date = Date()

    /// The most recently *confirmed* occupancy reading from the sensor.
    ///
    /// Used so a transient `nil` reading (e.g., a momentarily failed
    /// characteristic read) does not erase a previously confirmed *absent*
    /// state by falling back to "assume present". Initialized to `true` so the
    /// engine assumes the room is occupied at startup until proven otherwise.
    private var lastKnownPresent: Bool = true

    /// Duration in seconds after which absence triggers eco mode.
    ///
    /// Defaults to 300 seconds (5 minutes). This grace period prevents the
    /// display from fading to black the instant someone briefly steps out of
    /// the room (e.g., to answer the door). It matches the 5-minute timeout
    /// documented in `TVSettings.md`.
    ///
    /// Exposed as `internal` (not `private`) so ``AmbientController`` can
    /// schedule its delayed eco-mode recompute using the same value instead
    /// of duplicating the magic number.
    let presenceTimeout: TimeInterval = 300

    // MARK: - Eco Mode Constants

    /// Lux threshold below which the room is considered completely dark.
    ///
    /// A reading below this value implies the room lights are off. Combined
    /// with a confirmed vacancy it means nobody is watching the display, so
    /// eco mode engages without waiting out the presence timeout.
    private let darkRoomLuxThreshold: Double = 5.0

    // MARK: - Lux → Brightness Ramp

    /// Normalized shape of the lux → brightness ramp, on a unit `0...1` scale.
    ///
    /// Each anchor is a `(lux, fraction)` pair where `fraction` is the
    /// position between ``minBrightness`` (0.0) and ``maxBrightness`` (1.0).
    /// The final display brightness is produced by ``rampBrightness(forLux:)``,
    /// which interpolates this shape and then rescales it into the configured
    /// `[minBrightness, maxBrightness]` window.
    ///
    /// The curve is intentionally dense and eased — closely spaced anchors in
    /// the low-lux region give smooth, gradual dimming where the eye is most
    /// sensitive, rather than the coarse 5-point steps used previously.
    /// Values below 0 lux clamp to `0.0`; values above 1000 lux clamp to `1.0`.
    private static let luxBrightnessShape: [(x: Double, y: Double)] = [
        (0,    0.00),   // Very dark room → ramp floor (minBrightness)
        (10,   0.08),
        (25,   0.16),
        (50,   0.25),
        (100,  0.38),
        (150,  0.48),
        (200,  0.56),
        (300,  0.67),
        (450,  0.78),
        (600,  0.86),
        (800,  0.94),
        (1000, 1.00),   // Bright / daylight → ramp ceiling (maxBrightness)
    ]

    /// Maps a lux reading to a display brightness within the configured range.
    ///
    /// Interpolates ``luxBrightnessShape`` to a unit fraction, then rescales
    /// that fraction into `[minBrightness, maxBrightness]`. The returned value
    /// never drops below ``minBrightness`` — only eco mode goes lower, and only
    /// when the user switched it on.
    ///
    /// - Parameter lux: The ambient lux reading.
    /// - Returns: Brightness on the `[minBrightness, maxBrightness]` scale.
    private func rampBrightness(forLux lux: Double) -> Double {
        let fraction = interpolateAnchors(lux, anchors: Self.luxBrightnessShape)
        return scaleIntoRange(fraction)
    }

    /// Rescales a unit `0...1` value into `[minBrightness, maxBrightness]`.
    ///
    /// - Parameter fraction: A normalized value; values outside `0...1` are clamped.
    /// - Returns: The corresponding brightness within the configured range.
    private func scaleIntoRange(_ fraction: Double) -> Double {
        let clamped = min(max(fraction, 0.0), 1.0)
        return minBrightness + clamped * (maxBrightness - minBrightness)
    }

    // MARK: - Private Properties

    /// Coordinator actor managing the monitoring task lifecycle.
    private let coordinator = MonitoringCoordinator()

    // MARK: - Initializer

    /// Creates a new sensor-driven ambient engine.
    ///
    /// - Parameters:
    ///   - homeKitBridge: The HomeKit bridge for reading sensor data.
    ///     Pass `nil` to rely entirely on fallback time-of-day curves.
    ///   - debugLuxOverride: Optional fixed lux value for testing.
    ///     When set, overrides the live HomeKit lux reading.
    ///   - debugPresenceOverride: Optional fixed presence value for testing.
    ///     When set, overrides the live HomeKit occupancy reading.
    init(
        homeKitBridge: (any HomeKitBridgeProtocol)? = nil,
        debugLuxOverride: Double? = nil,
        debugPresenceOverride: Bool? = nil
    ) {
        self.homeKitBridge = homeKitBridge
        self.debugLuxOverride = debugLuxOverride
        self.debugPresenceOverride = debugPresenceOverride
    }

    // MARK: - AmbientEngineProtocol

    /// Compute the current ambient reading from sensor data.
    ///
    /// Reads lux and occupancy from HomeKit (or uses ``debugLuxOverride``),
    /// maps lux to brightness, applies presence timeout logic, and determines
    /// eco mode state. The result is cached in ``latestReading``.
    ///
    /// - Returns: The computed ``AmbientReading``.
    func currentReading() async -> AmbientReading {
        let reading = await computeReading()
        latestReading = reading
        return reading
    }

    /// Computes a reading against an explicit reference date.
    ///
    /// Behaves exactly like ``currentReading()`` but lets the caller supply the
    /// "now" used for the absence timeout and the time-of-day curves. Exposed
    /// as `internal` so tests can drive the five-minute presence timeout
    /// deterministically instead of sleeping through it.
    ///
    /// - Parameter date: The reference date to evaluate against.
    /// - Returns: The computed ``AmbientReading``.
    func reading(at date: Date) async -> AmbientReading {
        let reading = await computeReading(date: date)
        latestReading = reading
        return reading
    }

    /// Start continuous monitoring at the specified interval.
    ///
    /// Cancels any existing monitoring loop before starting a new one.
    /// An initial reading is delivered immediately, then subsequent readings
    /// arrive every `interval` seconds. The default interval is 30 seconds.
    ///
    /// - Parameters:
    ///   - interval: Time in seconds between readings. Defaults to 30.
    ///   - onChange: Closure invoked with each new ``AmbientReading``.
    func startMonitoring(
        interval: TimeInterval = 30,
        onChange: @escaping @Sendable (AmbientReading) -> Void
    ) async {
        await coordinator.stop()
        isMonitoring = true

        await coordinator.start(
            interval: interval,
            compute: { [weak self] in
                guard let self else { return nil }
                return await self.computeAndCache()
            },
            onChange: onChange
        )
    }

    /// Stop continuous monitoring.
    ///
    /// Sets ``isMonitoring`` to `false` and cancels the background polling task.
    func stopMonitoring() async {
        await coordinator.stop()
        isMonitoring = false
    }

    // MARK: - Private Computation

    /// Compute and cache the current reading.
    ///
    /// Called by the monitoring coordinator's compute closure. Runs on
    /// `@MainActor` to safely access mutable state and update ``latestReading``.
    ///
    /// - Returns: The freshly computed ``AmbientReading``.
    private func computeAndCache() async -> AmbientReading {
        let reading = await computeReading()
        latestReading = reading
        return reading
    }

    /// Core computation that assembles an ``AmbientReading`` from sensor inputs.
    ///
    /// The computation proceeds in four stages:
    /// 1. **Lux acquisition** — read from ``debugLuxOverride``, HomeKit, or fall back.
    /// 2. **Brightness mapping** — convert lux to brightness via interpolation,
    ///    or use time-of-day fallback if lux is unavailable.
    /// 3. **Presence evaluation** — update the absence timer and determine occupancy.
    /// 4. **Eco mode decision** — signal eco when the room is confirmed empty
    ///    and either the absence timeout elapsed or the lights are off.
    ///
    /// - Parameter date: The reference date for time-of-day fallback. Defaults to now.
    /// - Returns: The computed ``AmbientReading``.
    private func computeReading(date: Date = Date()) async -> AmbientReading {
        // Stage 1: Acquire lux value
        let sensorLux: Double? = await acquireLux()

        // Stage 2: Compute brightness
        let brightness: Double
        if let lux = sensorLux {
            brightness = rampBrightness(forLux: lux)
        } else {
            // Fallback: honor the configured range so a non-eco display never
            // dips below the floor or exceeds the ceiling.
            let tod = timeOfDayBrightness(date: date)
            brightness = min(max(tod, minBrightness), maxBrightness)
        }

        // Stage 3: Evaluate presence
        let isPresent = await evaluatePresence(date: date)

        // Stage 4: Determine eco mode
        //
        // Both triggers require the room to be *confirmed* empty. A dark room
        // with someone in it is a person watching the frame with the lights
        // off — blanking on them was the single most jarring thing sensor mode
        // did, and it contradicted both `SensorRoom.capabilityDescription` and
        // TVSettings.md, which promise a lux-only room never triggers eco.
        let absenceDuration = date.timeIntervalSince(lastPresenceTime)
        let absenceTriggered = !isPresent && absenceDuration >= presenceTimeout
        let darkRoomTriggered = !isPresent && (sensorLux.map { $0 < darkRoomLuxThreshold } ?? false)
        let shouldEco = absenceTriggered || darkRoomTriggered

        // Color temperature always follows time-of-day
        let colorTemp = timeOfDayColorTemperature(date: date)

        return AmbientReading(
            brightness: brightness,
            colorTemperature: colorTemp,
            isPresenceDetected: isPresent,
            shouldEcoMode: shouldEco
        )
    }

    // MARK: - Sensor Data Acquisition

    /// Acquires the current lux value from the best available source.
    ///
    /// Priority order:
    /// 1. ``debugLuxOverride`` (if set)
    /// 2. Live HomeKit reading via ``homeKitBridge``
    /// 3. `nil` (triggers time-of-day fallback in the caller)
    ///
    /// - Returns: The lux value, or `nil` if unavailable.
    private func acquireLux() async -> Double? {
        if let override = debugLuxOverride {
            return override
        }
        return await homeKitBridge?.currentLux()
    }

    /// Evaluates current presence state and updates the absence timer.
    ///
    /// Presence is resolved in priority order:
    /// 1. ``debugPresenceOverride`` when set, so the absence timeout and eco
    ///    transition can be driven without a physical sensor.
    /// 2. A definitive HomeKit occupancy reading, which is also recorded as
    ///    ``lastKnownPresent``.
    /// 3. ``lastKnownPresent`` when the sensor is unavailable (`nil`) — e.g.
    ///    no sensor configured or a transient read failure. Retaining the last
    ///    confirmed state rather than assuming present means a confirmed
    ///    absence still times out into eco mode.
    ///
    /// ``lastPresenceTime`` is refreshed whenever presence is detected.
    ///
    /// In sensor mode, presence is normally delivered to ``AmbientController``
    /// via HomeKit change notifications (push) rather than this poll, but this
    /// read remains as a periodic fallback.
    ///
    /// - Parameter date: The current date for timestamp updates.
    /// - Returns: `true` if presence is detected or retained.
    private func evaluatePresence(date: Date) async -> Bool {
        let isPresent: Bool

        if let override = debugPresenceOverride {
            // Debug override behaves exactly like a definitive sensor reading
            // so the absence timer and eco transition are genuinely exercised.
            isPresent = override
            lastKnownPresent = override
        } else if let occupied = await homeKitBridge?.isOccupied() {
            // A definitive sensor reading updates the last-known state.
            isPresent = occupied
            lastKnownPresent = occupied
        } else {
            // No sensor or a failed read: retain the last confirmed state
            // instead of assuming present, so a confirmed absence still times
            // out. At startup ``lastKnownPresent`` is `true`.
            isPresent = lastKnownPresent
        }

        if isPresent {
            lastPresenceTime = date
        }

        return isPresent
    }

    /// Resets presence tracking to "present, as of now".
    ///
    /// ``lastKnownPresent`` and ``lastPresenceTime`` are engine-lifetime state.
    /// Whenever the *source* of presence changes they must be cleared, or a
    /// stale absence latches eco mode on permanently: once
    /// ``lastKnownPresent`` is `false`, every subsequent `nil` occupancy read
    /// retains `false` and never refreshes ``lastPresenceTime``, so the
    /// absence duration grows without bound and the display stays black.
    ///
    /// The paths that require this are:
    /// - Entering sensor mode, where ``lastPresenceTime`` may otherwise still
    ///   hold a timestamp from app launch hours earlier, collapsing the grace
    ///   period to zero the first time the sensor reports vacant.
    /// - Switching the monitored room, where the previous room's confirmed
    ///   vacancy must not carry over to a room that exposes no occupancy
    ///   sensor at all.
    /// - Clearing ``debugPresenceOverride``, where a simulated absence must not
    ///   outlive the override that produced it.
    ///
    /// - Parameter now: The timestamp to treat as the last confirmed presence.
    func resetPresenceState(now: Date = Date()) {
        lastKnownPresent = true
        lastPresenceTime = now
    }

    /// Records a pushed occupancy change without requiring another HomeKit read.
    ///
    /// HomeKit change notifications already contain the authoritative value.
    /// Persisting it before recomputing prevents a transient `nil` characteristic
    /// reread from retaining stale presence. The event timestamp also starts a
    /// vacancy grace period at the moment the notification arrives.
    ///
    /// - Parameters:
    ///   - occupied: The occupancy value delivered by HomeKit.
    ///   - date: The event timestamp used as the presence or vacancy baseline.
    func recordPresenceChange(_ occupied: Bool, at date: Date = Date()) {
        lastKnownPresent = occupied
        lastPresenceTime = date
    }

    // MARK: - Time-of-Day Fallback

    /// Computes the time-of-day brightness for the given date.
    ///
    /// Used as a fallback when no lux sensor data is available. Reuses
    /// the ``TimeOfDayConstants/brightnessAnchors`` from ``BasicAmbientEngine``.
    ///
    /// - Parameter date: The reference date.
    /// - Returns: Brightness on the 0–1 scale.
    private func timeOfDayBrightness(date: Date) -> Double {
        let fractionalHour = fractionalHour(from: date)
        return interpolateAnchors(fractionalHour, anchors: TimeOfDayConstants.brightnessAnchors)
    }

    /// Computes the time-of-day color temperature for the given date.
    ///
    /// Color temperature is always derived from the time-of-day curve since
    /// consumer lux sensors do not measure spectral color temperature.
    /// Reuses ``TimeOfDayConstants/colorTemperatureAnchors``.
    ///
    /// - Parameter date: The reference date.
    /// - Returns: Color temperature in Kelvin.
    private func timeOfDayColorTemperature(date: Date) -> Double {
        let fractionalHour = fractionalHour(from: date)
        return interpolateAnchors(fractionalHour, anchors: TimeOfDayConstants.colorTemperatureAnchors)
    }

    /// Extracts the fractional hour (0.0–24.0) from a date.
    ///
    /// For example, 2:30 PM returns `14.5`.
    ///
    /// - Parameter date: The date to extract from.
    /// - Returns: The fractional hour.
    private func fractionalHour(from date: Date) -> Double {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        return Double(hour) + Double(minute) / 60.0
    }
}
