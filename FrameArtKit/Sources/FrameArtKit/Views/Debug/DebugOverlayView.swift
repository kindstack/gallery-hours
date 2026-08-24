import SwiftUI

// The entire developer overlay is compiled out of release builds so no
// debug affordance can ship in an archive, even unreachable ones.
#if DEBUG

// MARK: - Debug Overlay View

/// A semi-transparent debug panel overlaid on the gallery for testing ambient behaviour.
///
/// `DebugOverlayView` provides developer-facing controls to override sensor inputs
/// (lux level, presence detection) and observe real-time ambient state without needing
/// a physical Aqara FP2 sensor connected.
///
/// ## tvOS Focus
/// All controls use `Button` for full tvOS focus-engine compatibility. The lux
/// adjustment uses increment/decrement buttons (±50 lux) since tvOS lacks a native
/// `Slider` control.
///
/// ## Layout
/// The panel is designed to float in the top-trailing corner of the screen, sized
/// to avoid obscuring the artwork entirely.
public struct DebugOverlayView: View {

    // MARK: Environment

    @Environment(FrameArtState.self) private var appState

    // MARK: Constants

    /// Minimum allowed lux value for the debug override.
    private let luxMin: Double = 0

    /// Maximum allowed lux value for the debug override.
    private let luxMax: Double = 2000

    /// Step size for each lux adjustment button press.
    private let luxStep: Double = 50

    public init() {}

    // MARK: Body

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            headerRow
            luxControlRow
            Divider()
            ambientReadouts
            Divider()
            actionButtons
        }
        .padding(32)
        .frame(width: 480)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("debugOverlay")
        .onExitCommand {
            appState.isDebugMode = false
        }
    }

    // MARK: - Header

    /// Title row with bug icon.
    private var headerRow: some View {
        Label("Debug Panel", systemImage: "ladybug")
            .font(.headline)
            .foregroundStyle(.white)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Lux Control

    /// The effective lux value displayed in the control — override if set, otherwise live sensor.
    private var currentLux: Double {
        appState.debugLuxOverride ?? appState.luxLevel
    }

    /// Increment/decrement buttons flanking the current lux readout.
    private var luxControlRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lux Override")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                Button {
                    adjustLux(-luxStep)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.title3)
                }
                .accessibilityLabel("Decrease lux")
                .accessibilityIdentifier("debugLuxMinus")

                Text("\(Int(currentLux)) lux")
                    .font(.title3)
                    .monospacedDigit()
                    .frame(width: 140)
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("debugLuxValue")

                Button {
                    adjustLux(luxStep)
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.title3)
                }
                .accessibilityLabel("Increase lux")
                .accessibilityIdentifier("debugLuxPlus")
            }
        }
    }

    /// Adjusts ``FrameArtState/debugLuxOverride`` by `delta`, clamped to ``luxMin``–``luxMax``.
    ///
    /// If no override is currently set, the adjustment starts from the live
    /// ``FrameArtState/luxLevel`` value.
    ///
    /// - Parameter delta: The lux amount to add (positive) or subtract (negative).
    private func adjustLux(_ delta: Double) {
        let base = appState.debugLuxOverride ?? appState.luxLevel
        let newValue = min(luxMax, max(luxMin, base + delta))
        appState.debugLuxOverride = newValue
    }

    // MARK: - Ambient Readouts

    /// Live ambient state readouts from ``FrameArtState``.
    private var ambientReadouts: some View {
        VStack(alignment: .leading, spacing: 10) {
            readoutRow(
                label: "Brightness",
                value: String(format: "%.2f", appState.brightness),
                identifier: "debugBrightnessValue"
            )
            readoutRow(
                label: "Color Temp",
                value: "\(Int(appState.colorTemperature))K",
                identifier: "debugColorTempValue"
            )
            readoutRow(
                label: "Presence",
                value: effectivePresence ? "✓ Yes" : "✗ No",
                valueColor: effectivePresence ? .green : .secondary,
                identifier: "debugPresenceValue"
            )
            readoutRow(
                label: "Eco Mode",
                value: appState.isEcoMode ? "✓ Active" : "✗ No",
                valueColor: appState.isEcoMode ? .orange : .secondary,
                identifier: "debugEcoModeValue"
            )
            readoutRow(
                label: "Ambient Mode",
                value: appState.ambientMode.rawValue,
                identifier: "debugAmbientModeValue"
            )
        }
    }

    /// The effective presence value — override if set, otherwise live sensor.
    private var effectivePresence: Bool {
        appState.debugPresenceOverride ?? appState.isPresenceDetected
    }

    /// A single label–value readout row.
    ///
    /// - Parameters:
    ///   - label: The left-aligned descriptor.
    ///   - value: The right-aligned formatted value.
    ///   - valueColor: Optional color for the value text. Defaults to `.white`.
    ///   - identifier: Optional accessibility identifier for the value text.
    /// - Returns: An `HStack` rendering the row.
    private func readoutRow(
        label: String,
        value: String,
        valueColor: Color = .white,
        identifier: String? = nil
    ) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .accessibilityIdentifier(identifier ?? "")
        }
    }

    // MARK: - Action Buttons

    /// Toggle presence, reset overrides, and close debug mode.
    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button {
                togglePresence()
            } label: {
                Label(
                    effectivePresence ? "Simulate No Presence" : "Simulate Presence",
                    systemImage: effectivePresence ? "person.slash" : "person.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("debugTogglePresence")

            Button {
                resetOverrides()
            } label: {
                Label("Reset Overrides", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("debugResetOverrides")

            Button {
                appState.isDebugMode = false
            } label: {
                Label("Close", systemImage: "xmark.circle")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("debugClose")
        }
    }

    /// Toggles the presence override to the opposite of the current effective value.
    private func togglePresence() {
        appState.debugPresenceOverride = !effectivePresence
    }

    /// Clears all debug overrides, returning to live sensor data.
    private func resetOverrides() {
        appState.debugLuxOverride = nil
        appState.debugPresenceOverride = nil
    }
}

// MARK: - Preview

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        DebugOverlayView()
            .padding(40)
    }
    .environment(FrameArtState())
}

#endif
