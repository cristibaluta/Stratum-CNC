//
//  CAMModel.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 25.08.2026.
//

import Foundation
import CoreGraphics
import Combine
import UniformTypeIdentifiers
import StratumCAM
import SwiftSTEP

@MainActor
class CAMModel: ObservableObject {

    // ---- PERSISTENT DATA (mirrors ProjectData) ----
    /// Bumped whenever something the generated G-code is built from changes: the
    /// operation settings, their generated results, or the setups. The Controller
    /// compares it with the value its program was generated at to know when that
    /// program is out of date (see `GCodeStore.generatedFromCAMRevision`).
    /// Only real changes count: a write of the value that is already there (a form
    /// writing its binding back, say) doesn't bump it. The stock isn't a source of its
    /// own: a change that reaches the cutting moves discards the affected results, and
    /// that bumps it (see `setups`).
    @Published private(set) var revision = 0

    /// The project's stocks, each with the fixtures attached to it (see `ProjectStock`). A setup is
    /// cut from one of them (`Setup.stockID`) and several setups can share one. Never empty.
    @Published private(set) var stocks: [ProjectStock] {
        didSet {
            guard stocks != oldValue else {
                return
            }
            revision &+= 1
            onStocksChanged?(stocks)
            // The canvas draws the active setup's stock, and the fixtures are built from the stocks
            syncCanvasStock()
            syncFixtureObjects()
            applyActivePlacement()
            // A stock that changed shape or size outdates the results that depend on it
            if stockGeometryChanged(from: oldValue, to: stocks) {
                discardGenerations()
            }
        }
    }

    /// The groups (virtual objects): named sets of objects that setups can be made for (see `ObjectGroup`).
    @Published var objectGroups: [ObjectGroup] = [] {
        didSet {
            if objectGroups != oldValue {
                onGroupsChanged?(objectGroups)
            }
        }
    }

    /// How the stock is held, in the order the setups are machined (see `Setup`). Never empty:
    /// a project always has at least the top. `operations` is kept in the same order: all of the
    /// first setup's operations, then the second's… (see `orderedBySetup`), so the G-code of one
    /// setup is a contiguous run of the list.
    @Published private(set) var setups: [Setup] {
        didSet {
            if setups != oldValue {
                revision &+= 1
            }
            onSetupsChanged?(setups)
            // A setup's stock, or another active setup, changes what the canvas shows
            syncCanvasStock()
            // So does a placement of its own for an object
            applyActivePlacement()
            // Renaming or reordering changes nothing that is cut; a different orientation does
            // The objects a setup includes, and where it places them, decide what is cut too
            if Self.orientations(of: oldValue) != Self.orientations(of: setups)
                || Self.items(of: oldValue) != Self.items(of: setups)
                || stockGeometryChanged(from: oldValue, to: setups) {
                discardGenerations()
            }
        }
    }

    /// The setup the operation list is looking at: "Add operation" adds to it, and its operations are
    /// the ones drawn on the canvas. Opening an operation makes its setup the active one.
    @Published private(set) var activeSetupID: UUID {
        didSet {
            if oldValue != activeSetupID {
                // Changing the face closes the open operation, unless it belongs to the new face
                // (opening an operation makes its own face the active one, see `selectedOperationID`)
                if let id = selectedOperationID,
                   operations.first(where: { $0.id == id })?.setupID != activeSetupID {
                    selectedOperationID = nil
                }
                // Each setup can be cut from another stock: the canvas follows the active one
                syncCanvasStock()
                // ...and place the objects its own way
                applyActivePlacement()
                syncFocusToActiveSetup()
                updateToolpathPreview()
                generateAllIfNeeded()
            }
        }
    }

    // ---- TEMPORARY UI STATE (session-only) ----
    @Published var showingFilePicker = false
    @Published var canvasState = D2_CanvasState()
    let stepWorkspace = STEPWorkspace()

    /// Bridges the canvas's 100% button to `CAM_Metal_View`'s
    /// `MetalCanvasView` — see `CanvasZoomModel`. Unrelated to the legacy
    /// `canvasZoomScale`/`trueToLifeScale` below, which belonged to the old
    /// CoreAnimation 2D canvas's own `CanvasZoomToolbar`.
    let canvasZoomModel = CanvasZoomModel()

    // ---- TEMPORARY OPERATION EDITING ----
    @Published var operations: [OperationData] = [] {
        didSet {
            if operations != oldValue {
                revision &+= 1
            }
            onOperationsChanged?(operations)
            // Switching a rest operation to another operation starts (or ends) shape picking
            syncPickingWithSelection()
            // Editing or deleting a pocket outdates the rest operations linked to it
            refreshLinkedGenerations()
            updateRestRegions()
            // An edit can make the open operation's result outdated, which ends scrubbing
            syncScrub()
            syncHoldingTabs()
        }
    }

    /// The operation whose settings are open in the right-hand panel; nil closes the panel.
    /// Shape picking follows it: while an operation is open the canvas is in picking
    /// mode for it, and closing the panel ends picking (see `syncPickingWithSelection`).
    @Published var selectedOperationID: UUID? {
        didSet {
            // The open operation's setup becomes the active one
            if let id = selectedOperationID,
               let setupID = operations.first(where: { $0.id == id })?.setupID,
               setups.contains(where: { $0.id == setupID }) {
                activeSetupID = setupID
                // Its setup is the selection now
                if !isSetupSelected {
                    isSetupSelected = true
                }
            }
            // An operation and objects are never selected together
            if selectedOperationID != nil, !canvasState.selectedObjectIDs.isEmpty {
                canvasState.clearSelection()
            }
            syncPickingWithSelection()
            syncScrub(refreshPreview: false)
            syncHoldingTabs()
            // While one is open it is the only operation on the canvas; with none open the canvas
            // shows none, or all of them (`showsAllToolpaths`). Also refreshes the rest areas.
            updateToolpathPreview()
            if let id = selectedOperationID {
                generateIfNeeded(id)
            } else {
                generateAllIfNeeded()
            }
        }
    }

    /// The operation currently in "select shapes" mode, if any. While this is
    /// non-nil the canvas is in picking mode (canvasState.isPickingPaths) and
    /// every click on a shape adds/removes it from that operation's `targets`.
    @Published private(set) var pickingOperationID: UUID?

    /// Runs the generations and keeps their results (see `OperationGenerationStore`). CAMModel
    /// forwards what the views and the Controller read, and reacts when the results change.
    private let generationStore = OperationGenerationStore()

    /// Keeps the canvas overlay and the scrub preview in step with the results.
    private let preview = ToolpathPreviewController()

    /// Result of the last "Generate" per operation id. Session-only.
    var generations: [UUID: OperationGeneration] {
        generationStore.generations
    }

    /// Operations whose generation is running in the background right now.
    var generatingIDs: Set<UUID> {
        generationStore.generatingIDs
    }

    /// How generated toolpaths are drawn and previewed on this canvas (see
    /// `OperationGenerationStore.previewOptions`).
    var previewOptions: ToolpathPreviewOptions {
        get {
            generationStore.previewOptions
        }
        set {
            generationStore.previewOptions = newValue
        }
    }

    /// The legend's "All toolpaths": with no operation open, every operation of the active setup is
    /// calculated (what has no current result yet) and drawn. An open operation always wins: then
    /// only that one is shown.
    /// Session-only, like the results.
    @Published var showsAllToolpaths = false {
        didSet {
            guard oldValue != showsAllToolpaths else {
                return
            }
            if showsAllToolpaths {
                // Asking for them while their layer is switched off would show nothing
                canvasState.hiddenLayers.remove(.toolpaths)
            }
            updateToolpathPreview()
            generateAllIfNeeded()
        }
    }

    /// Draw the corners the open pocket's tool couldn't reach (see `updateRestRegions`).
    @Published var showsRestAreas = true {
        didSet {
            updateRestRegions()
        }
    }

