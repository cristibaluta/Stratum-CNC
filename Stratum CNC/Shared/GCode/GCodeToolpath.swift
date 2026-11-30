//
//  GCodeToolpath.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 26.08.2026.
//

import Foundation

struct GCodeToolpath: Identifiable, Hashable {
    let id = UUID()
    let toolNumber: Int?
    let operation: String
    let startLine: Int
    let endLine: Int
    let motionCount: Int

    var lineRangeText: String {
        startLine == endLine ? "line \(startLine)" : "lines \(startLine)–\(endLine)"
    }
}

/// An operation: consecutive passes made with the same tool (a tool change starts a new one).
struct GCodeOperation: Identifiable {
    let id = UUID()
    let index: Int
    let toolNumber: Int?
    let passes: [GCodeToolpath]

    var startLine: Int { passes.first?.startLine ?? 0 }
    var endLine: Int { passes.last?.endLine ?? 0 }

    static func group(_ passes: [GCodeToolpath]) -> [GCodeOperation] {
        var groups: [[GCodeToolpath]] = []
        for pass in passes {
            if let last = groups.last?.last, last.toolNumber == pass.toolNumber {
                groups[groups.count - 1].append(pass)
            } else {
                groups.append([pass])
            }
        }
        return groups.enumerated().map {
            GCodeOperation(index: $0.offset + 1, toolNumber: $0.element.first?.toolNumber, passes: $0.element)
        }
    }
}
