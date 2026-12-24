//
//  AppCommands.swift
//  Stratum CNC
//
//  The menu bar. The commands are app-wide, so File ▸ Open… works from any window and opens
//  the project in a window of its own.
//

import SwiftUI

#if os(macOS)
struct AppCommands: Commands {

    let model: AppModel
    @FocusedValue(\.projectModel) private var projectModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Stratum") {
                openWindow(id: AboutView.windowID)
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Project") {
                openWindow(id: WindowID.newProject)
            }
            .keyboardShortcut("N", modifiers: .command)

            Button("Open Project Folder…") {
                model.projectsStore.pick(.projectFolder)
            }
            .keyboardShortcut("O", modifiers: .command)

            Button("Open G-code…") {
                model.projectsStore.pick(.gcode)
            }

            Menu("Open Recent") {
                OpenRecentMenuContent(history: model.projectsStore.history) {
                    model.projectsStore.openHistoryEntry($0)
                }
            }

            Divider()

            Button("Controller") {
                model.projectsStore.openZombieProject(tab: .controller)
            }

            Button("Try Without a Project") {
                model.projectsStore.openZombieProject()
            }
        }
        CommandGroup(after: .saveItem) {
            // Saves the project of the window in front
            Button("Save") {
                try? projectModel?.save()
            }
            .keyboardShortcut("S", modifiers: .command)
            .disabled(projectModel == nil)
        }
        CommandGroup(after: .windowArrangement) {
            Button("Welcome to Stratum") {
                openWindow(id: WindowID.splash)
            }

            Divider()

            Button("Tool Library") {
                openWindow(id: LibraryWindow.toolsID)
            }
            .keyboardShortcut("T", modifiers: [.command, .option])

            Button("Stock Library") {
                openWindow(id: LibraryWindow.stocksID)
            }
            .keyboardShortcut("S", modifiers: [.command, .option])
        }
    }
}
#endif
