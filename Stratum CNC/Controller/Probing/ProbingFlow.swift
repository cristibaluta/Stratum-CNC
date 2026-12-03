//
//  ProbingFlow.swift
//  Stratum CNC
//
//  The state and rules of the 3D probing dialog: which step it is on, what is
//  being probed, and where the probe should be jogged to. Pure state;
//  `ProbingSheet` and its `ProbingStep1…5` views present it. Same split as `BitChangeFlow` / `BitChangeSheet`.
//
//  Nothing here knows a size. The person jogs the tip to a spot (the dot) and
//  the cycle reaches out from there until it touches, using only the probing
//  settings (search distance, dot distance, side depth).
//
//  Seen from above: X to the right, Y up.
//

import Foundation

struct ProbingFlow: Equatable {

    enum Step: Int, CaseIterable, Equatable {
        case what
        case tool
        case position
        case probe
        case result

        var title: String {
            switch self {
                case .what: "What"
                case .tool: "Probe"
                case .position: "Position"
                case .probe: "Run"
                case .result: "Result"
            }
        }
    }

    private(set) var step: Step = .what

    /// What is probed: Z, or a boss or pocket with its corner.
    private(set) var type: ProbingType = .rectBoss(point: .bottomLeft)

    // MARK: What is being probed

    /// True when XY is probed from inside, moving out (a pocket).
    var isInside: Bool {
        type.isInside
    }

    /// True when XY finds the middle of the feature: a round one, or a rectangle with its
    /// center chosen. The middle of two opposite touches is the center whatever the shape.
    var isCenter: Bool {
        type.point == .center
    }

    /// Whether the drawing offers the corners and the center to choose from.
    var choosesPoint: Bool {
        type.isRect
    }

    // MARK: Choosing

    /// Picks a tile of the first step. A point already chosen is kept when the new type has one.
    mutating func choose(_ newType: ProbingType) {
        if let point = type.rectPoint {
            type = newType.with(point: point)
        } else {
            type = newType
        }
    }

    /// Whether `tile` is the kind of type currently picked, whatever its corner.
    func isChosen(_ tile: ProbingType) -> Bool {
        type.tileID == tile.tileID
    }

    /// Picks another corner, or the center, on the position step. Ignored by the types without one.
    mutating func select(point: ProbingPoint) {
        type = type.with(point: point)
    }

    // MARK: Sides

    /// The sides the chosen point needs touched, in the order they are
    /// probed. An edge is one side, a corner two, the center four.
    var sides: [ProbingEdge] {
        guard let chosen = type.point else {
            return []
        }
        if chosen.isCenter {
            return [.left, .right, .bottom, .top]
        }
        var result: [ProbingEdge] = []
        if chosen.column < 0 {
            result.append(.left)
        }
        if chosen.column > 0 {
            result.append(.right)
        }
        if chosen.row < 0 {
            result.append(.bottom)
        }
        if chosen.row > 0 {
            result.append(.top)
        }
        return result
    }

    /// The way the probe moves to touch `side`, and the axis it moves on.
    /// From outside the probe moves toward the boss (+ to reach the left or
    /// bottom side); from inside it moves out toward the wall (the opposite).
    func probeDirection(for side: ProbingEdge) -> (axis: ProbingAxis, direction: Int) {
        let towardPositive = side == .left || side == .bottom
        return (side.axis, (!isInside) == towardPositive ? 1 : -1)
    }

    /// XY first touches the top (or the pocket floor) to know the height: the
    /// sides are touched at a depth below it.
    var probesZFirst: Bool {
        type != .z
    }

    /// Whether Z0 is written during the cycle. The Z mode always sets it. In
    /// XY it is set on the top that was touched, but not on a pocket floor.
    func setsZ(settings: ProbingSettings) -> Bool {
        if type == .z {
            return true
        }
        return settings.setsZ && !isInside
    }

    // MARK: Moving through the steps

    var canAdvance: Bool {
        switch step {
            case .what, .tool, .position, .probe: true
            case .result: false
        }
    }

    mutating func advance() {
        guard canAdvance, let next = Step(rawValue: step.rawValue + 1) else {
            return
        }
        step = next
    }

    mutating func goBack() {
        guard let previous = Step(rawValue: step.rawValue - 1) else {
            return
        }
        step = previous
    }

    // MARK: Where to jog

