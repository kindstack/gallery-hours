import SwiftUI

// MARK: - Option Picker

/// A row of mutually exclusive options that only changes value when clicked.
///
/// This exists because tvOS's segmented picker (`UISegmentedControl`, which
/// `.pickerStyle(.segmented)` wraps) commits its selection as focus moves. On a
/// grid of settings that makes simply *crossing* a control destructive: sliding
/// the Siri Remote from the left column to the right column drags the Dimmest
/// brightness, the frame style, and the rotation interval along with it, and
/// there is no way to look at an option without also choosing it.
///
/// Here focus and selection are separate concerns. Moving across the row only
/// highlights; clicking commits. Every option stays visible at once, so the
/// control still reads as a segmented row rather than a screen you must push
/// into and come back from.
///
/// ## Appearance
///
/// The row mirrors the tvOS segmented look it replaces: a rounded container,
/// a subtly filled capsule marking the current selection, and a white capsule
/// with dark text for whichever option holds focus. Selection and focus are
/// deliberately drawn differently — a viewer scanning options needs to see
/// both "what is set" and "what I am about to set".
///
/// ## Usage
///
/// ```swift
/// OptionPicker(
///     "Frame",
///     options: FrameStyle.allCases,
///     selection: $appState.frameStyle
/// ) { $0.rawValue }
/// ```
struct OptionPicker<Value: Hashable>: View {

    // MARK: Properties

    /// Accessibility label describing what the row selects.
    private let label: String

    /// Every option offered, in display order.
    private let options: [Value]

    /// The bound selection, written only on click.
    @Binding private var selection: Value

    /// Produces the visible title for an option.
    private let title: (Value) -> String

    // MARK: Focus

    /// The option currently holding focus, if any.
    ///
    /// Tracked separately from ``selection`` — that separation is the entire
    /// point of this control.
    @FocusState private var focusedOption: Value?

    // MARK: Initializer

    /// Creates an option row.
    ///
    /// - Parameters:
    ///   - label: Accessibility label for the row as a whole.
    ///   - options: The options to offer, in display order.
    ///   - selection: The bound value, updated only when an option is clicked.
    ///   - title: Produces the visible title for each option.
    init(
        _ label: String,
        options: [Value],
        selection: Binding<Value>,
        title: @escaping (Value) -> String
    ) {
        self.label = label
        self.options = options
        self._selection = selection
        self.title = title
    }

    // MARK: Body

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                optionButton(option)
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityValue(title(selection))
    }

    // MARK: - Subviews

    /// A single option, focusable but inert until clicked.
    private func optionButton(_ option: Value) -> some View {
        let isSelected = option == selection
        let isFocused = focusedOption == option

        return Button {
            selection = option
        } label: {
            Text(title(option))
                .font(.callout)
                .fontWeight(isSelected ? .semibold : .regular)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(foreground(isSelected: isSelected, isFocused: isFocused))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(fill(isSelected: isSelected, isFocused: isFocused))
                )
        }
        // Even `.plain` draws an opaque focus card on tvOS, which would sit on
        // top of the capsule drawn above.
        .buttonStyle(TransparentButtonStyle())
        .focused($focusedOption, equals: option)
        .scaleEffect(isFocused ? 1.06 : 1.0)
        .animation(.snappy(duration: 0.18), value: isFocused)
        .animation(.snappy(duration: 0.18), value: isSelected)
        .accessibilityLabel(title(option))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Styling

    /// Background for an option capsule.
    ///
    /// Focus wins over selection: the viewer needs to see where the remote is
    /// pointing more urgently than what is already set, and the bold weight
    /// still marks the selection underneath.
    private func fill(isSelected: Bool, isFocused: Bool) -> AnyShapeStyle {
        if isFocused {
            AnyShapeStyle(.white)
        } else if isSelected {
            AnyShapeStyle(.white.opacity(0.18))
        } else {
            AnyShapeStyle(.clear)
        }
    }

    /// Foreground matching ``fill(isSelected:isFocused:)``.
    private func foreground(isSelected: Bool, isFocused: Bool) -> AnyShapeStyle {
        if isFocused {
            AnyShapeStyle(.black)
        } else if isSelected {
            AnyShapeStyle(.primary)
        } else {
            AnyShapeStyle(.secondary)
        }
    }
}

// MARK: - Convenience

extension OptionPicker where Value: RawRepresentable, Value.RawValue == String {

    /// Creates an option row titled by each option's raw value.
    ///
    /// - Parameters:
    ///   - label: Accessibility label for the row as a whole.
    ///   - options: The options to offer, in display order.
    ///   - selection: The bound value, updated only when an option is clicked.
    init(_ label: String, options: [Value], selection: Binding<Value>) {
        self.init(label, options: options, selection: selection) { $0.rawValue }
    }
}

// MARK: - Preview

#Preview {
    @Previewable @State var style: FrameStyle = .classic

    return VStack(alignment: .leading, spacing: 12) {
        Text("Frame")
            .font(.caption)
            .foregroundStyle(.secondary)

        OptionPicker("Frame", options: FrameStyle.allCases, selection: $style)
    }
    .padding(60)
}
