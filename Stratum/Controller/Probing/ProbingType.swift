//
//  ProbingCycle.swift
//  Stratum CNC
//
//  The vocabulary of the 3D probing dialog: what is probed (`ProbingType`: Z, or a
//  rectangular or round boss or pocket, with its corner) and the points and sides of it.
//  Pure values, no UI and no machine.
//

import Foundation

/// What the probe is looking for: Z, or a position in X and Y. The probe is never told a
/// size: it jogs out from where the tip was left until it touches.
///
/// A rectangle is found by one of its corners, one of its edges (only X or only Y) or by its
/// center (the payload, changed on the position step); a round feature is always found by its
/// center, so it has no payload.
enum ProbingType: Hashable {
    /// A height: whatever surface is under the tip (the top of the stock, or the floor of a
    /// pocket). No options.
    case z
    /// `point` is one of the four corners, one of the four edges, or `.center`.
    case rectBoss(point: ProbingPoint)
    case roundBoss
    case rectPocket(point: ProbingPoint)
    case roundPocket

    /// The XY tiles of the first step, in the order they are drawn, each with its default corner.
    static let xyTiles: [ProbingType] = [
        .rectBoss(point: .bottomLeft),
        .rectPocket(point: .bottomLeft),
        .roundBoss,
        .roundPocket,
    ]

    /// Identifies the kind of tile without its payload, so that choosing another corner does not
    /// make it a different tile (`==` compares the corner too).
    var tileID: String {
        switch self {
            case .z: "z"
            case .rectBoss: "rectBoss"
            case .roundBoss: "roundBoss"
            case .rectPocket: "rectPocket"
            case .roundPocket: "roundPocket"
        }
    }

    var title: String {
        switch self {
            case .z: "Find Z0"
            case .rectBoss: "Find rectangular boss corner"
            case .rectPocket: "Find rectangular pocket corner"
            case .roundBoss: "Find round boss center"
            case .roundPocket: "Find round pocket center"
        }
    }

    /// The title without the verb, for the progress row ("Round boss").
    var shortTitle: String {
        switch self {
            case .z: "Z"
            case .rectBoss: "Rect boss"
            case .rectPocket: "Rect pocket"
            case .roundBoss: "Round boss"
            case .roundPocket: "Round pocket"
        }
    }

    /// Touched from inside, moving out (a pocket or hole), as opposed to from
    /// outside, moving in (a boss, or the stock itself).
    var isInside: Bool {
        switch self {
            case .rectPocket, .roundPocket: true
            case .z, .rectBoss, .roundBoss: false
        }
    }

    /// A circle, always found by its center. Unlike a rectangle, its size is only right once the
    /// touches pass through the center, which is what the second pass is for.
    var isRound: Bool {
        switch self {
            case .roundBoss, .roundPocket: true
            case .z, .rectBoss, .rectPocket: false
        }
    }

    var thing: String {
        isInside ? "pocket" : "boss"
    }

    /// A rectangle: the one with a point to choose.
    var isRect: Bool {
        rectPoint != nil
    }

    /// The point chosen on a rectangle (a corner or the center). Nil for the other types.
    var rectPoint: ProbingPoint? {
        switch self {
            case .rectBoss(let point), .rectPocket(let point): point
            case .z, .roundBoss, .roundPocket: nil
        }
    }

    /// The point that becomes the origin: the chosen corner, or the center. Nil for Z.
    var point: ProbingPoint? {
        switch self {
            case .z: nil
            case .roundBoss, .roundPocket: .center
            case .rectBoss(let point), .rectPocket(let point): point
        }
    }

    /// The same type with another point. Only the rectangles take one: the others return `self`.
    func with(point: ProbingPoint) -> ProbingType {
        switch self {
            case .rectBoss: return .rectBoss(point: point)
            case .rectPocket: return .rectPocket(point: point)
            case .z, .roundBoss, .roundPocket: return self
        }
    }

    // MARK: Probes

    /// Whether `probe` can do this. Every probe finds Z; the wired probe cannot find a boss or
    /// a pocket. No `default`, so a new probe or type has to be decided here.
    func supports(_ probe: ProbeHardware) -> Bool {
        switch self {
            case .z:
                return true
            case .rectBoss, .roundBoss, .rectPocket, .roundPocket:
                switch probe {
                    case .metal, .ruby: return true
                    case .laser: return false
                }
        }
    }

    /// The probes that can do this, in the order of `ProbeHardware.allCases`.
    var supportedProbes: [ProbeHardware] {
        ProbeHardware.allCases.filter { supports($0) }
    }
}

/// The nine points of a rectangle that can be chosen on the drawing: four
/// corners, four side midpoints and the center. Seen from above, X to the
/// right, Y up.
enum ProbingPoint: String, CaseIterable, Identifiable, Codable {
    case bottomLeft
    case bottom
    case bottomRight
    case left
    case center
    case right
    case topLeft
    case top
    case topRight

    var id: String {
        rawValue
    }

    /// −1 left, 0 middle, +1 right.
    var column: Int {
        switch self {
            case .bottomLeft, .left, .topLeft: -1
            case .bottom, .center, .top: 0
            case .bottomRight, .right, .topRight: 1
        }
    }

    /// −1 bottom, 0 middle, +1 top.
    var row: Int {
        switch self {
            case .bottomLeft, .bottom, .bottomRight: -1
            case .left, .center, .right: 0
            case .topLeft, .top, .topRight: 1
        }
    }

    var title: String {
        switch self {
            case .bottomLeft: "Bottom left"
            case .bottom: "Bottom"
            case .bottomRight: "Bottom right"
            case .left: "Left"
            case .center: "Center"
            case .right: "Right"
            case .topLeft: "Top left"
            case .top: "Top"
            case .topRight: "Top right"
        }
    }

    var isCorner: Bool {
        column != 0 && row != 0
    }
    var isCenter: Bool {
        self == .center
    }
    /// The middle of a side: it finds one axis only.
    var isEdge: Bool {
        (column == 0) != (row == 0)
    }

    /// The point at `column`, `row` (each −1, 0 or +1).
    static func at(column: Int, row: Int) -> ProbingPoint {
        allCases.first { $0.column == column && $0.row == row } ?? .center
    }

    func title(inside: Bool) -> String {
        let part = inside ? "wall" : "side"
        switch self {
            case .bottomLeft: return "Bottom-left corner"
            case .bottomRight: return "Bottom-right corner"
            case .topLeft: return "Top-left corner"
            case .topRight: return "Top-right corner"
            case .left: return "Left \(part)"
            case .right: return "Right \(part)"
            case .bottom: return "Bottom \(part)"
            case .top: return "Top \(part)"
            case .center: return "Center"
        }
    }
}

/// Sides as seen from above: X to the right, Y up.
enum ProbingEdge: String, CaseIterable, Identifiable, Codable {
    case left
    case right
    case bottom
    case top

    var id: String {
        rawValue
    }

    var title: String {
        rawValue.capitalized
    }

    var axis: ProbingAxis {
        switch self {
            case .left, .right: .x
            case .bottom, .top: .y
        }
    }
}
