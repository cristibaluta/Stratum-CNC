//
//  ProbeStockDiagram.swift
//  Stratum CNC
//
//  The 2D drawings of the probing dialog. They are schematics, not to scale:
//  the probe is never told a size.
//
//    ProbeFeatureDrawing  a boss or a pocket seen from above, with the dot and
//                         the touches, used for the tiles on the first step
//    ProbeZDrawing        the probe tip over a surface, for the Z mode
//    ProbeStockDiagram    the larger drawing of the position step, where the
//                         corner is chosen and the dot pulses
//
//  Drawn in the work frame: X to the right, Y up. On the machine home is at
//  the back (see `MachineLayout`), so the front, where the person stands, is
//  at the bottom of the drawing.
//

import SwiftUI

// MARK: - Where everything sits

/// The positions of a drawing, computed once so the static drawing and the
/// interactive diagram agree.
struct ProbeSchematic {

    let plate: CGRect
    /// The boss or the pocket.
    let shape: CGRect
    let isRound: Bool
    /// Where the tip is jogged to.
    let dot: CGPoint
    /// Where the probe will touch the outline.
    let touches: [CGPoint]
    /// The four corners of `shape`, for the corner features.
    let corners: [ProbePoint: CGPoint]

    init(feature: ProbeFeature, corner: ProbePoint, in size: CGSize) {
        // The plate is the tile itself: it fills it edge to edge, so the container's one
        // border is the only outline. The shapes keep clear of the edge by their own size.
        plate = CGRect(origin: .zero, size: size)
        isRound = feature.isCenter

        if feature.isCenter {
            let side = min(plate.width, plate.height) * 0.55
            shape = CGRect(x: plate.midX - side / 2, y: plate.midY - side / 2, width: side, height: side)
            dot = CGPoint(x: shape.midX, y: shape.midY)
            touches = [CGPoint(x: shape.minX, y: shape.midY),
                       CGPoint(x: shape.maxX, y: shape.midY),
                       CGPoint(x: shape.midX, y: shape.minY),
                       CGPoint(x: shape.midX, y: shape.maxY)]
            corners = [:]
        } else {
            let width = plate.width * 0.5
            let height = plate.height * 0.55
            shape = CGRect(x: plate.midX - width / 2, y: plate.midY - height / 2, width: width, height: height)

            var points: [ProbePoint: CGPoint] = [:]
            points[.bottomLeft] = CGPoint(x: shape.minX, y: shape.maxY)
            points[.bottomRight] = CGPoint(x: shape.maxX, y: shape.maxY)
            points[.topLeft] = CGPoint(x: shape.minX, y: shape.minY)
            points[.topRight] = CGPoint(x: shape.maxX, y: shape.minY)
            corners = points

            let anchor = points[corner] ?? points[.bottomLeft] ?? .zero
            let inset = min(shape.width, shape.height) * 0.4
            dot = CGPoint(x: anchor.x + (corner.column < 0 ? inset : -inset),
                          y: anchor.y + (corner.row < 0 ? -inset : inset))
            touches = [CGPoint(x: anchor.x, y: dot.y),
                       CGPoint(x: dot.x, y: anchor.y)]
        }
    }
}

// MARK: - Boss or pocket from above

struct ProbeFeatureDrawing: View {

    let feature: ProbeFeature
    var corner: ProbePoint = .bottomLeft
    /// The tiles draw the dot themselves; the position step lets it pulse.
    var showsDot = true

