import SwiftUI

// MARK: - Frame Overlay View

/// A museum-quality picture frame rendered entirely with SwiftUI drawing primitives.
///
/// `FrameOverlayView` draws a realistic frame effect using layered rectangles,
/// linear gradients, and inner shadows. It supports three visual styles — classic
/// wood, modern minimal, and ornate gold — and is designed to be overlaid on
/// an artwork container.
///
/// The view sizes itself to its parent container. Apply `.ignoresSafeArea()`
/// at the callsite when edge-to-edge rendering is desired (e.g. fill mode).
struct FrameOverlayView: View {

    /// The frame style to render.
    let style: FrameStyle

    var body: some View {
        switch style {
        case .none:
            EmptyView()
        case .classic:
            classicFrame
        case .modern:
            modernFrame
        case .ornate:
            ornateFrame
        }
    }

    // MARK: - Classic Frame

    /// A warm wood-toned frame with layered bevels simulating real wood grain.
    private var classicFrame: some View {
        let width: CGFloat = 50
        let innerBevel: CGFloat = 6

        return ZStack {
            // Outer frame body — warm wood gradient
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 0.45, green: 0.28, blue: 0.15),
                            Color(red: 0.55, green: 0.35, blue: 0.18),
                            Color(red: 0.42, green: 0.25, blue: 0.12),
                            Color(red: 0.50, green: 0.32, blue: 0.16),
                            Color(red: 0.38, green: 0.22, blue: 0.10),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: width
                )

            // Outer highlight edge — simulates light catching the top/left bevel
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.25),
                            Color.clear,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2
                )

            // Inner bevel — darker step-down where frame meets artwork
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 0.25, green: 0.14, blue: 0.06),
                            Color(red: 0.30, green: 0.18, blue: 0.08),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: innerBevel
                )
                .padding(width - innerBevel)

            // Inner shadow — depth where image meets frame
            innerShadow(inset: width)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Modern Frame

    /// A sleek, minimal dark frame with a thin profile and subtle shadow.
    private var modernFrame: some View {
        let width: CGFloat = 24

        return ZStack {
            // Matte black/charcoal body
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(white: 0.12),
                            Color(white: 0.08),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: width
                )

            // Subtle outer highlight — very faint top edge catch
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.08),
                            Color.clear,
                            Color.clear,
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )

            // Inner shadow
            innerShadow(inset: width)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Ornate Frame

    /// A wider decorative gold-toned frame with inner and outer bevels.
    private var ornateFrame: some View {
        let width: CGFloat = 70
        let outerBevel: CGFloat = 8
        let innerBevel: CGFloat = 10

        return ZStack {
            // Outer bevel — dark gold edge
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 0.55, green: 0.42, blue: 0.18),
                            Color(red: 0.45, green: 0.34, blue: 0.12),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: width
                )

            // Mid-frame gold body with richer gradient
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 0.78, green: 0.65, blue: 0.30),
                            Color(red: 0.72, green: 0.58, blue: 0.22),
                            Color(red: 0.82, green: 0.70, blue: 0.35),
                            Color(red: 0.68, green: 0.55, blue: 0.20),
                            Color(red: 0.75, green: 0.62, blue: 0.28),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: width - outerBevel * 2
                )
                .padding(outerBevel)

            // Decorative ridge — a thin bright line in the mid-frame
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 0.92, green: 0.82, blue: 0.50),
                            Color(red: 0.85, green: 0.72, blue: 0.38),
                            Color(red: 0.92, green: 0.82, blue: 0.50),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2
                )
                .padding(width / 2 - 1)

            // Outer highlight — light catch on top-left
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.30),
                            Color.clear,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.5
                )

            // Inner bevel — darker step-down toward the artwork
            Rectangle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 0.40, green: 0.30, blue: 0.10),
                            Color(red: 0.50, green: 0.38, blue: 0.14),
                        ],
                        startPoint: .bottomTrailing,
                        endPoint: .topLeading
                    ),
                    lineWidth: innerBevel
                )
                .padding(width - innerBevel)

            // Inner shadow
            innerShadow(inset: width)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Inner Shadow

    /// Renders a soft inner shadow at the boundary where the artwork meets the frame.
    ///
    /// This creates the depth illusion of recessed artwork sitting inside the frame cavity.
    ///
    /// - Parameter inset: The frame width (shadow is drawn just inside this boundary).
    private func innerShadow(inset: CGFloat) -> some View {
        Rectangle()
            .fill(.clear)
            .overlay(
                Rectangle()
                    .stroke(Color.black.opacity(0.55), lineWidth: 10)
                    .blur(radius: 8)
                    .padding(inset - 5)
            )
            .allowsHitTesting(false)
    }
}

// MARK: - Preview

#Preview("Classic") {
    ZStack {
        Color(red: 0.2, green: 0.3, blue: 0.4)
        FrameOverlayView(style: .classic)
    }
    .ignoresSafeArea()
}

#Preview("Modern") {
    ZStack {
        Color(red: 0.2, green: 0.3, blue: 0.4)
        FrameOverlayView(style: .modern)
    }
    .ignoresSafeArea()
}

#Preview("Ornate") {
    ZStack {
        Color(red: 0.2, green: 0.3, blue: 0.4)
        FrameOverlayView(style: .ornate)
    }
    .ignoresSafeArea()
}
