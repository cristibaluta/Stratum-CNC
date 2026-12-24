//
//  CADModel+Constraints.swift
//  Stratum CNC
//
//  The constraints of the 2D CAD screen: the tools that add them (`GC` and `DCON`), the badges and dimension
//  lines that show them, and what can be done to one once it is there: select it, delete it, change the value
//  of a dimension, make it driven or driving, move its label. Everything goes through commands, like the
//  rest of the screen, so it is in the history and comes back when the project is opened.
//

import SwiftUI
import simd
import StratumCAD

extension CADModel {

    // MARK: - Showing them

    /// Reads the constraints of a fresh snapshot: the badges, the degrees of freedom and the inference setting.
    /// Returns what the canvas draws for them: the geometry they hold completely in green, the dimension lines,
    /// and in blue the objects of the selected constraints.
    func refreshConstraints(in snapshot: CAD.Snapshot) async -> [CADLineBatch] {
        let document = snapshot.document
        let constraints = document.modelSpace.constraints
        latestConstraints = constraints
        infersConstraints = await session.inferenceOptions.isEnabled
        selectedConstraints = selectedConstraints.filter { constraints[$0] != nil }
        if let editing = editingDimension, constraints[editing] == nil {
            editingDimension = nil
        }
        guard !constraints.isEmpty else {
            constraintMarks = []
            degreesOfFreedom = nil
            return []
        }
        let analysis = await session.constraintAnalysis()
        degreesOfFreedom = analysis.degreesOfFreedom
        guard showsConstraints else {
            constraintMarks = []
            return []
        }

        var batches: [CADLineBatch] = []
        let held = analysis.fullyConstrained.filter { document.modelSpace.entities[$0] != nil }
        if !held.isEmpty {
            let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize, origin: .zero, entities: held)
            batches += CADDraw.lineBatches(from: batch, color: CADConstraintLayout.constrainedColor)
        }

        var driving: [CADVertex] = []
        var driven: [CADVertex] = []
        for (id, constraint) in constraints where constraint.kind.isDimension {
            let isDriving = constraint.dimension?.isDriving ?? true
            let color = conflictingConstraints.contains(id)
                ? CADConstraintLayout.conflictColor
                : (isDriving ? CADConstraintLayout.dimensionColor : CADConstraintLayout.drivenColor)
            let vertices = CADConstraintLayout.dimensionVertices(constraint, in: document, color: color)
            if isDriving {
                driving += vertices
            } else {
                driven += vertices
            }
        }
        if let batch = CADOverlay.batch(driving) {
            batches.append(batch)
        }
        if let batch = CADOverlay.batch(driven, isDashed: true, dashLength: 2) {
            batches.append(batch)
        }

