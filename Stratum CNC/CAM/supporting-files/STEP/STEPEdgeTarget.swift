//
//  STEPEdgeTarget.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 02.11.2026.
//

import Foundation
import simd
import StratumCAM
import SwiftSTEP

/// A STEP edge an operation cuts. Same identity as the viewer's `STEP.EdgeID`, in a form
/// that is saved with the operation. Stable as long as the source file is unchanged.
struct STEPEdgeTarget: Codable, Hashable, Sendable {
    let importID: UUID
    let representationID: Int
    let bodyEntityID: Int
    /// Which placement of the part the edge belongs to (`STEP.BodyID.instance`). 0 for everything that
    /// is not an assembly's repeated part, and for projects saved before the field existed.
    let bodyInstance: Int
    let edgeEntityID: Int
    /// What the edge looks like, to find it again when the file is re-exported and the ids change
    /// (see `CAMModel.relinkSTEPTargets`). `nil` on projects saved before it existed: it is filled
    /// in the first time their file loads.
    var fingerprint: STEPEdgeFingerprint?

    init(_ id: STEP.EdgeID) {
        importID = id.importID
        representationID = id.bodyID.representationID
        bodyEntityID = id.bodyID.entityID
        bodyInstance = id.bodyID.instance
        edgeEntityID = id.entityID
    }

    /// The same, with the edge's fingerprint read from the scene it was picked in.
    @MainActor
    init(_ id: STEP.EdgeID, in scene: STEPDocumentScene?) {
        self.init(id)
        fingerprint = scene?.edgeFingerprint(of: id)
    }

    private enum CodingKeys: String, CodingKey {
        case importID, representationID, bodyEntityID, bodyInstance, edgeEntityID, fingerprint
    }

    // Identity is the ids only: a fingerprint being added or refreshed doesn't make it another edge.
    static func == (a: STEPEdgeTarget, b: STEPEdgeTarget) -> Bool {
        a.edgeID == b.edgeID
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(edgeID)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        importID = try container.decode(UUID.self, forKey: .importID)
        representationID = try container.decode(Int.self, forKey: .representationID)
        bodyEntityID = try container.decode(Int.self, forKey: .bodyEntityID)
        bodyInstance = try container.decodeIfPresent(Int.self, forKey: .bodyInstance) ?? 0
        edgeEntityID = try container.decode(Int.self, forKey: .edgeEntityID)
        fingerprint = try container.decodeIfPresent(STEPEdgeFingerprint.self, forKey: .fingerprint)
    }

    var edgeID: STEP.EdgeID {
        STEP.EdgeID(importID: importID,
                    bodyID: STEP.BodyID(representationID: representationID, entityID: bodyEntityID,
                                        instance: bodyInstance),
                   entityID: edgeEntityID)
    }
}


extension STEPDocumentScene {

    /// The sampled points of each wanted edge in canvas mm (its body's position applied).
    func edgePoints(for ids: Set<STEP.EdgeID>) -> [STEP.EdgeID: [SIMD3<Float>]] {
        var result: [STEP.EdgeID: [SIMD3<Float>]] = [:]
        for body in content.geometry.bodies {
            let offset = position(of: body.id)
            for edge in body.edges where ids.contains(edge.id) {
                let raw = body.points[edge.vertices]
                guard let first = raw.first else {
                    continue
                }
                // Consecutive line segments: the start, then the end of every segment.
                var points = [first + offset]
                var index = raw.startIndex
                while index + 1 < raw.endIndex {
                    points.append(raw[index + 1] + offset)
                    index += 2
                }
                result[edge.id] = points
            }
        }
        return result
    }

    /// Which of the wanted edges are circles or circular arcs.
    func circularEdges(among ids: Set<STEP.EdgeID>) -> Set<STEP.EdgeID> {
        var result: Set<STEP.EdgeID> = []
        for body in content.geometry.bodies {
            for edge in body.edges where edge.isCircular && ids.contains(edge.id) {
                result.insert(edge.id)
            }
        }
        return result
    }
}

