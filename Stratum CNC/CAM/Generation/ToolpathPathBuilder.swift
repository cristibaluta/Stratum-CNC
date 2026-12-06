//
//  ToolpathPathBuilder.swift
//  Stratum CNC
//
//  Flattens generated toolpaths into a single top-down (XY) CGPath, in world
//  coordinates, for drawing on the 2D canvas.
//

import Foundation
import CoreGraphics
import StratumCAM

/// Which passes of each generated toolpath a canvas preview draws.
///
/// An operation is a stack of passes, one per stepdown. Both canvases draw every
/// one of them, so what changes from layer to layer (holding tabs, ramps and
/// entries, a thread's radial passes) shows. Passes that land on exactly the same
/// XY line are drawn once in the overlay (see `ToolpathPathBuilder.path`).
/// Only the preview follows this: the G-code is always posted from the full engine output.
enum ToolpathPassSelection: Sendable {
    /// Every pass.
    case all
    /// The shallowest pass of each operation.
    case first
    /// The deepest pass of each operation: the one that leaves the finished shape.
    case last
    /// The shallowest and the deepest pass of each operation (one, when it has only one pass).
    case firstAndLast

    /// The passes of `output` this selection keeps, in machining order.
    /// The choice is made per `OutputToolpath`, so a job with several shapes
    /// still previews every shape, each with one pass.
    func passes(of output: SC.OutputToolpath) -> [SC.ToolpathPass] {
        switch self {
        case .all:
            return output.passes
        case .first:
            return output.passes.first.map { [$0] } ?? []
        case .last:
            return output.passes.last.map { [$0] } ?? []
        case .firstAndLast:
            guard let first = output.passes.first, let last = output.passes.last,
                  output.passes.count > 1 else {
                return output.passes
            }
            return [first, last]
        }
    }
}

/// How a canvas draws and previews generated toolpaths. One per canvas
/// (see `CAMModel.previewOptions`); applies to both the all-toolpaths overlay
/// (`ToolpathPathBuilder.path`) and the scrub slider (`ToolpathPathBuilder.scrubData`).
struct ToolpathPreviewOptions: Sendable {

    var passes: ToolpathPassSelection

    /// CAM's top-down canvas: every pass (z layer) of each operation. The scrub slider walks
    /// them in machining order, first pass first, and ends with all of them drawn.
    static let canvas2D = ToolpathPreviewOptions(passes: .all)
    /// For the 3D scene: every pass, so the depth shows.
    static let canvas3D = ToolpathPreviewOptions(passes: .all)
}

enum ToolpathPathBuilder {

    /// Max distance between an arc and the straight chords approximating it (mm).
    private static let chordTolerance: Double = 0.01

    /// Preview only: points closer than this (mm) to the previous drawn point are dropped.
    /// The engine can emit vertices microns apart; nothing on screen can show that, but
    /// Core Animation has to tessellate and stroke every one of them. 0.02 mm stays sub-pixel
    /// until you zoom past ~40 pt/mm (about 14x true-to-life), and the error it introduces
    /// on a curve is well below a micron.
    private static let minSegment: Double = 0.02

