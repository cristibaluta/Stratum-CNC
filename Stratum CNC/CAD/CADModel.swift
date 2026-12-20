//
//  CADModel.swift
//  Stratum CNC
//
//  The state of the 2D CAD screen: what its canvas shows, the drawing tool picked in the title bar,
//  and the StratumCAD session that holds the drawing. Like the demo's model, it is the only thing
//  that talks to the session: every click ends up as command text sent to `session.execute`, and
//  the rubber band while drawing comes from `session.preview`.
//

import SwiftUI
import StratumCAD

/// Shows the cursor position. Only the view that reads it redraws when the mouse moves.
@MainActor
final class CADCursorReadout: ObservableObject {

    @Published var point: SIMD2<Double>?

    var text: String {
        guard let point else {
            return "X –   Y –"
        }
        return "X \(CADText.format(point.x))   Y \(CADText.format(point.y))"
    }
}

/// Hands the rubber band straight to the canvas, without going through SwiftUI.
/// The canvas sets `handler` when it is created.
@MainActor
final class CADPreviewChannel {

    var handler: (([CADLineBatch]) -> Void)?
}

@MainActor
final class CADModel: ObservableObject {

    /// The drawing.
    let session = CADSession()
    let readout = CADCursorReadout()
    let previewChannel = CADPreviewChannel()

    /// The layers the person switched off in the legend.
    @Published var hiddenLayers: Set<CanvasLayer> = []

    /// Changing this value puts the camera back to the start view.
    @Published private(set) var resetViewToken = 0

    /// The layers the canvas has, in the order the legend lists them.
    let layers: [CanvasLayer] = [.background]

    // What the canvas draws.
    @Published private(set) var documentBatches: [CADLineBatch] = []
    @Published private(set) var documentRevision = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    // Drawing with the mouse.
    /// The shape tool picked in the title bar; nil means the mouse only pans and zooms.
    @Published var tool: DrawTool? {
        didSet {
            if tool != oldValue {
                cancelDrawing()
            }
        }
    }
    /// The points clicked so far for the shape being drawn.
    @Published private(set) var pending: [SIMD2<Double>] = []
    @Published var polygonSides = 6
    @Published var polygonCircumscribed = false
    @Published var arcMode = ArcMode.threePoints
    /// The polyline tool: the segments clicked from now on are arcs tangent to the previous segment.
    @Published var polylineArcs = false
    @Published var slotWidth = 10.0
    /// Slot tool: the two clicks are the outermost ends (overall) instead of the arc centers.
    @Published var slotOverall = false

    private var cursor: SIMD2<Double>?
    /// For the polyline tool: whether the segment that ends on each clicked point after the first is an arc.
    private var arcFlags: [Bool] = []
    /// Not published: a new rubber band goes to the canvas directly, so it never redraws the window.
    private var previewBatches: [CADLineBatch] = [] {
        didSet {
            previewChannel.handler?(previewBatches)
        }
    }
    private var generation = 0
    private var previewRunning = false
    private var previewDirty = false

    init() {
        Task {
            await refresh()
        }
    }

    // MARK: - Layers and view

    func isVisible(_ layer: CanvasLayer) -> Bool {
        !hiddenLayers.contains(layer)
    }

    func setVisible(_ layer: CanvasLayer, _ visible: Bool) {
        if visible {
            hiddenLayers.remove(layer)
        } else {
            hiddenLayers.insert(layer)
        }
    }

    func resetView() {
        resetViewToken += 1
    }

    // MARK: - Commands

    func undo() async {
        await send("U")
        await refresh()
    }

    func redo() async {
        await send("REDO")
        await refresh()
    }

    private func send(_ command: String) async {
        let result = await session.execute(command)
        if result.succeeded {
            errorMessage = nil
        } else {
            let message = result.errorMessage ?? result.messages.first
            var text = message?.text ?? "The command failed"
            if let range = message?.range {
                text += " (column \(range.lowerBound + 1))"
            }
            errorMessage = text
        }
    }

