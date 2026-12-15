//
//  ProjectSession.swift
//  Stratum CNC
//
//  One open project window's worth of state: a project (saved or scratch) and its model.
//  `ProjectsStore.sessions` holds them; a window only carries the session's id.
//

import Foundation

@MainActor
final class ProjectSession: Identifiable {

    let id = UUID()
    let project: Project
    let model: ProjectModel
    /// Controller, G-code and "Try Without a Project" sessions. They aren't in the projects list,
    /// and can be opened many times.
    let isScratch: Bool
    /// Ends the security-scoped access the session holds, and removes a scratch session's files.
    private let onClose: () -> Void

    init(project: Project, model: ProjectModel, isScratch: Bool, onClose: @escaping () -> Void = {}) {
        self.project = project
        self.model = model
        self.isScratch = isScratch
        self.onClose = onClose
    }

    func releaseResources() {
        onClose()
    }
}
