//
//  SettingsPreferences.swift
//  Stratum CNC
//
//  App-wide preferences: the appearance, the Settings window's tab, the canvas mouse controls
//  (`CanvasInputSettings`) and how often the projects page buttons are used (`QuickActionUsage`).
//  Persisted with RCPreferences. Values that a view must react to are `@Published`; the rest are
//  plain accessors, for owners that already keep the live value (`AppModel.isDarkMode`).
//

import Foundation
import RCPreferences

enum SettingsKey: String, RCPreferencesProtocol {

    case isDarkMode = "app.isDarkMode"
    case selectedTab = "settings.selectedTab"

    // Canvas mouse controls. Empty when never set: `CanvasInputSettings` then uses its defaults.
    case canvasPrimary = "canvas.input.primary"
    case canvasModified = "canvas.input.modified"
    case canvasMiddleButton = "canvas.input.middleButton"
    case canvasScroll = "canvas.input.scroll"
    case canvasModifiedScroll = "canvas.input.modifiedScroll"
    case canvasOptionScroll = "canvas.input.optionScroll"

    /// JSON, see `QuickActionUsage`.
    case quickActionUsage = "quickActionUsage.v1"

    func defaultValue() -> Any {
        switch self {
            case .isDarkMode:
                return false
            case .selectedTab:
                return SettingsTab.appearance.rawValue
            case .canvasPrimary, .canvasModified, .canvasMiddleButton,
                 .canvasScroll, .canvasModifiedScroll, .canvasOptionScroll,
                 .quickActionUsage:
                return ""
        }
    }
}

@MainActor
final class SettingsPreferences: ObservableObject {

    static let shared = SettingsPreferences()

    private let store: RCPreferences<SettingsKey>

    /// The tab the Settings window shows. Set it (`SettingsTab.select()`) before opening the window.
    @Published var selectedTab: SettingsTab {
        didSet {
            store.set(selectedTab.rawValue, forKey: .selectedTab)
        }
    }

    /// Persisted day/night choice. `AppModel.isDarkMode` is the live value and writes it here.
    var isDarkMode: Bool {
        get {
            store.bool(.isDarkMode)
        }
        set {
            store.set(newValue, forKey: .isDarkMode)
        }
    }

    init(store: RCPreferences<SettingsKey> = RCPreferences<SettingsKey>()) {
        self.store = store
        selectedTab = SettingsTab(rawValue: store.string(.selectedTab)) ?? .appearance
    }
}
