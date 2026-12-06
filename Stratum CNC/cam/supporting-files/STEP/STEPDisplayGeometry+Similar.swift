//
//  STEPDisplayGeometry+Similar.swift
//  Stratum CNC
//
//  "Select similar" for edges that are not hole rims, e.g. the teeth of a knurled wheel: edges
//  with the same shape (kind, length, radius) and the same rise (how far the end is above the
//  start), wherever they are. The height they sit at is not compared, so outlines that are
//  spread over several Z levels are found as well.
//

import Foundation
import simd
import SwiftSTEP

extension STEPDisplayGeometry {

    /// What makes two edges the same shape, independent of where they are.
    private struct EdgeSignature {
        let kind: EdgeMeasure.Kind
        let length: Float
        let radius: Float?
        /// |end.z - start.z|: the rise of the edge.
        let rise: Float
        /// |normal.z| of an arc's plane: told apart a flat arc from a standing one.
        let flatness: Float?

        init(polyline: [SIMD3<Float>]) {
            let measure = STEPDisplayGeometry.measure(polyline: polyline)
            kind = measure.kind
            length = measure.length
            radius = measure.radius
            rise = abs(polyline[polyline.count - 1].z - polyline[0].z)
            flatness = measure.normal.map { abs($0.z) }
        }

        func matches(_ other: EdgeSignature) -> Bool {
            guard kind == other.kind else {
                return false
            }
            let tolerance = max(STEPDisplayGeometry.measureTolerance, 0.002 * max(length, other.length))
            guard abs(length - other.length) <= tolerance,
                  abs(rise - other.rise) <= tolerance else {
                return false
            }
            if let radius, let otherRadius = other.radius, abs(radius - otherRadius) > tolerance {
                return false
            }
            if let flatness, let otherFlatness = other.flatness, abs(flatness - otherFlatness) > 0.01 {
                return false
            }
            return true
        }
    }

    /// The edges shaped like any of `ids` (same kind, length, radius and rise), at any height.
    /// Does not include `ids`.
    func similarEdges(to ids: Set<STEP.EdgeID>, hiddenBodies: Set<STEP.BodyID> = []) -> Set<STEP.EdgeID> {
        var references: [EdgeSignature] = []
        for body in bodies {
            for edge in body.edges where ids.contains(edge.id) {
                references.append(EdgeSignature(polyline: Self.polyline(of: edge, in: body)))
            }
        }
        guard !references.isEmpty else {
            return []
        }

        var result = Set<STEP.EdgeID>()
        for body in bodies where !hiddenBodies.contains(body.id) {
            for edge in body.edges where !ids.contains(edge.id) {
                let signature = EdgeSignature(polyline: Self.polyline(of: edge, in: body))
                if references.contains(where: { $0.matches(signature) }) {
                    result.insert(edge.id)
                }
            }
        }
        return result
    }
}
