//
//  WindowContents.swift
//  Stratum CNC
//
//  Content of the splash and New Project windows (macOS). They observe `AppModel` so the windows
//  follow the app-wide day/night switch: the `App` scene body doesn't re-evaluate on `AppModel`
//  changes, same reason as `ToolLibraryWindowContent`.
//

import SwiftUI

#if os(macOS)
struct SplashWindowContent: View {

    @ObservedObject var appModel: AppModel

    var body: some View {
        SplashpageContainer(appModel: appModel, projectsStore: appModel.projectsStore)
            .frame(minWidth: 800, minHeight: 600)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .preferredColorScheme(appModel.isDarkMode ? .dark : .light)
            .settingsPresenter(appModel)
            .libraryPresenter(appModel)
            .windowRouting(appModel.projectsStore)
            .remembersWindow(.splash)
    }
}

struct NewProjectWindowContent: View {

    @ObservedObject var appModel: AppModel

    var body: some View {
        // `folder` is nil for a project managed by the app; errors are thrown back so the
        // sheet can stay open and show them. Creating the project opens its window.
        NewProjectSheet { name, folder in
            let project = try appModel.projectsStore.createProject(name: name, in: folder)
            appModel.projectsStore.open(project)
        }
        .preferredColorScheme(appModel.isDarkMode ? .dark : .light)
    }
}
#endif
