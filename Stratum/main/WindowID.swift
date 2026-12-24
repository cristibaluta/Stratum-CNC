//
//  WindowID.swift
//  Stratum CNC
//
//  Ids of the windows the app opens by itself. The library, About and Settings windows keep
//  theirs (`LibraryWindow`, `AboutView.windowID`).
//

import Foundation

enum WindowID {
    /// The launch window with the projects list. Closes when a project opens, comes back when
    /// the last project window closes.
    static let splash = "splash"
    static let newProject = "new-project"
    /// One window per open project; its value is a `ProjectSession` id.
    static let project = "project"
}
