//
//  CADGlyphs.swift
//  Stratum CNC
//
//  The icons of the 2D CAD title bar, drawn in code after the AutoCAD ribbon: thin light linework
//  for the object, blue for what the tool adds to it (grips, the new object, construction lines).
//  Each glyph is drawn in a unit square, so it is sharp at any size and follows the bar's
//  foreground color.
//

import SwiftUI

enum CADGlyphKind {
    // Navigation and selection
    case pan, select
    // Draw
    case line, polyline, rectangle, polygon, slot, gear, point, circle, spline
    case arcThreePoints, arcStartCenterEnd, arcCenterStartEnd
    // Modify
    case move, copy, rotate, scale, mirror, rectangularPattern, circularPattern, offset, trim, extend, fillet, chamfer, erase
    // Constraints
    case coincident, horizontal, vertical, parallel, perpendicular, tangent
    case equal, concentric, collinear, symmetric, midpoint, fix
    // Dimensions
    case alignedDimension, horizontalDimension, verticalDimension, angleDimension, radiusDimension, diameterDimension
}

extension DrawTool {

    var glyph: CADGlyphKind {
        switch self {
        case .line: .line
        case .polyline: .polyline
        case .rectangle: .rectangle
        case .polygon: .polygon
        case .slot: .slot
        case .gear: .gear
        case .point: .point
        case .circle: .circle
        case .arcThreePoints: .arcThreePoints
        case .arcStartCenterEnd: .arcStartCenterEnd
        case .arcCenterStartEnd: .arcCenterStartEnd
        case .spline: .spline
        }
    }
}

extension ModifyTool {

    var glyph: CADGlyphKind {
        switch self {
        case .move: .move
        case .copy: .copy
        case .rotate: .rotate
        case .scale: .scale
        case .mirror: .mirror
        case .rectangularPattern: .rectangularPattern
        case .circularPattern: .circularPattern
        case .offset: .offset
        case .trim: .trim
        case .extend: .extend
        case .fillet: .fillet
        case .chamfer: .chamfer
        }
    }
}

/// One glyph, as a view.
extension ConstraintTool {

    var glyph: CADGlyphKind {
        switch self {
        case .coincident: .coincident
        case .horizontal: .horizontal
        case .vertical: .vertical
        case .parallel: .parallel
        case .perpendicular: .perpendicular
        case .tangent: .tangent
        case .equal: .equal
        case .concentric: .concentric
        case .collinear: .collinear
        case .symmetric: .symmetric
        case .midpoint: .midpoint
        case .fix: .fix
        case .alignedDimension: .alignedDimension
        case .horizontalDimension: .horizontalDimension
        case .verticalDimension: .verticalDimension
        case .angleDimension: .angleDimension
        case .radiusDimension: .radiusDimension
        case .diameterDimension: .diameterDimension
        }
    }
}

struct CADGlyph: View {

    let kind: CADGlyphKind

    var body: some View {
        Canvas { context, size in
            let painter = CADGlyphPainter(context: context, side: min(size.width, size.height))
            painter.draw(kind)
        }
        .frame(width: 30, height: 30)
    }
}

/// A button of the title bar with a glyph in it. A tool that is on gets a tinted background.
struct CADGlyphButton: View {

    let kind: CADGlyphKind
    let title: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CADGlyph(kind: kind)
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .background(isOn ? Color.accentColor.opacity(0.35) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Draws a glyph with the coordinates of a unit square: (0, 0) is the top left, (1, 1) the bottom right.
private struct CADGlyphPainter {

    let context: GraphicsContext
    let side: CGFloat

    static let accent = Color(red: 0.36, green: 0.67, blue: 1.0)

    private var lineWidth: CGFloat {
        side * 0.0375
    }

    // MARK: - Pieces

    private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x * side, y: y * side)
    }

    private func lines(_ points: [CGPoint], closed: Bool = false) -> Path {
        var path = Path()
        guard let first = points.first else {
            return path
        }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        if closed {
            path.closeSubpath()
        }
        return path
    }

