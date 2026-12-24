//
//  CAMPreferences.swift
//  Stratum CNC
//
//  CAM preferences: Settings ▸ CAM (the 3D canvas view and the initial zoom), the tools used
//  last, and how the STEP model is displayed (`STEPDocumentScene` reads and writes those itself).
//  Persisted with RCPreferences.
//

import Foundation
import RCPreferences

enum CAMKey: String, RCPreferencesProtocol {

    case defaultView = "settings.cam.defaultView"
    case initialZoom = "settings.cam.initialZoom"
    /// Tool ids as uuid strings, newest first.
    case recentToolIDs = "app.recentToolIDs"

    // The STEP model display. The two modes are empty when never chosen: the scene then picks
    // its default from what the model can do.
    case stepDisplayMode = "STEPDisplayMode"
    case stepHiddenEdgeMode = "STEPHiddenEdgeMode"
    case stepShowsProjection = "STEPShowsProjection"

    func defaultValue() -> Any {
        switch self {
            case .defaultView:
                return CanvasDefaultView.fallback.rawValue
            case .initialZoom:
                return CanvasInitialZoom.fallback.rawValue
            case .recentToolIDs:
                return [String]()
            case .stepDisplayMode:
                return STEPDisplayMode.shadedEdges.rawValue
            case .stepHiddenEdgeMode:
                return STEPHiddenEdgeMode.hidden.rawValue
            case .stepShowsProjection:
                return true
        }
    }
}

@MainActor
final class CAMPreferences: ObservableObject {

    static let shared = CAMPreferences()

    private let store: RCPreferences<CAMKey>

    @Published var defaultView: CanvasDefaultView {
        didSet {
            store.set(defaultView.rawValue, forKey: .defaultView)
        }
    }

    @Published var initialZoom: CanvasInitialZoom {
        didSet {
            store.set(initialZoom.rawValue, forKey: .initialZoom)
        }
    }

    /// Ids of the last tools used, the newest first. `AppModel` keeps the live list and writes it here.
    var recentToolIDs: [UUID] {
        get {
            store.strings(.recentToolIDs).compactMap(UUID.init(uuidString:))
        }
        set {
            store.set(newValue.map(\.uuidString), forKey: .recentToolIDs)
        }
    }

    init(store: RCPreferences<CAMKey> = RCPreferences<CAMKey>()) {
        self.store = store
        defaultView = CanvasDefaultView(rawValue: store.string(.defaultView)) ?? CanvasDefaultView.fallback
        initialZoom = CanvasInitialZoom(rawValue: store.string(.initialZoom)) ?? CanvasInitialZoom.fallback
    }
}
