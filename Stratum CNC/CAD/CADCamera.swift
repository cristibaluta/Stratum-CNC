//
//  CADCamera.swift
//  Stratum CNC
//
//  The camera of the 2D CAD canvas: a flat, orthographic view of the model plane (z = 0), looking
//  straight down. The 2D canvas has no orbit, so it is just a center and a zoom (`distance`).
//  Taken from the StratumCAD demo's camera without the rotation.
//

import Foundation
import simd

final class CADCamera {

    var target = SIMD2<Float>(0, 0)
    var aspectRatio: Float = 1
    /// Zoom: the half-height of the view is tied to it, so a smaller value is closer.
    var distance: Float = 80

    static let minDistance: Float = 0.5
    static let maxDistance: Float = 5000

    private let fov: Float = 90 * (.pi / 180)

    private var halfHeight: Float {
        distance * tan(fov * 0.5)
    }

    func reset() {
        target = .zero
        distance = 80
    }

    /// Model units per screen point, for a view `viewHeight` points tall.
    func unitsPerPoint(viewHeight: Float) -> Float {
        2 * halfHeight / max(viewHeight, 1)
    }

    /// The model point under a normalized screen position (x and y in -1...1, y up).
    func modelPoint(ndc: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2<Float>(target.x + ndc.x * halfHeight * aspectRatio,
                     target.y + ndc.y * halfHeight)
    }

    func matrix() -> matrix_float4x4 {
        let halfWidth = halfHeight * aspectRatio
        return matrix_float4x4(
            SIMD4<Float>(1 / halfWidth, 0, 0, 0),
            SIMD4<Float>(0, 1 / halfHeight, 0, 0),
            SIMD4<Float>(0, 0, 0, 0),
            SIMD4<Float>(-target.x / halfWidth, -target.y / halfHeight, 0.5, 1)
        )
    }
}
