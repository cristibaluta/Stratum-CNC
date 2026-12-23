//
//  CADCornerEdit.swift
//  Stratum CNC
//
//  Fillet and Chamfer after the two lines are known: the size is dragged on the canvas or typed in the
//  overlay (`CADCornerOverlay`), the result is previewed, and OK sends the command (one undo step).
//

import Foundation
import simd
import StratumCAD

/// A fillet or chamfer that is being sized and not applied yet.
struct CornerEdit: Equatable {

    enum Handle: Equatable {
        /// The middle of the fillet arc.
        case radius
        /// The end of the chamfer on the first and on the second line.
        case first, second
    }

    let tool: ModifyTool
    let a: ModifyPick
    let b: ModifyPick
    /// Where the two lines cross.
    let meet: SIMD2<Double>
    /// Unit vectors from `meet` along the kept part of each line.
    let directionA: SIMD2<Double>
    let directionB: SIMD2<Double>
    /// How far the kept part of each line reaches from `meet`.
    let reachA: Double
    let reachB: Double
    /// The radius, or the distance on the first line.
    var first: Double
    /// Chamfer only: the distance on the second line.
    var second: Double
    /// Chamfer: both distances change together.
    var linked: Bool
    /// The tool was started from the context menu, so it ends with the edit.
    let closesTool: Bool

    /// Kept a little short of the end of a line, which the command refuses to reach.
    private static let margin = 0.01

    private var halfAngle: Double {
        acos(min(1, max(-1, simd_dot(directionA, directionB)))) / 2
    }

    private var bisector: SIMD2<Double> {
        simd_normalize(directionA + directionB)
    }

    var maxFirst: Double {
        let reach = tool == .fillet ? min(reachA, reachB) * tan(halfAngle) : (linked ? min(reachA, reachB) : reachA)
        return max(0, reach - Self.margin)
    }

    var maxSecond: Double {
        max(0, (linked ? min(reachA, reachB) : reachB) - Self.margin)
    }

    var handles: [(handle: Handle, position: SIMD2<Double>)] {
        if tool == .fillet {
            let s = sin(halfAngle)
            return [(.radius, meet + bisector * (first * (1 - s) / s))]
        }
        return [(.first, meet + directionA * first), (.second, meet + directionB * second)]
    }

    mutating func set(_ handle: Handle, to value: Double) {
        switch handle {
        case .radius:
            first = min(max(0, value), maxFirst)
        case .first:
            first = min(max(0, value), maxFirst)
            if linked {
                second = first
            }
        case .second:
            second = min(max(0, value), maxSecond)
            if linked {
                first = second
            }
        }
    }

    /// The handle follows the cursor along its axis; `step` rounds the size to what the zoom can show.
    mutating func drag(_ handle: Handle, to point: SIMD2<Double>, step: Double) {
        let offset = point - meet
        let value: Double
        switch handle {
        case .radius:
            let s = sin(halfAngle)
            value = simd_dot(offset, bisector) * s / (1 - s)
        case .first:
            value = simd_dot(offset, directionA)
        case .second:
            value = simd_dot(offset, directionB)
        }
        set(handle, to: (value / step).rounded() * step)
    }

    var command: String {
        let sizes = tool == .fillet ? CADText.format(first) : "\(CADText.format(first)) \(CADText.format(second))"
        return "\(tool.command) \(sizes) \(a.reference) \(CADText.format(a.point)) \(b.reference) \(CADText.format(b.point))"
    }
}

extension CADModel {

    /// The context menu's Fillet and Chamfer. With two lines selected their corner is edited right away,
    /// otherwise the tool starts and waits for the two clicks.
    func startCorner(_ tool: ModifyTool) {
        let ids = selection.sorted
        modifyTool = tool
        guard ids.count == 2 else {
            return
        }
        Task {
            let snapshot = await session.snapshot()
            let document = snapshot.document
            let lines: [(SIMD2<Double>, SIMD2<Double>)] = ids.compactMap { id in
                guard let entity = document.modelSpace.entities[id],
                      case let .line(start, end) = entity.curve,
                      let p = document.position(of: start),
                      let q = document.position(of: end) else {
                    return nil
                }
                return (p, q)
            }
            guard modifyTool == tool, lines.count == 2,
                  let meet = Self.crossing(lines[0], lines[1]) else {
                return
            }
            // The part kept is the longer one as seen from the corner
            let picks = zip(ids, lines).map { id, line in
                let far = simd_distance(line.0, meet) > simd_distance(line.1, meet) ? line.0 : line.1
                return ModifyPick(reference: "#\(id)", point: (meet + far) / 2, entity: id)
            }
            beginCornerEdit(tool, picks[0], picks[1], closesTool: true)
        }
    }

    private static func crossing(_ a: (SIMD2<Double>, SIMD2<Double>),
                                 _ b: (SIMD2<Double>, SIMD2<Double>)) -> SIMD2<Double>? {
        let da = a.1 - a.0
        let db = b.1 - b.0
        let denominator = da.x * db.y - da.y * db.x
        guard abs(denominator) > 1e-9 * simd_length(da) * simd_length(db) else {
            return nil
        }
        let d = b.0 - a.0
        return a.0 + da * ((d.x * db.y - d.y * db.x) / denominator)
    }

