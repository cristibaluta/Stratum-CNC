//
//  CanvasInputSettings.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 18.09.2026.
//

import Foundation
import RCPreferences

/// What a mouse input does to the 3D canvas.
enum CanvasControlAction: String, CaseIterable, Identifiable {
    case orbit
    case pan
    /// Fast, coarse zoom centered on the current orbit target — the
    /// original scroll/drag zoom.
    case zoom
    /// Finer, slower zoom that keeps the world point under the cursor
    /// fixed on screen, the same way pinch-to-zoom does. The default for
    /// `.scroll` since scroll is usually the primary zoom input and this
    /// reads as more controlled than `.zoom`.
    case zoomToCursor
    /// Jumps between the five reachable standard views (top, front, back,
    /// left, right — bottom is excluded) — one jump per swipe, toward the
    /// side the swipe points to. Only meaningful for scroll inputs; see
    /// `isAvailable(for:)`.
    case snapToFace
    case none

    var id: String {
        rawValue
    }

    /// Snapping to a face needs a discrete swipe, which a drag or a mouse
    /// button doesn't provide, so it's only offered for the scroll triggers.
    func isAvailable(for trigger: CanvasInputTrigger) -> Bool {
        self != .snapToFace || trigger.isScroll
    }

    var label: String {
        switch self {
            case .orbit: return "Orbit"
            case .pan: return "Pan"
            case .zoom: return "Zoom"
            case .zoomToCursor: return "Zoom to Cursor"
            case .snapToFace: return "Snap to Face"
            case .none: return "Do Nothing"
        }
    }
}

/// One mouse input the user can control the canvas with. Each is
/// independently assignable to a `CanvasControlAction` in
/// `CanvasControlsSettingsView`.
///
/// Trackpad pinch isn't included here — it's a distinct gesture
/// (`NSMagnificationGestureRecognizer`) that only ever means zoom, so
/// there's nothing to reassign it to. `.scroll` covers the mouse wheel and
/// a two-finger trackpad swipe instead, both of which arrive as
/// `scrollWheel(with:)` and — unlike pinch — are just as usable for
/// orbit/pan as for zoom.
enum CanvasInputTrigger: String, CaseIterable, Identifiable {
    case primary       // Plain left-button drag
    case modified      // Shift + left-button drag
    case middleButton  // Middle-button drag
    case scroll        // Scroll wheel / two-finger trackpad swipe
    case modifiedScroll // Shift + scroll wheel / two-finger trackpad swipe
    case optionScroll   // Option + scroll wheel / two-finger trackpad swipe

    var id: String {
        rawValue
    }

    var isScroll: Bool {
        switch self {
            case .scroll, .modifiedScroll, .optionScroll: return true
            case .primary, .modified, .middleButton: return false
        }
    }

    var label: String {
        switch self {
            case .primary: return "Drag"
            case .modified: return "Shift + Drag"
            case .middleButton: return "Middle-Click Drag"
            case .scroll: return "Scroll"
            case .modifiedScroll: return "Shift + Scroll"
            case .optionScroll: return "Option + Scroll"
        }
    }
}

/// Persisted mapping from mouse input → canvas action. `MetalCanvasView`'s
/// coordinator reads `.shared` live on every drag/scroll event rather than
/// caching the mapping, so a change made in `CanvasControlsSettingsView`
/// takes effect on the very next input — no restart, no "Apply" button
/// needed.
@MainActor
final class CanvasInputSettings: ObservableObject {
    static let shared = CanvasInputSettings()

    static let defaultPrimary: CanvasControlAction = .pan
    static let defaultModified: CanvasControlAction = .pan
    static let defaultMiddleButton: CanvasControlAction = .pan
    static let defaultScroll: CanvasControlAction = .zoomToCursor
    static let defaultModifiedScroll: CanvasControlAction = .orbit
    static let defaultOptionScroll: CanvasControlAction = .snapToFace

    @Published var primaryAction: CanvasControlAction {
        didSet {
            preferences.set(primaryAction.rawValue, forKey: .canvasPrimary)
        }
    }
    @Published var modifiedAction: CanvasControlAction {
        didSet {
            preferences.set(modifiedAction.rawValue, forKey: .canvasModified)
        }
    }
    @Published var middleButtonAction: CanvasControlAction {
        didSet {
            preferences.set(middleButtonAction.rawValue, forKey: .canvasMiddleButton)
        }
    }
    @Published var scrollAction: CanvasControlAction {
        didSet {
            preferences.set(scrollAction.rawValue, forKey: .canvasScroll)
        }
    }

    @Published var modifiedScrollAction: CanvasControlAction {
        didSet {
            preferences.set(modifiedScrollAction.rawValue, forKey: .canvasModifiedScroll)
        }
    }

    @Published var optionScrollAction: CanvasControlAction {
        didSet {
            preferences.set(optionScrollAction.rawValue, forKey: .canvasOptionScroll)
        }
    }

    private let preferences: RCPreferences<SettingsKey>

    init(preferences: RCPreferences<SettingsKey> = RCPreferences<SettingsKey>()) {
        self.preferences = preferences
        primaryAction = CanvasControlAction(rawValue: preferences.string(.canvasPrimary))
            ?? Self.defaultPrimary
        modifiedAction = CanvasControlAction(rawValue: preferences.string(.canvasModified))
            ?? Self.defaultModified
        middleButtonAction = CanvasControlAction(rawValue: preferences.string(.canvasMiddleButton))
            ?? Self.defaultMiddleButton
        scrollAction = CanvasControlAction(rawValue: preferences.string(.canvasScroll))
            ?? Self.defaultScroll
        modifiedScrollAction = CanvasControlAction(rawValue: preferences.string(.canvasModifiedScroll))
            ?? Self.defaultModifiedScroll
        optionScrollAction = CanvasControlAction(rawValue: preferences.string(.canvasOptionScroll))
            ?? Self.defaultOptionScroll
    }

    func action(for trigger: CanvasInputTrigger) -> CanvasControlAction {
        switch trigger {
        case .primary: return primaryAction
        case .modified: return modifiedAction
        case .middleButton: return middleButtonAction
        case .scroll: return scrollAction
        case .modifiedScroll: return modifiedScrollAction
        case .optionScroll: return optionScrollAction
        }
    }

    func setAction(_ action: CanvasControlAction, for trigger: CanvasInputTrigger) {
        switch trigger {
        case .primary: primaryAction = action
        case .modified: modifiedAction = action
        case .middleButton: middleButtonAction = action
        case .scroll: scrollAction = action
        case .modifiedScroll: modifiedScrollAction = action
        case .optionScroll: optionScrollAction = action
        }
    }

    func restoreDefaults() {
        primaryAction = Self.defaultPrimary
        modifiedAction = Self.defaultModified
        middleButtonAction = Self.defaultMiddleButton
        scrollAction = Self.defaultScroll
        modifiedScrollAction = Self.defaultModifiedScroll
        optionScrollAction = Self.defaultOptionScroll
    }
}
