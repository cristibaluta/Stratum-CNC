//
//  ProgramAnalysis.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 29.11.2026.
//

import Foundation

/// Everything derived from a program's lines by reading all of them (the toolpath sections, the
/// tool numbers, the resume-point index). Built off the main thread when a program loads: each of
/// these is a full pass with regular expressions, which for a large program took seconds.
struct ProgramAnalysis: Sendable {

    let toolpaths: [GCodeToolpath]
    let toolChanges: [GCodeToolpathAnalyzer.ToolChange]
    let tools: [Int]
    let resumeResolver: ResumePointResolver
    /// Time to run the first `n` lines, `lines.count + 1` entries (see `GCodeTimeEstimator`).
    let cumulativeSeconds: [Double]

    nonisolated static func make(lines: [GCodeLine]) -> ProgramAnalysis {
        let (toolpaths, toolChanges) = GCodeToolpathAnalyzer.analyzeAll(lines.map { (id: $0.id, text: $0.text) })

        var seen = Set<Int>()
        var tools: [Int] = []

        for toolpath in toolpaths {
            guard let tool = toolpath.toolNumber, seen.insert(tool).inserted else {
                continue
            }
            tools.append(tool)
        }

        return ProgramAnalysis(toolpaths: toolpaths,
                               toolChanges: toolChanges,
                               tools: tools,
                               resumeResolver: ResumePointResolver(lines: lines.map(\.text), toolpaths: toolpaths),
                               cumulativeSeconds: GCodeTimeEstimator.cumulativeSeconds(of: lines.map(\.text)))
    }
}
