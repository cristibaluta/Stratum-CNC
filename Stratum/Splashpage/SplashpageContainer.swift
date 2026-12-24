//
//  SplashpageContainer.swift
//  Stratum CNC
//
//  Picks which splash layout the app shows. Both layouts stay in the project:
//  change `version` to switch between them.
//

import SwiftUI

enum SplashpageVersion {
    /// Two columns: Quick Start, Libraries and Machines on the left, the projects on the right.
    case v1
    /// Banner on top, a row of menu buttons, then a scrolling grid (or list) of projects.
    case v2
}

struct SplashpageContainer: View {

    /// Change this one line to choose the splash layout.
    static let version: SplashpageVersion = .v2

    @ObservedObject var appModel: AppModel
    @ObservedObject var projectsStore: ProjectsStore

    var body: some View {
        switch Self.version {
            case .v1:
                SplashpageView(appModel: appModel, projectsStore: projectsStore)
            case .v2:
                SplashpageViewV2(appModel: appModel, projectsStore: projectsStore)
        }
    }
}
