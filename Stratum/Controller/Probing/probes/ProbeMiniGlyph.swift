//
//  ProbeMiniGlyph.swift
//  Stratum CNC
//
//  The probes as small flat icons, for places where the full glyphs (the ones
//  on the probe tiles) are too detailed to read. Each is the same silhouette as
//  its big version, in the same design units, but flat: no shading, lettering,
//  holes, LED or beam, and the thin parts (stylus, rod, ball) are drawn thicker
//  so they stay visible at about 24 points high.
//

import SwiftUI

struct ProbeMiniGlyph: View {

    let hardware: ProbeHardware

    private static let steel = Color(white: 0.68)
    private static let darkSteel = Color(white: 0.48)
    private static let black = Color(white: 0.17)
    private static let ruby = Color(red: 0.78, green: 0.14, blue: 0.30)

    var body: some View {
        switch hardware {
            case .metal:
                ProbeGlyphCanvas(bounds: CGRect(x: -255, y: 0, width: 345, height: 1110), draw: Self.drawRod)
            case .ruby:
                ProbeGlyphCanvas(bounds: CGRect(x: -190, y: 0, width: 380, height: 1000), draw: Self.drawWired)
            case .laser:
                ProbeGlyphCanvas(bounds: CGRect(x: -357, y: 0, width: 482, height: 1095), draw: Self.drawLaser)
        }
    }

    // MARK: Helpers

    private static func box(_ p: ProbePainter, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                            radius: CGFloat = 0, color: Color) {
        p.context.fill(Path(roundedRect: p.rect(x, y, width, height), cornerRadius: radius * p.scale),
                       with: .color(color))
    }

    private static func polygon(_ p: ProbePainter, _ points: [(CGFloat, CGFloat)], color: Color) {
        var path = Path()
        for (index, point) in points.enumerated() {
            if index == 0 {
                path.move(to: p.point(point.0, point.1))
            } else {
                path.addLine(to: p.point(point.0, point.1))
            }
        }
        path.closeSubpath()
        p.context.fill(path, with: .color(color))
    }

    // MARK: 3D probe rod

    /// The shank, the black body with the cable sleeve on its left, and the long thin rod.
    private static func drawRod(_ p: ProbePainter) {
        box(p, -40, 760, 80, 350, radius: 40, color: steel)
        box(p, -255, 510, 200, 145, radius: 30, color: darkSteel)
        box(p, -60, 0, 120, 380, radius: 14, color: steel)
        polygon(p, [(-59, 366), (59, 366), (85, 392), (65, 758), (37, 785),
                    (-37, 785), (-65, 758), (-85, 392)], color: black)
    }

    // MARK: 3D wired probe

    /// The shank, the wide steel housing with its darker ring, the stylus and the ruby ball.
    private static func drawWired(_ p: ProbePainter) {
        box(p, -45, 0, 90, 240, radius: 14, color: steel)
        box(p, -190, 225, 380, 470, radius: 24, color: steel)
        box(p, -190, 425, 380, 50, color: darkSteel)
        box(p, -60, 695, 120, 50, radius: 10, color: darkSteel)
        box(p, -42, 735, 84, 100, radius: 14, color: steel)
        box(p, -26, 825, 52, 130, color: steel)
        p.context.fill(Path(ellipseIn: p.rect(-63, 873, 126, 126)), with: .color(ruby))
    }

    // MARK: Laser wired probe

    /// The shank, the black body with the cable housing on its left, and the stepped pin.
    private static func drawLaser(_ p: ProbePainter) {
        box(p, -40, 1030, 80, 65, radius: 30, color: steel)
        box(p, -50, 1010, 100, 34, radius: 8, color: steel)
        box(p, -92, 850, 184, 170, radius: 16, color: steel)
        polygon(p, [(-348, 322), (-115, 318), (-115, 870), (-170, 866), (-357, 590)], color: darkSteel)
        box(p, -120, 300, 240, 570, radius: 16, color: black)
        box(p, -118, 285, 236, 30, radius: 6, color: steel)
        box(p, -55, 0, 110, 290, radius: 14, color: steel)
    }
}
