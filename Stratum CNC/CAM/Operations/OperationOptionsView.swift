//
//  OperationOptionsView.swift
//  Stratum CNC
//
//  The controls that change with the chosen operation: a contour has a side, a drill has an
//  optional peck depth, a counterbore has a diameter and a depth… They are placed by what they
//  do: what the operation is (under the operation picker), in the plane (XY plane), down into
//  the material (Z axis) or how the tool gets into the cut (Entry).
//

import SwiftUI
import StratumCAM

struct OperationOptionsView: View {

    @Binding var operation: OperationData

    /// The selected shapes' outlines (see `PanelOperationDetails.targetShapes`), for the holding
    /// tabs drawing and the facing's sides drawing.
    var targetShapes: () -> [CGPath] = { [] }

    /// The stock being cut, for the feed calculator's preset.
    var stockMaterial: StockMaterialType? = nil

    @State private var showRampEditor = false
    @State private var showTabsEditor = false
    @State private var showLeadInEditor = false
    @State private var showLeadOutEditor = false

    private var kind: SC.MachiningOperation.Kind {
        operation.options.kind
    }

    private var isRest: Bool {
        operation.options.isRest
    }

    /// What the library says the operation takes and accepts; every optional row below is
    /// shown because of it, not because of the operation's kind.
    private var requirements: SC.OperationRequirements {
        operation.machiningOperation.requirements
    }

    /// The patterns to offer in the pattern row: the pocket's. A slot has patterns of its own
    /// (`requirements.slotPatterns`), which the app doesn't offer until open-ended slots can
    /// be derived from the drawing.
    private var offeredPatterns: [SC.PocketClearingPattern.Kind] {
        // A rest pass always clears each corner with offset rings.
        guard !isRest else {
            return []
        }
        return requirements.pocketPatterns.map(\.kind)
    }

    /// Which section of the panel this instance fills. The panel places one of each, so the
    /// operation's controls are grouped by what they do instead of sitting in one list.
    enum Part {
        /// What the selection is, where the operation needs to know (a slot: its outline or the
        /// line the tool centre follows). Shown in "Shapes".
        case shapes
        /// What the operation is, shown in the header under the operation picker: the side of a
        /// contour or chamfer, a pocket's clearing pattern, and the library's fields that are
        /// neither a direction nor a depth (a thread's standard, pitch and diameter, the diameter
        /// of a bore or a counterbore, a chamfer's width, edge and tip offset).
        case operation
        /// The title section's collapsed form of `operation`: its controls on one line, to
        /// follow the operation picker. A thread mill keeps its standard thread and radial passes.
        case operationCompact
        /// How the tool moves in the plane: cut direction, feed rate, stepover, a facing's extension
        /// and its sides, stock to leave.
        case xyMovement
        /// The operation's own depth settings (a bore's dwell and shift before retract).
        /// Shown in "Z axis".
        case depth
        /// How the tool descends into the material (ramp / helix / plunge). Shown in "Entry".
        case entry
        /// A contour's lead-in and lead-out, with the note when the lead-in clashes with the entry.
        /// Shown in "Entry".
        case leadInOut
        /// The holding tabs of a contour, which leave material standing at the bottom. Shown in "Z axis".
        case tabs
        /// The XY plane section's collapsed form: direction, feed, stepover and the stock to
        /// leave in one row (the direction in full, like the entry strategy).
        case xyCompact
        /// The Entry section's collapsed form: the strategy and its angle in one row.
        case entryCompact
    }

    var part: Part = .xyMovement

    /// The cut direction (climb / conventional) fields `formFields` builds. They are shown in
    /// the XY plane section next to the other movement settings.
    private static let xyDirectionFieldIDs: Set<String> = [
        "facing.direction", "contour.direction", "pocket.direction",
        "counterbore.direction", "chamfer.params.direction"
    ]

    /// The library's fields that are about the depth: the bottom of a bore and its retract.
    /// They are shown in the Z axis section, the rest in the operation's own. (A chamfer's depth
    /// isn't a field: it follows from its width and the V-bit's angle, see `chamferDepthNote`.)
    private static let zFieldIDs: Set<String> = [
        "boring.dwellTime", "boring.shiftRetract"
    ]

    /// Whether the "Z axis" section has fields of the operation's own (see `zFieldIDs`).
    static func hasDepthFields(for operation: OperationData) -> Bool {
        operation.options.kind == .boring
    }

    /// Whether the "Z axis" section has a holding tabs row for this operation.
    static func hasTabs(for operation: OperationData) -> Bool {
        operation.options.kind == .contour
    }

