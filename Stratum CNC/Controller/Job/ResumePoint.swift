//
//  ResumePoint.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 29.11.2026.
//

import Foundation

struct ResumePoint: Equatable {

    enum Reason: Equatable {
        /// The requested line already is a clean start.
        case exact
        /// Moved back to the last line where the tool was above the work: the
        /// start of the pass that contains the requested line.
        case retractedBeforePass
        /// Moved back to the start of the enclosing toolpath.
        case toolpathStart
        /// Nothing clean before the requested line; it is used as given.
        case none
        /// Moved back along the cut by the given distance (mm), but not past
        /// the start of the pass.
        case backedUp(millimeters: Double)
        /// The exact line the person asked for, used as given.
        case chosen
    }

    var requestedLine: Int
    var line: Int
    var reason: Reason

    var isSnapped: Bool {
        line != requestedLine
    }

    /// For the button's help text.
    var explanation: String {
        switch reason {
        case .exact:
            return "Line \(line) is a clean restart point."
        case .retractedBeforePass:
            return "Moved back from line \(requestedLine) to line \(line), where the tool was last above the work: the start of this pass."
        case .toolpathStart:
            return "Moved back from line \(requestedLine) to line \(line), the start of this toolpath."
        case .none:
            return "No clean restart point found before line \(line); the tool may be inside the material when it starts there."
        case .chosen:
            return "Restarting at line \(line), as chosen. The tool is not necessarily above the work there."
        case .backedUp(let millimeters):
            let distance = ResumePreambleBuilder.format(millimeters)
            return line == requestedLine
                ? "Line \(line) is where the cut started; there is nothing to back up over."
                : "Moved back \(distance) mm along the cut, from line \(requestedLine) to line \(line)."
        }
    }
}
