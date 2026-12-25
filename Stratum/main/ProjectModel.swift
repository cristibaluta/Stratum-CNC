//
//  ProjectModel.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 01/09/2026.
//

/*
 ┌─────────────────────────────────────────────────────┐
 │              ProjectModel (Single Source)           │
 │  ✓ Owns ProjectData (persisted)                     │
 │  ✓ Loads/saves to disk                              │
 │  ✓ Triggers auto-save on ProjectData changes        │
 └────────────────────┬────────────────────────────────┘
                      │
      ┌───────────────┼───────────────┐
      ↓               ↓               ↓
   CAMModel      ControllerModel  GCodeStore
   (Temporary)   (Temporary)      (Temporary)


ProjectModel (owns ProjectData)
    │
    ├─→ Load phase:
    │   CAMModel.stocks = projectData.stocks (the project's stocks, with their fixtures)
    │   CAMModel.setups = projectData.setups (each points at one of the stocks by id)
    │   CAMModel.canvasState = parse assets from projectData.assets
    │   CAMModel.operations = load from operations.json, each tool looked up by id in tools.json
    │
    ├─→ Edit phase:
    │   User edits in CAMView subviews
    │   Changes flow to CAMModel published properties
    │   CAMModel notifies ProjectModel via callbacks
    │
    └─→ Save phase:
        ProjectModel updates ProjectData
        ProjectModel saves to disk
*/

import SwiftUI
import Combine
import StratumCAD

/// How the project was opened. Only `.project` has a CAM side; the other two
/// are Controller-only sessions started from the Projects page.
enum SessionKind {
    /// A saved project, or the "Try Without Project" scratch project.
    case project
    /// "Open Controller" from the Projects page.
    case controllerOnly
    /// "Import G-code" from the Projects page: the Controller showing one file.
    case gcodeFile
}

@MainActor
class ProjectModel: ObservableObject {

    /// Set by `ProjectsStore` right after creation, before the view appears.
    var sessionKind: SessionKind = .project

    /// Controller-only sessions have no CAM: its tab and CAM actions are hidden.
    var hidesCAM: Bool {
        sessionKind != .project
    }

    @Published var workspace: Workspace = .design {
        didSet {
            // Leaving the 2D drawing: CAM and the Controller work from what was drawn
            if oldValue == .design && workspace != .design {
                Task {
                    await syncCADDrawingToCAM()
                }
            }
        }
    }

    @Published var project: Project
    @Published var projectData: ProjectData {
        didSet {
            hasUnsavedChanges = true
        }
    }
    @Published var operations: [OperationData]?

    /// True from an edit until the debounced save has written it to disk.
    @Published private(set) var hasUnsavedChanges = false
    /// When the project was last written to disk; `nil` if it never was.
    @Published private(set) var lastSavedAt: Date?
    /// Why the last save failed; `nil` after a save that worked. Shown in the subtitle.
    @Published private(set) var saveError: String?
    /// Set when `project.json`, `tools.json` or `operations.json` exists but couldn't be read. Saving that
    /// file is then off, so the unreadable one is never overwritten. Shown in the subtitle.
    @Published private(set) var loadProblem: String?
    private var projectFileUnreadable = false
    private var toolsFileUnreadable = false
    private var operationsFileUnreadable = false
    private var cadFileUnreadable = false
    private var cadParametersUnreadable = false
    /// The drawing the CAM canvas was last made from, to leave CAM alone when it hasn't changed.
    private var syncedCADDocument: CAD.Document?

    /// What `tools.json` holds on disk. The project keeps its own copy of every tool it uses, so
    /// it opens the same on a computer whose tool library has other tools or other ids. A tool
    /// joins it as soon as an operation uses it (see `saveToolsIfNew`).
    private var storedTools: [Tool] = []

    /// `tools.json`, next to `operations.json`.
    private var toolsFile: URL {
        paths.operationsFile.deletingLastPathComponent().appendingPathComponent("tools.json")
    }