    /// Whether the "Entry" section has a lead-in and lead-out for this operation.
    static func hasLeadInOut(for operation: OperationData) -> Bool {
        operation.options.kind == .contour
    }

    /// Whether the "Entry" section has an entry row for this operation.
    static func hasEntry(for operation: OperationData) -> Bool {
        // A rest pass always plunges in the middle of a corner's two wall ends.
        !operation.options.isRest && operation.machiningOperation.requirements.usesEntry
    }

    /// The library's own fields of the operation, as the "operation" section shows them: not
    /// a direction or a depth (those sit in the XY plane and Z axis sections) and not something
    /// the app draws with a control of its own.
    private static func operationFields(of operation: OperationData) -> [SC.ParameterField] {
        let kind = operation.options.kind
        let fields = displayedFields(of: operation.machiningOperation.formFields(onChange: { _ in }), kind: kind)
        let hiddenIDs = hiddenOperationFieldIDs(for: kind)
        return fields.filter { !hiddenIDs.contains($0.id) }
    }

    /// Field ids that belong to another section (direction, depth) or to a control of the app's own.
    private static func hiddenOperationFieldIDs(for kind: SC.MachiningOperation.Kind) -> Set<String> {
        kind.hiddenFieldIDs.union(xyDirectionFieldIDs).union(zFieldIDs)
    }

    /// Whether the operation has settings of its own to show under its type.
    static func hasOperationFields(for operation: OperationData) -> Bool {
        switch operation.options.kind {
            case .contour, .chamfer:
                return true   // the side
            default:
                break
        }
        return !operation.machiningOperation.requirements.pocketPatterns.isEmpty
            || !operationFields(of: operation).isEmpty
    }

    var body: some View {
        switch part {
            case .shapes: shapesPart
            case .operation: operationPart
            case .operationCompact: operationCompactPart
            case .xyMovement: xyMovementPart
            case .depth: depthPart
            case .entry: entryPart
            case .leadInOut: leadInOutPart
            case .tabs: tabsPart
            case .xyCompact: xyCompactPart
            case .entryCompact: entryCompactPart
        }
    }

    // MARK: Form

    private var formFields: [SC.ParameterField] {
        operation.machiningOperation.formFields(
            threadIsCustom: operation.options.threadIsCustom,
            onThreadCustomChange: { operation.options.threadIsCustom = $0 },
            onChange: { operation.machiningOperation = $0 }
        )
    }

    // MARK: Shapes

    /// A slot's selection is either its outline or the line the tool centre follows.
    private var shapesPart: some View {
        VStack(alignment: .leading, spacing: Inspector.rowSpacing) {
            if kind == .slotting {
                EnumMenuPicker(title: "Selection is", selection: $operation.options.slotSource)
                // The engine only accepts an outline exactly as wide as the tool; say so here
                // instead of at Preview (see `OperationGenerator.run`).
                if operation.options.slotSource == .outline {
                    InspectorNote(text: slotOutlineNote)
                }
            }
        }
    }

    // MARK: Operation

    /// What the library defines for the operation besides the direction and the depths:
    /// a chamfer's width, the diameter of a counterbore or a bore, a thread.
    private var operationPart: some View {
        let hiddenIDs = Self.hiddenOperationFieldIDs(for: kind)
        let fields = displayedFields(of: formFields).filter { !hiddenIDs.contains($0.id) }

        return VStack(alignment: .leading, spacing: Inspector.rowSpacing) {
            // Which side of the boundary the tool follows -- same glyph-based picker
            // for both, since `ContourPicker` is generic over `CutSideOption`.
            if kind == .contour {
                ContourPicker(selection: $operation.contour, title: "Side")
            } else if kind == .chamfer {
                ContourPicker(selection: $operation.options.chamferSide)
            }

            if !fields.isEmpty {
                ParameterFieldsView(fields: fields,
                                    hiddenFieldIDs: hiddenIDs,
                                    hiddenCaseIDs: SC.MachiningOperation.Kind.hiddenCaseIDs)
            }
            if kind == .chamfer {
                chamferDepthNote
            }

            // The clearing pattern keeps its own dedicated picker (icon glyphs, same as
            // `ContourTypeGlyph`), followed by its one extra control: it shapes how the area is cleared.
            if !offeredPatterns.isEmpty {
                PatternPicker(pattern: $operation.options.pocketPattern, available: offeredPatterns)
                patternDetail
            }
        }
    }

