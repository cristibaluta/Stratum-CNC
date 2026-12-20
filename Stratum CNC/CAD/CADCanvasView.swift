//
//  CADCanvasView.swift
//  Stratum CNC
//
//  The Metal view of the 2D CAD canvas. Drag pans, the scroll wheel zooms towards the cursor.
//  Taken from the StratumCAD demo's canvas without the orbit, hover and click handling, which
//  come with the drawing tools.
//

#if os(macOS)
import SwiftUI
import MetalKit

/// An MTKView that hands the scroll wheel to the canvas.
private final class CADInteractiveMTKView: MTKView {

    var onScroll: ((NSEvent) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        onScroll?(event)
    }
}

struct CADCanvasView: NSViewRepresentable {

    let showsBackground: Bool
    /// Changing this value puts the camera back to the start view.
    var resetViewToken = 0

    func makeCoordinator() -> Coordinator {
        Coordinator(resetViewToken: resetViewToken)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = CADInteractiveMTKView()
        guard let renderer = CADMetalRenderer(metalView: view) else {
            return view
        }
        let coordinator = context.coordinator
        coordinator.renderer = renderer
        coordinator.view = view

        view.delegate = renderer
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.preferredFramesPerSecond = 60
        view.onScroll = { [weak coordinator] event in
            coordinator?.handleScroll(event)
        }

        let pan = NSPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        view.addGestureRecognizer(pan)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        let coordinator = context.coordinator
        coordinator.renderer?.showsBackground = showsBackground
        if coordinator.lastResetToken != resetViewToken {
            coordinator.lastResetToken = resetViewToken
            coordinator.renderer?.camera.reset()
        }
    }

    @MainActor
    final class Coordinator: NSObject {

        var renderer: CADMetalRenderer?
        weak var view: MTKView?
        var lastResetToken: Int

        init(resetViewToken: Int) {
            self.lastResetToken = resetViewToken
        }

        /// The model point under a position in the view (view coordinates, y up).
        private func modelPoint(at location: CGPoint) -> SIMD2<Float>? {
            guard let camera = renderer?.camera, let view, view.bounds.width > 0, view.bounds.height > 0 else {
                return nil
            }
            camera.aspectRatio = Float(view.bounds.width / view.bounds.height)
            let ndc = SIMD2<Float>(Float(location.x / view.bounds.width) * 2 - 1,
                                   Float(location.y / view.bounds.height) * 2 - 1)
            return camera.modelPoint(ndc: ndc)
        }

        @objc func handlePan(_ gesture: NSPanGestureRecognizer) {
            guard let camera = renderer?.camera, let view = gesture.view else {
                return
            }
            // The drawing follows the cursor at any zoom level
            let translation = gesture.translation(in: view)
            let scale = camera.unitsPerPoint(viewHeight: Float(view.bounds.height))
            camera.target.x -= Float(translation.x) * scale
            camera.target.y -= Float(translation.y) * scale
            gesture.setTranslation(.zero, in: view)
        }

        func handleScroll(_ event: NSEvent) {
            guard let camera = renderer?.camera, let view else {
                return
            }
            let location = view.convert(event.locationInWindow, from: nil)
            let before = modelPoint(at: location)

            let delta = Float(event.scrollingDeltaY) * 0.5
            if event.hasPreciseScrollingDeltas {
                camera.distance -= delta * (camera.distance * 0.02)
            } else {
                camera.distance -= delta * 2
            }
            camera.distance = max(CADCamera.minDistance, min(CADCamera.maxDistance, camera.distance))

            // Zoom towards the cursor: keep the model point under it where it was
            if let before, let after = modelPoint(at: location) {
                camera.target.x += before.x - after.x
                camera.target.y += before.y - after.y
            }
        }
    }
}
#endif
