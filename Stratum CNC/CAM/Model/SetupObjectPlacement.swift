//
//  SetupObjectPlacement.swift
//  Stratum CNC
//
//  What the "Included objects" section of Setup details edits: for each object a setup includes,
//  its position in that setup. The position is saved in the setup (`SetupItem.positionOverride`)

//  size and rotation stay the global ones. A STEP body also has a Z (where its top sits), which can
//  follow the stock instead: its top flush with the top of the stock, or its bottom on the bottom.
//
//  The part frame has the stock's top at Z = 0 and its bottom at Z = -thickness (see
//  `StockMaterial.setupExtents`), so:
//      stock top     -> body top at 0
//      stock bottom  -> body top at -thickness + body height
//

import Foundation
import simd

/// One object of a setup as the details panel shows it.
struct SetupObjectPlacement: Identifiable, Hashable {

    enum Field {
        case x, y, z
    }

    let id: UUID
    var name: String
    var x: Double
    var y: Double
    /// Where the top of a STEP body sits; nil for a 2D shape (it has no Z).
    var z: Double?
    var zAnchor: ObjectZAnchor?
    /// The setup has a position of its own for it (otherwise it is at the global one)
    var isOverridden: Bool
}

extension CAMModel {

    private func stepBodyExists(_ id: UUID) -> Bool {
        stepWorkspace.body(ofModel: id) != nil
    }

    /// Z of a body's top for an anchor, in the setup's stock.
    func anchoredZ(_ anchor: ObjectZAnchor, ofBody id: UUID, in setup: Setup) -> Double {
        switch anchor {
            case .stockTop:
                return 0
            case .stockBottom:
                let thickness = projectStock(for: setup).stock.setupExtents.z
                let height = Double(stepWorkspace.height(ofModel: id) ?? 0)
                return -thickness + height
        }
    }

    /// Where a body sits in a setup that places it itself. `global` is where it sits otherwise (it
    /// supplies the Z when the setup has none).
    func stepPosition(for override: ObjectPosition,
                      ofBody id: UUID,
                      in setup: Setup,
                      global: SIMD3<Float>) -> SIMD3<Float> {
        let z: Double
        if let anchor = override.zAnchor {
            z = anchoredZ(anchor, ofBody: id, in: setup)
        } else {
            z = override.z ?? Double(global.z)
        }
        return SIMD3<Float>(Float(override.x), Float(override.y), Float(z))
    }

    /// The objects a setup includes with the position each has in it.
    func setupObjectPlacements(for setup: Setup) -> [SetupObjectPlacement] {
        let ids = setup.items.isEmpty
            ? projectObjects.filter { $0.kind != .fixture }.map(\.id)
            : setup.items.map(\.objectID)
        return ids.compactMap { id in
            guard let object = projectObject(withID: id) else {
                return nil
            }
            let override = effectiveOverride(for: id, in: setup)
            if stepBodyExists(id) {
                // While the setup is shown the live position is its own: the global one is the shadow
                let live = stepWorkspace.position(of: id)
                let global = stepGlobalShadow[id] ?? live
                let position = override.map { stepPosition(for: $0, ofBody: id, in: setup, global: global) } ?? live
                return SetupObjectPlacement(id: id, name: object.name,
                                            x: Double(position.x), y: Double(position.y), z: Double(position.z),
                                            zAnchor: override?.zAnchor, isOverridden: override != nil)
            }
            return SetupObjectPlacement(id: id, name: object.name,
                                        x: override?.x ?? object.transform.x,
                                        y: override?.y ?? object.transform.y,
                                        z: nil, zAnchor: nil, isOverridden: override != nil)
        }
    }

    /// Changes an object's position in a setup. The first edit gives the setup a position of its own,
    /// starting from where the object is now.
    func editSetupObjectPosition(_ objectID: UUID, inSetup setupID: UUID, _ change: (inout ObjectPosition) -> Void) {
        guard let setup = setups.first(where: { $0.id == setupID }) else {
            return
        }
        // A setup that includes everything lists its objects first, so one can carry a position
        if setup.items.isEmpty {
            setSetupObjects(setupID, to: regularObjectIDs)
        }
        guard let setup = setups.first(where: { $0.id == setupID }), setup.includes(objectID) else {
            return
        }
        guard var position = effectiveOverride(for: objectID, in: setup) ?? currentPlacement(of: objectID, in: setup) else {
            return
        }
        change(&position)
        setPositionOverride(position, for: objectID, inSetup: setupID)
    }

    /// Where the object is now in the setup, as a position to start an override from.
    private func currentPlacement(of objectID: UUID, in setup: Setup) -> ObjectPosition? {
        if stepBodyExists(objectID) {
            let live = stepWorkspace.position(of: objectID)
            return ObjectPosition(x: Double(live.x), y: Double(live.y))
        }
        guard let object = projectObject(withID: objectID) else {
            return nil
        }
        return ObjectPosition(x: object.transform.x, y: object.transform.y)
    }

    func setSetupObjectCoordinate(_ field: SetupObjectPlacement.Field, to value: Double,
                                  for objectID: UUID, inSetup setupID: UUID) {
        guard value.isFinite else {
            return
        }
        editSetupObjectPosition(objectID, inSetup: setupID) { position in
            switch field {
                case .x:
                    position.x = value
                case .y:
                    position.y = value
                case .z:
                    // A typed Z replaces the snap
                    position.z = value
                    position.zAnchor = nil
            }
        }
    }

    func snapSetupObjectZ(_ anchor: ObjectZAnchor, for objectID: UUID, inSetup setupID: UUID) {
        guard stepBodyExists(objectID) else {
            return
        }
        editSetupObjectPosition(objectID, inSetup: setupID) { position in
            position.zAnchor = anchor
            position.z = nil
        }
    }

    /// Back to the global position.
    func resetSetupObjectPosition(_ objectID: UUID, inSetup setupID: UUID) {
        setPositionOverride(nil, for: objectID, inSetup: setupID)
    }

    /// A move of a STEP body (canvas drag, the object's panel). In a setup that places the body itself
    /// it changes the setup's position, so the global one is not overwritten by what the canvas shows.
    func setStepPosition(_ position: SIMD3<Float>, for id: UUID) {
        if stepWorkspace.isGroup(id) {
            guard let current = stepWorkspace.groupBounds(ofModel: id)?.position else {
                return
            }
            let delta = position - current
            for body in stepWorkspace.groupBodies(ofModel: id) {
                setStepPosition(stepWorkspace.position(of: body) + delta, for: body)
            }
            return
        }
        guard let setup = setups.first(where: { $0.id == activeSetupID }),
              effectiveOverride(for: id, in: setup) != nil else {
            stepWorkspace.setPosition(position, for: id)
            return
        }
        let live = stepWorkspace.position(of: id)
        editSetupObjectPosition(id, inSetup: setup.id) { override in
            override.x = Double(position.x)
            override.y = Double(position.y)
            if position.z != live.z {
                override.z = Double(position.z)
                override.zAnchor = nil
            }
        }
    }
}
