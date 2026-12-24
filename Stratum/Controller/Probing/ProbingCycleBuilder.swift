//
//  ProbingCycleBuilder.swift
//  Stratum CNC
//
//  Turns "what to probe" + the settings + the stock into the list of steps a
//  cycle runs. Pure: no machine, no UI, so every sign and distance is tested.
//
//  Nothing here knows a size. Every distance comes from the settings or from
//  positions the machine just reported:
//    Z: touch down on whatever is under the tip.
//    boss (outside): touch the top, then each side from outside, lowering
//      beside the boss first.
//    pocket (inside): touch the floor to know the height, rise a little, then
//      touch each wall from inside, moving out; finally go back up to the
//      height the cycle started at.
//  An edge uses the dot's distance from its one side, a corner from its two sides. A center reaches out
//  by the search distance in each direction and returns to the dot using the
//  start position the machine reported.
//
//  The cycle starts with the probe tip above the dot and moves RELATIVE (G91)
//  from there, so it does not depend on the work offset. Positions that matter
//  are read back in machine coordinates and the origin is written afterwards
//  from them.
//

import Foundation

struct ProbingCycleBuilder {

    let flow: ProbingFlow
    let settings: ProbingSettings
    /// The command that makes the current Z read zero
    /// (`SL.Session.zeroCommand(z: true)`).
    let zeroZCommand: String

    /// Probe toward the stock; an error if nothing is touched.
    static let probe = "G38.2"
    /// Probe, but no error if nothing is touched. Used to lower beside the
    /// stock, where touching something is the failure.
    static let probeQuiet = "G38.3"

    // MARK: Problems

    /// Reasons the cycle can't run with this choice and these settings.
    static func problems(flow: ProbingFlow, settings: ProbingSettings) -> [String] {
        var result = settings.problems
        if !flow.type.supports(settings.probe) {
            result.append("The \(settings.probe.title) can only find Z. Choose another probe.")
        }
        guard flow.type != .z else {
            return result
        }

        if settings.edgeDepth <= 0 {
            result.append("The side depth must be above 0.")
        }
        if flow.isInside, !flow.isCenter, settings.startInset <= settings.ballRadius + 0.5 {
            result.append("The dot is too close to the walls for the probe tip. Raise the dot distance in Settings.")
        }
        return result
    }

    // MARK: Build

    func build() -> [ProbingStepPlan] {
        var steps = [prepare]

        switch flow.type {
            case .z:
                steps += topSteps(title: "Touch the surface")

            case .rectBoss, .roundBoss:
                steps += topSteps(title: "Touch the top")
                steps += flow.isCenter ? centerSteps() : stockSideSteps(pass: 0, origin: nil)

            case .rectPocket, .roundPocket:
                steps += floorSteps()
                steps += flow.isCenter ? centerSteps() : pocketWallSteps(pass: 0, origin: nil)
                steps.append(leavePocket)
        }

        steps.append(finish)
        return steps
    }

    // MARK: How the result is set

    struct ResultNote: Identifiable, Equatable {
        let text: String
        /// The G-code involved, if any.
        var code: String?
        var id: String {
            text
        }
    }

    /// How the touches become the result, in words, for the run step: what the cycle writes
    /// itself, and what the result step writes when Apply is pressed.
    var resultNotes: [ResultNote] {
        var notes: [ResultNote] = []

        if flow.setsZ(settings: settings) {
            notes.append(ResultNote(text: "Z0 is written during the cycle, at the touch on \(flow.type == .z ? "the surface" : "the top of the boss"):",
                                    code: zeroLine))
        } else if flow.type == .z {
            notes.append(ResultNote(text: "Z is only measured here; Z0 is not changed."))
        }

        guard flow.type != .z else {
            return notes
        }

        if flow.isCenter {
            notes.append(ResultNote(text: "The center is the midpoint of opposite touches. The tip radius is in both, so it cancels out."))
        } else {
            notes.append(ResultNote(text: "Each edge is its touch moved by the tip radius (\(n(radius)) mm) toward the surface: surface = contact + direction × radius."))
        }
        notes.append(ResultNote(text: "X and Y are not written during the cycle. The result step shows them, and Apply writes them (machine coordinates) with:",
                                code: "G10 L2 P\(settings.workCoordinateSystem) X… Y…"))
        return notes
    }

    // MARK: Numbers

    private var radius: Double {
        settings.ballRadius
    }

    /// 10 → "10", 1.5 → "1.5", −0.0004 → "0".
    static func number(_ value: Double) -> String {
        value.trimmedString()
    }

