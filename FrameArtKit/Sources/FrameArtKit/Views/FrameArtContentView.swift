import SwiftUI

/// All-in-one convenience view that wires the gallery, settings, and debug overlay.
///
/// This replicates the standalone FrameArt app behavior. For embedding in a host
/// app, use ``GalleryView`` directly with an `onOpenSettings` callback.
public struct FrameArtContentView: View {
    @Environment(FrameArtState.self) private var appState
    @Environment(AmbientController.self) private var ambientController
    @Environment(HomeKitBridge.self) private var homeKitBridge

    public init() {}

    public var body: some View {
        @Bindable var state = appState

        GalleryView(onOpenSettings: { appState.isShowingSettings = true })
            .overlay(alignment: .topTrailing) {
                #if DEBUG
                if appState.isDebugMode {
                    DebugOverlayView()
                        .padding(40)
                        .focusSection()
                }
                #endif
            }
            .fullScreenCover(isPresented: $state.isShowingSettings) {
                SettingsCoverView()
                    .accessibilityIdentifier("settingsSheet")
            }
            .onChange(of: appState.ambientMode) { _, newMode in
                Task {
                    await ambientController.switchMode(to: newMode)
                }
            }
            .onChange(of: appState.ecoModeEnabled) { _, _ in
                ambientController.ecoModeDidChange()
            }
            .onChange(of: appState.debugLuxOverride) { _, newValue in
                ambientController.updateDebugLux(newValue)
            }
            .onChange(of: appState.debugPresenceOverride) { _, _ in
                ambientController.refreshDebugPresence()
            }
            .onChange(of: appState.selectedRoomName) { _, newRoom in
                ambientController.updateSelectedRoom(newRoom)
            }
            .onChange(of: homeKitBridge.availableSensorRooms) { _, _ in
                // HomeKit discovery finishes asynchronously, often after sensor
                // mode has already started against an empty room list.
                ambientController.sensorRoomsDidChange()
            }
            .onChange(of: appState.minBrightness) { _, _ in
                ambientController.updateBrightnessRange(
                    min: appState.minBrightness.rawValue,
                    max: appState.maxBrightness.rawValue
                )
            }
            .onChange(of: appState.maxBrightness) { _, _ in
                ambientController.updateBrightnessRange(
                    min: appState.minBrightness.rawValue,
                    max: appState.maxBrightness.rawValue
                )
            }
    }
}
