//
//  CAMSelectionOverlay.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 21.09.2026.
//
//  What `D2_ObjectNode` draws on top of a selected object — the dashed
//  bounding box and the rotation-center handle — as `RenderObject`s. The
//  handle isn't decoration: it's the grab point for drag-to-move (see
//  `CAMCanvasInteraction`), so it has to exist in the Metal view for that
//  interaction to be discoverable at all.
//
//  Both are placed through `D2_Object.worldPoint(fromLocal:)`, the same
//  mapping the shapes themselves go through, so they stay glued to the
//  object however it's moved, scaled or rotated.
//

import Foundation
import CoreGraphics

enum CAMSelectionOverlay {

    /// Dash length in points on screen (Metal dashes are on/off runs of this length), so the box
    /// looks the same at any zoom. `D2_ObjectNode` uses a [6, 4] pattern; close enough for now —
    /// visual parity is step 5.
    static let dashLength: Float = 6

    /// Width of the dashed box in points on screen, at any zoom.
    static let boxLineWidth: Float = 2

    /// Width of the handle's ring and cross, in points on screen.
    static let handleLineWidth: Float = 2

    // The handle's size in the object's local units, so it scales with the object. A bit smaller
    // than `CenterShapeLayer`'s (3.5 and 7): it only has to be seen and grabbed.
    private static let handleRadius: CGFloat = 2.5
    private static let handleCrossSize: CGFloat = 5
    private static let handleSegments = 24

    /// Dashed box + handle for one selected object. Handle first: with all
    /// of this at z = 0, the first-drawn line wins where two coincide, and
    /// the handle should be on top.
    static func renderObjects(for object: D2_Object,
                              boxColor: SIMD4<Float>,
                              handleColor: SIMD4<Float>) -> [RenderObject] {
        [rotationHandle(for: object, color: handleColor),
         selectionBox(for: object, color: boxColor)]
    }

    /// What a STEP model selected in the objects list gets, in the same look as a selected
    /// shape: the dashed box of its footprint and the handle at its middle, which is what
    /// the mouse grabs to move it (see `CAMCanvasInteraction.stepModelHandle`). Flat at z = 0,
    /// in the shapes' own frame like the rest of the overlay (`.faceOverlay`).
    static func renderObjects(forSTEPModelAt origin: SIMD2<Float>,
                              size: SIMD2<Float>,
                              boxColor: SIMD4<Float>,
                              handleColor: SIMD4<Float>) -> [RenderObject] {
        func point(_ x: Float, _ y: Float) -> SIMD3<Float> {
            SIMD3<Float>(x, y, 0)
        }

        let center = origin + size / 2
        let radius = Float(handleRadius)
        let cross = Float(handleCrossSize)

        var handle: [SIMD3<Float>] = []
        for i in 0..<handleSegments {
            let a0 = Float(i) / Float(handleSegments) * 2 * .pi
            let a1 = Float(i + 1) / Float(handleSegments) * 2 * .pi
            handle.append(point(center.x + radius * cos(a0), center.y + radius * sin(a0)))
            handle.append(point(center.x + radius * cos(a1), center.y + radius * sin(a1)))
        }
        handle.append(point(center.x - cross, center.y))
        handle.append(point(center.x + cross, center.y))
        handle.append(point(center.x, center.y - cross))
        handle.append(point(center.x, center.y + cross))

        let corners = [point(origin.x, origin.y), point(origin.x + size.x, origin.y),
                       point(origin.x + size.x, origin.y + size.y), point(origin.x, origin.y + size.y)]

        // Handle first, like `renderObjects(for:)`: it should win where lines coincide
        return [RenderObject(role: .faceOverlay, points: handle, color: handleColor, primitive: .lineList,
                             lineWidth: handleLineWidth),
                RenderObject(role: .faceOverlay, points: closedSegments(corners), color: boxColor,
                             primitive: .lineList, isDashed: true, dashLength: dashLength,
                             lineWidth: boxLineWidth)]
    }

    /// The outline through `corners` as disconnected segments, closed back to the first corner.
    /// Wide lines are drawn for line lists only; the dash runs on across the segments because
    /// each one starts where the last ended.
    private static func closedSegments<Point>(_ corners: [Point]) -> [Point] {
        corners.indices.flatMap { i in
            [corners[i], corners[(i + 1) % corners.count]]
        }
    }

    private static func selectionBox(for object: D2_Object, color: SIMD4<Float>) -> RenderObject {
        let w = object.originalSize.width
        let h = object.originalSize.height
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0),
                       CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]
        return RenderObject(points: closedSegments(corners.map { simd(object.worldPoint(fromLocal: $0)) }),
                            color: color,
                            primitive: .lineList,
                            isDashed: true,
                            dashLength: dashLength,
                            lineWidth: boxLineWidth)
    }

    /// A ring plus a cross, as disconnected segments, `handleLineWidth` wide. No filled dot like
    /// the CoreAnimation one — QA item.
    private static func rotationHandle(for object: D2_Object, color: SIMD4<Float>) -> RenderObject {
        let cx = object.originalSize.width / 2
        let cy = object.originalSize.height / 2

        func local(_ dx: CGFloat, _ dy: CGFloat) -> SIMD3<Float> {
            simd(object.worldPoint(fromLocal: CGPoint(x: cx + dx, y: cy + dy)))
        }

        var points: [SIMD3<Float>] = []

        for i in 0..<handleSegments {
            let a0 = CGFloat(i) / CGFloat(handleSegments) * 2 * .pi
            let a1 = CGFloat(i + 1) / CGFloat(handleSegments) * 2 * .pi
            points.append(local(handleRadius * cos(a0), handleRadius * sin(a0)))
            points.append(local(handleRadius * cos(a1), handleRadius * sin(a1)))
        }

        points.append(local(-handleCrossSize, 0))
        points.append(local(handleCrossSize, 0))
        points.append(local(0, -handleCrossSize))
        points.append(local(0, handleCrossSize))

        return RenderObject(points: points, color: color, primitive: .lineList, lineWidth: handleLineWidth)
    }

    private static func simd(_ point: CGPoint) -> SIMD3<Float> {
        SIMD3<Float>(Float(point.x), Float(point.y), 0)
    }
}

/// What the toolpath scrubber puts on the canvas: the part of the toolpath cut
/// so far, and the cutter where it is.
enum CAMToolpathScrubOverlay {

    /// Same blue as every other toolpath on the canvas (`CAMSceneModel.Style.toolpathColor`).
    private static let pathColor = CAMSceneModel.Style.toolpathColor

    /// The whole toolpath; the scrubber narrows what is drawn with
    /// `visibleVertexCount`, so this is built once per generation.
    /// Role `.toolpathCutting` is how the scene's fast path finds it again.
    static func pathObject(for data: ToolpathScrubData) -> RenderObject {
        RenderObject(role: .toolpathCutting, points: data.points, color: pathColor, primitive: .lineList)
    }

    /// The cutter at `position` (its tip): the same solids the controller draws (the tool's tip
    /// shape and coated flutes, and the steel shank). Role `.tool`, so the scene's fast path
    /// swaps them in place as the slider moves.
    static func marker(at position: SIMD3<Float>, tool: Tool) -> [RenderObject] {
        RenderObject.tool(for: tool, at: position)
    }
}
