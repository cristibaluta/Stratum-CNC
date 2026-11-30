//
//  GCodeSectionFraming.swift
//  Stratum CNC
//
//  Program-level G-code (clearance, spindle, air, tool change, end of program) belongs to
//  `MakeraGCodeHeaderWriter`, not to the engine. The engine should only write motion:
//  G0 / G1 / G2 / G3, feeds and comments.
//
//  Until the engine stops writing its own wrapper, `EngineOutputSplitter` takes it out of the
//  engine's text (and keeps what it needs from it: the spindle speed and the first XY point).
//  Once the engine is clean, the splitter finds nothing to remove and passes the text through.
//
//  Pure string work — no shared state, safe on any thread.
//

import Foundation

/// Heights and defaults used by the program-level G-code, mirroring what Makera Studio writes.
struct ProgramFraming: Sendable {
    /// Retract height used at the end of every toolpath, before a tool change and at the end of
    /// the program (Makera: `G0 Z15`).
    var clearanceZ: Double = 15
    /// Height the tool comes down to before the toolpath's own moves take over (Makera: `G0 Z3`).
    var approachZ: Double = 3
    /// Used only when no spindle speed can be found anywhere. The program says so in a comment.
    var fallbackSpindleSpeed: Double = 12000
}

/// One toolpath's engine text, taken apart.
struct SplitEngineOutput: Sendable {
    /// The motion, with the engine's spindle / air / dwell / "safe Z" lines removed.
    let body: String
    /// From the engine's `M03 S…` line, if it wrote one.
    let spindleSpeed: Double?
    /// The first rapid that has both X and Y, as written by the engine (`"X30.567 Y12.099"`).
    /// The program moves there before the spindle starts, as Makera does. `nil` when the
    /// engine's first XY move is not a rapid with both axes.
    let startPoint: String?
}

enum EngineOutputSplitter {

    /// G4 dwell, M3 / M4 / M5 spindle, M7 / M8 / M9 air and coolant. `M6` (tool change) and
    /// `M30` / `M02` (program end) are deliberately not matched.
    private static let wrapperCode = try! NSRegularExpression(
        pattern: #"^\s*(?:G0?4|M0?[345789])(?![0-9.])"#, options: [.caseInsensitive])

    private static let spindleOn = try! NSRegularExpression(
        pattern: #"^\s*M0?[34](?![0-9.])"#, options: [.caseInsensitive])

    private static let spindleWord = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z])S(\d+(?:\.\d+)?)"#, options: [.caseInsensitive])

    private static let motionWord = try! NSRegularExpression(
        pattern: #"^\s*G0?([0-3])(?![0-9.])"#, options: [.caseInsensitive])

    private static let axisWord = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z])([XY])(-?\d+(?:\.\d+)?)"#, options: [.caseInsensitive])

    static func split(_ engineOutput: String) -> SplitEngineOutput {

        var kept: [String] = []
        var spindleSpeed: Double?

        for rawLine in engineOutput.components(separatedBy: .newlines) {
            // The engine's own "go to safe Z" line. The program does its own approach.
            if rawLine.localizedCaseInsensitiveContains("(Move to Safe Z)") {
                continue
            }
            if matches(wrapperCode, rawLine) {
                if spindleSpeed == nil, matches(spindleOn, rawLine) {
                    spindleSpeed = firstNumber(of: spindleWord, in: rawLine)
                }
                continue
            }
            kept.append(rawLine)
        }

        let body = kept.joined(separator: "\n").trimmingCharacters(in: .newlines)
        return SplitEngineOutput(body: body, spindleSpeed: spindleSpeed, startPoint: startPoint(in: kept))
    }

    // MARK: First XY point

    /// Walks the motion until the first line that moves X or Y. Only a rapid (G0) that has both
    /// axes qualifies; a feed move, an arc or a half-specified move means "unknown".
    private static func startPoint(in lines: [String]) -> String? {

        for line in lines {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix(";") || text.hasPrefix("(") {
                continue
            }
            guard let code = firstNumber(of: motionWord, in: text) else {
                continue // F word, modal leftovers…
            }
            let axes = axisValues(in: text)
            if axes.x == nil && axes.y == nil {
                if code == 0 {
                    continue // a Z-only rapid before the XY move
                }
                return nil // feed or arc without XY: the position isn't a plain rapid
            }
            guard code == 0, let x = axes.x, let y = axes.y else {
                return nil
            }
            return "X\(x) Y\(y)"
        }
        return nil
    }

    /// X and Y exactly as written, so no number gets reformatted.
    private static func axisValues(in text: String) -> (x: String?, y: String?) {
        var x: String?
        var y: String?
        let range = NSRange(text.startIndex..., in: text)
        for match in axisWord.matches(in: text, range: range) {
            guard let letterRange = Range(match.range(at: 1), in: text),
                  let valueRange = Range(match.range(at: 2), in: text) else {
                continue
            }
            if text[letterRange].uppercased() == "X" {
                x = x ?? String(text[valueRange])
            } else {
                y = y ?? String(text[valueRange])
            }
        }
        return (x, y)
    }

    // MARK: Regex helpers

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The number in the first capture group of the first match.
    private static func firstNumber(of regex: NSRegularExpression, in text: String) -> Double? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Double(text[range])
    }
}
