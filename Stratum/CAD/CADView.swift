//
//  CADView.swift
//  Stratum CNC
//
//  The 2D CAD screen: the shared Metal canvas locked in 2D (`CADCanvas`) with the legend at its
//  bottom-left, where the other canvases have theirs, the options of the picked shape tool at its
//  top-left and the cursor position and zoom buttons at its bottom-right. The tools themselves are in the title bar
//  (`CADBarItems`). Drag pans, the scroll wheel zooms towards the cursor. The constraints of the drawing
//  are badges over the canvas (`CADConstraintsOverlay`): click one to select it, Delete to remove it.
//

import SwiftUI

struct CADView: View {

    @ObservedObject var model: CADModel

    var body: some View {
        #if os(macOS)
        CADCanvas(model: model)
            .onDeleteCommand {
                model.deleteSelection()
            }
            .background {
                CADEscapeShortcut(model: model)
            }
            .overlay {
                CADConstraintsOverlay(model: model)
            }
            .overlay(alignment: .top) {
                if let message = model.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .padding(10)
                        .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
                        .padding()
                }
            }
            .overlay {
                CADCornerOverlay(model: model)
            }
            .overlay(alignment: .topLeading) {
                if let tool = model.tool {
                    if !tool.isArc {
                        CADToolPanel(model: model, tool: tool)
                            .padding(12)
                    }
                } else if let constraintTool = model.constraintTool {
                    CADConstraintPanel(model: model, tool: constraintTool)
                        .padding(12)
                } else if model.selecting || model.modifyTool != nil {
                    CADSelectPanel(model: model)
                        .padding(12)
                }
            }
            .overlay(alignment: .bottom) {
                CADCommandLine(model: model)
                    .padding(12)
            }
            .overlay(alignment: .bottomLeading) {
                CADLayersOverlay(model: model)
                    .padding(12)
            }
            .overlay(alignment: .bottomTrailing) {
                VStack(alignment: .trailing, spacing: 8) {
                    CADStatusReadout(model: model)

                    HStack(spacing: 8) {
                        Button {
                            model.resetView()
                        } label: {
                            Image(systemName: "scope")
                        }
                        .buttonStyle(.bordered)
                        .help("Center the view on the origin")

                        CanvasZoomButton(zoomModel: model.zoomModel)
                    }
                }
                .padding(12)
            }
        #else
        Text("The 2D CAD canvas is available on macOS.")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }
}

#if os(macOS)
/// An invisible button that only carries the Escape key, for every tool (see `CADModel.escape`).
private struct CADEscapeShortcut: View {

    @ObservedObject var model: CADModel

    var body: some View {
        Button("Escape") {
            model.escape()
        }
        .keyboardShortcut(.cancelAction)
        // While a dimension is typed, Escape closes its editor
        .disabled(model.editingDimension != nil)
        .opacity(0)
        .accessibilityHidden(true)
    }
}
#endif
