//
//  CADHistoryFile.swift
//  Stratum CNC
//
//  The history file of a project's 2D drawing (`drawing-history.json`, next to the library's own
//  `drawing.json`): everything that was done, in order, and how many steps are drawn (the timeline
//  index; the rest were undone and can be redone). It holds every command that was sent (failed ones
//  too) and an "UNDO" / "REDO" for each undo and redo that worked, so playing it again gives the same
//  drawing, IDs and steps. See `CADModel.restore`.
//

import Foundation

struct CADHistoryFile: Codable {

    /// The number of steps that are drawn.
    var index: Int
    var commands: [String]
}
