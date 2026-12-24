//
//  CADConstraintTools.swift
//  Stratum CNC
//
//  The constraint tools of the 2D CAD title bar: the geometric constraints (sent as `GC`) and the
//  dimensions (sent as `DCON`). Each tool collects clicks on points and objects until it has what its
//  command takes; a dimension then takes one more click, for where its value goes.
//

import Foundation
import StratumCAD

/// What a click of a constraint tool landed on.
enum ConstraintPickTarget: Equatable {
    /// A point of the model: the end of a line, the center of a circle, a POINT object.
    case point
    case line
    /// A circle or an arc.
    case round
    /// Something that can't be constrained (a spline).
    case unsupported
}

/// A point or an object clicked by a constraint tool: its reference in the command (`#4.end`, `#7`), the ID the
/// constraint will store, what it is and where it is.
struct ConstraintPick: Equatable {
    let reference: String
    let id: CAD.ID
    let target: ConstraintPickTarget
    let position: SIMD2<Double>
}

enum ConstraintTool: String, CaseIterable, Identifiable {
    // Geometric
    case coincident, horizontal, vertical, parallel, perpendicular, tangent
    case equal, concentric, collinear, symmetric, midpoint, fix
    // Dimensions
    case alignedDimension, horizontalDimension, verticalDimension, angleDimension, radiusDimension, diameterDimension

    static let geometric: [ConstraintTool] = [.coincident, .horizontal, .vertical, .parallel, .perpendicular, .tangent,
                                              .equal, .concentric, .collinear, .symmetric, .midpoint, .fix]
    static let dimensions: [ConstraintTool] = [.alignedDimension, .horizontalDimension, .verticalDimension,
                                               .angleDimension, .radiusDimension, .diameterDimension]

    var id: String {
        rawValue
    }

    var isDimension: Bool {
        switch self {
        case .alignedDimension, .horizontalDimension, .verticalDimension,
             .angleDimension, .radiusDimension, .diameterDimension:
            return true
        default:
            return false
        }
    }

    var title: String {
        switch self {
        case .coincident: "Coincident"
        case .horizontal: "Horizontal"
        case .vertical: "Vertical"
        case .parallel: "Parallel"
        case .perpendicular: "Perpendicular"
        case .tangent: "Tangent"
        case .equal: "Equal"
        case .concentric: "Concentric"
        case .collinear: "Collinear"
        case .symmetric: "Symmetric"
        case .midpoint: "Midpoint"
        case .fix: "Fix"
        case .alignedDimension: "Aligned Dimension"
        case .horizontalDimension: "Horizontal Dimension"
        case .verticalDimension: "Vertical Dimension"
        case .angleDimension: "Angular Dimension"
        case .radiusDimension: "Radius Dimension"
        case .diameterDimension: "Diameter Dimension"
        }
    }

    /// The command word and its type keyword.
    private var commandPrefix: String {
        switch self {
        case .coincident: "GC COINCIDENT"
        case .horizontal: "GC HORIZONTAL"
        case .vertical: "GC VERTICAL"
        case .parallel: "GC PARALLEL"
        case .perpendicular: "GC PERPENDICULAR"
        case .tangent: "GC TANGENT"
        case .equal: "GC EQUAL"
        case .concentric: "GC CONCENTRIC"
        case .collinear: "GC COLLINEAR"
        case .symmetric: "GC SYMMETRIC"
        case .midpoint: "GC MIDPOINT"
        case .fix: "GC FIX"
        case .alignedDimension: "DCON ALIGNED"
        case .horizontalDimension: "DCON HORIZONTAL"
        case .verticalDimension: "DCON VERTICAL"
        case .angleDimension: "DCON ANGULAR"
        case .radiusDimension: "DCON RADIUS"
        case .diameterDimension: "DCON DIAMETER"
        }
    }

