//
//  InteractiveMTKView.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 16.09.2026.
//

import SwiftUI
import MetalKit

@MainActor
struct MetalCanvasView: STViewRepresentable {

    // Custom MTKView subclass that forwards raw input (scroll wheel on AppKit,
    // touches on UIKit) as platform-neutral `Canvas…Event`s.
    private class InteractiveMTKView: MTKView {
        var onScroll: ((CanvasScrollEvent) -> Void)?

        // Direct pointer forwarding, used only when the owner installs these
        // (CAM, which needs press/drag/release and clicks rather than
        // a pan gesture). Left `nil` — the controller — the events fall
        // through to `super` and the gesture recognizers, exactly as before.
        var onMouseDown: ((CanvasMouseEvent) -> Void)?
        var onMouseDragged: ((CanvasMouseEvent) -> Void)?
        /// The flag is true when the system cancelled the touch (a second finger
        /// landed and a gesture took over): finish the drag, but it is no click.
        var onMouseUp: ((CanvasMouseEvent, _ cancelled: Bool) -> Void)?

        #if os(macOS)
        /// The pointer moved over the view without a button down, or left it (nil). Only when the
        /// owner installs it (the 2D CAD canvas).
        var onMouseMoved: ((CanvasMouseEvent?) -> Void)?
        var onRightClick: (() -> Void)?
        /// The right button went down. The owner decides, maybe after some work, whether there is a menu and
        /// passes it to the closure, which pops it up where the click was. Wins over `onRightClick`.
        var onContextClick: ((CanvasMouseEvent, @escaping (NSMenu) -> Void) -> Void)?

        private var hoverArea: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverArea {
                removeTrackingArea(hoverArea)
                self.hoverArea = nil
            }
            guard onMouseMoved != nil else {
                return
            }
            let area = NSTrackingArea(rect: .zero,
                                      options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: self,
                                      userInfo: nil)
            addTrackingArea(area)
            hoverArea = area
        }

        override func mouseMoved(with event: NSEvent) {
            if let onMouseMoved {
                onMouseMoved(CanvasMouseEvent(event, in: self))
            } else {
                super.mouseMoved(with: event)
            }
        }

        override func mouseExited(with event: NSEvent) {
            if let onMouseMoved {
                onMouseMoved(nil)
            } else {
                super.mouseExited(with: event)
            }
        }

        override func rightMouseDown(with event: NSEvent) {
            if let onContextClick {
                let location = convert(event.locationInWindow, from: nil)
                onContextClick(CanvasMouseEvent(event, in: self)) { [weak self] menu in
                    guard let self else {
                        return
                    }
                    menu.popUp(positioning: nil, at: location, in: self)
                }
            } else if let onRightClick {
                onRightClick()
            } else {
                super.rightMouseDown(with: event)
            }
        }

        override func scrollWheel(with event: NSEvent) {
            onScroll?(CanvasScrollEvent(event, in: self))
        }

        // With `isPaused = true` / `enableSetNeedsDisplay = false` the view
        // never renders on its own — every frame has to be requested
        // explicitly (see the gesture handlers and `drawableSizeWillChange`
        // below). `updateNSView`'s `draw()` call fires too early to show
        // anything: at that point AppKit hasn't given this view its real
        // frame yet, so the drawable is still 0×0 and the call is a no-op.
        // `layout()` is AppKit's own signal that a real size is now in
        // place, so drawing there is what actually gets the first frame
        // (and any later resize) on screen without needing a scrub/pan/zoom
        // to kick it.
        override func layout() {
            super.layout()
            draw()
        }

        override func mouseDown(with event: NSEvent) {
            if let onMouseDown {
                onMouseDown(CanvasMouseEvent(event, in: self))
            } else {
                super.mouseDown(with: event)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            if let onMouseDragged {
                onMouseDragged(CanvasMouseEvent(event, in: self))
            } else {
                super.mouseDragged(with: event)
            }
        }

        override func mouseUp(with event: NSEvent) {
            if let onMouseUp {
                onMouseUp(CanvasMouseEvent(event, in: self), false)
            } else {
                super.mouseUp(with: event)
            }
        }

        #else

        // UIKit's equivalent of AppKit's `layout()` above: a real size is in place.
        override func layoutSubviews() {
            super.layoutSubviews()
            draw()
        }

        /// The finger that is the "mouse" while `onMouseDown` is installed. A
        /// second finger belongs to the two-finger pan / pinch recognizers.
        private var activeTouch: UITouch?

        private func mouseEvent(for touch: UITouch) -> CanvasMouseEvent {
            CanvasMouseEvent(location: canvasPoint(touch.location(in: self)),
                             modifiers: [],
                             clickCount: max(touch.tapCount, 1))
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let onMouseDown else {
                super.touchesBegan(touches, with: event)
                return
            }
            guard activeTouch == nil, (event?.allTouches?.count ?? 1) == 1, let touch = touches.first else {
                return
            }
            activeTouch = touch
            onMouseDown(mouseEvent(for: touch))
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let onMouseDragged else {
                super.touchesMoved(touches, with: event)
                return
            }
            guard let touch = activeTouch, touches.contains(touch) else {
                return
            }
            onMouseDragged(mouseEvent(for: touch))
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let onMouseUp else {
                super.touchesEnded(touches, with: event)
                return
            }
            guard let touch = activeTouch, touches.contains(touch) else {
                return
            }
            activeTouch = nil
            onMouseUp(mouseEvent(for: touch), false)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let onMouseUp else {
                super.touchesCancelled(touches, with: event)
                return
            }
            guard let touch = activeTouch, touches.contains(touch) else {
                return
            }
            activeTouch = nil
            onMouseUp(mouseEvent(for: touch), true)
        }

        #endif
    }

    @Binding var objects: [RenderObject]

    /// M4: which draw path `MetalRenderer.draw(in:)` takes, forwarded
    /// straight through in `updateNSView`. A plain `let`, not a `@Binding` —
    /// nothing downstream of the renderer ever needs to change it back, it
    /// only ever flows from `CanvasSceneModel.renderMode`.
    var renderMode: CanvasRenderMode = .wireframe

    /// XY offset for the toolpath preview draws, forwarded straight through
    /// in `updateNSView` — same "plain `let`, flows one-way from
    /// `CanvasSceneModel`" treatment as `renderMode` above. See
    /// `MetalRenderer.xyOffset`.
    var xyOffset: SIMD2<Float> = .zero

    /// Forwarded to `MetalRenderer.anchorOrigin`. The controller passes the
    /// active anchor's machine position so the canvas is in machine
    /// coordinates; leave it zero for a canvas in the stock's own frame.
    var anchorOrigin: SIMD2<Float> = .zero

    /// Base color for the heightmap surface, forwarded straight through in
    /// `updateNSView` — same one-way flow from `CanvasSceneModel` as
    /// `renderMode`/`xyOffset`. See `MetalRenderer.heightmapBaseColor`.
    var stockColor: SIMD4<Float> = SIMD4<Float>(0.75, 0.72, 0.68, 1.0)

