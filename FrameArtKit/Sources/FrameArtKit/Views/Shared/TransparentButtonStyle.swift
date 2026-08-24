import SwiftUI

// MARK: - Transparent Button Style

/// A button style that renders only the label with no tvOS system chrome.
///
/// The default tvOS button styles — including `.plain` — still draw an opaque
/// background card when the button takes focus. This style strips all system
/// decoration, leaving the label to render exactly what it declares and nothing
/// else. The button stays focusable, so callers remain free to draw their own
/// focus treatment.
///
/// Used by the gallery's invisible full-screen select target and by
/// ``OptionPicker``, which draws its own selection and focus capsules.
struct TransparentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
