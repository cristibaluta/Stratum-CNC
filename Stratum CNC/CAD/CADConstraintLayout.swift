//
//  CADConstraintLayout.swift
//  Stratum CNC
//
//  How the constraints of the drawing are shown: a small badge next to what each geometric constraint
//  holds (H on a horizontal line, a lock on a fixed point...), and for each dimension its value at its label
//  position with extension and dimension lines drawn on the canvas. The badges are SwiftUI views over the
//  canvas (`CADConstraintsOverlay`), the lines are batches of the canvas, like the drawing.
//

import Foundation
import simd
import StratumCAD

/// One badge over the canvas. A geometric constraint between two objects has a badge on each of them.
struct ConstraintMark: Identifiable, Equatable {
    /// Unique among the badges: the constraint ID and which of its badges this is.
    let id: String
    let constraint: CAD.ID
    let kind: CAD.Constraint.Kind
    /// Where it is, in model units: next to the object for a geometric constraint, the label position for a dimension.
    let anchor: SIMD2<Double>
    /// How many badges come before this one on the same object, so they sit side by side.
    let slot: Int
    let text: String
    /// An SF Symbol shown instead of the text.
    let symbol: String?
    let isDimension: Bool
    let isDriving: Bool
    let help: String
}

enum CADConstraintLayout {

    /// The dimension lines of driving dimensions.
    static let dimensionColor = SIMD4<Float>(0.95, 0.72, 0.3, 1)
    /// Driven (reference) dimensions.
    static let drivenColor = SIMD4<Float>(0.6, 0.62, 0.66, 1)
    /// Geometry that the constraints hold completely.
    static let constrainedColor = SIMD4<Float>(0.5, 0.86, 0.5, 1)
    /// Constraints that a refused command named as conflicting with it.
    static let conflictColor = SIMD4<Float>(1.0, 0.3, 0.3, 1)

    // MARK: - Names

    static func title(of kind: CAD.Constraint.Kind) -> String {
        switch kind {
        case .coincident: "Coincident"
        case .horizontal: "Horizontal"
        case .vertical: "Vertical"
        case .parallel: "Parallel"
        case .perpendicular: "Perpendicular"
        case .tangent: "Tangent"
        case .concentric: "Concentric"
        case .equal: "Equal"
        case .midpoint: "Midpoint"
        case .symmetric: "Symmetric"
        case .collinear: "Collinear"
        case .fixed: "Fixed"
        case .distance: "Aligned dimension"
        case .horizontalDistance: "Horizontal dimension"
        case .verticalDistance: "Vertical dimension"
        case .angle: "Angular dimension"
        case .radius: "Radius dimension"
        case .diameter: "Diameter dimension"
        }
    }

    /// The text of the badge of a geometric constraint, or nil when it shows a symbol.
    private static func badgeText(of kind: CAD.Constraint.Kind) -> String {
        switch kind {
        case .coincident: "●"
        case .horizontal: "H"
        case .vertical: "V"
        case .parallel: "∥"
        case .perpendicular: "⊥"
        case .tangent: "T"
        case .concentric: "◎"
        case .equal: "="
        case .midpoint: "△"
        case .symmetric: "⇹"
        case .collinear: "⋯"
        default: ""
        }
    }

    private static func badgeSymbol(of kind: CAD.Constraint.Kind) -> String? {
        kind == .fixed ? "lock.fill" : nil
    }

    /// The value of a dimension as its label shows it: `50`, `R10`, `⌀20`, `30°`, in parentheses when it is driven.
    static func valueText(_ constraint: CAD.Constraint) -> String {
        guard let dimension = constraint.dimension else {
            return ""
        }
        var text: String
        switch constraint.kind {
        case .angle: text = CADText.format(abs(dimension.value) * 180 / .pi) + "°"
        case .radius: text = "R" + CADText.format(dimension.value)
        case .diameter: text = "⌀" + CADText.format(dimension.value)
        default: text = CADText.format(abs(dimension.value))
        }
        if let expression = dimension.expression {
            text = expression + " = " + text
        }
        return dimension.isDriving ? text : "(" + text + ")"
    }

    /// The value as it is typed to change it: degrees for an angle, without R or ⌀.
    static func editText(_ constraint: CAD.Constraint) -> String {
        guard let dimension = constraint.dimension else {
            return ""
        }
        if let expression = dimension.expression {
            return expression
        }
        if constraint.kind == .angle {
            return CADText.format(abs(dimension.value) * 180 / .pi)
        }
        return CADText.format(abs(dimension.value))
    }

    // MARK: - Badges