    /// M4: the heightmap surface to draw when `renderMode == .heightmap`.
    /// `nil` until `CanvasSceneModel.updateHeightmap` has run at least once
    /// (or if it ran with no assigned tool). Re-uploaded to the GPU only
    /// when it's actually a new mesh — see `Coordinator.lastHeightmapMeshID`.
    var heightmapMesh: HeightmapMesh?

    /// The GPU heightmap (rectangular stock), forwarded to `MetalRenderer.updateHeightmapGPU`
    /// when its `serial` changes. `nil` when the mesh above is what to draw.
    var heightmapGPU: HeightmapGPURequest?

    /// Overrides the renderer's default dark-gray clear color when non-nil.
    /// Both canvases pass an appearance-aware color now: CAM passes the
    /// window's own background so its path colors keep their contrast in
    /// both light and dark mode; the controller passes a color that tracks
    /// the app-wide day/night switch (see `ControllerView.CanvasSection`)
    /// while keeping its original dark-gray look in dark mode.
    /// Applied in `updateNSView`, so changing it just needs a redraw.
    var clearColor: SIMD4<Float>? = nil

    /// Receives press / drag / release (CAM's moving of the selected shapes). When set (or
    /// when `onClick` is), the plain left-button drag is no longer a pan *gesture* — a
    /// recognizer would swallow the mouse events — so the handler's `pointerDown`
    /// answer decides between moving the camera and doing something else with the drag.
    /// Read once in `makeNSView`.
    var pointerHandler: (any CanvasPointerHandler)? = nil

    /// Bridge for the "100%" / true-to-life zoom button (see
    /// `CanvasZoomModel`, `CanvasZoomButton`). `nil` if the owner doesn't
    /// offer that control. Read once in `makeNSView`, like `pointerHandler`
    /// above — the object itself is what stays live
    /// across re-renders, not this reference to it.
    var zoomModel: CanvasZoomModel? = nil

    /// A press and release that did not move: what was clicked, for the owner to resolve
    /// (CAM: a flat shape, or an edge of a STEP model).
    var onClick: ((CanvasClick) -> Void)? = nil
    /// Turns the part (stock, model, shapes, toolpaths) about the machine, which
    /// keeps its fixtures and origin where they are — see `MetalRenderer.partTransform`.
    /// Identity leaves the scene as built.
    var partTransform: simd_float4x4 = matrix_identity_float4x4
    /// The flat toolpath overlay's own turn (XY only) — see `MetalRenderer.previewTransform`.
    var previewTransform: simd_float4x4 = matrix_identity_float4x4
    /// The camera always orbits freely (see `CanvasInputSettings`). This only decides where it
    /// starts: straight down from above (flat work: shapes only), or the orbited 3D view.
    /// Read once in `makeNSView`; only has an effect together with `adaptiveModelFit`.
    var startsTopDown = false

    var adaptiveModelFit = false
    /// For a canvas without `adaptiveModelFit` (the controller): the roles its first fit frames,
    /// e.g. `[.stock]`. Empty (the default) never fits and leaves the camera where it starts.
    var fitRoles: Set<RenderRole> = []
    var fitRequest = 0
    /// What the panels over the canvas cover; a fit centres the model in the rest.
    var fitInsets = CanvasFitInsets()

    /// A flat canvas (the 2D CAD canvas): the camera is locked looking straight down, so there is
    /// no orbit, no standard views and no orientation cube. A drag or a scroll that the input
    /// settings assign to Orbit pans instead. Read once in `makeNSView`.
    var locks2D = false
    /// Changing this value puts a locked 2D camera back to its start view: the origin in the
    /// middle, `Camera.home2DDistance` of zoom.
    var resetViewToken = 0
    /// The pointer moved over the canvas (with where it is on the shapes' plane), or left it (nil).
    /// macOS only. Read once in `makeNSView`.
    var onHover: ((CanvasPointerEvent?) -> Void)? = nil
    /// What a locked 2D canvas shows changed: a pan, a zoom or a resize.
    var onViewChange: ((CanvasViewport) -> Void)? = nil
    /// The right button went down on the canvas. macOS only. Read once in `makeNSView`.
    var onRightClick: (() -> Void)? = nil
    /// The right button went down on the canvas, with where it is on the shapes' plane (nil when there is
    /// none) and a closure that pops a menu up at the click. Wins over `onRightClick`. macOS only. Read once
    /// in `makeNSView`.
    #if os(macOS)
    var onContextClick: ((CanvasPointerEvent?, @escaping (NSMenu) -> Void) -> Void)? = nil
    #endif

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    #if os(macOS)
    func makeNSView(context: Context) -> MTKView {
        makeCanvasView(context: context)
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        updateCanvasView(nsView, context: context)
    }
    #else
    func makeUIView(context: Context) -> MTKView {
        makeCanvasView(context: context)
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        updateCanvasView(uiView, context: context)
    }
    #endif