    /// The collapsed title section's settings, on one line after the operation picker, the way
    /// the other sections collapse: a glyph picker for the side or the pattern, then the
    /// library's numbers with a short tag each. A thread mill has too many to squeeze in: only
    /// the standard thread and the radial passes stay (diameter, pitch, handedness and
    /// internal/external are in the full section).
    @ViewBuilder
    private var operationCompactPart: some View {
        if kind == .threadMilling {
            ForEach(Self.compactThreadFields(in: formFields)) { field in
                compactField(field)
            }
        } else {
            if kind == .contour {
                ContourPicker(selection: $operation.contour, title: "Side", isCompact: true)
            } else if kind == .chamfer {
                ContourPicker(selection: $operation.options.chamferSide, isCompact: true)
            }
            let hiddenIDs = Self.hiddenOperationFieldIDs(for: kind)
            ForEach(Self.leafFields(in: displayedFields(of: formFields)).filter { !hiddenIDs.contains($0.id) }) { field in
                compactField(field)
            }
            if !offeredPatterns.isEmpty {
                PatternPicker(pattern: $operation.options.pocketPattern, available: offeredPatterns, isCompact: true)
            }
        }
    }

    /// A thread mill's standard thread and radial passes, in that order.
    private static func compactThreadFields(in fields: [SC.ParameterField]) -> [SC.ParameterField] {
        ["threadMilling.standard", "threadMilling.radialPasses"].compactMap { field(withID: $0, in: fields) }
    }

    /// The fields with rows and groups opened up, so each number or choice is one control.
    private static func leafFields(in fields: [SC.ParameterField]) -> [SC.ParameterField] {
        fields.flatMap { field -> [SC.ParameterField] in
            switch field {
                case .row(let f):   return leafFields(in: f.fields)
                case .group(let f): return leafFields(in: f.fields)
                default:            return [field]
            }
        }
    }

