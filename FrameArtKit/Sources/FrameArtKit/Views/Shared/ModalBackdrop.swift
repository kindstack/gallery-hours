import SwiftUI

// MARK: - Modal Backdrop

/// A dimmed, blurred surface placed behind UI presented over the live gallery.
///
/// ``GalleryView`` keeps rendering full-screen artwork underneath modally
/// presented chrome. Since the settings screens have no background of
/// their own, a bright painting shows straight through them — and translucent
/// tvOS controls, secondary label colours, and focus rings all but vanish against
/// it when read from across a room.
///
/// The backdrop combines two layers deliberately. The material blurs the artwork
/// so it reads as depth rather than clutter, and the black scrim over it
/// guarantees a predictable contrast floor even when the piece behind is
/// near-white. Relying on the material alone would leave legibility at the mercy
/// of whatever happens to be hanging.
struct ModalBackdrop: ViewModifier {

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Rectangle()
                        .fill(.regularMaterial)
                        // The gallery is always a dark-room UI; without this the
                        // material adapts to the system appearance and can render
                        // as a bright panel behind white text.
                        .environment(\.colorScheme, .dark)

                    Color.black.opacity(0.55)
                }
                .ignoresSafeArea()
            }
    }
}

extension View {

    /// Places a dimmed, blurred backdrop behind this view.
    ///
    /// Apply this to screens presented over the gallery — settings and anything
    /// pushed from it — so their text and controls stay legible regardless of
    /// the artwork on display.
    ///
    /// - Returns: The view with a ``ModalBackdrop`` behind it.
    func modalBackdrop() -> some View {
        modifier(ModalBackdrop())
    }
}
