//
//  OperationDetailsModel.swift
//  Stratum CNC
//
//  Logic behind `PanelOperationDetails`: bindings that translate between what the fields
//  show and what is stored, tool presets, the preview slider and the status texts.
//

import SwiftUI
import StratumCAM

final class OperationDetailsModel: ObservableObject {

    /// What the last tool pick (or stock material change) did to the cutting values, shown under
    /// the tool. Cleared by the next change of operation and when another operation is opened.
    @Published var presetNote: String?

    /// Where the preview slider is; nil = at the end (the whole operation), which is where a
    /// new result starts. Kept here rather than in the operation model so a drag only redraws
    /// the panel.
    @Published var scrubStep: Int?

    /// Forgets per-operation UI state, when another operation is opened.
    func reset() {
        presetNote = nil
        scrubStep = nil
        replacedName = nil
    }

    /// A new Generate starts its preview from the end again, like the canvas does.
    func resetScrub() {
        scrubStep = nil
    }

    // MARK: Header / operation

    /// The name the last operation change replaced, for this open operation only. A title
    /// field that was still being edited shows that old text and writes it back when it ends
    /// editing, which would undo the rename.
    private var replacedName: String?

    /// What is typed in the title is written as it is. The name is only touched again when
    /// the operation changes (see `operationKindBinding`); nothing is flagged or saved.
    func nameBinding(_ operation: Binding<OperationData>) -> Binding<String> {
        Binding(
            get: { operation.wrappedValue.name },
            set: { [weak self] newValue in
                // A TextField can write its binding on focus/commit with unchanged text.
                guard newValue != operation.wrappedValue.name else {
                    return
                }
                // The stale text of a field that missed the automatic rename.
                if newValue == self?.replacedName {
                    return
                }
                self?.replacedName = nil
                operation.wrappedValue.name = newValue
            }
        )
    }

    /// Changing the operation always renames the operation to match -- "Contour 1" ->
    /// "Pocket 1" -- whatever its name was. Editing the name never triggers this, only
    /// picking an operation does.
    func operationKindBinding(_ operation: Binding<OperationData>,
                              siblingNames: Set<String>,
                              adaptTool: ((Binding<OperationData>) -> Void)? = nil) -> Binding<SC.MachiningOperation.Kind> {
        Binding(
            get: { operation.wrappedValue.options.kind },
            set: { [weak self] newKind in
                // The pick's note is about the pick, not about the operation that follows it
                self?.presetNote = nil
                let oldKind = operation.wrappedValue.options.kind
                operation.wrappedValue.options.kind = newKind
                // Fields still at the old operation's defaults take the new one's; the rest stay.
                operation.wrappedValue.applyDefaults(for: newKind, replacing: oldKind)
                let oldName = operation.wrappedValue.name
                let newName = newKind.nextName(among: siblingNames)
                if newName != oldName {
                    self?.replacedName = oldName
                    operation.wrappedValue.name = newName
                }
                // A tool the new operation can't use is swapped for one it can
                adaptTool?(operation)
            }
        )
    }

    /// The diameter (mm) a flat end mill gets when the operation needs one and the current tool isn't.
    static let defaultEndMillDiameter = 3.175

    /// After the operation changed: when the current tool isn't one the operation is made for,
    /// takes the latest tool used that is (`recent`, newest first), else one from the library
    /// (`library`; for an end mill operation the 3.175 mm flat end mill when there is one).
    /// A tool the operation can use is left alone. Returns the tool it switched to, if any.
    @discardableResult
    func replaceIncompatibleTool(of operation: Binding<OperationData>,
                                 recent: [Tool],
                                 library: [Tool],
                                 stockMaterial: StockMaterialType) -> Tool? {
        let current = operation.wrappedValue
        guard current.toolTypeWarning != nil else {
            return nil
        }
        // A rest operation cuts with an end mill, like the pocket it comes from
        let needsEndMill = current.options.isRest || ![.drilling, .threadMilling, .chamfer, .engrave]
            .contains(current.options.kind)

        func suits(_ tool: Tool) -> Bool {
            var probe = current
            probe.tool = tool
            guard probe.toolCompatibilityWarning == nil else {
                return false
            }
            return !needsEndMill || tool.type == .endMill
        }

        var replacement = recent.first(where: suits)
        if replacement == nil {
            let fits = library.filter(suits)
            let inStock = fits.filter { $0.quantity > 0 }
            for pool in [inStock, fits] {
                let standard = needsEndMill
                    ? pool.first { abs($0.toolDiameter - Self.defaultEndMillDiameter) < 1e-6 }
                    : nil
                if let found = standard ?? pool.first {
                    replacement = found
                    break
                }
            }
        }
        guard let replacement else {
            return nil
        }
        operation.wrappedValue.tool = replacement
        applyPreset(of: replacement, to: operation, stockMaterial: stockMaterial)
        return replacement
    }

