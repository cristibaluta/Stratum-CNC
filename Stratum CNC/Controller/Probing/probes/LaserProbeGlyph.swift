//
//  LaserProbeGlyph.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 01.12.2026.
//

import SwiftUI

/// The laser probe, upright and drawn after the real one (cable left out): a steel shank and
/// neck, a steel ring on the black body, the angled cable housing on its left, the
/// engraving along the body, then a steel barrel and a small stepped pin.
struct LaserProbeGlyph: View {

    /// The drawing's own proportions, in design units: x = 0 is the axis of the shank and
    /// the pin, y = 0 the top of the shank.
    private static let bounds = CGRect(x: -357, y: 0, width: 482, height: 1095)

    var body: some View {
        ProbeGlyphCanvas(bounds: Self.bounds) { p in
            // Back to front: the body overlaps the top of the barrel.
            Self.drawBarrelAndPin(p)
            Self.drawCableHousing(p)
            Self.drawBody(p)
            Self.drawShank(p)
            Self.drawEngraving(p)
        }
    }

    // MARK: Parts

    /// The steel barrel under the body, and the stepped pin with its collar.
    private static func drawBarrelAndPin(_ p: ProbePainter) {
        p.steelPart(-29, 1035, 58, 60, bottom: 10, darker: 0.05)
        p.steelPart(-37, 1015, 74, 28, bottom: 6)
        p.steelPart(-92, 850, 184, 170, bottom: 14)
    }

    /// The cable housing on the left: flat faces, a long chamfer at the bottom, one small hole.
    private static func drawCableHousing(_ p: ProbePainter) {
        var housing = Path()
        housing.move(to: p.point(-348, 322))
        housing.addLine(to: p.point(-115, 318))
        housing.addLine(to: p.point(-115, 870))
        housing.addLine(to: p.point(-170, 866))
        housing.addLine(to: p.point(-357, 590))
        housing.closeSubpath()
        p.context.fill(housing, with: .color(Color(white: 0.15)))
        p.context.stroke(housing, with: p.outline, lineWidth: 0.8)
        p.context.fill(Path(ellipseIn: p.rect(-235, 455, 20, 20)), with: .color(Color(white: 0.02)))
    }

    /// The black body, with a steel ring at its top end.
    private static func drawBody(_ p: ProbePainter) {
        let body = p.rect(-120, 300, 240, 570)
        p.part(body, corners: p.radii(top: 4, bottom: 16), shading: p.matte(body, darker: 0.08))
        p.steelPart(-118, 285, 236, 30, top: 6, darker: 0.02)
    }

    /// The neck and the steel shank that goes into the spindle.
    private static func drawShank(_ p: ProbePainter) {
        p.steelPart(-30, 235, 60, 60, darker: 0.12)
        p.steelPart(-45, 0, 90, 262, top: 8)
    }

    /// A faint divider and "MAKERA", reading downward along the body.
    private static func drawEngraving(_ p: ProbePainter) {
        var divider = Path()
        divider.move(to: p.point(-38, 322))
        divider.addLine(to: p.point(-38, 858))
        p.context.stroke(divider, with: .color(Color(white: 0.32, opacity: 0.7)), lineWidth: max(0.6, 2 * p.scale))

        guard p.scale > 0.1 else {
            return
        }
        var lettering = p.context
        let center = p.point(15, 575)
        lettering.translateBy(x: center.x, y: center.y)
        lettering.rotate(by: .degrees(90))
        lettering.draw(Text("MAKERA").font(.system(size: 100 * p.scale, weight: .bold)).foregroundStyle(Color(white: 0.34)),
                       at: .zero, anchor: .center)
    }
}