extension STEPWorkspace {

    private func importIDs(in targets: [STEPEdgeTarget]) -> [UUID] {
        return targets.map(\.importID).uniqued()
    }

    /// The contours of the edges, for the operation engine. Throws when a model or an edge
    /// is gone (the source was removed, or replaced by a different file).
    /// - Parameter frame: the setup the operation is cut in. The edges are mapped into it first,
    ///   so the contours are what the machine sees when the stock is turned that way.
    /// - Parameter chamferEdge: set for a chamfer. When the edges are a chamfer's two rails (at two
    ///   heights) the one the operation follows is the rail that is the bevel's `.bottom` edge (where
    ///   the chamfer meets its wall, the lower rail) or its `.top` edge (the upper rail). With edges
    ///   at one height (a single edge picked as it is) nothing changes.
    func contours(for targets: [STEPEdgeTarget],
                  frame: SetupFrame = .identity,
                  chamferEdge: SC.ChamferEdge? = nil) throws -> [SC.Contour] {

        var edges = try sampledEdges(for: targets, frame: frame)
        if let chamferEdge, let rails = Self.chamferRails(of: edges, points: \.points) {
            edges = (chamferEdge == .bottom) ? rails.lower : rails.upper
        }
        return STEPContourBuilder.contours(from: edges)
    }

    /// The sampled edges as polylines in the operation's frame.
    private func polylines(for targets: [STEPEdgeTarget], frame: SetupFrame) throws -> [[SIMD3<Double>]] {
        try sampledEdges(for: targets, frame: frame).map(\.points)
    }

    /// The sampled edges in the operation's frame, each marked when it is a circle or an arc.
    private func sampledEdges(for targets: [STEPEdgeTarget], frame: SetupFrame) throws -> [STEPContourBuilder.Edge] {

        var edges: [STEPContourBuilder.Edge] = []
        for importID in importIDs(in: targets) {
            guard let scene = documents[importID] else {
                throw OperationGenerator.GenerationError.objectNotFound
            }
            let group = targets.filter { $0.importID == importID }
            let ids = Set(group.map(\.edgeID))
            let points = scene.edgePoints(for: ids)
            let circular = scene.circularEdges(among: ids)
            for target in group {
                guard let edge = points[target.edgeID] else {
                    throw OperationGenerator.GenerationError.shapeNotFound
                }
                edges.append(STEPContourBuilder.Edge(
                    points: edge.map { frame.map(SIMD3<Double>(Double($0.x), Double($0.y), Double($0.z))) },
                    isCircular: circular.contains(target.edgeID)))
            }
        }
        return edges
    }

    /// One entry per picked edge for the operation panel's "Selected" list: its size and its
    /// height from Z0, read from the geometry in the operation's frame.
    func shapeDetails(for targets: [STEPEdgeTarget], frame: SetupFrame = .identity) -> [ShapeDetail] {
        guard !targets.isEmpty, let all = try? polylines(for: targets, frame: frame) else {
            return []
        }
        return all.map { ShapeDetail.describeEdge($0) }
    }

    /// Edges at two heights split into the upper and the lower: a chamfer's rails. `nil` when
    /// they are all at one height (within 0.02 mm).
    private static func chamferRails(of polylines: [[SIMD3<Double>]]) -> (upper: [[SIMD3<Double>]], lower: [[SIMD3<Double>]])? {
        chamferRails(of: polylines, points: \.self)
    }

    private static func chamferRails<E>(of items: [E], points: KeyPath<E, [SIMD3<Double>]>) -> (upper: [E], lower: [E])? {
        let heights = items.map { item -> Double in
            let p = item[keyPath: points]
            return p.isEmpty ? 0 : p.reduce(0.0) { $0 + $1.z } / Double(p.count)
        }
        guard let low = heights.min(), let high = heights.max(), high - low > 0.02 else {
            return nil
        }
        let middle = (low + high) / 2
        var upper: [E] = [], lower: [E] = []
        for (item, height) in zip(items, heights) where !item[keyPath: points].isEmpty {
            if height < middle {
                lower.append(item)
            } else {
                upper.append(item)
            }
        }
        return (upper, lower)
    }

