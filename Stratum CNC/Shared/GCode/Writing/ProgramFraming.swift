//
//  ProgramFraming.swift
//  Stratum CNC
//
//  Heights and defaults of the program-level G-code that `GCodeBuilder` writes around the
//  motion: clearance, approach, air, spindle warm-up.
//

import Foundation

/// Heights and defaults used by the program-level G-code, mirroring what Makera Studio writes.
struct ProgramFraming: Sendable {
    /// Retract height used at the end of every toolpath (Makera: `G0 Z15`).
    var clearanceZ: Double = 15
    /// Height the tool comes down to before the toolpath's own moves take over (Makera: `G0 Z3`).
    var approachZ: Double = 3
    /// Seconds to wait (`G4 P`) after every spindle start or speed change, before the first move.
    /// 0 writes no wait, as Makera Studio does.
    var spindleWarmUpSeconds: Double = 0
    /// Air blast for chip clearing: `M7` before a toolpath, `M9` after it. Makera Studio writes it
    /// for every toolpath.
    var airAssist: Bool = true
}
