//
//  ProbingStockDiagram.swift
//  Stratum CNC
//
//  The 2D drawings of the probing dialog. They are schematics, not to scale:
//  the probe is never told a size.
//
//    ProbingFeatureDrawing  a boss or a pocket seen from above, with the dot and
//                         the touches, used for the tiles on the first step
//    ProbingZDrawing        the probe tip over a surface, for the Z mode
//    ProbingStockDiagram    the larger drawing of the position step, where the
//                         corner or the center is chosen and the dot pulses
//
//  Drawn in the work frame: X to the right, Y up. On the machine home is at
//  the back (see `MachineLayout`), so the front, where the person stands, is
//  at the bottom of the drawing.
//

import SwiftUI

// MARK: - Where everything sits

/// The positions of a drawing, computed once so the static drawing and the
/// interactive diagram agree.
struct ProbingSchematic {

    let plate: CGRect
    /// The boss or the pocket.
    let shape: CGRect
    let isRound: Bool
    /// Where the tip is jogged to.
    let dot: CGPoint
    /// Where the probe will touch the outline.
    let touches: [CGPoint]
    /// The four corners and the center of `shape`, for a rectangle: the points to choose from.
    let points: [ProbingPoint: CGPoint]

    init(type: ProbingType, in size: CGSize) {
        let chosen = type.rectPoint ?? .bottomLeft
        // The plate is the tile itself: it fills it edge to edge, so the container's one
        // border is the only outline. The shapes keep clear of the edge by their own size.
        plate = CGRect(origin: .zero, size: size)
        isRound = type.isRound

        if type.isRound {
            let side = min(plate.width, plate.height) * 0.55
            shape = CGRect(x: plate.midX - side / 2, y: plate.midY - side / 2, width: side, height: side)
            dot = CGPoint(x: shape.midX, y: shape.midY)
            touches = [CGPoint(x: shape.minX, y: shape.midY),
                       CGPoint(x: shape.maxX, y: shape.midY),
                       CGPoint(x: shape.midX, y: shape.minY),
                       CGPoint(x: shape.midX, y: shape.maxY)]
            points = [:]
        } else {
            let width = plate.width * 0.5
            let height = plate.height * 0.55
            shape = CGRect(x: plate.midX - width / 2, y: plate.midY - height / 2, width: width, height: height)

            var all: [ProbingPoint: CGPoint] = [:]
            all[.bottomLeft] = CGPoint(x: shape.minX, y: shape.maxY)
            all[.bottomRight] = CGPoint(x: shape.maxX, y: shape.maxY)
            all[.topLeft] = CGPoint(x: shape.minX, y: shape.minY)
            all[.topRight] = CGPoint(x: shape.maxX, y: shape.minY)
            all[.left] = CGPoint(x: shape.minX, y: shape.midY)
            all[.right] = CGPoint(x: shape.maxX, y: shape.midY)
            all[.top] = CGPoint(x: shape.midX, y: shape.minY)
            all[.bottom] = CGPoint(x: shape.midX, y: shape.maxY)
            all[.center] = CGPoint(x: shape.midX, y: shape.midY)
            points = all

            if chosen.isCenter {
                // The middle: the dot is in the middle and the four sides are touched.
                dot = CGPoint(x: shape.midX, y: shape.midY)
                touches = [CGPoint(x: shape.minX, y: shape.midY),
                           CGPoint(x: shape.maxX, y: shape.midY),
                           CGPoint(x: shape.midX, y: shape.minY),
                           CGPoint(x: shape.midX, y: shape.maxY)]
            } else {
                // A corner: the dot is inset from both of its sides. An edge: from its one side,
                // in the middle of it. Kept clear of the center handle.
                let anchor = all[chosen] ?? all[.bottomLeft] ?? .zero
                let inset = min(shape.width, shape.height) * (chosen.isCorner ? 0.32 : 0.25)
                dot = CGPoint(x: anchor.x + (chosen.column < 0 ? inset : (chosen.column > 0 ? -inset : 0)),
                              y: anchor.y + (chosen.row < 0 ? -inset : (chosen.row > 0 ? inset : 0)))
                var found: [CGPoint] = []
                if chosen.column != 0 {
                    found.append(CGPoint(x: anchor.x, y: dot.y))
                }
                if chosen.row != 0 {
                    found.append(CGPoint(x: dot.x, y: anchor.y))
                }
                touches = found
            }
        }
    }
}