    /// The badges of every constraint of the drawing, in the order of their IDs.
    static func marks(in document: CAD.Document) -> [ConstraintMark] {
        var marks: [ConstraintMark] = []
        var slots: [String: Int] = [:]
        let constraints = document.modelSpace.constraints.sorted { $0.key < $1.key }
        for (id, constraint) in constraints {
            let help = "\(title(of: constraint.kind)) #\(id) | Click to select, Delete to remove, right-click for more"
            if constraint.kind.isDimension, let dimension = constraint.dimension {
                marks.append(ConstraintMark(id: "\(id)",
                                            constraint: id,
                                            kind: constraint.kind,
                                            anchor: dimension.labelPosition,
                                            slot: 0,
                                            text: valueText(constraint),
                                            symbol: nil,
                                            isDimension: true,
                                            isDriving: dimension.isDriving,
                                            help: help + ", double-click to change the value, drag to move it"))
                continue
            }
            for (index, place) in badgePlaces(of: constraint, in: document).enumerated() {
                let slot = slots[place.key, default: 0]
                slots[place.key] = slot + 1
                marks.append(ConstraintMark(id: "\(id)-\(index)",
                                            constraint: id,
                                            kind: constraint.kind,
                                            anchor: place.point,
                                            slot: slot,
                                            text: badgeText(of: constraint.kind),
                                            symbol: badgeSymbol(of: constraint.kind),
                                            isDimension: false,
                                            isDriving: true,
                                            help: help))
            }
        }
        return marks
    }

    /// Where the badges of a geometric constraint go: on each object it holds, or on the point it holds. `key`
    /// names the object, so badges on the same one are put side by side.
    private static func badgePlaces(of constraint: CAD.Constraint,
                                    in document: CAD.Document) -> [(key: String, point: SIMD2<Double>)] {
        let refs = constraint.refs
        func place(_ id: CAD.ID) -> (key: String, point: SIMD2<Double>)? {
            anchor(of: id, in: document).map { ("\(id)", $0) }
        }
        switch constraint.kind {
        case .horizontal, .vertical:
            if refs.count == 2,
               let a = position(of: refs[0], in: document),
               let b = position(of: refs[1], in: document) {
                return [("\(refs[0])-\(refs[1])", (a + b) / 2)]
            }
            return refs.prefix(1).compactMap(place)
        case .coincident, .midpoint:
            return refs.prefix(1).compactMap(place)
        case .symmetric:
            return refs.prefix(2).compactMap(place)
        default:
            return refs.compactMap(place)
        }
    }

    /// The position of a point of the model, or of a POINT object.
    static func position(of id: CAD.ID, in document: CAD.Document) -> SIMD2<Double>? {
        if document.modelSpace.points[id] != nil {
            return document.position(of: id)
        }
        if case .point(let point)? = document.modelSpace.entities[id]?.curve {
            return document.position(of: point)
        }
        return nil
    }

    /// Where a badge of the point or object `id` goes: on the point, the middle of a line or an arc, the
    /// top right of a circle.
    static func anchor(of id: CAD.ID, in document: CAD.Document) -> SIMD2<Double>? {
        if let point = position(of: id, in: document) {
            return point
        }
        guard let primitive = primitive(of: id, in: document) else {
            return nil
        }
        switch primitive {
        case .point(let p): return p
        case let .line(start, end): return (start + end) / 2
        case let .circle(center, radius): return center + SIMD2(1, 1) / 2.squareRoot() * radius
        case .arc, .spline: return primitive.point(at: 0.5)
        }
    }

    private static func primitive(of id: CAD.ID, in document: CAD.Document) -> CAD.Primitive? {
        document.modelSpace.entities[id]?.curve.primitive(position: { document.position(of: $0) })
    }

    private static func line(_ id: CAD.ID, in document: CAD.Document) -> (SIMD2<Double>, SIMD2<Double>)? {
        if case let .line(start, end)? = primitive(of: id, in: document) {
            return (start, end)
        }
        return nil
    }

    private static func round(_ id: CAD.ID, in document: CAD.Document) -> (center: SIMD2<Double>, radius: Double)? {
        switch primitive(of: id, in: document) {
        case let .circle(center, radius)?: return (center, radius)
        case let .arc(center, radius, _, _)?: return (center, radius)
        default: return nil
        }
    }

    // MARK: - Dimension lines