        batches += highlight(constraints: selectedConstraints, in: snapshot, color: CADOverlay.selectedColor)
        constraintMarks = CADConstraintLayout.marks(in: document)
        return batches
    }

    /// The objects and points that the constraints `ids` hold, in `color`.
    private func highlight(constraints ids: Set<CAD.ID>,
                           in snapshot: CAD.Snapshot,
                           color: SIMD4<Float>) -> [CADLineBatch] {
        let document = snapshot.document
        var entities = Set<CAD.ID>()
        var rings: [CADVertex] = []
        for id in ids {
            for ref in document.modelSpace.constraints[id]?.refs ?? [] {
                if let point = CADConstraintLayout.position(of: ref, in: document) {
                    rings += CADOverlay.ringVertices(center: point, radius: 5 * viewPixelSize, color: color, segments: 16)
                } else if document.modelSpace.entities[ref] != nil {
                    entities.insert(ref)
                }
            }
        }
        var batches: [CADLineBatch] = []
        if !entities.isEmpty {
            let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize, origin: .zero, entities: entities)
            batches += CADDraw.lineBatches(from: batch, color: color)
        }
        if let batch = CADOverlay.batch(rings) {
            batches.append(batch)
        }
        return batches
    }

    // MARK: - Adding them

    /// A click of a constraint tool: it picks the next point or object, and sends the constraint once it has
    /// all of them. A dimension takes one more click, for where its value goes, and then asks for the value.
    func clickConstraint(_ tool: ConstraintTool, _ point: SIMD2<Double>) {
        Task {
            if tool.isDimension && tool.isComplete(constraintPicks) {
                await placeDimension(tool, at: point)
                return
            }
            let snapshot = await session.snapshot()
            guard let pick = constraintPick(for: tool, at: point, in: snapshot) else {
                constraintError = "Nothing to pick here: " + tool.hint(constraintPicks).lowercased()
                return
            }
            // Clicking a pick again takes it back
            if let index = constraintPicks.firstIndex(where: { $0.id == pick.id }) {
                constraintPicks.remove(at: index)
                constraintError = nil
                updateConstraintHover(tool, at: point)
                return
            }
            if let reason = tool.refusal(of: pick, after: constraintPicks) {
                constraintError = reason
                return
            }
            constraintError = nil
            constraintPicks.append(pick)
            guard tool.isComplete(constraintPicks), !tool.isDimension else {
                updateConstraintHover(tool, at: point)
                return
            }
            let command = tool.command(constraintPicks)
            constraintPicks = []
            await send(command)
            await refresh()
            updateConstraintHover(tool, at: point)
        }
    }

    /// Sends the dimension with its label at `point`, keeping the size the geometry has, then opens the editor
    /// of its value.
    private func placeDimension(_ tool: ConstraintTool, at point: SIMD2<Double>) async {
        let command = tool.command(constraintPicks, label: point)
        constraintPicks = []
        constraintError = nil
        let result = await send(command)
        await refresh()
        updateConstraintHover(tool, at: point)
        if let result, result.succeeded,
           let id = result.createdIDs.first(where: { latestConstraints[$0] != nil }) {
            editingDimension = id
        }
    }

    /// What a click at `point` picks: a point of the model when the tool looks for one first and one is in
    /// reach, else the object under the click. Nil when nothing is.
    private func constraintPick(for tool: ConstraintTool,
                                at point: SIMD2<Double>,
                                in snapshot: CAD.Snapshot) -> ConstraintPick? {
        let document = snapshot.document
        if tool.prefersPoint(after: constraintPicks),
           let hit = snapshot.pointReference(at: point,
                                             aperture: CAD.defaultSnapAperture,
                                             pixelSize: viewPixelSize,
                                             kinds: [.endpoint, .center]),
           let pointID = hit.pointID {
            return ConstraintPick(reference: hit.isReference ? hit.text : "#\(pointID)",
                                  id: pointID,
                                  target: .point,
                                  position: hit.point)
        }
        guard let hit = snapshot.objectReference(at: point,
                                                 aperture: CADModel.pickAperture,
                                                 pixelSize: viewPixelSize),
              let entityID = hit.entity,
              let entity = document.modelSpace.entities[entityID] else {
            return nil
        }
        let target: ConstraintPickTarget
        var id = entityID
        var position = hit.point
        switch entity.curve {
        case .line:
            target = .line
        case .circle, .arc:
            target = .round
        case .point(let pointID):
            target = .point
            id = pointID
            position = document.position(of: pointID) ?? hit.point
        default:
            target = .unsupported
        }
        return ConstraintPick(reference: hit.text, id: id, target: target, position: position)
    }

    /// The rubber band of a constraint tool: what was picked in blue, what a click would pick in cyan, and a
    /// dimension that is being placed with its value.
    func updateConstraintHover(_ tool: ConstraintTool, at cursor: SIMD2<Double>?) {
        constraintHoverGeneration += 1
        let token = constraintHoverGeneration
        let picks = constraintPicks
        let ringRadius = 6 * viewPixelSize
        Task {
            let snapshot = await session.snapshot()
            guard token == constraintHoverGeneration else {
                return
            }
            let document = snapshot.document
            var batches: [CADLineBatch] = []
            var rings: [CADVertex] = []

            // What was picked so far
            let pickedEntities = Set(picks.filter { $0.target != .point }.map(\.id))
            if !pickedEntities.isEmpty {
                let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize,
                                                 origin: .zero,
                                                 entities: pickedEntities)
                batches += CADDraw.lineBatches(from: batch, color: CADOverlay.selectedColor)
            }
            for pick in picks where pick.target == .point {
                rings += CADOverlay.ringVertices(center: pick.position,
                                                 radius: ringRadius,
                                                 color: CADOverlay.selectedColor,
                                                 segments: 16)
            }

            readout.pick = nil
            if let cursor {
                if tool.isDimension && tool.isComplete(picks) {
                    // The dimension as it would be placed here
                    var constraint = tool.constraint(picks, label: cursor)
                    if let value = try? CAD.DimensionMeasure.value(of: constraint, in: document) {
                        constraint.dimension?.value = value
                        let vertices = CADConstraintLayout.dimensionVertices(constraint,
                                                                             in: document,
                                                                             color: CADDraw.previewColor)
                        if let batch = CADOverlay.batch(vertices) {
                            batches.append(batch)
                        }
                        readout.pick = "\(CADConstraintLayout.title(of: constraint.kind)): \(CADConstraintLayout.valueText(constraint))"
                    }
                } else if let pick = constraintPick(for: tool, at: cursor, in: snapshot),
                          tool.refusal(of: pick, after: picks) == nil || picks.contains(where: { $0.id == pick.id }) {
                    // What a click would take
                    if pick.target == .point {
                        rings += CADOverlay.ringVertices(center: pick.position,
                                                         radius: ringRadius,
                                                         color: CADOverlay.pickColor,
                                                         segments: 16)
                    } else {
                        let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize,
                                                         origin: .zero,
                                                         entities: [pick.id])
                        batches += CADDraw.lineBatches(from: batch, color: CADOverlay.pickColor)
                    }
                    readout.pick = pick.reference
                }
            }
            if let batch = CADOverlay.batch(rings) {
                batches.append(batch)
            }
            previewBatches = batches
        }
    }

    // MARK: - Changing them

    /// A click on a badge. With `extending` (Shift or Command) it adds the constraint to the ones selected or
    /// takes it out; without, it is the only thing selected.
    func selectConstraint(_ id: CAD.ID, extending: Bool) {
        if extending {
            if selectedConstraints.contains(id) {
                selectedConstraints.remove(id)
            } else {
                selectedConstraints.insert(id)
            }
        } else {
            selectedConstraints = [id]
            if !selection.isEmpty {
                // The objects are deselected, so Delete takes only the constraint
                clearSelection()
                return
            }
        }
        Task {
            await refresh()
        }
    }

    /// Erases constraints and dimensions (`ERASE #20`). The geometry stays where it is.
    func deleteConstraints(_ ids: Set<CAD.ID>) {
        guard !ids.isEmpty else {
            return
        }
        let command = "ERASE " + ids.sorted().map { "#\($0)" }.joined(separator: " ")
        Task {
            let result = await send(command)
            if result?.succeeded == true {
                selectedConstraints.subtract(ids)
            }
            await refresh()
        }
    }

    /// The value of a dimension as it is typed to change it.
    func editText(ofDimension id: CAD.ID) -> String {
        latestConstraints[id].map(CADConstraintLayout.editText) ?? ""
    }

    func constraint(_ id: CAD.ID) -> CAD.Constraint? {
        latestConstraints[id]
    }

    /// A new value for a dimension (`DCON EDIT #12 60`): a number, a length such as `2in`, a parameter or an
    /// expression. The geometry moves to match it. Returns why it was refused, or nil when it worked.
    func editDimension(_ id: CAD.ID, value text: String) async -> String? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            return "Type a value: a number, 2in, a parameter or an expression"
        }
        // A value with spaces or parentheses is one argument only inside parentheses
        if value.contains(where: { $0.isWhitespace || $0 == "(" || $0 == ")" }) {
            value = "(" + value + ")"
        }
        var command = "DCON EDIT #\(id) \(value)"
        if latestConstraints[id]?.dimension?.isDriving == false {
            command += " DRIVING"
        }
        let result = await send(command, showsErrors: false)
        await refresh()
        guard let result, !result.succeeded else {
            editingDimension = nil
            return nil
        }
        return result.errorMessage?.text ?? "The value was refused"
    }

    /// Makes a dimension driven (it reports the size and moves nothing) or driving again.
    func setDimension(_ id: CAD.ID, driving: Bool) {
        Task {
            await send("DCON EDIT #\(id) \(driving ? "DRIVING" : "DRIVEN")")
            await refresh()
        }
    }

    /// Moves the label of a dimension by `offset` model units.
    func moveDimensionLabel(_ id: CAD.ID, by offset: SIMD2<Double>) {
        guard let label = latestConstraints[id]?.dimension?.labelPosition,
              simd_length(offset) > 1e-9 else {
            return
        }
        Task {
            await send("DCON EDIT #\(id) AT " + CADText.format(label + offset))
            await refresh()
        }
    }

    /// Whether drawing commands add the constraints their input implies: a line drawn nearly horizontal is
    /// held horizontal, a point clicked on an end is joined to it. Sent as `INFER ON` or `INFER OFF`, so the
    /// drawing is made again the same way when the project is opened.
    func setInfersConstraints(_ isOn: Bool) {
        Task {
            await send(isOn ? "INFER ON" : "INFER OFF")
            await refresh()
        }
    }
}
