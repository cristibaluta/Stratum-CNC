//
//  Workspace.swift
//  Stratum CNC
//
//  The screens a project window can show. Picked from the left section of the bar in the middle
//  of the title bar (`WorkspaceBar`).
//

import SwiftUI

enum Workspace: String, CaseIterable, Identifiable {
    case design
    case manufacture
    case controller

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
            case .design: "2D CAD"
            case .manufacture: "CAM"
            case .controller: "Controller"
        }
    }

    /// One short line, under the title in the dropdown.
    var summary: String {
        switch self {
            case .design: "Draw 2D geometry with StratumCAD."
            case .manufacture: "Create toolpaths and preview the cut."
            case .controller: "Connect to the machine, run jobs and monitor them."
        }
    }

    /// Only Manufacture is the CAM screen. The 2D CAD and the Controller are screens of their own.
    var isCAM: Bool {
        self == .manufacture
    }

    /// Whether the right section of the title bar has something to show for this workspace.
    /// Only the Controller does for now (its machine and connection state).
    var hasOptions: Bool {
        self == .controller
    }
}