    /// Preview only the first and the last pass of each operation, on the canvas and in the scrub
    /// slider, instead of every pass. Only the preview: the G-code keeps all passes. Applies to
    /// the results already on screen (they are redrawn, not generated again) and to the next ones.
    @Published var showsFirstAndLastPassOnly = false {
        didSet {
            guard oldValue != showsFirstAndLastPassOnly else {
                return
            }
            previewOptions.passes = showsFirstAndLastPassOnly ? .firstAndLast : .all
            generationStore.rebuildPreviews()
        }
    }

    // ---- CANVAS VIEWPORT STATE ----
    // Persisted between sessions. Not @Published: this is *reported* by the
    // canvas (via CAM_2D_View's onViewportChanged) after the user pans/zooms,
    // it never drives a SwiftUI redraw itself — that would fight the canvas's
    // own viewport handling (see CAM_2D_View.updateNSView).
    private(set) var canvasPanOffset: CGPoint = .zero
    private(set) var canvasZoomScale: CGFloat = 3.0
    private(set) var canvasViewportSaved: Bool = false

    var savedViewport: (panOffset: CGPoint, zoomScale: CGFloat)? {
        canvasViewportSaved ? (canvasPanOffset, canvasZoomScale) : nil
    }

    func saveViewport(panOffset: CGPoint, zoomScale: CGFloat) {
        canvasPanOffset = panOffset
        canvasZoomScale = zoomScale
        canvasViewportSaved = true
    }

    let supportedFiles: [UTType] = [.svg, .dxf, .init(filenameExtension: "step")!, .init(filenameExtension: "stp")!, .init(filenameExtension: "stl")!, .zip]

    // ---- CALLBACKS FOR PERSISTENCE ----
    var onOperationsChanged: (([OperationData]) -> Void)?
    /// Fired when a setup is added, removed, renamed, reordered or turned. ProjectModel saves them
    /// with the project (the operations refer to them by id).
    var onSetupsChanged: (([Setup]) -> Void)?
    /// The groups (virtual objects) changed; saved with the project.
    var onGroupsChanged: (([ObjectGroup]) -> Void)?
    /// A stock was added, edited or removed, or a fixture of one changed (saved with the project).
    var onStocksChanged: (([ProjectStock]) -> Void)?
    /// Fired after any object is added/removed/moved/resized/rotated on the
    /// canvas, with the full current object list. ProjectModel uses this to
    /// mirror each object's transform back into `ProjectData.assets` and
    /// persist it.
    var onObjectsChanged: (([D2_Object]) -> Void)?

    private var cancellables = Set<AnyCancellable>()

    /// The global placement of the 2D objects the canvas shows at a setup's own placement right
    /// now. An object is only here while that is so; see `applyActivePlacement`.
    var globalPlacementShadow: [UUID: ObjectTransform] = [:]

    /// The same for STEP bodies: the global position (corner and top) of a body the canvas shows at
    /// a setup's own position right now.
    var stepGlobalShadow: [UUID: SIMD3<Float>] = [:]

    /// The object the Objects tree has open: its setups are listed, and the right-hand panel edits
    /// its face up, position and size. Always one of the project's objects once there is any
    /// (see `ensureDefaultSetups`).
    @Published var focusedObjectID: UUID?

    /// The objects `ensureDefaultSetups` has already seen, to tell an import from a project opening.
    var seenObjectIDs: Set<UUID> = []

    /// True until the project that was just opened has been put on its first setup
    /// (see `ensureDefaultSetups`).
    var pendingFirstSetupSelection = true

    /// What the tree has selected: a setup (true) or an object (false). Never both. An object
    /// selected shows its position and size on the right; a setup shows its stock.
    @Published var isSetupSelected = false {
        didSet {
            guard oldValue != isSetupSelected else {
                return
            }
            // Operations belong to the selected setup: deselecting it closes the open one
            if !isSetupSelected, selectedOperationID != nil {
                selectedOperationID = nil
            }
            // Only the selected setup's objects stay on the canvas
            applyActivePlacement()
            updateToolpathPreview()
        }
    }

    /// - Parameters:
    ///   - setups: the project's saved setups. Empty when it has none saved yet: it gets the top,
    ///     cut from the first stock, and every operation goes in it.
    ///   - stocks: the project's saved stocks (see `ProjectStocks.migrate` for older projects).
    ///     Empty when it has none: the list starts with `newStock`.
    init(operations: [OperationData],
         setups: [Setup] = [],
         stocks: [ProjectStock] = [],
         groups: [ObjectGroup] = [],
         newStock: StockMaterial = .defaultWorkpiece) {
        PerfLog.start()
        self.objectGroups = groups
        let initialStocks = stocks.isEmpty ? [ProjectStock(stock: newStock)] : stocks
        let initialSetups = setups.isEmpty ? [Setup(face: .top, stockID: initialStocks[0].id)] : setups
        self.stocks = initialStocks
        self.setups = initialSetups
        self.activeSetupID = initialSetups[0].id
        self.operations = Self.orderedBySetup(operations, setups: initialSetups)
        self.canvasState.stock = (initialStocks.first { $0.id == initialSetups[0].stockID } ?? initialStocks[0]).stock

        stepWorkspace.onSceneLoaded = { [weak self] _ in
            // A late-loading STEP body must respect the active setup right away
            self?.ensureDefaultSetups()
        }

        canvasState.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        generationStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        generationStore.currentOperations = { [weak self] in
            self?.operations ?? []
        }
        generationStore.onGenerationsChanged = { [weak self] in
            self?.generationsDidChange()
        }
        stepWorkspace.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // Operations cut from a STEP model's edges follow its position, like an object's
//        stepWorkspace.onModelMoved = { [weak self] in self?.discardGenerations() }

        canvasState.onObjectsChanged = { [weak self] in
            guard let self else {
                return
            }
            // An edit of an object the active setup places itself belongs to that setup
            self.routeCanvasEditToActiveSetup()
            // Operations are built in world space, so moving/scaling/rotating/
            // removing an object leaves every generated result stale.
            self.discardGenerations()
            // The project file keeps the global placement, never a setup's own
            self.withGlobalPlacement {
                self.onObjectsChanged?(self.canvasState.objects)
            }
        }

        // Selecting an object closes the open operation
        canvasState.onObjectSelected = { [weak self] in
            guard let self else {
                return
            }
            // Clicking an object on the canvas focuses it in the tree
            if self.canvasState.selectedObjectIDs.count == 1, let id = self.canvasState.selectedObjectIDs.first {
                self.focusObject(id)
            }
            guard self.selectedOperationID != nil else {
                return
            }
            self.selectedOperationID = nil
        }

        // Picks are written into the operation live, so the cell's shape count
        // updates as the user clicks and nothing is lost when the mode closes.
        canvasState.onPickedPathsChanged = { [weak self] paths in
            self?.applyPickedPaths(paths)
        }

        // The fixtures of the stocks, as objects on the canvas
        syncFixtureObjects()
        applyActivePlacement()
    }

    // MARK: Operation list

