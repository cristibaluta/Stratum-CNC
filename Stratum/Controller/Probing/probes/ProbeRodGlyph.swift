//
//  ProbeRodGlyph.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 01.12.2026.
//

import SwiftUI

/// The 3D probe rod, upright and drawn after the real one: a thicker steel shank on top, the
/// black body (a little wider at the top) with the start of the cable on its left, and the
/// thin dark steel probe rod below. The cable itself is left out. No lettering.
struct ProbeRodGlyph: View {

    /// Free space around the probe inside the view (see `ProbeGlyphCanvas`).
    var margin: CGFloat = 0

    /// The drawing's own proportions, in design units: x = 0 is the axis of the shank and
    /// the rod, y = 0 the top of the shank.
    private static let bounds = CGRect(x: -255, y: 0, width: 345, height: 1110)

    var body: some View {
        ProbeGlyphCanvas(bounds: Self.bounds, margin: margin) { p in
            // Back to front: the body overlaps the top of the rod and the bottom of the shank.
            Self.drawRod(p)
            Self.drawCableStart(p)
            Self.drawShank(p)
            Self.drawBody(p)
        }
    }

    // MARK: Parts

    /// The thin probe rod, with the tiny dimple at its end.
    private static func drawRod(_ p: ProbePainter) {
        p.steelPart(-27, 770, 54, 340, bottom: 10, darker: 0.12)
        p.context.fill(Path(ellipseIn: p.rect(-9, 1100, 18, 8)), with: .color(p.dark))
    }

    /// The start of the cable: a short sleeve pointing left, with a ring at its end.
    private static func drawCableStart(_ p: ProbePainter) {
        let sleeve = p.rect(-255, 510, 200, 145)
        p.part(sleeve, corners: p.radii(leading: 24), shading: p.matte(sleeve, darker: 0.1, vertical: true))

        let ring = p.rect(-255, 502, 34, 161)
        p.part(ring, corners: p.radii(leading: 16), shading: p.matte(ring, darker: 0.05, vertical: true))
    }

    /// The thicker steel shank that goes into the spindle.
    private static func drawShank(_ p: ProbePainter) {
        p.steelPart(-46, 0, 92, 375, top: 8)
    }

    /// The black body: wider at the top, narrowing toward the rod, with rounded ends.
    private static func drawBody(_ p: ProbePainter) {
        var body = Path()
        body.move(to: p.point(-59, 366))
        body.addLine(to: p.point(59, 366))
        body.addQuadCurve(to: p.point(85, 392), control: p.point(85, 366))
        body.addLine(to: p.point(65, 758))
        body.addQuadCurve(to: p.point(37, 785), control: p.point(65, 785))
        body.addLine(to: p.point(-37, 785))
        body.addQuadCurve(to: p.point(-65, 758), control: p.point(-65, 785))
        body.addLine(to: p.point(-85, 392))
        body.addQuadCurve(to: p.point(-59, 366), control: p.point(-85, 366))
        body.closeSubpath()
        p.context.fill(body, with: p.matte(p.rect(-85, 366, 170, 419), darker: 0.1))
        p.context.stroke(body, with: p.outline, lineWidth: 0.8)
    }
}
