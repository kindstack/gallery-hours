import SwiftUI

// MARK: - Toolbar Button Label

/// A toolbar button label whose title is always visible and never truncated.
///
/// tvOS treats `Label` inside a `ToolbarItem` as a hint rather than a layout:
/// the system picks its own label style, so the title is dropped entirely while
/// the item is unfocused and then squeezed — and ellipsised — into whatever
/// width is left once focus expands the item. The result is a button that reads
/// as a bare glyph until you land on it and as clipped text afterwards.
///
/// Composing the icon and title as a plain `HStack` sidesteps that entirely.
/// There is no `Label` for the system to restyle, and `fixedSize` makes the
/// content refuse to compress below its intrinsic width, so the title renders in
/// full in every focus state.
///
/// - Note: This is for *text-bearing* toolbar buttons only, such as Settings
///   Gallery's "Done" and Settings, and Manage Gallery's "Reset All". tvOS
///   renders a `ToolbarItem`'s icon at a fixed size no matter what font is
///   requested, so an icon-only button that's meant to fill its button
///   can't live in a toolbar — every button here reads better as text alone.
///
/// ```swift
/// ToolbarItem(placement: .cancellationAction) {
///     Button { dismiss() } label: {
///         ToolbarButtonLabel("Done")
///     }
/// }
/// ```
struct ToolbarButtonLabel: View {

    // MARK: Properties

    /// The button title, always rendered in full.
    private let title: String

    /// Optional SF Symbol name shown ahead of the title.
    private let systemImage: String?

    // MARK: Initializers

    /// Creates a toolbar label with an icon and a title.
    ///
    /// - Parameters:
    ///   - title: The text shown on the button.
    ///   - systemImage: SF Symbol name rendered before the title. Pass `nil` for
    ///     a text-only button.
    init(_ title: String, systemImage: String? = nil) {
        self.title = title
        self.systemImage = systemImage
    }

    // MARK: Body

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title3)
                    .imageScale(.large)
            }

            Text(title)
                .lineLimit(1)
        }
        // Refuses the horizontal compression tvOS applies when it packs toolbar
        // items, which is what produced the truncated titles.
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

// MARK: - Preview

#Preview {
    NavigationStack {
        Color.black
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {} label: { ToolbarButtonLabel("Done") }
                }
            }
    }
}
