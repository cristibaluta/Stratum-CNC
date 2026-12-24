//
//  PathSelection.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 28.08.2026.
//

import Foundation

// The paths you click in a 2D drawing

struct PathSelection: Codable {
    let objectID: UUID
    let pathIndex: Int
    /// Only for a shape of the 2D CAD drawing: the IDs of the CAD entities it is chained from, sorted.
    /// The index changes when the drawing does, the entities do not, so this is what finds the
    /// shape again (see `CAMModel.setCADDrawing`). Nil for shapes of imported files, and for
    /// a CAD shape that has not been given them yet.
    var entityIDs: [UInt64]? = nil
}

// Which shape it is: the object and the index. The entities say where the shape went, not which it is now.
extension PathSelection: Hashable {

    static func == (lhs: PathSelection, rhs: PathSelection) -> Bool {
        lhs.objectID == rhs.objectID && lhs.pathIndex == rhs.pathIndex
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(objectID)
        hasher.combine(pathIndex)
    }
}
