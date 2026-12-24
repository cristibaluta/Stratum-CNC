//
//  ToolChangeContext.swift
//  Stratum CNC
//
//  What the tool-change window shows: what is in the spindle now and what the machine
//  asks to be put there. Pure rules, no views; `ToolChangeView` draws it.
//

import Foundation

/// What sits in the spindle at one end of a tool change.
enum ToolChangeSlot: Equatable {
    /// Nothing in the spindle: before the program's first tool change, or an explicit T-1.
    case empty
    /// The probe kept in the tool changer (T0 on the Carvera).
    case probe(number: Int)
    /// A numbered tool; `tool` is what was assigned to that number, nil while unassigned.
    case tool(number: Int, tool: Tool?)
}

struct ToolChangeContext: Equatable {

    /// What is in the spindle now. Nil when it can't be told, for a change that doesn't
    /// come from the loaded program (typed in the console, say).
    let outgoing: ToolChangeSlot?
    /// What the machine asks for.
    let incoming: ToolChangeSlot

    init(outgoing: ToolChangeSlot?, incoming: ToolChangeSlot) {
        self.outgoing = outgoing
        self.incoming = incoming
    }

    /// Works the change out from the alert's text and the loaded program.
    ///
    /// The alert says which tool is wanted. The program says where that change happens and
    /// what was in the spindle before it: the change that precedes it, and nothing at all for
    /// the program's first change, which is where it asks for a probe with no tool loaded.
    ///
    /// - Parameters:
    ///   - message: the alert's text; the tool number is read from it ("T2", "tool 2").
    ///   - line: the program line the job is at, in the loaded program.
    ///   - toolChanges: the loaded program's `T<n> M6` lines.
    ///   - assignments: the tool chosen for each tool number (`GCodeStore.toolAssignments`).
    ///   - probeTool: the tool number of the probe in the changer.
    /// - Returns: nil when neither the alert nor the program say which tool is wanted.
    init?(message: String,
          line: Int,
          toolChanges: [GCodeToolpathAnalyzer.ToolChange],
          assignments: [Int: Tool],
          probeTool: Int) {
        let requested = Self.toolNumber(in: message)

        // The change the job is at: the closest one to `line` that asks for the requested tool.
        // The machine may report a line a little before or after the M6 itself.
        let candidates = toolChanges.enumerated().filter { entry in
            requested == nil || entry.element.tool == requested
        }
        let match = candidates.min { first, second in
            abs(first.element.line - line) < abs(second.element.line - line)
        }

        guard let wanted = requested ?? match?.element.tool else {
            return nil
        }
        let incoming = Self.slot(for: wanted, assignments: assignments, probeTool: probeTool)

        guard let match else {
            self.init(outgoing: nil, incoming: incoming)
            return
        }
        if match.offset == 0 {
            self.init(outgoing: .empty, incoming: incoming)
        } else {
            let previous = toolChanges[match.offset - 1].tool
            self.init(outgoing: Self.slot(for: previous, assignments: assignments, probeTool: probeTool),
                      incoming: incoming)
        }
    }

    // MARK: Helpers

    static func slot(for number: Int,
                     assignments: [Int: Tool],
                     probeTool: Int) -> ToolChangeSlot {
        if number == probeTool {
            return .probe(number: number)
        }
        if number < 0 {
            return .empty
        }
        return .tool(number: number, tool: assignments[number])
    }

    private static let toolRegex = try! NSRegularExpression(pattern: #"(?i)(?<![A-Za-z])(?:T|tool\s*#?)\s*(-?[0-9]+)"#)

    /// The tool number in the alert's text: "T2", "t-1", "tool 3".
    static func toolNumber(in message: String) -> Int? {
        let range = NSRange(message.startIndex..., in: message)
        guard let match = toolRegex.firstMatch(in: message, range: range),
              let numberRange = Range(match.range(at: 1), in: message) else {
            return nil
        }
        return Int(message[numberRange])
    }
}
