//
//  ContentView.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 19.08.2026.
//
//  iOS only: one window that swaps the Projects page and the open project. On macOS the splash
//  and every project have a window of their own (see `Stratum_CNC_App`, `ProjectWindowView`).
//

import SwiftUI
import UniformTypeIdentifiers

#if !os(macOS)
struct ContentView: View {

    @ObservedObject var appModel: AppModel
    @ObservedObject var projectsStore: ProjectsStore

    var body: some View {
        Group {
            if let session = projectsStore.currentSession {
                ProjectView(appModel: appModel, projectModel: session.model, onClose: {
                    projectsStore.closeSession(session.id)
                })
            } else {
                SplashpageContainer(appModel: appModel, projectsStore: projectsStore)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $appModel.showingNewProject) {
            // `folder` is nil for a project managed by the app; errors are thrown
            // back so the sheet can stay open and show them.
            NewProjectSheet { name, folder in
                let project = try projectsStore.createProject(name: name, in: folder)
                projectsStore.open(project)
            }
        }
        // `onDismiss` also fires after a normal pick, but by then the continuation
        // is already resolved, so resolving again with nil is a no-op.
        .sheet(isPresented: $appModel.showingToolsSheet, onDismiss: { appModel.resolveToolPick(nil) }) {
            // Only pass `onPick` when someone is awaiting a tool; otherwise the
            // sheet is opened to browse/edit the library and shows no "Pick" button.
            ToolsLib_Sheet(store: appModel.toolsStore,
                       onPick: appModel.isPickingTool ? { appModel.resolveToolPick($0) } : nil)
                .preferredColorScheme(appModel.isDarkMode ? .dark : .light)
        }
        .sheet(isPresented: $appModel.showingStocksSheet,
               onDismiss: {
            appModel.resolveStockPick(nil)
        }) {
            StocksLib_Sheet(store: appModel.stocksStore)
                .preferredColorScheme(appModel.isDarkMode ? .dark : .light)
        }
        // Single source of truth for the whole app's appearance. Every
        // screen reads `\.colorScheme` from this environment
        .preferredColorScheme(appModel.isDarkMode ? .dark : .light)
        .onReceive(NotificationCenter.default.publisher(for: STApp.willTerminateNotification)) { _ in
            projectsStore.isQuitting = true
            projectsStore.saveAll()
        }
        .fileImporter(isPresented: $projectsStore.isPicking,
                      allowedContentTypes: projectsStore.pickerKind == .gcode ? GCodeStore.allowedContentTypes : [.folder],
                      allowsMultipleSelection: false) { result in
            projectsStore.handlePick(result, for: projectsStore.pickerKind)
        }
        .settingsPresenter(appModel)
        .libraryPresenter(appModel)
        .alert("Couldn't open",
               isPresented: Binding(get: { projectsStore.openError != nil },
                                    set: { if !$0 { projectsStore.openError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(projectsStore.openError ?? "")
        }
    }
}
#endif
