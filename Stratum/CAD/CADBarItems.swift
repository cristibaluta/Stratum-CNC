//
//  CADBarItems.swift
//  Stratum CNC
//
//  The tools of the 2D CAD title bar, as in the StratumCAD demo, in one row in the middle: Pan and the
//  shapes to draw, Select, the tools that change what is drawn, and the constraints and dimensions (one
//  submenu), in four groups with only a divider and some spacing between them, and no background. Related tools share one
//  button: its icon picks a tool and its triangle opens them in a popover without animation (`instantPopover`). The
//  icons are drawn in code after the AutoCAD ribbon (`CADGlyphs.swift`). The Parameters button is at
//  the right end of the bar (`CADParametersView.swift`).
//

import SwiftUI

struct CADBarItems: ToolbarContent {

    let model: CADModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 12) {
                CADToolPicker(model: model)
                Spacer().frame(width: 24)
                CADSelectButton(model: model)
                CADBarDivider()
                CADModifyButtons(model: model)
                CADBarDivider()
                CADConstraintButtons(model: model)
            }
        }
        // At the right end of the title bar
        ToolbarItem(placement: .primaryAction) {
            CADParametersButton(model: model)
        }
    }
}

/// Pan, or one of the shapes. Click on the canvas draws the picked shape.
private struct CADToolPicker: View {

    @ObservedObject var model: CADModel

    var body: some View {
        HStack(spacing: 8) {
            CADGlyphButton(kind: .pan, title: "Pan", isOn: model.tool == nil) {
                model.tool = nil
            }
            .help("Pan and zoom only")

            button(for: .point)

            CADGroupButton(items: group(CADToolPicker.lineTools))

            button(for: .rectangle)
            button(for: .circle)

            CADGroupButton(name: "Arc", items: group(CADToolPicker.arcTools))

            CADGroupButton(items: group(CADToolPicker.groupedTools))
        }
    }

    /// The tools of each submenu, in the order of its rows.
    private static let lineTools: [DrawTool] = [.line, .polyline, .spline]
    private static let arcTools: [DrawTool] = [.arcThreePoints, .arcStartCenterEnd, .arcCenterStartEnd]
    private static let groupedTools: [DrawTool] = [.polygon, .gear, .slot]

    private func button(for tool: DrawTool) -> some View {
        CADGlyphButton(kind: tool.glyph, title: tool.title, isOn: model.tool == tool) {
            model.tool = tool
        }
        .help(tool.title)
    }

    private func group(_ tools: [DrawTool]) -> [CADGroupItem] {
        tools.map { tool in
            CADGroupItem(kind: tool.glyph, title: tool.title, isOn: model.tool == tool) {
                model.tool = tool
            }
        }
    }
}

/// One tool of a submenu.
private struct CADGroupItem {

    let kind: CADGlyphKind
    let title: String
    let isOn: Bool
    let pick: () -> Void
}

/// One button for the tools of a submenu. It shows the one that is in use, or was picked last: a click
/// on the icon picks that tool, and a click on the small triangle in the corner opens the submenu.
private struct CADGroupButton: View {

    /// What the tooltip calls the group; nil lists the names of its tools.
    var name: String?
    let items: [CADGroupItem]

    @State private var isShowing = false
    @State private var lastPicked: CADGlyphKind?

    private var active: CADGroupItem? {
        items.first { $0.isOn }
    }

    private var shown: CADGroupItem {
        active ?? items.first { $0.kind == lastPicked } ?? items[0]
    }

    private var title: String {
        let tools = items.map(\.title).joined(separator: ", ")
        guard let name else {
            return tools
        }
        return "\(name): \(tools)"
    }

    var body: some View {
        CADGlyphButton(kind: shown.kind, title: shown.title, isOn: active != nil) {
            pick(shown)
        }
        .help(shown.title)
        .overlay(alignment: .bottomTrailing) {
            arrowButton
        }
        .instantPopover(isPresented: $isShowing) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items, id: \.kind) { item in
                    CADGroupRow(item: item) {
                        pick(item)
                        isShowing = false
                    }
                }
            }
            .padding(6)
            .frame(width: 200)
        }
    }

    /// The triangle, with an area around it that is large enough to click.
    private var arrowButton: some View {
        Button {
            isShowing.toggle()
        } label: {
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 6))
                .foregroundStyle(.secondary)
                .padding(2)
                .frame(width: 15, height: 15, alignment: .bottomTrailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel("Show " + title)
    }

    private func pick(_ item: CADGroupItem) {
        lastPicked = item.kind
        item.pick()
    }
}

/// One tool in a submenu: its glyph and its name.
private struct CADGroupRow: View {

    let item: CADGroupItem
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                CADGlyph(kind: item.kind)
                Text(item.title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(fill, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            isHovered = inside
        }
    }

    private var fill: Color {
        if item.isOn {
            return Color.accentColor.opacity(0.35)
        }
        return isHovered ? Color.primary.opacity(0.1) : Color.clear
    }
}

/// A thin line between the groups of tools.
private struct CADBarDivider: View {

    var body: some View {
        Divider()
            .frame(height: 24)
    }
}

/// The Select tool.
private struct CADSelectButton: View {

    @ObservedObject var model: CADModel

    var body: some View {
        CADGlyphButton(kind: .select, title: "Select", isOn: model.selecting) {
            model.selecting.toggle()
        }
        .help("Click an object, or click empty space twice for a rectangle")
    }
}

/// The tools that change objects that are already drawn, all in a row.
private struct CADModifyButtons: View {

    @ObservedObject var model: CADModel

    var body: some View {
        HStack(spacing: 8) {
            ForEach([ModifyTool.move, .copy, .rotate, .scale, .mirror]) { tool in
                button(for: tool)
            }

            CADGroupButton(items: group([.circularPattern, .rectangularPattern]))

            button(for: .offset)

            CADGroupButton(items: group([.trim, .extend]))
            CADGroupButton(items: group([.fillet, .chamfer]))

            CADGlyphButton(kind: .erase, title: "Delete", isOn: false) {
                model.deleteSelection()
            }
            .disabled(!model.canDeleteSelection)
            .help("Delete the selected objects (Delete key, or Backspace when the command line is empty)")
        }
    }

    private func button(for tool: ModifyTool) -> some View {
        CADGlyphButton(kind: tool.glyph, title: tool.title, isOn: model.modifyTool == tool) {
            pick(tool)
        }
        .help(tool.help)
    }

    private func group(_ tools: [ModifyTool]) -> [CADGroupItem] {
        tools.map { tool in
            CADGroupItem(kind: tool.glyph, title: tool.title, isOn: model.modifyTool == tool) {
                pick(tool)
            }
        }
    }

    /// Picking the tool that is in use turns it off.
    private func pick(_ tool: ModifyTool) {
        model.modifyTool = model.modifyTool == tool ? nil : tool
    }
}

/// The constraint tools: the geometric constraints and the dimensions, all in one submenu so the bar fits
/// narrow windows.
private struct CADConstraintButtons: View {

    @ObservedObject var model: CADModel

    var body: some View {
        CADGroupButton(items: group(ConstraintTool.geometric + ConstraintTool.dimensions))
    }

    private func group(_ tools: [ConstraintTool]) -> [CADGroupItem] {
        tools.map { tool in
            CADGroupItem(kind: tool.glyph, title: tool.title, isOn: model.constraintTool == tool) {
                pick(tool)
            }
        }
    }

    /// Picking the tool that is in use turns it off.
    private func pick(_ tool: ConstraintTool) {
        model.constraintTool = model.constraintTool == tool ? nil : tool
    }
}