    private func n(_ value: Double) -> String {
        Self.number(value)
    }

    /// How far the dot is from each side it touches: the dot distance for a
    /// corner, the search distance (how far it reaches) for a center.
    private var sideDistance: Double {
        flow.isCenter ? settings.searchDistance : settings.startInset
    }

    private func sideName(_ side: ProbingEdge) -> String {
        "\(side.rawValue) \(flow.isInside ? "wall" : "side")"
    }

    /// Where a pass of a center began: the tip's start, or the center the
    /// pass before found.
    private static func originKey(pass: Int) -> String {
        pass == 0 ? ProbingKey.start : "center-\(pass)"
    }

    /// Back to where a pass began, in machine coordinates (X and Y only).
    private func returnToOrigin(_ key: String, _ contacts: ProbingContacts) -> [String] {
        guard let origin = contacts[key] else {
            return ["; back to where the pass began"]
        }
        return ["G90", "G53 G0 X\(n(origin.x)) Y\(n(origin.y))", "G91"]
    }

    // MARK: Start and end

    private var prepare: ProbingStepPlan {
        ProbingStepPlan("Prepare",
                      detail: "Millimeters, clear any G92 shift, select \(settings.workCoordinateSystemName), spindle off, relative moves. The position now is kept as the start.",
                      measure: ProbingKey.start,
                      fixed: ["G21", "G92.1", settings.workCoordinateSystemName, "M5", "G91"])
    }

    private var finish: ProbingStepPlan {
        var lines = ["G90"]
        if settings.usesParkPosition {
            lines.append("G53 G0 X\(n(settings.parkX)) Y\(n(settings.parkY))")
        }
        return ProbingStepPlan(settings.usesParkPosition ? "Finish and park" : "Finish",
                             detail: settings.usesParkPosition
                                 ? "Back to absolute moves, then park at X\(n(settings.parkX)) Y\(n(settings.parkY)) (machine)."
                                 : "Back to absolute moves.",
                             fixed: lines)
    }

    // MARK: Touching

    /// Fast touch, back off, slow touch (or one touch if two-pass is off).
    /// Ends at the contact point.
    private func touchLines(_ axis: String, _ direction: Int, distance: Double) -> [String] {
        let sign = Double(direction)
        var lines = ["\(Self.probe) \(axis)\(n(sign * distance)) F\(n(settings.searchFeed))"]
        if settings.usesTwoPass {
            lines.append("G0 \(axis)\(n(-sign * settings.retractDistance))")
            lines.append("\(Self.probe) \(axis)\(n(sign * (settings.retractDistance + 1))) F\(n(settings.measureFeed))")
        }
        return lines
    }

    /// How a touch is made, in words: "Fast touch at F100 (up to 10 mm), back off 1.5 mm, slow touch at F15."
    private func touchDescription(distance: Double) -> String {
        let reach = "up to \(n(distance)) mm"
        guard settings.usesTwoPass else {
            return "One touch at F\(n(settings.searchFeed)) (\(reach))."
        }
        return "Fast touch at F\(n(settings.searchFeed)) (\(reach)), back off \(n(settings.retractDistance)) mm, slow touch at F\(n(settings.measureFeed))."
    }

    // MARK: Z

    /// Touch down on whatever is under the tip.
    private func topSteps(title: String) -> [ProbingStepPlan] {
        var lines = touchLines("Z", -1, distance: settings.searchDistance)
        if flow.setsZ(settings: settings) {
            lines.append(zeroLine)
        }
        lines.append("G0 Z\(n(settings.safeZ))")

        let zeroing = flow.setsZ(settings: settings)
            ? " Z0 is set where it touched\(settings.zOffset == 0 ? "" : ", \(n(settings.zOffset)) mm offset")."
            : " Z0 is not changed."
        return [ProbingStepPlan(title,
                              detail: "Probe down. \(touchDescription(distance: settings.searchDistance))\(zeroing) Then raise to Z\(n(settings.safeZ)).",
                              measure: ProbingKey.zTop,
                              recovery: raiseLines,
                              check: Self.movedBeforeTouching,
                              fixed: lines)]
    }

    /// The line that makes the touched surface Z0.
    private var zeroLine: String {
        settings.zOffset == 0
            ? zeroZCommand
            : "G10 L20 P\(settings.workCoordinateSystem) Z\(n(settings.zOffset))"
    }

