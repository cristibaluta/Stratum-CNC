//
//  InstantPopover.swift
//  Stratum CNC
//
//  A popover that opens and closes without the system animation. SwiftUI's `.popover` always
//  animates on macOS and gives no handle to the `NSPopover` behind it, so on macOS this shows
//  its own `NSPopover` (with `animates = false`) anchored to the view it is attached to. On
//  iOS it is the regular popover.
//
//  Its content is not part of the view it is attached to, so it does not inherit the environment
//  (objects, `dismiss`): pass what it needs, and close it through the binding.
//

import SwiftUI

extension View {

    /// Shows `content` in a popover next to this view, without animation. `arrowEdge` is the side of
    /// the view the popover opens on, as for `popover`: under it by default.
    func instantPopover<Content: View>(isPresented: Binding<Bool>,
                                       arrowEdge: Edge = .bottom,
                                       @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(macOS)
        background {
            InstantPopoverAnchor(isPresented: isPresented, arrowEdge: arrowEdge, content: content)
                .allowsHitTesting(false)
        }
        #else
        popover(isPresented: isPresented,
                arrowEdge: arrowEdge,
                content: content)
        #endif
    }
}

#if os(macOS)
import AppKit

/// An empty view behind the one the popover points at. It carries the `NSPopover`.
@MainActor private struct InstantPopoverAnchor<Content: View>: NSViewRepresentable {

    @Binding var isPresented: Bool
    let arrowEdge: Edge
    let content: () -> Content

    func makeCoordinator() -> Coordinator {
        Coordinator(isPresented: $isPresented)
    }

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isPresented = $isPresented
        if isPresented {
            context.coordinator.show(content: content(),
                                     from: nsView,
                                     edge: arrowEdge)
        } else {
            context.coordinator.close()
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.close()
    }

    @MainActor final class Coordinator: NSObject, NSPopoverDelegate {

        var isPresented: Binding<Bool>
        private var popover: NSPopover?
        private var hosting: NSHostingController<Content>?
        private var eventMonitor: Any?
        private var resignObserver: NSObjectProtocol?

        init(isPresented: Binding<Bool>) {
            self.isPresented = isPresented
        }

        func show(content: Content, from anchor: NSView, edge: Edge) {
            if let popover, popover.isShown {
                // Already open: keep what it shows current
                hosting?.rootView = content
                return
            }
            guard anchor.window != nil else {
                return
            }

            let controller = NSHostingController(rootView: content)
            controller.sizingOptions = [.preferredContentSize]

            let popover = NSPopover()
            // Dismissal is handled below, not by `.transient`: a transient popover closes on the
            // mouse-down of a click on its own button, and the button then opens it again.
            popover.behavior = .applicationDefined
            popover.animates = false
            popover.delegate = self
            popover.contentViewController = controller
            self.popover = popover
            self.hosting = controller

            popover.show(relativeTo: anchor.bounds,
                         of: anchor,
                         preferredEdge: Self.rectEdge(for: edge, in: anchor))
            startDismissing(whenClickedOutside: anchor)
        }

        /// The side of the anchor the popover opens on. The anchor is not flipped: `minY` is its bottom.
        private static func rectEdge(for edge: Edge, in anchor: NSView) -> NSRectEdge {
            let rightToLeft = anchor.userInterfaceLayoutDirection == .rightToLeft
            switch edge {
                case .top:
                    return .maxY
                case .bottom:
                    return .minY
                case .leading:
                    return rightToLeft ? .maxX : .minX
                case .trailing:
                    return rightToLeft ? .minX : .maxX
            }
        }

        @MainActor func close() {
            guard let popover else {
                return
            }
            popover.close()
        }

        /// Closes on a click outside the popover and its anchor (a click on the anchor is the
        /// button's own toggle), on Escape and when the app goes to the background.
        private func startDismissing(whenClickedOutside anchor: NSView) {
            stopDismissing()
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self, weak anchor] event in
                guard let self, let popover = self.popover else {
                    return event
                }
                if event.type == .keyDown {
                    // Escape
                    if event.keyCode == 53 {
                        self.dismiss()
                        return nil
                    }
                    return event
                }
                // The popover, and what it opens from its own content (another popover, a menu)
                var window = event.window
                while let current = window {
                    if current === popover.contentViewController?.view.window {
                        return event
                    }
                    window = current.parent
                }
                if let anchor, event.window === anchor.window {
                    let point = anchor.convert(event.locationInWindow, from: nil)
                    if anchor.bounds.contains(point) {
                        return event
                    }
                }
                self.dismiss()
                return event
            }
            resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                                    object: nil,
                                                                    queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.dismiss()
                }
            }
        }

        private func stopDismissing() {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
                self.eventMonitor = nil
            }
            if let resignObserver {
                NotificationCenter.default.removeObserver(resignObserver)
                self.resignObserver = nil
            }
        }

        private func dismiss() {
            if isPresented.wrappedValue {
                isPresented.wrappedValue = false
            }
        }

        func popoverDidClose(_ notification: Notification) {
            stopDismissing()
            popover = nil
            hosting = nil
            dismiss()
        }
    }
}
#endif