    /// Which of the general fields (End Z, Stepdown, Stepover) the operation reads, as the
    /// library defines it for the operation's current values.
    func requirements(for operation: OperationData) -> SC.OperationRequirements {
        operation.machiningOperation.requirements
    }

    // MARK: Tool

    /// Fills spindle speed, feeds, stepdown and ramp angle from the picked tool's
    /// preset for the current stock. Only runs on an explicit pick, so opening a
    /// operation never overwrites its values.
    func applyPreset(of tool: Tool, to operation: Binding<OperationData>, stockMaterial: StockMaterialType) {
        if let preset = tool.preset(for: stockMaterial) {
            operation.wrappedValue.apply(preset)
            presetNote = "Applied the \"\(preset.name)\" preset"
        } else if tool.presets.isEmpty {
            presetNote = "This tool has no presets; values unchanged"
        } else {
            presetNote = "No preset for \(stockMaterial.displayName); values unchanged"
        }
    }

    func plungeFeedHelp(for operation: OperationData) -> String {
        operation.ramping.enabled && operation.ramping.type != .none
            ? "Feed rate going down into the material, also along the ramp or helix entry."
            : "Feed rate going down into the material."
    }

    // MARK: Z axis

    /// End Z is typed as a positive depth below the top (the "−" is shown in front of the
    /// field), but stored and sent on as the negative Z value. A minus typed anyway is ignored.
    func endDepth(_ operation: Binding<OperationData>) -> Binding<Double> {
        Binding(
            get: { -operation.wrappedValue.endZ },
            set: { operation.wrappedValue.endZ = -abs($0) }
        )
    }

    /// Tooltip of the End Z field.
    let endZHelp = "The depth the cut reaches, measured from the probed Z0, not from Start Z. Only depths below Z0 are supported: type it as a positive number and it is applied as a negative Z value."

    /// A counterbore's depth, shown as its End Z: typed as a positive depth below the top with
    /// the "−" in front, like every other operation's End Z. It is stored as the positive
    /// `counterboreDepth` the library takes, so nothing about saved projects changes.
    func counterboreEndDepth(_ operation: Binding<OperationData>) -> Binding<Double> {
        Binding(
            get: { operation.wrappedValue.options.counterboreDepth },
            set: { operation.wrappedValue.options.counterboreDepth = OperationData.clampedCounterboreDepth(abs($0)) }
        )
    }

    func slotDepthPerPass(_ operation: Binding<OperationData>) -> Binding<Double> {
        Binding(
            get: { operation.wrappedValue.options.slotDepthPerPass },
            set: { operation.wrappedValue.options.slotDepthPerPass = OperationData.clampedDepthPerPass(abs($0)) }
        )
    }

    func drillPeckDepth(_ operation: Binding<OperationData>) -> Binding<Double> {
        Binding(
            get: { operation.wrappedValue.options.drillPeckDepth },
            set: { operation.wrappedValue.options.drillPeckDepth = OperationData.clampedDepthPerPass(abs($0)) }
        )
    }

    /// Drill, bore and thread mill make holes, which usually go all the way through; so does a
    /// contour, which cuts the part free of the stock.
    func offersThroughStock(_ operation: OperationData) -> Bool {
        switch operation.options.kind {
            case .drilling, .boring, .threadMilling, .contour:
                return true
            default:
                return false
        }
    }

    /// How far below the underside of the stock a contour goes, mm, so the part comes free
    /// even when Z0 is a few hundredths off. Holes stop exactly at the underside.
    static let contourOvercut: Double = 0.2

    /// The overcut `applyThroughStock` adds for this operation.
    func overcut(for operation: OperationData) -> Double {
        operation.options.kind == .contour ? Self.contourOvercut : 0
    }

    /// The Z the "Through stock" helper sets: the underside of the stock, plus the overcut.
    func throughStockZ(for operation: OperationData, thickness: Double) -> Double {
        -(thickness + overcut(for: operation))
    }

    func isThroughStock(_ operation: OperationData, thickness: Double) -> Bool {
        abs(operation.endZ - throughStockZ(for: operation, thickness: thickness)) < 1e-6
    }

    /// Sets End Z to the bottom of the stock (a contour a little below it, see `overcut`). A hole's
    /// tip stops exactly at the underside, so add a little extra by hand if it must clear the spoilboard.
    func applyThroughStock(to operation: Binding<OperationData>, thickness: Double) {
        operation.wrappedValue.endZ = throughStockZ(for: operation.wrappedValue, thickness: thickness)
    }

