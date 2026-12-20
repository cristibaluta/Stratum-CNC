//
//  Stratum_CNC_App.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 19.08.2026.
//

import SwiftUI

@main
struct Stratum_CNC_App: App {

    @State private var model = AppModel()

    var body: some Scene {
        #if os(macOS)
        // The launch window. It closes when a project opens and comes back when the last
        // project window closes (see `WindowRouting` and `ProjectsStore.closeSession`).
        Window("Stratum", id: WindowID.splash) {
            SplashWindowContent(appModel: model)
        }
        // No title bar or toolbar: the v2 splash draws its banner to the window edge and its own
        // buttons on top of it. (The v1 splash keeps its search, theme and settings in the
        // toolbar, which this style removes: remove this line to see v1 as it was.)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 800)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        // The menu bar is app-wide: these commands show whichever window is in front.
        .commands {
            AppCommands(model: model)
        }

        // One window per open project. Its value is a session id, not the project itself.
        WindowGroup("Project", id: WindowID.project, for: UUID.self) { $sessionID in
            ProjectWindowView(appModel: model, projectsStore: model.projectsStore, sessionID: sessionID)
        }
        .defaultSize(width: 1200, height: 800)
        .windowIdealSize(.maximum)
        .windowResizability(.contentSize)
        // A restored window would point at a session that no longer exists
        .restorationBehavior(.disabled)

        Window("New Project", id: WindowID.newProject) {
            NewProjectWindowContent(appModel: model)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)

        Window("About Stratum", id: AboutView.windowID) {
            AboutView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)

        // Browse/edit workspaces: non-modal, resizable, and the canvas stays usable next to them.
        // Picking a tool or stock still happens in the popovers of the operation panels.
        Window("Tool Library", id: LibraryWindow.toolsID) {
            ToolLibraryWindowContent(appModel: model)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1080, height: 700)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)

        Window("Stock Library", id: LibraryWindow.stocksID) {
            StockLibraryWindowContent(appModel: model)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 960, height: 700)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView(appModel: model)
        }
        #else
        WindowGroup {
            ContentView(appModel: model, projectsStore: model.projectsStore)
        }
        #endif
    }
}
