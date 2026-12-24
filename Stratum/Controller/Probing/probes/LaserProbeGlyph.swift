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
///
/// Highlighted, the LED on the cable housing lights up green and a red laser beam leaves the
/// tip. The beam runs down into the free `margin` below the probe, outside the probe's own
/// bounds, and fades out before the edge of the view.
struct LaserProbeGlyph: View {

    var isHighlighted = false

    /// Free space around the probe inside the view (see `ProbeGlyphCanvas`). The beam needs
    /// the margin below the tip.
    var margin: CGFloat = 0

    /// The drawing's own proportions, in design units: x = 0 is the axis of the shank and
    /// the pin, y = 0 the top of the shank.
    private static let bounds = CGRect(x: -357, y: 0, width: 482, height: 1095)

    var body: some View {
        ProbeGlyphCanvas(bounds: Self.bounds, margin: margin) { p in
            // Back to front: the beam starts behind the tip, and the body overlaps the top of the barrel.
            if isHighlighted {
                Self.drawBeam(p)
            }
            Self.drawBarrelAndPin(p)
            Self.drawCableHousing(p)
            Self.drawBody(p)
            Self.drawShank(p)
            Self.drawEngraving(p)
            Self.drawLED(p, isOn: isHighlighted)
        }
    }

    // MARK: Parts

    /// The steel barrel under the body, and the stepped pin with its collar.
    private static func drawBarrelAndPin(_ p: ProbePainter) {
        p.steelPart(-29, 1035, 58, 60, bottom: 10, darker: 0.05)
        p.steelPart(-37, 1015, 74, 28, bottom: 6)
        p.steelPart(-92, 850, 184, 170, bottom: 14)
    }

    /// The cable housing on the left: flat faces and a long chamfer at the bottom.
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

    // MARK: Highlight

    /// The LED on the cable housing: a dark hole, or a green light with a soft glow when on.
    private static func drawLED(_ p: ProbePainter, isOn: Bool) {
        let led = p.rect(-235, 455, 20, 20)
        guard isOn else {
            p.context.fill(Path(ellipseIn: led), with: .color(Color(white: 0.02)))
            return
        }

        let green = Color(red: 0.25, green: 0.95, blue: 0.45)
        let glow = led.insetBy(dx: -led.width * 2.2, dy: -led.height * 2.2)
        let halo = Gradient(stops: [
            Gradient.Stop(color: green.opacity(0.60), location: 0),
            Gradient.Stop(color: green.opacity(0), location: 1),
        ])
        p.context.fill(Path(ellipseIn: glow),
                       with: .radialGradient(halo, center: CGPoint(x: led.midX, y: led.midY),
                                             startRadius: 0, endRadius: glow.width / 2))
        p.context.fill(Path(ellipseIn: led), with: .color(green))
        p.context.fill(Path(ellipseIn: led.insetBy(dx: led.width * 0.3, dy: led.height * 0.3)),
                       with: .color(Color.white.opacity(0.8)))
    }

    /// A red laser beam straight down from the tip, with a soft glow, fading out before the
    /// edge of the view. It lies in the margin below the probe.
    private static func drawBeam(_ p: ProbePainter) {
        let tip = p.point(0, bounds.maxY)
        let end = CGPoint(x: tip.x, y: tip.y + max(p.margin - 2, 0))
        guard end.y > tip.y else {
            return
        }

        var beam = Path()
        beam.move(to: tip)
        beam.addLine(to: end)

        let red = Color(red: 1.0, green: 0.15, blue: 0.12)
        func fading(_ opacity: Double) -> GraphicsContext.Shading {
            .linearGradient(Gradient(colors: [red.opacity(opacity), red.opacity(0)]), startPoint: tip, endPoint: end)
        }
        p.context.stroke(beam, with: fading(0.22), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        p.context.stroke(beam, with: fading(0.50), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        p.context.stroke(beam, with: fading(1.00), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

        // The bright point where the light leaves the tip.
        let glow = CGRect(x: tip.x - 7, y: tip.y - 7, width: 14, height: 14)
        let halo = Gradient(stops: [
            Gradient.Stop(color: red.opacity(0.75), location: 0),
            Gradient.Stop(color: red.opacity(0), location: 1),
        ])
        p.context.fill(Path(ellipseIn: glow),
                       with: .radialGradient(halo, center: tip, startRadius: 0, endRadius: 7))
        p.context.fill(Path(ellipseIn: CGRect(x: tip.x - 1.5, y: tip.y - 1.5, width: 3, height: 3)),
                       with: .color(Color.white.opacity(0.9)))
    }
}
