//
//  ProjectsStore.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 25.08.2026.
//

import Foundation
import Observation
import Combine
#if os(macOS)
import AppKit
#endif

enum ProjectError: Error {
    case projectNotFound
    case projectAlreadyExists
    case assetImportFailed
    case notAProjectFolder
    /// An external project's folder can't be reached: deleted, moved, or on a drive that isn't mounted.
    case projectFolderMissing
    case bookmarkFailed
    /// A file that exists but couldn't be read when the project opened. It is never overwritten:
    /// the payload is the file's name.
    case fileUnreadable(String)
    /// A file saved by a newer version of the app: it is read-only for this one.
    case newerFileVersion
    /// The project is open in a window: close it before trashing or hiding it.
    case projectIsOpen
}

extension ProjectError: LocalizedError {
    var errorDescription: String? {
        switch self {
            case .projectNotFound: "The project can't be found."
            case .projectAlreadyExists: "A project with that name already exists."
            case .assetImportFailed: "The file couldn't be imported."
            case .notAProjectFolder: "That folder isn't a Stratum project."
            case .projectFolderMissing: "The project folder can't be reached."
            case .bookmarkFailed: "Access to the folder couldn't be kept."
            case .fileUnreadable(let name): "\(name) couldn't be read when the project opened, so it is left untouched."
            case .newerFileVersion: "This project was saved by a newer version of Stratum."
            case .projectIsOpen: "The project is open. Close its window first."
        }
    }
}

/// Copies a file that couldn't be read next to itself (`name.bak`, then `name.bak2`, ...) so a
/// later save can't destroy the only copy. A backup with the same content is reused instead of
/// adding another one on every open. Nil when the copy couldn't be made.
@MainActor
func backUpUnreadableFile(at url: URL,
                          beginAccess: @MainActor () -> Bool = { true },
                          endAccess: @MainActor () -> Void = {}) -> URL? {
    let fileManager = FileManager.default
    guard beginAccess() else {
        return nil
    }
    defer {
        endAccess()
    }

    var candidate = url.appendingPathExtension("bak")
    var number = 2
    while fileManager.fileExists(atPath: candidate.path) {
        if fileManager.contentsEqual(atPath: url.path, andPath: candidate.path) {
            return candidate
        }
        candidate = url.appendingPathExtension("bak\(number)")
        number += 1
    }
    do {
        try fileManager.copyItem(at: url, to: candidate)
        return candidate
    } catch {
        print("Failed to back up \(url.lastPathComponent): \(error)")
        return nil
    }
}

/// The bits of `project.json` needed to recognise a folder.
private struct ProjectIdentity: Decodable {
    let id: UUID
    let name: String?
}

@MainActor
final class ProjectsStore: ObservableObject {

    @Published private(set) var projects: [Project] = []

    /// What the store asks the UI to do. Installed by `WindowRouting` (macOS) or by the store
    /// itself (iOS), since the store can't reach the SwiftUI environment.
    struct WindowActions {
        /// Shows the window of a session: opens it, or brings it forward if it is already open.
        var showProject: (UUID) -> Void = { _ in }
        var showSplash: () -> Void = {}
    }

    /// The open projects, one per window, by session id.
    @Published private(set) var sessions: [UUID: ProjectSession] = [:]
    var windowActions = WindowActions()
    /// Set when the app is quitting, so closing the last window doesn't bring the splash back.
    var isQuitting = false
    #if !os(macOS)
    /// iOS shows one project at a time: the session `ContentView` is showing.
    @Published private(set) var currentSessionID: UUID?

    var currentSession: ProjectSession? {
        currentSessionID.flatMap { sessions[$0] }
    }
    #endif
    /// External projects whose folder couldn't be reached the last time
    /// bookmarks were resolved. They stay in the list.
    @Published private(set) var missingProjectIDs: Set<UUID> = []
    /// Set when something couldn't be opened (from the history, say). On iOS the root view shows
    /// it; on macOS it is shown here as an alert, once, whichever window is in front.
    @Published var openError: String? {
        didSet {
            #if os(macOS)
            presentOpenError()
            #endif
        }
    }

