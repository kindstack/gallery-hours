import SwiftUI

// MARK: - Settings View

/// Two-column settings panel for configuring FrameArt display and ambient behaviour.
///
/// The left column contains ambient mode, eco behaviour, HomeKit setup,
/// display mode, and gallery management. The right column contains frame
/// style, rotation, matte style, and matte colour. Artwork sources and the
/// Developer toggle sit below both columns.
///
/// This is the first screen the Siri Remote reaches from the gallery — there is
/// no browser in front of it — so anything that changes how the frame behaves
/// is exactly one click away.
public struct SettingsView: View {

    // MARK: Environment

    @Environment(FrameArtState.self) private var appState
    @Environment(ArtworkCatalogStore.self) private var catalogStore

    // MARK: State

    @State private var showLightSetup = false
    @State private var showManageGallery = false

    public init() {}

    // MARK: Body

    public var body: some View {
        @Bindable var appState = appState

        ScrollView {
            VStack(spacing: 24) {
                // Row-based two-column layout for horizontal alignment
                settingsGrid(appState: $appState)

                Divider()

                artworkSourcesRow
                    .focusSection()

                // Developer tooling ships only in debug builds — an archived
                // build must not surface a sensor-override panel to users.
                #if DEBUG
                Divider()

                debugRow(appState: $appState)
                    .focusSection()
                #endif
            }
            .padding(30)
        }
        .accessibilityIdentifier("settingsForm")
        .navigationDestination(isPresented: $showLightSetup) {
            SensorSetupView()
        }
        .navigationDestination(isPresented: $showManageGallery) {
            ManageGalleryView()
        }
    }

    // MARK: - Artwork Sources

    private var artworkSourcesRow: some View {
        HStack(spacing: 30) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Artwork Sources", systemImage: "network")
                    .font(.headline)

                Text(artworkSourceStatusText)
                    .font(.caption)
                    .foregroundStyle(artworkSourceStatusColor)
                    .lineLimit(2)
            }

            Spacer()