    /// `makeNSView` / `makeUIView`.
    private func makeCanvasView(context: Context) -> MTKView {
        let mtkView = InteractiveMTKView()
        guard let renderer = MetalRenderer(metalView: mtkView) else {
            return mtkView
        }

        context.coordinator.renderer = renderer
        mtkView.delegate = renderer
        renderer.adaptiveModelFit = adaptiveModelFit
        if locks2D {
            renderer.camera.isLocked2D = true
            renderer.camera.limitZoom(to: Camera.zoomLimits2D)
            renderer.camera.distance = Camera.home2DDistance
            renderer.showOrientationCube = false
        }
        context.coordinator.lastResetToken = resetViewToken
        if !adaptiveModelFit {
            renderer.fitIncludedRoles = fitRoles
        }

        if adaptiveModelFit {
            // Fit only the imported object: not the stock and everything else
            renderer.fitIncludedRoles = [.model]
            if startsTopDown {
                renderer.camera.snap(to: .top)
            } else {
                // A 3D model: Settings ▸ CAM chooses the view it opens in
                CanvasDefaultView.current.apply(to: renderer.camera)
            }
        }

        // Wire the 100% button, if the owner offers one: the canvas reports
        // its zoom after every frame it draws (see `MetalRenderer
        // .onFrameRendered`), and the button calls back in through
        // `resetAction` to jump the camera to true-to-life. See
        // `CanvasZoomModel`'s doc comment for why this indirection exists
        // rather than the button reaching into the camera directly.
        context.coordinator.zoomModel = zoomModel
        renderer.onFrameRendered = { [weak coordinator = context.coordinator] in
            guard let coordinator else {
                return
            }
            // Always one hop later, and one per burst of frames. A frame can be drawn while
            // SwiftUI is updating views for other reasons than `updateCanvasView` (layout, a
            // resize), and publishing then is the "Publishing changes from within view updates"
            // warning; it also means the zoom and the overlays catch up once, not per frame.
            guard !coordinator.frameReportScheduled else {
                return
            }
            coordinator.frameReportScheduled = true
            DispatchQueue.main.async { [weak coordinator] in
                guard let coordinator else {
                    return
                }
                coordinator.frameReportScheduled = false
                coordinator.updateZoomPercent()
                coordinator.reportViewport()
                coordinator.zoomModel?.frameRendered.send()
            }
        }
        zoomModel?.installResetAction { [weak coordinator = context.coordinator] in
            coordinator?.resetToTrueToLife()
        }
        zoomModel?.installProjection { [weak coordinator = context.coordinator] world in
            coordinator?.normalizedViewPoint(forWorld: world)
        }
        zoomModel?.installProjection3D { [weak coordinator = context.coordinator] world in
            coordinator?.normalizedViewPoint(forWorld3D: world)
        }

        // Render on demand rather than continuously. The scene is static
        // almost all the time — nothing to redraw between a scrub tick, a
        // pan, or a zoom — so a 60fps timer here was burning GPU (and
        // fighting the main thread during slider drags) for no benefit.
        // `enableSetNeedsDisplay = false` alongside `isPaused = true` puts
        // the view in fully-manual mode: it draws only when something
        // explicitly calls `draw()` — which `updateNSView` below already
        // does on every geometry change, and which the gesture handlers and
        // `drawableSizeWillChange` (see `MetalRenderer`) now do too.
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = false

        context.coordinator.metalView = mtkView

        // Handle Scroll Wheel / Pinch for Zooming
        mtkView.onScroll = { [weak coordinator = context.coordinator] event in
            coordinator?.handleScroll(event)
        }

        // Plain left-button drag and Shift+drag. handlePan tells these two
        // apart via the Shift modifier and looks up what each one should do
        // in CanvasInputSettings (see CanvasControlsSettingsView).
        if pointerHandler != nil || onClick != nil {
            context.coordinator.pointerHandler = pointerHandler
            mtkView.onMouseDown = { [weak coordinator = context.coordinator] event in
                coordinator?.handleMouseDown(event)
            }
            mtkView.onMouseDragged = { [weak coordinator = context.coordinator] event in
                coordinator?.handleMouseDragged(event)
            }
            mtkView.onMouseUp = { [weak coordinator = context.coordinator] event, cancelled in
                coordinator?.handleMouseUp(event, cancelled: cancelled)
            }
        }

        #if os(macOS)
        if onHover != nil {
            mtkView.onMouseMoved = { [weak coordinator = context.coordinator] event in
                coordinator?.handleHover(event)
            }
        }
        if onContextClick != nil {
            mtkView.onContextClick = { [weak coordinator = context.coordinator] event, show in
                coordinator?.handleContextClick(event, show: show)
            }
        }
        if onRightClick != nil {
            mtkView.onRightClick = { [weak coordinator = context.coordinator] in
                coordinator?.parent.onRightClick?()
            }
        }
        #endif

        context.coordinator.installGestures(on: mtkView, usesPointerHandler: pointerHandler != nil || onClick != nil)

        return mtkView
    }

    /// `updateNSView` / `updateUIView`.
    private func updateCanvasView(_ nsView: MTKView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.isInsideSwiftUIUpdate = true
        defer {
            context.coordinator.isInsideSwiftUIUpdate = false
        }

        // Diagnostics: how often SwiftUI calls this and how long it takes. A feedback loop
        // (a published change made while drawing, which updates the view again) shows up as
        // a huge rate; a slow call shows up as a long time.
        let perfStart = PerfLog.now()
        context.coordinator.noteUpdateCall(objectCount: objects.count)
        defer {
            let took = PerfLog.ms(since: perfStart)
            if took > 8 {
                PerfLog.log("canvas", "updateCanvasView took \(PerfLog.fmt(took)) (\(objects.count) objects)")
            }
        }

        if let clearColor {
            nsView.clearColor = MTLClearColor(red: Double(clearColor.x), green: Double(clearColor.y),
                                              blue: Double(clearColor.z), alpha: Double(clearColor.w))
        }
        context.coordinator.renderer?.partTransform = partTransform
        context.coordinator.renderer?.previewTransform = previewTransform
        context.coordinator.renderer?.fitInsets = fitInsets
        context.coordinator.renderer?.updateGeometry(objects: objects)
        if context.coordinator.lastFitRequest != fitRequest {
            context.coordinator.lastFitRequest = fitRequest
            context.coordinator.renderer?.requestFit()
        }
        if context.coordinator.lastResetToken != resetViewToken {
            context.coordinator.lastResetToken = resetViewToken
            if let camera = context.coordinator.renderer?.camera, camera.isLocked2D {
                camera.target = .zero
                camera.distance = Camera.home2DDistance
            }
        }
        context.coordinator.renderer?.renderMode = renderMode
        context.coordinator.renderer?.xyOffset = xyOffset
        context.coordinator.renderer?.anchorOrigin = anchorOrigin
        context.coordinator.renderer?.heightmapBaseColor = stockColor

        // `HeightmapMesh.id` is fresh per `init`, so this tells "a new carve
        // landed" apart from "this view's body just re-ran for an unrelated
        // reason" (e.g. a scrub tick touching `objects`) without diffing the
        // mesh's own vertex/index arrays — see `updateHeightmapMesh`'s doc
        // comment on why re-uploading isn't meant to happen every frame.
        if context.coordinator.lastHeightmapGPUSerial != heightmapGPU?.serial {
            context.coordinator.renderer?.updateHeightmapGPU(heightmapGPU)
            context.coordinator.lastHeightmapGPUSerial = heightmapGPU?.serial
        }
        if context.coordinator.lastHeightmapMeshID != heightmapMesh?.id {
            context.coordinator.renderer?.updateHeightmapMesh(heightmapMesh)
            context.coordinator.lastHeightmapMeshID = heightmapMesh?.id
        }

        // Force an immediate frame rather than waiting for the view's own
        // continuous-mode redraw timer. That timer runs independently of
        // AppKit's main-thread event handling, and during an NSSlider's
        // mouse-tracking loop (dragging the scrub slider) it can lag well
        // behind — geometry updates (see `updateGeometry` above) land
        // instantly, same as the G-code table's row highlight, but without
        // this the pixels on screen don't catch up until the drag ends.
        let drawStart = PerfLog.now()
        nsView.draw()
        let drawTook = PerfLog.ms(since: drawStart)
        if drawTook > 16 {
            PerfLog.log("canvas", "draw() inside updateCanvasView took \(PerfLog.fmt(drawTook))")
        }
    }

    @MainActor
    class Coordinator: NSObject {
        var parent: MetalCanvasView
        var renderer: MetalRenderer?
        /// True while `updateNSView` runs. See `onFrameRendered` in
        /// `makeNSView`.
        var isInsideSwiftUIUpdate = false
        /// A frame report is already queued for the next main-queue turn (see `onFrameRendered`).
        var frameReportScheduled = false
        /// The last viewport given to `onViewChange`.
        private var lastViewport: CanvasViewport?
        /// M4: id of the last `HeightmapMesh` actually uploaded to the GPU
        /// (see `updateNSView`). `nil` alongside `heightmapMesh == nil`
        /// means nothing's been uploaded yet.
        var lastHeightmapMeshID: UUID?

