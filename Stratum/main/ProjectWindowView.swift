//
//  ProjectWindowView.swift
//  Stratum CNC
//
//  The content of one project window on macOS.
//

import SwiftUI

#if os(macOS)
struct ProjectWindowView: View {

    @ObservedObject var appModel: AppModel
    @ObservedObject var projectsStore: ProjectsStore
    let sessionID: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let sessionID, let session = projectsStore.sessions[sessionID] {
                ProjectView(appModel: appModel, projectModel: session.model)
                    .focusedSceneValue(\.projectModel, session.model)
                    .onDisappear {
                        projectsStore.closeSession(sessionID)
                    }
            } else {
                // A window restored from an earlier launch has no session behind it.
                Color.clear
                    .onAppear {
                        dismiss()
                    }
            }
        }
        .frame(minWidth: 800, minHeight: 600)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Every window root applies these, as `ContentView` did for the single window
        .preferredColorScheme(appModel.isDarkMode ? .dark : .light)
        .settingsPresenter(appModel)
        .libraryPresenter(appModel)
        .windowRouting(projectsStore)
        .remembersWindow(.project)
    }
}
#endif