    func throughStockHelp(for operation: OperationData, thickness: Double) -> String {
        let format = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(0...2))
            .locale(Locale(identifier: "en_US"))
        let z = throughStockZ(for: operation, thickness: thickness).formatted(format)
        let extra = overcut(for: operation)
        guard extra > 0 else {
            return "Set End Z to the bottom of the stock (\(z) mm)"
        }
        return "Set End Z to the bottom of the stock plus a \(extra.formatted(format)) mm overcut (\(z) mm), so the part comes free. Needs a spoilboard under the stock."
    }

    // MARK: Passes

    /// A caption under Stepdown (or a slot's Depth per pass) saying how many passes the
    /// Z range comes to, so a wrong stepdown or End Z shows at a glance.
    struct PassesNote {
        let text: String
        let isWarning: Bool
    }

    /// The passes from the top of the cut down to End Z in steps of `stepdown`, the last one
    /// shorter when the depth isn't a multiple of it. The top of the cut is Start Z, or Z0 when
    /// Start Z is above it (the library starts at the top of the stock, see
    /// `OperationGenerator.droppingPasses`). A counterbore cuts down to its own depth, not End Z.
    /// `nil` when the stepdown isn't usable (the field's own clamp deals with it).
    func passesNote(for operation: OperationData, stepdown: Double) -> PassesNote? {
        guard stepdown > 0 else {
            return nil
        }
        var top = min(operation.startZ, 0)
        let bottom: Double
        // The Z the last pass reaches, named in the note. Differs from `bottom` only for a chamfer
        // with a tip offset: the tool tip goes below the bevel's bottom.
        var reached: Double?
        switch operation.options.kind {
            case .counterbore:
                bottom = -operation.options.counterboreDepth
            case .chamfer:
                // A chamfer has no Start Z or End Z: the passes step down the bevel, from its top
                // to its bottom, and the tool tip ends `tipOffset` below that. Without a tip
                // angle the depth is unknown (the tool is flagged instead).
                guard let range = operation.chamferZRange else {
                    return nil
                }
                top = range.start
                bottom = range.bevelBottom
                reached = range.end
            default:
                bottom = operation.endZ
        }
        let depth = top - bottom
        guard depth > 1e-9 else {
            return PassesNote(text: "End Z is not below Start Z: nothing to cut.", isWarning: true)
        }

        // The small offset keeps 1.1 / 0.1 (= 11.000000000000002) at 11 passes instead of 12.
        let count = max(1, Int((depth / stepdown - 1e-9).rounded(.up)))
        let format = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(0...2))
            .locale(Locale(identifier: "en_US"))
        var text = "\(count) pass\(count == 1 ? "" : "es") to Z \u{2212}\(abs(reached ?? bottom).formatted(format))"

        let last = depth - Double(count - 1) * stepdown
        if count > 1, abs(last - stepdown) > 1e-6 {
            text += " (last one \(last.formatted(format)) mm)"
        }
        return PassesNote(text: text, isWarning: false)
    }

    // MARK: Preview

    func previewButtonHelp(for operation: OperationData) -> String {
        if operation.options.isRest {
            return "Cut the corners of the linked pocket with this tool and preview it on the canvas"
        }
        if !operation.hasGeometry {
            return "Click shapes on the canvas first: there is nothing to preview yet."
        }
        // The same problem the Tool section flags; the library would only refuse it at Generate
        if let warning = operation.toolCompatibilityWarning {
            return warning
        }
        return "Build the operation for the selected shapes and preview it on the canvas"
    }

    /// The slider's position as a binding over the step count; moving it reports the new
    /// step through `onScrub`.
    func scrubBinding(total: Int, onScrub: @escaping (Int) -> Void) -> Binding<Double> {
        Binding(
            get: { [weak self] in
                Double(self?.scrubStep ?? total)
            },
            set: { [weak self] newValue in
                guard let self else {
                    return
                }
                let step = newValue.roundedInt
                guard step != (self.scrubStep ?? total) else {
                    return
                }
                self.scrubStep = step
                onScrub(step)
            }
        )
    }

    func scrubLabel(total: Int) -> String {
        "\(scrubStep ?? total) / \(total)"
    }

    func successText(for generation: OperationGeneration) -> String {
        let operations = generation.outputCount
        let passes = generation.passCount
        return "\(operations) operation\(operations == 1 ? "" : "s") · \(passes) pass\(passes == 1 ? "" : "es")"
    }

    /// "Estimated time: 4 min" for the current result; nil while there is none or it is outdated.
    func timeText(for generation: OperationGeneration?, operation: OperationData) -> String? {
        guard let generation,
              generation.isCurrent(for: operation),
              let seconds = generation.estimatedSeconds,
              seconds > 0 else {
            return nil
        }
        return "Estimated time: \(GCodeTimeEstimator.format(seconds))"
    }

    // MARK: Shapes

    func shapesTitle(for operation: OperationData) -> String {
        if operation.cutsWholeStock {
            let ignored = operation.targets.count + operation.stepTargets.count
            return ignored == 0
                ? "Whole stock"
                : "Whole stock (\(ignored) selected shape\(ignored == 1 ? "" : "s") ignored)"
        }
        return operation.selectionSummary
    }
}
