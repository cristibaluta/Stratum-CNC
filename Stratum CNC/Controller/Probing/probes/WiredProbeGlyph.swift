//
//  WiredProbeGlyph.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 01.12.2026.
//

import SwiftUI

/// The 3D wired probe, seen from the side and drawn after the real one: a shank and neck, a
/// two-part steel housing with a dark ring between the halves, two side holes and the cable
/// port, the lettering, then the stylus holder with its eyelet, the stylus and the ruby ball.
///
/// Highlighted, the dark ring between the two housing halves turns light blue.
struct WiredProbeGlyph: View {

    var isHighlighted = false

    /// Free space around the probe inside the view (see `ProbeGlyphCanvas`).
    var margin: CGFloat = 0

    /// The drawing's own proportions, in design units: x = 0 is the probe's axis, y = 0 its top.
    private static let bounds = CGRect(x: -190, y: 0, width: 380, height: 977)

    var body: some View {
        ProbeGlyphCanvas(bounds: Self.bounds, margin: margin) { p in
            Self.drawHousing(p, isHighlighted: isHighlighted)
            Self.drawLettering(p)
            Self.drawStylus(p)
            Self.drawBall(p)
        }
    }

    // MARK: Parts

    /// Shank, neck, the two housing halves with the ring between them (dark, or light blue
    /// when highlighted), the two side holes and the cable port.
    private static func drawHousing(_ p: ProbePainter, isHighlighted: Bool) {
        let context = p.context

        p.steelPart(-33, 0, 66, 205, top: 12)
        p.steelPart(-24, 190, 48, 45, darker: 0.1)

        p.steelPart(-190, 225, 380, 200, top: 16)

        let ring = p.rect(-190, 425, 380, 50)
        p.part(ring, corners: p.radii(), shading: isHighlighted ? p.lightBlue(ring) : p.steel(ring, darker: 0.3))

        p.steelPart(-190, 475, 380, 220, bottom: 24)

        // The left hole is seen edge-on; the cable port is on the right.
        context.fill(Path(ellipseIn: p.rect(-184, 272, 24, 40)), with: .color(p.dark))
        p.hole(p.rect(61, 270, 44, 44))

        let port = p.rect(120, 345, 62, 72)
        context.fill(Path(roundedRect: port, cornerRadius: 12 * p.scale), with: .color(p.dark))
        context.fill(Path(roundedRect: port.insetBy(dx: 14 * p.scale, dy: 18 * p.scale), cornerRadius: 4 * p.scale),
                     with: .color(Color(white: 0.38)))
    }

    /// "MAKERA" and "3D PROBE" on the lower half of the housing.
    private static func drawLettering(_ p: ProbePainter) {
        guard p.scale > 0.1 else {
            return
        }
        p.context.draw(Text("MAKERA").font(.system(size: 62 * p.scale, weight: .black)).foregroundStyle(p.dark),
                       at: p.point(18, 555), anchor: .center)
        p.context.draw(Text("3D PROBE").font(.system(size: 46 * p.scale, weight: .semibold)).foregroundStyle(p.dark),
                       at: p.point(18, 617), anchor: .center)
    }

    /// Connector, stylus holder with its eyelet, and the stylus.
    private static func drawStylus(_ p: ProbePainter) {
        p.steelPart(-50, 695, 100, 40, bottom: 6, darker: 0.1)
        p.steelPart(-30, 735, 60, 95, bottom: 10, darker: 0.05)
        p.hole(p.rect(-4, 752, 26, 30))
        p.steelPart(-13, 825, 26, 112, darker: 0.05)
    }

    /// The ruby ball, with a highlight. Drawn larger than true scale so the tip stands out; its
    /// bottom stays at the bottom of `bounds`, so it grows upward over the end of the stylus.
    private static func drawBall(_ p: ProbePainter) {
        let ball = p.rect(-33, 911, 66, 66)
        let ruby = Gradient(stops: [
            Gradient.Stop(color: Color(red: 0.95, green: 0.55, blue: 0.65), location: 0),
            Gradient.Stop(color: Color(red: 0.78, green: 0.18, blue: 0.36), location: 0.5),
            Gradient.Stop(color: Color(red: 0.50, green: 0.08, blue: 0.22), location: 1),
        ])
        p.context.fill(Path(ellipseIn: ball),
                       with: .radialGradient(ruby,
                                             center: CGPoint(x: ball.minX + ball.width * 0.36,
                                                             y: ball.minY + ball.height * 0.34),
                                             startRadius: 0, endRadius: ball.width * 0.7))
        // A pink outline, a little darker than the ball itself.
        p.context.stroke(Path(ellipseIn: ball), with: .color(Color(red: 0.62, green: 0.09, blue: 0.29)), lineWidth: 1.2)
    }
}