    /// What the subtitle shows instead of the save date, when something is wrong with the files.
    var storageProblem: String? {
        if let loadProblem {
            return loadProblem
        }
        if let saveError {
            return "Not saved: \(saveError)"
        }
        return nil
    }
    let paths: ProjectPaths

    @Published var camModel: CAMModel
    @Published var controllerModel = ControllerModel()
    /// The 2D CAD screen's canvas (StratumCAD)
    let cadModel = CADModel()

    @Published var gCodeStore = GCodeStore()

    /// The Operations panel's "send to controller" mode: rows show checkboxes, and the program
    /// is built from the checked ones. Kept here, not in the panel, so it lives as long as the
    /// project is open and is never written to the project file.
    @Published var isChoosingOperationsToSend = false
    /// The operations the user unticked. Stored the other way round so that every operation is
    /// ticked by default, new ones included.
    @Published var uncheckedOperationIDs: Set<UUID> = []
    @Published var joystickStore = GameControllerStore()

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    /// Starts / ends security-scoped access to the project folder. An external
    /// project's folder can only be written while its bookmark is active, so
    /// every write below goes through `withFolderAccess`. Internal and scratch
    /// projects use the defaults, which always succeed.
    private let beginFolderAccess: @MainActor () -> Bool
    private let endFolderAccess: @MainActor () -> Void

    // Rapid-fire edits (dragging an object, nudging it, live-typing in the inspector) only mark
    // the project as having unsaved changes. They reach the disk on a timer (`autosaveInterval`),
    // on the key actions of the operation panel (`saveIfNeeded`), and when the project closes.
    private static let autosaveInterval: TimeInterval = 30
    private var cancellables = Set<AnyCancellable>()
    private var loadedAssetNames = Set<String>()
    /// STEP, STL and 2D drawing loads still running; a preview is drawn once all are done.
    private var pendingPreviewSources = 0
    private var needsPreview = false

