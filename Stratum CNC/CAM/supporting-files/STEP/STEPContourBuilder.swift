//
//  STEPContourBuilder.swift
//  Stratum CNC
//
/// Turns the sampled edges of a STEP model into the contours the operation engine takes:
/// edges are joined end to end, and a chain that comes back to its start is closed.
/// Only X and Y are used, the operation's depth comes from its Start Z and End Z.
///
/// The edges are display polylines (0.01 mm chord tolerance). An edge SwiftSTEP says is a circle
/// or an arc is fitted back to one when it lies flat in the operation's frame, so the engine gets a
/// real arc (G2/G3); every other edge, and a circle seen at an angle, reaches it as short lines.
///
import Foundation
import simd
import StratumCAM
import SwiftSTEP

enum STEPContourBuilder {

    /// A sampled edge in the operation's frame.
    struct Edge {
        var points: [SIMD3<Double>]
        /// SwiftSTEP describes the edge as a circle or a circular arc.
        var isCircular: Bool = false
    }

    /// Edge ends closer than this (mm) are the same point. Display coordinates are Float.
    static let joinTolerance = 0.005

    /// How far (mm) the sampled points may be from the fitted circle, and how much they may
    /// differ in Z, for an edge to be taken as an arc in the XY plane.
    private static let arcTolerance = 0.02

    /// One piece of a chain: a line, an arc or a whole circle, with the ends of its own walk.
    private struct Piece {
        var geometry: SC.Geometry
        var reversed: Bool
        var start: SIMD2<Double>
        var end: SIMD2<Double>

        var flipped: Piece {
            Piece(geometry: geometry, reversed: !reversed, start: end, end: start)
        }
    }

    /// Several pieces walked end to end.
    private struct Chain {
        var pieces: [Piece]

        var start: SIMD2<Double> {
            pieces[0].start
        }
        var end: SIMD2<Double> {
            pieces[pieces.count - 1].end
        }
        var flipped: Chain {
            Chain(pieces: pieces.reversed().map(\.flipped))
        }
        var isClosed: Bool {
            guard STEPContourBuilder.near(start, end) else {
                return false
            }
            if pieces.count > 1 {
                return true
            }
            if case .circle = pieces[0].geometry {
                return true
            }
            return false
        }
    }

    static func contours(from polylines: [[SIMD3<Double>]]) -> [SC.Contour] {
        contours(from: polylines.map { Edge(points: $0) })
    }

    static func contours(from edges: [Edge]) -> [SC.Contour] {

        var remaining: [Chain] = edges.compactMap { chain(of: $0) }
        var chains: [Chain] = []

        while !remaining.isEmpty {
            var chain = remaining.removeFirst()
            var extended = true
            while extended, !chain.isClosed {
                extended = false
                for index in remaining.indices {
                    let other = remaining[index]
                    if near(chain.end, other.start) {
                        chain.pieces += other.pieces
                    } else if near(chain.end, other.end) {
                        chain.pieces += other.flipped.pieces
                    } else if near(chain.start, other.end) {
                        chain.pieces = other.pieces + chain.pieces
                    } else if near(chain.start, other.start) {
                        chain.pieces = other.flipped.pieces + chain.pieces
                    } else {
                        continue
                    }
                    remaining.remove(at: index)
                    extended = true
                    break
                }
            }
            chains.append(chain)
        }

        return chains.map { chain in
            var pieces = chain.pieces
            let closed = chain.isClosed
            if closed, pieces.count > 1 {
                // No gap left at the seam
                snapEnd(of: &pieces[pieces.count - 1], to: pieces[0].start)
            }
            return SC.Contour(entities: pieces.map { SC.Contour.Chained(geometry: $0.geometry, reversed: $0.reversed) },
                              isClosed: closed)
        }
    }

    // MARK: Edge to pieces

    private static func chain(of edge: Edge) -> Chain? {

        var points: [SIMD2<Double>] = []
        var zs: [Double] = []
        for point in edge.points {
            let flat = point.xy
            if let last = points.last, simd_distance(last, flat) < 1e-9 {
                continue
            }
            points.append(flat)
            zs.append(point.z)
        }
        guard points.count >= 2 else {
            return nil
        }
        if edge.isCircular, let piece = arc(through: points, zs: zs) {
            return Chain(pieces: [piece])
        }
        var pieces: [Piece] = []
        for index in 0..<(points.count - 1) where simd_distance(points[index], points[index + 1]) > 1e-9 {
            pieces.append(Piece(geometry: .line(a: points[index], b: points[index + 1]),
                                reversed: false, start: points[index], end: points[index + 1]))
        }
        return pieces.isEmpty ? nil : Chain(pieces: pieces)
    }