        /// `serial` of the last `HeightmapGPURequest` handed to the renderer.
        var lastHeightmapGPUSerial: Int?
        var lastFitRequest = 0
        var lastResetToken = 0

        private var updateWindowStart = PerfLog.now()
        private var updateCallsInWindow = 0
        private var lastObjectCount = -1

        /// Logs a line when the view is updated more than 20 times in a second, or the scene's
        /// object count changes. Cheap: one counter per call.
        func noteUpdateCall(objectCount: Int) {
            updateCallsInWindow += 1
            if objectCount != lastObjectCount {
                PerfLog.log("canvas", "scene now has \(objectCount) objects (was \(lastObjectCount))")
                lastObjectCount = objectCount
            }
            if PerfLog.ms(since: updateWindowStart) >= 1000 {
                if updateCallsInWindow > 20 {
                    PerfLog.log("canvas", "updateCanvasView called \(updateCallsInWindow)× in the last second")
                }
                updateWindowStart = PerfLog.now()
                updateCallsInWindow = 0
            }
        }
        private var clickTracker = CanvasClickTracker()
        /// Weak: so the view — which owns the coordinator via AppKit's
        /// retain graph, not the other way around — can be requested to
        /// draw() from the gesture handlers below without creating a cycle.
        weak var metalView: MTKView?
        /// The 100% button's bridge, if the owner passed one in — see
        /// `MetalCanvasView.zoomModel`. Not weak: nothing on this object
        /// retains the coordinator back (its `resetAction` closure only
        /// captures it weakly), so there's no cycle to worry about.
        var zoomModel: CanvasZoomModel?
        /// The second drag recognizer, set up in `installGestures` to fire only
        /// on middle-button drags (AppKit) or two-finger drags (UIKit). `handlePan` checks gesture identity
        /// against this to tell a middle-button drag apart from a
        /// left-button one — both call the same handler.
        weak var middleDragGesture: AnyObject?
        private var lastMousePosition: CGPoint = .zero

        init(_ parent: MetalCanvasView) {
            self.parent = parent
        }

        /// One step of a drag: what the trigger is assigned to in
        /// `CanvasInputSettings`, applied to the camera. `translation` is the
        /// travel since the last call (points, y up); `location` is where the
        /// pointer is (view coordinates, origin bottom-left).
        func applyDrag(trigger: CanvasInputTrigger, translation: CGPoint, location: CGPoint) {
            guard renderer?.camera != nil else {
                return
            }

            // Which physical input this drag is decides the right entry of
            // CanvasInputSettings — same lookup for CAM and the controller, so
            // reassigning a mapping in CanvasControlsSettingsView affects both
            // canvases identically.
            // Reassigning a trigger in CanvasControlsSettingsView takes
            // effect immediately since this looks the mapping up fresh
            // on every drag rather than caching it.
            let action = effectiveAction(for: trigger)

            switch action {
            case .orbit:
                performOrbit(translation: translation)
            case .pan:
                performPan(translation: translation)
            case .zoom:
                performDragZoom(translation: translation)
            case .zoomToCursor:
                if let view = metalView {
                    performDragZoomToCursor(location: location, translation: translation, in: view)
                }
            case .snapToFace, .none:
                // Snap to Face only exists for scroll inputs (see
                // `CanvasControlAction.isAvailable(for:)`).
                break
            }

            metalView?.draw()
        }

        /// What the input settings assign to `trigger`, for this canvas: a locked 2D camera can't
        /// orbit, so what is assigned to Orbit pans, and Snap to Face does nothing.
        private func effectiveAction(for trigger: CanvasInputTrigger) -> CanvasControlAction {
            let action = CanvasInputSettings.shared.action(for: trigger)
            guard renderer?.camera.isLocked2D == true else {
                return action
            }
            switch action {
            case .orbit: return .pan
            case .snapToFace: return .none
            default: return action
            }
        }

        /// The pointer moved over the view (or left it, nil), for `onHover`.
        func handleHover(_ event: CanvasMouseEvent?) {
            guard let event else {
                parent.onHover?(nil)
                return
            }
            parent.onHover?(pointerEvent(for: event))
        }

        /// The right button went down, for `onContextClick`.
        func handleContextClick(_ event: CanvasMouseEvent, show: @escaping (NSMenu) -> Void) {
            parent.onContextClick?(pointerEvent(for: event), show)
        }

        /// Rotates the camera around `target`, or around `pivot` when there is one.
        private func performOrbit(translation: CGPoint, around pivot: SIMD3<Float>? = nil) {
            guard let camera = renderer?.camera else {
                return
            }
            let sensitivity: Float = 0.005
            let yaw = -Float(translation.x) * sensitivity
            let pitch = Float(translation.y) * sensitivity
            if let pivot {
                camera.orbit(yaw: yaw, pitch: pitch, around: pivot)
            } else {
                camera.orbit(yaw: yaw, pitch: pitch)
            }
        }

        /// Slides `target` in the view plane, keeping the camera's facing
        /// unchanged. The distance moved per point of pointer travel is
        /// derived from the current zoom (see `Camera.pan`), so the scene
        /// tracks the pointer by the same on-screen amount at any zoom.
        private func performPan(translation: CGPoint) {
            guard let camera = renderer?.camera,
                  let viewportHeight = metalView?.bounds.height,
                  viewportHeight > 0 else {
                return
            }
            camera.pan(by: SIMD2<Float>(Float(translation.x), Float(translation.y)),
                       viewportHeight: Float(viewportHeight))
        }

        /// Zooms by vertical drag distance, for when a trigger is assigned
        /// `.zoom` instead of the usual scroll/pinch. Continuous like a
        /// slider rather than stepped — dragging is a smooth motion, so
        /// there's no "notch" to make grainy the way a wheel click has.
        private func performDragZoom(translation: CGPoint) {
            guard let camera = renderer?.camera else {
                return
            }
            let sensitivity: Float = 0.01
            camera.distance -= Float(translation.y) * (camera.distance * sensitivity)
            clampZoomDistance(camera)
        }

        /// Same idea as `performDragZoom`, but keeps the world point under
        /// the cursor fixed on screen (like pinch) instead of zooming
        /// toward `target`. Finer than `performDragZoom` to match — the
        /// point is more careful, cursor-anchored control.
        private func performDragZoomToCursor(location: CGPoint, translation: CGPoint, in view: STView) {
            guard let camera = renderer?.camera else {
                return
            }
            let sensitivity: Float = 0.006
            let newDistance = camera.distance - Float(translation.y) * (camera.distance * sensitivity)
            applyZoom(to: newDistance, towards: location, in: view)
        }

        // MARK: - Direct mouse (CAM: shapes, STEP edges)

        /// Weak: the owner (CAM's scene model) outlives the view.
        weak var pointerHandler: (any CanvasPointerHandler)?
        private var dragAction: CanvasPointerDragAction = .camera

        /// True from a press on the orientation cube until release: the whole drag orbits the
        /// camera, whatever the drag is assigned to in the input settings and whatever the
        /// owner would do with a press there.
        private var isDraggingCube = false

