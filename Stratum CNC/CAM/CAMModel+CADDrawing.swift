//
//  CAMModel+CADDrawing.swift
//  Stratum CNC
//
//  The 2D CAD drawing as an object of the CAM canvas.
//

import Foundation
import StratumCAD

extension CAMModel {

    /// The canvas object made from the 2D drawing, if there is one.
    var cadDrawingObject: D2_Object? {
        canvasState.object(withID: CADImporter.objectID)
    }

    /// Puts the drawing on the canvas, or brings the object that is there up to date.
    ///
    /// The object keeps its id, so operations that point at it keep pointing at it. How it was moved,
    /// scaled and turned stays too, relative to the drawing's origin, so shapes don't jump when
    /// the drawing grows. `placement` is used only when the object is new (a project being opened).
    ///
    /// A CAD entity keeps its ID for good, but the paths of the object are chains of entities and their
    /// indexes change with every edit. So an operation's shape also holds the IDs of its entities
    /// (`PathSelection.entityIDs`), and after the drawing is rebuilt it points at the new path that has
    /// most of them. A shape that has gone, or that two new paths fit equally well, is taken
    /// off its operation.
    ///
    /// A drawing with nothing to cut takes its object off the canvas.
    func setCADDrawing(_ document: CAD.Document, placement: CADPlacement?) {

        guard let fresh = CADImporter().parse(document: document) else {
            if cadDrawingObject != nil {
                canvasState.removeObject(CADImporter.objectID)
            }
            return
        }

        guard let existing = cadDrawingObject else {
            // A project being opened: the operations were saved with the shapes' entities
            followShapes(to: fresh.cadPathSources, assumingIndexesFit: fresh.cadPathSources)
            if let placement {
                fresh.apply(placement)
            }
            canvasState.add(fresh, select: false)
            return
        }

        let kept = existing.cadPlacement
        let oldSources = existing.cadPathSources
        canvasState.objectWillChange.send()
        existing.adoptGeometry(of: fresh)
        existing.cadOrigin = fresh.cadOrigin
        existing.cadPathSources = fresh.cadPathSources
        if let kept {
            existing.apply(kept)
        }
        if oldSources != fresh.cadPathSources {
            // A shape picked or selected by index is not the same one any more
            if canvasState.isPickingPaths {
                endPicking()
            }
            canvasState.clearSelection()
        }
        // Before the canvas tells everyone: the results are made again from the operations as they are then
        followShapes(to: fresh.cadPathSources, assumingIndexesFit: oldSources)
        canvasState.onObjectsChanged?()
    }

    /// The shapes of the drawing that a new or edited operation points at get the IDs of their entities.
    func stampedTargets(_ targets: [PathSelection]) -> [PathSelection] {
        guard let object = cadDrawingObject else {
            return targets
        }
        return Self.stamped(targets, with: object.cadPathSources)
    }

    private static func stamped(_ targets: [PathSelection], with sources: [Set<CAD.ID>]) -> [PathSelection] {
        targets.map { target in
            guard target.objectID == CADImporter.objectID,
                  target.entityIDs == nil,
                  sources.indices.contains(target.pathIndex) else {
                return target
            }
            var result = target
            result.entityIDs = sources[target.pathIndex].sorted()
            return result
        }
    }

    /// Points the operations at the new paths that their shapes became. Shapes that were never given
    /// their entities (saved before) get them from `legacySources`, the paths their indexes meant.
    private func followShapes(to new: [Set<CAD.ID>], assumingIndexesFit legacySources: [Set<CAD.ID>]) {

        var newIndexByID: [CAD.ID: Int] = [:]
        for (index, sources) in new.enumerated() {
            for id in sources {
                newIndexByID[id] = index
            }
        }

        var lost = 0
        var updated = operations
        for index in updated.indices {
            var seen = Set<PathSelection>()
            updated[index].targets = Self.stamped(updated[index].targets, with: legacySources).compactMap { target in
                var result = target
                if target.objectID == CADImporter.objectID, let ids = target.entityIDs, !ids.isEmpty {
                    guard let moved = Self.bestPath(for: Set(ids), in: new, indexByID: newIndexByID) else {
                        lost += 1
                        return nil
                    }
                    result = PathSelection(objectID: target.objectID,
                                           pathIndex: moved,
                                           entityIDs: new[moved].sorted())
                }
                // Two shapes that became one are one target
                return seen.insert(result).inserted ? result : nil
            }
        }
        // Shapes compare equal by object and index, so the entities are looked at too
        let before = operations.flatMap(\.targets).map { [$0.pathIndex: $0.entityIDs] }
        let after = updated.flatMap(\.targets).map { [$0.pathIndex: $0.entityIDs] }
        if updated != operations || before != after {
            operations = updated
        }
        if lost > 0 {
            print("CAD: \(lost) shape(s) of operations are gone from the drawing or can't be told from another, and were taken off")
        }
    }

    /// The new path that has most of the entities, or nil when none has any, or two fit equally well.
    private static func bestPath(for entities: Set<CAD.ID>, in new: [Set<CAD.ID>], indexByID: [CAD.ID: Int]) -> Int? {

        var shared: [Int: Int] = [:]
        for id in entities {
            if let index = indexByID[id] {
                shared[index, default: 0] += 1
            }
        }
        guard let most = shared.values.max() else {
            return nil
        }
        var best = shared.filter { $0.value == most }.map(\.key)
        if best.count > 1 {
            // The same number in common: the one with fewer entities of its own is more like the old shape
            let score = { (index: Int) in
                Double(most) / Double(entities.count + new[index].count - most)
            }
            let top = best.map(score).max() ?? 0
            best = best.filter { score($0) == top }
        }
        return best.count == 1 ? best[0] : nil
    }
}