    /// One field as a control of a compact row. Switches and the like only exist in the full form.
    @ViewBuilder
    private func compactField(_ field: SC.ParameterField) -> some View {
        switch field {
            case .double(let f):
                InspectorCompactNumberField(tag: f.label,
                                            value: Binding(get: { f.value },
                                                           set: { f.onChange(min(max($0, f.range.lowerBound), f.range.upperBound)) }),
                                            suffix: f.unit ?? "",
                                            decimalKey: ParameterFieldsView.decimalEntryFieldIDs.contains(f.id) ? f.label : nil,
                                            help: ParameterFieldsView.helpTexts[f.id]
                                                ?? f.unit.map { "\(f.label) (\($0))" } ?? f.label)
                    .disabled(!f.isEnabled)
                    .opacity(f.isEnabled ? 1 : 0.5)
            case .int(let f):
                InspectorIntField(title: f.label,
                                  value: Binding(get: { f.value },
                                                 set: { f.onChange(min(max($0, f.range.lowerBound), f.range.upperBound)) }),
                                  suffix: "",
                                  isCompact: true,
                                  tag: f.label)
            case .bool(let f) where f.id == "chamfer.params.edge":
                // The one switch the compact row keeps: which end of the bevel the edge is.
                HStack(spacing: 4) {
                    Toggle("", isOn: Binding(get: { f.value }, set: { f.onChange($0) }))
                        .labelsHidden()
                        .stCheckboxToggleStyle()
                        .controlSize(.small)
                    Text("Bottom")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
                .help(ParameterFieldsView.helpTexts[f.id] ?? f.label)
            case .choice(let f):
                Menu {
                    ForEach(f.options) { option in
                        Button {
                            f.onChange(option.id)
                        } label: {
                            if option.id == f.selectedId {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                    }
                } label: {
                    InspectorMenuLabel {
                        Text(f.options.first(where: { $0.id == f.selectedId })?.label ?? "")
                    }
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .help(f.label)
            default:
                EmptyView()
        }
    }

    /// The field with this id, looked up through the rows, groups and variants of `fields`.
    private static func field(withID id: String, in fields: [SC.ParameterField]) -> SC.ParameterField? {
        for field in fields {
            if field.id == id {
                return field
            }
            switch field {
                case .row(let f):
                    if let found = Self.field(withID: id, in: f.fields) {
                        return found
                    }
                case .group(let f):
                    if let found = Self.field(withID: id, in: f.fields) {
                        return found
                    }
                default:
                    break
            }
        }
        return nil
    }

    // MARK: XY plane

    private var xyMovementPart: some View {
        let fields = displayedFields(of: formFields)

        return VStack(alignment: .leading, spacing: Inspector.rowSpacing) {
            // Climb / conventional: how the tool travels along the path
            let directionFields = fields.filter { Self.xyDirectionFieldIDs.contains($0.id) }
            if !directionFields.isEmpty {
                ParameterFieldsView(fields: directionFields)
            }

            // Feed rate of the cutting moves in the plane (the entry's own feed is in the Entry section)
            InspectorNumberField(title: "Feed rate", value: $operation.feedRate, suffix: "mm/min") {
                FeedCalculatorButton(operation: $operation,
                                     direction: cutDirectionBinding?.wrappedValue ?? .climb,
                                     usesStepover: usesStepover,
                                     stockMaterial: stockMaterial)
            }
            .help("How fast the tool moves while cutting in the XY plane.")

            // Stepover is about how the area is cleared (facing included).
            if usesStepover {
                stepOverRow
            }

            // How far a facing runs past the selection, and on which sides.
            if kind == .facing {
                facingExtensionRows
                facingAngleRow
            }

            // A pocket that runs out through the edge of the part
            if kind == .pocket, !isRest {
                pocketExtensionRow
            }

            // Stock for a finishing pass: wherever the library says the operation can leave some.
            if requirements.usesAllowance, !isRest {
                stockToLeaveRows
            }
        }
    }

    /// Direction as a glyph, then the numbers with a short tag each. What each is and its unit
    /// is in the help; the notes of the full section are left out.
    private var xyCompactPart: some View {
        HStack(spacing: 6) {
            if let direction = cutDirectionBinding {
                DirectionPicker(direction: direction, isCompact: true)
            }
            InspectorCompactNumberField(tag: "Feed",
                                        value: $operation.feedRate,
                                        help: "Feed rate: how fast the tool moves while cutting in the XY plane (mm/min).")
            FeedCalculatorButton(operation: $operation,
                                 direction: cutDirectionBinding?.wrappedValue ?? .climb,
                                 usesStepover: usesStepover,
                                 stockMaterial: stockMaterial)
            if usesStepover {
                InspectorCompactNumberField(tag: "Stepover",
                                            value: stepOverPercent,
                                            suffix: "%",
                                            secondary: stepOverMMBinding,
                                            secondarySuffix: "mm",
                                            help: "Stepover: distance between neighbouring passes, as a percentage of the tool diameter and in mm. Changing one updates the other. \(stepOverNote)")
            }
            if kind == .facing {
                if !operation.options.facingWholeStock {
                    facingSidesButton
                        .help("Extension: how far the passes run past each side of the selection (\(operation.options.facingSides.summary)). Click to set each side.")
                }
                InspectorCompactNumberField(tag: "Angle",
                                            value: facingAngle,
                                            suffix: "°",
                                            help: "Angle (°): the direction of the facing passes. 0 runs them along X, 90 along Y.")
                FacingAnglePresets(angle: facingAngle)
            }
            if kind == .pocket, !isRest {
                pocketSidesButton
            }
            if requirements.usesAllowance, !isRest {
                InspectorCompactNumberField(tag: "Leave",
                                            value: stockToLeave,
                                            help: operation.options.stockToLeave > 0
                                                ? "Stock to leave (mm). \(stockToLeaveNote)"
                                                : "Stock to leave (mm): material left standing by the roughing. 0 cuts straight to size.")
            }
            if operation.stockToLeaveExceedsDepth {
                InspectorWarningButton(message: stockToLeaveNote)
            }
        }
    }

    /// The climb / conventional field of the operation, if it has one.
    private var cutDirectionBinding: Binding<SC.CutDirection>? {
        for case .choice(let field) in displayedFields(of: formFields)
        where Self.xyDirectionFieldIDs.contains(field.id) && field.isCutDirection {
            return Binding(get: { field.cutDirection },
                           set: { field.onChange($0.fieldID) })
        }
        return nil
    }

    /// The strategy button (which opens the same editor as the full section), then the angle.
    private var entryCompactPart: some View {
        HStack(spacing: 6) {
            if requirements.usesEntry {
                RampingButton(ramping: $operation.ramping, available: availableRampTypes, isCompact: true) {
                    showRampEditor = true
                }
                .popover(isPresented: $showRampEditor, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
                    rampingEditor
                }
                if operation.ramping.type != .none {
                    InspectorCompactNumberField(tag: "Angle", value: $operation.ramping.angle, suffix: "°",
                                                help: "Entry angle (degrees).")
                }
            }
        }
        .onAppear { normalizeRampType() }
        .onChange(of: kind) { _, _ in normalizeRampType() }
    }

    // MARK: Lead-in / lead-out (shown in the Entry section)

    private var leadInOutPart: some View {
        VStack(alignment: .leading, spacing: Inspector.rowSpacing) {
            // Lead-in / lead-out: a switch with a summary of what it is set to, and a gear that
            // opens the editor (with a drawing of the move) in a popover.
            if kind == .contour {
                leadInOutRow(title: "Lead-In",
                             role: .leadIn,
                             binding: $operation.options.contourLeadIn,
                             isPresented: $showLeadInEditor)
                leadInOutRow(title: "Lead-Out",
                             role: .leadOut,
                             binding: $operation.options.contourLeadOut,
                             isPresented: $showLeadOutEditor)
            }
        }
    }

    // MARK: Depth (shown in the Z axis section)

    private var depthPart: some View {
        let depthFields = displayedFields(of: formFields).filter { Self.zFieldIDs.contains($0.id) }

        return VStack(alignment: .leading, spacing: Inspector.rowSpacing) {
            if !depthFields.isEmpty {
                ParameterFieldsView(fields: depthFields)
            }
        }
    }

    // MARK: Holding tabs (shown in the Z axis section)

    /// A summary row that opens the editor in a popover.
    @ViewBuilder
    private var tabsPart: some View {
        if Self.hasTabs(for: operation) {
            HoldingTabsButton(tabs: operation.options.contourTabs) {
                showTabsEditor = true
            }
            .popover(isPresented: $showTabsEditor, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
                HoldingTabsEditor(tabs: $operation.options.contourTabs, shapes: targetShapes)
                    .frame(width: 400)
            }
        }
    }

    // MARK: Entry (shown in the Entry section)

    private var entryPart: some View {
        // The entry strategy keeps its dedicated editor (angle/length preview, helix
        // diagram), but whether an operation has one is up to the library.
        VStack(alignment: .leading, spacing: Inspector.rowSpacing) {
            if requirements.usesEntry {
                rampingRow
            }
        }
        // The ramping settings are shared by every operation, so one left over from another
        // operation (a helix, say) may be one this operation can't use.
        .onAppear { normalizeRampType() }
        .onChange(of: kind) { _, _ in normalizeRampType() }
    }

    /// The form's fields as the panel shows them. A chamfer's parameters come in a group titled
    /// "Chamfer", which only repeats the operation's own name, so they are shown directly (with
    /// the side picker first, above them).
    private func displayedFields(of fields: [SC.ParameterField]) -> [SC.ParameterField] {
        Self.displayedFields(of: fields, kind: kind)
    }

    private static func displayedFields(of fields: [SC.ParameterField],
                                        kind: SC.MachiningOperation.Kind) -> [SC.ParameterField] {
        guard kind == .chamfer else {
            return fields
        }
        return fields.flatMap { field -> [SC.ParameterField] in
            if case .group(let group) = field, group.id == "chamfer.params" {
                return group.fields
            }
            return [field]
        }
    }

    /// How deep the chamfer goes: what the V-bit's angle gives for the width.
    /// A tool without a tip angle is flagged under the tool instead (`toolCompatibilityWarning`).
    @ViewBuilder
    private var chamferDepthNote: some View {
        if let depth = operation.chamferResolvedDepth, let angle = operation.toolTipAngle {
            InspectorNote(text: String(format: "Depth = %.2f mm for a %.0f° bit.", depth, angle))
        }
    }

    private var slotOutlineNote: String {
        let diameter = Double(operation.tool.toolDiameter)
        guard diameter > 0 else {
            return "The outline must be a straight-sided rectangle as wide as the tool. Pick a tool to see the width."
        }
        return String(format: "The outline must be a straight-sided rectangle exactly Ø%.2f mm wide, the tool's diameter.", diameter)
    }

    private func leadInOutRow(title: String,
                              role: LeadInOutEditor.Role,
                              binding: Binding<SC.LeadInOut?>,
                              isPresented: Binding<Bool>,
                              needsAttention: Bool = false) -> some View {
        LeadInOutRow(title: title, leadInOut: binding, needsAttention: needsAttention) {
            isPresented.wrappedValue = true
        }
        .popover(isPresented: isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
            LeadInOutEditor(role: role,
                            leadInOut: binding,
                            side: operation.contour,
                            toolDiameter: Double(operation.tool.toolDiameter))
                .frame(width: 400)
        }
    }

    /// Stepover, typed as a percentage of the tool diameter; what that comes to in mm is in
    /// the same field, since that's what the machine actually steps. Editing either value
    /// updates the other. What it comes to for the picked tool is in the help.
    /// The only clamp is `OperationData.stepOverRange`.
    private var stepOverRow: some View {
        InspectorNumberField(title: "Stepover", value: stepOverPercent, suffix: "% of tool Ø",
                             secondary: stepOverMMBinding, secondarySuffix: "mm")
            .help("Distance between neighbouring passes, as a percentage of the tool diameter (and in mm). Changing one updates the other. Smaller means a smoother finish and more passes.\n\(stepOverNote)")
    }

    /// The stepover in mm. It is the same value as the percentage (`stepOverPercent` is what
    /// is stored), so a mm typed here becomes a percentage of the tool diameter, clamped like it.
    private var stepOverMMBinding: Binding<Double>? {
        let diameter = Double(operation.tool.toolDiameter)
        guard diameter > 0 else {
            return nil
        }
        return Binding(
            get: { operation.stepOverMM },
            set: { mm in
                stepOverPercent.wrappedValue = mm / diameter * 100
            }
        )
    }

    /// Whether the stepover row is shown: whatever the library says reads it (facing included).
    private var usesStepover: Bool {
        requirements.usesStepover
    }

    private var stepOverPercent: Binding<Double> {
        Binding(
            get: { operation.stepOverPercent },
            set: { newValue in
                let clamped = OperationData.clampedStepOver(newValue)
                guard clamped != operation.stepOverPercent else {
                    return
                }
                operation.stepOverPercent = clamped
            }
        )
    }

    private var stepOverNote: String {
        let diameter = Double(operation.tool.toolDiameter)
        guard diameter > 0 else {
            return "Pick a tool to see the stepover in mm."
        }
        return String(format: "= %.2f mm for a Ø%.2f mm tool", operation.stepOverMM, diameter)
    }

    // MARK: Facing extension

    // MARK: Facing angle

    /// The range the library accepts for the angle (`facing.angle`), degrees.
    private static let facingAngleRange: ClosedRange<Double> = 0...180

    private var facingAngle: Binding<Double> {
        Binding(
            get: { operation.options.facingAngle },
            set: { operation.options.facingAngle = min(max($0, Self.facingAngleRange.lowerBound),
                                                         Self.facingAngleRange.upperBound) }
        )
    }

    /// The direction of the passes, with three icons after the field that set the usual ones:
    /// vertical (90°), angled (45°) and horizontal (0°) lines.
    private var facingAngleRow: some View {
        InspectorNumberField(title: "Angle", value: facingAngle, suffix: "°") {
            FacingAnglePresets(angle: facingAngle)
        }
        .help("The direction of the facing passes, in degrees: 0 runs them along X, 90 along Y. "
              + "The icons on the right set vertical (90°), angled (45°) or horizontal (0°) passes.")
    }

    /// The icon that opens the popover where the extension of each side is set. A facing of the
    /// whole stock has no selection to extend past, so it has no sides.
    private var facingSidesButton: some View {
        FacingSidesButton(sides: $operation.options.facingSides,
                          shapes: targetShapes)
    }

    /// The icon that opens the popover where a pocket's extension of each side is set.
    private var pocketSidesButton: some View {
        FacingSidesButton(sides: $operation.options.pocketExtension,
                          shapes: targetShapes,
                          purpose: .pocket)
            .help("Extension: how far the pocket runs out past each side of its box (\(operation.options.pocketExtension.summary)). Click to set each side.")
    }

    /// The pocket's extension row: what each side is set to, and the button that opens the editor.
    private var pocketExtensionRow: some View {
        InspectorRow(label: "Extension") {
            HStack(spacing: 6) {
                Text(operation.options.pocketExtension.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(operation.options.pocketExtension.isNone ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                pocketSidesButton
            }
        }
        .help("For a pocket that runs out through the edge of the part: how far its outline is pushed out on each side, in mm. "
              + "Only the wall that reaches that side of the pocket's box moves, so the corners stay square.")
    }

    /// The extension row: what each side is set to, and the button that opens the editor.
    @ViewBuilder
    private var facingExtensionRows: some View {
        if !operation.options.facingWholeStock {
            InspectorRow(label: "Extension") {
                HStack(spacing: 6) {
                    Text(operation.options.facingSides.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(operation.options.facingSides.isNone ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    facingSidesButton
                }
            }
            .help("How far the passes run past each side of the selection's bounding box, in mm. Open the editor on the right to set each side.")
        }
    }

    /// Stock to leave and the finishing pass. The roughing stays `stockToLeave` away from the
    /// walls (and from a pocket's floor); the finishing pass, when on, cuts that stock away.
    /// The only clamp is `OperationData.stockToLeaveRange`.
    @ViewBuilder
    private var stockToLeaveRows: some View {
        InspectorNumberField(title: "Stock to leave", value: stockToLeave, suffix: "mm")
            .help(kind == .pocket
                  ? "Material left standing on the walls and the floor by the roughing. 0 cuts straight to size."
                  : "Material left standing on the wall by the roughing. 0 cuts straight to size.")
        if operation.options.stockToLeave > 0 {
            ToggleField(title: "Finishing pass",
                        isOn: $operation.options.finishingPass,
                        help: kind == .pocket
                            ? "After the roughing, cuts the floor and then the walls to size. Uses the same stepdown."
                            : "After the roughing, cuts the contour again at its true size, with the same entry, lead-in/out and tabs. Uses the same stepdown.")
            InspectorNote(text: stockToLeaveNote, isWarning: operation.stockToLeaveExceedsDepth)
        }
    }

    private var stockToLeave: Binding<Double> {
        Binding(
            get: { operation.options.stockToLeave },
            set: { operation.options.stockToLeave = OperationData.clampedStockToLeave($0) }
        )
    }

    private var stockToLeaveNote: String {
        let stock = operation.options.stockToLeave
        if operation.stockToLeaveExceedsDepth {
            return String(format: "The stock to leave must be less than the depth (%.2f mm): the floor is left too.", abs(operation.endZ))
        }
        let amount = stock.fixed(2)
        let place = kind == .pocket ? "the walls and the floor" : "the wall"
        if operation.options.finishingPass {
            return "Roughing leaves \(amount) mm on \(place); the finishing pass cuts it to size."
        }
        return "Leaves \(amount) mm on \(place). Turn on Finishing pass to cut it, or finish it with another operation."
    }

    /// The ramp types the operation accepts, taken from the entry strategies the library
    /// offers for it (an engraving has no helix, for instance).
    private var availableRampTypes: [RampType] {
        var types: [RampType] = []
        for entry in requirements.entries {
            switch entry {
                case .plunge:      types.append(.none)
                case .ramp:        types.append(.linear)
                case .helix:       types.append(.helix)
                case .fromOpenEnd: break   // not offered by the app, see `SC.MachiningOperation.Kind.hiddenCaseIDs`
            }
        }
        return types
    }

    /// Switches a ramp type the operation doesn't accept to the closest one it does: a
    /// helix becomes a linear ramp at the same angle.
    private func normalizeRampType() {
        let available = availableRampTypes
        guard requirements.usesEntry,
              !available.isEmpty,
              !available.contains(operation.ramping.type) else {
            return
        }
        operation.ramping.type = available.contains(.linear) ? .linear : .none
    }

    /// Ramping gets its own rows, since it applies across very different operations.
    /// Once a method (anything other than "None") is chosen, its angle sits right
    /// below the button -- bound to the same `operation.ramping.angle` the popover
    /// edits, so the two always agree.
    @ViewBuilder
    private var rampingRow: some View {
        rampingButton
        if operation.ramping.type != .none {
            InspectorNumberField(title: "Entry angle", value: $operation.ramping.angle, suffix: "°")
        }
    }

    private var rampingButton: some View {
        RampingButton(ramping: $operation.ramping, available: availableRampTypes) {
            showRampEditor = true
        }
        .popover(isPresented: $showRampEditor, attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
            rampingEditor
        }
    }

    private var rampingEditor: some View {
        // A slot steps down by its own depth-per-pass, not by the general stepdown.
        RampingEditor(ramping: $operation.ramping,
                      feedRate: $operation.plungeRate,
                      stepdown: kind == .slotting ? operation.options.slotDepthPerPass : operation.stepDown,
                      toolDiameter: Double(operation.tool.toolDiameter),
                      available: availableRampTypes)
            .frame(width: 400)
    }

    /// Clamped to what the library accepts, like the stepover, instead of failing at Preview.
    private var trochoidalPitch: Binding<Double> {
        Binding(
            get: { operation.options.pocketTrochoidalPitch },
            set: { operation.options.pocketTrochoidalPitch = OperationData.clampedTrochoidalPitch($0) }
        )
    }

    private var adaptiveLoad: Binding<Double> {
        Binding(
            get: { operation.options.pocketAdaptiveLoadPercent },
            set: { operation.options.pocketAdaptiveLoadPercent = OperationData.clampedAdaptiveLoad($0) }
        )
    }

    private var adaptiveLoadNote: String {
        let diameter = Double(operation.tool.toolDiameter)
        guard diameter > 0 else {
            return "Pick a tool to see the load in mm."
        }
        return String(format: "= %.2f mm radial engagement (tool Ø%.2f mm)", operation.adaptiveLoadMM, diameter)
    }

    /// The one extra control a pattern needs, if any -- which way a spiral winds in,
    /// how tightly a trochoidal loop steps forward, or how much of the tool an adaptive
    /// pass is allowed to bury in the material. These are only stored on
    /// `OperationSettings`, not exposed by the generic form once `pattern` is hidden.
    @ViewBuilder
    private var patternDetail: some View {
        switch operation.options.pocketPattern {
            case .spiral, .concentric:
                EnumMenuPicker(title: "Spiral direction", selection: $operation.options.pocketSpiral)
            case .trochoidal:
                // TODO: check if cam is using diameter or radius
                InspectorNumberField(title: "Loop pitch", value: trochoidalPitch, suffix: "% of tool Ø")
                    .help("How far each loop steps forward, 5–100 % of the tool diameter.")
            case .adaptive:
                InspectorNumberField(title: "Optimal load", value: adaptiveLoad, suffix: "% of tool Ø")
                    .help("Radial engagement the tool is kept at while clearing. Smaller values mean lighter cuts and more passes.")
                InspectorNote(text: adaptiveLoadNote)
            case .offset, .raster:
                EmptyView()
        }
    }
}

// MARK: - What the app doesn't offer (yet)

private extension SC.MachiningOperation.Kind {

    /// `formFields` describes everything the engine can take. These parts have no home in
    /// `OperationData` yet, or are covered by another control.
    var hiddenFieldIDs: Set<String> {
        switch self {
        case .contour:
            // The side gets its own dedicated `ContourPicker` row above. Lead-in/out have their own rows:
            // `LeadInOutRow` + popover (stored on `OperationSettings.contourLeadIn/Out`). Holding tabs
            // have their own row and popover (`HoldingTabsEditor`) on `OperationSettings.contourTabs`.
            return ["entry", "contour.side", "contour.tabs", "contour.leadIn", "contour.leadOut"]
        case .pocket, .pocket3D:
            // The clearing pattern gets its own dedicated picker in the Operation section with icon
            // glyphs, so the generic text-only field is hidden entirely, spiral direction
            // and trochoidal pitch included.
            return ["entry", "pattern"]
        case .slotting:
            // Only `.raster` makes sense until open-ended slots are derived. The depth per
            // pass is edited in the Z axis section, next to the other depths.
            return ["entry", "pattern", "slotting.depthPerPass"]
        case .facing:
            // The extension length is edited in the XY plane section, next to the button that
            // chooses the sides it applies to (`facingExtensionRows`); the angle next to its
            // vertical / angled / horizontal presets (`facingAngleRow`).
            return ["facing.extensionLength", "facing.angle"]
        case .drilling:
            // The peck depth is edited in the Z axis section (`PanelOperationDetails.rowDepth`).
            return ["drilling.peckDepth"]
        case .counterbore:
            // The depth is edited in the Z axis section, as the End Z.
            return ["entry", "counterbore.depth"]
        case .engrave:
            // Same dedicated ramping row as the other operations with an entry.
            return ["entry"]
        case .chamfer:
            // The side gets its own dedicated `ContourPicker` row above.
            return ["chamfer.params.side"]
        default:
            return []
        }
    }

    static let hiddenCaseIDs: Set<String> = ["adaptive", "fromOpenEnd"]
}

// MARK: - Reusable controls

/// A labelled pop-up button for any string-backed enum.
struct EnumMenuPicker<Value: Hashable & CaseIterable & TitledOption>: View {
    let title: String
    @Binding var selection: Value

    var body: some View {
        InspectorRow(label: title) {
            Menu {
                ForEach(Array(Value.allCases), id: \.self) { option in
                    Button {
                        selection = option
                    } label: {
                        if option == selection {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                InspectorMenuLabel {
                    Text(selection.title)
                }
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
        }
    }
}

/// A labelled on/off switch.
struct ToggleField: View {
    let title: String
    @Binding var isOn: Bool
    /// Tooltip saying what the switch does, for the ones the label alone doesn't explain.
    var help: String? = nil

    var body: some View {
        let row = InspectorRow(label: title) {
            HStack(spacing: 8) {
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .stCheckboxToggleStyle()
                    .controlSize(.small)

                Text(isOn ? "On" : "Off")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        if let help {
            row.help(help)
        } else {
            row
        }
    }
}
