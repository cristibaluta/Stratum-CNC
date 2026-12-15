//
//  FocusedProjectModel.swift
//  Stratum CNC
//
//  Lets the menu commands act on the project window that is in front.
//

import SwiftUI

private struct FocusedProjectModelKey: FocusedValueKey {
    typealias Value = ProjectModel
}

extension FocusedValues {

    /// The model of the project window that is key. Nil when the splash or a library window is.
    var projectModel: ProjectModel? {
        get {
            self[FocusedProjectModelKey.self]
        }
        set {
            self[FocusedProjectModelKey.self] = newValue
        }
    }
}