    /// What the person has to do on the position step.
    func instructions(settings: ProbingSettings) -> [String] {
        var steps = ["Put the \(settings.probe.title) (T\(settings.probeTool)) in the spindle and check that it triggers when you touch the tip."]
        if settings.probe == .laser {
            steps.append("The laser dot shows where the tip is over the workpiece. It only helps you aim: the probe measures by touching.")
        }
        let inset = Self.mm(settings.startInset)
        let reach = Self.mm(settings.searchDistance)

        let title = type.point?.title(inside: isInside).lowercased() ?? ""

        switch type {
            case .z:
                steps.append("Jog the tip above the surface you want as Z0: the top of the stock, or the floor of a pocket.")
                steps.append("The probe moves straight down until it touches, up to \(reach) mm. Z0 is set there.")
                return steps

            case .rectBoss, .roundBoss:
                if isCenter {
                    steps.append("Jog the tip above the boss, as close to the middle as you can by eye. Keep it above the boss.")
                } else if type.point?.isEdge == true {
                    steps.append("Jog the tip above the boss, \(inset) mm from its \(title), anywhere along it. Keep it above the boss.")
                } else {
                    steps.append("Jog the tip above the boss, over its \(title), \(inset) mm from both sides. Keep it above the boss.")
                }
            case .rectPocket, .roundPocket:
                if isCenter {
                    steps.append("Jog the tip above the pocket, as close to the middle as you can by eye. Keep it above the stock so it can drop in.")
                } else if type.point?.isEdge == true {
                    steps.append("Jog the tip above the pocket, \(inset) mm from its \(title), anywhere along it. Keep it above the stock so it can drop in.")
                } else {
                    steps.append("Jog the tip above the pocket, over its \(title), \(inset) mm from both walls. Keep it above the stock so it can drop in.")
                }
        }

        // Everything below is for the XY types.
        if isCenter {
            steps.append("Being off-center is fine: the cycle finds the middle. It reaches up to \(reach) mm from the dot on each side, so it handles features up to about \(type.isRound ? "Ø" : "")\(Self.mm(settings.searchDistance * 2)) mm\(type.isRound ? "" : " across"). For something bigger, raise the search distance in Settings.")
        } else if type.point?.isEdge == true {
            steps.append("Stay within about 2 mm of that distance from the \(isInside ? "wall" : "side"). How far along it you are does not matter, and the height does not need to be exact.")
        } else {
            steps.append("Stay within about 2 mm of the dot in X and Y. The height does not need to be exact.")
        }

        if isInside {
            steps.append("The floor is touched first, only to know the height (it must be within \(reach) mm below the tip). The walls are then touched \(Self.mm(wallHeight(settings: settings))) mm above it.")
        } else {
            let depth = Self.mm(settings.edgeDepth)
            let outside = Self.mm(settings.outsideClearance)
            steps.append("The top is touched first. The sides are then touched \(depth) mm below it, starting \(outside) mm outside the edge.")
        }
        return steps
    }

    /// How far above the pocket's floor its walls are touched.
    func wallHeight(settings: ProbingSettings) -> Double {
        settings.edgeDepth
    }

    /// 10 → "10", 1.5 → "1.5".
    static func mm(_ value: Double) -> String {
        String(format: "%g", value)
    }

    // MARK: Text

    /// Where the work origin ends up, for the summary line.
    var originDescription: String {
        guard let point = type.point else {
            return "Sets Z0 on the surface under the tip."
        }
        let thing = type.thing
        let zText = isInside ? "" : ", and Z0 on its top"
        if isCenter {
            return "Sets X0 Y0 at the center of the \(thing)\(zText)."
        }
        // An edge finds one axis: the other keeps its origin.
        let axes = point.isEdge ? (point.column != 0 ? "X0" : "Y0") : "X0 Y0"
        return "Sets \(axes) at the \(point.title(inside: isInside).lowercased()) of the \(thing)\(zText)."
    }

    /// One or two sentences on what will happen, shown on the first step.
    var summary: String {
        if type == .z {
            return "The probe moves down until it touches and sets Z0 there. It works on the top of the stock and on the floor of a pocket."
        }
        var text = originDescription
        if isInside {
            text += " The floor is touched first to know the height; Z0 is left alone."
        } else {
            text += " The top is touched first, because the sides are touched below it."
        }
        return text
    }
}
