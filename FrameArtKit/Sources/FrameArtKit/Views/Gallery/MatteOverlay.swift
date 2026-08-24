import SwiftUI

// MARK: - Matte Overlay

/// A decorative digital frame border rendered over artwork.
///
/// `MatteOverlay` draws a coloured border around the full screen to simulate
/// the physical matting used in traditional picture framing. The image stays
/// as large as possible (`.fill`) with the border drawn on top at the edges.
struct MatteOverlay: View {

    /// The matte border style to render.
    let style: MatteStyle

    /// The matte border colour.
    let color: MatteColor

    var body: some View {
        switch style {
        case .none:
            EmptyView()
        case .thin:
            borderOverlay(width: 20)
        case .wide:
            borderOverlay(width: 60)
        case .shadowbox:
            shadowboxOverlay(width: 40)
        }
    }

    @ViewBuilder
    private func borderOverlay(width: CGFloat) -> some View {
        Rectangle()
            .strokeBorder(swiftUIColor, lineWidth: width)
            .ignoresSafeArea()
    }

    @ViewBuilder
    private func shadowboxOverlay(width: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .strokeBorder(swiftUIColor, lineWidth: width)
                .ignoresSafeArea()

            Rectangle()
                .fill(.clear)
                .overlay(
                    Rectangle()
                        .stroke(Color.black.opacity(0.4), lineWidth: 8)
                        .blur(radius: 6)
                        .padding(width - 4)
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private var swiftUIColor: Color {
        switch color {
        case .white: Color.white
        case .black: Color(white: 0.1)
        case .cream: Color(red: 0.98, green: 0.96, blue: 0.90)
        case .gray: Color(white: 0.5)
        }
    }
}