    /// The Z of the picked edges, read from the geometry in the operation's frame (0 = the top of
    /// the stock): a chamfer's selected edge sits at this height, wherever it is on the part.
    /// For a chamfer's two rails `upper` and `lower` are the heights of the two rails, so the
    /// bevel can be cut from either; for edges at one height (a single edge) they are the same.
    /// `nil` when there are no edges.
    func chamferEdgeHeights(for targets: [STEPEdgeTarget],
                            frame: SetupFrame = .identity) -> (upper: Double, lower: Double)? {
        guard let all = try? polylines(for: targets, frame: frame), !all.isEmpty else {
            return nil
        }
        func height(_ polylines: [[SIMD3<Double>]]) -> Double {
            let points = polylines.flatMap { $0 }
            return points.reduce(0.0) { $0 + $1.z } / Double(max(points.count, 1))
        }
        if let rails = Self.chamferRails(of: all), !rails.upper.isEmpty, !rails.lower.isEmpty {
            return (height(rails.upper).rounded(toPlaces: 3), height(rails.lower).rounded(toPlaces: 3))
        }
        let z = height(all).rounded(toPlaces: 3)
        return (z, z)
    }

    /// What picking a chamfer through its rails says about the chamfer, to start the operation's
    /// settings from: the width (how far the face runs sideways), the depth (how far it drops),
    /// and, when the sharp edge is a closed outline, which side of it the chamfer is on:
    /// `.inside` when the upper rail is inside the lower one (the edge of a part or a boss),
    /// `.outside` when it is outside (the rim of a hole). `nil` when the edges are not two rails.
    func chamferSuggestion(for targets: [STEPEdgeTarget],
                           frame: SetupFrame = .identity) -> (width: Double, depth: Double, side: SC.CutSide?)? {
        guard let all = try? polylines(for: targets, frame: frame),
              let rails = Self.chamferRails(of: all), !rails.upper.isEmpty, !rails.lower.isEmpty else {
            return nil
        }

        func flat(_ p: SIMD3<Double>) -> SIMD2<Double> {
            SIMD2<Double>(p.x, p.y)
        }
        func height(_ polylines: [[SIMD3<Double>]]) -> Double {
            let points = polylines.flatMap { $0 }
            return points.reduce(0.0) { $0 + $1.z } / Double(max(points.count, 1))
        }
        let depth = height(rails.upper) - height(rails.lower)

        // Segments of the lower rail, seen from above.
        var segments: [(SIMD2<Double>, SIMD2<Double>)] = []
        for polyline in rails.lower {
            for index in 0..<max(polyline.count - 1, 0) {
                segments.append((polyline[index].xy, polyline[index + 1].xy))
            }
        }
        guard !segments.isEmpty else {
            return nil
        }

        func distance(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
            let ab = b - a
            let length = simd_length_squared(ab)
            let t = length > 1e-12 ? min(1, max(0, simd_dot(p - a, ab) / length)) : 0
            return simd_distance(p, a + ab * t)
        }
        // The upper rail's starting points, each against the lower rail.
        let samples = rails.upper.compactMap { $0.first }.map(flat)
        let widths = samples.map { p in segments.map { distance(p, $0.0, $0.1) }.min() ?? 0 }.sorted()

        guard let width = widths.isEmpty ? nil : widths[widths.count / 2], width > 0.001 else {
            return nil
        }

        // Inside or outside needs a closed lower rail: every point where edges meet is shared by two.
        var degree: [SIMD2<Int>: Int] = [:]
        for polyline in rails.lower {
            guard let first = polyline.first, let last = polyline.last else {
                continue
            }
            let (a, b) = (first.xy.cell(), last.xy.cell())
            if a != b {
                degree[a, default: 0] += 1
                degree[b, default: 0] += 1
            }
        }
        var side: SC.CutSide?
        if !degree.values.contains(where: { $0 % 2 != 0 }), let point = samples.first {
            // Crossings of a ray to the right: odd means inside.
            var inside = false
            for (a, b) in segments where (a.y > point.y) != (b.y > point.y) {
                if point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x {
                    inside.toggle()
                }
            }
            side = inside ? .inside : .outside
        }
        return (width.rounded(toPlaces: 3), depth.rounded(toPlaces: 3), side)
    }