    var body: some View {
        Canvas { context, size in
            let layout = ProbeSchematic(feature: feature, corner: corner, in: size)
            let line = GraphicsContext.Shading.color(.secondary)
            let accent = GraphicsContext.Shading.color(.accentColor)

            // No plate of its own: the glyph sits straight on the container, like the probes.
            // A boss is filled like a probe body and gets a drop shadow to stand up; a pocket is
            // a slightly darker hole with an inner shadow.
            let plate = Path(layout.plate)
            let outline = layout.isRound
                ? Path(ellipseIn: layout.shape)
                : Path(roundedRect: layout.shape, cornerRadius: 2)
            if !feature.isInside {
                context.fill(outline.offsetBy(dx: 4, dy: 4), with: .color(Color.black.opacity(0.22)))
                context.fill(outline, with: .color(Color.secondary.opacity(0.45)))
            } else {
                context.fill(outline, with: .color(Color.primary.opacity(0.10)))
            }
            if feature.isInside {
                // An inner shadow, only inside the pocket: the outline shifted
                // down and right leaves a strip along its top and left walls.
                context.drawLayer { layer in
                    layer.clip(to: outline)
                    var strip = plate
                    strip.addPath(outline.offsetBy(dx: 4, dy: 4))
                    layer.fill(strip, with: .color(Color.black.opacity(0.22)), style: FillStyle(eoFill: true))
                }
            }
            context.stroke(outline, with: line, lineWidth: 1.5)

            // Dashed lines from the dot to the touches, with an arrowhead on
            // the outline: out to the wall for a pocket, in from outside for a boss.
            for touch in layout.touches {
                var path = Path()
                path.move(to: layout.dot)
                path.addLine(to: touch)
                context.stroke(path, with: accent, style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                context.stroke(Self.arrowHead(at: touch, from: layout.dot, pointsOut: feature.isInside),
                               with: accent, lineWidth: 1.8)
            }

            if showsDot {
                let outer = Path(ellipseIn: CGRect(x: layout.dot.x - 7, y: layout.dot.y - 7, width: 14, height: 14))
                let inner = Path(ellipseIn: CGRect(x: layout.dot.x - 4.5, y: layout.dot.y - 4.5, width: 9, height: 9))
                context.fill(outer, with: .color(Color(white: 1, opacity: 0.9)))
                context.fill(inner, with: accent)
            }
        }
    }

    /// A small arrowhead on the dashed line, with its tip on the outline. For
    /// a pocket the probe moves out toward the wall, so it points at the wall;
    /// for a boss it comes in from outside, so it points at the center.
    private static func arrowHead(at tip: CGPoint, from dot: CGPoint, pointsOut: Bool) -> Path {
        let dx = tip.x - dot.x
        let dy = tip.y - dot.y
        let length = max((dx * dx + dy * dy).squareRoot(), 1)
        let out = CGPoint(x: dx / length, y: dy / length)
        let direction = pointsOut ? out : CGPoint(x: -out.x, y: -out.y)
        let normal = CGPoint(x: -direction.y, y: direction.x)
        let size: CGFloat = 7

        var path = Path()
        path.move(to: CGPoint(x: tip.x - direction.x * size + normal.x * size * 0.6,
                              y: tip.y - direction.y * size + normal.y * size * 0.6))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: tip.x - direction.x * size - normal.x * size * 0.6,
                                 y: tip.y - direction.y * size - normal.y * size * 0.6))
        return path
    }
}

// MARK: - Z

/// The probe tip above a surface, moving down. Side view.
struct ProbeZDrawing: View {

    /// Draw the laser's beam and focus dot in place of the probe's ball.
    var isLaser = false