    /// A probe that did not move before it "touched" is already triggered.
    private static func movedBeforeTouching(_ contacts: ProbingContacts) -> String? {
        guard let start = contacts[ProbingKey.start], let top = contacts[ProbingKey.zTop] else {
            return nil
        }
        if start.z - top.z < 0.05 {
            return "The probe did not move before it touched. It may already be triggered: check the probe and its cable or battery."
        }
        return nil
    }

    // MARK: Pocket floor

    /// How far above the floor the walls are touched.
    private var wallHeight: Double {
        flow.wallHeight(settings: settings)
    }

    /// Touch the floor of a pocket, only to know the height the walls are
    /// touched at (the probe stays just above the floor).
    private func floorSteps() -> [ProbingStepPlan] {
        // The tip starts above the stock, so the floor is further than a plain touch.
        var lines = touchLines("Z", -1, distance: settings.searchDistance + settings.safeZ)
        lines.append("G0 Z\(n(wallHeight))")
        return [ProbingStepPlan("Touch the floor of the pocket",
                              detail: "Probe down from above the stock. \(touchDescription(distance: settings.searchDistance + settings.safeZ)) Then up to \(n(wallHeight)) mm above the floor, where the walls are touched.",
                              measure: ProbingKey.zTop,
                              recovery: raiseLines,
                              check: Self.movedBeforeTouching,
                              fixed: lines)]
    }

    /// Back up to the height the cycle started at, which is above the stock.
    private var leavePocket: ProbingStepPlan {
        ProbingStepPlan("Raise out of the pocket",
                      detail: "Up to the Z the cycle started at, above the stock (machine coordinates).") { contacts in
            guard let start = contacts[ProbingKey.start] else {
                return ["; raise to the height the cycle started at"]
            }
            return ["G90", "G53 G0 Z\(n(start.z))", "G91"]
        }
    }

    /// Straight up by the safe height, to get away from the stock.
    private var raiseLines: [String] {
        ["G91", "G0 Z\(n(settings.safeZ))", "G90"]
    }

    // MARK: Sides

    /// Move outside a side, lower beside the boss, touch it, come back.
    /// `distance` is how far the dot is from that side. A corner comes back
    /// by that distance; a center (`origin` set) comes back to where its pass
    /// began, because the distance is only a reach.
    private func sideSteps(axis: ProbingAxis,
                           direction: Int,
                           distance: Double,
                           depth: Double,
                           pass: Int,
                           name: String,
                           origin: String?) -> [ProbingStepPlan] {
        let letter = axis.letter
        let sign = Double(direction)
        let outside = -sign * (distance + settings.outsideClearance)
        let loweredKey = ProbingKey.lowered(axis, direction, pass: pass)
        let travel = max(settings.searchDistance, distance + settings.outsideClearance)

        return [
            ProbingStepPlan("Move outside the \(name) and lower",
                          detail: "Move \(n(distance + settings.outsideClearance)) mm \(axis.letter)\(sign < 0 ? "+" : "−") away from the \(name) (\(n(distance)) mm to the \(flow.isCenter ? "reach" : "dot") plus \(n(settings.outsideClearance)) mm clearance). Then lower \(n(settings.safeZ + depth)) mm, to \(n(depth)) mm below the top, stopping if something is touched.",
                          measure: loweredKey,
                          recovery: raiseLines,
                          check: loweredCheck(key: loweredKey, depth: depth),
                          fixed: ["G0 \(letter)\(n(outside))", lowerLine(depth: depth)]),

            ProbingStepPlan("Touch the \(name)",
                          detail: "Move \(letter)\(sign > 0 ? "+" : "−") toward the boss. \(touchDescription(distance: travel))",
                          measure: ProbingKey.side(axis, direction, pass: pass),
                          recovery: raiseLines,
                          fixed: touchLines(letter, direction, distance: travel)),

            ProbingStepPlan("Back above the boss",
                          detail: "Raise \(n(depth + settings.safeZ)) mm, then " + (origin == nil
                              ? "move back \(n(distance + radius)) mm toward the dot (the distance plus the tip radius)."
                              : "go back to where this pass began.")) { contacts in
                var lines = ["G0 Z\(n(depth + settings.safeZ))"]
                if let origin {
                    lines += returnToOrigin(origin, contacts)
                } else {
                    lines.append("G0 \(letter)\(n(sign * (distance + radius)))")
                }
                return lines
            },
        ]
    }

    /// Lowers from the safe height to `depth` below the top without an error
    /// if nothing is touched. Touching something is what the check looks for.
    private func lowerLine(depth: Double) -> String {
        "\(Self.probeQuiet) Z\(n(-(settings.safeZ + depth))) F\(n(settings.searchFeed))"
    }