    /// The passes `options` selects of every operation, as one path. Only cutting
    /// moves are drawn: rapids are skipped, and so are pure Z moves
    /// (plunges/retracts), which have no XY extent. Returns nil if there's
    /// nothing to draw.
    ///
    /// Seen from above, most passes of a profile cut are the same line at a
    /// different depth (30 passes at 0.1 mm stepdown = 30 copies), so when
    /// several passes are selected, one whose XY geometry was already drawn is
    /// skipped. That cuts the path — and the cost of building and stroking
    /// it — by the pass count.
    static func path(for outputs: [SC.OutputToolpath], options: ToolpathPreviewOptions) -> CGPath? {

        let t0 = PerfLog.now()
        var pen = Pen()
        var drawnPasses = Set<Int>()

        // Diagnostics
        var totalPasses = 0
        var skippedPasses = 0
        var waypointsVisited = 0
        var nonFinitePoints = 0
        var drawnPassWaypointCounts: [Int] = []

        for output in outputs {
            for pass in options.passes.passes(of: output) {
                totalPasses += 1
                guard drawnPasses.insert(signature(of: pass)).inserted else {
                    skippedPasses += 1
                    continue
                }
                drawnPassWaypointCounts.append(pass.waypoints.count)

                var current: CGPoint?

                for waypoint in pass.waypoints {
                    waypointsVisited += 1
                    if !(waypoint.position.x.isFinite && waypoint.position.y.isFinite) {
                        nonFinitePoints += 1
                    }

                    let target = CGPoint(x: waypoint.position.x, y: waypoint.position.y)
                    let from = current ?? target
                    current = target

                    switch waypoint.motion {
                    case .rapid:
                        break

                    case .linear:
                        if hypot(target.x - from.x, target.y - from.y) > 1e-9 {
                            pen.line(from: from, to: target)
                        }

                    case .arcCW(let center):
                        pen.arc(from: from, to: target, center: center, isCCW: false)

                    case .arcCCW(let center):
                        pen.arc(from: from, to: target, center: center, isCCW: true)
                    }
                }
            }
        }

        pen.finish()
        let result: CGPath? = pen.path.isEmpty ? nil : pen.path

        // Diagnostics
        let bounds = pen.path.boundingBoxOfPath
        let boundsText = bounds.isNull
            ? "empty"
            : String(format: "x %.1f…%.1f, y %.1f…%.1f mm (%.1f × %.1f)",
                     bounds.minX, bounds.maxX, bounds.minY, bounds.maxY, bounds.width, bounds.height)
        PerfLog.log("path", "preview built in \(PerfLog.fmt(PerfLog.ms(since: t0))): passes \(totalPasses) total → "
                    + "\(drawnPasses.count) unique drawn, \(skippedPasses) skipped as duplicates · "
                    + "waypoints visited \(waypointsVisited)")
        PerfLog.log("path", "preview path: \(pen.moves) moveTo + \(pen.lines) lineTo "
                    + "(\(pen.decimated) points dropped as closer than \(minSegment) mm; "
                    + "\(pen.arcs) arcs flattened into \(pen.arcSegments) segments) · bbox \(boundsText)")
        if drawnPasses.count > 1 {
            PerfLog.log("path", "unique passes drawn — waypoints per pass (first 8): \(Array(drawnPassWaypointCounts.prefix(8)))")
        }
        if totalPasses > 3 && skippedPasses == 0 {
            PerfLog.log("path", "⚠️ no pass was a duplicate of another — the XY dedupe removed nothing, "
                        + "so the overlay holds all \(totalPasses) passes")
        }
        if nonFinitePoints > 0 {
            PerfLog.log("path", "⚠️ \(nonFinitePoints) waypoint(s) with NaN/infinite X or Y")
        }

        return result
    }

    /// A hash of the pass's XY moves (Z ignored), to spot passes that would
    /// draw exactly the same line. Coordinates are quantized to 0.1 µm.
    private static func signature(of pass: SC.ToolpathPass) -> Int {

        func q(_ value: Double) -> Int {
            value.roundedInt(scale: 10_000)
        }

        var hasher = Hasher()
        for waypoint in pass.waypoints {
            switch waypoint.motion {
            case .rapid:
                hasher.combine(0)
            case .linear:
                hasher.combine(1)
            case .arcCW(let center):
                hasher.combine(2)
                hasher.combine(q(center.x))
                hasher.combine(q(center.y))
            case .arcCCW(let center):
                hasher.combine(3)
                hasher.combine(q(center.x))
                hasher.combine(q(center.y))
            }
            hasher.combine(q(waypoint.position.x))
            hasher.combine(q(waypoint.position.y))
        }
        return hasher.finalize()
    }