    /// Starts sizing the corner of two picked lines. Picks that make no corner are sent as they are,
    /// so the library says what is wrong with them.
    func beginCornerEdit(_ tool: ModifyTool, _ a: ModifyPick, _ b: ModifyPick, closesTool: Bool = false) {
        Task {
            let document = await session.snapshot().document
            func line(_ pick: ModifyPick) -> (SIMD2<Double>, SIMD2<Double>)? {
                guard let id = pick.entity,
                      let entity = document.modelSpace.entities[id],
                      case let .line(start, end) = entity.curve,
                      let p = document.position(of: start),
                      let q = document.position(of: end) else {
                    return nil
                }
                return (p, q)
            }
            guard modifyTool == tool, let la = line(a), let lb = line(b),
                  let meet = Self.crossing(la, lb) else {
                await sendModify(cornerCommand(tool, a, b))
                return
            }
            // Direction of the kept part, and how far it goes
            func side(_ l: (SIMD2<Double>, SIMD2<Double>), _ pick: ModifyPick) -> (SIMD2<Double>, Double) {
                var direction = simd_normalize(l.1 - l.0)
                if simd_dot(pick.point - meet, direction) < 0 {
                    direction = -direction
                }
                return (direction, max(simd_dot(l.0 - meet, direction), simd_dot(l.1 - meet, direction)))
            }
            let (directionA, reachA) = side(la, a)
            let (directionB, reachB) = side(lb, b)
            var edit = CornerEdit(tool: tool, a: a, b: b, meet: meet,
                                  directionA: directionA, directionB: directionB,
                                  reachA: reachA, reachB: reachB,
                                  first: tool == .fillet ? filletRadius : chamferFirst,
                                  second: chamferSecond,
                                  linked: chamferFirst == chamferSecond,
                                  closesTool: closesTool)
            // A size kept from before may be too big for these lines
            edit.first = min(edit.first, edit.maxFirst)
            edit.second = min(edit.second, edit.maxSecond)
            modifyPicks = [a, b]
            cornerEdit = edit
            updatePreview()
        }
    }

    /// A size typed in the overlay.
    func setCornerSize(_ handle: CornerEdit.Handle, _ value: Double) {
        cornerEdit?.set(handle, to: value)
        updatePreview()
    }

    func setCornerLinked(_ linked: Bool) {
        cornerEdit?.linked = linked
        if linked, let first = cornerEdit?.first {
            cornerEdit?.set(.first, to: first)
        }
        updatePreview()
    }

    /// OK: sends the command with the sizes as they are.
    func applyCornerEdit() async {
        guard let edit = cornerEdit, cornerError == nil else {
            return
        }
        filletRadius = edit.tool == .fillet ? edit.first : filletRadius
        if edit.tool == .chamfer {
            chamferFirst = edit.first
            chamferSecond = edit.second
        }
        await sendModify(edit.command)
        if edit.closesTool {
            modifyTool = nil
            clearSelection()
        }
    }

    func cancelCornerEdit() {
        let closesTool = cornerEdit?.closesTool == true
        cancelDrawing()
        if closesTool {
            modifyTool = nil
        }
        Task {
            await refresh()
        }
    }

    /// The preview of the corner being sized: the two lines, the result in orange and the drag handles.
    func previewCornerEdit(_ edit: CornerEdit, token: Int) async {
        let snapshot = await session.snapshot()
        let result = await session.preview(edit.command, pixelSize: CADDraw.flattenPixelSize)
        guard token == generation, cornerEdit == edit else {
            return
        }
        var batches: [CADLineBatch] = []
        let lines = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize,
                                         origin: .zero,
                                         entities: Set([edit.a.entity, edit.b.entity].compactMap { $0 }))
        batches += CADDraw.lineBatches(from: lines, color: CADOverlay.selectedColor,
                                       lineWidth: CADDraw.selectedLineWidth)
        if result.succeeded {
            batches += CADDraw.lineBatches(from: result.batch, color: CADDraw.previewColor)
        }
        cornerError = result.succeeded ? nil : "This size does not fit these lines"

        let size = viewPixelSize * 6
        var solid: [CADVertex] = []
        var dashed: [CADVertex] = []
        for (handle, position) in edit.handles {
            let color = handle == draggedHandle ? CADOverlay.pickColor : CADOverlay.snapColor
            solid += CADOverlay.ringVertices(center: position, radius: size, color: color, segments: 20)
            solid += CADOverlay.ringVertices(center: position, radius: size * 0.5, color: color, segments: 12)
            dashed += CADOverlay.dashedSegmentVertices(from: edit.meet, to: position, color: CADOverlay.trackingColor)
        }
        batches += [CADOverlay.batch(dashed, isDashed: true, dashLength: Float(viewPixelSize * 4)),
                    CADOverlay.batch(solid)].compactMap { $0 }
        previewBatches = batches
    }
}

/// Dragging the handles. Every other press is left to the camera.
extension CADModel: CanvasPointerHandler {

    func pointerDown(_ event: CanvasPointerEvent) -> CanvasPointerDragAction {
        guard let edit = cornerEdit else {
            return .camera
        }
        viewPixelSize = 1 / max(Double(event.pointsPerWorldUnit), 1e-9)
        let point = SIMD2(Double(event.worldPoint.x), Double(event.worldPoint.y))
        let nearest = edit.handles.min {
            simd_distance($0.position, point) < simd_distance($1.position, point)
        }
        guard let nearest, simd_distance(nearest.position, point) <= viewPixelSize * 14 else {
            return .camera
        }
        draggedHandle = nearest.handle
        updatePreview()
        return .handled
    }

    func pointerDragged(_ event: CanvasPointerEvent) {
        guard let handle = draggedHandle else {
            return
        }
        let point = SIMD2(Double(event.worldPoint.x), Double(event.worldPoint.y))
        // 1, 0.1 or 0.01 mm, the finest that is still about a screen point
        let step = max(0.01, min(1, pow(10, floor(log10(viewPixelSize * 2)))))
        cornerEdit?.drag(handle, to: point, step: step)
        updatePreview()
    }

    func pointerUp(_ event: CanvasPointerEvent) {
        guard draggedHandle != nil else {
            return
        }
        draggedHandle = nil
        updatePreview()
    }
}
