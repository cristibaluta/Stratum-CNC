//
//  CADModel.swift
//  Stratum CNC
//
//  The state of the 2D CAD screen: what its canvas shows, the drawing tool picked in the title bar,
//  and the StratumCAD session that holds the drawing. Like the demo's model, it is the only thing
//  that talks to the session: every click ends up as command text sent to `session.execute`, and
//  the rubber band while drawing comes from `session.preview`.
//

import SwiftUI
import StratumCAD

/// One command that was sent to the session, from the command line or from a tool, with what the session said about it.
struct CADHistoryEntry: Identifiable {

    let id = UUID()
    let command: String
    let succeeded: Bool
    let messages: [CommandMessage]
    /// Which step of the drawing this command made (counting from 0), or nil for a command that is
    /// not one: it failed, changed nothing or only set a parameter. The history is a timeline: the
    /// steps from `CADModel.timelineIndex` on are undone, and not drawn.
    var stepNumber: Int?
}

/// Shows the cursor position. Only the view that reads it redraws when the mouse moves.
@MainActor
final class CADCursorReadout: ObservableObject {

    @Published var point: SIMD2<Double>?
    /// What the Select tool is about to take, as one line ("Window: 3 objects"). Nil when there is nothing to say.
    @Published var pick: String?

    var text: String {
        guard let point else {
            return "X –   Y –"
        }
        return "X \(CADText.format(point.x))   Y \(CADText.format(point.y))"
    }
}

/// Hands the rubber band straight to the canvas, without going through SwiftUI.
/// The canvas sets `handler` when it is created.
@MainActor
final class CADPreviewChannel {

    var handler: (([CADLineBatch]) -> Void)?
}

@MainActor
final class CADModel: ObservableObject {

    /// The drawing.
    let session = CADSession()
    let readout = CADCursorReadout()
    let previewChannel = CADPreviewChannel()
    /// Zoom of the canvas, for the 100% button.
    let zoomModel = CanvasZoomModel()

    /// Everything that was done to the drawing, in the order it happened: every command sent (the ones
    /// that failed too, so they can be recalled), and `undoToken` / `redoToken` for each undo and redo
    /// that worked. Played again on an empty drawing it makes the same drawing with the same IDs and the
    /// same undo and redo steps, which is how the history comes back when a project is opened (see
    /// `restore`). The IDs are the reason undo and redo are in it: an ID handed out for a step that was
    /// undone is never handed out again, so leaving the undone steps out would number the objects
    /// differently. Unlike `history`, it is never cut short.
    private var log: [String] = []
    private static let undoToken = "UNDO"
    private static let redoToken = "REDO"
    /// How many steps of the timeline are drawn: the drawing is what the steps before this index made.
    /// Undo moves it back and redo forward, and neither adds anything to the history. A new step
    /// while it is behind the end drops the steps after it.
    @Published private(set) var timelineIndex = 0
    /// A command worked since the project files were last written.
    private(set) var needsSaving = false
    /// Called when a command worked, so the project can count itself as having unsaved changes.
    var onChanged: (() -> Void)?
    /// The drawing as of the last refresh, for writing the file without waiting for the session.
    private var latestDocument: CAD.Document?
    /// The global parameters as of the last refresh, for the same reason.
    private var latestParameters: CAD.GlobalParameters?
    /// A command worked and the drawing has not been refreshed since: `latestDocument` is behind.
    private var isDocumentStale = false
    private var isRestoring = false

    /// The layers the person switched off in the legend.
    @Published var hiddenLayers: Set<CanvasLayer> = []

    /// Changing this value puts the camera back to the start view.
    @Published private(set) var resetViewToken = 0

    /// The layers the canvas has, in the order the legend lists them.
    let layers: [CanvasLayer] = [.background]

    // What the canvas draws.
    @Published private(set) var documentBatches: [CADLineBatch] = []
    @Published private(set) var documentRevision = 0
    /// The drawing as of the last refresh, without the sizes of the objects.
    private var drawingBatches: [CADLineBatch] = []
    /// The sizes of the objects (`showsDimensions`), laid out for the zoom `dimensionsPixelSize`.
    private var objectDimensionBatches: [CADLineBatch] = []
    private var dimensionsPixelSize = 0.0
    /// Lays the sizes out again once the zoom has stopped changing for a moment.
    private var dimensionsTask: Task<Void, Never>?
    @Published private(set) var errorMessage: String?
    /// Every command sent so far, oldest first. The command line shows it in its expanded view.
    @Published private(set) var history: [CADHistoryEntry] = []
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    /// The global parameters, in the order they were added, for the parameters popover.
    @Published private(set) var parameters: [CADParameterRow] = []

    // The command line.
    /// What the command line shows. The model writes it while a shape tool is used: the command word of the
    /// tool when it is picked, then each point that is clicked. Once the person edits it, or recalls a
    /// command into it, the text is theirs: the canvas previews it as typed (see `typedCommand`) and a
    /// click adds its point to it, until it is sent or cancelled.
    @Published var commandText = ""
    /// True while the command line field has the keyboard, set by the field. Not published: nothing draws from it.
    var commandLineFocused = false
    /// The text that the model last wrote itself. `commandText` being different means it was edited.
    private var mirroredText = ""

    // Drawing with the mouse.
    /// The shape tool picked in the title bar; nil means the mouse only pans and zooms.
    @Published var tool: DrawTool? {
        didSet {
            if let oldValue, oldValue != tool {
                lastTool = .draw(oldValue)
            }
            if tool != oldValue {
                cancelDrawing()
            }
            if tool != nil && selecting {
                selecting = false
            }
            if tool != nil && modifyTool != nil {
                modifyTool = nil
            }
            if tool != nil && constraintTool != nil {
                constraintTool = nil
            }
        }
    }
    /// The modify tool of the title bar. Move, Copy, Rotate, Scale and Mirror work on the selection: with
    /// nothing selected the clicks choose the objects, then the clicks set the points. The others take their objects from the clicks.
    @Published var modifyTool: ModifyTool? {
        didSet {
            guard modifyTool != oldValue else {
                return
            }
            if let oldValue {
                lastTool = .modify(oldValue)
            }
            if modifyTool != nil {
                tool = nil
                selecting = false
                constraintTool = nil
            }
            modifyChoosing = false
            cancelDrawing()
            readout.pick = nil
            Task {
                await refresh()
                updatePreview()
            }
        }
    }
    /// The draw, modify or constraint tool that was in use last, which Escape goes back to from Select.
    private var lastTool: LastTool?

    private enum LastTool {
        case draw(DrawTool)
        case modify(ModifyTool)
        case constraint(ConstraintTool)
    }

    /// The Select tool: a click on an object selects it, a click on empty space starts a rectangle and the
    /// next click ends it. Left to right is a window, right to left is crossing.
    @Published var selecting = false {
        didSet {
            guard selecting != oldValue else {
                return
            }
            if selecting {
                tool = nil
                modifyTool = nil
                constraintTool = nil
            }
            cancelDrawing()
            readout.pick = nil
            Task {
                await refresh()
            }
        }
    }
    /// The tool is asking for objects even though some are selected ("Change objects").
    @Published private(set) var modifyChoosing = false
    /// The base point of a modify tool (the first point of the mirror line), once it was clicked.
    @Published private(set) var modifyBase: ModifyPoint?
    /// The second points of Copy clicked so far, as command text. Move sends its command at the first one.
    @Published private(set) var modifySeconds: [String] = []
    /// The reference point of Scale: its distance from the base point is a factor of 1.
    @Published private(set) var modifyReference: ModifyPoint?
    /// The objects clicked so far by Offset (one) and Fillet and Chamfer (up to two).
    @Published var modifyPicks: [ModifyPick] = []
    @Published var offsetDistance = 10.0
    @Published var filletRadius = 10.0
    /// Chamfer: the distances along the first and the second line.
    @Published var chamferFirst = 8.0
    @Published var chamferSecond = 8.0
    /// The fillet or chamfer being sized (see `CADCornerEdit`), and why it can't be applied.
    @Published var cornerEdit: CornerEdit?
    @Published var cornerError: String?
    /// The handle of it that the mouse is dragging.
    var draggedHandle: CornerEdit.Handle?
    /// Mirror: erase the originals (`E`) instead of keeping them.
    @Published var mirrorErasesOriginals = false
    /// The pattern tools. Changing any of these draws the preview again, as the panel is where they are set.
    /// Rectangular: the rows are stacked along Y and the columns run along X, a negative distance goes the other way.
    @Published var patternRows = 2 {
        didSet {
            updatePreview()
        }
    }
    @Published var patternColumns = 3 {
        didSet {
            updatePreview()
        }
    }
    @Published var patternRowSpacing = 20.0 {
        didSet {
            updatePreview()
        }
    }
    @Published var patternColumnSpacing = 20.0 {
        didSet {
            updatePreview()
        }
    }
    /// Circular: the number of items in all (the original is one), the angle they are spread over (positive is
    /// counter-clockwise) and whether each item turns with its place on the circle.
    @Published var patternCount = 6 {
        didSet {
            updatePreview()
        }
    }
    @Published var patternAngle = 360.0 {
        didSet {
            updatePreview()
        }
    }
    @Published var patternRotatesItems = true {
        didSet {
            updatePreview()
        }
    }
    /// What the next result of the Select tool does to the selection.
    @Published var selectCombine = CAD.SelectionCombine.replace
    @Published private(set) var selection = CAD.Selection()
    /// The first corner of the rectangle being made, once the user clicked on empty space.
    @Published private(set) var selectCorner: SIMD2<Double>?
    /// The points clicked so far for the shape being drawn.
    @Published private(set) var pending: [SIMD2<Double>] = []
    @Published var polygonSides = 6 {
        didSet {
            refreshCommandText()
        }
    }
    @Published var polygonCircumscribed = false {
        didSet {
            refreshCommandText()
        }
    }
    /// The polyline tool: the segments clicked from now on are arcs tangent to the previous segment.
    @Published var polylineArcs = false
    @Published var slotWidth = 10.0
    /// Slot tool: the two clicks are the outermost ends (overall) instead of the arc centers.
    @Published var slotOverall = false {
        didSet {
            refreshCommandText()
        }
    }
    /// The Gear tool: the module, the number of teeth and the options of the gear that the next click draws.
    @Published var gearModule = 2.0 {
        didSet {
            refreshCommandText()
        }
    }
    @Published var gearTeeth = 20 {
        didSet {
            refreshCommandText()
        }
    }
    @Published var gearPressureAngle = 20.0
    @Published var gearShift = 0.0
    @Published var gearBacklash = 0.0
    /// The diameter of the hole in the middle, 0 for none.
    @Published var gearBore = 0.0