    /// Draws connected moves as one subpath, starting a new one only when the
    /// tool jumped (rapid / retract) since the last segment ended.
    /// Call `finish()` before reading `path`.
    private struct Pen {

        let path = CGMutablePath()

        /// Where the pen logically is: the end of the last move, drawn or not.
        private var cursor: CGPoint?
        /// The last point actually added to `path`.
        private var drawn: CGPoint?
        /// `cursor` was swallowed by the decimation and still has to be added, so that a run of
        /// tiny segments doesn't end short of where it really ends.
        private var hasPendingEnd = false

        // Diagnostics: what actually ended up in `path`
        private(set) var moves = 0
        private(set) var lines = 0
        private(set) var arcs = 0
        private(set) var arcSegments = 0
        private(set) var decimated = 0

        mutating func line(from: CGPoint, to: CGPoint) {
            begin(at: from)
            cursor = to

            if let drawn, hypot(to.x - drawn.x, to.y - drawn.y) < ToolpathPathBuilder.minSegment {
                hasPendingEnd = true
                decimated += 1
                return
            }
            path.addLine(to: to)
            drawn = to
            hasPendingEnd = false
            lines += 1
        }

        /// Arcs are flattened here instead of using `CGPath.addArc`, whose
        /// `clockwise` flag flips meaning with the coordinate system — this way
        /// direction is unambiguous, and a full circle (start == end) works.
        mutating func arc(from: CGPoint, to: CGPoint, center: CGPoint, isCCW: Bool) {

            let radius = hypot(from.x - center.x, from.y - center.y)
            guard radius > 1e-9 else {
                line(from: from, to: to)
                return
            }

            let startAngle = atan2(from.y - center.y, from.x - center.x)
            let endAngle = atan2(to.y - center.y, to.x - center.x)

            // Sweep in the direction of travel, in (0, 2π]. A zero sweep means
            // a full circle, as emitted for circular contours.
            var sweep = (isCCW ? endAngle - startAngle : startAngle - endAngle)
                .truncatingRemainder(dividingBy: 2 * .pi)
            if sweep < 1e-9 {
                sweep += 2 * .pi
            }
            let direction: Double = isCCW ? 1 : -1

            let chordAngle = 2 * acos(max(-1, 1 - ToolpathPathBuilder.chordTolerance / radius))
            let step = max(min(chordAngle, .pi / 8), 1e-3)
            let steps = max(1, Int((sweep / step).rounded(.up)))

            arcs += 1
            arcSegments += steps
            lines += steps

            begin(at: from)
            flushPendingEnd()   // the arc must start exactly where the pen is
            for i in 1..<steps {
                let angle = startAngle + direction * sweep * Double(i) / Double(steps)
                path.addLine(to: CGPoint(x: center.x + radius * cos(angle),
                                         y: center.y + radius * sin(angle)))
            }
            path.addLine(to: to)
            cursor = to
            drawn = to
        }

        /// Adds the last swallowed point, if any.
        mutating func finish() {
            flushPendingEnd()
        }

        private mutating func flushPendingEnd() {
            guard hasPendingEnd, let cursor else {
                return
            }
            path.addLine(to: cursor)
            drawn = cursor
            hasPendingEnd = false
            lines += 1
        }

        private mutating func begin(at point: CGPoint) {
            if let cursor, hypot(cursor.x - point.x, cursor.y - point.y) <= 1e-6 {
                return
            }
            flushPendingEnd()
            path.move(to: point)
            moves += 1
            cursor = point
            drawn = point
        }
    }
}

// MARK: - Scrubbing