    func addOperation(targets: [PathSelection] = [],
                     stepTargets: [STEPEdgeTarget] = [],
                     setupID: UUID? = nil,
                     kind: SC.MachiningOperation.Kind? = nil) {

        let setupID = setupID.flatMap { id in setups.contains { $0.id == id } ? id : nil } ?? activeSetupID
        var operation = operations.last(where: { $0.setupID == setupID }) ?? operations.last ?? Self.defaultOperation()

        operation.id = UUID()
        operation.setupID = setupID
        // A rest operation is tied to its pocket, so a copy of it would be one too: start from
        // the pocket's kind of operation instead.
        if operation.options.isRest {
            operation.options.restSourceID = nil
        }
        // The chosen operation; untouched fields take its defaults, like picking it in the panel.
        if let kind {
            let previousKind = operation.options.kind
            operation.options.kind = kind
            operation.applyDefaults(for: kind, replacing: previousKind)
        }
        // A fresh copy gets its own auto name for its operation.
        operation.name = operation.options.kind.nextName(among: Set(operations.map(\.name)))
        operation.targets = stampedTargets(targets)
        operation.stepTargets = stepTargets
        // Cut as deep as the selected edges are below z0. It no longer equals the operation's
        // default depth, so changing the operation later leaves it alone.
        if let endZ = stepWorkspace.suggestedEndZ(for: stepTargets, frame: frameOrIdentity(for: operation)) {
            operation.endZ = endZ
        }
        // A chamfer picked through its two rails (a face): its size and side are measured off the
        // face, and it is cut from its bottom edge (the lower rail, where it meets the wall).
        // Any other selection is single edges, which are top edges (the default).
        refreshChamferEdgeZ(&operation)
        // A contour starts on the side the edges suggest: the part's outermost edge is cut outside
        if operation.options.kind == .contour, !stepTargets.isEmpty,
           let side = stepWorkspace.contourSideSuggestion(for: stepTargets, frame: frameOrIdentity(for: operation)) {
            operation.contour = side
        }
        if operation.options.kind == .chamfer, !stepTargets.isEmpty {
            if let chamfer = stepWorkspace.chamferSuggestion(for: stepTargets, frame: frameOrIdentity(for: operation)) {
                operation.options.chamferWidth = chamfer.width
                if let side = chamfer.side {
                    operation.options.chamferSide = side
                }
                operation.options.chamferUsesBottomEdge = true
            } else {
                operation.options.chamferUsesBottomEdge = false
            }
        }
        // At the end of its setup's run, not of the whole list
        operations = Self.orderedBySetup(operations + [operation], setups: setups)
        // Opening it starts picking, seeded with `targets` (see `beginPicking`),
        // which also clears the plain canvas selection they came from.
        selectedOperationID = operation.id
    }

    /// "Create rest operation" on a previewed pocket: a new operation right after it that cuts the
    /// corners the pocket's tool couldn't reach, with a smaller tool. Everything else (feeds,
    /// Z levels, entry, direction) is copied from the pocket. Linked, not copied: the corners are
    /// recomputed from the pocket on every Preview (see `OperationSettings.restSourceID`).
    func addRestOperation(from sourceID: UUID) {
        guard let index = operations.firstIndex(where: { $0.id == sourceID }),
              operations[index].options.kind == .pocket,
              !operations[index].options.isRest else {
            return
        }
        let source = operations[index]

        var rest = source
        rest.id = UUID()
        rest.targets = []
        rest.options.kind = .pocket
        rest.options.restSourceID = sourceID
        rest.options.pocketPattern = .offset
        rest.options.stockToLeave = 0
        rest.options.finishingPass = false
        // One plunge to the pocket's End Z: stepdown equals the depth (both editable afterwards).
        rest.endZ = source.endZ
        rest.stepDown = max(abs(source.endZ), 0.01)
        rest.name = SC.MachiningOperation.Kind.nextName(titled: rest.options.title, among: Set(operations.map(\.name)))

        // A tool half the pocket's size, to start from; the user picks the real one in the panel.
        // It needs an id of its own: the G-code header numbers tools by id.
        let diameter = max(0.1, (source.tool.toolDiameter / 2 * 10).rounded() / 10)
        rest.tool = Tool(name: String(format: "%gmm", diameter),
                         shankDiameter: min(source.tool.shankDiameter, max(diameter, 3)),
                         toolDiameter: diameter,
                         cuttingHeight: source.tool.cuttingHeight,
                         type: source.tool.type,
                         tipAngle: source.tool.tipAngle)

        operations.insert(rest, at: index + 1)
        selectedOperationID = rest.id
    }

    /// The shapes selected with the mouse that a new operation could be built from.
    /// Empty while an operation is open: the canvas is in picking mode then, and
    /// clicks edit that operation's shapes instead of the plain selection.
    var shapesForNewOperation: [PathSelection] {
        selectedOperationID == nil ? canvasState.selectedPaths : []
    }

    /// The STEP edges selected in the 3D canvas that a new operation could be built from.
    /// Empty while an operation is open (clicks edit that operation's edges then).
    var stepEdgesForNewOperation: [STEPEdgeTarget] {
        guard selectedOperationID == nil else {
            return []
        }
        // Every file on the canvas can hold the selection (a click clears the others, but not an open operation's picks)
        return stepWorkspace.loadedScenes.flatMap { scene in
            scene.selectedEdges.sorted { ($0.bodyID.entityID, $0.entityID) < ($1.bodyID.entityID, $1.entityID) }
                .map(STEPEdgeTarget.init)
        }
    }

    /// "Add operation" from the canvas tooltip: a new operation that cuts the selected shapes
    /// (or, in the 3D canvas, the selected STEP edges).
    /// - Parameter kind: the operation picked in the tooltip's list, if it offered one.
    func addOperationFromSelection(kind: SC.MachiningOperation.Kind? = nil) {
        let edges = stepEdgesForNewOperation
        if !edges.isEmpty {
            addOperation(stepTargets: edges, kind: kind)
            return
        }
        let targets = shapesForNewOperation
        guard !targets.isEmpty else {
            return
        }
        addOperation(targets: targets, kind: kind)
    }

    /// Clicking an operation in the list opens it in the settings panel;
    /// clicking the open one again closes the panel.
    func toggleOperationSelection(_ id: UUID) {
        selectedOperationID = (selectedOperationID == id) ? nil : id
    }

    func deleteOperation(_ id: UUID) {
        // Closes the panel and ends picking if it was the open one
        if selectedOperationID == id {
            selectedOperationID = nil
        }
        // Abandon a generation still running for it
        generationStore.abandonRun(for: id)

        operations.removeAll { $0.id == id }
        // Removing the result also refreshes the canvas overlay (see `generationsDidChange`)
        generationStore.removeResult(for: id)
    }

    /// A copy of an operation right after it: the same operation and settings, but no selected shapes
    /// (the copy is opened to pick the ones it should cut). Its results aren't copied: it is
    /// generated on its own.
    func duplicateOperation(_ id: UUID) {
        guard let index = operations.firstIndex(where: { $0.id == id }) else {
            return
        }
        var copy = operations[index]
        copy.id = UUID()
        copy.targets = []
        copy.stepTargets = []
        copy.name = SC.MachiningOperation.Kind.nextName(titled: copy.options.title,
                                                        among: Set(operations.map(\.name)))
        var next = operations
        next.insert(copy, at: index + 1)
        // Saves the project through `onOperationsChanged`
        operations = next
        updateToolpathPreview()
        // Opening it starts picking, like a new operation
        selectedOperationID = copy.id
    }

    /// Moves an operation to `newIndex` in the list (its index once it has moved). The list
    /// order is the order the operations are written to the G-code program, so this is how the
    /// user decides which one is cut first. Results stay attached to their operation: they are
    /// keyed by id, so nothing needs to be generated again.
    func moveOperation(_ id: UUID, to newIndex: Int) {
        guard let from = operations.firstIndex(where: { $0.id == id }) else {
            return
        }
        let to = min(max(newIndex, 0), operations.count - 1)
        guard from != to else {
            return
        }
        var reordered = operations
        reordered.insert(reordered.remove(at: from), at: to)
        // Saves the project through `onOperationsChanged`
        operations = reordered
        // The preview is drawn in list order
        updateToolpathPreview()
    }

    /// Moves an operation to `newIndex` among the operations of its own setup. The panel's drag works
    /// inside one setup's section, so this is its index there, not in the whole list.
    func moveOperation(_ id: UUID, toIndexInSetup newIndex: Int) {
        guard let setupID = operations.first(where: { $0.id == id })?.setupID else {
            return
        }
        let group = operations.filter { $0.setupID == setupID }
        guard let from = group.firstIndex(where: { $0.id == id }) else {
            return
        }
        let to = min(max(newIndex, 0), group.count - 1)
        guard from != to else {
            return
        }
        var reordered = group
        reordered.insert(reordered.remove(at: from), at: to)
        // The setup's operations go back into the slots they occupied
        var next = reordered.makeIterator()
        var result = operations
        for index in result.indices where result[index].setupID == setupID {
            if let operation = next.next() {
                result[index] = operation
            }
        }
        operations = result
        updateToolpathPreview()
    }

