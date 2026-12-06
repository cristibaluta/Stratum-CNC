//
//  OperationPicker.swift
//  Stratum CNC
//

import SwiftUI
import StratumCAM

/// Chooses what the operation does. Same look as `ToolPicker`.
struct OperationPicker: View {
    @Binding var kind: SC.MachiningOperation.Kind
    /// Shown as a rest operation (see `OperationSettings.isRest`); the picker is disabled then.
    var isRest: Bool = false
    /// Just the field (icon and title), without the label column, for the title section's
    /// compact form. The summary that sits under it in the full form goes to the help.
    var isCompact: Bool = false

    @State private var isPresented = false

    var body: some View {
        if isCompact {
            button
        } else {
            InspectorRow(label: "Operation") {
                button
            }
        }
    }

    private var button: some View {
        Button {
            isPresented.toggle()
        } label: {
            InspectorMenuLabel {
                OperationIcon(kind: kind, isRest: isRest, size: 13)
                    .foregroundStyle(.secondary)
                Text(isRest ? "Rest" : kind.title)
            }
        }
        .buttonStyle(.plain)
        .help(isCompact
              ? [kind.summary, kind.selectionHint].compactMap { $0 }.joined(separator: "\n")
              : (kind.selectionHint ?? "What this operation does"))
        .popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
            OperationGridPickerTwoColumns(selected: kind) { option in
                kind = option
                isPresented = false
            }
        }
    }
}

/// The tooltip-style popover content: every operation, laid out as a grid of
/// 3D icon + label tiles instead of `Menu`'s single vertical list.
/// Used by the operation field (`selected` is the current one) and by the operation list's "+"
/// (nothing is selected there, the choice makes a new operation). The owner closes its popover in `onSelect`.
struct OperationGridPicker: View {
    var selected: SC.MachiningOperation.Kind?
    var onSelect: (SC.MachiningOperation.Kind) -> Void

    @State private var hovered: SC.MachiningOperation.Kind?

    private let width: CGFloat = 440

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(SC.MachiningOperation.Kind.groups.enumerated()), id: \.offset) { index, group in
                if index > 0 {
                    // More air between the groups than between the rows inside one
                    Divider()
                        .padding(.vertical, 24)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(group) { option in
                        row(for: option)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: width)
    }

    private func row(for option: SC.MachiningOperation.Kind) -> some View {
        let isSelected = option == selected

        return Button {
            onSelect(option)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                // As tall as the three lines of text beside it (title and a two-line summary).
                OperationIcon3D(kind: option, size: 56, isSelected: isSelected)

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)

                    Text(option.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowBackground(isSelected: isSelected, isHovered: hovered == option))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovered = inside ? option : (hovered == option ? nil : hovered)
        }
    }

    private func rowBackground(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected {
            return Color.accentColor.opacity(0.15)
        }
        return isHovered ? Color.primary.opacity(0.06) : Color.clear
    }
}

#Preview {
    @Previewable @State var kind = SC.MachiningOperation.Kind.contour
    OperationPicker(kind: $kind)
        .padding()
}