// MARK: - Boss or pocket from above

struct ProbingFeatureDrawing: View {

    let type: ProbingType
    /// The tiles draw the dot themselves; the position step lets it pulse.
    var showsDot = true

    var body: some View {
        Canvas { context, size in
            let layout = ProbingSchematic(type: type, in: size)
            let line = GraphicsContext.Shading.color(.secondary)
            let accent = GraphicsContext.Shading.color(.accentColor)

            // No plate of its own: the glyph sits straight on the container, like the probes.
            // A boss is filled like a probe body and gets a drop shadow to stand up; a pocket is
            // a slightly darker hole with an inner shadow.
            let plate = Path(layout.plate)
            let outline = layout.isRound
                ? Path(ellipseIn: layout.shape)
                : Path(roundedRect: layout.shape, cornerRadius: 2)
            if !type.isInside {
                context.fill(outline.offsetBy(dx: 4, dy: 4), with: .color(Color.black.opacity(0.22)))
                context.fill(outline, with: .color(Color.secondary.opacity(0.45)))
            } else {
                context.fill(outline, with: .color(Color.primary.opacity(0.10)))
            }
            if type.isInside {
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
                context.stroke(Self.arrowHead(at: touch, from: layout.dot, pointsOut: type.isInside),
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
struct ProbingZDrawing: View {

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

// MARK: - Position step

struct ProbingStockDiagram: View {

    @Binding var flow: ProbingFlow
    /// For the recommended distances drawn on the X and Y lines from the dot.
    let settings: ProbingSettings

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if flow.type == .z {
                    ProbingZDrawing()
                        .padding(40)
                } else {
                    let layout = ProbingSchematic(type: flow.type, in: proxy.size)

                    ProbingFeatureDrawing(type: flow.type, showsDot: false)
                    handles(layout)

                    PulsingDot()
                        .position(layout.dot)
                        .animation(.easeInOut(duration: 0.25), value: layout.dot)

                    if !flow.isCenter {
                        distanceLabels(layout)
                    }

                    axes(in: proxy.size)
                    frontLabel(in: proxy.size)
                }
            }
        }
        .probingContainer()
    }

    // MARK: Choosing a point

    /// The four corners, the four edges and the center of a rectangle. A round feature has
    /// only its center, so nothing to choose.
    @ViewBuilder
    private func handles(_ layout: ProbingSchematic) -> some View {
        if flow.choosesPoint {
            ForEach([ProbingPoint.topLeft, .topRight, .bottomLeft, .bottomRight, .left, .right, .top, .bottom, .center]) { point in
                if let position = layout.points[point] {
                    handle(isSelected: point == flow.type.rectPoint,
                           help: point.title(inside: flow.isInside)) {
                        flow.select(point: point)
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

    // MARK: Distances

    /// The distance to keep along X and Y, written on the dashed line from the dot to each
    /// touch. Only for a corner or an edge: the dot is `startInset` from the side, and the cycle moves
    /// by that distance. A center has no distance to keep: the dot only has to be roughly in the middle.
    private func distanceLabels(_ layout: ProbingSchematic) -> some View {
        let value = settings.startInset

        return ZStack {
            ForEach(Array(layout.touches.enumerated()), id: \.offset) { _, touch in
                let isHorizontal = abs(touch.y - layout.dot.y) < 0.5
                let middle = CGPoint(x: (touch.x + layout.dot.x) / 2, y: (touch.y + layout.dot.y) / 2)
                // The X chip lies on a short horizontal line, next to the dot: turned upright, it
                // takes less of that line and stays clear of the dot.
                distanceChip("\(isHorizontal ? "X" : "Y") \(ProbingFlow.mm(value)) mm")
                    .rotationEffect(.degrees(isHorizontal ? -90 : 0))
                    .position(middle)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: layout.dot)
        .allowsHitTesting(false)
    }

    private func distanceChip(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(.background, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 0.8))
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
    func probingContainer(isSelected: Bool = false, cornerRadius: CGFloat = 10) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        return self
            .background(shape.fill(Color.primary.opacity(0.05)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.12),
                                        lineWidth: isSelected ? 2 : 1))
    }
}
