//
//  ProbingMiniPointIcon.swift
//  Stratum CNC
//
//  The point that was chosen to probe, as a small flat icon for the progress row
//  (the companion of `ProbingMiniIcon`, which shows the type): seen from above, the
//  boss or pocket with a dot on the chosen corner or on its center; for Z, the top
//  of the surface, from the side, with its top edge lit. Drawn for about 24 points.
//

import SwiftUI

struct ProbingMiniPointIcon: View {

    let type: ProbingType

    /// The icon is drawn on a 24 x 24 grid and scaled to the view.
    private static let grid: CGFloat = 24

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / Self.grid
            let origin = CGPoint(x: (size.width - Self.grid * scale) / 2,
                                 y: (size.height - Self.grid * scale) / 2)

            func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
                CGRect(x: origin.x + x * scale, y: origin.y + y * scale, width: width * scale, height: height * scale)
            }
            func makePoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
            }

            let accent = Color.accentColor

            switch type {
                case .z:
                    // The surface from the side, with its top edge lit: that is what is touched.
                    context.fill(Path(roundedRect: rect(2, 14, 20, 7), cornerRadius: 1 * scale), with: .color(.secondary))
                    var top = Path()
                    top.move(to: makePoint(2.5, 14))
                    top.addLine(to: makePoint(21.5, 14))
                    context.stroke(top, with: .color(accent), style: StrokeStyle(lineWidth: 2.4 * scale, lineCap: .round))

                case .rectBoss, .roundBoss, .rectPocket, .roundPocket:
                    let point = type.point ?? .center
                    let shape = type.isRound
                        ? Path(ellipseIn: rect(3.5, 3.5, 17, 17))
                        : Path(roundedRect: rect(4, 4, 16, 16), cornerRadius: 2 * scale)
                    if type.isInside {
                        context.fill(shape, with: .color(.primary.opacity(0.1)))
                        context.stroke(shape, with: .color(.secondary), style: StrokeStyle(lineWidth: 1.6 * scale))
                    } else {
                        context.fill(shape, with: .color(.secondary.opacity(0.7)))
                    }

                    // The chosen point: a corner, the middle of an edge, or the middle (column -1 left,
                    // +1 right, 0 middle; row +1 top, -1 bottom, 0 middle).
                    let dot = makePoint(point.column < 0 ? 4 : (point.column > 0 ? 20 : 12),
                                        point.row < 0 ? 20 : (point.row > 0 ? 4 : 12))
                    context.fill(Path(ellipseIn: CGRect(x: dot.x - 3.6 * scale, y: dot.y - 3.6 * scale,
                                                        width: 7.2 * scale, height: 7.2 * scale)),
                                 with: .color(Color(white: 1, opacity: 0.9)))
                    context.fill(Path(ellipseIn: CGRect(x: dot.x - 2.4 * scale, y: dot.y - 2.4 * scale,
                                                        width: 4.8 * scale, height: 4.8 * scale)),
                                 with: .color(accent))
            }
        }
    }
}
