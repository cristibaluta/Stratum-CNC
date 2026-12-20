//
//  CADView.swift
//  Stratum CNC
//
//  The 2D CAD screen: a 2D canvas with the legend at its bottom-left, where the other canvases
//  have theirs, and the options of the picked shape tool at its top-left. The tools themselves
//  are in the title bar (`CADBarItems`). Drag pans, the scroll wheel zooms towards the cursor.
//

import SwiftUI

struct CADView: View {

    @ObservedObject var model: CADModel

    var body: some View {
        #if os(macOS)
        CADCanvasView(showsBackground: model.isVisible(.background),
                      documentBatches: model.documentBatches,
                      documentRevision: model.documentRevision,
                      previewChannel: model.previewChannel,
                      resetViewToken: model.resetViewToken,
                      onHover: { point in
                          model.hover(point)
                      },
                      onClick: { point in
                          model.click(point)
                      },
                      onScale: { scale in
                          model.viewPixelSize = scale
                      },
                      onRightClick: {
                          Task {
                              await model.finish()
                          }
                      })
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
            .overlay(alignment: .topLeading) {
                if let tool = model.tool {
                    CADToolPanel(model: model, tool: tool)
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
                Button {
                    model.resetView()
                } label: {
                    Label("Reset View", systemImage: "scope")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .canvasChrome()
                .padding(12)
                .help("Center the view on the origin")
            }
        #else
        Text("The 2D CAD canvas is available on macOS.")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }
}