    /// The arc or circle the points sample, walked the way the points go. `nil` when they are not
    /// on a circle lying flat in XY.
    private static func arc(through points: [SIMD2<Double>], zs: [Double]) -> Piece? {

        guard points.count >= 4,
              let zLow = zs.min(), let zHigh = zs.max(), zHigh - zLow <= arcTolerance,
              let fit = fitCircle(points), fit.radius > 1e-3 else {
            return nil
        }
        let center = fit.center, radius = fit.radius
        guard points.allSatisfy({ abs(simd_distance($0, center) - radius) <= arcTolerance }) else {
            return nil
        }

        // Which way round: the sum of the turns the points make about the centre.
        var turn = 0.0
        for index in 0..<(points.count - 1) {
            let a = points[index] - center, b = points[index + 1] - center
            turn += atan2(a.x * b.y - a.y * b.x, simd_dot(a, b))
        }
        guard abs(turn) > 1e-6 else {
            return nil
        }
        let counterClockwise = turn > 0
        let first = points[0], last = points[points.count - 1]

        if near(first, last) {
            // A whole circle: it must go all the way round, not be a sliver that comes back on itself.
            guard abs(turn) > 1.5 * .pi else {
                return nil
            }
            return Piece(geometry: .circle(center: center, radius: radius),
                         reversed: !counterClockwise, start: first, end: first)
        }
        // An arc: more than a full turn is not a single arc.
        guard abs(turn) < 2 * .pi else {
            return nil
        }
        func degrees(_ p: SIMD2<Double>) -> Double {
            atan2(p.y - center.y, p.x - center.x) * 180 / .pi
        }
        // The geometry always sweeps counter-clockwise from its start angle to its end angle.
        let geometry: SC.Geometry = counterClockwise
            ? .arc(center: center, radius: radius, startDeg: degrees(first), endDeg: degrees(last))
            : .arc(center: center, radius: radius, startDeg: degrees(last), endDeg: degrees(first))
        return Piece(geometry: geometry, reversed: !counterClockwise, start: first, end: last)
    }

    /// Least-squares circle through the points (algebraic fit). `nil` when they are on a line.
    private static func fitCircle(_ points: [SIMD2<Double>]) -> (center: SIMD2<Double>, radius: Double)? {

        let n = Double(points.count)
        let mean = points.reduce(SIMD2<Double>.zero, +) / n
        var suu = 0.0, suv = 0.0, svv = 0.0, suuu = 0.0, svvv = 0.0, suvv = 0.0, svuu = 0.0
        for p in points {
            let u = p.x - mean.x, v = p.y - mean.y
            suu += u * u
            suv += u * v
            svv += v * v
            suuu += u * u * u
            svvv += v * v * v
            suvv += u * v * v
            svuu += v * u * u
        }
        let det = suu * svv - suv * suv
        guard abs(det) > 1e-12 else {
            return nil
        }
        let uc = (0.5 * (suuu + suvv) * svv - 0.5 * (svvv + svuu) * suv) / det
        let vc = (0.5 * (svvv + svuu) * suu - 0.5 * (suuu + suvv) * suv) / det
        let radius = (uc * uc + vc * vc + (suu + svv) / n).squareRoot()
        guard radius.isFinite else {
            return nil
        }
        return (SIMD2(uc + mean.x, vc + mean.y), radius)
    }

    /// Moves the walking end of a line piece onto `point`. Arcs are left as they are.
    private static func snapEnd(of piece: inout Piece, to point: SIMD2<Double>) {
        guard case let .line(a, b) = piece.geometry else {
            return
        }
        // Walked backwards, a line's end is its `a`.
        piece.geometry = piece.reversed ? .line(a: point, b: b) : .line(a: a, b: point)
        piece.end = point
    }

    private static func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool {
        simd_distance(a, b) <= joinTolerance
    }
}
