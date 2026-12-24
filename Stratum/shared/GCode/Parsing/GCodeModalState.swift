//
//  GCodeModalState.swift
//  Stratum CNC
//
//  What the machine's modal state would be just before a given line of a
//  G-code program, found by reading the program from the top. Resuming in the
//  middle of a program means replaying this state first (units, plane, work
//  offset, tool, spindle, feed, position); otherwise the machine would run the
//  remaining lines with whatever state it happens to have.
//

import Foundation

struct GCodeModalState: Equatable, Sendable {

    enum Units: Equatable, Sendable {
        case millimeters
        case inches

        var scaleToMillimeters: Double {
            self == .inches ? 25.4 : 1
        }
    }

    enum Spindle: Equatable, Sendable {
        case off
        case clockwise
        case counterClockwise
    }

    var units: Units = .millimeters
    /// G90 (true) / G91 (false).
    var absolute = true
    /// 17 (XY), 18 (XZ) or 19 (YZ).
    var plane = 17
    /// 54...59 once the program has selected a work coordinate system.
    var workspace: Int?
    /// Modal motion: 0, 1, 2 or 3. Nil before the first one, and after a
    /// canned cycle (G81...G89), which this does not replay.
    var motion: Int?
    /// Last F word, in the program's own units per minute.
    var feed: Double?
    var spindle: Spindle = .off
    /// Last S word. Kept while the spindle is off, as the machine does.
    var spindleSpeed: Double?
    /// M7 / M8 airflow or coolant is on.
    var airflow = false
    /// Tool selected by the last `M6`.
    var tool: Int?

    /// Work position in millimeters. Nil on an axis that is not known yet,
    /// e.g. before the first absolute move, or after `G28`.
    var x: Double?
    var y: Double?
    var z: Double?

    /// Things the program does that this scan cannot follow exactly.
    var warnings: [String] = []

    var hasKnownPosition: Bool {
        x != nil && y != nil && z != nil
    }
}

extension GCodeModalState {

    /// The modal state just before `line` (1-based) runs: everything the
    /// program did on lines 1..<line. Also returns the program's highest Z.
    static func scan(lines: [String], beforeLine line: Int) -> (state: GCodeModalState, maxZ: Double?) {
        var scanner = GCodeModalScanner()
        var snapshot: GCodeModalState?
        let target = max(1, line)

        for (index, text) in lines.enumerated() {
            if index + 1 == target {
                snapshot = scanner.state
            }
            scanner.apply(text)
        }
        return (snapshot ?? scanner.state, scanner.maxZ)
    }
}
