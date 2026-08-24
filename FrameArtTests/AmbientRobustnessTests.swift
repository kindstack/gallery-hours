import Foundation
import Testing
@testable import FrameArtKit
@testable import FrameArt

/// Regression coverage for ambient/HomeKit failure handling.
@Suite("Ambient Robustness")
struct AmbientRobustnessTests {

    /// Waits for the controller to apply a reading newer than `count`.
    ///
    /// - Parameters:
    ///   - controller: The controller under observation.
    ///   - count: Previously observed applied-reading count.
    @MainActor
    private static func waitForAppliedReading(_ controller: AmbientController, after count: Int) async {
        for _ in 0 ..< 200 where controller.appliedReadingCount <= count {
            try? await Task.sleep(for: .milliseconds(5))
        }

        #expect(controller.appliedReadingCount > count)
    }

    /// Probe that suspends monitoring computation until the test resumes it.
    actor MonitoringStopProbe {
        /// The suspended compute continuation, if compute is in flight.
        private var computeContinuation: CheckedContinuation<AmbientReading?, Never>?

        /// Waiter resumed once compute has suspended.
        private var computeWaiter: CheckedContinuation<Void, Never>?

        /// Number of callbacks observed after monitoring starts.
        private var callbacks = 0

        /// Suspends until the test supplies a reading.
        ///
        /// - Returns: The reading supplied by ``resumeCompute(with:)``.
        func compute() async -> AmbientReading? {
            await withCheckedContinuation { continuation in
                computeContinuation = continuation
                computeWaiter?.resume()
                computeWaiter = nil
            }
        }

        /// Waits until ``compute()`` is suspended.
        func waitForComputeToSuspend() async {
            if computeContinuation != nil { return }
            await withCheckedContinuation { continuation in
                computeWaiter = continuation
            }
        }

        /// Resumes the suspended compute call.
        ///
        /// - Parameter reading: The reading to return from ``compute()``.
        func resumeCompute(with reading: AmbientReading?) {
            computeContinuation?.resume(returning: reading)
            computeContinuation = nil
        }

        /// Records that an `onChange` callback fired.
        func recordCallback() {
            callbacks += 1
        }

        /// Returns the number of recorded callbacks.
        ///
        /// - Returns: Callback count.
        func callbackCount() -> Int {
            callbacks
        }
    }

    @Test("Light power reads distinguish failures from real off states")
    @MainActor
    func lightPowerReadsDistinguishFailures() async {
        let bridge = FrameArtTests.FakeHomeKitBridge()
        let ids: Set<String> = ["light-a", "light-b"]

        bridge.lightServices = [
            .init(id: "light-a", power: .failure),
            .init(id: "light-b", power: .failure)
        ]
        #expect(await bridge.areLightsOn(ids: ids) == nil)

        bridge.lightServices = [
            .init(id: "light-a", power: .failure),
            .init(id: "light-b", power: .value(true))
        ]
        #expect(await bridge.areLightsOn(ids: ids) == true)

        bridge.lightServices = [
            .init(id: "light-a", power: .value(false)),
            .init(id: "light-b", power: .value(false))
        ]
        #expect(await bridge.areLightsOn(ids: ids) == false)
    }

    @Test("Brightness averaging treats powered-off lights as zero")
    @MainActor
    func brightnessAveragingTreatsPoweredOffLightsAsZero() async {
        let bridge = FrameArtTests.FakeHomeKitBridge()
        let ids: Set<String> = ["off-retained", "on-dimmed"]

        bridge.lightServices = [
            .init(id: "off-retained", power: .value(false), brightness: .percent(100)),
            .init(id: "on-dimmed", power: .value(true), brightness: .percent(50))
        ]

        let average = await bridge.averageBrightness(ids: ids)
        #expect(abs((average ?? -1) - 0.25) < 0.001)

        bridge.lightServices = [
            .init(id: "off-retained", power: .failure, brightness: .percent(100)),
            .init(id: "on-dimmed", power: .value(true), brightness: .failure)
        ]
        #expect(await bridge.averageBrightness(ids: ids) == nil)
    }

