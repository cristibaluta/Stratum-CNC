import SwiftUI

// MARK: - Canvas

/// The canvas every probe glyph is drawn on. A glyph is laid out in its own "design units"
/// (`bounds`: the probe's proportions, x = 0 on its axis, y = 0 at its top); the canvas scales
/// that to fit the space it is given, centered, so every part keeps its proportions at any size.
///
/// The canvas fills all the space it is given, but the probe only fits what is left after
/// `margin` is taken off every side. The margin stays free for effects that must reach
/// outside the probe, such as a laser beam.
struct ProbeGlyphCanvas: View {

    let bounds: CGRect
    var margin: CGFloat = 0
    let draw: (ProbePainter) -> Void

    var body: some View {
        Canvas { context, size in
            draw(ProbePainter(context, size: size, bounds: bounds, margin: margin))
        }
    }
}

// MARK: - Painter

/// Drawing helpers for the probe glyphs: design units to points, steel and plastic shading,
/// and the parts probes are made of (cylinders, holes).
struct ProbePainter {

    let context: GraphicsContext

    /// Points per design unit.
    let scale: CGFloat

    /// The free space, in points, between the probe and the edge of the canvas on every side.
    let margin: CGFloat

    private let originX: CGFloat
    private let originY: CGFloat

    /// Scales `bounds` (in design units) to fit `size` minus `margin` on every side, centered.
    init(_ context: GraphicsContext, size: CGSize, bounds: CGRect, margin: CGFloat = 0) {
        let room = CGSize(width: max(size.width - 2 * margin, 1), height: max(size.height - 2 * margin, 1))
        let fitted = min(room.width / bounds.width, room.height / bounds.height)
        self.context = context
        self.margin = margin
        self.scale = fitted
        self.originX = (size.width - (bounds.minX + bounds.maxX) * fitted) / 2
        self.originY = (size.height - (bounds.minY + bounds.maxY) * fitted) / 2
    }

    var dark: Color {
        Color(white: 0.10)
    }

    var outline: GraphicsContext.Shading {
        .color(Color(white: 0.25, opacity: 0.85))
    }

    // MARK: Geometry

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

    /// Rounds only the left end, for parts that lie sideways.
    func radii(leading: CGFloat) -> RectangleCornerRadii {
        RectangleCornerRadii(topLeading: leading * scale, bottomLeading: leading * scale,
                             bottomTrailing: 0, topTrailing: 0)
    }

    // MARK: Shading

    /// A gradient across the part (or along it, for `vertical`). Each stop is (position, color).
    private func gradient(_ frame: CGRect, _ stops: [(CGFloat, Color)], vertical: Bool = false) -> GraphicsContext.Shading {
        let gradient = Gradient(stops: stops.map { Gradient.Stop(color: $0.1, location: $0.0) })
        let start = vertical ? CGPoint(x: frame.midX, y: frame.minY) : CGPoint(x: frame.minX, y: frame.midY)
        let end = vertical ? CGPoint(x: frame.midX, y: frame.maxY) : CGPoint(x: frame.maxX, y: frame.midY)
        return .linearGradient(gradient, startPoint: start, endPoint: end)
    }

    /// Light in the middle, darker toward both edges, like a turned cylinder. Each stop is
    /// (position across the part, brightness). `vertical` is for parts that lie sideways.
    private func across(_ frame: CGRect, _ stops: [(CGFloat, Double)], vertical: Bool = false) -> GraphicsContext.Shading {
        gradient(frame, stops.map { ($0.0, Color(white: $0.1)) }, vertical: vertical)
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

    /// A light blue band, for a part that lights up.
    func lightBlue(_ frame: CGRect) -> GraphicsContext.Shading {
        gradient(frame, [(0, Color(red: 0.30, green: 0.62, blue: 0.90)), (0.28, Color(red: 0.66, green: 0.88, blue: 1.00)),
                         (0.42, Color(red: 0.84, green: 0.96, blue: 1.00)), (0.75, Color(red: 0.50, green: 0.78, blue: 0.97)),
                         (1, Color(red: 0.30, green: 0.62, blue: 0.90))])
    }

    // MARK: Parts

    /// A rounded rectangle with a thin outline.
    func part(_ frame: CGRect, corners: RectangleCornerRadii, shading: GraphicsContext.Shading) {
        let path = UnevenRoundedRectangle(cornerRadii: corners).path(in: frame)
        context.fill(path, with: shading)
        context.stroke(path, with: outline, lineWidth: 0.8)
    }

    /// A steel cylinder seen from the side.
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
