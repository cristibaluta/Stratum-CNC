//
//  STEPDisplayGeometry+Similar.swift
//  Stratum CNC
//
//  "Select similar" for edges that are not hole rims, e.g. the teeth of a knurled wheel. The
//  selection is taken as one group: another copy of it is found when every edge of the group has
//  its counterpart in the same place relative to the others (the copy may be moved along any axis
//  and turned about Z, so the height it sits at does not matter). An edge that only looks like one
//  edge of the group, e.g. its duplicate at the bottom of the part, is not selected.
//
//  A selection spread over several bodies falls back to matching each edge on its own.
//

import Foundation
import simd
import SwiftSTEP

extension STEPDisplayGeometry {

    private struct EdgeInfo {
        let id: STEP.EdgeID
        let start: SIMD3<Float>
        let end: SIMD3<Float>
        let measure: EdgeMeasure

        init(edge: EdgeRange, body: Body) {
            let polyline = STEPDisplayGeometry.polyline(of: edge, in: body)
            id = edge.id
            start = polyline[0]
            end = polyline[polyline.count - 1]
            measure = STEPDisplayGeometry.measure(polyline: polyline)
        }

        /// The point the edge is placed by when it has no direction of its own: a circle's centre.
        var anchor: SIMD3<Float> {
            measure.center ?? start
        }

        var chordXY: SIMD2<Float> {
            SIMD2(end.x - start.x, end.y - start.y)
        }

        /// Same kind, length and radius.
        func sameShape(as other: EdgeInfo) -> Bool {
            guard measure.kind == other.measure.kind else {
                return false
            }
            let tolerance = max(STEPDisplayGeometry.measureTolerance,
                                0.002 * max(measure.length, other.measure.length))
            guard abs(measure.length - other.measure.length) <= tolerance else {
                return false
            }
            if let radius = measure.radius, let otherRadius = other.measure.radius {
                return abs(radius - otherRadius) <= tolerance
            }
            return true
        }
    }

    /// A move that turns about Z and then translates.
    private struct Placement {
        let angle: Float
        let from: SIMD3<Float>
        let to: SIMD3<Float>

        func apply(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let v = p - from
            let c = cos(angle), s = sin(angle)
            return SIMD3(v.x * c - v.y * s, v.x * s + v.y * c, v.z) + to
        }
    }

    private static let similarPositionTolerance: Float = 0.03

    /// The edges that complete another copy of the selected group (same shapes, same layout).
    /// Does not include `ids`.
    func similarEdges(to ids: Set<STEP.EdgeID>, hiddenBodies: Set<STEP.BodyID> = []) -> Set<STEP.EdgeID> {
        let selectedBodies = Set(ids.map(\.bodyID))
        guard selectedBodies.count == 1, let bodyID = selectedBodies.first,
              !hiddenBodies.contains(bodyID),
              let body = bodies.first(where: { $0.id == bodyID }) else {
            return similarEdgesOneByOne(to: ids, hiddenBodies: hiddenBodies)
        }

        let all = body.edges.map { EdgeInfo(edge: $0, body: body) }
        let group = all.filter { ids.contains($0.id) }
        guard let reference = group.max(by: { simd_length($0.chordXY) < simd_length($1.chordXY) }) else {
            return []
        }
        // The edge the copies are lined up by: the one with the longest chord in plan, which gives
        // the turn. With none (circles, vertical lines) the copies are only moved, not turned.
        let hasDirection = simd_length(reference.chordXY) > 0.05

        var result = Set<STEP.EdgeID>()
        for candidate in all where !ids.contains(candidate.id) && !result.contains(candidate.id)
            && candidate.sameShape(as: reference) {

            var placements: [Placement] = []
            if hasDirection {
                let referenceAngle = atan2(reference.chordXY.y, reference.chordXY.x)
                // The candidate's chord may run either way.
                let forward = atan2(candidate.chordXY.y, candidate.chordXY.x)
                placements.append(Placement(angle: forward - referenceAngle, from: reference.start, to: candidate.start))
                let backward = atan2(-candidate.chordXY.y, -candidate.chordXY.x)
                placements.append(Placement(angle: backward - referenceAngle, from: reference.start, to: candidate.end))
            } else {
                placements.append(Placement(angle: 0, from: reference.anchor, to: candidate.anchor))
            }

            for placement in placements {
                var copy: [STEP.EdgeID] = []
                for member in group {
                    guard let match = counterpart(of: member, placed: placement, in: all) else {
                        break
                    }
                    copy.append(match)
                }
                if copy.count == group.count {
                    result.formUnion(copy)
                    break
                }
            }
        }
        return result.subtracting(ids)
    }

    /// The edge at the place `member` lands at under `placement`, with the same shape.
    private func counterpart(of member: EdgeInfo, placed placement: Placement, in all: [EdgeInfo]) -> STEP.EdgeID? {
        let tolerance = Self.similarPositionTolerance
        let start = placement.apply(member.start)
        let end = placement.apply(member.end)
        let center = member.measure.center.map(placement.apply)

        return all.first { other in
            guard other.sameShape(as: member) else {
                return false
            }
            let direct = simd_distance(other.start, start) <= tolerance && simd_distance(other.end, end) <= tolerance
            let flipped = simd_distance(other.start, end) <= tolerance && simd_distance(other.end, start) <= tolerance
            guard direct || flipped else {
                return false
            }
            if let center, let otherCenter = other.measure.center {
                return simd_distance(center, otherCenter) <= tolerance
            }
            return true
        }?.id
    }

    /// Each selected edge on its own: the same kind, length, radius and rise, at any height.
    private func similarEdgesOneByOne(to ids: Set<STEP.EdgeID>, hiddenBodies: Set<STEP.BodyID>) -> Set<STEP.EdgeID> {
        var references: [(info: EdgeInfo, rise: Float)] = []
        for body in bodies {
            for edge in body.edges where ids.contains(edge.id) {
                let info = EdgeInfo(edge: edge, body: body)
                references.append((info, abs(info.end.z - info.start.z)))
            }
        }
        var result = Set<STEP.EdgeID>()
        for body in bodies where !hiddenBodies.contains(body.id) {
            for edge in body.edges where !ids.contains(edge.id) {
                let info = EdgeInfo(edge: edge, body: body)
                let rise = abs(info.end.z - info.start.z)
                if references.contains(where: { $0.info.sameShape(as: info) && abs($0.rise - rise) <= 0.01 }) {
                    result.insert(edge.id)
                }
            }
        }
        return result
    }
}