    private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, radius: CGFloat = 0) -> Path {
        Path(roundedRect: CGRect(x: x * side, y: y * side, width: w * side, height: h * side),
             cornerRadius: radius * side)
    }

    /// Points along an arc, angles in degrees on screen (0 is right, 90 is down).
    private func arcPoints(center: CGPoint, radius: CGFloat, from: CGFloat, to: CGFloat) -> [CGPoint] {
        let steps = 24
        return (0...steps).map { i in
            let angle = (from + (to - from) * CGFloat(i) / CGFloat(steps)) * .pi / 180
            return CGPoint(x: (center.x + cos(angle) * radius) * side,
                           y: (center.y + sin(angle) * radius) * side)
        }
    }

    /// The two strokes of an arrow head at `tip`, for a line that arrives from `from`.
    private func arrowHead(tip: CGPoint, from: CGPoint, size: CGFloat = 0.2) -> Path {
        let angle = atan2(tip.y - from.y, tip.x - from.x)
        let spread = CGFloat.pi / 6
        let length = size * side
        let a = CGPoint(x: tip.x - cos(angle - spread) * length, y: tip.y - sin(angle - spread) * length)
        let b = CGPoint(x: tip.x - cos(angle + spread) * length, y: tip.y - sin(angle + spread) * length)
        return lines([a, tip, b])
    }

    // MARK: - Strokes

    private func ink(_ path: Path, dashed: Bool = false) {
        stroke(path, with: .foreground, dashed: dashed)
    }

    private func blue(_ path: Path, dashed: Bool = false) {
        stroke(path, with: .color(CADGlyphPainter.accent), dashed: dashed)
    }

    private func stroke(_ path: Path, with shading: GraphicsContext.Shading, dashed: Bool) {
        let dash: [CGFloat] = dashed ? [side * 0.1, side * 0.08] : []
        context.stroke(path,
                       with: shading,
                       style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: dash))
    }

    /// A small blue square, like the grip of a selected object.
    private func grip(_ x: CGFloat, _ y: CGFloat) {
        let r = side * 0.07
        context.fill(Path(CGRect(x: x * side - r, y: y * side - r, width: r * 2, height: r * 2)),
                     with: .color(CADGlyphPainter.accent))
    }

    /// The outline of a grip, for the points of a tool that are clicked after the first one.
    private func hollowGrip(_ x: CGFloat, _ y: CGFloat) {
        let r = side * 0.07 - lineWidth / 2
        let square = Path(CGRect(x: x * side - r, y: y * side - r, width: r * 2, height: r * 2))
        // Clears the curve that ends here, so the inside of the grip shows what is behind the icon
        var eraser = context
        eraser.blendMode = .destinationOut
        eraser.fill(square, with: .color(.black))
        blue(square)
    }

    /// The curve that the three arc tools share.
    private func drawArcCurve() {
        var path = Path()
        path.move(to: p(0.15, 0.85))
        path.addQuadCurve(to: p(0.85, 0.15), control: p(0.20, 0.20))
        ink(path)
    }

    // MARK: - Glyphs

    func draw(_ kind: CADGlyphKind) {
        switch kind {
        case .pan:
            drawPan()
        case .select:
            drawSelect()
        case .line:
            ink(lines([p(0.15, 0.85), p(0.85, 0.15)]))
            grip(0.15, 0.85)
            grip(0.85, 0.15)
        case .polyline:
            let points = [p(0.1, 0.78), p(0.36, 0.28), p(0.62, 0.72), p(0.9, 0.22)]
            ink(lines(points))
            for point in points {
                grip(point.x / side, point.y / side)
            }
        case .rectangle:
            ink(rect(0.14, 0.26, 0.72, 0.48))
            grip(0.14, 0.26)
            grip(0.86, 0.74)
        case .polygon:
            let corners = (0..<5).map { i -> CGPoint in
                let angle = (-90 + CGFloat(i) * 72) * .pi / 180
                return p(0.5 + cos(angle) * 0.38, 0.54 + sin(angle) * 0.38)
            }
            ink(lines(corners, closed: true))
            grip(corners[0].x / side, corners[0].y / side)
        case .slot:
            ink(rect(0.08, 0.32, 0.84, 0.36, radius: 0.18))
            grip(0.26, 0.5)
            grip(0.74, 0.5)
        case .gear:
            // Eight teeth: each one is a short flat tip on the outer radius and a gap on the inner radius.
            var corners: [CGPoint] = []
            for i in 0..<8 {
                let middle = CGFloat(i) * .pi / 4
                for (offset, radius) in [(-0.34, 0.31), (-0.2, 0.41), (0.2, 0.41), (0.34, 0.31)] as [(CGFloat, CGFloat)] {
                    let angle = middle + offset
                    corners.append(p(0.5 + cos(angle) * radius, 0.5 + sin(angle) * radius))
                }
            }
            ink(lines(corners, closed: true))
            grip(0.5, 0.5)
        case .point:
            ink(lines([p(0.34, 0.34), p(0.66, 0.66)]))
            ink(lines([p(0.66, 0.34), p(0.34, 0.66)]))
            grip(0.5, 0.5)
        case .circle:
            ink(Path(ellipseIn: CGRect(x: 0.14 * side, y: 0.14 * side, width: 0.72 * side, height: 0.72 * side)))
            grip(0.5, 0.5)
            grip(0.86, 0.5)
        case .arcThreePoints:
            // The three clicks are all on the arc: its start, a point on it and its end.
            drawArcCurve()
            grip(0.15, 0.85)
            grip(0.35, 0.35)
            grip(0.85, 0.15)
        case .arcStartCenterEnd:
            // The filled grip is the first click: the start.
            drawArcCurve()
            grip(0.85, 0.15)
            hollowGrip(0.85, 0.85)
            hollowGrip(0.15, 0.85)
        case .arcCenterStartEnd:
            // The filled grip is the first click: the center.
            drawArcCurve()
            grip(0.85, 0.85)
            hollowGrip(0.85, 0.15)
            hollowGrip(0.15, 0.85)
        case .spline:
            let points = (0...24).map { i -> CGPoint in
                let t = CGFloat(i) / 24
                return p(0.1 + 0.8 * t, 0.5 - 0.28 * sin(t * 2 * .pi))
            }
            ink(lines(points))
            for t: CGFloat in [0, 0.25, 0.75, 1] {
                grip(0.1 + 0.8 * t, 0.5 - 0.28 * sin(t * 2 * .pi))
            }
        case .move:
            drawMove()
        case .copy:
            ink(rect(0.1, 0.1, 0.5, 0.5))
            blue(rect(0.4, 0.4, 0.5, 0.5))
        case .rotate:
            let points = arcPoints(center: CGPoint(x: 0.5, y: 0.52), radius: 0.34, from: -60, to: 200)
            ink(lines(points))
            ink(arrowHead(tip: points[points.count - 1], from: points[points.count - 3], size: 0.24))
            grip(0.5, 0.52)
        case .scale:
            ink(rect(0.12, 0.38, 0.5, 0.5))
            blue(rect(0.12, 0.64, 0.24, 0.24))
            blue(lines([p(0.44, 0.56), p(0.86, 0.14)]))
            blue(arrowHead(tip: p(0.86, 0.14), from: p(0.44, 0.56)))
        case .mirror:
            blue(lines([p(0.5, 0.06), p(0.5, 0.94)]), dashed: true)
            ink(lines([p(0.08, 0.8), p(0.4, 0.8), p(0.4, 0.26)], closed: true))
            ink(lines([p(0.92, 0.8), p(0.6, 0.8), p(0.6, 0.26)], closed: true), dashed: true)
        case .erase:
            ink(rect(0.1, 0.1, 0.5, 0.5))
            blue(lines([p(0.5, 0.5), p(0.9, 0.9)]))
            blue(lines([p(0.9, 0.5), p(0.5, 0.9)]))
        case .rectangularPattern:
            for row in 0..<3 {
                for column in 0..<3 {
                    let square = rect(0.1 + CGFloat(column) * 0.28, 0.1 + CGFloat(row) * 0.28, 0.18, 0.18)
                    if row == 0 && column == 0 {
                        ink(square)
                    } else {
                        blue(square)
                    }
                }
            }
        case .circularPattern:
            // Top-middle (-90°)
            ink(Path(ellipseIn: CGRect(x: 0.4 * side, y: 0.04 * side, width: 0.2 * side, height: 0.2 * side)))
            // Top-right (-30°)
            blue(Path(ellipseIn: CGRect(x: 0.7118 * side, y: 0.22 * side, width: 0.2 * side, height: 0.2 * side)))
            // Bottom-right (30°)
            blue(Path(ellipseIn: CGRect(x: 0.7118 * side, y: 0.58 * side, width: 0.2 * side, height: 0.2 * side)))
            // Bottom-middle (90°)
            blue(Path(ellipseIn: CGRect(x: 0.4 * side, y: 0.76 * side, width: 0.2 * side, height: 0.2 * side)))
            // Bottom-left (150°)
            blue(Path(ellipseIn: CGRect(x: 0.0882 * side, y: 0.58 * side, width: 0.2 * side, height: 0.2 * side)))
            // Top-left (210°)
            blue(Path(ellipseIn: CGRect(x: 0.0882 * side, y: 0.22 * side, width: 0.2 * side, height: 0.2 * side)))
        case .offset:
            var outer = Path()
            outer.move(to: p(0.1, 0.9))
            outer.addLine(to: p(0.1, 0.46))
            outer.addQuadCurve(to: p(0.46, 0.1), control: p(0.1, 0.1))
            outer.addLine(to: p(0.9, 0.1))
            ink(outer)
            var inner = Path()
            inner.move(to: p(0.34, 0.9))
            inner.addLine(to: p(0.34, 0.58))
            inner.addQuadCurve(to: p(0.58, 0.34), control: p(0.34, 0.34))
            inner.addLine(to: p(0.9, 0.34))
            blue(inner)
        case .trim:
            ink(lines([p(0.3, 0.1), p(0.7, 0.6)]))
            ink(lines([p(0.7, 0.1), p(0.3, 0.6)]))
            blue(Path(ellipseIn: CGRect(x: 0.16 * side, y: 0.64 * side, width: 0.28 * side, height: 0.28 * side)))
            blue(Path(ellipseIn: CGRect(x: 0.56 * side, y: 0.64 * side, width: 0.28 * side, height: 0.28 * side)))
        case .extend:
            ink(lines([p(0.84, 0.1), p(0.84, 0.9)]))
            blue(lines([p(0.1, 0.5), p(0.5, 0.5)]))
            blue(lines([p(0.5, 0.5), p(0.84, 0.5)]), dashed: true)
            blue(arrowHead(tip: p(0.84, 0.5), from: p(0.5, 0.5), size: 0.22))
        case .fillet:
            let o = 0.6
            var path1 = Path()
            path1.move(to: p(0.9, 0.14))
            path1.addLine(to: p(o, 0.14))
            var path2 = Path()
            path2.move(to: p(0.14, o))
            path2.addLine(to: p(0.14, 0.9))
            ink(path1)
            ink(path2)
            var inner = Path()
            inner.move(to: p(o, 0.14))
            inner.addQuadCurve(to: p(0.14, o), control: p(0.14, 0.14))
            blue(inner)
        case .chamfer:
            ink(lines([p(0.9, 0.14), p(0.56, 0.14)]))
            ink(lines([p(0.14, 0.56), p(0.14, 0.9)]))
            blue(lines([p(0.56, 0.14), p(0.14, 0.56)]), dashed: false)
        default:
            drawConstraint(kind)
        }
    }

    // MARK: - Constraint glyphs

    /// A circle of radius `r` around (`x`, `y`).
    private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: (x - r) * side, y: (y - r) * side, width: r * 2 * side, height: r * 2 * side))
    }

    /// A dimension line from `a` to `b` with arrow heads at both ends.
    private func dimensionLine(_ a: CGPoint, _ b: CGPoint) {
        blue(lines([a, b]))
        blue(arrowHead(tip: a, from: b, size: 0.16))
        blue(arrowHead(tip: b, from: a, size: 0.16))
    }

    /// The constraints in the object's ink with the constraint in blue, and the dimensions with their
    /// dimension line in blue.
    private func drawConstraint(_ kind: CADGlyphKind) {
        switch kind {
        case .coincident:
            ink(lines([p(0.1, 0.85), p(0.5, 0.5)]))
            ink(lines([p(0.5, 0.5), p(0.9, 0.7)]))
            blue(circle(0.5, 0.5, 0.1))
        case .horizontal:
            ink(lines([p(0.12, 0.5), p(0.88, 0.5)]))
            grip(0.12, 0.5)
            grip(0.88, 0.5)
            blue(lines([p(0.3, 0.3), p(0.7, 0.3)]))
            blue(lines([p(0.3, 0.7), p(0.7, 0.7)]))
        case .vertical:
            ink(lines([p(0.5, 0.12), p(0.5, 0.88)]))
            grip(0.5, 0.12)
            grip(0.5, 0.88)
            blue(lines([p(0.3, 0.3), p(0.3, 0.7)]))
            blue(lines([p(0.7, 0.3), p(0.7, 0.7)]))
        case .parallel:
            ink(lines([p(0.1, 0.62), p(0.62, 0.1)]))
            ink(lines([p(0.38, 0.9), p(0.9, 0.38)]))
            blue(lines([p(0.36, 0.56), p(0.56, 0.36)]))
            blue(lines([p(0.44, 0.64), p(0.64, 0.44)]))
        case .perpendicular:
            ink(lines([p(0.14, 0.86), p(0.86, 0.86)]))
            ink(lines([p(0.3, 0.86), p(0.3, 0.12)]))
            blue(lines([p(0.3, 0.62), p(0.54, 0.62), p(0.54, 0.86)]))
        case .tangent:
            ink(circle(0.42, 0.58, 0.3))
            ink(lines([p(0.12, 0.28), p(0.9, 0.28)]))
            grip(0.42, 0.28)
        case .equal:
            ink(lines([p(0.12, 0.2), p(0.88, 0.2)]))
            ink(lines([p(0.12, 0.8), p(0.88, 0.8)]))
            blue(lines([p(0.32, 0.42), p(0.68, 0.42)]))
            blue(lines([p(0.32, 0.58), p(0.68, 0.58)]))
        case .concentric:
            ink(circle(0.5, 0.5, 0.38))
            blue(circle(0.5, 0.5, 0.2))
            grip(0.5, 0.5)
        case .collinear:
            ink(lines([p(0.08, 0.8), p(0.4, 0.56)]))
            ink(lines([p(0.6, 0.41), p(0.92, 0.17)]))
            blue(lines([p(0.4, 0.56), p(0.6, 0.41)]), dashed: true)
        case .symmetric:
            blue(lines([p(0.5, 0.06), p(0.5, 0.94)]), dashed: true)
            ink(lines([p(0.14, 0.7), p(0.86, 0.7)]))
            grip(0.2, 0.36)
            grip(0.8, 0.36)
        case .midpoint:
            ink(lines([p(0.1, 0.7), p(0.9, 0.7)]))
            ink(lines([p(0.5, 0.18), p(0.5, 0.7)]))
            blue(lines([p(0.38, 0.58), p(0.62, 0.82)]))
            blue(lines([p(0.62, 0.58), p(0.38, 0.82)]))
        case .fix:
            ink(lines([p(0.1, 0.42), p(0.9, 0.42)]))
            blue(lines([p(0.26, 0.42), p(0.5, 0.2), p(0.74, 0.42)], closed: true))
            blue(lines([p(0.22, 0.6), p(0.78, 0.6)]))
            for x: CGFloat in [0.3, 0.46, 0.62, 0.78] {
                blue(lines([p(x, 0.6), p(x - 0.12, 0.78)]))
            }
        case .alignedDimension:
            ink(lines([p(0.12, 0.88), p(0.62, 0.38)]))
            dimensionLine(p(0.32, 0.6), p(0.8, 0.12))
        case .horizontalDimension:
            ink(lines([p(0.12, 0.84), p(0.88, 0.84)]))
            ink(lines([p(0.12, 0.3), p(0.12, 0.84)]))
            ink(lines([p(0.88, 0.3), p(0.88, 0.84)]))
            dimensionLine(p(0.12, 0.42), p(0.88, 0.42))
        case .verticalDimension:
            ink(lines([p(0.16, 0.12), p(0.16, 0.88)]))
            ink(lines([p(0.16, 0.12), p(0.7, 0.12)]))
            ink(lines([p(0.16, 0.88), p(0.7, 0.88)]))
            dimensionLine(p(0.58, 0.12), p(0.58, 0.88))
        case .angleDimension:
            ink(lines([p(0.1, 0.86), p(0.9, 0.86)]))
            ink(lines([p(0.1, 0.86), p(0.62, 0.14)]))
            let points = arcPoints(center: CGPoint(x: 0.1, y: 0.86), radius: 0.56, from: -54, to: 0)
            blue(lines(points))
            blue(arrowHead(tip: points[0], from: points[3], size: 0.16))
            blue(arrowHead(tip: points[points.count - 1], from: points[points.count - 4], size: 0.16))
        case .radiusDimension:
            ink(circle(0.5, 0.5, 0.38))
            grip(0.5, 0.5)
            blue(lines([p(0.5, 0.5), p(0.77, 0.23)]))
            blue(arrowHead(tip: p(0.77, 0.23), from: p(0.5, 0.5), size: 0.16))
        case .diameterDimension:
            ink(circle(0.5, 0.5, 0.38))
            dimensionLine(p(0.23, 0.77), p(0.77, 0.23))
        default:
            break
        }
    }

    /// A hand: the palm, four fingers and the thumb.
    private func drawPan() {
        ink(rect(0.28, 0.5, 0.44, 0.38, radius: 0.12))
        ink(lines([p(0.34, 0.5), p(0.34, 0.26)]))
        ink(lines([p(0.44, 0.5), p(0.44, 0.14)]))
        ink(lines([p(0.56, 0.5), p(0.56, 0.16)]))
        ink(lines([p(0.66, 0.5), p(0.66, 0.28)]))
        ink(lines([p(0.28, 0.66), p(0.14, 0.48)]))
    }

    /// An arrow cursor, with the dashed rectangle of a selection behind it.
    private func drawSelect() {
        blue(rect(0.1, 0.1, 0.56, 0.5), dashed: true)
        ink(lines([p(0.38, 0.3), p(0.38, 0.92), p(0.54, 0.78), p(0.66, 0.98), p(0.76, 0.92), p(0.64, 0.72), p(0.86, 0.7)],
                  closed: true))
    }

    /// Four arrows from a common center.
    private func drawMove() {
        ink(lines([p(0.5, 0.1), p(0.5, 0.9)]))
        ink(lines([p(0.1, 0.5), p(0.9, 0.5)]))
        ink(arrowHead(tip: p(0.5, 0.06), from: p(0.5, 0.3), size: 0.18))
        ink(arrowHead(tip: p(0.5, 0.94), from: p(0.5, 0.7), size: 0.18))
        ink(arrowHead(tip: p(0.06, 0.5), from: p(0.3, 0.5), size: 0.18))
        ink(arrowHead(tip: p(0.94, 0.5), from: p(0.7, 0.5), size: 0.18))
        grip(0.5, 0.5)
    }
}