/// One generated toolpath, flattened for the CAM scrub slider (see
/// `PanelOperationDetails`). Built once, off the main thread, together with the
/// preview path; scrubbing then only moves two numbers through it.
///
/// A *step* is one waypoint of the engine output — the CAM counterpart of one
/// G-code line in the controller's scrubber. After `n` steps the canvas draws
/// the first `vertexCount(afterStep: n)` points and puts the cutter at
/// `toolPosition(afterStep: n)`.
///
/// Unlike the all-toolpaths preview, nothing is deduplicated here: every
/// selected pass (see `ToolpathPreviewOptions`) is in it, in machining order,
/// so with several passes the slider walks through them one by one even
/// though from above they land on the same line.
struct ToolpathScrubData: Sendable {

    /// Cutting moves as disconnected pairs (start, end, start, end…), in world
    /// mm with their real Z (so every pass sits at its own depth), in machining
    /// order. Rapids add nothing.
    let points: [SIMD3<Float>]
    /// `vertexCounts[n]` = how many of `points` are drawn after `n` steps.
    /// `vertexCounts[0]` is 0, so it holds `stepCount + 1` entries.
    let vertexCounts: [Int]
    /// `toolPositions[n]` = where the tool is after `n` steps; index 0 is
    /// where the first move starts. Same length as `vertexCounts`.
    let toolPositions: [SIMD3<Float>]

    var stepCount: Int {
        vertexCounts.count - 1
    }

    func vertexCount(afterStep step: Int) -> Int {
        vertexCounts[min(max(step, 0), stepCount)]
    }

    func toolPosition(afterStep step: Int) -> SIMD3<Float> {
        toolPositions[min(max(step, 0), stepCount)]
    }
}

extension ToolpathPathBuilder {

    /// Flattens the passes `options` selects of `outputs` into scrub data, or nil
    /// if there is nothing to cut (no waypoint, or no move with any XY extent).
    /// Nothing is deduplicated: with several passes selected, the slider walks
    /// through each of them.
    static func scrubData(for outputs: [SC.OutputToolpath], options: ToolpathPreviewOptions) -> ToolpathScrubData? {

        var points: [SIMD3<Float>] = []
        var vertexCounts: [Int] = [0]
        var toolPositions: [SIMD3<Float>] = []

        func simd(_ point: CGPoint, _ z: Double) -> SIMD3<Float> {
            SIMD3<Float>(Float(point.x), Float(point.y), Float(z))
        }

        for output in outputs {
            for pass in options.passes.passes(of: output) {
                // Like the preview path: a pass starts wherever its first waypoint is,
                // no move is drawn from the end of the previous pass.
                var current: CGPoint?
                var currentZ = 0.0

                for waypoint in pass.waypoints {
                    let target = CGPoint(x: waypoint.position.x, y: waypoint.position.y)
                    let targetZ = Double(waypoint.position.z)
                    guard target.x.isFinite, target.y.isFinite, targetZ.isFinite else {
                        continue
                    }
                    let from = current ?? target
                    let fromZ = current == nil ? targetZ : currentZ
                    if toolPositions.isEmpty {
                        toolPositions.append(simd(from, fromZ))
                    }

                    switch waypoint.motion {
                    case .rapid:
                        break

                    case .linear:
                        // A plunge or a ramp has no (or little) XY extent but does cut
                        if hypot(target.x - from.x, target.y - from.y) > 1e-9 || abs(targetZ - fromZ) > 1e-9 {
                            points.append(simd(from, fromZ))
                            points.append(simd(target, targetZ))
                        }

                    case .arcCW(let center):
                        appendArc(from: from, fromZ: fromZ, to: target, toZ: targetZ,
                                  center: center, isCCW: false, into: &points)

                    case .arcCCW(let center):
                        appendArc(from: from, fromZ: fromZ, to: target, toZ: targetZ,
                                  center: center, isCCW: true, into: &points)
                    }

                    current = target
                    currentZ = targetZ
                    vertexCounts.append(points.count)
                    toolPositions.append(simd(target, targetZ))
                }
            }
        }

        guard !points.isEmpty, vertexCounts.count > 1 else {
            return nil
        }
        return ToolpathScrubData(points: points, vertexCounts: vertexCounts, toolPositions: toolPositions)
    }