    private func loweredCheck(key: String, depth: Double) -> (ProbingContacts) -> String? {
        { contacts in
            guard let top = contacts[ProbingKey.zTop], let lowered = contacts[key] else {
                return nil
            }
            // It should have gone all the way down. Stopping higher means it
            // touched something on the way.
            if lowered.z > top.z - depth + 0.3 {
                return "The probe touched something while lowering beside the boss. The start position may have been off the boss, or the boss is wider than the search distance: raise Z, jog above the dot and try again."
            }
            return nil
        }
    }

    /// The chosen sides of the boss, one after another, each from outside.
    private func stockSideSteps(pass: Int, origin: String?) -> [ProbingStepPlan] {
        flow.sides.flatMap { side -> [ProbingStepPlan] in
            let (axis, direction) = flow.probeDirection(for: side)
            return sideSteps(axis: axis, direction: direction, distance: sideDistance,
                             depth: settings.edgeDepth, pass: pass,
                             name: sideName(side), origin: origin)
        }
    }

    /// The chosen walls of a pocket, one after another, each from inside: touch
    /// the wall, then come back to where the probe started.
    private func pocketWallSteps(pass: Int, origin: String?) -> [ProbingStepPlan] {
        let travel = max(settings.searchDistance, sideDistance + settings.outsideClearance)
        return flow.sides.flatMap { side -> [ProbingStepPlan] in
            let (axis, direction) = flow.probeDirection(for: side)
            let sign = Double(direction)
            return [
                ProbingStepPlan("Touch the \(sideName(side))",
                              detail: "Move \(axis.letter)\(sign > 0 ? "+" : "−") toward the wall. \(touchDescription(distance: travel))",
                              measure: ProbingKey.side(axis, direction, pass: pass),
                              recovery: raiseLines,
                              fixed: touchLines(axis.letter, direction, distance: travel)),
                ProbingStepPlan("Back to the start",
                              detail: origin == nil
                                  ? "Move back \(n(sideDistance - radius)) mm toward the dot (the distance minus the tip radius)."
                                  : "Go back to where this pass began.") { contacts in
                    if let origin {
                        return returnToOrigin(origin, contacts)
                    }
                    return ["G0 \(axis.letter)\(n(-sign * (sideDistance - radius)))"]
                },
            ]
        }
    }

    // MARK: Centers

    /// A move, in machine coordinates, to the middle of the contacts of `pass`.
    /// With `key`, the position it ends at is kept as the start of a next pass.
    private func moveToCenterStep(pass: Int, title: String, key: String? = nil) -> ProbingStepPlan {
        ProbingStepPlan(title,
                      detail: "Absolute move, in machine coordinates, to the midpoint of the four touches: X halfway between the left and right, Y halfway between the bottom and top.",
                      measure: key) { contacts in
            guard let left = contacts[ProbingKey.side(.x, 1, pass: pass)],
                  let right = contacts[ProbingKey.side(.x, -1, pass: pass)],
                  let bottom = contacts[ProbingKey.side(.y, 1, pass: pass)],
                  let top = contacts[ProbingKey.side(.y, -1, pass: pass)]
            else {
                return ["; move to the middle of the four touches"]
            }
            return ["G90",
                    "G53 G0 X\(n((left.x + right.x) / 2)) Y\(n((bottom.y + top.y) / 2))",
                    "G91"]
        }
    }

    /// Four sides, then the middle. The middle of two opposite touches is the
    /// center whatever the shape, so this finds a round boss as well as a
    /// rectangular one. A rectangle needs one pass: its opposite walls are
    /// parallel, so its center and size are right wherever the dot was. A round
    /// feature gets a second pass from the center found, which makes its size
    /// accurate too.
    private func centerSteps() -> [ProbingStepPlan] {
        let passes = settings.refinesCircle && flow.type.isRound ? 2 : 1
        var steps: [ProbingStepPlan] = []

        for pass in 0..<passes {
            if pass > 0 {
                steps.append(moveToCenterStep(pass: pass - 1,
                                              title: "Move to the center found so far",
                                              key: Self.originKey(pass: pass)))
            }
            let origin = Self.originKey(pass: pass)
            steps += flow.isInside
                ? pocketWallSteps(pass: pass, origin: origin)
                : stockSideSteps(pass: pass, origin: origin)
        }
        steps.append(moveToCenterStep(pass: passes - 1, title: "Move to the center"))
        return steps
    }
}