        /// True from a press on the axes' origin until release: a drag from there orbits the
        /// camera around the middle of the stock, whatever the drag is assigned to in the input
        /// settings.
        private var dragOrbitsAroundStock = false

        /// Screen points.
        private static let axesOriginHitRadius: CGFloat = 12

        /// Whether `point` (view coordinates, origin bottom-left) is on the origin of the XYZ
        /// axes. Only when there is a stock to orbit around.
        private func isOnAxesOrigin(_ point: CGPoint) -> Bool {
            guard let size = metalView?.bounds.size, size.width > 0, size.height > 0,
                  let origin = renderer?.axesOrigin(), renderer?.stockCenter() != nil,
                  let shown = normalizedViewPoint(forWorld3D: origin, through: matrix_identity_float4x4) else {
                return false
            }
            // `shown` is normalized with y down; the view's points have y up
            let screen = CGPoint(x: shown.x * size.width, y: (1 - shown.y) * size.height)
            return hypot(point.x - screen.x, point.y - screen.y) <= Self.axesOriginHitRadius
        }

        /// Whether `point` (view coordinates, origin bottom-left) is on the orientation cube.
        private func isOnOrientationCube(_ point: CGPoint) -> Bool {
            guard renderer?.showOrientationCube == true, let size = metalView?.bounds.size,
                  let rect = OrientationCube.hitRect(in: size) else {
                return false
            }
            return rect.contains(point)
        }

        /// A click on the orientation cube: squares the camera up on the face that was clicked,
        /// keeping the target and zoom. A click beside the cube, in the corners of its square,
        /// does nothing.
        private func snapToCubeFace(at point: CGPoint) {
            guard let camera = renderer?.camera,
                  let size = metalView?.bounds.size,
                  let face = OrientationCube.face(at: point, in: size, camera: camera) else {
                return
            }
            camera.snap(to: face)
            metalView?.draw()
        }

        /// The pan-gesture counterpart of the cube handling in `handleMouseDown`: canvases without a
        /// pointer handler (the Controller) drag through a pan recognizer, not through the mouse
        /// events, and would otherwise treat a drag that starts on the cube like any other drag
        /// (pan, or whatever the input settings say). Call it for every step of a left-button
        /// drag; when it returns true the step orbited the camera and the caller is done.
        ///
        /// `location` is where the pointer is now and `translation` how far the drag has gone
        /// since the last step, both y up like the rest of this file. A recognizer only starts
        /// after the pointer moved a little, so the press point is `location - translation`
        /// on the first step.
        func orbitIfDraggingCube(began: Bool, ended: Bool, location: CGPoint, translation: CGPoint) -> Bool {
            if began {
                isDraggingCube = isOnOrientationCube(CGPoint(x: location.x - translation.x,
                                                             y: location.y - translation.y))
            }
            guard isDraggingCube else {
                return false
            }
            performOrbit(translation: translation)
            metalView?.draw()
            if ended {
                isDraggingCube = false
            }
            return true
        }

        func handleMouseDown(_ event: CanvasMouseEvent) {
            guard let view = metalView else {
                return
            }
            lastMousePosition = event.location
            if isOnOrientationCube(event.location) {
                clickTracker.begin(at: lastMousePosition)
                isDraggingCube = true
                dragAction = .handled
                view.draw()
                return
            }
            clickTracker.begin(at: lastMousePosition)
            dragAction = .camera
            if let pointer = pointerEvent(for: event) {
                dragAction = pointerHandler?.pointerDown(pointer) ?? .camera
            }
            // A press the owner didn't claim (e.g. the handle of a selected object, which can sit
            // on the origin) starts an orbit around the stock when it is on the axes' origin
            dragOrbitsAroundStock = dragAction == .camera && isOnAxesOrigin(event.location)
            view.draw()
        }

        func handleMouseDragged(_ event: CanvasMouseEvent) {
            guard let view = metalView, let camera = renderer?.camera else {
                return
            }
            let point = event.location
            clickTracker.move(to: point)
            let translation = CGPoint(x: point.x - lastMousePosition.x, y: point.y - lastMousePosition.y)
            lastMousePosition = point

            if isDraggingCube {
                performOrbit(translation: translation)
                view.draw()
                return
            }

            if dragAction == .handled {
                if let pointer = pointerEvent(for: event) {
                    pointerHandler?.pointerDragged(pointer)
                }
                // The handler may have just changed geometry (moving objects): show it in this frame.
                if let live = pointerHandler?.liveRenderObjects {
                    renderer?.updateGeometry(objects: live)
                }
                view.draw()
                return
            }

            guard clickTracker.isDragging else {
                return
            }
            if dragOrbitsAroundStock, let pivot = renderer?.stockCenter() {
                performOrbit(translation: translation, around: pivot)
                view.draw()
                return
            }
            let trigger: CanvasInputTrigger = event.modifiers.contains(.shift) ? .modified : .primary
            switch effectiveAction(for: trigger) {
                case .orbit: performOrbit(translation: translation)
                case .pan: performPan(translation: translation)
                case .zoom: performDragZoom(translation: translation)
                case .zoomToCursor:
                    applyZoom(to: camera.distance - Float(translation.y) * camera.distance * 0.006, towards: point, in: view)
                case .snapToFace, .none: break
            }
            view.draw()
        }

        func handleMouseUp(_ event: CanvasMouseEvent, cancelled: Bool = false) {
            guard let view = metalView, let camera = renderer?.camera else {
                return
            }
            if isDraggingCube {
                // Orbiting the cube is not a click on the canvas behind it. Pressing and
                // releasing without moving is a click on the cube itself: snap to that face.
                let clicked = clickTracker.end(at: event.location)
                isDraggingCube = false
                dragAction = .camera
                if clicked, !cancelled {
                    snapToCubeFace(at: event.location)
                }
                view.draw()
                return
            }
            let point = event.location
            let pointer = pointerEvent(for: event)
            let wasHandled = dragAction == .handled
            dragAction = .camera
            dragOrbitsAroundStock = false
            if let pointer {
                pointerHandler?.pointerUp(pointer)
            }
            let clicked = clickTracker.end(at: point)
            guard !cancelled, !wasHandled, clicked, view.bounds.contains(point) else {
                view.draw()
                return
            }
            onClickInView(CanvasClick(pointer: pointer,
                                      viewPoint: point,
                                      viewSize: view.bounds.size,
                                      matrix: camera.updateMatrix() * (renderer?.partTransform ?? matrix_identity_float4x4),
                                      modifierFlags: event.modifiers,
                                      clickCount: event.clickCount))
            view.draw()
        }

        private func onClickInView(_ click: CanvasClick) {
            parent.onClick?(click)
        }

