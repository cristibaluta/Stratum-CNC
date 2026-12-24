//
//  CanvasViewport.swift
//  Stratum CNC
//

import Foundation

/// The part of the XY plane that a flat (`locks2D`) canvas shows, and at what zoom.
struct CanvasViewport: Equatable {
    /// The world point (mm) in the middle of the view.
    var center: SIMD2<Double>
    /// Half the width and half the height of the view, in mm.
    var halfSize: SIMD2<Double>
    /// Screen points per mm.
    var pointsPerWorldUnit: Double
}
