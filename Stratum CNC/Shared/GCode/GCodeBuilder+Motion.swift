//
//  GCodeBuilder+Motion.swift
//  Stratum CNC
//
//  The toolpath → G-code MOTION step, moved here from StratumCAM's `SCGCodeEngine`.
//
//  Motion only: G0 / G1 / G2 / G3, feeds, pass comments and the boring dwell (part of the cut).
//  Nothing that surrounds a tool — tool change, spindle, warm-up, air, clearance, header,
//  footer — is written here; `GCodeBuilder.generate` writes all of that.
//
//  Pure string building — no shared state, safe on any thread.
//

import Foundation
import CoreGraphics
import StratumCAM

extension GCodeBuilder {

    /// The motion for one operation's outputs, in order. Each output carries its own settings and
    /// starts at its `safeZ`, but doesn't retract at the end: that is written here between
    /// outputs, and by `generate` after the last one. The retract between the passes of one
    /// output is decided when the toolpath is generated (`MachineSettings.retractPolicy`).
    ///
    /// This is the text the program is built from, so anything that wants to agree with it (the
    /// time estimate shown in CAM) should use it.
    static func motion(for outputs: [SC.OutputToolpath]) -> String {
        // The engine doesn't retract when an output is done: lift to the output's safe Z before
        // the next one starts. The last one is followed by the retract `generate` writes.
        let written = outputs.compactMap { output -> (text: String, safeZ: Double)? in
            let text = motion(for: output).trimmingCharacters(in: .newlines)
            return text.isEmpty ? nil : (text, output.settings.safeZ)
        }
        var lines: [String] = []
        for (index, item) in written.enumerated() {
            lines.append(item.text)
            if index < written.count - 1 {
                lines.append("G0 Z\(MakeraGCodeHeaderWriter.format(item.safeZ))")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The motion for ONE output toolpath.
    ///
    /// Nothing is assumed about where the tool is, so the first move writes every axis (X, Y and
    /// Z); after that a word is only written when its value changes.
    static func motion(for toolpath: SC.OutputToolpath) -> String {

        var lines: [String] = []
        var modal = ModalState()

        // Boring's dwell lives on the operation itself (`dwellTime`), not on `MachineSettings.dwell`
        // the way drilling's does, since it's specific to this one bore.
        let boringDwellTime: Double? = {
            if case .boring(_, let dwellTime, _) = toolpath.operation {
                return dwellTime
            }
            return nil
        }()

        // I/J are relative to where the arc starts, i.e. the previous waypoint.
        var previousPosition: SIMD3<Double>?

        for pass in toolpath.passes {

            lines.append("(--- Pass Depth: \(pass.depthZ) ---)")

            // Boring's dwell happens at the bottom of the bore -- right after the circular
            // interpolation finishes cutting, before any shift-off-center or retract move. The
            // shift-off-center move (when `shiftRetract` is on) sits between the last cutting move
            // and the final retract, so "penultimate" isn't reliable: find the last arc instead.
            let lastArcIndex = pass.waypoints.lastIndex { isArc($0.motion) }

            for (index, wp) in pass.waypoints.enumerated() {

                if let line = formatWaypoint(wp, from: previousPosition, modal: &modal) {
                    lines.append(line)
                }
                previousPosition = wp.position

                if let boringDwellTime, boringDwellTime > 0, index == lastArcIndex {
                    lines.append("G4 P\(String(format: "%.3f", boringDwellTime)) (Boring dwell)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The first XY point the motion goes to, as written (`"X30.567 Y12.099"`), when the very first
    /// move is a rapid. The program moves there with the spindle still off, as Makera does.
    /// `nil` when the first move is a feed move or an arc.
    static func startPoint(of outputs: [SC.OutputToolpath]) -> String? {
        guard let first = outputs.lazy.flatMap(\.passes).compactMap(\.waypoints.first).first,
              case .rapid = first.motion else {
            return nil
        }
        return "X\(coordinate(first.position.x)) Y\(coordinate(first.position.y))"
    }

    // MARK: Formatting

    private static func isArc(_ motion: SC.MotionType) -> Bool {
        switch motion {
            case .arcCW, .arcCCW:  return true
            case .rapid, .linear:  return false
        }
    }

    private static func coordinate(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    /// "-0.000" is valid but noisy; normalize it to "0.000".
    private static func offset(_ value: Double) -> String {
        let text = String(format: "%.3f", value)
        return text.hasPrefix("-") && Double(text) == 0 ? String(text.dropFirst()) : text
    }

    /// The words the machine already has from the lines written before: X, Y, Z and the feed
    /// are only written when their value changes (the G word is written on every line, so a
    /// line can be read, or a job resumed from it, without looking at the ones before it).
    private struct ModalState {
        var x: String?
        var y: String?
        var z: String?
        var f: String?
    }

    /// `start` is the position the move begins from (the previous waypoint). Arc centers are
    /// absolute, and G02/G03 I/J are offsets from the arc START to the center.
    ///
    /// Returns nil when the move would write nothing new (the tool is already there).
    private static func formatWaypoint(_ wp: SC.Waypoint, from start: SIMD3<Double>?, modal: inout ModalState) -> String? {

        let x = coordinate(wp.position.x)
        let y = coordinate(wp.position.y)
        let z = coordinate(wp.position.z)
        let f = String(format: "%.1f", wp.feedRate)

        // An arc shorter than the output resolution would be written with the same X/Y as
        // its start, which a controller reads as a full circle. Write it as a line instead.
        // (A genuinely coincident start/end, closer than 1e-6, is left alone.)
        var motion = wp.motion
        if let start, isArc(motion) {
            let distance = hypot(wp.position.x - start.x, wp.position.y - start.y)
            if distance >= 1e-6, offset(start.x) == x, offset(start.y) == y {
                motion = .linear
            }
        }

        switch motion {

            case .rapid:
                let axes = changedAxes(x: x, y: y, z: z, modal: &modal)
                guard !axes.isEmpty else {
                    return nil
                }
                modal.f = nil       // the feed is written again on the next cutting move
                return (["G0"] + axes).joined(separator: " ")

            case .linear:
                let axes = changedAxes(x: x, y: y, z: z, modal: &modal)
                guard !axes.isEmpty else {
                    return nil
                }
                return (["G1"] + axes + changedFeed(f, modal: &modal)).joined(separator: " ")

            case .arcCW(let center):
                return arc("G2", to: (x, y, z), feed: f, center: center, start: start, wp: wp, modal: &modal)

            case .arcCCW(let center):
                return arc("G3", to: (x, y, z), feed: f, center: center, start: start, wp: wp, modal: &modal)
        }
    }

    /// X, Y and Z words whose value differs from what the machine has. Updates `modal`.
    private static func changedAxes(x: String, y: String, z: String, modal: inout ModalState) -> [String] {
        var words: [String] = []
        if modal.x != x {
            words.append("X\(x)")
            modal.x = x
        }
        if modal.y != y {
            words.append("Y\(y)")
            modal.y = y
        }
        if modal.z != z {
            words.append("Z\(z)")
            modal.z = z
        }
        return words
    }

    /// The F word, if the feed differs from what the machine has. Updates `modal`.
    private static func changedFeed(_ f: String, modal: inout ModalState) -> [String] {
        guard modal.f != f else {
            return []
        }
        modal.f = f
        return ["F\(f)"]
    }

    /// An arc always writes X, Y, I and J (a full circle has the same X/Y as its start, so
    /// leaving them out would be ambiguous); Z and the feed only when they change.
    private static func arc(_ code: String,
                            to end: (x: String, y: String, z: String),
                            feed: String,
                            center: CGPoint,
                            start: SIMD3<Double>?,
                            wp: SC.Waypoint,
                            modal: inout ModalState) -> String {

        let origin = start ?? wp.position
        let i = offset(Double(center.x) - Double(origin.x))
        let j = offset(Double(center.y) - Double(origin.y))

        var words = [code, "X\(end.x)", "Y\(end.y)"]
        modal.x = end.x
        modal.y = end.y
        if modal.z != end.z {
            words.append("Z\(end.z)")
            modal.z = end.z
        }
        words += ["I\(i)", "J\(j)"]
        words += changedFeed(feed, modal: &modal)

        return words.joined(separator: " ")
    }
}