        /// View point → the point on the shapes' plane under it + the zoom, packaged for the
        /// handler. The view isn't flipped (origin bottom-left, y up). The camera ray through
        /// the cursor meets z = 0 wherever the camera is orbited to; the flat overlay may be
        /// turned (`previewTransform`), so the point is taken back into the shapes' own frame.
        /// `nil` when the camera is edge-on to that plane.
        private func pointerEvent(for event: CanvasMouseEvent) -> CanvasPointerEvent? {
            guard let camera = renderer?.camera, let view = metalView else {
                return nil
            }
            let size = view.bounds.size
            guard size.width > 0, size.height > 0 else {
                return nil
            }
            let location = event.location
            let ndc = SIMD2<Float>(Float(location.x / size.width) * 2 - 1,
                                   Float(location.y / size.height) * 2 - 1)
            // Nearly edge-on, a pixel is metres of drawing: nothing sensible to hit
            guard abs(camera.back.z) > 0.02,
                  let drawn = camera.worldPoint(atScreenNDC: ndc) else {
                return nil
            }
            let overlay = renderer?.previewTransform ?? matrix_identity_float4x4
            let shape = simd_inverse(overlay) * SIMD4<Float>(drawn, 1)
            // Same relation `Camera.pan` uses: the view spans
            // 2 * distance * tan(fov/2) world units vertically.
            let worldPerPoint = 2 * camera.distance * tan(camera.fov * 0.5) / Float(size.height)
            return CanvasPointerEvent(worldPoint: CGPoint(x: CGFloat(shape.x), y: CGFloat(shape.y)),
                                      viewPoint: location,
                                      modifierFlags: event.modifiers,
                                      pointsPerWorldUnit: CGFloat(1 / max(worldPerPoint, 1e-9)))
        }

        /// Pinch: `distanceScale` multiplies the camera distance (below 1 zooms in),
        /// `location` is the pinch center (view coordinates, origin bottom-left).
        ///
        /// Reads camera.distance itself — the same value every other
        /// zoom path reads and writes — rather than a separately
        /// tracked "current zoom" float. That old separate variable
        /// is what let pinch and scroll drift apart: whichever one
        /// you used last silently moved `camera.distance` out from
        /// under the other's own private zoom level, so switching
        /// between them produced a jump instead of continuing
        /// smoothly from wherever the last zoom left off.
        func applyPinch(distanceScale: Float, location: CGPoint, in view: STView) {
            guard let camera = renderer?.camera else {
                return
            }
            applyZoom(to: camera.distance * distanceScale, towards: location, in: view)
            metalView?.draw()
        }

        func handleScroll(_ event: CanvasScrollEvent) {
            // Same CanvasInputSettings lookup for Locked 2D (CAM) and Free
            // 3D (controller) now: reassigning Scroll / Shift + Scroll /
            // Option + Scroll in CanvasControlsSettingsView takes effect
            // immediately, on both canvases, since this looks the mapping
            // up fresh on every scroll event rather than caching it.
            // Modifiers are read from the event itself (not
            // the keys held right now) so they reflect the state at the
            // moment this scroll was generated.
            let trigger: CanvasInputTrigger
            if event.modifiers.contains(.option) {
                trigger = .optionScroll
            } else if event.modifiers.contains(.shift) {
                trigger = .modifiedScroll
            } else {
                trigger = .scroll
            }

            let action = effectiveAction(for: trigger)

            switch action {
                case .zoom:
                    if event.hasPreciseScrollingDeltas {
                        // Trackpad two-finger swipe: fine deltas, smooth continuous zoom.
                        performSmoothZoom(deltaY: Float(event.scrollingDeltaY))
                    } else {
                        // Standard mouse wheel: one notch at a time, stepped zoom.
                        performSteppedZoom(deltaY: Float(event.scrollingDeltaY))
                    }

                case .zoomToCursor:
                    performCursorZoom(event: event)

                case .orbit:
                    performOrbit(translation: scrollTranslation(event))

                case .pan:
                    performPan(translation: scrollTranslation(event))

                case .snapToFace:
                    performViewSnap(event)

                case .none:
                    break
            }
            metalView?.draw()
        }

        // MARK: - Snap to standard view

        /// Scroll travel (trackpad points) a swipe has to add up to before
        /// it snaps. High enough that resting fingers or a slight drift
        /// don't trigger it, low enough that a short flick does.
        private let snapSwipeThreshold: CGFloat = 40
        /// Minimum time between two snaps from a mouse wheel, which has no
        /// begin/end to tell one flick from the next.
        private let snapWheelCooldown: TimeInterval = 0.25

        private var snapAccumulated = CGPoint.zero
        /// This swipe has already snapped; ignore the rest of it.
        private var snapSwipeConsumed = false
        private var lastWheelSnapTime: TimeInterval = 0

        /// Snaps to the face the swipe points toward — see
        /// `Camera.snapToFace(forSwipe:_:)`.
        ///
        /// A trackpad swipe arrives as dozens of scroll events, then a
        /// momentum tail after the fingers lift. This adds up the deltas of
        /// one swipe and snaps once when they pass `snapSwipeThreshold`,
        /// ignores the rest of that swipe and its momentum, and re-arms when
        /// the next one begins. A mouse wheel has no phases, so there each
        /// notch snaps, rate-limited by `snapWheelCooldown`.
        private func performViewSnap(_ event: CanvasScrollEvent) {
            guard let camera = renderer?.camera else {
                return
            }

            // Momentum is the coast after the fingers lift — part of a
            // swipe that's already been dealt with.
            guard event.momentumPhase.isEmpty else {
                return
            }

            let isTrackpadSwipe = !event.phase.isEmpty
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                snapAccumulated = .zero
                snapSwipeConsumed = false
            }
            defer {
                if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                    snapAccumulated = .zero
                    snapSwipeConsumed = false
                }
            }

            if isTrackpadSwipe {
                guard !snapSwipeConsumed else {
                    return
                }
            } else {
                guard event.timestamp - lastWheelSnapTime >= snapWheelCooldown else {
                    return
                }
            }

            snapAccumulated.x += event.scrollingDeltaX
            snapAccumulated.y += event.scrollingDeltaY

            // A wheel notch is one or two "lines", not trackpad points.
            let threshold = event.hasPreciseScrollingDeltas ? snapSwipeThreshold : 1
            guard hypot(snapAccumulated.x, snapAccumulated.y) >= threshold else {
                return
            }

            camera.snapToFace(forSwipe: Float(snapAccumulated.x), Float(snapAccumulated.y))

