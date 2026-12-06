//
//  ControllerPreferences.swift
//  Stratum CNC
//
//  Controller and machine preferences: the run workflow (auto level, auto Z), the suspend
//  behaviour, the panel sizes, the SD path of the last upload, the probing settings and the
//  machine layout. Persisted with RCPreferences.
//
//  The probing settings and the machine layout are structs, stored as JSON; they are read and
//  written through `ProbingSettings.load()/save()` and `MachineLayout.load()/save()`.
//

import Foundation
import RCPreferences

enum ControllerKey: String, RCPreferencesProtocol {

    case levelBeforeRun
    case levelGridPoints
    case levelMargin
    case autoZBeforeRun
    case parkAfterSuspend = "job.parkAfterSuspend"
    /// Empty when there is none.
    case lastUploadedRemotePath
    case gcodeListHeight = "controller.gcodeListHeight"
    case gcodePanelWidth = "controller.gcodePanelWidth"
    /// JSON, see `ProbingSettings`.
    case probeSettings
    /// JSON, see `MachineLayout`.
    case machineLayout = "MachineLayout"

    func defaultValue() -> Any {
        switch self {
            case .levelBeforeRun, .autoZBeforeRun, .parkAfterSuspend:
                return false
            case .levelGridPoints:
                return 5
            case .levelMargin:
                return 3.0
            case .gcodeListHeight:
                return 200.0
            case .gcodePanelWidth:
                return 260.0
            case .lastUploadedRemotePath, .probeSettings, .machineLayout:
                return ""
        }
    }
}

@MainActor
final class ControllerPreferences: ObservableObject {

    static let shared = ControllerPreferences()

    private let store: RCPreferences<ControllerKey>

    /// After a suspend, also move to the machine's clearance position (`G28`). Off by default.
    @Published var parkAfterSuspend: Bool {
        didSet {
            store.set(parkAfterSuspend, forKey: .parkAfterSuspend)
        }
    }

    /// Height of the operations / macros list in the G-code panel.
    @Published var gcodeListHeight: Double {
        didSet {
            store.set(gcodeListHeight, forKey: .gcodeListHeight)
        }
    }

    /// Width of the G-code / macros column.
    @Published var gcodePanelWidth: Double {
        didSet {
            store.set(gcodePanelWidth, forKey: .gcodePanelWidth)
        }
    }

    // MARK: Run workflow
    // Plain accessors: `ControllerModel` keeps the live (published) values and writes them here.

    var levelBeforeRun: Bool {
        get {
            store.bool(.levelBeforeRun)
        }
        set {
            store.set(newValue, forKey: .levelBeforeRun)
        }
    }

    var levelGridPoints: Int {
        get {
            store.int(.levelGridPoints)
        }
        set {
            store.set(newValue, forKey: .levelGridPoints)
        }
    }

    var levelMargin: Double {
        get {
            store.get(.levelMargin)
        }
        set {
            store.set(newValue, forKey: .levelMargin)
        }
    }

    var autoZBeforeRun: Bool {
        get {
            store.bool(.autoZBeforeRun)
        }
        set {
            store.set(newValue, forKey: .autoZBeforeRun)
        }
    }

    /// SD-card path of the last completed upload; nil when there is none.
    var lastUploadedRemotePath: String? {
        get {
            let path = store.string(.lastUploadedRemotePath)
            return path.isEmpty ? nil : path
        }
        set {
            if let newValue {
                store.set(newValue, forKey: .lastUploadedRemotePath)
            } else {
                store.reset(.lastUploadedRemotePath)
            }
        }
    }

    init(store: RCPreferences<ControllerKey> = RCPreferences<ControllerKey>()) {
        self.store = store
        parkAfterSuspend = store.bool(.parkAfterSuspend)
        gcodeListHeight = store.get(.gcodeListHeight)
        gcodePanelWidth = store.get(.gcodePanelWidth)
    }
}