    var body: some View {
        Canvas { context, size in
            let line = GraphicsContext.Shading.color(.secondary)
            let accent = GraphicsContext.Shading.color(.accentColor)

            // The surface.
            let block = CGRect(x: size.width * 0.12, y: size.height * 0.66,
                               width: size.width * 0.76, height: size.height * 0.26)
            let blockPath = Path(roundedRect: block, cornerRadius: 3)
            context.fill(blockPath, with: .color(Color.secondary.opacity(0.22)))
            context.stroke(blockPath, with: line, lineWidth: 1.5)

            if isLaser {
                let red = Color(red: 0.9, green: 0.1, blue: 0.1)
                let midX = size.width / 2
                let module = CGRect(x: midX - 12, y: size.height * 0.06, width: 24, height: size.height * 0.24)
                context.fill(Path(roundedRect: module, cornerRadius: 3), with: .color(Color.secondary.opacity(0.45)))
                var beam = Path()
                beam.move(to: CGPoint(x: midX, y: module.maxY))
                beam.addLine(to: CGPoint(x: midX, y: block.minY))
                context.stroke(beam, with: .color(red.opacity(0.75)), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                context.fill(Path(ellipseIn: CGRect(x: midX - 4, y: block.minY - 4, width: 8, height: 8)), with: .color(red))
                return
            }

            // The probe: a shank and a ball.
            let midX = size.width / 2
            let ballRadius: CGFloat = 8
            let ballY = size.height * 0.36
            let shank = CGRect(x: midX - 5, y: size.height * 0.06, width: 10, height: ballY - size.height * 0.06)
            context.fill(Path(roundedRect: shank, cornerRadius: 2), with: .color(Color.secondary.opacity(0.45)))
            let ball = Path(ellipseIn: CGRect(x: midX - ballRadius, y: ballY - ballRadius,
                                              width: ballRadius * 2, height: ballRadius * 2))
            context.fill(ball, with: .color(Color.primary.opacity(0.7)))

            // The way down.
            let top = ballY + ballRadius + 6
            let bottom = block.minY - 3
            var arrow = Path()
            arrow.move(to: CGPoint(x: midX, y: top))
            arrow.addLine(to: CGPoint(x: midX, y: bottom))
            context.stroke(arrow, with: accent, style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
            var head = Path()
            head.move(to: CGPoint(x: midX - 5, y: bottom - 7))
            head.addLine(to: CGPoint(x: midX, y: bottom))
            head.addLine(to: CGPoint(x: midX + 5, y: bottom - 7))
            context.stroke(head, with: accent, lineWidth: 1.8)
        }
    }
}

// MARK: - The three probes

/// Shared helpers for the probe drawings. A drawing is laid out in "design units" (the
/// probe's own proportions, x = 0 on its axis, y = 0 at the top) and this scales it to fit
/// the tile, so every part keeps its proportions at any size.
private struct ProbePainter {

    let context: GraphicsContext
    let scale: CGFloat
    private let originX: CGFloat
    private let originY: CGFloat

    /// `minX`...`maxX` is the width the drawing needs, `height` its height, in design units.
    init(_ context: GraphicsContext, size: CGSize, minX: CGFloat, maxX: CGFloat, height: CGFloat) {
        let fitted = min(size.height * 0.96 / height, size.width * 0.9 / (maxX - minX))
        self.context = context
        self.scale = fitted
        self.originX = (size.width - (minX + maxX) * fitted) / 2
        self.originY = (size.height - height * fitted) / 2
    }

    var dark: Color {
        Color(white: 0.10)
    }

    var outline: GraphicsContext.Shading {
        .color(Color(white: 0.25, opacity: 0.85))
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: originX + x * scale, y: originY + y * scale)
    }

    func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: originX + x * scale, y: originY + y * scale, width: width * scale, height: height * scale)
    }

    func radii(top: CGFloat = 0, bottom: CGFloat = 0) -> RectangleCornerRadii {
        RectangleCornerRadii(topLeading: top * scale, bottomLeading: bottom * scale,
                             bottomTrailing: bottom * scale, topTrailing: top * scale)
    }

    // MARK: Shading

    /// Light in the middle, darker toward both edges, like a turned cylinder. Each stop is
    /// (position across the part, brightness). `vertical` is for parts that lie sideways.
    private func across(_ frame: CGRect, _ stops: [(CGFloat, Double)], vertical: Bool = false) -> GraphicsContext.Shading {
        let gradient = Gradient(stops: stops.map { Gradient.Stop(color: Color(white: $0.1), location: $0.0) })
        let start = vertical ? CGPoint(x: frame.midX, y: frame.minY) : CGPoint(x: frame.minX, y: frame.midY)
        let end = vertical ? CGPoint(x: frame.midX, y: frame.maxY) : CGPoint(x: frame.maxX, y: frame.midY)
        return .linearGradient(gradient, startPoint: start, endPoint: end)
    }

    /// Brushed steel. `darker` shades the whole part (rings, necks).
    func steel(_ frame: CGRect, darker: Double = 0) -> GraphicsContext.Shading {
        across(frame, [(0, 0.52 - darker), (0.28, 0.90 - darker), (0.42, 0.97 - darker),
                       (0.75, 0.70 - darker), (1, 0.50 - darker)])
    }

    /// Black plastic or anodized aluminum. `darker` shades the whole part.
    func matte(_ frame: CGRect, darker: Double = 0, vertical: Bool = false) -> GraphicsContext.Shading {
        across(frame, [(0, max(0.13 - darker, 0.03)), (0.25, max(0.42 - darker, 0.05)), (0.40, max(0.34 - darker, 0.04)),
                       (0.75, max(0.20 - darker, 0.03)), (1, max(0.12 - darker, 0.03))], vertical: vertical)
    }

    // MARK: Parts

    func part(_ frame: CGRect, corners: RectangleCornerRadii, shading: GraphicsContext.Shading) {
        let path = UnevenRoundedRectangle(cornerRadii: corners).path(in: frame)
        context.fill(path, with: shading)
        context.stroke(path, with: outline, lineWidth: 0.8)
    }

    func steelPart(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                   top: CGFloat = 0, bottom: CGFloat = 0, darker: Double = 0) {
        let frame = rect(x, y, width, height)
        part(frame, corners: radii(top: top, bottom: bottom), shading: steel(frame, darker: darker))
    }

    /// A round hole or screw head: a light rim around a dark center.
    func hole(_ frame: CGRect) {
        context.fill(Path(ellipseIn: frame), with: .color(Color(white: 0.45)))
        context.fill(Path(ellipseIn: frame.insetBy(dx: frame.width * 0.18, dy: frame.height * 0.18)),
                     with: .color(dark))
    }
}

