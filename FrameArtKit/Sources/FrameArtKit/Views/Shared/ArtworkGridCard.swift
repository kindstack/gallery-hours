import SwiftUI

// MARK: - Artwork Grid Metrics

/// Shared geometry for every artwork grid in the app.
///
/// Manage Gallery is the only grid today, but tile geometry is kept here rather
/// than inline so any future grid inherits the same sizing instead of drifting
/// into a second, slightly different look.
enum ArtworkGridMetrics {

    /// Adaptive columns sized so tiles stay large enough to judge a painting by.
    static let columns = [
        GridItem(.adaptive(minimum: 300, maximum: 400), spacing: 40)
    ]

    /// Vertical spacing between grid rows.
    ///
    /// Wider than the column spacing because captions sit beneath each tile and
    /// need clear separation from the row below.
    static let rowSpacing: CGFloat = 48

    /// Height of the thumbnail area inside a card.
    static let thumbnailHeight: CGFloat = 220

    /// Inset around the grid content.
    static let contentPadding: CGFloat = 60
}

// MARK: - Artwork Grid Card

/// A focusable artwork tile with its caption rendered beneath the card.
///
/// The thumbnail is the *only* thing inside the `.card` button. tvOS clips a
/// card's label to a rounded rectangle, so text placed inside gets sliced by the
/// corner radius — the closer a line runs to a corner, the more of it vanishes.
/// Apple's own TV layouts put the caption below the card for this reason.
///
/// Callers supply a badge overlay for the tile's top-trailing corner, such as
/// Manage Gallery's enabled/disabled marker.
///
/// - Note: Apply focus-driven modifiers such as `onPlayPauseCommand` to this
///   view; they route to the card button in its subtree.
struct ArtworkGridCard<Badge: View>: View {

    // MARK: Properties

    /// The artwork represented by this tile.
    let artwork: Artwork

    /// Invoked when the card is selected with the Siri Remote.
    let action: () -> Void

    /// Overlay drawn in the thumbnail's top-trailing corner.
    @ViewBuilder let badge: () -> Badge

    // MARK: Initializer

    /// Creates an artwork tile.
    ///
    /// - Parameters:
    ///   - artwork: The artwork to render.
    ///   - action: Selection handler invoked on click.
    ///   - badge: Status overlay for the thumbnail's top-trailing corner.
    init(
        artwork: Artwork,
        action: @escaping () -> Void,
        @ViewBuilder badge: @escaping () -> Badge = { EmptyView() }
    ) {
        self.artwork = artwork
        self.action = action
        self.badge = badge
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: action) {
                ArtworkThumbnailView(artwork: artwork)
                    .frame(height: ArtworkGridMetrics.thumbnailHeight)
                    .clipped()
                    .overlay(alignment: .topTrailing) { badge() }
            }
            .buttonStyle(.card)
            .accessibilityLabel("\(artwork.title) by \(artwork.artist)")

            caption
        }
    }

    // MARK: - Subviews

    /// Title and artist rendered below the card.
    ///
    /// The title reserves two lines so every tile in a row shares a baseline and
    /// long titles stay readable instead of collapsing to a single ellipsis.
    private var caption: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(artwork.title)
                .font(.callout)
                .fontWeight(.medium)
                .foregroundStyle(.primary)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)

            Text(artwork.artist)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .accessibilityHidden(true)
    }
}

// MARK: - Artwork Grid Badge

/// The circular status icon drawn in a tile's top-trailing corner.
///
/// Every tile status marker routes through this one view so icon size, padding,
/// and backing material stay identical rather than drifting into several
/// slightly different badges.
struct ArtworkGridBadge: View {

    // MARK: Properties

    /// SF Symbol name shown at the center of the badge.
    let systemImage: String

    /// Tint applied to the symbol.
    let tint: Color

    // MARK: Body

    var body: some View {
        Image(systemName: systemImage)
            .font(.title3)
            .foregroundStyle(tint)
            .padding(10)
            .background(
                Circle()
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
            )
            .padding(8)
    }
}