    /// Which side of the picked edges a contour should be cut on, guessed from where they are:
    /// `.outside` when they lie on the outermost boundary of the part seen from above (a ray
    /// from them leaves the part's whole outline without crossing another edge), `.inside`
    /// otherwise (a hole, a pocket wall). `nil` when there is nothing to judge from.
    func contourSideSuggestion(for targets: [STEPEdgeTarget], frame: SetupFrame = .identity) -> SC.CutSide? {
        guard let picked = try? polylines(for: targets, frame: frame), !picked.isEmpty else {
            return nil
        }
        func flat(_ p: SIMD3<Double>) -> SIMD2<Double> {
            SIMD2<Double>(p.x, p.y)
        }

        // Every edge of the bodies the picked edges belong to, seen from above, as segments.
        var segments: [(SIMD2<Double>, SIMD2<Double>)] = []
        for importID in importIDs(in: targets) {
            guard let scene = documents[importID] else {
                continue
            }
            let bodies = Set(targets.filter { $0.importID == importID }.map { $0.edgeID.bodyID })
            var ids = Set<STEP.EdgeID>()
            for body in scene.content.geometry.bodies where bodies.contains(body.id) {
                ids.formUnion(body.edges.map(\.id))
            }
            for points in scene.edgePoints(for: ids).values {
                let mapped = points.map { flat(frame.map(SIMD3<Double>(Double($0.x), Double($0.y), Double($0.z)))) }
                for index in 0..<max(mapped.count - 1, 0) where simd_distance(mapped[index], mapped[index + 1]) > 1e-6 {
                    segments.append((mapped[index], mapped[index + 1]))
                }
            }
        }
        guard !segments.isEmpty else {
            return nil
        }

        // The top and the bottom of a wall are the same line seen from above: count it once.
        struct Key: Hashable {
            let a: SIMD2<Int>, b: SIMD2<Int>
        }
        func cell(_ p: SIMD2<Double>) -> SIMD2<Int> {
            SIMD2<Int>(Int((p.x / 0.002).rounded()), Int((p.y / 0.002).rounded()))
        }
        var seen = Set<Key>()
        segments = segments.filter { a, b in
            var (ca, cb) = (cell(a), cell(b))
            if (ca.x, ca.y) > (cb.x, cb.y) {
                swap(&ca, &cb)
            }
            return seen.insert(Key(a: ca, b: cb)).inserted
        }

        // The picked edges as segments, and whether they close up into loops.
        var pickedSegments: [(SIMD2<Double>, SIMD2<Double>)] = []
        var degree: [SIMD2<Int>: Int] = [:]
        for polyline in picked {
            let points = polyline.map(flat)
            for index in 0..<max(points.count - 1, 0) where simd_distance(points[index], points[index + 1]) > 1e-6 {
                pickedSegments.append((points[index], points[index + 1]))
            }
            if let first = points.first, let last = points.last, cell(first) != cell(last) {
                degree[cell(first), default: 0] += 1
                degree[cell(last), default: 0] += 1
            }
        }
        guard !pickedSegments.isEmpty else {
            return nil
        }
        let isClosed = !degree.values.contains { $0 % 2 != 0 }

        func isInside(_ q: SIMD2<Double>, of list: [(SIMD2<Double>, SIMD2<Double>)]) -> Bool {
            var inside = false
            for (a, b) in list where (a.y > q.y) != (b.y > q.y) {
                if q.x < (b.x - a.x) * (q.y - a.y) / (b.y - a.y) + a.x {
                    inside.toggle()
                }
            }
            return inside
        }

        // Which side of the picked loop is material? Next to the loop, one side is solid and the
        // other is air, which the outline of the whole part tells by how many outlines enclose a
        // point (odd = solid, whatever the nesting: a boss in a groove in a disc). When the solid
        // side is the inside of the picked loop the tool goes outside it, and the other way round.
        if isClosed {
            let count = pickedSegments.count
            let step = max(1, count / 12)
            var outsideVotes = 0, insideVotes = 0
            for index in stride(from: 0, to: count, by: step) {
                let (a, b) = pickedSegments[index]
                let direction = b - a
                let length = simd_length(direction)
                let normal = SIMD2(-direction.y, direction.x) / length
                let middle = (a + b) / 2
                let left = middle + normal * 0.02
                let right = middle - normal * 0.02
                let solidLeft = isInside(left, of: segments)
                let solidRight = isInside(right, of: segments)
                guard solidLeft != solidRight else {
                    continue
                }
                let solid = solidLeft ? left : right
                if isInside(solid, of: pickedSegments) {
                    outsideVotes += 1
                } else {
                    insideVotes += 1
                }
            }
            if outsideVotes != insideVotes {
                return outsideVotes > insideVotes ? .outside : .inside
            }
        }

        // Not a closed loop, or no clear answer: outermost edges are cut outside.
        let all = picked.flatMap { $0 }.map(flat)
        guard !all.isEmpty else {
            return nil
        }
        let step = max(1, all.count / 8)
        let samples = stride(from: 0, to: all.count, by: step).map { all[$0] }

        let directions = (0..<48).map { i -> SIMD2<Double> in
            let a = Double(i) / 48 * 2 * .pi
            return SIMD2(cos(a), sin(a))
        }
        // A ray from `p` along `d` that crosses no edge farther than 0.01 mm from `p`.
        func escapes(from p: SIMD2<Double>, along d: SIMD2<Double>) -> Bool {
            for (a, b) in segments {
                let e = b - a
                let denominator = d.x * e.y - d.y * e.x
                guard abs(denominator) > 1e-12 else {
                    continue
                }
                let w = a - p
                let t = (w.x * e.y - w.y * e.x) / denominator     // along the ray
                let u = (w.x * d.y - w.y * d.x) / denominator     // along the segment
                if t > 0.01, u >= -1e-9, u <= 1 + 1e-9 {
                    return false
                }
            }
            return true
        }

        let outer = samples.filter { p in directions.contains { escapes(from: p, along: $0) } }
        return outer.count * 2 > samples.count ? .outside : .inside
    }