/// The probes seen from the side, each drawn after the real one: the 3D wired probe, the
/// 3D probe rod (the `.metal` case) and the laser probe.
struct ProbeHardwareDrawing: View {

    let hardware: ProbeHardware

    var body: some View {
        Canvas { context, size in
            switch hardware {
                case .ruby: Self.drawWiredProbe(into: context, size: size)
                case .laser: Self.drawLaserProbe(into: context, size: size)
                case .metal: Self.drawMetalProbe(into: context, size: size)
            }
        }
    }

    // MARK: Shared housing

    /// The wired probe's housing: shank, neck, the two-part steel housing with its dark
    /// ring, the two side holes and the cable port.
    private static func drawProbeHousing(_ p: ProbePainter, in context: GraphicsContext) {
        let dark = p.dark

        // Shank and neck.
        p.steelPart(-33, 0, 66, 205, top: 12)
        p.steelPart(-24, 190, 48, 45, darker: 0.1)

        // Housing: upper half, dark ring, lower half.
        p.steelPart(-190, 225, 380, 200, top: 16)
        p.steelPart(-190, 425, 380, 50, darker: 0.3)
        p.steelPart(-190, 475, 380, 220, bottom: 24)

        // Side holes (the left one seen edge-on) and the cable port on the right.
        context.fill(Path(ellipseIn: p.rect(-184, 272, 24, 40)), with: .color(dark))
        p.hole(p.rect(61, 270, 44, 44))

        let port = p.rect(120, 345, 62, 72)
        context.fill(Path(roundedRect: port, cornerRadius: 12 * p.scale), with: .color(dark))
        context.fill(Path(roundedRect: port.insetBy(dx: 14 * p.scale, dy: 18 * p.scale), cornerRadius: 4 * p.scale),
                     with: .color(Color(white: 0.38)))
    }

    // MARK: 3D wired probe

    /// The 3D wired probe: shank, neck, a two-part steel housing with a dark ring between
    /// the halves, the two side holes and the cable port, then the stylus holder with its
    /// eyelet, the stylus and the ruby ball. 380 x 977 design units.
    private static func drawWiredProbe(into context: GraphicsContext, size: CGSize) {
        let p = ProbePainter(context, size: size, minX: -190, maxX: 190, height: 977)
        let dark = p.dark
        drawProbeHousing(p, in: context)

        // Lettering on the lower half.
        if p.scale > 0.1 {
            context.draw(Text("MAKERA").font(.system(size: 62 * p.scale, weight: .black)).foregroundStyle(dark),
                         at: p.point(18, 555), anchor: .center)
            context.draw(Text("3D PROBE").font(.system(size: 46 * p.scale, weight: .semibold)).foregroundStyle(dark),
                         at: p.point(18, 617), anchor: .center)
        }

        // Connector, stylus holder with its eyelet, and the stylus.
        p.steelPart(-50, 695, 100, 40, bottom: 6, darker: 0.1)
        p.steelPart(-30, 735, 60, 95, bottom: 10, darker: 0.05)
        p.hole(p.rect(-4, 752, 26, 30))
        p.steelPart(-13, 825, 26, 112, darker: 0.05)

        // The ruby ball.
        let ball = p.rect(-22, 933, 44, 44)
        let ruby = Gradient(stops: [
            Gradient.Stop(color: Color(red: 0.95, green: 0.55, blue: 0.65), location: 0),
            Gradient.Stop(color: Color(red: 0.78, green: 0.18, blue: 0.36), location: 0.5),
            Gradient.Stop(color: Color(red: 0.50, green: 0.08, blue: 0.22), location: 1),
        ])
        context.fill(Path(ellipseIn: ball),
                     with: .radialGradient(ruby,
                                           center: CGPoint(x: ball.minX + ball.width * 0.36,
                                                           y: ball.minY + ball.height * 0.34),
                                           startRadius: 0, endRadius: ball.width * 0.7))
        context.stroke(Path(ellipseIn: ball), with: .color(Color.black.opacity(0.35)), lineWidth: 0.8)
    }