    /// Recently opened G-code files and projects, in `history.json`.
    let history = OpenHistory.shared

    /// Resolved folder of each reachable external project.
    private var resolvedDirectories: [UUID: URL] = [:]
    /// How many times security-scoped access is currently held per project,
    /// so overlapping users (open project + grid thumbnail) don't release
    /// each other's access.
    private var accessCounts: [UUID: Int] = [:]

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    private let documentsDirectory: URL
    private var indexFile: URL {
        documentsDirectory.appendingPathComponent("projects.json")
    }
    // TODO: clear the scratch after we leave the project?
    private var scratchDirectory: URL {
        documentsDirectory.appendingPathComponent(".stratum-scratch", isDirectory: true)
    }

    init(documentsDirectory: URL = ProjectPaths.appDocuments) {
        self.documentsDirectory = documentsDirectory
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()

        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601

        loadProjects()
        #if !os(macOS)
        installSingleWindowActions()
        #endif
    }

    #if os(macOS)
    private func presentOpenError() {
        guard let message = openError else {
            return
        }
        openError = nil
        // Not inline: the error can be set while a view update or the app's launch is under way
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Couldn't open"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
    #else
    private func installSingleWindowActions() {
        windowActions = WindowActions(
            showProject: { [weak self] id in
                self?.currentSessionID = id
            },
            showSplash: { [weak self] in
                self?.currentSessionID = nil
            })
    }
    #endif

    // MARK: - Loading

    func loadProjects() {
        guard FileManager.default.fileExists(atPath: indexFile.path) else {
            projects = []
            return
        }

        do {
            let data = try Data(contentsOf: indexFile)
            projects = try decoder.decode([Project].self, from: data)

            projects.sort {
                $0.modifiedAt > $1.modifiedAt
            }
        } catch {
            print("Failed to load projects: \(error)")
            projects = []
            // The next change rewrites the index; keep what is there now.
            let kept = backUpUnreadableFile(at: indexFile).map { " A copy was kept as \($0.lastPathComponent)." } ?? ""
            openError = "The project list (projects.json) couldn't be read.\(kept)"
        }
        resolveBookmarks()
    }

    // MARK: - Bookmarks and access

    func isMissing(_ project: Project) -> Bool {
        missingProjectIDs.contains(project.id)
    }

    /// Resolves every external project's bookmark. Stale bookmarks are
    /// re-created and the index rewritten; a folder that can't be reached
    /// (deleted, moved to the Trash, unmounted drive) is flagged as missing
    /// instead of being dropped from the list.
    func resolveBookmarks() {
        var indexChanged = false
        for index in projects.indices where projects[index].isExternal {
            if resolveBookmark(at: index) {
                indexChanged = true
            }
        }
        if indexChanged {
            do {
                try saveIndex()
            } catch {
                print("Failed to save refreshed bookmarks: \(error)")
            }
        }
    }

    /// Returns `true` when the project's bookmark data was refreshed and the
    /// index needs saving.
    private func resolveBookmark(at index: Int) -> Bool {
        let id = projects[index].id
        guard let data = projects[index].bookmark else {
            return false
        }

        resolvedDirectories[id] = nil
        missingProjectIDs.insert(id)

        guard let resolved = try? ProjectBookmark.resolve(data) else {
            return false
        }
        let url = resolved.url
        guard !url.path.contains("/.Trash/"),
              url.startAccessingSecurityScopedResource() else {
            return false
        }
        defer {
            url.stopAccessingSecurityScopedResource()
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
              FileManager.default.fileExists(atPath: url.appendingPathComponent("project.json").path) else {
            return false
        }

        resolvedDirectories[id] = url
        missingProjectIDs.remove(id)

        var changed = false
        // The folder was moved or renamed: the bookmark followed it.
        if projects[index].path != url.path {
            projects[index].path = url.path
            changed = true
        }
        // Stale: still resolves, but must be re-created while access is held.
        // If that fails the old data is kept; it still works for now.
        if resolved.isStale, let fresh = try? ProjectBookmark.make(for: url) {
            projects[index].bookmark = fresh
            changed = true
        }
        return changed
    }

    /// The project's folder, or `nil` for an external project that is missing.
    /// External folders are only readable while access is held; see
    /// `beginAccess` and `withAccess`.
    func directory(for project: Project) -> URL? {
        try? paths(for: project).projectDirectory
    }

    func paths(for project: Project) throws -> ProjectPaths {
        if project.isExternal {
            guard let directory = resolvedDirectories[project.id] else {
                throw ProjectError.projectFolderMissing
            }
            return ProjectPaths(projectDirectory: directory)
        }
        return try ProjectPaths(project: project, documentsDirectory: documentsDirectory)
    }

    /// Starts security-scoped access to an external project's folder. Every
    /// successful call must be paired with `endAccess`. Always succeeds for
    /// internal projects.
    @discardableResult
    func beginAccess(_ project: Project) -> Bool {
        guard project.isExternal else {
            return true
        }
        guard let url = resolvedDirectories[project.id] else {
            return false
        }
        let count = accessCounts[project.id, default: 0]
        if count == 0, !url.startAccessingSecurityScopedResource() {
            return false
        }
        accessCounts[project.id] = count + 1
        return true
    }

    func endAccess(_ project: Project) {
        guard project.isExternal, let count = accessCounts[project.id] else {
            return
        }
        if count <= 1 {
            accessCounts[project.id] = nil
            resolvedDirectories[project.id]?.stopAccessingSecurityScopedResource()
        } else {
            accessCounts[project.id] = count - 1
        }
    }

    /// Runs `body` with access to the project's folder; `nil` if it can't be reached.
    func withAccess<T>(to project: Project, _ body: (ProjectPaths) throws -> T) rethrows -> T? {
        guard beginAccess(project) else {
            return nil
        }
        defer {
            endAccess(project)
        }
        guard let paths = try? self.paths(for: project) else {
            return nil
        }
        return try body(paths)
    }

    func open(_ project: Project) {
        // The same folder in two models would overwrite each other's saves: bring that window
        // forward instead. `openWindow(value:)` with a value that is already open does that.
        if let existing = sessions.values.first(where: { !$0.isScratch && $0.project.id == project.id }) {
            existing.model.generatePreviewIfMissing()
            windowActions.showProject(existing.id)
            return
        }
        guard !isMissing(project), beginAccess(project) else {
            print("Project folder is not reachable: \(project.name)")
            openError = "\(project.name)'s folder can't be reached. It may have been moved, deleted, or be on a drive that isn't connected."
            return
        }
        guard let paths = try? self.paths(for: project) else {
            endAccess(project)
            return
        }
        #if !os(macOS)
        leaveCurrentSession()
        #endif
        // The session holds its access until its window closes.
        let model = ProjectModel(project: project,
                                 paths: paths,
                                 beginFolderAccess: { [weak self] in self?.beginAccess(project) ?? false },
                                 endFolderAccess: { [weak self] in self?.endAccess(project) })
        let session = ProjectSession(project: project, model: model, isScratch: false) { [weak self] in
            self?.endAccess(project)
        }
        sessions[session.id] = session
        history.recordProject(project, path: paths.projectDirectory.path)
        windowActions.showProject(session.id)
    }

    /// Called when a project's window goes away (or, on iOS, when the project is left).
    /// Saves, releases the folder, and brings the splash back after the last one.
    func closeSession(_ id: UUID) {
        guard let session = sessions[id] else {
            return
        }
        do {
            try session.model.save()
        } catch ProjectError.fileUnreadable(_) {
            // Saving was switched off on purpose to protect a file that couldn't be read:
            // there is nothing to save, and the project must still be closable.
        } catch {
            print("Failed to save \(session.project.name): \(error)")
            openError = "\(session.project.name) wasn't saved: \(error.localizedDescription)"
        }
        session.releaseResources()
        sessions[id] = nil

        if sessions.isEmpty, !isQuitting {
            windowActions.showSplash()
        }
    }

    /// Writes every open project: the app is quitting.
    func saveAll() {
        for session in sessions.values {
            try? session.model.save()
        }
    }

    #if !os(macOS)
    private func leaveCurrentSession() {
        if let id = currentSessionID {
            closeSession(id)
        }
    }
    #endif

    private func isOpen(_ project: Project) -> Bool {
        sessions.values.contains { !$0.isScratch && $0.project.id == project.id }
    }

    /// Reopens an entry of the history: a G-code file in a scratch session, or a project.
    /// Failures land in `openError`.
    func openHistoryEntry(_ entry: OpenHistoryEntry) {
        do {
            let url = try history.resolveURL(for: entry)
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            switch entry.kind {
                case .gcode:
                    guard FileManager.default.fileExists(atPath: url.path) else {
                        openError = "\(url.lastPathComponent) can't be found. It may have been moved or deleted."
                        return
                    }
                    openZombieProject(gcodeURL: url)
                case .project:
                    if let id = entry.projectID, let project = projects.first(where: { $0.id == id }) {
                        open(project)
                    } else {
                        // Hidden from the list since: add it back from its bookmark.
                        open(try openProjectFolder(url))
                    }
            }
        } catch ProjectError.notAProjectFolder {
            openError = "That folder doesn't contain a project.json any more, so it isn't a Stratum project."
        } catch {
            openError = "Couldn't open \(URL(fileURLWithPath: entry.path).lastPathComponent): the file or folder can't be reached."
        }
    }

    // MARK: - File pickers

    enum FilePickerKind {
        case projectFolder, gcode
    }

    /// What the open file picker is for. Kept after the picker closes (only `isPicking`
    /// flips back), since SwiftUI can dismiss the picker before it calls the result handler.
    /// iOS only: `ContentView` hosts the `fileImporter`. On macOS `pick` shows an open panel,
    /// which belongs to no window, so the File menu works from any of them.
    @Published var pickerKind: FilePickerKind = .projectFolder
    @Published var isPicking = false

    func pick(_ kind: FilePickerKind) {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = kind == .gcode
        panel.canChooseDirectories = kind == .projectFolder
        panel.allowsMultipleSelection = false
        if kind == .gcode {
            panel.allowedContentTypes = GCodeStore.allowedContentTypes
        }
        if panel.runModal() == .OK, let url = panel.url {
            handlePick(.success([url]), for: kind)
        }
        #else
        pickerKind = kind
        isPicking = true
        #endif
    }

    /// Opens what the picker returned. Failures land in `openError`.
    func handlePick(_ result: Result<[URL], Error>, for kind: FilePickerKind) {
        switch result {
            case .failure(let error):
                openError = error.localizedDescription
            case .success(let urls):
                guard let url = urls.first else {
                    return
                }
                switch kind {
                    case .gcode:
                        openZombieProject(gcodeURL: url)
                    case .projectFolder:
                        do {
                            let project = try openProjectFolder(url)
                            open(project)
                        } catch ProjectError.notAProjectFolder {
                            openError = "That folder doesn't contain a project.json, so it isn't a Stratum project."
                        } catch ProjectError.projectFolderMissing {
                            openError = "That project's folder can't be reached."
                        } catch {
                            openError = error.localizedDescription
                        }
                }
        }
    }

    /// Opens a scratch project in a session of its own. `tab` picks which screen it starts on, and
    /// `gcodeURL` loads that G-code into the Controller first (it implies the Controller tab).
    func openZombieProject(tab: Workspace = .design, gcodeURL: URL? = nil) {
        #if !os(macOS)
        leaveCurrentSession()
        #endif
        do {
            let (project, paths) = try createScratchProject()
            let model = ProjectModel(project: project, paths: paths)
            model.workspace = gcodeURL == nil ? tab : .controller
            if gcodeURL != nil {
                model.sessionKind = .gcodeFile
            } else if tab == .controller {
                model.sessionKind = .controllerOnly
            }
            // Access stays open until the session closes: the load is asynchronous.
            let didAccessGCode = gcodeURL?.startAccessingSecurityScopedResource() ?? false
            if let gcodeURL {
                // Same load and resets as the Controller's own G-code importer.
                model.gCodeStore.document.load(from: gcodeURL)
                model.gCodeStore.selectedPassID = nil
                model.gCodeStore.requestedLine = nil
                model.gCodeStore.analyzedLineCount = -1
                history.recordGCode(url: gcodeURL)
            }
            let session = ProjectSession(project: project, model: model, isScratch: true) {
                if didAccessGCode {
                    gcodeURL?.stopAccessingSecurityScopedResource()
                }
                try? FileManager.default.removeItem(at: paths.projectDirectory)
            }
            sessions[session.id] = session
            windowActions.showProject(session.id)
        } catch {
            print("Failed to open scratch project: \(error)")
        }
    }

    // MARK: - Creation

    /// Creates a project. With `parentFolder` (a folder the user picked) the
    /// project is created as `<parentFolder>/<n>/` and tracked by a
    /// security-scoped bookmark; without it, it lives inside Stratum.
    @discardableResult
    func createProject(name: String, in parentFolder: URL? = nil) throws -> Project {

        if let parentFolder {
            return try createExternalProject(name: name, in: parentFolder)
        }

        // Internal projects are folders named after the project, so two of
        // them can't share a name. External ones can: they sit in different folders.
        guard projects.first(where: { !$0.isExternal && $0.name.lowercased() == name.lowercased() }) == nil else {
            throw ProjectError.projectAlreadyExists
        }

        let project = Project(id: UUID(),
                              name: name,
                              createdAt: .now,
                              modifiedAt: .now)

        let paths = try ProjectPaths(project: project, documentsDirectory: documentsDirectory)
        try writeNewProjectFiles(for: project, at: paths)

        projects.insert(project, at: 0)
        try saveIndex()

        return project
    }

    /// A scratch project in a folder of its own, named after its id, so several scratch windows
    /// never share files. It isn't in the list, and its folder is removed when the window closes.
    private func createScratchProject() throws -> (Project, ProjectPaths) {
        let project = Project(id: UUID(),
                              name: "Untitled",
                              createdAt: .now,
                              modifiedAt: .now)
        let folder = scratchDirectory.appendingPathComponent(project.id.uuidString, isDirectory: true)
        let paths = ProjectPaths(projectDirectory: folder)
        try writeNewProjectFiles(for: project, at: paths)
        return (project, paths)
    }

    private func createExternalProject(name: String, in parentFolder: URL) throws -> Project {

        guard ProjectPaths.isValidName(name) else {
            throw ProjectPaths.PathError.invalidProjectName
        }

        let didAccess = parentFolder.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                parentFolder.stopAccessingSecurityScopedResource()
            }
        }

        let folder = parentFolder.appendingPathComponent(name, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: folder.path) else {
            throw ProjectError.projectAlreadyExists
        }

        var project = Project(id: UUID(),
                              name: name,
                              createdAt: .now,
                              modifiedAt: .now)
        try writeNewProjectFiles(for: project, at: ProjectPaths(projectDirectory: folder))

        // The folder exists now, so the bookmark can be made (the parent's
        // access still covers it). If anything below fails, undo the folder.
        let bookmark: Data
        let resolvedURL: URL
        do {
            bookmark = try ProjectBookmark.make(for: folder)
            resolvedURL = try ProjectBookmark.resolve(bookmark).url
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw ProjectError.bookmarkFailed
        }

        project.bookmark = bookmark
        project.path = resolvedURL.path
        resolvedDirectories[project.id] = resolvedURL
        projects.insert(project, at: 0)
        do {
            try saveIndex()
        } catch {
            projects.removeAll { $0.id == project.id }
            resolvedDirectories[project.id] = nil
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return project
    }

    /// Creates the project folder with its `assets` directory and a fresh `project.json`.
    private func writeNewProjectFiles(for project: Project, at paths: ProjectPaths) throws {
        let lastUsedGeometry = StockGeometry.rectangular(width: 100, height: 100, depth: 10)
        let lastStockUsed = StockMaterial(name: "Aluminum",
                                          material: .aluminum,
                                          geometry: lastUsedGeometry)
        let projectData = ProjectData(id: project.id,
                                      name: project.name,
                                      assets: nil,
                                      stocks: [ProjectStock(stock: lastStockUsed)])

        // Create supporting directories and files
        try FileManager.default.createDirectory(at: paths.projectDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: paths.assetsDirectory, withIntermediateDirectories: true)
        try saveProjectMetadata(projectData, at: paths)
    }

    /// Registers a project folder from anywhere on disk (one that holds a
    /// `project.json`) in place: nothing is copied or written. The app keeps a
    /// security-scoped bookmark and the path in `projects.json`.
    ///
    /// A folder already in the list (same id, or same location) isn't added
    /// twice; the existing entry is returned, and if its folder had gone
    /// missing it is re-pointed at this one.
    @discardableResult
    func openProjectFolder(_ folder: URL) throws -> Project {
        let didAccess = folder.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                folder.stopAccessingSecurityScopedResource()
            }
        }

        guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")) else {
            throw ProjectError.notAProjectFolder
        }
        // Folders saved before id and name were stamped carry only a random id.
        let identity = try? decoder.decode(ProjectIdentity.self, from: data)

        let standardized = folder.standardizedFileURL.path
        let existingIndex = projects.firstIndex { project in
            project.id == identity?.id
                || (project.isExternal && resolvedDirectories[project.id]?.standardizedFileURL.path == standardized)
        }

        let bookmark: Data
        do {
            bookmark = try ProjectBookmark.make(for: folder)
        } catch {
            throw ProjectError.bookmarkFailed
        }

        if let existingIndex {
            // Already listed. An external project whose folder couldn't be
            // reached, or one the user is picking again (the fresh pick carries
            // the app's current read-write scope, which an older read-only
            // bookmark lacks), gets its bookmark replaced. Skipped while access
            // is held, so begin/end calls stay paired on the same URL.
            if projects[existingIndex].isExternal, accessCounts[projects[existingIndex].id] == nil {
                projects[existingIndex].bookmark = bookmark
                projects[existingIndex].path = folder.path
                if let resolved = try? ProjectBookmark.resolve(bookmark) {
                    resolvedDirectories[projects[existingIndex].id] = resolved.url
                    missingProjectIDs.remove(projects[existingIndex].id)
                }
                try saveIndex()
            }
            return projects[existingIndex]
        }

        let candidate = identity?.name ?? folder.lastPathComponent
        let name = ProjectPaths.isValidName(candidate) ? candidate : folder.lastPathComponent
        guard ProjectPaths.isValidName(name) else {
            throw ProjectError.notAProjectFolder
        }

        let resolved = try ProjectBookmark.resolve(bookmark)
        let project = Project(id: identity?.id ?? UUID(),
                              name: name,
                              createdAt: .now,
                              modifiedAt: .now,
                              bookmark: bookmark,
                              path: resolved.url.path)
        resolvedDirectories[project.id] = resolved.url
        projects.insert(project, at: 0)
        do {
            try saveIndex()
        } catch {
            projects.removeAll { $0.id == project.id }
            resolvedDirectories[project.id] = nil
            throw error
        }
        return project
    }

    // MARK: - Updating

    func update(_ project: Project) throws {
        var updatedProject = project
        updatedProject.modifiedAt = .now

        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index] = updatedProject
        }

        try saveIndex()
    }

    // MARK: - Remove and trash

    /// Moves the project's folder to the Trash and takes the project off the list. A folder that
    /// can't be reached any more (already deleted, drive not mounted) leaves nothing to trash, so
    /// the project is only taken off the list.
    func moveToTrash(_ project: Project) throws {
        guard !isOpen(project) else {
            throw ProjectError.projectIsOpen
        }
        if project.isExternal, isMissing(project) {
            try removeFromList(project)
            return
        }
        // An external folder can only be touched while its bookmark is active
        guard beginAccess(project) else {
            throw ProjectError.projectFolderMissing
        }
        defer {
            endAccess(project)
        }

        let directory = try paths(for: project).projectDirectory
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.trashItem(at: directory, resultingItemURL: nil)
        }
        try removeFromList(project)
    }

    /// Hides a project: its entry is removed from `projects.json`, and its folder is left as it is.
    func removeFromList(_ project: Project) throws {
        guard !isOpen(project) else {
            throw ProjectError.projectIsOpen
        }
        if accessCounts[project.id] != nil {
            resolvedDirectories[project.id]?.stopAccessingSecurityScopedResource()
            accessCounts[project.id] = nil
        }
        resolvedDirectories[project.id] = nil
        missingProjectIDs.remove(project.id)
        projects.removeAll { $0.id == project.id }
        try saveIndex()
    }

    // MARK: - Preview

    /// The grid thumbnail. Read eagerly inside a short access window, since
    /// an external folder can't be read once access is released.
    func previewImage(for project: Project) -> STImage? {
        withAccess(to: project) { paths in
            let data = (try? Data(contentsOf: paths.shadedPreview)) ?? (try? Data(contentsOf: paths.preview))
            return data.flatMap { STImage(data: $0) }
        } ?? nil
    }

    /// The preview is a shaded 3D picture, shown in its own colors.
    func hasShadedPreview(for project: Project) -> Bool {
        withAccess(to: project) { paths in
            FileManager.default.fileExists(atPath: paths.shadedPreview.path)
        } ?? false
    }

    /// Removes the card's picture. `ProjectModel` draws a new one when the project is next opened.
    func deletePreview(for project: Project) throws {
        // Publishes a change, so the grid reads the previews again
        defer {
            objectWillChange.send()
        }
        let removed: Void? = try withAccess(to: project) { paths in
            for url in [paths.preview, paths.shadedPreview] where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        if removed == nil {
            throw ProjectError.projectFolderMissing
        }
    }

    /// The project's first stock, read from its own file: the first of `stocks`, or the root `stock`
    /// of files saved before. Nil when there is none or the file can't be read.
    private func firstStock(for project: Project) -> StockMaterial? {
        struct StockOnly: Decodable {
            var stock: StockMaterial?
            var stocks: [ProjectStock]?
        }
        return withAccess(to: project) { paths in
            (try? Data(contentsOf: paths.projectMetadata))
                .flatMap { try? decoder.decode(StockOnly.self, from: $0) }
                .flatMap { $0.stocks?.first?.stock ?? $0.stock }
        } ?? nil
    }

    /// The stock's material and size ("Aluminum · 100 × 100 × 10 mm") for the card, read from the
    /// project's own file. Nil when the project has no stock or its file can't be read.
    func stockSummary(for project: Project) -> String? {
        firstStock(for: project)?.cardSummary
    }

    /// The stock's name and its card summary (material and size) as one string, for searching
    /// the projects. Nil when the project has no stock or its file can't be read.
    func stockSearchText(for project: Project) -> String? {
        firstStock(for: project).map { "\($0.name) \($0.cardSummary)" }
    }

    /// The material of the project's stock, to tint the card's preview. Nil when there is no stock.
    func stockMaterialType(for project: Project) -> StockMaterialType? {
        firstStock(for: project)?.material
    }

    func revealInFinder(_ project: Project) {
        #if os(macOS)
        guard let directory = directory(for: project) else {
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([directory])
        #endif
    }

    // MARK: - Persistence

    private func saveProjectMetadata(_ projectData: ProjectData, at paths: ProjectPaths) throws {
        let data = try encoder.encode(projectData)
        try data.write(to: paths.projectMetadata, options: .atomic)
    }

    private func saveIndex() throws {
        let data = try encoder.encode(projects)
        try data.write(to: indexFile, options: .atomic)
    }
}