    /// An arc as short chords, appended as line pairs. Same maths as `Pen.arc`
    /// (sweep in the direction of travel, a zero sweep is a full circle), kept
    /// separate so the preview path builder stays untouched.
    /// Z runs linearly from `fromZ` to `toZ` along the arc (a helix, if they differ).
    private static func appendArc(from: CGPoint,
                                  fromZ: Double,
                                  to: CGPoint,
                                  toZ: Double,
                                  center: CGPoint,
                                  isCCW: Bool,
                                  into points: inout [SIMD3<Float>]) {

        func simd(_ point: CGPoint, _ z: Double) -> SIMD3<Float> {
            SIMD3<Float>(Float(point.x), Float(point.y), Float(z))
        }

        let radius = hypot(from.x - center.x, from.y - center.y)
        guard radius > 1e-9 else {
            if hypot(to.x - from.x, to.y - from.y) > 1e-9 || abs(toZ - fromZ) > 1e-9 {
                points.append(simd(from, fromZ))
                points.append(simd(to, toZ))
            }
            return
        }

        let startAngle = atan2(from.y - center.y, from.x - center.x)
        let endAngle = atan2(to.y - center.y, to.x - center.x)

        var sweep = (isCCW ? endAngle - startAngle : startAngle - endAngle)
            .truncatingRemainder(dividingBy: 2 * .pi)
        if sweep < 1e-9 {
            sweep += 2 * .pi
        }
        let direction: Double = isCCW ? 1 : -1

        let chordAngle = 2 * acos(max(-1, 1 - chordTolerance / radius))
        let step = max(min(chordAngle, .pi / 8), 1e-3)
        let steps = max(1, Int((sweep / step).rounded(.up)))

        var previous = from
        var previousZ = fromZ
        for i in 1...steps {
            let next: CGPoint
            let nextZ: Double
            if i == steps {
                next = to
                nextZ = toZ
            } else {
                let angle = startAngle + direction * sweep * Double(i) / Double(steps)
                next = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                nextZ = fromZ + (toZ - fromZ) * Double(i) / Double(steps)
            }
            points.append(simd(previous, previousZ))
            points.append(simd(next, nextZ))
            previous = next
            previousZ = nextZ
        }
    }
}

// MARK: - Rest areas

extension ToolpathPathBuilder {

    /// The material a pocket's tool couldn't reach, as closed outlines: each corner's two walls
    /// and the tool-circle arc between them (an arc is drawn as straight chords). nil when there
    /// are no corners.
    static func restPath(for corners: [SC.RestCorner]) -> CGPath? {
        let path = CGMutablePath()

        for corner in corners {
            var isFirst = true
            for segment in corner.region {
                switch segment {
                    case .line(let start, let end):
                        if isFirst {
                            path.move(to: start)
                            isFirst = false
                        }
                        path.addLine(to: end)

                    case .arc(let center, let radius, let startAngle, let endAngle, let isCCW):
                        let start = CGPoint(x: center.x + radius * cos(startAngle), y: center.y + radius * sin(startAngle))
                        if isFirst {
                            path.move(to: start)
                            isFirst = false
                        } else {
                            path.addLine(to: start)
                        }
                        var sweep = (isCCW ? endAngle - startAngle : startAngle - endAngle)
                            .truncatingRemainder(dividingBy: 2 * .pi)
                        if sweep < 0 {
                            sweep += 2 * .pi
                        }
                        let steps = max(4, Int((sweep / (.pi / 32)).rounded(.up)))
                        let direction: Double = isCCW ? 1 : -1
                        for i in 1...steps {
                            let angle = startAngle + direction * sweep * Double(i) / Double(steps)
                            path.addLine(to: CGPoint(x: center.x + radius * cos(angle),
                                                     y: center.y + radius * sin(angle)))
                        }
                }
            }
            if !isFirst {
                path.closeSubpath()
            }
        }
        return path.isEmpty ? nil : path
    }
}
