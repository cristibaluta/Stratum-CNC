//
//  WindowRouting.swift
//  Stratum CNC
//
//  The store can't see the SwiftUI environment, so each window root installs the actions that
//  open a project window (closing the splash) and bring the splash back. Installed when a window
//  appears and again whenever one becomes key, so they always come from a window that is alive.
//

import SwiftUI

#if os(macOS)
import AppKit

private struct WindowRouting: ViewModifier {

    let store: ProjectsStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    func body(content: Content) -> some View {
        content
            .onAppear {
                install()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                install()
            }
            .onReceive(NotificationCenter.default.publisher(for: STApp.willTerminateNotification)) { _ in
                store.isQuitting = true
                store.saveAll()
            }
    }

    private func install() {
        store.windowActions = ProjectsStore.WindowActions(
            showProject: { sessionID in
                openWindow(id: WindowID.project, value: sessionID)
                dismissWindow(id: WindowID.splash)
            },
            showSplash: {
                openWindow(id: WindowID.splash)
            })
    }
}

extension View {
    func windowRouting(_ store: ProjectsStore) -> some View {
        modifier(WindowRouting(store: store))
    }
}
#endif