            snapAccumulated = .zero
            if isTrackpadSwipe {
                snapSwipeConsumed = true
            } else {
                lastWheelSnapTime = event.timestamp
            }
        }

        /// Scroll events carry deltas, not a running translation like a
        /// drag gesture does — this adapts one to the other so a scroll
        /// assigned to Orbit or Pan can reuse `performOrbit`/`performPan`
        /// unchanged. The scale factor roughly matches how far a drag would
        /// need to travel to produce the same-feeling amount of rotation/pan.
        private func scrollTranslation(_ event: CanvasScrollEvent) -> CGPoint {
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 4.0
            return CGPoint(x: -event.scrollingDeltaX * scale, y: event.scrollingDeltaY * scale)
        }

        /// Continuous, exponential-feeling zoom for trackpad/precise scroll.
        private func performSmoothZoom(deltaY: Float) {
            guard let camera = renderer?.camera else {
                return
            }
            let zoomSensitivity: Float = 0.5
            let delta = deltaY * zoomSensitivity
            camera.distance -= delta * (camera.distance * 0.02)
            clampZoomDistance(camera)
        }

        /// Coarser, "grainier" zoom for a standard mouse wheel: each notch
        /// moves by one fixed step rather than blending smoothly, which is
        /// how scroll-to-zoom feels on typical CAD-mouse setups.
        private func performSteppedZoom(deltaY: Float) {
            guard let camera = renderer?.camera else {
                return
            }
            guard deltaY != 0 else {
                return
            }
            let notch: Float = deltaY > 0 ? 1 : -1
            let stepPercent: Float = 0.08
            camera.distance -= notch * max(2.0, camera.distance * stepPercent)
            clampZoomDistance(camera)
        }

        /// Finer, slower zoom that keeps the world point under the cursor
        /// fixed on screen, the same way pinch-to-zoom does (see
        /// `applyZoom`). The scroll default, since a careful, cursor-
        /// anchored zoom is generally what you want from the main zoom
        /// input. The percentages here are well under `performSmoothZoom`'s
        /// 0.02 and `performSteppedZoom`'s 0.08 on purpose — this is meant
        /// to read as noticeably more controlled than either.
        private func performCursorZoom(event: CanvasScrollEvent) {
            guard let camera = renderer?.camera, let view = metalView else {
                return
            }
            let newDistance: Float
            if event.hasPreciseScrollingDeltas {
                newDistance = camera.distance - Float(event.scrollingDeltaY) * (camera.distance * 0.004)
            } else {
                guard event.scrollingDeltaY != 0 else {
                    return
                }
                let notch: Float = event.scrollingDeltaY > 0 ? 1 : -1
                newDistance = camera.distance - notch * max(1.0, camera.distance * 0.02)
            }
            applyZoom(to: newDistance, towards: event.location, in: view)
        }

        /// Shared by every cursor-anchored zoom (pinch, `.zoomToCursor` on
        /// scroll or drag): clamps `newDistance`, converts `location` (in
        /// `view`'s own coordinate space) to normalized device coords, and
        /// hands both to `Camera.zoom(to:towards:)`, which keeps whatever
        /// world point sits under that point fixed on screen.
        private func applyZoom(to newDistance: Float, towards location: CGPoint, in view: STView) {
            guard let camera = renderer?.camera else {
                return
            }
            let clamped = clampedDistance(newDistance)
            let size = view.bounds.size
            guard size.width > 0, size.height > 0 else {
                camera.distance = clamped
                return
            }
            let ndc = SIMD2<Float>(
                Float(location.x / size.width) * 2 - 1,
                Float(location.y / size.height) * 2 - 1
            )
            camera.zoom(to: clamped, towards: ndc)
        }

        /// Clamp distance to prevent clipping into target or zooming out into infinity.
        private func clampedDistance(_ distance: Float) -> Float {
            let limits = renderer?.camera.zoomLimits ?? 2...2000
            return max(limits.lowerBound, min(limits.upperBound, distance))
        }

        private func clampZoomDistance(_ camera: Camera) {
            camera.distance = clampedDistance(camera.distance)
        }

        // MARK: - True-to-life zoom (100% button)

        /// Points-per-millimeter for the physical screen this canvas is on
        /// right now — see `TrueToLife`. Falls back to
        /// its 72dpi/25.4mm-per-inch default if the
        /// view isn't in a window yet (e.g. the very first frame).
        private func truePointsPerMM() -> CGFloat {
            guard let window = metalView?.window else {
                return TrueToLife.fallbackPointsPerMM
            }
            return TrueToLife.pointsPerMM(in: window)
        }

        /// Refreshes `zoomModel.percent` from the camera's current
        /// `distance` and this view's own point size — 100 means the
        /// orthographic projection currently renders 1 mm of world space as
        /// 1 physical mm on screen. Called after every frame `MetalRenderer`
        /// draws (see `onFrameRendered`), so this stays current through
        /// interactions, window resizes/screen moves, and the one-time
        /// initial auto-fit alike, without needing a call at each of those
        /// sites individually.
        func updateZoomPercent() {
            guard let zoomModel, let camera = renderer?.camera, let view = metalView,
                  view.bounds.height > 0 else {
                return
            }
            let pointsPerWorldUnit = Float(view.bounds.height) / (2 * camera.distance * tan(camera.fov * 0.5))
            let truePointsPerWorldUnit = Float(truePointsPerMM())
            guard truePointsPerWorldUnit > 0 else {
                return
            }
            zoomModel.updatePercent(Double(pointsPerWorldUnit / truePointsPerWorldUnit) * 100)
        }

        /// Tells `onViewChange` what is on screen, when that changed since the last time.
        func reportViewport() {
            guard let onViewChange = parent.onViewChange,
                  let camera = renderer?.camera,
                  camera.isLocked2D,
                  let view = metalView,
                  view.bounds.width > 0,
                  view.bounds.height > 0 else {
                return
            }
            let halfHeight = Double(camera.distance * tan(camera.fov * 0.5))
            let halfWidth = halfHeight * Double(view.bounds.width / view.bounds.height)
            let viewport = CanvasViewport(center: SIMD2(Double(camera.target.x), Double(camera.target.y)),
                                          halfSize: SIMD2(halfWidth, halfHeight),
                                          pointsPerWorldUnit: Double(view.bounds.height) / (2 * halfHeight))
            guard viewport != lastViewport else {
                return
            }
            lastViewport = viewport
            onViewChange(viewport)
        }

        /// A point on the shapes' plane (z = 0, the shapes' own coordinates) → where it is in this
        /// view, as fractions of its size with the origin top-left (see
        /// `CanvasZoomModel.normalizedViewPoint`). The inverse of `pointerEvent(for:)`. The flat
        /// overlay is what turns with a setup (`previewTransform`), not the part.
        func normalizedViewPoint(forWorld point: CGPoint) -> CGPoint? {
            normalizedViewPoint(forWorld3D: SIMD3<Float>(Float(point.x), Float(point.y), 0),
                                through: renderer?.previewTransform ?? matrix_identity_float4x4)
        }

        /// Same, for a point at any height.
        func normalizedViewPoint(forWorld3D point: SIMD3<Float>) -> CGPoint? {
            normalizedViewPoint(forWorld3D: point, through: renderer?.partTransform ?? matrix_identity_float4x4)
        }

        private func normalizedViewPoint(forWorld3D point: SIMD3<Float>, through transform: simd_float4x4) -> CGPoint? {
            guard let camera = renderer?.camera else {
                return nil
            }
            let halfHeight = camera.distance * tan(camera.fov * 0.5)
            let halfWidth = halfHeight * camera.aspectRatio
            guard halfWidth > 0, halfHeight > 0 else {
                return nil
            }
            // The point is in its own frame: where that is turned to is where it shows
            let turned = transform * SIMD4<Float>(point, 1)
            let offset = SIMD3<Float>(turned.x, turned.y, turned.z) - camera.target
            let ndcX = simd_dot(offset, camera.right) / halfWidth
            let ndcY = simd_dot(offset, camera.up) / halfHeight
            return CGPoint(x: CGFloat((ndcX + 1) / 2), y: CGFloat(1 - (ndcY + 1) / 2))
        }

        /// Sets `camera.distance` so 1 mm of world space renders as 1
        /// physical mm on screen — the inverse of the measurement
        /// `updateZoomPercent` makes. Installed as `zoomModel.resetAction`
        /// in `makeNSView`; the triggered `draw()` below reports the result
        /// back through `onFrameRendered` → `updateZoomPercent`, so this
        /// doesn't need to update `zoomModel` itself.
        func resetToTrueToLife() {
            guard let camera = renderer?.camera, let view = metalView, view.bounds.height > 0 else {
                return
            }
            let truePointsPerWorldUnit = Float(truePointsPerMM())
            guard truePointsPerWorldUnit > 0 else {
                return
            }
            let newDistance = Float(view.bounds.height) / (2 * tan(camera.fov * 0.5) * truePointsPerWorldUnit)
            camera.distance = clampedDistance(newDistance)
            metalView?.draw()
        }
    }
}