    /// Moves an operation to the end of another setup. Its results are outdated by the move (the
    /// setup is part of what they were generated from), and a pocket takes its rest operations
    /// along. A rest operation can't move alone: it has to stay with its pocket.
    func moveOperation(_ id: UUID, toSetup setupID: UUID) {
        guard setups.contains(where: { $0.id == setupID }),
              let operation = operations.first(where: { $0.id == id }),
              operation.setupID != setupID,
              !operation.options.isRest else {
            return
        }
        let moving = Set([id] + operations.filter {
            $0.options.isRest && $0.options.restSourceID == id
        }.map(\.id))
        var moved = operations.filter { moving.contains($0.id) }
        for index in moved.indices {
            moved[index].setupID = setupID
        }
        let staying = operations.filter { !moving.contains($0.id) }
        operations = Self.orderedBySetup(staying + moved, setups: setups)
        updateToolpathPreview()
    }

    // MARK: Setups

    // MARK: Stocks

    /// The entry of the project's stocks a setup is cut from. A setup whose stock is gone (only an
    /// edited file can do that) is on the first one.
    func projectStock(for setup: Setup) -> ProjectStock {
        stocks.first { $0.id == setup.stockID } ?? stocks[0]
    }

    /// The stock a setup is cut from.
    func stock(for setup: Setup) -> StockMaterial {
        projectStock(for: setup).stock
    }

    func stock(for operation: OperationData) -> StockMaterial {
        stock(for: setup(for: operation))
    }

    /// The stock entry of the active setup: what the canvas draws and the setup's details edit.
    var activeProjectStock: ProjectStock {
        projectStock(for: setups.first { $0.id == activeSetupID } ?? setups[0])
    }

    /// The stock of the active setup.
    var activeStock: StockMaterial {
        activeProjectStock.stock
    }

    /// How many setups are cut from each stock, by the stock's id.
    var setupCountsByStock: [UUID: Int] {
        Dictionary(setups.map { (projectStock(for: $0).id, 1) }, uniquingKeysWith: +)
    }

    /// Whether some stock has no setup on it.
    var hasUnusedStocks: Bool {
        let counts = setupCountsByStock
        return stocks.contains { counts[$0.id] == nil }
    }

    /// The stock a loaded G-code program says it was cut for (its header). Only for the session:
    /// it is never saved and never changes a setup.
    @Published var programStock: StockMaterial?

    /// The stock the Controller shows: the loaded program's own, or the active setup's.
    var controllerStock: StockMaterial {
        programStock ?? activeStock
    }

    /// Why the active setup can't be cut from its stock, for the setup's details; nil when it can.
    var activeStockWarning: String? {
        guard let setup = setups.first(where: { $0.id == activeSetupID }),
              let face = setup.face, face.isSide, !stock(for: setup).allowsSideFaces else {
            return nil
        }
        return "\(face.title) needs a rectangular stock."
    }

    /// Edits a stock's definition (material, shape, size). It changes for every setup on it, and
    /// its fixtures are pulled back to what fits the new size (see `stocks`' `didSet` for what that
    /// outdates).
    func setStock(_ id: UUID, to stock: StockMaterial) {
        guard let index = stocks.firstIndex(where: { $0.id == id }), stocks[index].stock != stock else {
            return
        }
        var updated = stocks[index]
        updated.stock = stock
        updated.fixtures = updated.fixtures.map { fixture in
            guard let fitted = AlignmentPins.fitted(fixture.spec, on: stock) else {
                return fixture
            }
            var refitted = fixture
            refitted.diameter = fitted.diameter
            refitted.offset = fitted.offset
            return refitted
        }
        stocks[index] = updated
    }

    /// A stock edited from a setup's details. Each setup has its own stock to edit: when other
    /// setups are cut from the same one, this setup gets a copy of it (fixtures included, with ids
    /// of their own) with the change, and the others keep theirs. A stock only this setup is on is
    /// changed in place.
    func updateStock(ofSetup setupID: UUID, to stock: StockMaterial) {
        guard let setup = setup(withID: setupID) else {
            return
        }
        let current = projectStock(for: setup)
        guard current.stock != stock else {
            return
        }
        // The partner of an opposite pair is on this stock by design, it doesn't count as another user
        if otherSetupCount(on: current.id, besidesPairOf: setup) > 0 {
            let copyID = addStock(current.stock, fixtures: current.fixtures, for: setupID)
            // The copy's fixtures are refitted to the new size, as for any stock change
            setStock(copyID, to: stock)
        } else {
            setStock(current.id, to: stock)
        }
    }

    /// How many setups other than this one and its opposite partner are cut from a stock.
    private func otherSetupCount(on stockID: UUID, besidesPairOf setup: Setup) -> Int {
        setups.filter { $0.stockID == stockID && $0.id != setup.id && $0.id != setup.oppositeID }.count
    }

    /// Cuts a setup from another of the project's stocks. Its opposite partner follows.
    func assignStock(_ stockID: UUID, to setupID: UUID) {
        guard stocks.contains(where: { $0.id == stockID }),
              let index = setups.firstIndex(where: { $0.id == setupID }),
              setups[index].stockID != stockID else {
            return
        }
        var updated = setups
        updated[index].stockID = stockID
        if let partnerID = updated[index].oppositeID,
           let partner = updated.firstIndex(where: { $0.id == partnerID }) {
            updated[partner].stockID = stockID
        }
        setups = updated
    }

    /// Adds a stock to the project and, with `setupID`, cuts that setup from it. The fixtures given
    /// (those of the stock it copies) come along, each with an id of its own.
    @discardableResult
    func addStock(_ stock: StockMaterial,
                  fixtures: [AlignmentPinsData] = [],
                  for setupID: UUID? = nil) -> UUID {
        let copies = fixtures.map {
            AlignmentPinsData(id: UUID(), name: $0.name, diameter: $0.diameter, offset: $0.offset)
        }
        let entry = ProjectStock(stock: stock, fixtures: copies)
        stocks.append(entry)
        if let setupID {
            assignStock(entry.id, to: setupID)
        }
        return entry.id
    }

    /// A stock picked from the material library for a setup. It replaces the setup's stock when no
    /// other setup is on it; otherwise it is a new stock of the project, so the others keep theirs.
    func useLibraryStock(_ stock: StockMaterial, for setupID: UUID) {
        guard let setup = setup(withID: setupID) else {
            return
        }
        let current = projectStock(for: setup)
        if otherSetupCount(on: current.id, besidesPairOf: setup) == 0 {
            setStock(current.id, to: stock)
        } else {
            addStock(stock, for: setupID)
        }
    }

    /// Takes the stocks that no setup is cut from out of the project, fixtures included.
    func removeUnusedStocks() {
        let counts = setupCountsByStock
        let kept = stocks.filter { counts[$0.id] != nil }
        if !kept.isEmpty, kept.count != stocks.count {
            stocks = kept
        }
    }

    // MARK: Fixtures

    /// The Fixtures checkbox of a setup's details: whether the fixtures of its stock are part of the
    /// setup. Switching it on for a stock that has none makes the alignment pins on it (a stock is
    /// shared, so every setup on it then has them to use). Returns a message when they can't be
    /// made for this stock; the setup then stays without.
    @discardableResult
    func setSetupUsesFixtures(_ setupID: UUID, _ uses: Bool) -> String? {
        guard let index = setups.firstIndex(where: { $0.id == setupID }),
              setups[index].usesFixtures != uses else {
            return nil
        }
        if uses {
            let entry = projectStock(for: setups[index])
            if entry.fixtures.isEmpty, let message = addAlignmentPins(to: entry.id) {
                return message
            }
        }
        setups[index].usesFixtures = uses
        return nil
    }

    /// Makes a set of alignment pins on a stock (its fixtures). The offset is pulled into what fits
    /// the stock; returns a message when the diameter doesn't fit it at all.
    func addAlignmentPins(to stockID: UUID,
                          diameter: Double = AlignmentPins.defaultSpec.diameter,
                          offset: Double = AlignmentPins.defaultSpec.offset) -> String? {
        guard let index = stocks.firstIndex(where: { $0.id == stockID }) else {
            return nil
        }
        let requested = AlignmentPinsSpec(diameter: diameter, offset: offset)
        let spec = AlignmentPins.fitted(requested, on: stocks[index].stock) ?? requested
        do {
            _ = try AlignmentPins.centers(on: stocks[index].stock, spec: spec)
        } catch {
            return error.localizedDescription
        }
        stocks[index].fixtures.append(AlignmentPinsData(id: UUID(),
                                                        name: AlignmentPins.defaultName,
                                                        diameter: spec.diameter,
                                                        offset: spec.offset))
        return nil
    }