    /// End Z for a toolpath cutting these edges: the distance from z0 down to the edges,
    /// the shortest one when they are at different heights. An edge's height is the mean Z
    /// of its points; edges at or above z0 have no depth to cut and are ignored. The circle
    /// at the top of a hole counts as the circle at its bottom, so a hole is cut to its depth.
    /// `nil` when none of them is below z0.
    /// - Parameter frame: the setup the operations cut in: depth is measured from that setup's z0.
    func suggestedEndZ(for targets: [STEPEdgeTarget], frame: SetupFrame = .identity) -> Double? {
        var depths: [Double] = []
        for importID in importIDs(in: targets) {
            guard let scene = documents[importID] else {
                continue
            }
            let ids = Set(targets.filter { $0.importID == importID }.map(\.edgeID))
            let bottoms = scene.content.geometry.holeBottoms(of: ids)
            let cut = Set(ids.map { bottoms[$0] ?? $0 })
            for points in scene.edgePoints(for: cut).values where !points.isEmpty {
                let meanZ = points.reduce(0.0) { sum, point in
                    sum + frame.map(SIMD3<Double>(Double(point.x), Double(point.y), Double(point.z))).z
                } / Double(points.count)
                if -meanZ > 0.001 {
                    depths.append(-meanZ)
                }
            }
        }
        guard let shortest = depths.min() else {
            return nil
        }
        return -shortest.rounded(toPlaces: 3)
    }
}
