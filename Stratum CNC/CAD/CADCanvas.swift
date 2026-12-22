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

#if os(macOS)
import SwiftUI

struct CADCanvas: View {

    @ObservedObject var model: CADModel
    @StateObject private var scene = CADSceneModel()
    @Environment(\.colorScheme) private var colorScheme
    /// Watches Delete and Backspace while this screen is up (see `installDeleteMonitor`).
    @State private var deleteMonitor: Any?

    var body: some View {
        MetalCanvasView(objects: Binding(get: {
                            scene.objects
                        },
                        set: { _ in }),
                        clearColor: scene.clearColor,
                        // Drags the fillet and chamfer handles
                        pointerHandler: model,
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
                        onViewChange: { viewport in
                            scene.setViewport(viewport)
                            model.zoomChanged(pixelSize: 1 / max(viewport.pointsPerWorldUnit, 1e-9))
                        },
                        onContextClick: { pointer, show in
                            Task {
                                await showContextMenu(at: pointer, show: show)
                            }
                        })
            .onAppear {
                installDeleteMonitor()
                // The rubber band arrives here without going through SwiftUI
                model.previewChannel.handler = { [weak scene] batches in
                    scene?.setPreview(batches)
                }
                scene.setPreview(model.currentPreview)
            }
            .onDisappear {
                removeDeleteMonitor()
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

    /// A right click on a selected object opens the menu of what can be done with the selection. Anywhere else
    /// it ends the tool in use, as it did before.
    private func showContextMenu(at pointer: CanvasPointerEvent?, show: @escaping (NSMenu) -> Void) async {
        guard let pointer else {
            await model.finish()
            return
        }
        report(pointer)
        if await model.selectionIsHit(at: modelPoint(of: pointer)) {
            show(CADContextMenu.make(for: model))
        } else {
            await model.finish()
        }
    }

    /// Delete and Backspace delete the selected objects wherever the keyboard focus is on this screen. The
    /// canvas is not a view that takes keys and the command line field takes them first, so the keys are
    /// taken from the window's events. In a text field they stay the field's, except in the command line
    /// while nothing is typed there, so they never take a character away from a command being written.
    private func installDeleteMonitor() {
        guard deleteMonitor == nil else {
            return
        }
        deleteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model] event in
            let backspace: UInt16 = 51
            let forwardDelete: UInt16 = 117
            let others = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .subtracting([.function, .numericPad, .capsLock])
            guard others.isEmpty,
                  event.keyCode == backspace || event.keyCode == forwardDelete,
                  event.window?.isKeyWindow == true else {
                return event
            }
            let handled = MainActor.assumeIsolated {
                model.handleDeleteKey(inTextField: event.window?.firstResponder is NSText)
            }
            return handled ? nil : event
        }
    }

    private func removeDeleteMonitor() {
        if let deleteMonitor {
            NSEvent.removeMonitor(deleteMonitor)
        }
        deleteMonitor = nil
    }

    private func modelPoint(of pointer: CanvasPointerEvent) -> SIMD2<Double> {
        SIMD2(Double(pointer.worldPoint.x), Double(pointer.worldPoint.y))
    }

    /// Picking and snapping need to know how many model units one screen point is worth at this zoom.
    private func report(_ pointer: CanvasPointerEvent) {
        model.viewPixelSize = 1 / max(Double(pointer.pointsPerWorldUnit), 1e-9)
    }
}
#endif
