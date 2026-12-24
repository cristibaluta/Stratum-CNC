//
//  WindowMemory.swift
//  Stratum CNC
//
//  Remembers window sizes between launches: the splash has its own, and the project windows
//  share one. Saved in `SettingsPreferences`. A window's frame is written when it closes (and
//  when a drag-resize ends, and when the app quits), so what is remembered is what the person
//  last saw, however the window got that size.
//

import SwiftUI

#if os(macOS)
import AppKit

enum WindowMemory {
    /// The splash: size and position. There is only ever one.
    case splash
    /// Project windows: size and position. The first opens centered; later ones open where the
    /// project window that was moved, resized or closed last was left.
    case project
}

private final class WindowMemoryView: NSView {

    private let memory: WindowMemory
    private weak var observedWindow: NSWindow?
    private var tokens: [NSObjectProtocol] = []

    init(memory: WindowMemory) {
        self.memory = memory
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else {
            stopObserving()
            return
        }
        guard window !== observedWindow else {
            return
        }
        observedWindow = window
        restore(window)
        // SwiftUI can still apply the scene's default size when the window comes on screen.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else {
                return
            }
            self.restore(window)
        }
        startObserving(window)
    }

    // MARK: - Restoring

    private func restore(_ window: NSWindow) {
        switch memory {
            case .splash:
                guard let saved = SettingsPreferences.shared.splashWindowFrame else {
                    return
                }
                if isOnScreen(saved) {
                    window.setFrame(saved, display: false)
                } else {
                    // The screen it was on is gone: keep the size and let the system place it.
                    resize(window, to: saved.size)
                    window.center()
                }
            case .project:
                guard let saved = SettingsPreferences.shared.projectWindowFrame else {
                    // First opening: centered
                    window.center()
                    return
                }
                if isOnScreen(saved) {
                    window.setFrame(saved, display: false)
                } else {
                    resize(window, to: saved.size)
                    window.center()
                }
        }
    }

    /// Resizes the window around its top-left corner, so it doesn't jump, and keeps it on the screen.
    private func resize(_ window: NSWindow, to size: CGSize) {
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let width = visible.isEmpty ? size.width : min(size.width, visible.width)
        let height = visible.isEmpty ? size.height : min(size.height, visible.height)

        var frame = window.frame
        let top = frame.maxY
        frame.size = CGSize(width: max(width, window.minSize.width),
                            height: max(height, window.minSize.height))
        frame.origin.y = top - frame.height
        if let screen = window.screen ?? NSScreen.main {
            frame = window.constrainFrameRect(frame, to: screen)
        }
        window.setFrame(frame, display: false)
    }

    /// A frame is only brought back as it was if a good part of it is still on some screen.
    private func isOnScreen(_ frame: CGRect) -> Bool {
        NSScreen.screens.contains { screen in
            screen.visibleFrame.intersects(frame.insetBy(dx: 100, dy: 100))
        }
    }

    // MARK: - Saving

    private func save(_ window: NSWindow) {
        // A full-screen frame is the screen's, not the window's own size
        guard !window.styleMask.contains(.fullScreen) else {
            return
        }
        switch memory {
            case .splash:
                SettingsPreferences.shared.splashWindowFrame = window.frame
            case .project:
                SettingsPreferences.shared.projectWindowFrame = window.frame
        }
    }

    private func startObserving(_ window: NSWindow) {
        let center = NotificationCenter.default
        let events: [(Notification.Name, AnyObject?)] = [
            (NSWindow.willCloseNotification, window),
            (NSWindow.didEndLiveResizeNotification, window),
            (NSWindow.didMoveNotification, window),
            (NSApplication.willTerminateNotification, nil)
        ]
        for (name, object) in events {
            let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self, weak window] _ in
                Task { @MainActor in
                    guard let self, let window else {
                        return
                    }
                    self.save(window)
                }
            }
            tokens.append(token)
        }
    }

    private func stopObserving() {
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
        tokens = []
        observedWindow = nil
    }
}

private struct WindowMemoryAccessor: NSViewRepresentable {

    let memory: WindowMemory

    func makeNSView(context: Context) -> NSView {
        WindowMemoryView(memory: memory)
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

extension View {
    /// Brings the window back at the size it was last left at, and remembers it again.
    func remembersWindow(_ memory: WindowMemory) -> some View {
        background(WindowMemoryAccessor(memory: memory))
    }
}
#endif
