import Foundation
import Observation

// MARK: - BasicAmbientEngine

/// Time-of-day ambient adaptation engine (Mode 1).
///
/// `BasicAmbientEngine` computes display brightness and color temperature
/// based solely on the current time of day and room light state. It maps
/// the 24-hour cycle to warm/cool color temperatures and bright/dim
/// brightness levels using smooth piecewise linear interpolation.
///
/// ## Time-of-Day Color Temperature Mapping
///
/// | Period          | Hours       | Color Temperature |
/// |-----------------|-------------|-------------------|
/// | Night           | 10 PM–6 AM  | 2700 K (warm)     |
/// | Sunrise         | 6–8 AM      | 3500 K (warm)     |
/// | Morning         | 8–11 AM     | 5000 K (neutral)  |
/// | Midday          | 11 AM–3 PM  | 6000 K (cool)     |
/// | Afternoon       | 3–6 PM      | 5500 K (neutral)  |
/// | Golden Hour     | 6–8 PM      | 4000 K (warm)     |
/// | Evening         | 8–10 PM     | 3200 K (warm)     |
///
/// ## Brightness Mapping
///
/// | Period            | Brightness |
/// |-------------------|------------|
/// | Day (8 AM–6 PM)   | 1.0        |
/// | Sunrise / Evening  | 0.7        |
/// | Night             | 0.4        |
///
/// Transitions between periods use smooth 30–60 minute linear ramps rather
/// than hard steps, producing a natural circadian feel.
///
/// When ``roomLightsOn`` is `false`, the engine signals eco mode. Whether that
/// blanks the display is the user's ``FrameArtState/ecoModeEnabled``
/// preference, applied by ``AmbientController``.
///
/// ## Usage
///
/// ```swift
/// let engine = BasicAmbientEngine()
/// let reading = await engine.currentReading()
/// print(reading.colorTemperature) // e.g. 5000.0 at 9 AM
/// ```
@Observable
@MainActor
final class BasicAmbientEngine: AmbientEngineProtocol {

    // MARK: - Observable State

    /// The most recently computed ambient reading.
    ///
    /// Updated each time ``currentReading()`` is called or the monitoring
    /// loop produces a new value. SwiftUI views can observe this property
    /// to reactively adjust the display.
    var latestReading: AmbientReading = .default

    /// Whether the room lights are currently on.
    ///
    /// When set to `false`, the engine sets ``AmbientReading/shouldEcoMode``
    /// to `true`, signaling that nobody is watching.
    var roomLightsOn: Bool = true

    /// Whether continuous monitoring is currently active.
    var isMonitoring: Bool = false

    // MARK: - Private Properties

    /// Coordinator actor managing the monitoring task lifecycle.
    private let coordinator = MonitoringCoordinator()

    // MARK: - Initializer

    /// Creates a new basic ambient engine.
    ///
    /// - Parameter roomLightsOn: Initial room light state. Defaults to `true`.
    init(roomLightsOn: Bool = true) {
        self.roomLightsOn = roomLightsOn
    }

    // MARK: - AmbientEngineProtocol

    /// Compute the current ambient reading based on time of day and room lights.
    ///
    /// The computed reading is also cached in ``latestReading`` for SwiftUI
    /// observation. The basic engine always reports ``AmbientReading/isPresenceDetected``
    /// as `true` since it has no presence sensor.
    ///
    /// - Returns: The computed ``AmbientReading``.
    func currentReading() async -> AmbientReading {
        let reading = computeReading()
        latestReading = reading
        return reading
    }

