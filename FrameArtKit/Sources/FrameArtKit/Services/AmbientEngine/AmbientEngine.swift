import Foundation

// MARK: - AmbientReading

/// Output from an ambient engine computation.
///
/// An `AmbientReading` captures the display parameters derived from environmental
/// signals including time of day, ambient light level, and room occupancy. The art
/// display uses these values to adjust brightness and color temperature in real time.
struct AmbientReading: Sendable, Equatable {

    /// Display brightness on a normalized 0–1 scale.
    ///
    /// - `0.0` represents a fully dark (black) display.
    /// - `1.0` represents maximum display brightness.
    var brightness: Double

    /// Color temperature expressed in Kelvin-like units.
    ///
    /// The value ranges from `2400` (warm, candlelight amber) to `6500`
    /// (cool, overcast daylight). Intermediate values blend smoothly between
    /// warm and cool tones.
    var colorTemperature: Double

    /// Whether a person is currently detected in the room.
    ///
    /// Presence is determined by the Aqara FP2 mmWave sensor when available,
    /// or assumed `true` when running in basic (time-only) mode.
    var isPresenceDetected: Bool

    /// Whether the display should enter eco mode.
    ///
    /// Eco mode activates when room lights are off or when no presence has
    /// been detected for an extended timeout period (typically 5 minutes).
    ///
    /// - Note: This is the *environmental trigger* only. Whether it blanks the
    ///   display and lets the Apple TV sleep is the user's
    ///   ``FrameArtState/ecoModeEnabled`` preference, applied by
    ///   ``AmbientController``. Engines therefore always report the brightness
    ///   the ambient ramp produced, never a pre-zeroed value.
    var shouldEcoMode: Bool

    /// A sensible default reading for initialization and fallback scenarios.
    ///
    /// Provides full brightness, the filter's neutral 6500 K color temperature,
    /// presence detected, and eco mode disabled.
    ///
    /// The temperature must match ``AmbientFilter/neutralColorTemperature``.
    /// Any other value makes this "fallback" reading silently warm-shift the
    /// artwork before the first real sensor reading arrives, which is exactly
    /// the adaptation a fallback is supposed to avoid.
    static let `default` = AmbientReading(
        brightness: 1.0,
        colorTemperature: AmbientFilter.neutralColorTemperature,
        isPresenceDetected: true,
        shouldEcoMode: false
    )
}

// MARK: - AmbientEngineProtocol

/// Protocol for ambient adaptation engines.
///
/// Implementations compute display brightness and color temperature based on
/// environmental signals such as time of day, HomeKit light state, and sensor
/// data from devices like the Aqara FP2 presence/lux sensor.
///
/// Engines support both one-shot queries via ``currentReading()`` and
/// continuous monitoring via ``startMonitoring(interval:onChange:)``.
protocol AmbientEngineProtocol: Sendable {

    /// Compute the current ambient reading from available environmental data.
    ///
    /// - Returns: An ``AmbientReading`` reflecting current room conditions.
    func currentReading() async -> AmbientReading

    /// Start continuous monitoring, invoking the callback on each update.
    ///
    /// The engine polls environmental data at the specified interval and calls
    /// `onChange` whenever a new reading is computed. An initial reading is
    /// delivered immediately before the first interval elapses.
    ///
    /// - Parameters:
    ///   - interval: Time in seconds between successive readings.
    ///   - onChange: Closure invoked with each new ``AmbientReading``.
    func startMonitoring(
        interval: TimeInterval,
        onChange: @escaping @Sendable (AmbientReading) -> Void
    ) async

    /// Stop continuous monitoring.
    ///
    /// After this method returns, no further `onChange` callbacks will fire.
    func stopMonitoring() async
}

// MARK: - MonitoringCoordinator

/// Actor managing the lifecycle of a periodic ambient monitoring task.
///
/// `MonitoringCoordinator` encapsulates a `Task`-based polling loop that
/// periodically invokes a compute closure and delivers ``AmbientReading``
/// results through a callback. The actor provides safe concurrent access to
/// start and stop operations.
actor MonitoringCoordinator {

    /// The active monitoring task, if any.
    private var task: Task<Void, Never>?

    /// Start periodic ambient monitoring.
    ///
    /// Any previously running monitoring loop is cancelled before the new one
    /// begins. An initial reading is delivered immediately, then subsequent
    /// readings are produced at the specified `interval`.
    ///
    /// The `compute` closure returns an optional reading. Returning `nil`
    /// signals that the owning engine has been deallocated and the loop
    /// should terminate gracefully.
    ///
    /// - Parameters:
    ///   - interval: Time in seconds between readings.
    ///   - compute: Async closure producing the next reading, or `nil` to stop.
    ///   - onChange: Synchronous callback invoked with each new reading.
    func start(
        interval: TimeInterval,
        compute: @escaping @Sendable () async -> AmbientReading?,
        onChange: @escaping @Sendable (AmbientReading) -> Void
    ) {
        task?.cancel()
        task = Task {
            // Deliver an immediate initial reading.
            if let initial = await compute() {
                guard !Task.isCancelled else { return }
                onChange(initial)
            }

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { break }
                guard let reading = await compute() else { break }
                guard !Task.isCancelled else { break }
                onChange(reading)
            }
        }
    }

    /// Stop the active monitoring loop.
    ///
    /// Cancels the running task and clears the stored reference.
    func stop() {
        task?.cancel()
        task = nil
    }

}

// MARK: - Interpolation Utility

/// Performs piecewise linear interpolation across a sorted array of anchor points.
///
/// Given a sorted array of `(x, y)` anchor points and an input `x` value,
/// this function finds the two surrounding anchors and linearly interpolates
/// the `y` value. Values outside the anchor range are clamped to the nearest
/// boundary value.
///
/// - Parameters:
///   - x: The input value to interpolate at.
///   - anchors: Sorted array of `(x, y)` anchor points. Must contain at least one element.
/// - Returns: The interpolated `y` value.
func interpolateAnchors(_ x: Double, anchors: [(x: Double, y: Double)]) -> Double {
    guard anchors.count > 1 else {
        return anchors.first?.y ?? 0
    }

    if x <= anchors[0].x { return anchors[0].y }
    if x >= anchors[anchors.count - 1].x { return anchors[anchors.count - 1].y }

    for i in 0 ..< (anchors.count - 1) {
        let a = anchors[i]
        let b = anchors[i + 1]
        if x >= a.x && x <= b.x {
            let span = b.x - a.x
            guard span > 0 else { return a.y }
            let t = (x - a.x) / span
            return a.y + t * (b.y - a.y)
        }
    }

    return anchors[anchors.count - 1].y
}