    // MARK: 3D probe rod

    /// The 3D probe rod, upright and drawn after the real one: a thicker steel shank on top,
    /// the black body (a little wider at the top) with the start of the cable on its left
    /// (the cable itself is left out), and the thin dark steel probe rod below.
    /// 345 x 1110 design units; x = 0 is the axis of the shank and the rod.
    private static func drawMetalProbe(into context: GraphicsContext, size: CGSize) {
        let p = ProbePainter(context, size: size, minX: -255, maxX: 90, height: 1110)

        // Thin probe rod, with the tiny dimple at its end (drawn first; the body overlaps its top).
        p.steelPart(-27, 770, 54, 340, bottom: 10, darker: 0.12)
        context.fill(Path(ellipseIn: p.rect(-9, 1100, 18, 8)), with: .color(p.dark))

        // The start of the cable: a short sleeve with a ring at its end, pointing left.
        let leftEnd = { (radius: CGFloat) in
            RectangleCornerRadii(topLeading: radius * p.scale, bottomLeading: radius * p.scale,
                                 bottomTrailing: 0, topTrailing: 0)
        }
        let sleeve = p.rect(-255, 510, 200, 145)
        p.part(sleeve, corners: leftEnd(24), shading: p.matte(sleeve, darker: 0.1, vertical: true))
        let ring = p.rect(-255, 502, 34, 161)
        p.part(ring, corners: leftEnd(16), shading: p.matte(ring, darker: 0.05, vertical: true))

        // Thicker steel shank (the body overlaps its bottom).
        p.steelPart(-46, 0, 92, 375, top: 8)

        // Black body: wider at the top, narrowing toward the rod, with rounded ends.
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
        context.fill(body, with: p.matte(p.rect(-85, 366, 170, 419), darker: 0.1))
        context.stroke(body, with: p.outline, lineWidth: 0.8)
    }

    // MARK: Laser probe

    /// The laser probe, upright and drawn after the real one (cable left out): steel shank
    /// and neck, a steel ring on the black body, the angled cable housing on its left with
    /// the lettering along the body, then a steel barrel and a small stepped pin.
    /// 482 x 1095 design units; x = 0 is the axis of the shank and the pin.
    private static func drawLaserProbe(into context: GraphicsContext, size: CGSize) {
        let p = ProbePainter(context, size: size, minX: -357, maxX: 125, height: 1095)

        // Pin and its collar, then the barrel (drawn first; the body overlaps the barrel's top).
        p.steelPart(-29, 1035, 58, 60, bottom: 10, darker: 0.05)
        p.steelPart(-37, 1015, 74, 28, bottom: 6)
        p.steelPart(-92, 850, 184, 170, bottom: 14)

        // The cable housing on the left: flat faces, a long chamfer at the bottom.
        var housing = Path()
        housing.move(to: p.point(-348, 322))
        housing.addLine(to: p.point(-115, 318))
        housing.addLine(to: p.point(-115, 870))
        housing.addLine(to: p.point(-170, 866))
        housing.addLine(to: p.point(-357, 590))
        housing.closeSubpath()
        context.fill(housing, with: .color(Color(white: 0.15)))
        context.stroke(housing, with: p.outline, lineWidth: 0.8)
        context.fill(Path(ellipseIn: p.rect(-235, 455, 20, 20)), with: .color(Color(white: 0.02)))

        // The body, with a steel ring at its top end.
        let body = p.rect(-120, 300, 240, 570)
        p.part(body, corners: p.radii(top: 4, bottom: 16), shading: p.matte(body, darker: 0.08))
        p.steelPart(-118, 285, 236, 30, top: 6, darker: 0.02)

        // Neck and shank.
        p.steelPart(-30, 235, 60, 60, darker: 0.12)
        p.steelPart(-45, 0, 90, 262, top: 8)

        // The engraving on the body: a faint divider and "MAKERA" reading downward.
        var divider = Path()
        divider.move(to: p.point(-38, 322))
        divider.addLine(to: p.point(-38, 858))
        context.stroke(divider, with: .color(Color(white: 0.32, opacity: 0.7)), lineWidth: max(0.6, 2 * p.scale))

        if p.scale > 0.1 {
            var lettering = context
            let center = p.point(15, 575)
            lettering.translateBy(x: center.x, y: center.y)
            lettering.rotate(by: .degrees(90))
            lettering.draw(Text("MAKERA").font(.system(size: 100 * p.scale, weight: .bold)).foregroundStyle(Color(white: 0.34)),
                           at: .zero, anchor: .center)
        }
    }
}