// MARK: - Gestures

#if os(macOS)

extension MetalCanvasView.Coordinator {

    func installGestures(on view: MTKView, usesPointerHandler: Bool) {
        // Plain left-button drag and Shift+drag. handlePan tells these two
        // apart via the Shift modifier and looks up what each one should do
        // in CanvasInputSettings (see CanvasControlsSettingsView). With a
        // pointer handler the mouse events are forwarded directly instead
        // (a recognizer would swallow them).
        if !usesPointerHandler {
            let panGesture = NSPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            view.addGestureRecognizer(panGesture)

            // A press that doesn't move never starts the pan recognizer: this is how a click
            // on the orientation cube gets here.
            let clickGesture = NSClickGestureRecognizer(target: self, action: #selector(handleClick(_:)))
            view.addGestureRecognizer(clickGesture)
        }

        // Middle-button drag, its own recognizer so handlePan can tell it
        // apart from the two above (see `middleDragGesture`) and look
        // its own action up in CanvasInputSettings independently.
        let middleDragGesture = NSPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        middleDragGesture.buttonMask = 0x4 // middle mouse button
        view.addGestureRecognizer(middleDragGesture)
        self.middleDragGesture = middleDragGesture

        // Trackpad pinch → zoom
        let magnification = NSMagnificationGestureRecognizer(target: self, action: #selector(handleMagnification(_:)))
        view.addGestureRecognizer(magnification)
    }

    @objc func handlePan(_ gesture: NSPanGestureRecognizer) {
        // Shift+left-drag and a plain left-drag are told apart by the
        // modifier flag; middle-button drag is its own recognizer (see
        // `middleDragGesture`), never this one with the modifier held.
        let trigger: CanvasInputTrigger
        if gesture === middleDragGesture {
            trigger = .middleButton
        } else if CanvasModifiers.current.contains(.shift) {
            trigger = .modified
        } else {
            trigger = .primary
        }
        let translation = gesture.translation(in: gesture.view)
        let location = gesture.view.map { gesture.location(in: $0) } ?? .zero
        // A drag that starts on the orientation cube orbits, whatever the drag is assigned to.
        let isEnding = [.ended, .cancelled, .failed].contains(gesture.state)
        if trigger != .middleButton,
           orbitIfDraggingCube(began: gesture.state == .began, ended: isEnding,
                               location: location, translation: translation) {
            gesture.setTranslation(.zero, in: gesture.view)
            return
        }
        applyDrag(trigger: trigger, translation: translation, location: location)
        gesture.setTranslation(.zero, in: gesture.view)
    }

    @objc func handleClick(_ gesture: NSClickGestureRecognizer) {
        guard gesture.state == .ended, let view = gesture.view else {
            return
        }
        let location = gesture.location(in: view)
        if isOnOrientationCube(location) {
            snapToCubeFace(at: location)
        }
    }

    @objc func handleMagnification(_ gesture: NSMagnificationGestureRecognizer) {
        guard gesture.state == .changed, let view = gesture.view else {
            return
        }
        applyPinch(distanceScale: 1 - Float(gesture.magnification), location: gesture.location(in: view), in: view)
        gesture.magnification = 0
    }
}

#else

/// Touch: one finger drags like the left mouse button, two fingers drag like the middle one
/// (pan, by default) and pinch zooms. With a pointer handler (CAM) one finger goes to the
/// handler directly, see `InteractiveMTKView`.
extension MetalCanvasView.Coordinator: UIGestureRecognizerDelegate {

    func installGestures(on view: MTKView, usesPointerHandler: Bool) {
        if !usesPointerHandler {
            let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            panGesture.minimumNumberOfTouches = 1
            panGesture.maximumNumberOfTouches = 1
            panGesture.delegate = self
            view.addGestureRecognizer(panGesture)

            let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tapGesture.delegate = self
            view.addGestureRecognizer(tapGesture)
        }

        let twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.delegate = self
        view.addGestureRecognizer(twoFingerPan)
        middleDragGesture = twoFingerPan

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        view.addGestureRecognizer(pinch)
    }

    @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let view = gesture.view else {
            return
        }
        let trigger: CanvasInputTrigger
        if gesture === middleDragGesture {
            trigger = .middleButton
        } else if CanvasModifiers(gesture.modifierFlags).contains(.shift) {
            trigger = .modified
        } else {
            trigger = .primary
        }
        // UIKit's y points down, the camera code's up
        let translation = gesture.translation(in: view)
        let flipped = CGPoint(x: translation.x, y: -translation.y)
        let location = view.canvasPoint(gesture.location(in: view))
        // A drag that starts on the orientation cube orbits, whatever the drag is assigned to.
        let isEnding = [.ended, .cancelled, .failed].contains(gesture.state)
        if trigger != .middleButton,
           orbitIfDraggingCube(began: gesture.state == .began, ended: isEnding,
                               location: location, translation: flipped) {
            gesture.setTranslation(.zero, in: view)
            return
        }
        applyDrag(trigger: trigger, translation: flipped, location: location)
        gesture.setTranslation(.zero, in: view)
    }

    /// A tap on the orientation cube. Canvases with a pointer handler get their taps through
    /// `handleMouseUp` instead.
    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let view = gesture.view else {
            return
        }
        let location = view.canvasPoint(gesture.location(in: view))
        if isOnOrientationCube(location) {
            snapToCubeFace(at: location)
        }
    }

    @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .changed, let view = gesture.view else {
            return
        }
        // `scale` is the spread since the last reset: fingers twice as far apart = half the distance
        applyPinch(distanceScale: Float(1 / max(gesture.scale, 0.01)),
                   location: view.canvasPoint(gesture.location(in: view)),
                   in: view)
        gesture.scale = 1
    }

    /// Pinching and dragging with two fingers happen together.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}

#endif
