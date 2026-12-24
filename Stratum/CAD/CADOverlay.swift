//
//  CADOverlay.swift
//  Stratum CNC
//
//  The helpers that draw the selection and snap feedback over the 2D CAD canvas: rings, markers,
//  selection rectangles and their colors. Taken from the StratumCAD demo.
//

import Foundation
import simd
import StratumCAD

enum CADOverlay {

    /// The object under the cursor while selecting or picking.
    static let pickColor = SIMD4<Float>(0.2, 0.9, 1.0, 1.0)

    /// The alignment lines and the points they come from.
    static let trackingColor = SIMD4<Float>(0.55, 0.8, 1.0, 1.0)

    /// A segment whose distance runs along it, for a dashed batch.
    static func dashedSegmentVertices(from a: SIMD2<Double>,
                                      to b: SIMD2<Double>,
                                      color: SIMD4<Float>) -> [CADVertex] {
        [CADVertex(position: SIMD3(Float(a.x), Float(a.y), 0), color: color, dist: 0),
         CADVertex(position: SIMD3(Float(b.x), Float(b.y), 0), color: color, dist: Float(a.distance(to: b)))]
    }

    /// One batch of lines, or nil for no vertices.
    static func batch(_ vertices: [CADVertex], isDashed: Bool = false, dashLength: Float = 3) -> CADLineBatch? {
        guard !vertices.isEmpty else {
            return nil
        }
        return CADLineBatch(vertices: vertices, isDashed: isDashed, dashLength: dashLength)
    }

    /// A ring of `radius` around `center`, as a line list.
    static func ringVertices(center: SIMD2<Double>,
                             radius: Double,
                             color: SIMD4<Float>,
                             segments: Int = 32) -> [CADVertex] {
        var out: [CADVertex] = []
        for i in 0..<segments {
            let a0 = 2 * Double.pi * Double(i) / Double(segments)
            let a1 = 2 * Double.pi * Double(i + 1) / Double(segments)
            let p0 = center + SIMD2(cos(a0), sin(a0)) * radius
            let p1 = center + SIMD2(cos(a1), sin(a1)) * radius
            out.append(CADVertex(position: SIMD3(Float(p0.x), Float(p0.y), 0), color: color, dist: 0))
            out.append(CADVertex(position: SIMD3(Float(p1.x), Float(p1.y), 0), color: color, dist: 0))
        }
        return out
    }

    /// The marker of a snap.
    static let snapColor = SIMD4<Float>(0.3, 1.0, 0.3, 1.0)
    /// The colour of the selected objects in the Select tool.
    static let selectedColor = SIMD4<Float>(0.4, 0.7, 1.0, 1.0)
    /// The outline of a window (fully inside) and of a crossing (touching) selection.
    static let windowColor = SIMD4<Float>(0.3, 0.5, 1.0, 1.0)
    static let crossingColor = SIMD4<Float>(0.3, 0.9, 0.4, 1.0)

    static func boxColor(_ mode: CAD.BoxSelectionMode) -> SIMD4<Float> {
        mode == .window ? windowColor : crossingColor
    }

    /// The outline of the rectangle with corners `a` and `b`, as a line list of four segments.
    static func rectangleVertices(from a: SIMD2<Double>,
                                  to b: SIMD2<Double>,
                                  color: SIMD4<Float>) -> [CADVertex] {
        let corners = [SIMD2(a.x, a.y), SIMD2(b.x, a.y), SIMD2(b.x, b.y), SIMD2(a.x, b.y)]
        var out: [CADVertex] = []
        for i in 0..<4 {
            let start = corners[i]
            let end = corners[(i + 1) % 4]
            let length = Float(start.distance(to: end))
            out.append(CADVertex(position: SIMD3(Float(start.x), Float(start.y), 0), color: color, dist: 0))
            out.append(CADVertex(position: SIMD3(Float(end.x), Float(end.y), 0), color: color, dist: length))
        }
        return out
    }

    /// The marker of a snap kind, `size` being its half width: a square for an endpoint, a triangle for a
    /// midpoint, a circle for a center, an X for an intersection, a circle on a line for a tangent, a right
    /// angle for a perpendicular and an hourglass for the nearest point.
    static func snapMarkerVertices(kind: CAD.SnapKind,
                                   at c: SIMD2<Double>,
                                   size s: Double,
                                   color: SIMD4<Float>) -> [CADVertex] {
        func seg(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> [CADVertex] {
            segmentVertices(from: c + SIMD2(ax, ay), to: c + SIMD2(bx, by), color: color)
        }
        switch kind {
        case .endpoint:
            return seg(-s, -s, s, -s) + seg(s, -s, s, s) + seg(s, s, -s, s) + seg(-s, s, -s, -s)
        case .midpoint:
            return seg(-s, -s, s, -s) + seg(s, -s, 0, s) + seg(0, s, -s, -s)
        case .center:
            return ringVertices(center: c, radius: s, color: color, segments: 16)
        case .intersection:
            return seg(-s, -s, s, s) + seg(-s, s, s, -s)
        case .tangent:
            return ringVertices(center: c, radius: s * 0.8, color: color, segments: 16) + seg(-s, -s, s, -s)
        case .perpendicular:
            return seg(-s, -s, -s, s) + seg(-s, -s, s, -s) + seg(-s, 0, 0, 0) + seg(0, 0, 0, -s)
        case .nearest:
            return seg(-s, s, s, s) + seg(s, s, -s, -s) + seg(-s, -s, s, -s) + seg(s, -s, -s, s)
        }
    }

    /// A segment from `a` to `b`, as a line list.
    static func segmentVertices(from a: SIMD2<Double>,
                                to b: SIMD2<Double>,
                                color: SIMD4<Float>) -> [CADVertex] {
        [CADVertex(position: SIMD3(Float(a.x), Float(a.y), 0), color: color, dist: 0),
         CADVertex(position: SIMD3(Float(b.x), Float(b.y), 0), color: color, dist: 0)]
    }

    /// A small plus sign at `center`, `size` being the length of each arm.
    static func crossVertices(center: SIMD2<Double>,
                              size: Double,
                              color: SIMD4<Float>) -> [CADVertex] {
        segmentVertices(from: center - SIMD2(size, 0), to: center + SIMD2(size, 0), color: color)
            + segmentVertices(from: center - SIMD2(0, size), to: center + SIMD2(0, size), color: color)
    }
}