            Button {
                Task {
                    await catalogStore.refreshIfNeeded(force: true)
                }
            } label: {
                if catalogStore.refreshStatus == .refreshing {
                    HStack {
                        ProgressView()
                        Text("Refreshing…")
                    }
                } else {
                    Label("Refresh Artwork Sources", systemImage: "arrow.clockwise")
                }
            }
            .disabled(catalogStore.refreshStatus == .refreshing)
            .accessibilityIdentifier("refreshArtworkSourcesButton")
        }
    }

    private var artworkSourceStatusText: String {
        switch catalogStore.refreshStatus {
        case .idle:
            if let date = catalogStore.lastSuccessfulRefresh {
                return "Last updated \(date.formatted(date: .abbreviated, time: .shortened))"
            }
            return "No artwork sources cached"
        case .refreshing:
            return "Checking frameart.codekind.net"
        case .succeeded(let date):
            return "Updated \(date.formatted(date: .abbreviated, time: .shortened))"
        case .failed(let message):
            return "Refresh failed: \(message)"
        }
    }

    private var artworkSourceStatusColor: Color {
        if case .failed = catalogStore.refreshStatus {
            return .red
        }
        return .secondary
    }

    // MARK: - HomeKit Row

    /// Title for the HomeKit row, naming what the active mode actually uses.
    ///
    /// Basic mode consumes selected lights; Sensor mode consumes a sensor room.
    /// Labelling both "Lights & Sensors" implied each mode used both.
    private func homeKitRowTitle(mode: AmbientMode) -> String {
        switch mode {
        case .sensor: "Sensor Room"
        case .basic: "Lights"
        case .off: "HomeKit"
        }
    }

    /// Icon matching ``homeKitRowTitle(mode:)``.
    private func homeKitRowIcon(mode: AmbientMode) -> String {
        switch mode {
        case .sensor: "sensor"
        case .basic: "lightbulb"
        case .off: "house"
        }
    }

    /// Trailing detail summarising the current selection for the active mode.
    private func homeKitRowDetail(appState: FrameArtState) -> String {
        switch appState.ambientMode {
        case .sensor:
            appState.selectedRoomName ?? "Not set"
        case .basic:
            "\(appState.selectedLightIDs.count) selected"
        case .off:
            "Ambient off"
        }
    }

    // MARK: - Settings Grid

    @ViewBuilder
    private func settingsGrid(appState: Bindable<FrameArtState>) -> some View {
        VStack(spacing: 20) {
            // Row 1: Ambient Mode | Frame
            HStack(alignment: .top, spacing: 40) {
                labeledPicker(title: "Ambient Mode", systemImage: "sun.max") {
                    OptionPicker(
                        "Ambient Mode",
                        options: AmbientMode.allCases,
                        selection: appState.ambientMode
                    )
                    .accessibilityIdentifier("ambientModePicker")
                }
                .frame(maxWidth: .infinity)
                .focusSection()

                labeledPicker(title: "Frame", systemImage: "photo.artframe") {
                    OptionPicker(
                        "Frame",
                        options: FrameStyle.allCases,
                        selection: appState.frameStyle
                    )
                    .accessibilityIdentifier("frameStylePicker")
                }
                .frame(maxWidth: .infinity)
                .focusSection()
            }

            // Brightness range only applies in Sensor mode — reveal it right
            // below Ambient Mode when that mode is active.
            if appState.wrappedValue.ambientMode == .sensor {
                brightnessRangeSection(appState: appState)
                    .focusSection()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Row 2: HomeKit | Rotation
            HStack(alignment: .top, spacing: 40) {
                labeledPicker(title: "HomeKit", systemImage: "house") {
                    Button {
                        showLightSetup = true
                    } label: {
                        HStack {
                            Label(homeKitRowTitle(mode: appState.wrappedValue.ambientMode),
                                  systemImage: homeKitRowIcon(mode: appState.wrappedValue.ambientMode))
                            Spacer()
                            Text(homeKitRowDetail(appState: appState.wrappedValue))
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.forward")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .focusSection()

                labeledPicker(title: "Rotation", systemImage: "timer") {
                    OptionPicker(
                        "Rotation",
                        options: RotationInterval.allCases,
                        selection: appState.rotationInterval
                    ) { $0.shortName }
                    .accessibilityIdentifier("rotationIntervalPicker")
                }
                .frame(maxWidth: .infinity)
                .focusSection()
            }

            // Row 3: Eco Mode | Matte Style
            //
            // Eco sits opposite Matte Style rather than beside Ambient Mode so
            // the two columns keep matching heights. Its caption is the only
            // variable-height thing in the grid, and putting it in row 1 left a
            // visible gap under Frame.
            HStack(alignment: .top, spacing: 40) {
                ecoModeCell(appState: appState)
                    .frame(maxWidth: .infinity)
                    .focusSection()

                labeledPicker(title: "Matte Style", systemImage: "rectangle.inset.filled") {
                    OptionPicker(
                        "Matte Style",
                        options: MatteStyle.allCases,
                        selection: appState.matteStyle
                    )
                    .accessibilityIdentifier("matteStylePicker")
                }
                .frame(maxWidth: .infinity)
                .focusSection()
            }

            // Row 4: Display Mode | Matte Color
            HStack(alignment: .top, spacing: 40) {
                labeledPicker(title: "Display Mode", systemImage: "arrow.up.left.and.arrow.down.right") {
                    Toggle(isOn: appState.centerZoomEnabled) {
                        Text("Center Zoom")
                    }
                    .accessibilityIdentifier("centerZoomToggle")
                }
                .frame(maxWidth: .infinity)
                .focusSection()

                labeledPicker(title: "Matte Color", systemImage: "paintpalette") {
                    OptionPicker(
                        "Matte Color",
                        options: MatteColor.allCases,
                        selection: appState.matteColor
                    )
                    .accessibilityIdentifier("matteColorPicker")
                }
                .frame(maxWidth: .infinity)
                .focusSection()
            }

            // Row 5: Gallery
            HStack(alignment: .top, spacing: 40) {
                labeledPicker(title: "Gallery", systemImage: "photo.on.rectangle.angled") {
                    Button {
                        showManageGallery = true
                    } label: {
                        HStack {
                            Label("Manage Artworks", systemImage: "photo.stack")
                            Spacer()
                            let disabledCount = appState.wrappedValue.disabledArtworkIDs.count
                            if disabledCount > 0 {
                                Text("\(disabledCount) hidden")
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.forward")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                        }
                    }
                    .accessibilityIdentifier("manageArtworksButton")
                }
                .frame(maxWidth: .infinity)
                .focusSection()

                // Keeps Manage Artworks at column width instead of letting it
                // stretch across the whole panel on the final row.
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
        .animation(.snappy(duration: 0.28), value: appState.wrappedValue.ambientMode)
    }

    // MARK: - Eco Mode

    /// Single on/off switch for what the frame does once the ambient engine
    /// decides the room is empty.
    ///
    /// - **Off** — the artwork stays up, holding the dimmest brightness the
    ///   configured range allows. The Apple TV is kept awake.
    /// - **On** — the screen goes black and the Apple TV is allowed to sleep,
    ///   which on most televisions means the set powers itself off.
    ///
    /// That second consequence is the reason this control exists: eco used to
    /// be unconditional with no way out short of turning ambient adaptation off
    /// altogether, so testing sensor mode simply switched the television off.
    /// The caption spells the trade-off out rather than hiding it behind the
    /// word "eco".
    @ViewBuilder
    private func ecoModeCell(appState: Bindable<FrameArtState>) -> some View {
        let isOn = appState.wrappedValue.ecoModeEnabled

        labeledPicker(title: "Eco Mode", systemImage: "moon.zzz") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: appState.ecoModeEnabled) {
                    Text("Blank When Empty")
                }
                .accessibilityIdentifier("ecoModeToggle")

                Text(isOn
                     ? "Screen goes black in an empty room and the Apple TV may sleep, which powers most TVs off."
                     : "Artwork stays up at the dimmest brightness allowed. The Apple TV is kept awake.")
                    .font(.caption2)
                    .foregroundStyle(isOn ? .orange : .secondary)
                    .lineLimit(2, reservesSpace: true)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ecoModeExplanation")
            }
        }
    }

    // MARK: - Brightness Range

    /// Section (Sensor mode only) letting the user set the dimmest and
    /// brightest brightness the display may use.
    ///
    /// A compact grayscale preview strip shows the actual range the panel will
    /// occupy — left edge = dimmest (dark room), right edge = brightest
    /// (daylight). A black "Eco" swatch precedes it only while Eco Mode is on,
    /// showing that an empty room drops past the floor to black; with eco off
    /// nothing goes below the floor, so the swatch would be a lie. The scene
    /// labels are drawn inline on a single line inside the bar (and the "Eco"
    /// label inside its swatch) to keep the row compact.
    @ViewBuilder
    private func brightnessRangeSection(appState: Bindable<FrameArtState>) -> some View {
        let minValue = appState.wrappedValue.minBrightness.rawValue
        let maxValue = appState.wrappedValue.maxBrightness.rawValue
        let showsEcoSwatch = appState.wrappedValue.ecoModeEnabled

        VStack(alignment: .leading, spacing: 14) {
            Label("Brightness Range", systemImage: "sun.max")
                .font(.caption)
                .foregroundStyle(.secondary)

            // Live preview: eco chip + grayscale ramp with inline, single-line
            // scene labels for a compact layout.
            HStack(spacing: 14) {
                if showsEcoSwatch {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.black)
                        .frame(width: 64, height: 34)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(.white.opacity(0.2), lineWidth: 1)
                        )
                        .overlay {
                            Text("Eco")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .fixedSize()
                                .foregroundStyle(.white)
                        }
                        .accessibilityIdentifier("ecoBrightnessSwatch")
                }

                RoundedRectangle(cornerRadius: 6)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: minValue), Color(white: maxValue)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 34)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(.white.opacity(0.15), lineWidth: 1)
                    )
                    .overlay(alignment: .leading) {
                        Text("Dark room")
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 2)
                            .padding(.leading, 12)
                    }
                    .overlay(alignment: .trailing) {
                        Text("Bright room")
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(.black)
                            .shadow(color: .white.opacity(0.5), radius: 2)
                            .padding(.trailing, 12)
                    }
                    .accessibilityIdentifier("brightnessRangePreview")
            }

            // Two segmented pickers side by side.
            HStack(alignment: .top, spacing: 40) {
                labeledPicker(title: "Dimmest", systemImage: "moon") {
                    OptionPicker(
                        "Dimmest",
                        options: MinBrightness.allCases,
                        selection: appState.minBrightness
                    ) { $0.displayName }
                    .accessibilityIdentifier("minBrightnessPicker")
                }
                .frame(maxWidth: .infinity)
                .focusSection()

                labeledPicker(title: "Brightest", systemImage: "sun.max.fill") {
                    OptionPicker(
                        "Brightest",
                        options: MaxBrightness.allCases,
                        selection: appState.maxBrightness
                    ) { $0.displayName }
                    .accessibilityIdentifier("maxBrightnessPicker")
                }
                .frame(maxWidth: .infinity)
                .focusSection()
            }
        }
    }

    // MARK: - Debug Row

    #if DEBUG
    @ViewBuilder
    private func debugRow(appState: Bindable<FrameArtState>) -> some View {
        HStack {
            Label("Developer", systemImage: "hammer")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Toggle("Debug Mode", isOn: appState.isDebugMode)
                .labelsHidden()
                .accessibilityIdentifier("debugModeToggle")
        }
    }
    #endif

    // MARK: - Helpers

    /// A labeled section with a title row and content below it.
    @ViewBuilder
    private func labeledPicker<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }
}

// MARK: - Preview

#Preview {
    NavigationStack {
        SettingsView()
            .navigationTitle("Settings")
    }
    .environment(FrameArtState())
    .environment(ArtworkCatalogStore())
}
