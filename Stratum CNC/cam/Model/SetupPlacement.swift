//
//  SetupPlacement.swift
//  Stratum CNC
//
//  Puts the active setup's placement on the canvas, and sends edits to the right place.
//
//  The 2D canvas has one position per object, and the project file saves that one as the object's
//  global placement. A setup can position an object itself (`SetupItem.positionOverride`; scale and
//  rotation stay global), so the canvas shows the override while that setup is selected in the tree.
//  With an object or a body selected the setup is out of the way: everything is shown, and edited,
//  at its global placement.
//
//   - `applyActivePlacement` moves the objects to the active setup's placement. The global one of an
//     object shown at an override is kept in `globalPlacementShadow` meanwhile.
//   - An edit (panel or canvas drag) of an object the setup places itself changes the override.
//     An edit of any other object changes the global placement, as before.
//   - What goes to the project file is always the global placement (`withGlobalPlacement`).
//
//  STEP bodies are not covered yet: they keep their own state in `STEPWorkspace`.
//

import Foundation
import StratumCAM
import SwiftSTEP

extension ObjectTransform {

    /// Equal within what a round trip through width and scale can lose.
    func isClose(to other: ObjectTransform) -> Bool {
        face == other.face
            && abs(x - other.x) < 1e-6
            && abs(y - other.y) < 1e-6
            && abs(z - other.z) < 1e-6
            && abs(scale - other.scale) < 1e-6
            && abs(rotation - other.rotation) < 1e-6
    }
}

extension CAMModel {

    private var activeSetup: Setup? {
        setups.first { $0.id == activeSetupID }
    }

    /// The setup whose own positions are in effect: the active one, but only while it is selected.
    /// Selecting an object or a body deactivates it, so they show and change their global position.
    var placingSetup: Setup? {
        isSetupSelected ? activeSetup : nil
    }

    /// The 2D objects the active setup can place by itself (not the parametric ones).
    private var placeableObjects: [D2_Object] {
        canvasState.objects.filter { !$0.isParametric }
    }

    /// Shows the active setup's placement: its override for the objects that have one, the global
    /// placement for the rest. Results built at another placement are outdated by a move.
    func applyActivePlacement() {
        guard let setup = activeSetup else {
            return
        }
        var moved = false
        var membershipChanged = false
        // With a setup (or one of its operations) selected only its objects are on the canvas; with an
        // object selected, or nothing, every object is (only the eye hides one). The fixtures are in
        // the setups that use them, those on the stock they are attached to.
        let restricts = isSetupSelected
        let placing = placingSetup
        for object in canvasState.objects {
            let included = object.isParametric
                ? (setup.usesFixtures && object.fixtureStockID == projectStock(for: setup).id)
                : (!restricts || setup.includes(object.id))
            if object.isInActiveSetup != included {
                object.isInActiveSetup = included
                membershipChanged = true
            }
        }
        if membershipChanged {
            canvasState.objectWillChange.send()
        }
        for object in placeableObjects {
            if let placing, let position = effectiveOverride(for: object.id, in: placing) {
                if globalPlacementShadow[object.id] == nil {
                    // Not shown at an override yet: what the canvas holds is the global placement
                    globalPlacementShadow[object.id] = object.transform
                }
                // Only the position differs: scale and rotation stay the global ones
                let wanted = object.transform.moved(to: position)
                if !object.transform.isClose(to: wanted) {
                    object.transform = wanted
                    moved = true
                }
            } else if let global = globalPlacementShadow.removeValue(forKey: object.id) {
                object.transform = global
                moved = true
            }
        }
        // STEP bodies follow the same rule
        var excluded: [UUID: Set<STEP.BodyID>] = [:]
        if restricts {
            for entry in stepWorkspace.modelEntries {
                if let body = entry.body, !setup.includes(entry.id) {
                    excluded[entry.sourceID, default: []].insert(body)
                }
            }
        }
        for (sourceID, scene) in stepWorkspace.documents {
            scene.setExcludedBodies(excluded[sourceID] ?? [])
        }
        // STEP bodies: the setup's position (X, Y and, when it has one, Z) over the global one
        let liveBodies = Set(stepWorkspace.modelEntries.filter { $0.body != nil }.map(\.id))
        for id in stepGlobalShadow.keys where !liveBodies.contains(id) {
            stepGlobalShadow.removeValue(forKey: id)
        }
        for id in liveBodies {
            let live = stepWorkspace.position(of: id)
            if let placing, let override = effectiveOverride(for: id, in: placing) {
                if stepGlobalShadow[id] == nil {
                    stepGlobalShadow[id] = live
                }
                let wanted = stepPosition(for: override, ofBody: id, in: placing, global: stepGlobalShadow[id] ?? live)
                if wanted != live {
                    stepWorkspace.showPosition(wanted, for: id)
                    moved = true
                }
            } else if let global = stepGlobalShadow.removeValue(forKey: id) {
                stepWorkspace.showPosition(global, for: id)
                moved = true
            }
        }
        if moved {
            canvasState.objectWillChange.send()
            discardGenerations()
        }
    }

    /// Called after an edit on the canvas: an object the active setup places itself, and that now
    /// sits elsewhere, was edited in this setup, so its override takes the new placement.
    func routeCanvasEditToActiveSetup() {
        guard let setup = placingSetup else {
            return
        }
        for object in placeableObjects {
            guard let override = effectiveOverride(for: object.id, in: setup) else {
                continue
            }
            let shown = object.transform
            // Scale and rotation are not the setup's to change: an edit of them goes to the
            // global placement the object returns to
            if var global = globalPlacementShadow[object.id] {
                global.scale = shown.scale
                global.rotation = shown.rotation
                globalPlacementShadow[object.id] = global
            }
            if !shown.position.isClose(to: override) {
                setPositionOverride(shown.position, for: object.id, inSetup: setup.id)
            }
        }
    }

    /// Runs `body` with the objects at their global placement, then puts the setup's back.
    func withGlobalPlacement(_ body: () -> Void) {
        guard !globalPlacementShadow.isEmpty else {
            body()
            return
        }
        let shown = globalPlacementShadow.keys.compactMap { id in
            canvasState.object(withID: id).map { ($0, $0.transform) }
        }
        for (object, _) in shown {
            if let global = globalPlacementShadow[object.id] {
                object.transform = global
            }
        }
        body()
        for (object, transform) in shown {
            object.transform = transform
        }
    }

    /// Whether the active setup places the object itself.
    func hasPlacementOverride(_ objectID: UUID) -> Bool {
        placingSetup.flatMap { effectiveOverride(for: objectID, in: $0) } != nil
    }

    /// "This setup only" on, or "Reset to global" off, for a 2D object in the active setup.
    func setPlacementOverride(_ enabled: Bool, for objectID: UUID) {
        guard let setup = placingSetup, let object = canvasState.object(withID: objectID),
              !object.isParametric else {
            return
        }
        if enabled {
            guard effectiveOverride(for: objectID, in: setup) == nil else {
                return
            }
            if !setup.includes(objectID) || setup.items.isEmpty {
                // A setup without items includes everything: list the objects so one can be placed
                var ids = setup.items.isEmpty ? projectObjects.map(\.id) : setup.items.map(\.objectID)
                if !ids.contains(objectID) {
                    ids.append(objectID)
                }
                setSetupObjects(setup.id, to: ids)
            }
            // What the canvas shows is the global position: it becomes this setup's, to edit apart
            setPositionOverride(object.transform.position, for: objectID, inSetup: setup.id)
        } else {
            setPositionOverride(nil, for: objectID, inSetup: setup.id)
        }
    }
}