    /// The kind of the constraint the tool makes.
    var kind: CAD.Constraint.Kind {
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
        case .fix: .fixed
        case .alignedDimension: .distance
        case .horizontalDimension: .horizontalDistance
        case .verticalDimension: .verticalDistance
        case .angleDimension: .angle
        case .radiusDimension: .radius
        case .diameterDimension: .diameter
        }
    }

    /// The tooltip of the button.
    var help: String {
        switch self {
        case .coincident: "Coincident: click two points, or a point and the line, circle or arc it goes on"
        case .horizontal: "Horizontal: click a line, or two points"
        case .vertical: "Vertical: click a line, or two points"
        case .parallel: "Parallel: click two lines"
        case .perpendicular: "Perpendicular: click two lines"
        case .tangent: "Tangent: click a line and a circle or arc, or two circles or arcs"
        case .equal: "Equal: click two lines (length), or two circles or arcs (radius)"
        case .concentric: "Concentric: click two circles or arcs"
        case .collinear: "Collinear: click two lines that go on one infinite line"
        case .symmetric: "Symmetric: click two points, then the line of symmetry"
        case .midpoint: "Midpoint: click a point and the line whose middle it goes to"
        case .fix: "Fix: click a point, line, circle or arc that must stay where it is"
        case .alignedDimension: "Aligned dimension: click a line, or two points, then where the value goes"
        case .horizontalDimension: "Horizontal dimension: click a line, or two points, then where the value goes"
        case .verticalDimension: "Vertical dimension: click a line, or two points, then where the value goes"
        case .angleDimension: "Angular dimension: click two lines, then where the value goes"
        case .radiusDimension: "Radius dimension: click a circle or arc, then where the value goes"
        case .diameterDimension: "Diameter dimension: click a circle or arc, then where the value goes"
        }
    }

    // MARK: - Clicks

    /// True when the next click looks for a point of the model first, and for an object only when no point is
    /// in reach. Clicking a line near its end then takes the end; clicking its middle takes the line.
    func prefersPoint(after picks: [ConstraintPick]) -> Bool {
        switch self {
        case .coincident, .horizontal, .vertical, .fix,
             .alignedDimension, .horizontalDimension, .verticalDimension:
            return true
        case .symmetric:
            return picks.count < 2
        case .midpoint:
            return !picks.contains { $0.target == .point }
        default:
            return false
        }
    }

    /// Why `pick` can't be the next click, or nil when it can.
    func refusal(of pick: ConstraintPick, after picks: [ConstraintPick]) -> String? {
        if pick.target == .unsupported {
            return "This object can't be constrained: click a point, a line, a circle or an arc"
        }
        let first = picks.first?.target
        switch self {
        case .horizontal, .vertical, .horizontalDimension, .verticalDimension:
            if picks.isEmpty {
                return pick.target == .round ? "Click a line, or the first of two points" : nil
            }
            return pick.target == .point ? nil : "Click the second point"
        case .alignedDimension:
            if picks.isEmpty {
                return pick.target == .round ? "Click a line, or the first of two points" : nil
            }
            return pick.target == .round ? "Click a second point, or a line" : nil
        case .coincident:
            if pick.target != .point && picks.contains(where: { $0.target != .point }) {
                return "One of the two must be a point"
            }
            return nil
        case .fix:
            return nil
        case .parallel, .perpendicular, .collinear, .angleDimension:
            return pick.target == .line ? nil : "Click a line"
        case .tangent:
            if pick.target == .point {
                return "Click a line, a circle or an arc"
            }
            if first == .line && pick.target == .line {
                return "Click a circle or an arc: two lines can't be tangent"
            }
            return nil
        case .equal:
            if pick.target == .point {
                return "Click a line, a circle or an arc"
            }
            if let first, first != pick.target {
                return first == .line ? "Click another line" : "Click another circle or arc"
            }
            return nil
        case .concentric, .radiusDimension, .diameterDimension:
            return pick.target == .round ? nil : "Click a circle or an arc"
        case .symmetric:
            if picks.count < 2 {
                return pick.target == .point ? nil : "Click a point"
            }
            return pick.target == .line ? nil : "Click the line of symmetry"
        case .midpoint:
            switch pick.target {
            case .point:
                return picks.contains { $0.target == .point } ? "Click a line" : nil
            case .line:
                return picks.contains { $0.target == .line } ? "Click a point" : nil
            default:
                return "Click a point and a line"
            }
        }
    }

    /// True when the clicks name everything the constraint takes. A dimension then waits for the click that
    /// places its value.
    func isComplete(_ picks: [ConstraintPick]) -> Bool {
        switch self {
        case .horizontal, .vertical, .alignedDimension, .horizontalDimension, .verticalDimension:
            return picks.first?.target == .line || picks.count == 2
        case .fix, .radiusDimension, .diameterDimension:
            return picks.count == 1
        case .symmetric:
            return picks.count == 3
        default:
            return picks.count == 2
        }
    }

    /// What to click next.
    func hint(_ picks: [ConstraintPick]) -> String {
        if isDimension && isComplete(picks) {
            return "Click where the value goes | Esc to start again"
        }
        switch (self, picks.count) {
        case (.coincident, 0): return "Click a point (near the end of a line, or a center)"
        case (.coincident, _): return "Click the second point, or the line, circle or arc it goes on"
        case (.horizontal, 0), (.vertical, 0): return "Click a line, or the first of two points"
        case (.horizontal, _), (.vertical, _): return "Click the second point"
        case (.parallel, 0), (.perpendicular, 0), (.collinear, 0): return "Click the first line"
        case (.parallel, _), (.perpendicular, _), (.collinear, _): return "Click the second line"
        case (.tangent, 0): return "Click a line, a circle or an arc"
        case (.tangent, _): return "Click a circle or an arc tangent to it"
        case (.equal, 0): return "Click a line or a circle"
        case (.equal, _): return "Click the one to make equal to it"
        case (.concentric, 0): return "Click the first circle or arc"
        case (.concentric, _): return "Click the second circle or arc"
        case (.symmetric, 0): return "Click the first point"
        case (.symmetric, 1): return "Click the second point"
        case (.symmetric, _): return "Click the line of symmetry"
        case (.midpoint, 0): return "Click a point, or the line"
        case (.midpoint, _): return picks[0].target == .point ? "Click the line" : "Click the point"
        case (.fix, _): return "Click a point, a line, a circle or an arc to hold in place"
        case (.alignedDimension, 0), (.horizontalDimension, 0), (.verticalDimension, 0):
            return "Click a line, or the first of two points"
        case (.alignedDimension, _): return "Click the second point, or a line"
        case (.horizontalDimension, _), (.verticalDimension, _): return "Click the second point"
        case (.angleDimension, 0): return "Click the first line"
        case (.angleDimension, _): return "Click the second line"
        case (.radiusDimension, _), (.diameterDimension, _): return "Click a circle or an arc"
        }
    }

    /// The clicks in the order the command takes them: the points before the object they go on.
    private func ordered(_ picks: [ConstraintPick]) -> [ConstraintPick] {
        switch self {
        case .coincident, .midpoint:
            return picks.filter { $0.target == .point } + picks.filter { $0.target != .point }
        default:
            return picks
        }
    }

    /// The command of a geometric constraint, `GC HORIZONTAL #4`.
    func command(_ picks: [ConstraintPick]) -> String {
        ([commandPrefix] + ordered(picks).map(\.reference)).joined(separator: " ")
    }

    /// The command of a dimension with its value where `label` is, `DCON ALIGNED #4 AT 50,20`. With no value
    /// it keeps the size the geometry has; the value is typed after.
    func command(_ picks: [ConstraintPick], label: SIMD2<Double>) -> String {
        command(picks) + " AT " + CADText.format(label)
    }

    /// The constraint the clicks would make, for previewing a dimension before it is placed.
    func constraint(_ picks: [ConstraintPick], label: SIMD2<Double>) -> CAD.Constraint {
        let refs = ordered(picks).map(\.id)
        let dimension = isDimension ? CAD.Constraint.Dimension(value: 0, labelPosition: label) : nil
        return CAD.Constraint(kind, refs: refs, dimension: dimension)
    }
}
