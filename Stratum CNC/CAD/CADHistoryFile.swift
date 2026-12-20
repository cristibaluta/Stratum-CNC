//
//  CADHistoryFile.swift
//  Stratum CNC
//
//  The history file of a project's 2D drawing (`drawing-history.json`, next to the library's own
//  `drawing.json`): the commands that worked, in the order they were sent, undo and redo
//  included. See `CADModel.restore`.
//

import Foundation

struct CADHistoryFile: Codable {

    /// The layout of the file this app writes.
    static let currentVersion = 1

    var version = CADHistoryFile.currentVersion
    var commands: [String]
}
