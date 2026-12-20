//
//  CADTheme.swift
//  Stratum CNC
//
//  The colors of the 2D CAD canvas in the light and the dark theme. Dark is the StratumCAD demo's:
//  a dark ground, a grid with a line every 10 mm (a stronger one every 50 mm), the X axis in red and
//  the Y axis in green. Light is the same grid on a light ground. The colors the drawing and the
//  rubber band are made in are for the dark ground, so `adapt` turns them to the theme.
//

import simd

struct CADTheme {

    let isDark: Bool

    /// What the canvas is cleared to with the background on.
    let ground: SIMD4<Float>
    /// What the canvas is cleared to with the background off: the neutral color the other canvases use.
    let plain: SIMD4<Float>
    let minorColor: SIMD4<Float>
    let majorColor: SIMD4<Float>
    let xAxisColor: SIMD4<Float>
    let yAxisColor: SIMD4<Float>

    /// What the near-white default color of the drawing becomes on a light ground.
    private static let lightInk = SIMD4<Float>(0.1, 0.1, 0.12, 1)

    init(isDark: Bool) {
        self.isDark = isDark
        if isDark {
            ground = SIMD4(0.1, 0.11, 0.13, 1)
            plain = SIMD4(0.2, 0.2, 0.2, 1)
            minorColor = SIMD4(0.17, 0.18, 0.21, 1)
            majorColor = SIMD4(0.24, 0.25, 0.29, 1)
            xAxisColor = SIMD4(0.7, 0.2, 0.2, 1)
            yAxisColor = SIMD4(0.2, 0.6, 0.2, 1)
        } else {
            ground = SIMD4(0.96, 0.96, 0.975, 1)
            plain = SIMD4(1, 1, 1, 1)
            minorColor = SIMD4(0.89, 0.9, 0.92, 1)
            majorColor = SIMD4(0.78, 0.8, 0.84, 1)
            xAxisColor = SIMD4(0.85, 0.25, 0.25, 1)
            yAxisColor = SIMD4(0.2, 0.65, 0.25, 1)
        }
    }

    /// A color made for the dark ground, as it is drawn in this theme. On the light ground the
    /// near-white default turns to ink and every other color gets darker, so yellow and cyan
    /// can still be read.
    func adapt(_ color: SIMD4<Float>) -> SIMD4<Float> {
        guard !isDark else {
            return color
        }
        let brightest = max(color.x, color.y, color.z)
        let darkest = min(color.x, color.y, color.z)
        if darkest > 0.85 && brightest - darkest < 0.1 {
            return Self.lightInk
        }
        return SIMD4(color.x * 0.7, color.y * 0.7, color.z * 0.7, color.w)
    }
}
