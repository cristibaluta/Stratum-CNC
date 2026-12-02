//
//  ProbingMiniIcon.swift
//  Stratum CNC
//
//  The probing types as small flat side views, for places where the drawings
//  on the first step's tiles are too detailed to read: Z (an arrow down onto a
//  surface), a boss (a block standing on the stock) and a pocket (a hollow cut
//  into it). Drawn for about 24 points.
//

import SwiftUI

struct ProbingMiniIcon: View {

    let kind: ProbingKind
    var feature: ProbingFeature = .bossCorner

    /// The icon is drawn on a 24 x 24 grid and scaled to the view.
    private static let grid: CGFloat = 24

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / Self.grid
            let origin = CGPoint(x: (size.width - Self.grid * scale) / 2,
                                 y: (size.height - Self.grid * scale) / 2)

            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
            }
            func polygon(_ points: [(CGFloat, CGFloat)]) -> Path {
                var path = Path()
                for (index, value) in points.enumerated() {
                    if index == 0 {
                        path.move(to: point(value.0, value.1))
                    } else {
                        path.addLine(to: point(value.0, value.1))
                    }
                }
                path.closeSubpath()
                return path
            }

            let stock = GraphicsContext.Shading.color(.secondary)

            switch kind {
                case .zSurface:
                    // The surface, and an arrow coming down onto it.
                    context.fill(polygon([(2, 16), (22, 16), (22, 21), (2, 21)]), with: stock)
                    var arrow = Path()
                    arrow.move(to: point(12, 2.5))
                    arrow.addLine(to: point(12, 12))
                    arrow.move(to: point(7.5, 8))
                    arrow.addLine(to: point(12, 12.5))
                    arrow.addLine(to: point(16.5, 8))
                    context.stroke(arrow, with: .color(.accentColor),
                                   style: StrokeStyle(lineWidth: 1.8 * scale, lineCap: .round, lineJoin: .round))

                case .point:
                    if feature.isInside {
                        // A pocket: the stock with a notch cut into its top.
                        context.fill(polygon([(2, 21), (2, 8), (8, 8), (8, 15), (16, 15), (16, 8), (22, 8), (22, 21)]),
                                     with: stock)
                    } else {
                        // A boss: a block standing on the stock.
                        context.fill(polygon([(2, 21), (2, 15), (8, 15), (8, 6), (16, 6), (16, 15), (22, 15), (22, 21)]),
                                     with: stock)
                    }
            }
        }
    }
}