    init(project: Project,
         paths: ProjectPaths,
         beginFolderAccess: @escaping @MainActor () -> Bool = { true },
         endFolderAccess: @escaping @MainActor () -> Void = {}) {
        self.project = project
        self.paths = paths
        self.beginFolderAccess = beginFolderAccess
        self.endFolderAccess = endFolderAccess

        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()

        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601

        var projectData: ProjectData
        // Set when project.json exists but can't be used. The project then opens empty, and
        // nothing is written over the file (see `markUnreadable`).
        var unreadableMetadata: Error?

        do {
            let data = try Data(contentsOf: paths.projectMetadata)
            projectData = try decoder.decode(ProjectData.self, from: data)
            if let version = projectData.schemaVersion, version > ProjectData.currentSchemaVersion {
                throw ProjectError.newerFileVersion
            }
        } catch {
            print("Failed to load projects: \(error)")
            projectData = ProjectData(assets: nil)
            // A missing file is a new project, not a failure.
            if FileManager.default.fileExists(atPath: paths.projectMetadata.path) {
                unreadableMetadata = error
            }
        }
        // The folder identifies itself: keep the project's id and name in
        // project.json in step with the index (older files have a random id).
        projectData.id = project.id
        projectData.name = project.name
        self.projectData = projectData

        // The stocks are a list of the project, shared by its setups, and the fixtures hang on them.
        // A project saved before that (each setup carried its own stock, the alignment pins were
        // objects) is converted here; `projectData.stock` only seeds the list of one that had none.
        let migrated = ProjectStocks.migrate(setups: projectData.setups ?? [],
                                             stocks: projectData.stocks ?? [],
                                             legacyStock: projectData.legacyStock,
                                             legacyPins: projectData.alignmentPins ?? [])
        camModel = CAMModel(operations: [],
                            setups: migrated.setups,
                            stocks: migrated.stocks,
                            groups: projectData.objectGroups ?? [],
                            newStock: projectData.legacyStock ?? .defaultWorkpiece)

        if let unreadableMetadata {
            markUnreadable(paths.projectMetadata, error: unreadableMetadata)
        }
        // Read before the load, which already counts on it
        needsPreview = !paths.hasPreview
        loadProjectData()

        // Restore the Controller's XY offset, then keep project.json in step
        // with it. Restored before subscribing, so loading doesn't count as
        // an edit; `dropFirst` skips the value `$xyOffset` replays on subscribe.
        controllerModel.scene.xyOffset = projectData.xyOffset ?? .zero
        controllerModel.scene.$xyOffset
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] offset in
                guard let self, self.projectData.xyOffset != offset else {
                    return
                }
                self.projectData.xyOffset = offset
            }
            .store(in: &cancellables)

        // Faces added, renamed, turned, reordered or deleted. Wired after the load, which
        // restores the saved ones through the initializer, so opening is not an edit.
        camModel.onSetupsChanged = { [weak self] setups in
            self?.projectData.setups = setups
        }

        // Groups created, renamed, changed or dissolved
        camModel.onGroupsChanged = { [weak self] groups in
            self?.projectData.objectGroups = groups
        }

        // Stocks added, edited or removed, and their fixtures
        camModel.onStocksChanged = { [weak self] stocks in
            self?.projectData.stocks = stocks
        }

        // A command of the 2D CAD screen worked
        cadModel.onChanged = { [weak self] in
            self?.hasUnsavedChanges = true
        }

        camModel.onOperationsChanged = { [weak self] operations in
            self?.operations = operations
            self?.hasUnsavedChanges = true
            self?.saveToolsIfNew()
        }

        // Wired up only after the initial load/restore above has finished:
        // loadProjectData() itself calls camModel.loadAndParseFileAt for
        // every saved asset, which would otherwise fire this callback with
        // each object's just-created *default* transform and immediately
        // persist that over the real saved one, before restoreTransform has
        // a chance to apply it.
        camModel.onObjectsChanged = { [weak self] objects in
            self?.updateAssetTransforms(from: objects)
        }

        // A STEP body was moved, turned, scaled or deleted: remember it, like an object's transform.
        camModel.stepWorkspace.onBodyStateChanged = { [weak self] id, key, state in
            guard let self,
                  let index = self.projectData.assets?.firstIndex(where: { $0.stepImportID == id }) else {
                return
            }
            var states = self.projectData.assets?[index].stepBodies ?? [:]
            states[key] = state
            self.projectData.assets?[index].stepBodies = states
            self.hasUnsavedChanges = true
        }

        Timer.publish(every: Self.autosaveInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.saveIfNeeded()
            }
            .store(in: &cancellables)

        // Upgrade legacy assets before a new operation can reference their IDs.
        updateAssetTransforms(from: camModel.canvasState.objects)

        // A project converted to stocks as a list is written in the new shape by the next save.
        // `alignmentPins` is only what an older project had: its pins are fixtures of the stocks now.
        if migrated.didMigrate, !projectFileUnreadable {
            projectData.setups = camModel.setups
            projectData.stocks = camModel.stocks
            projectData.alignmentPins = nil
        }

        // A project with a 2D design opens on it; a new or empty one opens on CAM
        workspace = hasCADDrawing() ? .design : .manufacture

        // What the subtitle shows until something is saved in this session: the file's own date.
        lastSavedAt = (try? FileManager.default.attributesOfItem(atPath: paths.projectMetadata.path))?[.modificationDate] as? Date
        hasUnsavedChanges = migrated.didMigrate && !projectFileUnreadable

        drawPreviewIfReady()
    }

    /// Draws the card's picture again when it was deleted, or never made.
    func generatePreviewIfMissing() {
        let hasPreview = (try? withFolderAccess { paths.hasPreview }) ?? true
        needsPreview = !hasPreview
        drawPreviewIfReady()
    }

    private func previewSourceFinished() {
        pendingPreviewSources -= 1
        drawPreviewIfReady()
    }

    /// 3D models are drawn shaded; a project without any shows its 2D objects.
    private func drawPreviewIfReady() {
        guard needsPreview, pendingPreviewSources == 0 else {
            return
        }
        needsPreview = false

        let scenes = camModel.stepWorkspace.sources.compactMap {
            camModel.stepWorkspace.documents[$0.id]
        }
        if !scenes.isEmpty {
            updatePreview(from: scenes)
            return
        }
        // Alignment pins are fixtures, not part of the design
        let objects = camModel.canvasState.objects.filter {
            !$0.isParametric
        }
        let hasVisibleObjects = objects.contains {
            $0.isVisible
        }
        updatePreview(from: objects, ignoringVisibility: !hasVisibleObjects)
    }

    func loadProjectData() {
        // 1. Load assets and import into CAM, then restore each object's
        // saved position/scale/rotation on top of the freshly-parsed one.
        for asset in projectData.assets ?? [] {
            let url = paths.assetsDirectory.appendingPathComponent(asset.name)
            if Self.isSTEPAsset(asset.name) {
                do {
                    try loadSTEPAsset(asset)
                }
                catch {
                    let id = projectData.assets?.first(where: { $0.name == asset.name })?.stepImportID ?? asset.stepImportID ?? UUID()
                    camModel.stepWorkspace.reportFailure(
                        STEPSourceReference(id: id, name: asset.name, url: url),
                        message: String(describing: error))
                }
                continue
            }
            // An STL loads in the background, like a STEP file
            let isSTL = url.pathExtension.lowercased() == "stl"
            if isSTL {
                pendingPreviewSources += 1
            }
            let onFinished: @MainActor () -> Void = { [weak self] in
                if isSTL {
                    self?.previewSourceFinished()
                }
            }
            if let object = camModel.loadAndParseFileAt(url, restoring: asset.objects, onSTEPFinished: onFinished) {
                loadedAssetNames.insert(asset.name)
                if asset.objects == nil, let transform = asset.transform {
                    camModel.canvasState.restoreTransform(transform, objectID: object.id)
                }
            }
        }

        // The fixtures (alignment pins) are not loaded here: they are part of the stocks, and
        // `CAMModel` builds their objects from them.

        // 2. Load the project's tools; the operations below only know them by id
        let toolsUrl = toolsFile
        do {
            let data = try Data(contentsOf: toolsUrl)
            storedTools = try decoder.decode([Tool].self, from: data)
        } catch {
            print("Failed to load tools: \(error)")
            storedTools = []
            if FileManager.default.fileExists(atPath: toolsUrl.path) {
                markUnreadable(toolsUrl, error: error)
            }
        }
        decoder.userInfo[.projectTools] = Dictionary(storedTools.map { ($0.id, $0) },
                                                     uniquingKeysWith: { first, _ in first })

        // 3. Load operations and display in CAM
        let operations: [OperationData]
        let operationsUrl = paths.operationsFile
        do {
            let data = try Data(contentsOf: operationsUrl)
            operations = try decoder.decode([OperationData].self, from: data)
        } catch {
            print("Failed to load operations: \(error)")
            operations = []
            if FileManager.default.fileExists(atPath: operationsUrl.path) {
                markUnreadable(operationsUrl, error: error)
            }
        }
        self.operations = operations
        camModel.operations = operations

        // Only the active setup's objects are shown, and it is the first setup (the top):
        // `ensureDefaultSetups` selects it once everything has loaded
        camModel.ensureDefaultSetups()

        // 4. The 2D CAD drawing, with its history. It is replayed, so it arrives a moment later.
        pendingPreviewSources += 1
        Task {
            await loadCADDrawing()
            previewSourceFinished()
        }
    }

    /// Read right away, as the drawing itself is loaded a moment later.
    private func hasCADDrawing() -> Bool {
        let text = try? withFolderAccess {
            try String(contentsOf: paths.cadFile, encoding: .utf8)
        }
        guard let text else {
            return false
        }
        return CADModel.hasDrawing(json: text)
    }

    /// Reads `drawing.json`, `drawing-history.json` and `parameters.json` into the 2D CAD screen. Without
    /// the first there is no drawing to open (the parameters are still given to the library). A history that
    /// can't be read only means the drawing opens without it, and parameters that can't be read mean there
    /// are none (see `markUnreadable`).
    private func loadCADDrawing() async {
        let parameters = readCADParameters()
        let documentURL = paths.cadFile
        guard FileManager.default.fileExists(atPath: documentURL.path) else {
            if let parameters {
                do {
                    try await cadModel.loadParameters(json: parameters)
                } catch {
                    print("Failed to load the 2D parameters: \(error)")
                }
            }
            return
        }
        do {
            let (document, history) = try withFolderAccess { () -> (String, CADHistoryFile?) in
                let document = try String(contentsOf: documentURL, encoding: .utf8)
                var history: CADHistoryFile?
                if let data = try? Data(contentsOf: paths.cadHistoryFile) {
                    do {
                        history = try decoder.decode(CADHistoryFile.self, from: data)
                    } catch {
                        print("Failed to read the 2D drawing's history: \(error)")
                    }
                }
                return (document, history)
            }
            try await cadModel.restore(documentJSON: document,
                                       commands: history?.commands ?? [],
                                       index: history?.index ?? 0,
                                       parametersJSON: parameters)
            // The drawing is on the CAM canvas from the start, where it was left
            await syncCADDrawingToCAM()
        } catch {
            print("Failed to load the 2D drawing: \(error)")
            markUnreadable(documentURL, error: error)
        }
    }

    /// Makes the CAM canvas show the drawing as it is now. Does nothing when it already does.
    func syncCADDrawingToCAM() async {
        guard let document = await cadModel.currentDocument(), document != syncedCADDocument else {
            return
        }
        syncedCADDocument = document
        camModel.setCADDrawing(document, placement: projectData.cadPlacement)
    }

    /// The text of `parameters.json`, checked by the library, or nil when there is no such file or it can't
    /// be read. The unreadable file is kept as it is and not overwritten.
    private func readCADParameters() -> String? {
        let url = paths.cadParametersFile
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        do {
            return try withFolderAccess { () -> String in
                let text = try String(contentsOf: url, encoding: .utf8)
                try CADModel.checkParameters(json: text)
                return text
            }
        } catch {
            print("Failed to read the 2D parameters: \(error)")
            markUnreadable(url, error: error)
            return nil
        }
    }

    /// A file that exists couldn't be read. Keeps a copy, turns saving that file off (it would be
    /// replaced by the empty data the project opened with) and says so in the subtitle.
    private func markUnreadable(_ url: URL, error: Error) {
        let name = url.lastPathComponent
        if url == paths.projectMetadata {
            projectFileUnreadable = true
        } else if url == toolsFile {
            toolsFileUnreadable = true
        } else if url == paths.cadFile {
            cadFileUnreadable = true
        } else if url == paths.cadParametersFile {
            cadParametersUnreadable = true
        } else {
            operationsFileUnreadable = true
        }
        let backup = backUpUnreadableFile(at: url, beginAccess: beginFolderAccess, endAccess: endFolderAccess)
        let kept = backup.map { ", copy kept as \($0.lastPathComponent)" } ?? ""
        var what = "can't be read"
        if let projectError = error as? ProjectError, case .newerFileVersion = projectError {
            what = "was saved by a newer version of Stratum"
        }
        let message = "\(name) \(what)\(kept). Saving it is off."
        loadProblem = [loadProblem, message].compactMap { $0 }.joined(separator: " ")
    }

    func importAsset(from url: URL) throws -> AssetData {
        // Keep existing imports intact, even when a different source has the
        // same basename. A failed copy must not create a metadata entry.
        let fileManager = FileManager.default
        var assetDestination = paths.assetsDirectory.appendingPathComponent(url.lastPathComponent)
        var suffix = 2
        while fileManager.fileExists(atPath: assetDestination.path) {
            let stem = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
            assetDestination = paths.assetsDirectory.appendingPathComponent("\(stem) (\(suffix))\(ext)")
            suffix += 1
        }
        let destination = assetDestination
        try withFolderAccess {
            try fileManager.copyItem(at: url, to: destination)
        }

        // 2. Add asset to json
        var assets = projectData.assets ?? []
        let asset = AssetData(name: destination.lastPathComponent, transform: nil,
                              stepImportID: Self.isSTEPAsset(destination.lastPathComponent) ? UUID() : nil)
        assets.append(asset)
        projectData.assets = assets
        try saveProjectMetadata()

        return asset
    }

    static func isSTEPAsset(_ name: String) -> Bool {
        ["step", "stp"].contains(URL(fileURLWithPath: name).pathExtension.lowercased())
    }

    /// Source retention/reparse, not a serialized GPU mesh or D2_Object transform.
    /// Access must remain active until the asynchronous reader has finished.
    /// `generatePreview` is for a fresh import: once the model has loaded, its picture becomes the
    /// project's card preview. Reopening a project leaves the preview as it is.
    func loadSTEPAsset(_ asset: AssetData, generatePreview: Bool = false) throws {
        guard Self.isSTEPAsset(asset.name) else {
            return
        }
        let savedID = projectData.assets?.first(where: { $0.name == asset.name })?.stepImportID
        let id = savedID ?? asset.stepImportID ?? UUID()
        if savedID == nil,
           let index = projectData.assets?.firstIndex(where: { $0.name == asset.name }) {
            projectData.assets?[index].stepImportID = id
            try saveProjectMetadata()
        }
        guard beginFolderAccess() else {
            throw ProjectError.projectFolderMissing
        }
        let endAccess = endFolderAccess
        if let saved = projectData.assets?.first(where: { $0.name == asset.name })?.stepOffset ?? asset.stepOffset,
           saved.count == 3 {
            camModel.stepWorkspace.restoreLegacyOffset(SIMD3<Float>(Float(saved[0]), Float(saved[1]), Float(saved[2])), for: id)
        }
        if let face = projectData.assets?.first(where: { $0.name == asset.name })?.stepOrientation ?? asset.stepOrientation {
            camModel.stepWorkspace.restoreLegacyFace(face, for: id)
        }
        if let states = projectData.assets?.first(where: { $0.name == asset.name })?.stepBodies ?? asset.stepBodies {
            camModel.stepWorkspace.restoreBodyStates(states, for: id)
        }
        pendingPreviewSources += 1
        camModel.loadAndParseFileAt(paths.assetsDirectory.appendingPathComponent(asset.name), stepImportID: id,
                                   onSTEPFinished: { [weak self] in
            // Also called when the load failed or was cancelled, then there is no scene
            if generatePreview, let scene = self?.camModel.stepWorkspace.documents[id] {
                self?.updatePreview(from: [scene])
            }
            self?.previewSourceFinished()
            endAccess()
        })
    }

    func reloadSTEPSource(_ id: UUID) throws {
        guard let asset = projectData.assets?.first(where: { $0.stepImportID == id }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        try loadSTEPAsset(asset)
    }

    /// Deletes a row of the objects list. A STEP file of several bodies loses just that body (saved as
    /// deleted, so it stays gone after a reload); deleting a file's last body removes the file.
    func removeSTEPModel(_ id: UUID) throws {
        let workspace = camModel.stepWorkspace
        guard let source = workspace.sourceID(ofModel: id) else {
            return
        }
        if workspace.body(ofModel: id) != nil, workspace.remainingBodies(inSource: source) > 1 {
            workspace.removeBody(model: id)
            return
        }
        try removeSTEPSource(source)
    }

    func removeSTEPSource(_ id: UUID) throws {
        let previous = projectData.assets
        projectData.assets?.removeAll { $0.stepImportID == id }
        do {
            try saveProjectMetadata()
        }
        catch {
            projectData.assets = previous
            throw error
        }
        // Leave the source copy on disk; only referenced assets reopen. Avoid
        // deleting data while an in-flight mapped reader is finishing cancellation.
        camModel.stepWorkspace.remove(id)
    }

    /// Draws the canvas objects into the project's `preview.png`, the picture on its card.
    /// Called right after an import has put the new object on the canvas.
    func updatePreview(from objects: [D2_Object], ignoringVisibility: Bool = false) {
        guard let data = ProjectPreviewRenderer.pngData(for: objects, ignoringVisibility: ignoringVisibility) else {
            return
        }
        writePreview(data)
    }

    /// Draws 3D models, shaded and isometric, into `preview-3d.png`. Called when they have finished
    /// loading. Big models have many triangles, so the drawing is off the main thread.
    func updatePreview(from scenes: [STEPDocumentScene]) {
        let triangles = scenes.flatMap { $0.arrangedTriangles }
        // A model that couldn't be tessellated has no faces: its edges are drawn instead
        let geometries = scenes.map { $0.arrangedGeometry }

        Task { [weak self] in
            let picture = await Task.detached(priority: .utility) { () -> (data: Data, isShaded: Bool)? in
                if let data = ProjectPreviewRenderer.pngData(forTriangles: triangles) {
                    return (data: data, isShaded: true)
                }
                guard let first = geometries.first else {
                    return nil
                }
                let merged = STEPDisplayGeometry(origin: first.origin, bodies: geometries.flatMap { $0.bodies })
                return ProjectPreviewRenderer.pngData(forSTEP: merged).map { (data: $0, isShaded: false) }
            }.value
            guard let picture else {
                return
            }
            self?.writePreview(picture.data, isShaded: picture.isShaded)
        }
    }

    /// Writes one preview file and removes the other, so the card never shows an old picture.
    private func writePreview(_ data: Data, isShaded: Bool = false) {
        do {
            try withFolderAccess {
                let url = isShaded ? paths.shadedPreview : paths.preview
                let other = isShaded ? paths.preview : paths.shadedPreview
                try data.write(to: url, options: .atomic)
                if FileManager.default.fileExists(atPath: other.path) {
                    try FileManager.default.removeItem(at: other)
                }
            }
        } catch {
            print("Failed to write preview: \(error)")
        }
    }

    /// Mirrors each live canvas object's position/scale/rotation back into
    /// `projectData.assets`, matched by file name (the same name both
    /// `AssetData` and `D2_Object` use). Called whenever the canvas reports
    /// an object was added, removed, moved, resized, or rotated, so the
    /// transform on disk always matches what's currently on screen.
    private func updateAssetTransforms(from objects: [D2_Object]) {
        // The drawing is not an asset file: its placement is saved on its own
        if let placement = objects.first(where: \.isCADDrawing)?.cadPlacement,
           projectData.cadPlacement != placement {
            projectData.cadPlacement = placement
        }
        // The fixtures aren't an asset file either: they are saved with the stocks (`projectData.stocks`)
        guard var assets = projectData.assets, !assets.isEmpty else {
            return
        }

        loadedAssetNames.formUnion(objects.compactMap(\.sourceAssetName))
        for index in assets.indices where loadedAssetNames.contains(assets[index].name) {
            assets[index].objects = objects.filter { $0.sourceAssetName == assets[index].name }.map { object in
                AssetObjectData(id: object.id, name: object.name,
                                transform: AssetTransform(x: object.position.x, y: object.position.y,
                                                          width: object.width, height: object.height,
                                                          rotation: object.rotationDegrees))
            }
        }
        projectData.assets = assets
    }

    /// Flush pending edits before closing or quitting; debounce alone can lose
    /// the final edit when this model is released before its timer fires.
    /// Writes the project if something changed since the last save. Called by the timer and by
    /// the key actions (Done, Preview, new operation).
    func saveIfNeeded() {
        guard hasUnsavedChanges else {
            return
        }
        try? save()
    }

    /// Writes the project. A failure is kept in `saveError` for the subtitle (autosave and the
    /// key actions ignore the thrown error), and cleared by the next save that works.
    func save() throws {
        do {
            // The drawing is written even when the operations can't be, and the other way round
            var failure: Error?
            do {
                try saveProjectMetadata()
                try saveOperations()
            } catch {
                failure = error
            }
            do {
                try saveCADDrawing()
            } catch {
                failure = failure ?? error
            }
            if let failure {
                throw failure
            }
            // A command that came after the drawing was last read is still to be written
            hasUnsavedChanges = cadModel.needsSaving
            saveError = nil
        } catch {
            saveError = error.localizedDescription
            throw error
        }
    }

    private func saveProjectMetadata() throws {
        if projectFileUnreadable {
            throw ProjectError.fileUnreadable("project.json")
        }
        var stamped = projectData
        stamped.schemaVersion = ProjectData.currentSchemaVersion
        let data = try encoder.encode(stamped)
        try withFolderAccess {
            try data.write(to: paths.projectMetadata, options: .atomic)
        }
        lastSavedAt = Date()
    }

    /// Writes `tools.json`: the full data of every tool the operations use. With `pruning` the tools
    /// nothing uses any more are dropped; without it the ones already in the file stay, because
    /// `operations.json` on disk may still refer to them until the next full save.
    private func saveTools(pruning: Bool) throws {
        if toolsFileUnreadable {
            throw ProjectError.fileUnreadable("tools.json")
        }
        var tools: [Tool] = pruning ? [] : storedTools
        for tool in (operations ?? []).map(\.tool) {
            if let index = tools.firstIndex(where: { $0.id == tool.id }) {
                tools[index] = tool
            } else {
                tools.append(tool)
            }
        }
        let data = try encoder.encode(tools)
        try withFolderAccess {
            try data.write(to: toolsFile, options: .atomic)
        }
        storedTools = tools
    }

    /// A tool that was just picked (or created for a rest operation) is written to `tools.json`
    /// right away, so the operation that uses it can always be opened again.
    private func saveToolsIfNew() {
        let known = Set(storedTools.map(\.id))
        guard (operations ?? []).contains(where: { !known.contains($0.tool.id) }) else {
            return
        }
        try? saveTools(pruning: false)
    }

    private func saveOperations() throws {
        // Targets reference object IDs in project.json, and tools in tools.json, so persist those first.
        try saveProjectMetadata()
        // Before the tools are pruned: with an unreadable operations file nothing counts as using them.
        if operationsFileUnreadable {
            throw ProjectError.fileUnreadable("operations.json")
        }
        try saveTools(pruning: true)
        let data = try encoder.encode(operations)
        try withFolderAccess {
            try data.write(to: paths.operationsFile, options: .atomic)
        }
        lastSavedAt = Date()
        hasUnsavedChanges = false
    }

    /// Writes `drawing.json`, `drawing-history.json` and `parameters.json`, once the 2D CAD screen has been
    /// used: a project that never had a drawing doesn't get the files, and one that never had a parameter
    /// doesn't get the parameters file.
    private func saveCADDrawing() throws {
        guard cadModel.needsSaving else {
            return
        }
        if cadFileUnreadable {
            throw ProjectError.fileUnreadable("drawing.json")
        }
        guard let document = try cadModel.documentJSON() else {
            return
        }
        let history = try cadModel.historyData()
        let parameters = cadModel.parametersJSON()
        try withFolderAccess {
            try Data(document.utf8).write(to: paths.cadFile, options: .atomic)
            try history.write(to: paths.cadHistoryFile, options: .atomic)
            // A file that exists is written even when the last parameter was removed
            let hasFile = FileManager.default.fileExists(atPath: paths.cadParametersFile.path)
            if let parameters, !cadParametersUnreadable, cadModel.hasParameters || hasFile {
                try Data(parameters.utf8).write(to: paths.cadParametersFile, options: .atomic)
            }
        }
        cadModel.markSaved()
    }

    /// Runs `body` with the project folder's bookmark activated. Calls nest, so
    /// it's safe while the store is already holding access for the open project.
    private func withFolderAccess<T>(_ body: () throws -> T) throws -> T {
        guard beginFolderAccess() else {
            throw ProjectError.projectFolderMissing
        }
        defer {
            endFolderAccess()
        }
        return try body()
    }

    // MARK: CAM -> Controller

    /// "Preview in Controller": switches to the Controller and generates every operation that
    /// isn't ready, then builds the program from them, exactly as "Refresh from CAM" does there.
    /// The progress popover shows on the Controller's own button once it is on screen.
    ///
    /// `operations` is what the program is built from (the user's picks, in list order); nil sends
    /// all of them.
    func previewInController(operations: [OperationData]? = nil) {
        workspace = .controller
        gCodeStore.generateGCode(using: camModel, operations: operations)
    }

}
