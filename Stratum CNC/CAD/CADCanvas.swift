//
//  CADCanvas.swift
//  Stratum CNC
//
//  The 2D CAD canvas: the shared Metal canvas (`MetalCanvasView`) with its camera locked to a flat
//  top view, and the CAD background, drawing and rubber band drawn in it (`CADSceneModel`). Drag
//  pans and the scroll wheel zooms, as set in Settings ▸ Canvas, except that Orbit pans here.
//  Hover, click and right click are reported in model coordinates (mm), so the model can turn them
//  into commands. The light and dark theme follow the window.
//

import SwiftUI

struct CADCanvas: View {

    @ObservedObject var model: CADModel
    @StateObject private var scene = CADSceneModel()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        MetalCanvasView(objects: Binding(get: {
                            scene.objects
                        },
                        set: { _ in }),
                        clearColor: scene.clearColor,
                        zoomModel: model.zoomModel,
                        onClick: { click in
                            if let pointer = click.pointer {
                                report(pointer)
                                model.click(modelPoint(of: pointer))
                            }
                        },
                        locks2D: true,
                        resetViewToken: model.resetViewToken,
                        onHover: { pointer in
                            if let pointer {
                                report(pointer)
                                model.hover(modelPoint(of: pointer))
                            } else {
                                model.hover(nil)
                            }
                        },
                        onRightClick: {
                            Task {
                                await model.finish()
                            }
                        })
            .onAppear {
                // The rubber band arrives here without going through SwiftUI
                model.previewChannel.handler = { [weak scene] batches in
                    scene?.setPreview(batches)
                }
                scene.setPreview(model.currentPreview)
            }
            .onChange(of: colorScheme, initial: true) { _, newScheme in
                scene.setColorScheme(isDark: newScheme == .dark)
            }
            .onChange(of: model.documentRevision, initial: true) { _, _ in
                scene.setDocument(model.documentBatches)
            }
            .onChange(of: model.isVisible(.background), initial: true) { _, isVisible in
                scene.setShowsBackground(isVisible)
            }
    }

    private func modelPoint(of pointer: CanvasPointerEvent) -> SIMD2<Double> {
        SIMD2(Double(pointer.worldPoint.x), Double(pointer.worldPoint.y))
    }

    /// Picking and snapping need to know how many model units one screen point is worth at this zoom.
    private func report(_ pointer: CanvasPointerEvent) {
        model.viewPixelSize = 1 / max(Double(pointer.pointsPerWorldUnit), 1e-9)
    }
}