    /// The Diameter and Offset fields of a stock's pins. Returns a message when they would not fit
    /// the stock; nothing changes then.
    func setAlignmentPins(stockID: UUID, fixtureID: UUID, diameter: Double, offset: Double) -> String? {
        guard let s = stocks.firstIndex(where: { $0.id == stockID }),
              let f = stocks[s].fixtures.firstIndex(where: { $0.id == fixtureID }) else {
            return nil
        }
        do {
            _ = try AlignmentPins.centers(on: stocks[s].stock,
                                          spec: AlignmentPinsSpec(diameter: diameter, offset: offset))
        } catch {
            return error.localizedDescription
        }
        stocks[s].fixtures[f].diameter = diameter
        stocks[s].fixtures[f].offset = offset
        return nil
    }

    /// Takes the fixtures off a stock. The setups on it have nothing left to use, so their checkbox
    /// goes off.
    func removeFixtures(from stockID: UUID) {
        guard let index = stocks.firstIndex(where: { $0.id == stockID }), !stocks[index].fixtures.isEmpty else {
            return
        }
        var updated = setups
        for position in updated.indices where updated[position].stockID == stockID {
            updated[position].usesFixtures = false
        }
        setups = updated
        stocks[index].fixtures = []
    }

    /// Keeps the canvas objects that draw and cut the fixtures in step with the stocks'
    /// definitions: one object per fixture, built for the stock it is attached to. The ones of
    /// stocks the active setup isn't on are kept too (their operations still need them) and are
    /// just not shown (see `applyActivePlacement`).
    private func syncFixtureObjects() {
        var wanted: [(fixture: AlignmentPinsData, stock: ProjectStock)] = []
        for entry in stocks {
            for fixture in entry.fixtures {
                wanted.append((fixture, entry))
            }
        }
        let wantedIDs = Set(wanted.map(\.fixture.id))
        for object in canvasState.objects where object.isParametric && !wantedIDs.contains(object.id) {
            canvasState.removeObject(object.id)
        }
        for item in wanted {
            let spec = item.fixture.spec
            // One that doesn't fit its stock any more is left as it is
            guard let rebuilt = try? AlignmentPins.makeObject(id: item.fixture.id,
                                                              name: item.fixture.name,
                                                              spec: spec,
                                                              stock: item.stock.stock) else {
                continue
            }
            rebuilt.fixtureStockID = item.stock.id

            guard let existing = canvasState.object(withID: item.fixture.id) else {
                canvasState.add(rebuilt, select: false)
                continue
            }
            existing.fixtureStockID = item.stock.id
            if existing.alignmentPins == spec,
               existing.position == rebuilt.position,
               existing.originalSize == rebuilt.originalSize {
                continue
            }
            canvasState.objectWillChange.send()
            existing.adoptGeometry(of: rebuilt)
            existing.alignmentPins = spec
            canvasState.onObjectsChanged?()
        }
    }

    /// The canvas shows one stock: the active setup's.
    private func syncCanvasStock() {
        let stock = activeStock
        if canvasState.stock != stock {
            canvasState.stock = stock
        }
    }

    /// Whether what a setup cuts depends on the shape and size of its stock: a turned setup is
    /// built from it, and so is a facing of the whole stock.
    private func cutsDependOnStockGeometry(in setup: Setup) -> Bool {
        setup.angle != 0 || operations.contains { $0.setupID == setup.id && $0.cutsWholeStock }
    }

    /// Whether a setup moved to a stock of another shape or size, which outdates that setup's results.
    private func stockGeometryChanged(from old: [Setup], to new: [Setup]) -> Bool {
        let before = Dictionary(old.map { ($0.id, geometry(ofStock: $0.stockID, in: stocks)) },
                                uniquingKeysWith: { first, _ in first })
        return new.contains { setup in
            guard let previous = before[setup.id] else {
                return false
            }
            return previous != geometry(ofStock: setup.stockID, in: stocks) && cutsDependOnStockGeometry(in: setup)
        }
    }

    /// Whether a stock changed its shape or size, which outdates the results of the setups on it.
    private func stockGeometryChanged(from old: [ProjectStock], to new: [ProjectStock]) -> Bool {
        setups.contains { setup in
            geometry(ofStock: setup.stockID, in: old) != geometry(ofStock: setup.stockID, in: new)
                && cutsDependOnStockGeometry(in: setup)
        }
    }

    private func geometry(ofStock id: UUID, in list: [ProjectStock]) -> StockGeometry? {
        (list.first { $0.id == id } ?? list.first)?.stock.geometry
    }

    func setup(withID id: UUID?) -> Setup? {
        id.flatMap { id in setups.first { $0.id == id } }
    }

    /// The operation's setup. An operation whose setup is gone (it was saved without setups) is in the first.
    func setup(for operation: OperationData) -> Setup {
        setup(withID: operation.setupID) ?? setups[0]
    }

    func operations(in setupID: UUID) -> [OperationData] {
        operations.filter { $0.setupID == setupID }
    }

    /// The map into the operation's setup. Throws a message for the Generate button when this
    /// stock or angle can't be handled (see `SetupFrame.make`).
    func setupFrame(for operation: OperationData) throws -> SetupFrame {
        let setup = setup(for: operation)
        return try SetupFrame.make(setup: setup, stock: stock(for: setup))
    }

    /// Reads the Z of a chamfer's picked STEP edges from the geometry, in the operation's setup frame
    /// (0 = the top of the stock), into its settings. Without STEP edges the Z is cleared, and the
    /// library's default applies (the bevel's top at the top of the stock).
    private func refreshChamferEdgeZ(_ operation: inout OperationData) {
        guard operation.options.kind == .chamfer else {
            return
        }
        let heights = operation.stepTargets.isEmpty
            ? nil
            : stepWorkspace.chamferEdgeHeights(for: operation.stepTargets, frame: frameOrIdentity(for: operation))
        operation.options.chamferUpperEdgeZ = heights?.upper
        operation.options.chamferLowerEdgeZ = heights?.lower
    }

    /// For the places that only need a best guess (the suggested depth): identity when the
    /// frame can't be made, and Generate then reports why.
    private func frameOrIdentity(for operation: OperationData) -> SetupFrame {
        (try? setupFrame(for: operation)) ?? .identity
    }

    /// The map into the active setup, for the 3D canvas to turn the stock and model with:
    /// identity when the stock or angle can't be handled (Generate says why).
    var activeSetupFrame: SetupFrame {
        // With an object or a body selected no setup is active: the part is shown as it is placed
        guard isSetupSelected, let setup = setups.first(where: { $0.id == activeSetupID }) else {
            return .identity
        }
        return (try? SetupFrame.make(setup: setup, stock: stock(for: setup))) ?? .identity
    }

    /// Set while the view switches to another object's setup: the canvas shows its face at once
    /// instead of flipping the stock. Not published; cleared on the next run loop turn.
    var skipsFlipAnimation = false

    /// Runs a change that may move the canvas to another object's setup, without the flip.
    func withoutFlipAnimation(_ change: () -> Void) {
        skipsFlipAnimation = true
        change()
        DispatchQueue.main.async { [weak self] in
            self?.skipsFlipAnimation = false
        }
    }

    func activateSetup(_ id: UUID) {
        guard setups.contains(where: { $0.id == id }) else {
            return
        }
        activeSetupID = id
    }