// MARK: - Position step

struct ProbeStockDiagram: View {

    @Binding var flow: ProbeFlow
    /// The laser probe is the tool, so the Z drawing shows its beam.
    var isLaser = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if flow.kind == .zSurface {
                    ProbeZDrawing(isLaser: isLaser)
                        .padding(80)
                } else {
                    let layout = ProbeSchematic(feature: flow.feature, corner: flow.corner, in: proxy.size)

                    ProbeFeatureDrawing(feature: flow.feature, corner: flow.corner, showsDot: false)
                    handles(layout)

                    PulsingDot()
                        .position(layout.dot)
                        .animation(.easeInOut(duration: 0.25), value: layout.dot)

                    axes(in: proxy.size)
                    frontLabel(in: proxy.size)
                }
            }
        }
        .probeContainer()
    }

    // MARK: Choosing a corner

    /// The four corners of the boss or pocket, for the corner features. A
    /// center has nothing to choose.
    @ViewBuilder
    private func handles(_ layout: ProbeSchematic) -> some View {
        if flow.choosesCorner {
            ForEach([ProbePoint.topLeft, .topRight, .bottomLeft, .bottomRight]) { point in
                if let position = layout.corners[point] {
                    handle(isSelected: point == flow.corner,
                           help: point.title(inside: flow.isInside)) {
                        flow.corner = point
                    }
                    .position(position)
                }
            }
        }
    }

    private func handle(isSelected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle().fill(isSelected ? Color.accentColor : Color(white: 0.5, opacity: 0.001))
                Circle().strokeBorder(isSelected ? Color.accentColor : Color.secondary, lineWidth: 2)
            }
            .frame(width: 14, height: 14)
            .padding(9)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: Orientation

    private func axes(in size: CGSize) -> some View {
        let origin = CGPoint(x: 18, y: size.height - 18)
        return ZStack {
            Path { path in
                path.move(to: origin)
                path.addLine(to: CGPoint(x: origin.x + 26, y: origin.y))
                path.move(to: origin)
                path.addLine(to: CGPoint(x: origin.x, y: origin.y - 26))
            }
            .stroke(Color.secondary, lineWidth: 1.2)
            Text("X").position(x: origin.x + 36, y: origin.y)
            Text("Y").position(x: origin.x, y: origin.y - 36)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .allowsHitTesting(false)
    }

    private func frontLabel(in size: CGSize) -> some View {
        Text("FRONT OF MACHINE")
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.tertiary)
            .position(x: size.width / 2, y: size.height - 10)
            .allowsHitTesting(false)
    }
}

/// A solid dot with a ring that grows and fades, repeating. With Reduce
/// Motion on, the ring stays still.
private struct PulsingDot: View {

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.accentColor, lineWidth: 2)
                .frame(width: 16, height: 16)
                .scaleEffect(isPulsing && !reduceMotion ? 2.6 : 1)
                .opacity(reduceMotion ? 0.5 : (isPulsing ? 0 : 0.9))
                .animation(reduceMotion ? nil : .easeOut(duration: 1.4).repeatForever(autoreverses: false),
                           value: isPulsing)

            Circle()
                .fill(Color.accentColor)
                .frame(width: 10, height: 10)
        }
        .onAppear { isPulsing = true }
        .allowsHitTesting(false)
        .help("Jog the probe tip above this point")
    }
}

// MARK: - Container

extension View {
    /// The one container of the probing dialog: a faint fill and a single hairline border
    /// (accent and thicker while selected), clipped to a rounded rectangle. Drawings that
    /// paint their own plate (boss and pocket) fill it edge to edge, so there is only one
    /// border and no lighter frame around them.
    func probeContainer(isSelected: Bool = false, cornerRadius: CGFloat = 10) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        return self
            .background(shape.fill(Color.primary.opacity(0.05)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.12),
                                        lineWidth: isSelected ? 2 : 1))
    }
}
