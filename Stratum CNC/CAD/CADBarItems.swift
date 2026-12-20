//
//  CADBarItems.swift
//  Stratum CNC
//
//  The tools of the 2D CAD title bar, as in the StratumCAD demo: Pan and the shapes to draw in the
//  middle (a segmented picker of icons), Undo and Redo on the right.
//

import SwiftUI

struct CADBarItems: ToolbarContent {

    let model: CADModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            CADToolPicker(model: model)
        }
        ToolbarItem(placement: .primaryAction) {
            CADUndoRedoButtons(model: model)
        }
    }
}

/// Pan, or one of the shapes. Click on the canvas draws the picked shape.
private struct CADToolPicker: View {

    @ObservedObject var model: CADModel

    var body: some View {
        Picker("Tool", selection: $model.tool) {
            Label("Pan", systemImage: "hand.draw")
                .tag(DrawTool?.none)
            ForEach(DrawTool.allCases) { tool in
                Label(tool.title, systemImage: tool.symbol)
                    .tag(DrawTool?.some(tool))
            }
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .help("Pick a shape, then click on the canvas to draw it")
    }
}

private struct CADUndoRedoButtons: View {

    @ObservedObject var model: CADModel

    var body: some View {
        ControlGroup {
            Button {
                Task {
                    await model.undo()
                }
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(!model.canUndo)
            .help("Undo")

            Button {
                Task {
                    await model.redo()
                }
            } label: {
                Label("Redo", systemImage: "arrow.uturn.forward")
            }
            .disabled(!model.canRedo)
            .help("Redo")
        }
    }
}