    /// Adds a setup at the end and makes it the active one. Unless a `stockID` is given it is cut
    /// from the active setup's stock. With `inheritingFixtures` it also uses that stock's fixtures
    /// when the active setup does (turning the part over keeps the alignment pins).
    @discardableResult
    func addSetup(face: SetupFace,
                  axis: SetupAxis? = nil,
                  stockID: UUID? = nil,
                  inheritingFixtures: Bool = false) -> UUID {
        let axis = face.hasChoiceOfAxis ? (axis ?? face.axis) : face.axis
        let taken = Set(setups.map(\.name))
        let active = setups.first { $0.id == activeSetupID } ?? setups[0]
        let onSameStock = stockID == nil || stockID == active.stockID
        let setup = Setup(face: face,
                          axis: axis,
                          name: Setup.uniqueName(for: face, axis: axis, among: taken),
                          stockID: stockID ?? active.stockID,
                          usesFixtures: inheritingFixtures && onSameStock && active.usesFixtures)
        setups.append(setup)
        activeSetupID = setup.id
        return setup.id
    }

    /// Ends the opposite pair a setup is in; both keep the stock they share.
    private func unlinkOpposite(of id: UUID) {
        guard let setup = setup(withID: id), let partnerID = setup.oppositeID else {
            return
        }
        var updated = setups
        for index in updated.indices where updated[index].id == id || updated[index].id == partnerID {
            updated[index].oppositeID = nil
        }
        setups = updated
    }

    /// Adds the setup on the face opposite to `id`'s (bottom for a top, back for a front, right for
    /// a left, and the other way round), cut from the same stock and on the same objects. The two
    /// are a pair: the stock is shared, so editing it from one changes the other. Returns nil when
    /// the setup has no opposite face or already has its partner.
    @discardableResult
    func addOppositeSetup(of id: UUID, axis: SetupAxis? = nil) -> UUID? {
        guard let index = setups.firstIndex(where: { $0.id == id }),
              let face = setups[index].face,
              !setups.contains(where: { $0.id == setups[index].oppositeID }) else {
            return nil
        }
        let source = setups[index]
        let opposite = face.opposite
        // The axis the part is turned over on: only a choice for the bottom
        let flipAxis = opposite.hasChoiceOfAxis ? (axis ?? opposite.axis) : opposite.axis
        var partner = Setup(face: opposite,
                            axis: flipAxis,
                            name: Setup.uniqueName(for: opposite, axis: flipAxis, among: Set(setups.map(\.name))),
                            stockID: source.stockID,
                            usesFixtures: source.usesFixtures)
        partner.items = source.items
        partner.groupID = source.groupID
        partner.oppositeID = source.id
        var updated = setups
        updated[index].oppositeID = partner.id
        updated.append(partner)
        setups = updated
        activeSetupID = partner.id
        return partner.id
    }

    /// A copy of a setup right after it, with copies of its operations (same objects, same stock and
    /// fixtures, same cuts). Made to be changed afterwards, e.g. cut from another stock. Becomes
    /// the active setup. A rest operation's copy stays linked to the copy of its pocket.
    @discardableResult
    func duplicateSetup(_ id: UUID) -> UUID? {
        guard let index = setups.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        var copy = setups[index]
        copy.id = UUID()
        // A copy is not part of the original's opposite pair
        copy.oppositeID = nil
        let taken = Set(setups.map(\.name))
        var number = 2
        while taken.contains("\(copy.name) \(number)") {
            number += 1
        }
        copy.name = "\(copy.name) \(number)"
        var updated = setups
        updated.insert(copy, at: index + 1)
        setups = updated

        var newIDs: [UUID: UUID] = [:]
        var copies = operations(in: id).map { operation -> OperationData in
            var duplicate = operation
            duplicate.id = UUID()
            duplicate.setupID = copy.id
            newIDs[operation.id] = duplicate.id
            return duplicate
        }
        for position in copies.indices {
            if let source = copies[position].options.restSourceID, let linked = newIDs[source] {
                copies[position].options.restSourceID = linked
            }
        }
        operations = Self.orderedBySetup(operations + copies, setups: setups)
        activeSetupID = copy.id
        return copy.id
    }

