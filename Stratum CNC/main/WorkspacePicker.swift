//
//  WorkspacePicker.swift
//  Stratum CNC
//
//  What the workspace switcher in the title bar (`WorkspaceBar`) shows: the icon of a workspace,
//  and the popover's list of them all with an icon and a short description. Same look as the
//  operation picker's popover (`OperationGridPickerTwoColumns`).
//

import SwiftUI

/// The icon of a workspace: a simple glyph of filled shapes in the current foreground color.
/// CAD is a cube, CAM an end mill over its work surface, the Controller a dial.
struct WorkspaceIcon: View {

    let workspace: Workspace
    var size: CGFloat = 16

    var body: some View {
        Canvas { context, canvas in
            let w = canvas.width
            let h = canvas.height

            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: w * x, y: h * y)
            }
            func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
                CGRect(x: w * x, y: h * y, width: w * width, height: h * height)
            }
            func polygon(_ points: [CGPoint]) -> Path {
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                return path
            }

            switch workspace {
                case .design:
                    // An isometric cube: three faces, three tones
                    let top = point(0.5, 0.06)
                    let upperRight = point(0.9, 0.28)
                    let lowerRight = point(0.9, 0.72)
                    let bottom = point(0.5, 0.94)
                    let lowerLeft = point(0.1, 0.72)
                    let upperLeft = point(0.1, 0.28)
                    let center = point(0.5, 0.5)

                    var layer = context
                    layer.opacity = 1
                    layer.fill(polygon([top, upperRight, center, upperLeft]), with: .foreground)
                    layer.opacity = 0.65
                    layer.fill(polygon([upperLeft, center, bottom, lowerLeft]), with: .foreground)
                    layer.opacity = 0.35
                    layer.fill(polygon([center, upperRight, lowerRight, bottom]), with: .foreground)

                case .manufacture:
                    // An end mill: shank, pointed tip, and the surface it cuts
                    context.fill(Path(roundedRect: rect(0.36, 0.04, 0.28, 0.46), cornerRadius: w * 0.04),
                                 with: .foreground)
                    context.fill(polygon([point(0.36, 0.5), point(0.64, 0.5), point(0.5, 0.78)]),
                                 with: .foreground)
                    var layer = context
                    layer.opacity = 0.55
                    layer.fill(Path(roundedRect: rect(0.08, 0.86, 0.84, 0.1), cornerRadius: w * 0.05),
                               with: .foreground)

                case .sketch:
                    // A drafting set: a square outline with a circle inside it
                    var square = Path(roundedRect: rect(0.08, 0.08, 0.84, 0.84), cornerRadius: w * 0.06)
                    square = square.strokedPath(StrokeStyle(lineWidth: w * 0.11))
                    context.fill(square, with: .foreground)
                    context.fill(Path(ellipseIn: rect(0.32, 0.32, 0.36, 0.36)), with: .foreground)

                case .controller:
                    // A dial: a disc with the pointer cut out of it
                    context.fill(Path(ellipseIn: rect(0.04, 0.04, 0.92, 0.92)), with: .foreground)
                    var cut = context
                    cut.blendMode = .clear
                    cut.fill(Path(roundedRect: rect(0.44, 0.14, 0.12, 0.4), cornerRadius: w * 0.06),
                             with: .color(.black))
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
                // The CAM side (Design, Manufacture), the Sketch and the machine side are set apart
                if option == .sketch || option == .controller {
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
                WorkspaceIcon(workspace: option, size: 24)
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