    /// Start continuous monitoring at the specified interval.
    ///
    /// Cancels any existing monitoring loop before starting a new one.
    /// An initial reading is delivered immediately, then subsequent readings
    /// arrive every `interval` seconds.
    ///
    /// The monitoring task runs on an internal ``MonitoringCoordinator`` actor,
    /// hopping to `@MainActor` only to read state and update ``latestReading``.
    ///
    /// - Parameters:
    ///   - interval: Time in seconds between readings.
    ///   - onChange: Closure invoked with each new ``AmbientReading``.
    func startMonitoring(
        interval: TimeInterval,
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
    /// `@MainActor` to safely access ``roomLightsOn`` and update
    /// ``latestReading``.
    ///
    /// - Returns: The freshly computed ``AmbientReading``.
    private func computeAndCache() -> AmbientReading {
        let reading = computeReading()
        latestReading = reading
        return reading
    }

    /// Pure computation of the ambient reading for a given date.
    ///
    /// Extracts the fractional hour from the date and uses piecewise linear
    /// interpolation against the ``TimeOfDayConstants`` anchor tables to
    /// produce smooth brightness and color temperature curves.
    ///
    /// - Parameter date: The reference date for the computation. Defaults to now.
    /// - Returns: The computed ``AmbientReading``.
    private func computeReading(date: Date = Date()) -> AmbientReading {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let fractionalHour = Double(hour) + Double(minute) / 60.0

        let brightness = interpolateAnchors(
            fractionalHour,
            anchors: TimeOfDayConstants.brightnessAnchors
        )
        let colorTemp = interpolateAnchors(
            fractionalHour,
            anchors: TimeOfDayConstants.colorTemperatureAnchors
        )

        let shouldEco = !roomLightsOn

        return AmbientReading(
            brightness: brightness,
            colorTemperature: colorTemp,
            isPresenceDetected: true,
            shouldEcoMode: shouldEco
        )
    }
}

// MARK: - Time-of-Day Constants

/// Anchor points for piecewise linear interpolation of time-of-day ambient values.
///
/// Each anchor is an `(hour, value)` pair where `hour` is a fractional hour
/// in the range 0–24. Values between consecutive anchors are linearly
/// interpolated, producing smooth transition ramps at period boundaries.
enum TimeOfDayConstants {

    /// Color temperature anchors mapping fractional hour to Kelvin.
    ///
    /// Transitions use 30-minute linear ramps between adjacent periods:
    /// Night (2700 K) → Sunrise (3500 K) → Morning (5000 K) → Midday (6000 K)
    /// → Afternoon (5500 K) → Golden Hour (4000 K) → Evening (3200 K) → Night.
    static let colorTemperatureAnchors: [(x: Double, y: Double)] = [
        (0.0,  2700),   // Midnight — deep night
        (5.5,  2700),   // Pre-sunrise (night plateau end)
        (6.0,  3500),   // Sunrise begins
        (8.0,  3500),   // Sunrise → morning transition
        (8.5,  5000),   // Morning settled
        (11.0, 5000),   // Morning → midday transition
        (11.5, 6000),   // Midday settled
        (15.0, 6000),   // Midday → afternoon transition
        (15.5, 5500),   // Afternoon settled
        (18.0, 5500),   // Afternoon → golden hour transition
        (18.5, 4000),   // Golden hour settled
        (20.0, 4000),   // Golden hour → evening transition
        (20.5, 3200),   // Evening settled
        (22.0, 3200),   // Evening → night transition
        (22.5, 2700),   // Night settled
        (24.0, 2700),   // Midnight wrap
    ]

    /// Brightness anchors mapping fractional hour to normalized brightness (0–1).
    ///
    /// Day periods (8 AM–6 PM) run at full brightness (1.0), sunrise and
    /// evening at 0.7, and night at 0.4. Transitions use 1-hour linear ramps.
    static let brightnessAnchors: [(x: Double, y: Double)] = [
        (0.0,  0.4),    // Night
        (5.5,  0.4),    // Pre-sunrise (night plateau end)
        (6.5,  0.7),    // Sunrise settled
        (7.5,  0.7),    // End sunrise plateau
        (8.5,  1.0),    // Day settled
        (17.5, 1.0),    // End day plateau
        (18.5, 0.7),    // Evening settled
        (21.5, 0.7),    // End evening plateau
        (22.5, 0.4),    // Night settled
        (24.0, 0.4),    // Midnight wrap
    ]
}