    /// Redraws the document from a fresh snapshot.
    private func refresh() async {
        let snapshot = await session.snapshot()
        let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize, origin: .zero)
        documentBatches = CADDraw.lineBatches(from: batch)
        documentRevision += 1
        canUndo = await session.canUndo
        canRedo = await session.canRedo
    }

    // MARK: - Drawing with the mouse

    func hover(_ point: SIMD2<Double>?) {
        cursor = point
        readout.point = point
        updatePreview()
    }

    func click(_ point: SIMD2<Double>) {
        guard let tool else {
            return
        }
        if let last = pending.last, last.distance(to: point) < 1e-9 {
            return
        }
        if tool == .polyline && !pending.isEmpty {
            arcFlags.append(polylineArcs)
        }
        pending.append(point)

        // A point is complete after one click, an arc after three, the other shapes after two;
        // a line, polyline or spline goes on until it is finished.
        if tool.clicksNeeded > 0 && pending.count == tool.clicksNeeded {
            guard let command = shapeCommand(tool, pending) else {
                pending.removeLast()
                return
            }
            cancelDrawing()
            Task {
                await send(command)
                await refresh()
            }
            return
        }
        updatePreview()
    }

    /// Sends the points clicked so far as one LINE, PLINE or SPLINE command, which is one undo step.
    /// With `close`, the last segment goes back to the first point. Only the line, polyline and spline tools use this.
    func finish(close: Bool = false) async {
        guard tool == .line || tool == .polyline || tool == .spline, pending.count >= 2 else {
            cancelDrawing()
            return
        }
        var command: String
        if tool == .polyline {
            command = CADText.plineCommand(pending, arcs: arcFlags)
        } else if tool == .spline {
            command = CADText.splineCommand(pending)
        } else {
            command = CADText.lineCommand(pending)
        }
        if close && pending.count >= 3 {
            command += " C"
        }
        cancelDrawing()
        await send(command)
        await refresh()
    }

    func cancelDrawing() {
        generation += 1
        pending = []
        arcFlags = []
        previewBatches = []
    }

    /// The command that draws a shape from its clicked points, or nil when they make no shape
    /// (a rectangle with no width or height, a polygon with no size).
    private func shapeCommand(_ tool: DrawTool, _ points: [SIMD2<Double>]) -> String? {
        switch tool {
        case .line:
            return points.count >= 2 ? CADText.lineCommand(points) : nil
        case .polyline:
            guard points.count >= 2 else {
                return nil
            }
            // While drawing, the last point is the cursor, whose segment follows the toggle.
            var flags = arcFlags
            while flags.count < points.count - 1 {
                flags.append(polylineArcs)
            }
            return CADText.plineCommand(points, arcs: flags)
        case .rectangle:
            guard points.count == 2 else {
                return nil
            }
            let a = points[0]
            let b = points[1]
            guard abs(a.x - b.x) > 1e-9, abs(a.y - b.y) > 1e-9 else {
                return nil
            }
            return "RECTANG \(CADText.format(a)) \(CADText.format(b))"
        case .polygon:
            guard points.count == 2, polygonSides >= 3 else {
                return nil
            }
            // The second click is the radius point: a corner, or the middle of a side when circumscribed.
            guard points[0].distance(to: points[1]) > 0.001 else {
                return nil
            }
            let mode = polygonCircumscribed ? "C" : "I"
            return "POLYGON \(polygonSides) \(CADText.format(points[0])) \(mode) \(CADText.format(points[1]))"
        case .slot:
            guard points.count == 2, points[0].distance(to: points[1]) > 0.001 else {
                return nil
            }
            let type = slotOverall ? "O" : "C"
            return "SLOT \(type) \(CADText.format(points[0])) \(CADText.format(points[1])) \(CADText.format(slotWidth))"
        case .spline:
            return points.count >= 2 ? CADText.splineCommand(points) : nil
        case .point:
            guard points.count == 1 else {
                return nil
            }
            return "POINT " + CADText.format(points[0])
        case .circle:
            guard points.count == 2 else {
                return nil
            }
            let radius = points[0].distance(to: points[1])
            guard radius > 0.001 else {
                return nil
            }
            return "CIRCLE \(CADText.format(points[0])) \(CADText.format(radius))"
        case .arc:
            // With two points so far the rubber band is the line to the cursor.
            if points.count == 2 {
                return CADText.lineCommand(points)
            }
            guard points.count == 3 else {
                return nil
            }
            return arcMode.command(points)
        }
    }

    /// The rubber band: the command with the cursor as its last point, drawn by `preview`.
    /// While one preview is being computed, newer mouse moves are not queued one by one: when it
    /// finishes, only the latest cursor position is used.
    private func updatePreview() {
        previewDirty = true
        guard !previewRunning else {
            return
        }
        previewRunning = true
        Task {
            while previewDirty {
                previewDirty = false
                let token = generation
                guard let tool, let cursor, !pending.isEmpty || tool == .point,
                      let command = shapeCommand(tool, pending + [cursor]) else {
                    previewBatches = []
                    continue
                }
                let result = await session.preview(command, pixelSize: CADDraw.flattenPixelSize)
                guard token == generation else {
                    continue
                }
                previewBatches = result.succeeded
                    ? CADDraw.lineBatches(from: result.batch, color: CADDraw.previewColor)
                    : []
            }
            previewRunning = false
        }
    }
}
