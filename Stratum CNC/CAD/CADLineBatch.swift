//
//  CADLineBatch.swift
//  Stratum CNC
//
//  What the 2D CAD canvas draws: lines with a color, built from the library's `CAD.RenderBatch`.
//  The batches are plain arrays; `CADSceneModel` turns them into the shared canvas's `RenderObject`s.
//

import Foundation
import simd
import StratumCAD

struct CADVertex {
    var position: SIMD3<Float>
    var color: SIMD4<Float>
    /// Distance along the line, for dashing.
    var dist: Float = 0
}

/// A list of line segments (two vertices each). Construction geometry is a dashed batch.
struct CADLineBatch {
    var vertices: [CADVertex]
    var isDashed = false
    var dashLength: Float = 3
    /// Width in points on screen; 0 is the usual 1px hairline.
    var lineWidth: Float = 0
}

enum CADDraw {

    static let documentColor = SIMD4<Float>(0.92, 0.93, 0.95, 1)
    /// The rubber band while drawing.
    static let previewColor = SIMD4<Float>(1.0, 0.6, 0.1, 1)
    /// Half the width of the cross that marks a POINT object, in model units (mm).
    static let pointMarkerSize: Float = 1.5
    /// Model units per pixel the circles are flattened for.
    static let flattenPixelSize = 0.05
    /// Width of the lines of the selected objects, in points on screen.
    static let selectedLineWidth: Float = 2
    /// The live dimensions of the shape being drawn.
    static let liveDimensionColor = SIMD4<Float>(0.72, 0.84, 1.0, 1)
    /// The sizes of the drawn objects, shown with the legend's Dimensions option.
    static let objectDimensionColor = SIMD4<Float>(0.58, 0.63, 0.7, 1)

    /// The dimension runs of a `CAD.RenderBatch` (lines, arrow outlines and the strokes of the text) as one
    /// batch of lines in `color`. The filled arrow triangles are left out: the outlines are drawn.
    static func dimensionBatches(from batch: CAD.RenderBatch, color: SIMD4<Float>) -> [CADLineBatch] {
        var vertices: [CADVertex] = []
        for run in batch.dimensions {
            var i = run.indexRange.lowerBound
            while i + 1 < run.indexRange.upperBound {
                let a = batch.vertices[Int(batch.indices[i])]
                let b = batch.vertices[Int(batch.indices[i + 1])]
                vertices.append(CADVertex(position: SIMD3<Float>(a.x, a.y, 0), color: color))
                vertices.append(CADVertex(position: SIMD3<Float>(b.x, b.y, 0), color: color))
                i += 2
            }
        }
        guard !vertices.isEmpty else {
            return []
        }
        return [CADLineBatch(vertices: vertices)]
    }

    /// AutoCAD colour indices 1 to 7 on a dark background; anything else is a neutral grey.
    static func color(_ c: CAD.Color) -> SIMD4<Float> {
        switch c {
        case .index(1): return SIMD4(1.0, 0.25, 0.25, 1)
        case .index(2): return SIMD4(1.0, 1.0, 0.3, 1)
        case .index(3): return SIMD4(0.3, 1.0, 0.3, 1)
        case .index(4): return SIMD4(0.3, 1.0, 1.0, 1)
        case .index(5): return SIMD4(0.4, 0.55, 1.0, 1)
        case .index(6): return SIMD4(1.0, 0.4, 1.0, 1)
        case .index(7), .byLayer, .byBlock: return documentColor
        case .index: return SIMD4(0.6, 0.6, 0.6, 1)
        case let .trueColor(r, g, b): return SIMD4(Float(r) / 255, Float(g) / 255, Float(b) / 255, 1)
        }
    }

    /// Turns the runs and point markers of a `CAD.RenderBatch` into one solid and one dashed batch.
    /// Pass `color` to draw everything in it (the preview) instead of the color of each run.
    static func lineBatches(from batch: CAD.RenderBatch,
                            color override: SIMD4<Float>? = nil,
                            dashLength: Float = 3,
                            lineWidth: Float = 0) -> [CADLineBatch] {

        var solid: [CADVertex] = []
        var dashed: [CADVertex] = []

        for run in batch.runs {
            let color = override ?? color(run.color)
            var i = run.indexRange.lowerBound
            while i + 1 < run.indexRange.upperBound {
                let a = batch.vertices[Int(batch.indices[i])]
                let b = batch.vertices[Int(batch.indices[i + 1])]
                let pa = SIMD3<Float>(a.x, a.y, 0)
                let pb = SIMD3<Float>(b.x, b.y, 0)
                let segment = [CADVertex(position: pa, color: color, dist: 0),
                               CADVertex(position: pb, color: color, dist: simd_distance(pa, pb))]
                if run.isConstruction {
                    dashed += segment
                } else {
                    solid += segment
                }
                i += 2
            }
        }

        // POINT objects are not lines: each one is drawn as a small X.
        let h = pointMarkerSize
        for marker in batch.points {
            let color = override ?? color(marker.color)
            let c = marker.position
            let ends = [SIMD2<Float>(c.x - h, c.y - h), SIMD2<Float>(c.x + h, c.y + h),
                        SIMD2<Float>(c.x - h, c.y + h), SIMD2<Float>(c.x + h, c.y - h)]
            for e in ends {
                solid.append(CADVertex(position: SIMD3<Float>(e.x, e.y, 0), color: color, dist: 0))
            }
        }

        var out: [CADLineBatch] = []
        if !solid.isEmpty {
            out.append(CADLineBatch(vertices: solid, lineWidth: lineWidth))
        }
        if !dashed.isEmpty {
            out.append(CADLineBatch(vertices: dashed, isDashed: true, dashLength: dashLength, lineWidth: lineWidth))
        }
        return out
    }
}