    // Constraints (see `CADModel+Constraints.swift`).
    /// The constraint or dimension tool of the title bar. The clicks pick the points and objects it holds.
    @Published var constraintTool: ConstraintTool? {
        didSet {
            guard constraintTool != oldValue else {
                return
            }
            if let oldValue {
                lastTool = .constraint(oldValue)
            }
            if constraintTool != nil {
                tool = nil
                modifyTool = nil
                selecting = false
            }
            cancelDrawing()
            readout.pick = nil
        }
    }
    /// The points and objects clicked so far by the constraint tool.
    @Published var constraintPicks: [ConstraintPick] = []
    /// Why the last click of the constraint tool was not taken.
    @Published var constraintError: String?
    /// The legend's option: the badges and dimensions of the constraints, and the geometry they hold completely in green.
    @Published var showsConstraints = true {
        didSet {
            Task {
                await refresh()
            }
        }
    }
    /// The badges over the canvas, as of the last refresh.
    @Published var constraintMarks: [ConstraintMark] = []
    /// The legend's option: the sizes of the drawn objects (the length of a line, the diameter of a circle, the
    /// radius of an arc). The shape being drawn always shows its sizes, whatever this is.
    @Published var showsDimensions = false {
        didSet {
            guard showsDimensions != oldValue else {
                return
            }
            Task {
                await updateObjectDimensions()
            }
        }
    }
    /// The constraints picked by clicking their badges. Delete removes them.
    @Published var selectedConstraints: Set<CAD.ID> = []
    /// The constraints a refused constraint was in conflict with, in red until the next command.
    @Published var conflictingConstraints: Set<CAD.ID> = []
    /// The dimension whose value is being typed.
    @Published var editingDimension: CAD.ID?
    /// The degrees of freedom left in the drawing, nil while it has no constraints.
    @Published var degreesOfFreedom: Int?
    /// Drawing commands add the constraints their input implies (`INFER`).
    @Published var infersConstraints = false
    /// The constraints of the drawing as of the last refresh, for the value editor.
    var latestConstraints: [CAD.ID: CAD.Constraint] = [:]
    var constraintHoverGeneration = 0

    /// The pick distance of the selecting and the modify tools, in screen points.
    static let pickAperture = CAD.defaultPickAperture
    /// Model units per screen point, reported by the canvas. Picking and snapping need it to turn
    /// the distances in pixels into model units.
    var viewPixelSize = 0.2
    /// Snapping, the legend's option: the points of the shape tools and of the modify tools go to the
    /// ends, middles, centers... of the objects already drawn.
    @Published var snapsToObjects = true
    /// The kinds of snap that are on, the gear of the legend's option.
    @Published var snapKinds = Set(CAD.SnapKind.allCases)
    /// Alignment tracking: with the cursor resting on a snap point (a circle's center, an end...) that
    /// point is tracked, and its horizontal and vertical lines snap the cursor, like AutoCAD's object
    /// snap tracking. The last point clicked is always tracked. Part of snapping, so it needs `snapsToObjects`.
    @Published var snapTracking = true
    /// Grid snapping: a cursor close to an intersection of the grid lines on screen goes to it. Object points
    /// and alignment crossings win over it. Part of snapping, so it needs `snapsToObjects`.
    @Published var snapsToGrid = false
    /// The snap points the cursor rested on: tracked until the shape is finished or cancelled.
    private var trackedPoints: [SIMD2<Double>] = []
    /// The snap point the cursor is resting on, and the wait that tracks it when the cursor stays.
    private var dwellPoint: SIMD2<Double>?
    private var dwellTask: Task<Void, Never>?
    /// The snaps that are a point of an object. The cursor resting on one tracks it, and one wins over
    /// the alignment lines; the others (nearest, tangent, perpendicular) give way to them.
    private static let trackableKinds: Set<CAD.SnapKind> = [.endpoint, .midpoint, .center, .intersection]
    /// How long the cursor rests on a snap point before it is tracked, in nanoseconds.
    private static let dwellTime: UInt64 = 400_000_000
    /// The snap the marker is showing, with the cursor position it was found for. A click close to
    /// that position takes the snap point, so the point drawn is the one the marker showed.
    private var currentSnap: (cursor: SIMD2<Double>, point: SIMD2<Double>)?
    private var pickGeneration = 0

    private var cursor: SIMD2<Double>?
    /// For the polyline tool: whether the segment that ends on each clicked point after the first is an arc.
    private var arcFlags: [Bool] = []
    /// Not published: a new rubber band goes to the canvas directly, so it never redraws the window.
    var previewBatches: [CADLineBatch] = [] {
        didSet {
            previewChannel.handler?(previewBatches)
        }
    }
    /// The rubber band as it is now, for a canvas that has just appeared.
    var currentPreview: [CADLineBatch] {
        previewBatches
    }
    private(set) var generation = 0
    private var previewRunning = false
    private var previewDirty = false

    init() {
        Task {
            await refresh()
        }
    }

    // MARK: - Layers and view

    func isVisible(_ layer: CanvasLayer) -> Bool {
        !hiddenLayers.contains(layer)
    }

    func setVisible(_ layer: CanvasLayer, _ visible: Bool) {
        if visible {
            hiddenLayers.remove(layer)
        } else {
            hiddenLayers.insert(layer)
        }
    }

    func resetView() {
        resetViewToken += 1
    }

    // MARK: - Commands

    /// Sends a command typed in the command line.
    func submit(_ text: String) async {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else {
            return
        }
        cancelDrawing()
        await send(command)
        await refresh()
    }

    // MARK: - Parameters