    /// Sets which objects a setup includes. An empty list includes every object. Placements already
    /// set for objects that stay in are kept. Outdates the setup's operations (see `setups`' `didSet`).
    func setSetupObjects(_ id: UUID, to objectIDs: [UUID]) {
        guard let index = setups.firstIndex(where: { $0.id == id }) else {
            return
        }
        let kept = Dictionary(setups[index].items.map { ($0.objectID, $0.positionOverride) },
                              uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        let items = objectIDs.filter { seen.insert($0).inserted }
            .map { SetupItem(objectID: $0, positionOverride: kept[$0] ?? nil) }
        guard setups[index].items != items else {
            return
        }
        setups[index].items = items
    }

    /// Gives an object its own position in a setup, or with nil puts it back on the global one.
    /// The object must be one the setup lists: a setup that includes everything gets its items
    /// from `setSetupObjects` first.
    func setPositionOverride(_ position: ObjectPosition?, for objectID: UUID, inSetup id: UUID) {
        // A setup that includes everything lists its objects first, so one can carry a position
        if position != nil, let own = setups.first(where: { $0.id == id }), own.items.isEmpty {
            setSetupObjects(id, to: regularObjectIDs)
        }
        applyPositionOverride(position, for: objectID, inSetup: id)
        // The opposite faces hold the same part, so it sits in the same place in all of them
        guard let setup = setups.first(where: { $0.id == id }) else {
            return
        }
        for partner in oppositeSetups(of: setup, including: objectID) {
            if partner.items.isEmpty {
                // A setup that includes everything lists its objects first, so one can carry a position
                setSetupObjects(partner.id, to: regularObjectIDs)
            }
            applyPositionOverride(position, for: objectID, inSetup: partner.id)
        }
    }

    /// The setups on the face opposite to `setup`'s that cut `objectID` from the same stock (the
    /// partner it was paired with is always one), where the object has to sit as in `setup`.
    func oppositeSetups(of setup: Setup, including objectID: UUID) -> [Setup] {
        setups.filter { other in
            other.id != setup.id && other.includes(objectID)
                && (other.id == setup.oppositeID
                    || (other.stockID == setup.stockID && setup.face != nil && other.face == setup.face?.opposite))
        }
    }

    /// The position of an object in a setup: its own, or else the one set in an opposite-face setup,
    /// so the part does not move when the stock is turned over. nil: the global position.
    func effectiveOverride(for objectID: UUID, in setup: Setup) -> ObjectPosition? {
        if let own = setup.positionOverride(for: objectID) {
            return own
        }
        return oppositeSetups(of: setup, including: objectID)
            .lazy.compactMap { $0.positionOverride(for: objectID) }.first
    }

    /// One setup's position of an object, without touching its opposite partner.
    private func applyPositionOverride(_ position: ObjectPosition?, for objectID: UUID, inSetup id: UUID) {
        guard let index = setups.firstIndex(where: { $0.id == id }),
              let itemIndex = setups[index].items.firstIndex(where: { $0.objectID == objectID }),
              setups[index].items[itemIndex].positionOverride != position else {
            return
        }
        setups[index].items[itemIndex].positionOverride = position
    }

    /// Marks a setup as made for a group (or with nil as a plain one). Its items are not touched.
    func setSetupGroup(_ id: UUID, to groupID: UUID?) {
        guard let index = setups.firstIndex(where: { $0.id == id }),
              setups[index].groupID != groupID else {
            return
        }
        setups[index].groupID = groupID
    }

    func renameSetup(_ id: UUID, to name: String) {
        let trimmed = name.trimmed
        guard !trimmed.isEmpty, let index = setups.firstIndex(where: { $0.id == id }),
              setups[index].name != trimmed else {
            return
        }
        setups[index].name = trimmed
    }

    /// Turns a setup to another face. Its operations are outdated by it (see `setups`' `didSet`).
    /// A name that was just the old face's ("Front 2" included) follows the face.
    func setSetupFace(_ id: UUID, to face: SetupFace, axis: SetupAxis? = nil) {
        let axis = face.hasChoiceOfAxis ? (axis ?? face.axis) : face.axis
        guard let index = setups.firstIndex(where: { $0.id == id }),
              setups[index].angle != face.angle || setups[index].axis != axis else {
            return
        }
        let wasDefaultName = setups[index].face.map { old in
            let base = Setup.baseName(for: old, axis: setups[index].axis)
            return setups[index].name == base || setups[index].name.hasPrefix(base + " ")
        } ?? false
        setups[index].angle = face.angle
        setups[index].axis = axis
        // Turned to another face, it is no longer the opposite of its partner
        unlinkOpposite(of: id)
        if wasDefaultName {
            let others = Set(setups.enumerated().filter { $0.offset != index }.map(\.element.name))
            setups[index].name = Setup.uniqueName(for: face, axis: axis, among: others)
        }
    }

    /// Which axis a flipped face turns about, i.e. which way its shapes mirror: about X they mirror
    /// in Y, about Y in X. Only the bottom has a choice. Its operations are outdated by it.
    func setSetupAxis(_ id: UUID, to axis: SetupAxis) {
        guard let face = setups.first(where: { $0.id == id })?.face, face.hasChoiceOfAxis else {
            return
        }
        setSetupFace(id, to: face, axis: axis)
    }

    /// Moves a setup to `newIndex` in the machining order; its operations go with it.
    func moveSetup(_ id: UUID, to newIndex: Int) {
        guard let from = setups.firstIndex(where: { $0.id == id }) else {
            return
        }
        let to = min(max(newIndex, 0), setups.count - 1)
        guard from != to else {
            return
        }
        var reordered = setups
        reordered.insert(reordered.remove(at: from), at: to)
        setups = reordered
        operations = Self.orderedBySetup(operations, setups: setups)
        updateToolpathPreview()
    }

    /// Deletes a setup and the operations cut in it. The last one can't be deleted.
    func deleteSetup(_ id: UUID) {
        guard setups.count > 1, setups.contains(where: { $0.id == id }) else {
            return
        }
        for operation in operations(in: id) {
            deleteOperation(operation.id)
        }
        unlinkOpposite(of: id)
        setups.removeAll { $0.id == id }
        if activeSetupID == id {
            activeSetupID = setups[0].id
        }
    }

    /// Puts saved setups back (a project was opened) and attaches the operations that have none.
    /// Not a user edit, but it does report through `onSetupsChanged`.
    func restoreSetups(_ saved: [Setup]) {
        setups = saved.isEmpty ? [Setup(face: .top, stockID: stocks[0].id)] : saved
        activeSetupID = setups[0].id
        operations = Self.orderedBySetup(operations, setups: setups)
    }

    private static func items(of setups: [Setup]) -> [UUID: [SetupItem]] {
        Dictionary(setups.map { ($0.id, $0.items) }, uniquingKeysWith: { first, _ in first })
    }

    private static func orientations(of setups: [Setup]) -> [UUID: SetupOrientation] {
        Dictionary(setups.map { ($0.id, $0.orientation) }, uniquingKeysWith: { first, _ in first })
    }

    /// Every operation in a setup that exists (the first when it has none or its setup is gone), and
    /// the list in setup order, each setup keeping the operations' own order.
    private static func orderedBySetup(_ operations: [OperationData], setups: [Setup]) -> [OperationData] {
        guard let first = setups.first else {
            return operations
        }
        let rank = Dictionary(setups.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        var list = operations
        for index in list.indices where list[index].setupID.flatMap({ rank[$0] }) == nil {
            list[index].setupID = first.id
        }
        return list.enumerated().sorted { a, b in
            let ra = a.element.setupID.flatMap { rank[$0] } ?? 0
            let rb = b.element.setupID.flatMap { rank[$0] } ?? 0
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    private static func defaultOperation() -> OperationData {
        var operation = OperationData(id: UUID(),
                                    name: "Contour 1",
                                    tool: Tool(id: UUID(),
                                               name: "3.175mm",
                                               shankDiameter: 3.175,
                                               toolDiameter: 3.175,
                                               cuttingHeight: 12,
                                               type: .endMill,
                                               group: nil,
                                               tipAngle: nil,
                                               presets: []),
                                    startZ: 0,
                                    endZ: -1,
                                    contour: .onContour,
                                    ramping: RampingSettings(enabled: true,
                                                             type: .linear,
                                                             angle: 2,
                                                             length: 10),
                                    feedRate: 800,
                                    plungeRate: 400,
                                    spindleRPM: 12000,
                                    stepDown: 0.1,
                                    stepOverPercent: 40,
                                    safeZ: 3)
        operation.applyDefaults(for: operation.options.kind)
        return operation
    }

    // MARK: Holding tabs preview

    /// Keeps the canvas's holding tabs in step with the open operation: they are drawn while a
    /// contour operation with tabs and shapes is open, and not otherwise. A no-op while nothing
    /// changed, so it is cheap to call after any edit.
    private func syncHoldingTabs() {
        guard let id = selectedOperationID,
              let operation = operations.first(where: { $0.id == id }),
              operation.options.kind == .contour,
              !operation.options.contourTabs.isEmpty,
              !operation.targets.isEmpty else {
            canvasState.setHoldingTabs(nil)
            return
        }
        canvasState.setHoldingTabs(D2_CanvasState.HoldingTabsOverlay(targets: operation.targets,
                                                                     tabs: operation.options.contourTabs))
    }

    // MARK: Shape picking

    /// Keeps the canvas's picking mode in step with the open operation: opening
    /// one starts picking shapes for it, switching moves picking over to the new
    /// one, closing it stops picking.
    private func syncPickingWithSelection() {
        // A rest operation has no shapes of its own, so nothing is picked while one is open
        let wanted = selectedOperationID.flatMap { id in
            operations.first { $0.id == id }?.options.isRest == true ? nil : id
        }
        guard pickingOperationID != wanted else {
            return
        }
        if pickingOperationID != nil {
            endPicking()
        }
        if let wanted {
            beginPicking(for: wanted)
        }
    }

    private func beginPicking(for id: UUID) {
        guard let operation = operations.first(where: { $0.id == id }) else {
            return
        }
        // A rest operation has no shapes of its own: it is linked to a pocket
        guard !operation.options.isRest else {
            return
        }
        // Set before seeding the canvas: seeding can prune stale targets and
        // report that back through applyPickedPaths, which needs this id.
        pickingOperationID = id
        canvasState.beginPickingPaths(initial: operation.targets)
        // The same operation is picked in the 3D canvas, where the shapes are STEP edges
        stepWorkspace.beginPicking(targets: operation.stepTargets) { [weak self] importID, edges in
            self?.applyPickedSTEPEdges(importID: importID, edges: edges)
        }
    }

    func endPicking() {
        pickingOperationID = nil
        canvasState.endPickingPaths()
        stepWorkspace.endPicking()
    }

    /// The edges of one model were clicked while an operation is open: they are written into
    /// the operation live, like picked shapes. The edges of other models stay as they were.
    private func applyPickedSTEPEdges(importID: UUID, edges: Set<STEP.EdgeID>) {
        guard let id = pickingOperationID,
              let index = operations.firstIndex(where: { $0.id == id }) else {
            return
        }
        let old = operations[index].stepTargets
        let oldOfModel = Set(old.filter { $0.importID == importID }.map(\.edgeID))
        var updated = old.filter { $0.importID != importID || edges.contains($0.edgeID) }
        updated += edges.subtracting(oldOfModel)
            .sorted { ($0.bodyID.entityID, $0.entityID) < ($1.bodyID.entityID, $1.entityID) }
            .map(STEPEdgeTarget.init)
        guard updated != old else {
            return
        }

        var operation = operations[index]
        operation.stepTargets = updated
        refreshChamferEdgeZ(&operation)
        // End Z follows the selection until it is set by hand: it still equals the depth of
        // the previous selection, or (no previous one) the operation's default depth.
        let frame = frameOrIdentity(for: operation)
        if let depth = stepWorkspace.suggestedEndZ(for: updated, frame: frame) {
            let previous = stepWorkspace.suggestedEndZ(for: old, frame: frame)
            let reference = previous ?? operation.options.kind.defaults.endZ
            let followsSelection = reference.map { abs(operation.endZ - $0) < 1e-6 } ?? true
            if followsSelection {
                operation.endZ = depth
            }
        }
        operations[index] = operation
    }

    // MARK: Toolpath generation

    /// Opening an operation calculates it, so its preview is there without pressing Generate (which
    /// stays for refreshing it after an edit). Skipped when the operation can't be generated yet
    /// (no shapes, a tool that can't do the operation: the same conditions that disable the
    /// button, so opening one doesn't open on an error) and when its result is still current.
    private func generateIfNeeded(_ id: UUID?) {
        guard let id,
              let operation = operations.first(where: { $0.id == id }),
              operation.hasGeometry,
              operation.toolCompatibilityWarning == nil else {
            return
        }
        if let generation = generations[id], generation.isCurrent(for: operation) {
            return
        }
        generateToolpaths(for: id)
    }

    /// "All toolpaths" is on and none is open: calculates every operation that has no current
    /// result (the others come from the cache). Each one is generated in its own setup's frame.
    private func generateAllIfNeeded() {
        guard showsAllToolpaths, selectedOperationID == nil else {
            return
        }
        for operation in operations where setup(for: operation).id == activeSetupID {
            generateIfNeeded(operation.id)
        }
    }

    private var refreshAllTask: Task<Void, Never>?

    /// Same as `generateAllIfNeeded`, a moment later and once for a burst of changes: dragging an
    /// object discards every result over and over, and they should be calculated after it settles.
    private func scheduleAllOperationsRefresh() {
        guard showsAllToolpaths else {
            return
        }
        refreshAllTask?.cancel()
        refreshAllTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else {
                return
            }
            self?.generateAllIfNeeded()
        }
    }

    /// Runs StratumCAM for the operation `id`; the outcome lands in `generations`, where the
    /// operation's cell reads it from. The work itself is `OperationGenerationStore`'s.
    func generateToolpaths(for id: UUID) {
        guard let index = operations.firstIndex(where: { $0.id == id }), !generatingIDs.contains(id) else {
            return
        }
        // The edge's Z is read from the geometry in the setup's current frame, which may have
        // changed since the edges were picked.
        var refreshed = operations[index]
        refreshChamferEdgeZ(&refreshed)
        if refreshed.options != operations[index].options {
            operations[index] = refreshed
        }
        let operation = operations[index]

        // A rest operation is generated from the pocket it is linked to
        let linkedSource = operation.options.restSourceID.flatMap { sourceID in
            operations.first { $0.id == sourceID }
        }
        generationStore.generate(operation,
                                 linkedSource: linkedSource,
                                 frame: { try self.setupFrame(for: operation) },
                                 stock: stock(for: operation),
                                 canvasState: canvasState,
                                 stepWorkspace: stepWorkspace)
    }

    /// Runs when `generations` changed: a result landed, was removed or became outdated.
    private func generationsDidChange() {
        revision &+= 1
        // The preview below depends on whether something is being scrubbed, so sort that out first
        syncScrub(refreshPreview: false)
        updateToolpathPreview()
    }

    /// Drops every result and abandons runs in flight (their tokens no longer match).
    func discardGenerations() {
        generationStore.discardAll()
        scheduleAllOperationsRefresh()
    }

    /// A rest operation's result is outdated once the pocket it is linked to is edited or deleted.
    private func refreshLinkedGenerations() {
        generationStore.refreshLinked(operations: operations)
    }

    /// The snapshot of the state the canvas overlay is built from.
    private var previewInput: ToolpathPreviewInput {
        ToolpathPreviewInput(canvasState: canvasState,
                             operations: operations,
                             setups: setups,
                             stocks: stocks,
                             activeSetupID: activeSetupID,
                             selectedOperationID: selectedOperationID,
                             showsAllToolpaths: showsAllToolpaths,
                             isSetupSelected: isSetupSelected,
                             showsRestAreas: showsRestAreas,
                             generations: generations)
    }

    /// Redraws the canvas's toolpath overlay (see `ToolpathPreviewController.updatePreview`).
    private func updateToolpathPreview() {
        preview.updatePreview(previewInput)
    }

    private func updateRestRegions() {
        preview.updateRestRegions(previewInput)
    }

    /// Keeps the canvas's scrub preview in step with the open operation (see
    /// `ToolpathPreviewController.syncScrub`). Cheap to call after any edit.
    private func syncScrub(refreshPreview: Bool = true) {
        preview.syncScrub(previewInput, refreshPreview: refreshPreview)
    }

    /// The scrub slider in the operation panel moved. Called on every tick of a drag.
    func setToolpathScrubStep(_ step: Int) {
        canvasState.setToolpathScrubStep(step)
    }

    private func applyPickedPaths(_ paths: [PathSelection]) {
        guard let id = pickingOperationID,
              let index = operations.firstIndex(where: { $0.id == id }) else {
            return
        }
        operations[index].targets = stampedTargets(paths)
    }

    @discardableResult
    func loadAndParseFileAt(_ url: URL,
                            restoring savedObjects: [AssetObjectData]? = nil,
                            stepImportID: UUID? = nil,
                            onSTEPFinished: @escaping @MainActor () -> Void = {}) -> D2_Object? {

        let imported: [D2_Object]

        switch url.pathExtension.lowercased() {
            case "step", "stp", "stl":
                stepWorkspace.load(STEPSourceReference(id: stepImportID ?? UUID(), name: url.lastPathComponent, url: url),
                                   onFinished: onSTEPFinished)
                return nil
            case "svg": imported = SVGImporter().parse(url: url).map { [$0] } ?? []
            case "dxf": imported = DXFImporter().parse(url: url).map { [$0] } ?? []
            case "zip": imported = GerberImporter().parse(url: url)
            default: return nil
        }

        var restored: [D2_Object] = []
        for parsed in imported {
            let object: D2_Object
            if let savedObjects {
                // The saved list is authoritative: omitted archive layers were deleted.
                guard let saved = savedObjects.first(where: { $0.name == parsed.name }) else {
                    continue
                }
                object = D2_Object(id: saved.id,
                                   name: parsed.name,
                                   paths: parsed.paths,
                                   entities: parsed.entities,
                                   contours: parsed.contours,
                                   position: CGPoint(x: saved.transform.x, y: saved.transform.y),
                                   originalSize: parsed.originalSize,
                                   width: max(saved.transform.width, 0.001))
                object.setRotation(saved.transform.rotation)
            } else {
                object = parsed
            }
            object.sourceAssetName = url.lastPathComponent
            restored.append(object)
            canvasState.add(object, select: false)
        }
        return restored.first
    }

    func clear() {
        stepWorkspace.clear()
        endPicking()
        discardGenerations()
        canvasState.removeAll()
        selectedOperationID = nil
        operations.removeAll()
        // Back to a lone top setup (the next project restores its own, see `restoreSetups`)
        stocks = [ProjectStock(stock: .defaultWorkpiece)]
        setups = [Setup(face: .top, stockID: stocks[0].id)]
        activeSetupID = setups[0].id
    }

    /// True-to-life scale (Points Per MM for current display)
    private(set) var trueToLifeScale: CGFloat = 2.8346

    /// Normalized slider position: 0.0 (min) ... 0.5 (1:1 scale) ... 1.0 (max)
    var sliderPosition: Double {
        get {
            // Map zoomScale -> normalized 0...1 range around trueToLifeScale
            let ratio = canvasState.zoomScale / trueToLifeScale
            let logRatio = log2(ratio) // 0 when 1:1
            let maxLog: Double = 3.3219 // log2(10) -> 10x range

            let normalized = (logRatio / maxLog + 1.0) / 2.0
            return min(max(normalized, 0.0), 1.0)
        }
        set {
            // Map normalized 0...1 slider position -> zoomScale
            let maxLog: Double = 3.3219
            let logRatio = (newValue * 2.0 - 1.0) * maxLog
            let ratio = pow(2.0, logRatio)

            canvasState.zoomScale = trueToLifeScale * ratio
        }
    }

    /// Call this on init or when the view moves to a new screen (see `TrueToLife.pointsPerMM`)
    func updateTrueToLifeScale(pointsPerMM: CGFloat) {
        guard pointsPerMM > 0 else {
            return
        }
        self.trueToLifeScale = pointsPerMM
    }

    func resetToTrueToLife() {
        canvasState.zoomScale = trueToLifeScale
    }
}
