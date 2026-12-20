//
//  CADHistoryFile.swift
//  Stratum CNC
//
//  The history file of a project's 2D drawing (`drawing-history.json`, next to the library's own
//  `drawing.json`): the commands that made the drawing, in the order they were sent, and how many
//  steps of them are drawn (the timeline index; the rest were undone and can be redone). Undo and
//  redo are not commands in it. See `CADModel.restore`.
//

import Foundation

struct CADHistoryFile: Codable {

    /// The layout of the file this app writes.
    static let currentVersion = 2

    var version = CADHistoryFile.currentVersion
    /// The number of steps that are drawn.
    var index: Int
    var commands: [String]
}
