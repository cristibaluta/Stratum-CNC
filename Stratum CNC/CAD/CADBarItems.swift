//
//  CADBarItems.swift
//  Stratum CNC
//
//  The tools of the 2D CAD title bar, as in the StratumCAD demo, in one row in the middle: Pan and the
//  shapes to draw, then Select and the tools that change what is drawn. The
//  icons are drawn in code after the AutoCAD ribbon (`CADGlyphs.swift`).
//

import SwiftUI

struct CADBarItems: ToolbarContent {

    let model: CADModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 14) {
                CADToolPicker(model: model)
                CADSelectModifyButtons(model: model)
            }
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
        .padding(2)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
    }
}

/// The Select tool, and the tools that change objects that are already drawn, all in a row.
private struct CADSelectModifyButtons: View {

    @ObservedObject var model: CADModel

    var body: some View {
        HStack(spacing: 0) {
            CADGlyphButton(kind: .select, title: "Select", isOn: model.selecting) {
                model.selecting.toggle()
            }
            .help("Click an object, or click empty space twice for a rectangle")

            Divider()
                .frame(height: 18)
                .padding(.horizontal, 3)

            // Every tool that changes drawn objects, side by side
            ForEach(ModifyTool.allCases) { tool in
                CADGlyphButton(kind: tool.glyph, title: tool.title, isOn: model.modifyTool == tool) {
                    model.modifyTool = model.modifyTool == tool ? nil : tool
                }
                .help(tool.help)
            }
        }
        .padding(2)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
    }
}
