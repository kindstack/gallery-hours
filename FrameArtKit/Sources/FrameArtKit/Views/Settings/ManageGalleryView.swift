import FrameArtCore
import SwiftUI

// MARK: - Manage Gallery View

/// Settings screen where users scroll through all artworks and toggle them on or off.
///
/// `ManageGalleryView` displays the shared resolved catalog in a scrollable list
/// sorted alphabetically by title,
/// and lets the user enable or disable individual artworks for the display
/// rotation. Disabled artworks are tracked via ``FrameArtState/disabledArtworkIDs``
/// and appear dimmed in the list.
///
/// ## Catalog Loading
///
/// The shared ``ArtworkCatalogStore`` publishes the downloaded or cached
/// artwork-source configuration.
///
/// Cards render ``Artwork/thumbnail`` — a ~600 px museum derivative — rather
/// than the full-resolution original. The originals are 2–18 MB and decode to
/// 20–50 MB of bitmap apiece, so a screenful of cards backed by originals cost
/// roughly 500 MB of transient memory on a device that has 2–4 GB in total.
///
/// ## Choosing What Hangs Now
///
/// Clicking a tile toggles whether it is in the rotation; pressing Play/Pause
/// hangs it immediately and returns to the gallery. That second gesture is what
/// the old standalone Browse screen existed for — it showed the same catalog on
/// the same tiles one click earlier in the same flow, so it was folded in here
/// rather than kept as a duplicate screen.
///
/// ## tvOS Design
///
/// Each card is a focusable `Button` using `.card` style so the tvOS focus
/// engine can highlight and select cards via the Siri Remote.
struct ManageGalleryView: View {

    // MARK: Environment

    @Environment(FrameArtState.self) private var appState
    @Environment(ArtworkCatalogStore.self) private var catalogStore

    /// All currently resolved artworks, sorted alphabetically by title.
    private var artworks: [Artwork] {
        catalogStore.artworks.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            artworkGrid
        }
        .navigationTitle("Manage Gallery")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                resetAllButton
            }
        }
    }

    // MARK: - Header Bar

    /// Displays a summary showing how many artworks are currently enabled,
    /// placed above the scroll view to avoid overlap with focused grid items.
    private var headerBar: some View {
        let enabledCount = artworks.filter { appState.isArtworkEnabled($0) }.count
        let totalCount = artworks.count

        return VStack(alignment: .leading, spacing: 4) {
            Label(
                "\(enabledCount) of \(totalCount) artworks enabled",
                systemImage: "photo.stack"
            )
            .font(.headline)

            Text("Click a piece to include or exclude it · Press Play/Pause to hang it now")
                .font(.caption)
        }
        .foregroundStyle(.secondary)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, ArtworkGridMetrics.contentPadding)
    }

    // MARK: - Artwork Grid

    /// The main scrollable grid containing one toggleable card per artwork.
    @ViewBuilder
    private var artworkGrid: some View {
        if let loadError = catalogStore.loadError {
            Label(loadError, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if artworks.isEmpty {
            Label("Loading artworks…", systemImage: "hourglass")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(
                    columns: ArtworkGridMetrics.columns,
                    spacing: ArtworkGridMetrics.rowSpacing
                ) {
                    ForEach(artworks) { artwork in
                        artworkCard(artwork)
                    }
                }
                .padding(.horizontal, ArtworkGridMetrics.contentPadding)
                .padding(.vertical, 20)
            }
        }
    }

    // MARK: - Artwork Card

    /// A grid card with thumbnail, caption, and an enabled/disabled overlay.
    ///
    /// Clicking the card toggles the artwork's enabled state via
    /// ``FrameArtState/toggleArtworkEnabled(_:)``. Disabled artworks appear
    /// dimmed. Pressing Play/Pause hangs the piece immediately via
    /// ``FrameArtState/displayArtwork(_:)``, which also dismisses settings so
    /// the choice is visible straight away.
    ///
    /// - Parameter artwork: The artwork to display.
    /// - Returns: A focusable card button for the tvOS focus engine.
    private func artworkCard(_ artwork: Artwork) -> some View {
        let isEnabled = appState.isArtworkEnabled(artwork)

        return ArtworkGridCard(artwork: artwork) {
            appState.toggleArtworkEnabled(artwork)
        } badge: {
            ArtworkGridBadge(
                systemImage: isEnabled ? "checkmark.circle.fill" : "xmark.circle.fill",
                tint: isEnabled ? .green : .red
            )
        }
        .opacity(isEnabled ? 1.0 : 0.5)
        .onPlayPauseCommand {
            appState.displayArtwork(artwork)
        }
        .accessibilityValue(isEnabled ? "Enabled" : "Disabled")
        .accessibilityHint("Toggles whether this artwork appears in the rotation. Press Play or Pause to hang it now.")
    }

    // MARK: - Reset All Button

    /// Toolbar button that re-enables all artworks by clearing ``FrameArtState/disabledArtworkIDs``.
    private var resetAllButton: some View {
        Button {
            resetAllArtworks()
        } label: {
            ToolbarButtonLabel("Reset All")
        }
    }

    // MARK: - Actions

    /// Clears all disabled artwork URLs, re-enabling every artwork.
    ///
    /// Uses ``FrameArtState/resetAllDisabledArtworks()`` to ensure the change
    /// is persisted to UserDefaults.
    private func resetAllArtworks() {
        appState.resetAllDisabledArtworks()
    }

}

// MARK: - Preview

#Preview {
    NavigationStack {
        ManageGalleryView()
    }
    .environment(FrameArtState())
    .environment(ArtworkCatalogStore())
}