    /// Adds a global parameter, or changes the one with that name. It is sent as a `PARAM` command, like one
    /// typed in the command line, so it is in the history and comes back with it when the project is opened.
    /// Returns what was wrong with it, or nil when it worked. Unlike the command line this does not
    /// disturb a shape that is being drawn.
    func setParameter(name: String, expression: String) async -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var value = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains(where: { $0.isWhitespace }) else {
            return "A name is letters, digits and underscores, with no spaces"
        }
        guard !value.isEmpty else {
            return "Give \(name) a value: a number, 10mm, 45deg or an expression of other parameters"
        }
        // A value with spaces or parentheses is one argument only inside parentheses
        if value.contains(where: { $0.isWhitespace || $0 == "(" || $0 == ")" }) {
            value = "(" + value + ")"
        }
        return await sendParameterCommand("PARAM \(name) \(value)")
    }

    /// Removes a global parameter that no other parameter uses (`PARAMDEL`). Returns what went wrong, or nil.
    func removeParameter(named name: String) async -> String? {
        await sendParameterCommand("PARAMDEL \(name)")
    }

    private func sendParameterCommand(_ command: String) async -> String? {
        let result = await send(command, showsErrors: false)
        await refresh()
        guard let result, !result.succeeded else {
            return nil
        }
        return result.errorMessage?.text ?? "The parameter was refused"
    }

    /// Return in the command line. A command that was typed or recalled is sent. Text that the model wrote
    /// itself while a shape was being clicked is the same as the Finish button: it sends the shape so far.
    /// The text is read here, when the command runs, and not by the view, so that Return and the Finish
    /// button (which both answer to it) can't send the shape twice.
    func submitCommandLine() async {
        if cornerEdit != nil && typedCommand == nil {
            await applyCornerEdit()
            return
        }
        if let typed = typedCommand {
            await submit(typed)
            return
        }
        if tool == .line || tool == .polyline || tool == .spline {
            await finish()
        }
    }

    func undo() async {
        if cornerEdit != nil {
            cancelCornerEdit()
        }
        await stepBack()
        await refresh()
    }

    func redo() async {
        if cornerEdit != nil {
            cancelCornerEdit()
        }
        await stepForward()
        await refresh()
    }

    /// The name a command line starts with.
    private static func commandName(of command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix { !$0.isWhitespace })
    }

    /// Runs one command and records it in the history. Returns what the session answered, nil for UNDO and REDO.
    /// With `showsErrors` off a refused command is only in the history, not in the red banner over the canvas.
    @discardableResult
    func send(_ command: String, showsErrors: Bool = true) async -> CommandResult? {
        let action = session.registry.command(named: Self.commandName(of: command))?.action

        // UNDO and REDO typed in the command line move along the timeline like the buttons do
        if action == .undo {
            await stepBack()
            return nil
        }
        if action == .redo {
            await stepForward()
            return nil
        }

        let revisionBefore = await session.snapshot().revision
        let result = await session.execute(command)
        log.append(command)
        // A refused constraint names the ones it clashes with; they are shown in red until the next command
        conflictingConstraints = Set(result.conflicts)
        guard result.succeeded else {
            history.append(CADHistoryEntry(command: command, succeeded: false, messages: result.messages))
            trimHistory()
            if showsErrors {
                show(result)
            }
            return result
        }
        errorMessage = nil

        // A command that changed the drawing is a new step: what was undone is gone
        var stepNumber: Int?
        if result.revision != revisionBefore {
            dropUndoneSteps()
            stepNumber = timelineIndex
            timelineIndex += 1
        }
        history.append(CADHistoryEntry(command: command,
                                       succeeded: true,
                                       messages: result.messages,
                                       stepNumber: stepNumber))
        trimHistory()
        didChange()
        return result
    }

    /// Undo: the timeline goes one step back, and the drawing stops there.
    private func stepBack() async {
        let result = await session.undo()
        guard result.succeeded else {
            show(result)
            return
        }
        errorMessage = nil
        timelineIndex -= 1
        log.append(Self.undoToken)
        didChange()
    }

    /// Redo: the timeline goes one step forward.
    private func stepForward() async {
        let result = await session.redo()
        guard result.succeeded else {
            show(result)
            return
        }
        errorMessage = nil
        timelineIndex += 1
        log.append(Self.redoToken)
        didChange()
    }

    /// The steps from the index on were undone, and a new step replaces them.
    private func dropUndoneSteps() {
        history.removeAll { ($0.stepNumber ?? -1) >= timelineIndex }
    }

    private func trimHistory() {
        if history.count > 500 {
            history.removeFirst(history.count - 500)
        }
    }

    /// The drawing changed: the project has something to save.
    private func didChange() {
        guard !isRestoring else {
            return
        }
        needsSaving = true
        isDocumentStale = true
        onChanged?()
    }

    private func show(_ result: CommandResult) {
        let message = result.errorMessage ?? result.messages.first
        var text = message?.text ?? "The command failed"
        if let range = message?.range {
            text += " (column \(range.lowerBound + 1))"
        }
        errorMessage = text
    }

    /// Redraws the document from a fresh snapshot.
    func refresh() async {
        let snapshot = await session.snapshot()
        let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize, origin: .zero)
        var batches = CADDraw.lineBatches(from: batch)
        // The constraints: the geometry they hold completely, the dimension lines and the badges
        batches += await refreshConstraints(in: snapshot)
        // The selected objects are drawn again over the document, in blue
        selection = selection.pruned(in: snapshot.document)
        if !selection.isEmpty {
            let selected = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize,
                                                origin: .zero,
                                                entities: selection.ids)
            batches += CADDraw.lineBatches(from: selected, color: CADOverlay.selectedColor,
                                           lineWidth: CADDraw.selectedLineWidth)
        }
        drawingBatches = batches
        objectDimensionBatches = objectDimensions(in: snapshot)
        publishDocument()
        latestDocument = snapshot.document
        isDocumentStale = false
        canUndo = await session.canUndo
        canRedo = await session.canRedo
        let global = await session.globalParameters
        latestParameters = global
        parameters = global.all.map { CADParameterRow(parameter: $0, quantity: global.value(of: $0.name)) }
    }

    /// Hands the canvas the drawing with the sizes of the objects over it.
    private func publishDocument() {
        documentBatches = drawingBatches + objectDimensionBatches
        documentRevision += 1
    }

    /// The sizes of the drawn objects at the current zoom, or nothing with the legend's option off. Their text
    /// and arrows keep their size on screen, so they are laid out for the zoom.
    private func objectDimensions(in snapshot: CAD.Snapshot) -> [CADLineBatch] {
        guard showsDimensions else {
            return []
        }
        dimensionsPixelSize = viewPixelSize
        let context = CAD.LiveDimensionContext(style: .standard,
                                               pixelSize: viewPixelSize,
                                               units: snapshot.document.header.units)
        let batch = snapshot.objectDimensionBatch(context: context)
        return CADDraw.dimensionBatches(from: batch, color: CADDraw.objectDimensionColor)
    }

    /// Lays out the sizes of the objects again (the option or the zoom changed), without redrawing the rest.
    func updateObjectDimensions() async {
        let snapshot = await session.snapshot()
        objectDimensionBatches = objectDimensions(in: snapshot)
        publishDocument()
    }

    // MARK: - Saving and loading

    /// The drawing as the library's native JSON file text, or nil before it has been read.
    func documentJSON() throws -> String? {
        guard let latestDocument else {
            return nil
        }
        return try CAD.JSON.encode(latestDocument)
    }

    /// The drawing as it is now, for CAM. Nil before the drawing has been read.
    func currentDocument() async -> CAD.Document? {
        if isDocumentStale {
            await refresh()
        }
        return latestDocument
    }

    /// True when there is at least one global parameter.
    var hasParameters: Bool {
        !(latestParameters?.isEmpty ?? true)
    }

    /// The global parameters as the text of the parameters file, made by the library: every name with its
    /// whole expression. Nil before the first refresh.
    func parametersJSON() -> String? {
        guard let latestParameters else {
            return nil
        }
        return CAD.JSON.encode(latestParameters)
    }

    /// Checks that the text is a parameters file that the library accepts. Throws what is wrong with it.
    /// True when the text of a drawing file has something drawn in it.
    static func hasDrawing(json: String) -> Bool {
        guard let document = try? CAD.JSON.decode(json) else {
            return false
        }
        return !document.modelSpace.entities.isEmpty || !document.modelSpace.points.isEmpty
    }

    static func checkParameters(json: String) throws {
        _ = try CAD.JSON.decodeParameters(json)
    }

    /// Gives the library the parameters of a parameters file, when there is no drawing to restore. Throws, and
    /// changes nothing, when the file can't be read.
    func loadParameters(json: String) async throws {
        try await session.loadParameters(json: json)
        await refresh()
    }

    /// The log and the timeline index, as the text of the history file.
    func historyData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(CADHistoryFile(index: timelineIndex, commands: log))
    }

    /// The files were written. A command that came after the drawing was read still needs saving.
    func markSaved() {
        if !isDocumentStale {
            needsSaving = false
        }
    }

    /// Opens a saved drawing, with its history. The commands saved with it are sent to an empty drawing
    /// one by one, the way they were first, so the history list, the undo and redo steps and the timeline
    /// come back.
    ///
    /// The saved parameters (the text of the parameters file, if there is one) are given back to the library
    /// once the history is replayed. The replay starts without parameters, since the commands in the history
    /// that set them (`PARAM`) are replayed in their place and give the commands after them the values they
    /// had; at the end the file's parameters replace the replayed ones.
    ///
    /// If the replay does not make the saved drawing (the file was edited, or the library changed what a
    /// command does), the drawing opens as it was saved, without undo and redo, but the commands are
    /// still in the history, so they can be recalled from the command line. Throws, and changes nothing,
    /// when the file can't be read.
    func restore(documentJSON: String, commands: [String], index: Int, parametersJSON: String?) async throws {
        let saved = try CAD.JSON.decode(documentJSON)

        isRestoring = true
        defer {
            isRestoring = false
        }
        cancelDrawing()
        resetHistory()

        var restored = false
        if !commands.isEmpty {
            try await session.load(CAD.Document())
            await session.setParameters(CAD.GlobalParameters())
            for command in commands {
                await send(command)
            }
            let replayed = try? await session.save()
            restored = timelineIndex == index && replayed == documentJSON
        }
        if !restored {
            try await session.load(saved)
            resetHistory()
            for command in commands where command != Self.undoToken && command != Self.redoToken {
                history.append(CADHistoryEntry(command: command, succeeded: true, messages: []))
                log.append(command)
            }
            trimHistory()
            print("CAD history: replaying \(commands.count) commands did not make drawing.json, so the drawing opened without undo steps")
        }
        // The parameters file has the last word: the replay made the parameters that the commands set, and
        // the file is what was saved
        if let parametersJSON {
            do {
                try await session.loadParameters(json: parametersJSON)
            } catch {
                print("CAD parameters: the parameters file was not used: \(error)")
            }
        }
        needsSaving = false
        await refresh()
    }

    private func resetHistory() {
        history = []
        log = []
        timelineIndex = 0
        errorMessage = nil
    }

    // MARK: - Drawing with the mouse

    func hover(_ point: SIMD2<Double>?) {
        cursor = point
        readout.point = point
        if let constraintTool {
            updateConstraintHover(constraintTool, at: point)
            return
        }
        if selecting || modifyChoosingObjects {
            updateSelectHover()
        } else {
            updatePreview()
        }
    }

    func click(_ rawPoint: SIMD2<Double>) {
        if selecting {
            clickSelect(rawPoint)
            return
        }
        if let modifyTool {
            // While a corner is sized, the mouse only drags its handles and moves the view
            guard cornerEdit == nil else {
                return
            }
            clickModify(modifyTool, rawPoint)
            return
        }
        if let constraintTool {
            clickConstraint(constraintTool, rawPoint)
            return
        }
        guard let tool else {
            // Panning: a click that did not drag deselects
            if !selection.isEmpty {
                clearSelection()
            }
            selectedConstraints = []
            return
        }
        let point = snappedPoint(for: rawPoint)
        if let last = pending.last, last.distance(to: point) < 1e-9 {
            return
        }
        // The person typed (or recalled) a command: the click adds its point to their text, and Return sends it
        if let typed = typedCommand {
            commandText = typed + " " + CADText.format(point) + " "
            pending.append(point)
            updatePreview()
            return
        }
        if tool == .polyline && !pending.isEmpty {
            arcFlags.append(polylineArcs)
        }
        pending.append(point)

        // A point is complete after one click, an arc after three, the other shapes after two;
        // a line, polyline or spline goes on until it is finished.
        if tool.clicksNeeded > 0 && pending.count == tool.clicksNeeded {
            guard let command = shapeCommand(tool, pending) else {
                pending.removeLast()
                return
            }
            cancelDrawing()
            Task {
                await send(command)
                await refresh()
            }
            return
        }
        setCommandText(writtenCommandText())
        updatePreview()
    }

    /// Sends the points clicked so far as one LINE, PLINE or SPLINE command, which is one undo step.
    /// With `close`, the last segment goes back to the first point. Only the line, polyline and spline tools use this.
    func finish(close: Bool = false) async {
        if let modifyTool {
            await finishModify(modifyTool)
            return
        }
        if let constraintTool {
            // A right click starts the constraint again
            cancelDrawing()
            updateConstraintHover(constraintTool, at: cursor)
            return
        }
        guard tool == .line || tool == .polyline || tool == .spline, pending.count >= 2 else {
            cancelDrawing()
            return
        }
        var command: String
        if tool == .polyline {
            command = CADText.plineCommand(pending, arcs: arcFlags)
        } else if tool == .spline {
            command = CADText.splineCommand(pending)
        } else {
            command = CADText.lineCommand(pending)
        }
        if close && pending.count >= 3 {
            command += " C"
        }
        cancelDrawing()
        await send(command)
        await refresh()
    }

    // MARK: - The text of the command line

    /// The command line text when the person changed it: nil while it is the one the model wrote.
    private var typedCommand: String? {
        let typed = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        let written = mirroredText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, typed != written else {
            return nil
        }
        return typed
    }

    /// True while the command line holds text of the person's own, which Cancel then throws away.
    var isTypingCommand: Bool {
        typedCommand != nil
    }

    /// The command line changed: show what it would draw.
    func commandTextChanged() {
        updatePreview()
    }

    private func setCommandText(_ text: String) {
        mirroredText = text
        commandText = text
    }

    /// A setting of the panel changed: the text that the model wrote follows it, the person's own text does not.
    private func refreshCommandText() {
        if typedCommand == nil {
            setCommandText(writtenCommandText())
        }
    }

    /// The command line as the picked tool and the clicks so far would have typed it, each word and point
    /// followed by a space, ready for the next one.
    private func writtenCommandText() -> String {
        guard let tool else {
            return ""
        }
        var points = ""
        for point in pending {
            points += CADText.format(point) + " "
        }
        switch tool {
        case .line, .rectangle, .circle, .spline:
            return tool.command + " " + points
        case .polyline:
            if pending.count >= 2 {
                return CADText.plineCommand(pending, arcs: arcFlags) + " "
            }
            return "PLINE " + points
        case .polygon:
            var text = "POLYGON \(polygonSides) "
            if let first = pending.first {
                text += CADText.format(first) + (polygonCircumscribed ? " C " : " I ")
            }
            return text
        case .slot:
            let type = slotOverall ? "O" : "C"
            return "SLOT \(type) " + points
        case .gear:
            return "GEAR \(CADText.format(gearModule)) \(gearTeeth) "
        case .point:
            return "POINT "
        case .arcThreePoints:
            return "ARC " + points
        case .arcStartCenterEnd:
            var text = "ARC "
            if pending.count > 0 {
                text += CADText.format(pending[0]) + " "
            }
            if pending.count > 1 {
                text += "C " + CADText.format(pending[1]) + " "
            }
            return text
        case .arcCenterStartEnd:
            return "ARC C " + points
        }
    }

    /// Escape. The first press drops what is being done (the points of a shape, a selection rectangle,
    /// the picks of a tool, typed text). With nothing to drop it switches to Select, and from Select back
    /// to the tool used last.
    func escape() {
        if cornerEdit != nil {
            cancelCornerEdit()
        } else if isActionInProgress {
            cancelDrawing()
            if let constraintTool {
                updateConstraintHover(constraintTool, at: cursor)
            }
        } else if selecting {
            selectLastTool()
        } else {
            selecting = true
        }
    }

    private var isActionInProgress: Bool {
        !pending.isEmpty || modifyInProgress || !constraintPicks.isEmpty || isTypingCommand
    }

    /// Each of these turns Select off. With no tool used yet, Select stays on.
    private func selectLastTool() {
        switch lastTool {
        case .draw(let last)?: tool = last
        case .modify(let last)?: modifyTool = last
        case .constraint(let last)?: constraintTool = last
        case nil: break
        }
    }

    func cancelDrawing() {
        generation += 1
        trackedPoints = []
        trackDwell(on: nil)
        selectCorner = nil
        pending = []
        arcFlags = []
        modifyBase = nil
        modifySeconds = []
        modifyReference = nil
        modifyPicks = []
        cornerEdit = nil
        cornerError = nil
        draggedHandle = nil
        constraintPicks = []
        constraintError = nil
        previewBatches = []
        setCommandText(writtenCommandText())
    }

    /// The command that draws a shape from its clicked points, or nil when they make no shape
    /// (a rectangle with no width or height, a polygon with no size).
    private func shapeCommand(_ tool: DrawTool, _ points: [SIMD2<Double>]) -> String? {
        switch tool {
        case .line:
            return points.count >= 2 ? CADText.lineCommand(points) : nil
        case .polyline:
            guard points.count >= 2 else {
                return nil
            }
            // While drawing, the last point is the cursor, whose segment follows the toggle.
            var flags = arcFlags
            while flags.count < points.count - 1 {
                flags.append(polylineArcs)
            }
            return CADText.plineCommand(points, arcs: flags)
        case .rectangle:
            guard points.count == 2 else {
                return nil
            }
            let a = points[0]
            let b = points[1]
            guard abs(a.x - b.x) > 1e-9, abs(a.y - b.y) > 1e-9 else {
                return nil
            }
            return "RECTANG \(CADText.format(a)) \(CADText.format(b))"
        case .polygon:
            guard points.count == 2, polygonSides >= 3 else {
                return nil
            }
            // The second click is the radius point: a corner, or the middle of a side when circumscribed.
            guard points[0].distance(to: points[1]) > 0.001 else {
                return nil
            }
            let mode = polygonCircumscribed ? "C" : "I"
            return "POLYGON \(polygonSides) \(CADText.format(points[0])) \(mode) \(CADText.format(points[1]))"
        case .slot:
            guard points.count == 2, points[0].distance(to: points[1]) > 0.001 else {
                return nil
            }
            let type = slotOverall ? "O" : "C"
            return "SLOT \(type) \(CADText.format(points[0])) \(CADText.format(points[1])) \(CADText.format(slotWidth))"
        case .gear:
            guard points.count == 1, gearModule > 0, gearTeeth >= 6 else {
                return nil
            }
            var command = "GEAR \(CADText.format(gearModule)) \(gearTeeth) \(CADText.format(points[0]))"
            if abs(gearPressureAngle - 20) > 1e-9 {
                command += " PA \(CADText.format(gearPressureAngle))"
            }
            if abs(gearShift) > 1e-9 {
                command += " X \(CADText.format(gearShift))"
            }
            if gearBacklash > 1e-9 {
                command += " BACKLASH \(CADText.format(gearBacklash))"
            }
            if gearBore > 1e-9 {
                command += " BORE \(CADText.format(gearBore))"
            }
            return command
        case .spline:
            return points.count >= 2 ? CADText.splineCommand(points) : nil
        case .point:
            guard points.count == 1 else {
                return nil
            }
            return "POINT " + CADText.format(points[0])
        case .circle:
            guard points.count == 2 else {
                return nil
            }
            let radius = points[0].distance(to: points[1])
            guard radius > 0.001 else {
                return nil
            }
            return "CIRCLE \(CADText.format(points[0])) \(CADText.format(radius))"
        case .arcThreePoints, .arcStartCenterEnd, .arcCenterStartEnd:
            // With two points so far the rubber band is the line to the cursor.
            if points.count == 2 {
                return CADText.lineCommand(points)
            }
            guard points.count == 3 else {
                return nil
            }
            return CADText.arcCommand(tool, points)
        }
    }

    /// The snap point the marker showed for a click at `raw`, or `raw` itself without one.
    private func snappedPoint(for raw: SIMD2<Double>) -> SIMD2<Double> {
        if snapsToObjects, let currentSnap, currentSnap.cursor.distance(to: raw) < viewPixelSize * 4 {
            return currentSnap.point
        }
        // A click that came before the preview had its snap still lands on the grid
        if snapsToObjects, snapsToGrid, let onGrid = gridPoint(for: raw, aligned: nil) {
            return onGrid
        }
        return raw
    }

    /// The zoom changed, maybe with the mouse at rest: the grid and the markers' size follow it.
    func zoomChanged(pixelSize: Double) {
        guard abs(pixelSize - viewPixelSize) > viewPixelSize * 1e-4 else {
            return
        }
        viewPixelSize = pixelSize
        // The sizes of the objects keep their size on screen: laid out again once the zoom settles
        if showsDimensions && abs(pixelSize - dimensionsPixelSize) > dimensionsPixelSize * 0.01 {
            dimensionsTask?.cancel()
            dimensionsTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 40_000_000)
                guard !Task.isCancelled, let self else {
                    return
                }
                await self.updateObjectDimensions()
            }
        }
        // Only a tool in use has markers to redraw; the selection's hover is left alone
        if !selecting && !modifyChoosingObjects && (tool != nil || modifyTool != nil) {
            updatePreview()
        }
    }

    /// Whether grid snapping decides where the cursor goes, given the object snap and the alignment
    /// found there. Only `nearest` gives way to the grid; the other object snaps stay ahead of it.
    private func gridWins(over kind: CAD.SnapKind?, aligned: CAD.TrackingResult?) -> Bool {
        guard snapsToGrid else {
            return false
        }
        if let kind, CADModel.trackableKinds.contains(kind) {
            return false
        }
        if let aligned {
            // A crossing fixes both coordinates; one line in the open leaves one for the grid
            return aligned.lines.count == 1 && aligned.entity == nil
        }
        return kind == nil || kind == .nearest
    }

    /// The grid intersection the cursor is close enough to snap to, or nil when it is near none.
    /// On an alignment line, the coordinate the line fixes is kept, and only the other one has to
    /// be close to a grid line.
    private func gridPoint(for cursor: SIMD2<Double>, aligned: CAD.TrackingResult?) -> SIMD2<Double>? {
        let grid = CADGrid(pixelSize: viewPixelSize)
        var point = grid.nearest(to: cursor)
        var reached = cursor
        if let line = aligned?.lines.first {
            switch line.axis {
            case .vertical:
                point.x = line.origin.x
                reached.x = line.origin.x
            case .horizontal:
                point.y = line.origin.y
                reached.y = line.origin.y
            }
        }
        guard reached.distance(to: point) <= grid.snapRadius(pixelSize: viewPixelSize) else {
            return nil
        }
        return point
    }

    /// The cursor rests on `point` (a snap point that can be tracked), or on none (nil). When it stays on
    /// the same point for `dwellTime`, the point is tracked, and the preview is drawn again with its lines.
    private func trackDwell(on point: SIMD2<Double>?) {
        guard point != dwellPoint else {
            return
        }
        dwellTask?.cancel()
        dwellTask = nil
        dwellPoint = point
        guard let point, !trackedPoints.contains(where: { $0.distance(to: point) < 1e-9 }) else {
            return
        }
        dwellTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: CADModel.dwellTime)
            guard !Task.isCancelled, let self else {
                return
            }
            self.track(point)
        }
    }

    private func track(_ point: SIMD2<Double>) {
        let isPickingPoints = tool != nil || (modifyTool?.usesSelection == true && !modifyChoosingObjects)
        guard snapsToObjects, snapTracking, isPickingPoints else {
            return
        }
        trackedPoints.append(point)
        if trackedPoints.count > 6 {
            trackedPoints.removeFirst()
        }
        updatePreview()
    }

    /// The rubber band: the command with the cursor as its last point, drawn by `preview`.
    /// While one preview is being computed, newer mouse moves are not queued one by one: when it
    /// finishes, only the latest cursor position is used.
    func updatePreview() {
        previewDirty = true
        guard !previewRunning else {
            return
        }
        previewRunning = true
        Task {
            while previewDirty {
                previewDirty = false
                let token = generation
                let typed = typedCommand
                if let modifyTool {
                    if let typed {
                        await previewTyped(typed, cursor: nil, marker: [], token: token)
                    } else {
                        await previewModify(modifyTool, token: token)
                    }
                    continue
                }
                currentSnap = nil
                guard let tool, let rawCursor = cursor else {
                    if let typed {
                        await previewTyped(typed, cursor: nil, marker: [], token: token)
                    } else {
                        previewBatches = []
                    }
                    continue
                }

                // The point the next click would give: the snap under the cursor, if there is one
                var target = rawCursor
                var marker: [CADLineBatch] = []
                if snapsToObjects {
                    let pixelSize = viewPixelSize
                    let aperture = CAD.defaultSnapAperture * pixelSize
                    let size = aperture * 0.4
                    let snapshot = await session.snapshot()
                    let best = snapshot.snap(at: rawCursor, pixelSize: pixelSize, from: pending.last, kinds: snapKinds)
                    // The alignment lines go on near a shape: where one crosses the shape the cursor snaps there
                    let aligned = snapTracking
                        ? snapshot.trackingSnap(at: rawCursor,
                                                pixelSize: pixelSize,
                                                origins: trackedPoints + (pending.last.map { [$0] } ?? []))
                        : nil
                    guard token == generation else {
                        continue
                    }
                    var solid: [CADVertex] = []
                    var dashed: [CADVertex] = []
                    if gridWins(over: best?.kind, aligned: aligned),
                       let onGrid = gridPoint(for: rawCursor, aligned: aligned) {
                        trackDwell(on: nil)
                        target = onGrid
                        currentSnap = (cursor: rawCursor, point: target)
                        solid += CADOverlay.crossVertices(center: target, size: size, color: CADOverlay.snapColor)
                        for line in aligned?.lines ?? [] {
                            dashed += CADOverlay.dashedSegmentVertices(from: line.origin,
                                                                       to: target,
                                                                       color: CADOverlay.trackingColor)
                        }
                    } else if let best, aligned == nil || CADModel.trackableKinds.contains(best.kind) {
                        // A point of an object wins over the alignment, and resting on it tracks it. The
                        // weaker snaps (nearest, tangent, perpendicular) give way to an alignment.
                        target = best.point
                        currentSnap = (cursor: rawCursor, point: best.point)
                        solid += CADOverlay.snapMarkerVertices(kind: best.kind,
                                                               at: best.point,
                                                               size: size,
                                                               color: CADOverlay.snapColor)
                        trackDwell(on: snapTracking && CADModel.trackableKinds.contains(best.kind) ? best.point : nil)
                    } else {
                        trackDwell(on: nil)
                        if let hit = aligned {
                            target = hit.point
                            currentSnap = (cursor: rawCursor, point: hit.point)
                            solid += CADOverlay.snapMarkerVertices(kind: .intersection,
                                                                   at: hit.point,
                                                                   size: size,
                                                                   color: CADOverlay.trackingColor)
                            for line in hit.lines {
                                dashed += CADOverlay.dashedSegmentVertices(from: line.origin,
                                                                           to: hit.point,
                                                                           color: CADOverlay.trackingColor)
                            }
                        }
                    }
                    // The tracked points, each with a small cross
                    if snapTracking {
                        for point in trackedPoints {
                            solid += CADOverlay.crossVertices(center: point, size: size * 0.6, color: CADOverlay.trackingColor)
                        }
                    }
                    marker = [CADOverlay.batch(solid),
                              CADOverlay.batch(dashed, isDashed: true, dashLength: Float(pixelSize * 6))]
                        .compactMap { $0 }
                }

                // A command typed in the line is drawn as it is, or with the cursor as its next point
                if let typed {
                    await previewTyped(typed, cursor: target, marker: marker, token: token)
                    continue
                }

                guard !pending.isEmpty || tool == .point || tool == .gear,
                      let command = shapeCommand(tool, pending + [target]) else {
                    previewBatches = marker
                    continue
                }
                let result = await session.preview(command,
                                                   pixelSize: CADDraw.flattenPixelSize,
                                                   dimensionPixelSize: viewPixelSize)
                guard token == generation else {
                    continue
                }
                let rubberBand = result.succeeded
                    ? CADDraw.lineBatches(from: result.batch, color: CADDraw.previewColor)
                        + CADDraw.dimensionBatches(from: result.liveDimensionBatch, color: CADDraw.liveDimensionColor)
                    : []
                previewBatches = rubberBand + marker
            }
            previewRunning = false
        }
    }

    /// The preview of a command that was typed in the command line: the command as it is when that works,
    /// otherwise with the cursor added as its last point (a line that has its first point typed follows the
    /// mouse), otherwise nothing but the snap marker.
    private func previewTyped(_ typed: String,
                              cursor: SIMD2<Double>?,
                              marker: [CADLineBatch],
                              token: Int) async {
        var candidates = [typed]
        if let cursor {
            candidates.append(typed + " " + CADText.format(cursor))
        }
        for candidate in candidates {
            let result = await session.preview(candidate,
                                               pixelSize: CADDraw.flattenPixelSize,
                                               dimensionPixelSize: viewPixelSize)
            guard token == generation else {
                return
            }
            if result.succeeded {
                previewBatches = CADDraw.lineBatches(from: result.batch, color: CADDraw.previewColor)
                    + CADDraw.dimensionBatches(from: result.liveDimensionBatch, color: CADDraw.liveDimensionColor)
                    + marker
                return
            }
        }
        previewBatches = marker
    }

    // MARK: - Selecting and the modify tools

    /// True while a tool that works on the selection is waiting for the objects: nothing is selected, or
    /// "Change objects" was pressed.
    var modifyChoosingObjects: Bool {
        guard let modifyTool, modifyTool.usesSelection else {
            return false
        }
        return selection.isEmpty || modifyChoosing
    }
    /// True once the modify tool has something that Cancel would throw away.
    var modifyInProgress: Bool {
        modifyBase != nil || selectCorner != nil || !modifyPicks.isEmpty
    }
    /// What the modify tool wants next.
    var modifyHint: String {
        guard let modifyTool else {
            return ""
        }
        if cornerEdit != nil {
            return "Drag the green handle or type a size | OK or Return to apply"
        }
        if modifyChoosingObjects {
            return "Click objects to add or remove them, or two corners for a box | Return when done"
        }
        switch modifyTool {
        case .move, .copy, .rotate, .scale, .mirror:
            if modifyBase == nil {
                return modifyTool == .mirror
                    ? "Click the first point of the mirror line (it snaps to ends, middles and centers)"
                    : "Click the base point (it snaps to ends, middles and centers)"
            }
            switch modifyTool {
            case .copy:
                return modifySeconds.isEmpty
                    ? "Click the second point of the first copy"
                    : "Click another second point | Right-click or Return to finish"
            case .rotate:
                return "Click a point: the angle is the direction from the base point"
            case .scale:
                return modifyReference == nil
                    ? "Click a reference point: its distance from the base point is a factor of 1"
                    : "Click the new distance: the factor is that distance over the reference"
            case .mirror:
                return "Click the second point of the mirror line"
            default:
                return "Click the second point"
            }
        case .rectangularPattern:
            return "Set the rows, the columns and the distances in the panel | Return to apply"
        case .circularPattern:
            return modifyBase == nil
                ? "Click the center of the pattern (it snaps to ends, middles and centers)"
                : "Set the items and the angle in the panel | Click again to move the center | Return to apply"
        case .offset:
            return modifyPicks.isEmpty
                ? "Click the object to offset (the distance is set in the panel)"
                : "Click the side to offset to"
        case .trim:
            return selection.isEmpty
                ? "Click the part to cut away | every drawn object is an edge (select objects to name the edges)"
                : "Click the part to cut away | the selected objects are the edges"
        case .extend:
            return selection.isEmpty
                ? "Click near the end to extend | every drawn object is an edge (select objects to name the edges)"
                : "Click near the end to extend | the selected objects are the edges"
        case .fillet, .chamfer:
            return modifyPicks.isEmpty
                ? "Click the first line, on the part that stays"
                : "Click the second line, on the part that stays"
        }
    }
    /// The object a click would select, in cyan.
    private func updatePickHover() {
        pickGeneration += 1
        let token = pickGeneration
        guard let cursor else {
            previewBatches = []
            return
        }
        let pixelSize = viewPixelSize
        Task {
            let snapshot = await session.snapshot()
            guard token == pickGeneration else {
                return
            }
            var batches: [CADLineBatch] = []
            let hits = snapshot.pickCandidates(at: cursor,
                                               aperture: CADModel.pickAperture,
                                               pixelSize: pixelSize)
            if let hit = hits.first {
                let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize,
                                                 origin: .zero,
                                                 entities: [hit.entity])
                batches += CADDraw.lineBatches(from: batch, color: CADOverlay.pickColor)
            }
            previewBatches = batches
        }
    }

    private func updateSelectHover() {
        pickGeneration += 1
        let token = pickGeneration
        guard selecting || modifyChoosingObjects, let cursor else {
            previewBatches = []
            readout.pick = nil
            return
        }
        guard let corner = selectCorner else {
            updatePickHover()
            return
        }
        Task {
            let snapshot = await session.snapshot()
            guard token == pickGeneration else {
                return
            }
            let mode = CAD.BoxSelectionMode.forDrag(from: corner, to: cursor)
            let found = snapshot.select(dragFrom: corner, to: cursor)
            var batches: [CADLineBatch] = []
            if !found.isEmpty {
                let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize,
                                                 origin: .zero,
                                                 entities: Set(found))
                batches += CADDraw.lineBatches(from: batch, color: CADOverlay.pickColor)
            }
            let outline = CADOverlay.rectangleVertices(from: corner, to: cursor, color: CADOverlay.boxColor(mode))
            if let b = CADOverlay.batch(outline, isDashed: mode == .crossing, dashLength: 2) {
                batches.append(b)
            }
            readout.pick = "\(mode == .window ? "Window" : "Crossing"): \(found.count) objects"
            previewBatches = batches
        }
    }

    /// A click of the Select tool: on an object it selects it, on empty space it starts a rectangle,
    /// and with a rectangle started it ends it. The result is combined as `selectCombine` says.
    private func clickSelect(_ point: SIMD2<Double>, combine: CAD.SelectionCombine? = nil) {
        let pixelSize = viewPixelSize
        let how = combine ?? selectCombine
        if how == .replace {
            selectedConstraints = []
        }
        Task {
            let snapshot = await session.snapshot()
            if let corner = selectCorner {
                selectCorner = nil
                selection.apply(snapshot.select(dragFrom: corner, to: point), how)
                previewBatches = []
            } else if let hit = snapshot.pick(at: point, aperture: CADModel.pickAperture, pixelSize: pixelSize) {
                selection.apply(hit, how)
            } else if how == .replace && !selection.isEmpty {
                // A click on empty space deselects; the next one starts a rectangle
                selection.clear()
            } else {
                selectCorner = point
            }
            await refresh()
        }
    }

    /// True when the Delete key and the Delete button have something to do: objects or constraints are selected
    /// and no shape is half drawn, where the keys belong to the drawing.
    var canDeleteSelection: Bool {
        (!selection.isEmpty || !selectedConstraints.isEmpty) && pending.isEmpty && cornerEdit == nil
    }

    /// Erases the selected objects and constraints with the library's ERASE, which is one undo step. The selection is cleared
    /// when it worked; when it did not (objects on a locked layer) it stays and the error is shown. The command
    /// text is left alone, as the user may be typing.
    func deleteSelection() {
        guard canDeleteSelection else {
            return
        }
        let references = [selection.references] + selectedConstraints.sorted().map { "#\($0)" }
        let command = "ERASE " + references.filter { !$0.isEmpty }.joined(separator: " ")
        Task {
            let result = await send(command)
            if result?.succeeded == true {
                selection.clear()
                selectedConstraints = []
            }
            await refresh()
            updatePreview()
        }
    }

    /// The Delete or Backspace key was pressed. True when it deleted the selection and the key is used up.
    /// In a text field the key belongs to the field, except in the command line while it is empty.
    func handleDeleteKey(inTextField: Bool) -> Bool {
        if inTextField && !(commandLineFocused && commandText.isEmpty) {
            return false
        }
        guard canDeleteSelection else {
            return false
        }
        deleteSelection()
        return true
    }

    /// True when a right click at `point` is on one of the selected objects, with no tool in use: the click
    /// that opens the context menu.
    func selectionIsHit(at point: SIMD2<Double>) async -> Bool {
        guard tool == nil, modifyTool == nil, pending.isEmpty, !selection.isEmpty else {
            return false
        }
        let snapshot = await session.snapshot()
        let hits = snapshot.pickCandidates(at: point,
                                           aperture: CADModel.pickAperture,
                                           pixelSize: viewPixelSize)
        return hits.contains { selection.contains($0.entity) }
    }

    func clearSelection() {
        selection.clear()
        Task {
            await refresh()
        }
    }

    // MARK: - Modify tools (phase 7)

    /// The point a click of a point tool gives, as command text: a snap to an object (with its reference, so
    /// the command shares the point), or an alignment with a tracked point, or the click itself. A point of an
    /// object wins over an alignment; the weaker snaps give way to it. `guides` are the alignment lines the
    /// point is on, for the preview to draw.
    private func modifyHit(at point: SIMD2<Double>,
                           from origin: SIMD2<Double>?) async -> (text: String,
                                                                  position: SIMD2<Double>,
                                                                  kind: CAD.SnapKind?,
                                                                  isGrid: Bool,
                                                                  guides: [CAD.TrackingLine]) {
        // With snapping off a click is just its coordinates
        guard snapsToObjects else {
            return (CADText.format(point), point, nil, false, [])
        }
        let click = await session.pointReference(at: point,
                                                 aperture: CAD.defaultSnapAperture,
                                                 pixelSize: viewPixelSize,
                                                 from: origin,
                                                 kinds: snapKinds)
        var kind: CAD.SnapKind? = nil
        if let click, case .snap(let found) = click.source {
            kind = found
        }

        var aligned: CAD.TrackingResult? = nil
        if snapTracking {
            let snapshot = await session.snapshot()
            aligned = snapshot.trackingSnap(at: point,
                                            pixelSize: viewPixelSize,
                                            origins: trackedPoints + (origin.map { [$0] } ?? []))
        }

        if gridWins(over: kind, aligned: aligned),
           let onGrid = gridPoint(for: point, aligned: aligned) {
            return (CADText.format(onGrid), onGrid, nil, true, aligned?.lines ?? [])
        }

        if let click, aligned == nil || kind.map({ CADModel.trackableKinds.contains($0) }) == true {
            return (click.text, click.point, kind, false, [])
        }
        if let aligned {
            return (CADText.format(aligned.point), aligned.point, nil, false, aligned.lines)
        }
        if let click {
            return (click.text, click.point, kind, false, [])
        }
        return (CADText.format(point), point, nil, false, [])
    }

    /// A click of a modify tool. For the tools that work on the selection, a click first toggles objects in the
    /// selection (a click on empty space starts a box) and then sets points. The others click their objects.
    private func clickModify(_ modify: ModifyTool, _ raw: SIMD2<Double>) {
        if modifyChoosingObjects {
            clickSelect(raw, combine: .toggle)
            return
        }
        let point = raw
        if modify.usesSelection {
            clickModifyPoint(modify, point)
        } else {
            clickModifyObject(modify, point)
        }
    }

    /// Move, Copy, Rotate, Scale and Mirror: the first click is the base point (the first point of the mirror
    /// line). Move, Rotate, Scale (after a reference point) and Mirror send their command at the next click; Copy
    /// collects second points until it is finished.
    private func clickModifyPoint(_ modify: ModifyTool, _ point: SIMD2<Double>) {
        Task {
            if modify == .rectangularPattern {
                return
            }
            let hit = await modifyHit(at: point, from: modifyBase?.position)
            if modify == .circularPattern {
                // Every click sets the center again; the pattern is sent from the panel or with Return
                modifyBase = ModifyPoint(text: hit.text, position: hit.position)
                await refresh()
                updatePreview()
                return
            }
            guard let base = modifyBase else {
                modifyBase = ModifyPoint(text: hit.text, position: hit.position)
                await refresh()
                updatePreview()
                return
            }
            if modify == .scale && modifyReference == nil {
                guard base.position.distance(to: hit.position) > 1e-9 else {
                    return
                }
                modifyReference = ModifyPoint(text: hit.text, position: hit.position)
                await refresh()
                updatePreview()
                return
            }
            if modify == .copy {
                modifySeconds.append(hit.text)
                await refresh()
                updatePreview()
                return
            }
            guard let command = pointCommand(modify, base: base, hit: (hit.text, hit.position)) else {
                return
            }
            await sendModify(command)
        }
    }

    /// The command of a tool that works on the selection, with `hit` as the newest click. Nil while a click is
    /// still missing or the click can not make a value (a factor or an angle needs a distance from the base point).
    private func pointCommand(_ modify: ModifyTool,
                              base: ModifyPoint,
                              hit: (text: String, position: SIMD2<Double>)) -> String? {
        let objects = selection.references
        switch modify {
        case .move, .copy:
            let seconds = (modify == .copy ? modifySeconds : []) + [hit.text]
            return "\(modify.command) \(objects) \(base.text) " + seconds.joined(separator: " ")
        case .rotate:
            let d = hit.position - base.position
            guard base.position.distance(to: hit.position) > 1e-9 else {
                return nil
            }
            let degrees = atan2(d.y, d.x) * 180 / Double.pi
            return "ROTATE \(objects) \(base.text) \(CADText.format(degrees))"
        case .scale:
            guard let reference = modifyReference else {
                return nil
            }
            let r = base.position.distance(to: reference.position)
            let t = base.position.distance(to: hit.position)
            guard r > 1e-9, t > 1e-9 else {
                return nil
            }
            return "SCALE \(objects) \(base.text) \(CADText.format(t / r))"
        case .mirror:
            return "MIRROR \(objects) \(base.text) \(hit.text)" + (mirrorErasesOriginals ? " E" : "")
        case .circularPattern:
            return patternCommand(modify, center: base)
        default:
            return nil
        }
    }

    /// The ARRAY command of a pattern tool from the panel's settings and the selection, which makes the copies
    /// (the library does the geometry). Nil while something is missing: no objects, no center for the circular
    /// pattern, or settings that would change nothing, which the library refuses too.
    func patternCommand(_ modify: ModifyTool, center: ModifyPoint?) -> String? {
        guard !selection.isEmpty else {
            return nil
        }
        let objects = selection.references
        switch modify {
        case .rectangularPattern:
            guard patternRows >= 1, patternColumns >= 1, patternRows * patternColumns > 1 else {
                return nil
            }
            let distances = "\(CADText.format(patternRowSpacing)) \(CADText.format(patternColumnSpacing))"
            return "ARRAY \(objects) RECT \(patternRows) \(patternColumns) \(distances)"
        case .circularPattern:
            guard let center, patternCount >= 2, abs(patternAngle) > 1e-9 else {
                return nil
            }
            let command = "ARRAY \(objects) POLAR \(center.text) \(patternCount) \(CADText.format(patternAngle))"
            return patternRotatesItems ? command : command + " N"
        default:
            return nil
        }
    }

    /// Offset, Trim, Extend, Fillet and Chamfer: every click is on an object. Offset then wants a click on the
    /// side (any point); Trim and Extend send at once; Fillet and Chamfer send at the second line.
    private func clickModifyObject(_ modify: ModifyTool, _ point: SIMD2<Double>) {
        Task {
            if modify == .offset, let first = modifyPicks.first {
                await sendModify("OFFSET \(CADText.format(offsetDistance)) \(first.reference) \(CADText.format(point))")
                return
            }
            let snapshot = await session.snapshot()
            guard let hit = snapshot.objectReference(at: point,
                                                     aperture: CADModel.pickAperture,
                                                     pixelSize: viewPixelSize) else {
                return
            }
            let pick = ModifyPick(reference: hit.text, point: hit.point, entity: hit.entity)
            switch modify {
            case .trim, .extend:
                await sendModify(edgeCommand(modify, object: pick))
            case .fillet, .chamfer:
                if let first = modifyPicks.first {
                    beginCornerEdit(modify, first, pick)
                } else {
                    modifyPicks = [pick]
                    await refresh()
                    updatePreview()
                }
            default:
                modifyPicks = [pick]
                await refresh()
                updatePreview()
            }
        }
    }

    /// `TRIM #4 #6 #9 30,5`: the selected objects are the edges, the clicked object comes last, then the click.
    /// With nothing selected no edge is named and every drawn object is one.
    private func edgeCommand(_ modify: ModifyTool, object: ModifyPick) -> String {
        let edges = selection.sorted.map { "#\($0)" }.filter { $0 != object.reference }
        return ([modify.command] + edges + [object.reference, CADText.format(object.point)]).joined(separator: " ")
    }

    /// `FILLET 10 #4 20,0 #6 60,30` or `CHAMFER 8 8 #4 20,0 #6 60,30`.
    func cornerCommand(_ modify: ModifyTool, _ a: ModifyPick, _ b: ModifyPick) -> String {
        let sizes = modify == .fillet
            ? CADText.format(filletRadius)
            : "\(CADText.format(chamferFirst)) \(CADText.format(chamferSecond))"
        return "\(modify.command) \(sizes) \(a.reference) \(CADText.format(a.point)) \(b.reference) \(CADText.format(b.point))"
    }

    /// Return or a right click: ends the choice of objects, or sends the COPY with the second points so far.
    /// For the other tools it drops what was clicked so far.
    private func finishModify(_ modify: ModifyTool) async {
        if cornerEdit != nil {
            await applyCornerEdit()
            return
        }
        if modifyChoosingObjects {
            guard !selection.isEmpty else {
                return
            }
            modifyChoosing = false
            cancelDrawing()
            await refresh()
            updatePreview()
            return
        }
        if modify.isPattern {
            guard let command = patternCommand(modify, center: modifyBase) else {
                return
            }
            await sendModify(command)
            return
        }
        if modify == .copy, let base = modifyBase, !modifySeconds.isEmpty {
            await sendModify("COPY \(selection.references) \(base.text) " + modifySeconds.joined(separator: " "))
            return
        }
        cancelDrawing()
        await refresh()
    }

    /// Goes back to choosing the objects, with the selection as it is.
    func chooseModifyObjects() {
        modifyChoosing = true
        cancelDrawing()
        Task {
            await refresh()
        }
    }

    func sendModify(_ command: String) async {
        cancelDrawing()
        await send(command)
        await refresh()
        updatePreview()
    }

    /// The rubber band of a modify tool, in orange.
    private func previewModify(_ modify: ModifyTool, token: Int) async {
        if let cornerEdit {
            trackDwell(on: nil)
            await previewCornerEdit(cornerEdit, token: token)
            return
        }
        // A pattern is previewed from its settings, not from the cursor, so it stays while the mouse is in the
        // panel. The circular one follows the cursor (snap ring) only until its center is clicked.
        if modify.isPattern && !modifyChoosingObjects && (modify == .rectangularPattern || modifyBase != nil) {
            await previewPattern(modify, token: token)
            return
        }
        guard let cursor, !modifyChoosingObjects else {
            trackDwell(on: nil)
            previewBatches = []
            return
        }
        if modify.usesSelection {
            await previewPointModify(modify, cursor: cursor, token: token)
        } else {
            trackDwell(on: nil)
            await previewObjectModify(modify, cursor: cursor, token: token)
        }
    }

    /// The pattern tools: a cross on the center of the circular one, and the copies the command would make, in orange.
    private func previewPattern(_ modify: ModifyTool, token: Int) async {
        trackDwell(on: nil)
        var batches: [CADLineBatch] = []
        if let center = modifyBase {
            let size = CAD.defaultSnapAperture * viewPixelSize * 0.4
            let cross = CADOverlay.crossVertices(center: center.position, size: size, color: CADOverlay.pickColor)
            if let marker = CADOverlay.batch(cross) {
                batches.append(marker)
            }
        }
        if let command = patternCommand(modify, center: modifyBase) {
            let result = await session.preview(command, pixelSize: CADDraw.flattenPixelSize)
            guard token == generation else {
                return
            }
            if result.succeeded {
                batches += CADDraw.lineBatches(from: result.batch, color: CADDraw.previewColor)
            }
        }
        previewBatches = batches
    }

    /// Move, Copy, Rotate, Scale, Mirror: a ring on the snap in reach, a line from the base point, and the
    /// command with the cursor as the newest click.
    private func previewPointModify(_ modify: ModifyTool, cursor: SIMD2<Double>, token: Int) async {
        let base = modifyBase
        let hit = await modifyHit(at: cursor, from: base?.position)
        guard token == generation else {
            return
        }
        let radius = CAD.defaultSnapAperture * viewPixelSize
        var vertices: [CADVertex] = []
        var dashed: [CADVertex] = []
        var batches: [CADLineBatch] = []
        if let kind = hit.kind {
            vertices += CADOverlay.snapMarkerVertices(kind: kind, at: hit.position, size: radius * 0.4, color: CADOverlay.snapColor)
        }
        // Resting on a point of an object tracks it; the alignment lines of the tracked points are drawn
        // as dotted lines, and the cursor snaps to them
        trackDwell(on: snapTracking && hit.kind.map({ CADModel.trackableKinds.contains($0) }) == true ? hit.position : nil)
        if hit.isGrid {
            vertices += CADOverlay.crossVertices(center: hit.position, size: radius * 0.4, color: CADOverlay.snapColor)
        }
        if !hit.guides.isEmpty {
            if !hit.isGrid {
                vertices += CADOverlay.snapMarkerVertices(kind: .intersection,
                                                          at: hit.position,
                                                          size: radius * 0.4,
                                                          color: CADOverlay.trackingColor)
            }
            for line in hit.guides {
                dashed += CADOverlay.dashedSegmentVertices(from: line.origin,
                                                           to: hit.position,
                                                           color: CADOverlay.trackingColor)
            }
        }
        if snapTracking {
            for point in trackedPoints {
                vertices += CADOverlay.crossVertices(center: point, size: radius * 0.24, color: CADOverlay.trackingColor)
            }
        }
        if let base {
            vertices += CADOverlay.segmentVertices(from: base.position, to: hit.position, color: CADOverlay.pickColor)
            if let reference = modifyReference {
                vertices += CADOverlay.segmentVertices(from: base.position, to: reference.position, color: CADOverlay.snapColor)
            }
            if let command = pointCommand(modify, base: base, hit: (hit.text, hit.position)) {
                let result = await session.preview(command, pixelSize: CADDraw.flattenPixelSize)
                guard token == generation else {
                    return
                }
                if result.succeeded {
                    batches += CADDraw.lineBatches(from: result.batch, color: CADDraw.previewColor)
                }
            }
        }
        if let marker = CADOverlay.batch(vertices) {
            batches.append(marker)
        }
        if let guides = CADOverlay.batch(dashed, isDashed: true, dashLength: Float(viewPixelSize * 6)) {
            batches.append(guides)
        }
        previewBatches = batches
    }

    /// Offset, Trim, Extend, Fillet, Chamfer: the object under the cursor in cyan (the one a click would take),
    /// an object already clicked in blue, and the command with the cursor as its newest click in orange.
    private func previewObjectModify(_ modify: ModifyTool, cursor: SIMD2<Double>, token: Int) async {
        let snapshot = await session.snapshot()
        guard token == generation else {
            return
        }
        // Offset, once its object is clicked, wants a side and not another object.
        let wantsObject = !(modify == .offset && !modifyPicks.isEmpty)
        var hovered: ModifyPick? = nil
        if wantsObject, let hit = snapshot.objectReference(at: cursor,
                                                          aperture: CADModel.pickAperture,
                                                          pixelSize: viewPixelSize) {
            hovered = ModifyPick(reference: hit.text, point: hit.point, entity: hit.entity)
        }
        var batches: [CADLineBatch] = []
        for pick in modifyPicks {
            if let entity = pick.entity {
                let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize, origin: .zero, entities: [entity])
                batches += CADDraw.lineBatches(from: batch, color: CADOverlay.selectedColor)
            }
        }
        if let entity = hovered?.entity {
            let batch = snapshot.renderBatch(pixelSize: CADDraw.flattenPixelSize, origin: .zero, entities: [entity])
            batches += CADDraw.lineBatches(from: batch, color: CADOverlay.pickColor)
        }
        var command: String? = nil
        switch modify {
        case .offset:
            if let first = modifyPicks.first {
                command = "OFFSET \(CADText.format(offsetDistance)) \(first.reference) \(CADText.format(cursor))"
            }
        case .trim, .extend:
            if let hovered {
                command = edgeCommand(modify, object: hovered)
            }
        case .fillet, .chamfer:
            if let first = modifyPicks.first, let hovered {
                command = cornerCommand(modify, first, hovered)
            }
        default:
            break
        }
        if let command {
            let result = await session.preview(command, pixelSize: CADDraw.flattenPixelSize)
            guard token == generation else {
                return
            }
            if result.succeeded {
                batches += CADDraw.lineBatches(from: result.batch, color: CADDraw.previewColor)
            }
        }
        previewBatches = batches
    }
}