    /// The two points a distance is measured between: the ends of a line, two points, or a point and its
    /// foot on a line.
    private static func measuredPoints(_ refs: [CAD.ID],
                                       in document: CAD.Document) -> (SIMD2<Double>, SIMD2<Double>)? {
        if refs.count == 1 {
            return line(refs[0], in: document)
        }
        guard refs.count == 2 else {
            return nil
        }
        let a = position(of: refs[0], in: document)
        let b = position(of: refs[1], in: document)
        if let a, let b {
            return (a, b)
        }
        if let a, case let (start, end)? = line(refs[1], in: document) {
            return (a, foot(of: a, on: start, end))
        }
        if let b, case let (start, end)? = line(refs[0], in: document) {
            return (foot(of: b, on: start, end), b)
        }
        return nil
    }

    private static func foot(of p: SIMD2<Double>, on start: SIMD2<Double>, _ end: SIMD2<Double>) -> SIMD2<Double> {
        let d = end - start
        let lengthSquared = simd_length_squared(d)
        guard lengthSquared > 1e-18 else {
            return start
        }
        return start + d * (simd_dot(p - start, d) / lengthSquared)
    }

    /// The extension and dimension lines of a dimension, as a line list. Empty for a geometric constraint, or
    /// when what it measures is gone.
    static func dimensionVertices(_ constraint: CAD.Constraint,
                                  in document: CAD.Document,
                                  color: SIMD4<Float>) -> [CADVertex] {
        guard let dimension = constraint.dimension else {
            return []
        }
        let label = dimension.labelPosition
        func seg(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> [CADVertex] {
            CADOverlay.segmentVertices(from: a, to: b, color: color)
        }
        switch constraint.kind {
        case .distance, .horizontalDistance, .verticalDistance:
            guard case let (a, b)? = measuredPoints(constraint.refs, in: document) else {
                return []
            }
            var a2: SIMD2<Double>
            var b2: SIMD2<Double>
            switch constraint.kind {
            case .horizontalDistance:
                a2 = SIMD2(a.x, label.y)
                b2 = SIMD2(b.x, label.y)
            case .verticalDistance:
                a2 = SIMD2(label.x, a.y)
                b2 = SIMD2(label.x, b.y)
            default:
                let length = simd_distance(a, b)
                guard length > 1e-9 else {
                    return []
                }
                let along = (b - a) / length
                let normal = SIMD2(-along.y, along.x)
                let offset = simd_dot(label - a, normal)
                a2 = a + normal * offset
                b2 = b + normal * offset
            }
            var out = seg(a, a2) + seg(b, b2) + seg(a2, b2)
            // A label beyond the ends gets the dimension line run on to it
            let span = b2 - a2
            let spanLength = simd_length(span)
            if spanLength > 1e-9 {
                let t = simd_dot(label - a2, span) / (spanLength * spanLength)
                if t < 0 {
                    out += seg(a2, a2 + span * t)
                } else if t > 1 {
                    out += seg(b2, a2 + span * t)
                }
            }
            return out
        case .radius, .diameter:
            guard let ref = constraint.refs.first, case let (center, radius)? = round(ref, in: document) else {
                return []
            }
            let toLabel = label - center
            let distance = simd_length(toLabel)
            let direction = distance > 1e-9 ? toLabel / distance : SIMD2(1, 0)
            let rim = center + direction * radius
            let start = constraint.kind == .diameter ? center - direction * radius : center
            var out = seg(start, rim)
            if distance > radius {
                out += seg(rim, label)
            }
            return out
        case .angle:
            guard constraint.refs.count == 2,
                  case let (s1, e1)? = line(constraint.refs[0], in: document),
                  case let (s2, e2)? = line(constraint.refs[1], in: document) else {
                return []
            }
            let d1 = e1 - s1
            let d2 = e2 - s2
            let cross = d1.x * d2.y - d1.y * d2.x
            guard abs(cross) > 1e-12 else {
                return []
            }
            // Where the two infinite lines meet
            let t = ((s2.x - s1.x) * d2.y - (s2.y - s1.y) * d2.x) / cross
            let vertex = s1 + d1 * t
            let radius = simd_distance(label, vertex)
            guard radius > 1e-9 else {
                return []
            }
            let start = atan2(d1.y, d1.x)
            let sweep = dimension.value
            let segments = max(8, Int(abs(sweep) / (.pi / 32)))
            var out: [CADVertex] = []
            var previous = vertex + SIMD2(cos(start), sin(start)) * radius
            for i in 1...segments {
                let angle = start + sweep * Double(i) / Double(segments)
                let next = vertex + SIMD2(cos(angle), sin(angle)) * radius
                out += seg(previous, next)
                previous = next
            }
            return out
        default:
            return []
        }
    }
}
