//
//  CADGrid.swift
//  Stratum CNC
//
//  The spacing of the 2D CAD grid at a zoom level. The canvas draws the grid with it and grid
//  snapping goes to its intersections, so the cursor always snaps to lines that are on screen.
//

import Foundation

struct CADGrid: Equatable {

    /// Distance (mm) between two neighbouring lines.
    let step: Double
    /// Every how many lines one is a major line.
    let majorEvery: Int

    /// The closest two lines get on screen, in points, before the next coarser step is used.
    private static let minSpacing = 12.0
    /// How close, in screen points, the cursor has to be to an intersection to snap to it.
    private static let snapDistance = 5.0

    /// `pixelSize` is the model units (mm) per screen point. The steps are ... 0.1, 0.5, 1, 5, 10,
    /// 50 ... mm. Each one divides the next, so zooming in only adds lines and never moves them.
    init(pixelSize: Double) {
        let smallest = max(pixelSize, 1e-9) * Self.minSpacing
        let decade = pow(10, floor(log10(smallest)))
        if smallest <= decade {
            step = decade
            majorEvery = 5
        } else if smallest <= decade * 5 {
            step = decade * 5
            majorEvery = 10
        } else {
            step = decade * 10
            majorEvery = 5
        }
    }

    /// The grid intersection closest to `point`.
    func nearest(to point: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2((point.x / step).rounded() * step,
              (point.y / step).rounded() * step)
    }

    /// How far (mm) from an intersection the cursor still snaps to it. Never more than a quarter
    /// of the step, so there is always free room between two lines that are close on screen.
    func snapRadius(pixelSize: Double) -> Double {
        min(Self.snapDistance * pixelSize, step / 4)
    }
}
