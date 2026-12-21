//
//  CADBarItems.swift
//  Stratum CNC
//
//  The tools of the 2D CAD title bar, as in the StratumCAD demo, in one row in the middle: Pan and the
//  shapes to draw, Select, and the tools that change what is drawn, in three groups with only a
//  divider and some spacing between them, and no background. The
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
                CADBarDivider()
                CADSelectButton(model: model)
                CADBarDivider()
                CADModifyButtons(model: model)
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
        HStack(spacing: 0) {
            CADGlyphButton(kind: .pan, title: "Pan", isOn: model.tool == nil) {
                model.tool = nil
            }
            .help("Pan and zoom only")

            ForEach(DrawTool.allCases) { tool in
                CADGlyphButton(kind: tool.glyph, title: tool.title, isOn: model.tool == tool) {
                    model.tool = tool
                }
                .help(tool.title)
            }
        }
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
        HStack(spacing: 0) {
            ForEach(ModifyTool.allCases) { tool in
                CADGlyphButton(kind: tool.glyph, title: tool.title, isOn: model.modifyTool == tool) {
                    model.modifyTool = model.modifyTool == tool ? nil : tool
                }
                .help(tool.help)
            }

            CADGlyphButton(kind: .erase, title: "Delete", isOn: false) {
                model.deleteSelection()
            }
            .disabled(!model.canDeleteSelection)
            .help("Delete the selected objects (Delete key, or Backspace when the command line is empty)")
        }
    }
}