    @Test("Nil power reads hold the current basic eco state")
    @MainActor
    func nilPowerReadsHoldBasicEcoState() async {
        let (controller, state, bridge) = FrameArtTests.AmbientControllerTests.makeController(mode: .basic)
        state.ecoModeEnabled = true
        state.selectedLightIDs = ["light-a"]
        bridge.lightServices = [
            .init(id: "light-a", power: .value(false), brightness: .percent(0))
        ]

        await controller.switchMode(to: .basic)
        await Self.waitForAppliedReading(controller, after: 0)
        #expect(state.isEcoMode == true)
        #expect(state.brightness == 0.0)

        let previousBrightness = state.brightness
        let previousEco = state.isEcoMode
        bridge.lightServices = [
            .init(id: "light-a", power: .failure, brightness: .failure)
        ]

        await controller.pollLightStateNow()
        let beforeRecompute = controller.appliedReadingCount
        controller.ecoModeDidChange()
        await Self.waitForAppliedReading(controller, after: beforeRecompute)

        #expect(state.isEcoMode == previousEco)
        #expect(state.brightness == previousBrightness)
    }

    @Test("Nil brightness reads hold the current light factor")
    @MainActor
    func nilBrightnessReadsHoldCurrentLightFactor() async {
        let (controller, state, bridge) = FrameArtTests.AmbientControllerTests.makeController(mode: .basic)
        state.ecoModeEnabled = false
        state.selectedLightIDs = ["light-a"]
        bridge.lightServices = [
            .init(id: "light-a", power: .value(true), brightness: .percent(25))
        ]

        await controller.switchMode(to: .basic)
        await Self.waitForAppliedReading(controller, after: 0)
        let previousBrightness = state.brightness

        bridge.lightServices = [
            .init(id: "light-a", power: .value(true), brightness: .failure)
        ]

        await controller.pollLightStateNow()
        let beforeRecompute = controller.appliedReadingCount
        controller.ecoModeDidChange()
        await Self.waitForAppliedReading(controller, after: beforeRecompute)

        #expect(abs(state.brightness - previousBrightness) < 0.02)
    }

    @Test("Superseded basic transition does not mutate off mode")
    @MainActor
    func supersededBasicTransitionDoesNotMutateOffMode() async {
        let (controller, state, bridge) = FrameArtTests.AmbientControllerTests.makeController(mode: .basic)
        state.ecoModeEnabled = true
        state.selectedLightIDs = ["light-a"]
        bridge.suspendNextLightsOnRead = true

        let staleTransition = Task { @MainActor in
            await controller.switchMode(to: .basic)
        }

        await bridge.waitForSuspendedLightsOnRead()
        await controller.switchMode(to: .off)
        #expect(controller.activeMode == .off)
        #expect(state.brightness == 1.0)
        #expect(state.isEcoMode == false)

        bridge.resumeSuspendedLightsOnRead(returning: false)
        await staleTransition.value
        try? await Task.sleep(for: .milliseconds(100))

        #expect(controller.activeMode == .off)
        #expect(controller.appliedReadingCount == 0)
        #expect(state.brightness == 1.0)
        #expect(state.isEcoMode == false)
    }

    @Test("Stopping monitoring prevents callbacks after cancellation")
    func stopMonitoringPreventsCallbacksAfterCancellation() async {
        let coordinator = MonitoringCoordinator()
        let probe = MonitoringStopProbe()

        await coordinator.start(
            interval: 3_600,
            compute: {
                await probe.compute()
            },
            onChange: { _ in
                Task {
                    await probe.recordCallback()
                }
            }
        )

        await probe.waitForComputeToSuspend()
        await coordinator.stop()
        await probe.resumeCompute(with: .default)
        try? await Task.sleep(for: .milliseconds(50))

        #expect(await probe.callbackCount() == 0)
    }
}
