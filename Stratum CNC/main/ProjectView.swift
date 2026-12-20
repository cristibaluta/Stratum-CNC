//
//  ProjectView.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 01/09/2026.
//

import SwiftUI

struct ProjectView: View {

    @ObservedObject var appModel: AppModel
    @Environment(\.stOpenToolLibrary) private var openToolLibrary
    @Environment(\.stOpenStockLibrary) private var openStockLibrary
    @ObservedObject var projectModel: ProjectModel
    @ObservedObject private var gCodeStore: GCodeStore

    /// Leaves the project. Nil on macOS, where the project has a window of its own and the
    /// window's close button (or ⌘W) does that.
    var onClose: (() -> Void)?

    init(appModel: AppModel, projectModel: ProjectModel, onClose: (() -> Void)? = nil) {
        self.appModel = appModel
        self.projectModel = projectModel
        self.gCodeStore = projectModel.gCodeStore
        self.onClose = onClose
    }

    private var title: String {
        switch projectModel.sessionKind {
            case .project: projectModel.project.name
            case .controllerOnly, .gcodeFile: "Stratum Controller"
        }
    }

    private var subtitle: String {
        // Controller sessions show the loaded file's name; empty until one is loaded.
        guard projectModel.sessionKind == .project else {
            return gCodeStore.document.lines.isEmpty ? "" : gCodeStore.document.fileName
        }
        if let problem = projectModel.storageProblem {
            return problem
        }
        if projectModel.hasUnsavedChanges {
            return "Unsaved…"
        }
        guard let date = projectModel.lastSavedAt else {
            return "Not saved yet"
        }
        return "Saved on \(date.formatted(date: .abbreviated, time: .shortened))"
    }

    var body: some View {

        NavigationStack {

            switch projectModel.workspace {
                case .design:
                    CADView(model: projectModel.cadModel)

                case .manufacture:
                    CAMView(appModel: appModel, camModel: projectModel.camModel, projectModel: projectModel)
                        .environmentObject(appModel)

                case .controller:
                    ControllerView(model: projectModel.controllerModel,
                                   camModel: projectModel.camModel,
                                   projectModel: projectModel,
                                   gCodeModel: projectModel.gCodeStore,
                                   joystickStore: projectModel.joystickStore)
                        // The tool chips pick from the same small tool popover as CAM
                        .environmentObject(appModel)
            }
        }
        .toolbar {
            // Close project (iOS)
            if let onClose {
                ToolbarItemGroup(placement: .navigation) {
                    Button(action: {
                        onClose()
                    }) {
                        Label("Close Project", systemImage: "arrow.backward")
                    }
                }
            }
            // The workspace switcher: its own group at the far left of the title bar. With the
            // Controller two more groups (play | stop, and the machine) stay in the middle.
            ToolbarItem(placement: .navigation) {
                WorkspaceBar(workspace: projectModel.workspace,
                             canSwitch: !projectModel.hidesCAM,
                             onSelect: { option in
                                 projectModel.workspace = option
                             })
            }
            if projectModel.workspace == .controller {
                ControllerBarItems(model: projectModel.controllerModel,
                                   gCodeModel: projectModel.gCodeStore)
            }

            if projectModel.workspace == .design {
                CADBarItems(model: projectModel.cadModel)
            }

            if projectModel.workspace.isCAM {
                ToolbarItem(placement: .primaryAction) {
                    ControlGroup {
                        Button(action: {
                            openToolLibrary()
                        }) {
                            Label {
                                Text("Tools")
                            } icon: {
                                endMillTemplateImage(size: 16)
                            }
                        }
                        .help("Tools library")

                        Button(action: {
                            openStockLibrary()
                        }) {
                            Label("Stock", systemImage: "cube")
                        }
                        .help("Stocks library")
                    }
                    .controlGroupStyle(.navigation)
                }
            }
        }
        // A thin line between the toolbar and the content, so they stay apart on Liquid Glass.
        .overlay(alignment: .top) {
            Divider()
        }
        .onAppear {
            // The Controller matches the tools a program declares against the library
            projectModel.gCodeStore.toolLibrary = { [weak appModel] in appModel?.toolsStore.tools ?? [] }
        }
        .navigationTitle(title)
        #if os(macOS)
        .navigationSubtitle(subtitle)
        #endif
    }
}
