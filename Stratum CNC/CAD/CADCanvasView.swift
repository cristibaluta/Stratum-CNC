//
//  CADCanvasView.swift
//  Stratum CNC
//
//  The Metal view of the 2D CAD canvas. Drag pans, the scroll wheel zooms towards the cursor.
//  Hover, click and right-click are reported in model coordinates (mm), so the model can turn
//  them into commands. Taken from the StratumCAD demo's canvas without the orbit.
//

#if os(macOS)
import SwiftUI
import MetalKit

/// An MTKView that hands the scroll wheel, hover and right-click to the canvas.
private final class CADInteractiveMTKView: MTKView {

    var onScroll: ((NSEvent) -> Void)?
    var onMouseMoved: ((CGPoint) -> Void)?
    var onMouseExited: (() -> Void)?
    var onRightClick: (() -> Void)?

    private var hoverArea: NSTrackingArea?

    override func scrollWheel(with event: NSEvent) {
        onScroll?(event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {
            removeTrackingArea(hoverArea)
        }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        onMouseMoved?(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }
}

struct CADCanvasView: NSViewRepresentable {

    let showsBackground: Bool
    let documentBatches: [CADLineBatch]
    /// Changes with every new drawing, so the canvas uploads the batches only then.
    let documentRevision: Int
    /// Where the rubber band arrives; it goes to the renderer without a SwiftUI update.
    var previewChannel: CADPreviewChannel?
    /// Changing this value puts the camera back to the start view.
    var resetViewToken = 0
    /// The mouse moved over the canvas (model coordinates), or left it (nil).
    var onHover: (SIMD2<Double>?) -> Void = { _ in }
    var onClick: (SIMD2<Double>) -> Void = { _ in }
    /// Model units per screen point, reported before every hover and click. Picking and snapping need it.
    var onScale: (Double) -> Void = { _ in }
    var onRightClick: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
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
        previewChannel?.handler = { [weak renderer] batches in
            renderer?.setPreview(batches)
        }

        view.onScroll = { [weak coordinator] event in
            coordinator?.handleScroll(event)
        }
        view.onMouseMoved = { [weak coordinator] location in
            coordinator?.reportScale()
            coordinator?.parent.onHover(coordinator?.modelPoint(at: location))
        }
        view.onMouseExited = { [weak coordinator] in
            coordinator?.parent.onHover(nil)
        }
        view.onRightClick = { [weak coordinator] in
            coordinator?.parent.onRightClick()
        }

        let pan = NSPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        view.addGestureRecognizer(pan)
        let click = NSClickGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleClick(_:)))
        view.addGestureRecognizer(click)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self   // the callbacks must be the latest ones
        guard let renderer = coordinator.renderer else {
            return
        }
        renderer.showsBackground = showsBackground
        if coordinator.lastDocumentRevision != documentRevision {
            coordinator.lastDocumentRevision = documentRevision
            renderer.setDocument(documentBatches)
        }
        if coordinator.lastResetToken != resetViewToken {
            coordinator.lastResetToken = resetViewToken
            renderer.camera.reset()
        }
    }

    @MainActor
    final class Coordinator: NSObject {

        var parent: CADCanvasView
        var renderer: CADMetalRenderer?
        weak var view: MTKView?
        var lastResetToken: Int
        var lastDocumentRevision = -1

        init(_ parent: CADCanvasView) {
            self.parent = parent
            self.lastResetToken = parent.resetViewToken
        }

        /// The model point under a position in the view (view coordinates, y up).
        func modelPoint(at location: CGPoint) -> SIMD2<Double>? {
            guard let camera = renderer?.camera, let view, view.bounds.width > 0, view.bounds.height > 0 else {
                return nil
            }
            camera.aspectRatio = Float(view.bounds.width / view.bounds.height)
            let ndc = SIMD2<Float>(Float(location.x / view.bounds.width) * 2 - 1,
                                   Float(location.y / view.bounds.height) * 2 - 1)
            let point = camera.modelPoint(ndc: ndc)
            return SIMD2<Double>(Double(point.x), Double(point.y))
        }

        /// Tells the model how many model units one screen point is worth at the current zoom.
        func reportScale() {
            guard let camera = renderer?.camera, let view else {
                return
            }
            parent.onScale(Double(camera.unitsPerPoint(viewHeight: Float(view.bounds.height))))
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

        @objc func handleClick(_ gesture: NSClickGestureRecognizer) {
            guard let point = modelPoint(at: gesture.location(in: gesture.view)) else {
                return
            }
            reportScale()
            parent.onClick(point)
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
                camera.target.x += Float(before.x - after.x)
                camera.target.y += Float(before.y - after.y)
            }
        }
    }
}
#endif
