import SwiftUI

// MARK: - Settings Cover View

/// The modal container that presents ``SettingsView`` over the live gallery.
///
/// Clicking the Siri Remote anywhere on the artwork opens this screen. It owns
/// the navigation chrome that the modal needs — a stack for Manage Gallery and
/// Sensor Setup to push onto, a title, a Done button, and the backdrop that
/// keeps text legible over whatever painting is hanging behind it — leaving
/// ``SettingsView`` itself embeddable in a host app's own navigation.
///
/// ## Design
///
/// There is deliberately no separate "browse" screen in front of this one.
/// Browsing showed the same catalog as Settings → Manage Gallery on the same
/// tiles, so the only thing the extra screen contributed was a click between
/// the viewer and every setting. Choosing a specific piece is now a swipe
/// left/right on the gallery, or Play/Pause on a tile in Manage Gallery.
struct SettingsCoverView: View {

    // MARK: Environment

    @Environment(FrameArtState.self) private var appState

    // MARK: Body

    var body: some View {
        NavigationStack {
            SettingsView()
                .navigationTitle("Settings")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            appState.isShowingSettings = false
                        } label: {
                            ToolbarButtonLabel("Done")
                        }
                        .accessibilityIdentifier("settingsDoneButton")
                    }
                }
        }
        // The gallery keeps rendering artwork behind this cover; without a
        // backdrop settings and every screen pushed from it (Manage Gallery,
        // Sensor Setup) sit directly on top of a full-screen painting.
        .modalBackdrop()
    }
}

// MARK: - Preview

#Preview {
    SettingsCoverView()
        .environment(FrameArtState())
        .environment(ArtworkCatalogStore())
}
