//
//  WorkspacePicker.swift
//  Stratum CNC
//
//  What the workspace switcher in the title bar (`WorkspaceBar`) shows: the icon of a workspace,
//  and the popover's list of them all with an icon and a short description. Same look as the
//  operation picker's popover (`OperationGridPickerTwoColumns`).
//

import SwiftUI

/// The icon of a workspace: SF Symbols for Design and Controller, the end mill of the Tools
/// button for Manufacture.
struct WorkspaceIcon: View {

    let workspace: Workspace
    var size: CGFloat = 16

    var body: some View {
        Group {
            switch workspace {
                case .design:
                    Image(systemName: "pencil.and.ruler")
                        .font(.system(size: size))
                case .manufacture:
                    EndMillGlyph(size: size)
                case .controller:
                    Image(systemName: "dial.medium")
                        .font(.system(size: size))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The popover's content: one row per workspace. The owner closes the popover in `onSelect`.
struct WorkspaceList: View {

    let selected: Workspace
    let onSelect: (Workspace) -> Void

    @State private var hovered: Workspace?

    private let width: CGFloat = 330

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Workspace.allCases) { option in
                // The CAM side (Design, Manufacture) and the machine side are set apart
                if option == .controller {
                    Divider()
                        .padding(.vertical, 4)
                }
                row(for: option)
            }
        }
        .padding(10)
        .frame(width: width)
    }

    private func row(for option: Workspace) -> some View {
        let isSelected = option == selected

        return Button {
            onSelect(option)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                WorkspaceIcon(workspace: option, size: 22)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 44, height: 44)
                    .background(iconBackground(isSelected: isSelected))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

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

    private func iconBackground(isSelected: Bool) -> Color {
        isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05)
    }

    private func rowBackground(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected {
            return Color.accentColor.opacity(0.15)
        }
        return isHovered ? Color.primary.opacity(0.06) : Color.clear
    }
}
