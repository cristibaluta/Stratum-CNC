//
//  CanvasDefaultView.swift
//  Stratum CNC
//
//  The view a canvas opens in when the project has a 3D model (a STEP import). Settings ▸ CAM
//  chooses it; flat work (shapes only) always starts straight down from above.
//

import Foundation
import RCPreferences

enum CanvasDefaultView: String, CaseIterable, Identifiable {

    /// From the front and the right: +X, -Y, +Z.
    case frontRight
    /// From the front and the right: +X, -Y-Y, +Z.
    case frontRight2
    /// From the front and the left: -X, -Y, +Z.
    case frontLeft
    /// Straight down the Z axis, like the 2D canvas: +Z.
    case top

    var id: String { rawValue }

    /// What the canvas opened with before this was a setting.
    static let fallback = CanvasDefaultView.frontRight

    static var current: CanvasDefaultView {
        CanvasDefaultView(rawValue: RCPreferences<CAMKey>().string(.defaultView)) ?? fallback
    }

    var title: String {
        switch self {
            case .frontRight: "−Y  X  Z"
            case .frontRight2: "−Y-Y  X  Z"
            case .frontLeft: "−X  −Y  Z"
            case .top: "Z"
        }
    }

    var detail: String {
        switch self {
            case .frontRight: "From the front right, Z up"
            case .frontRight2: "From the front, a bit of right, Z up"
            case .frontLeft: "From the front left, Z up"
            case .top: "Straight down onto the XY plane"
        }
    }

    func apply(to camera: Camera) {
        switch self {
            case .frontRight:
                camera.setView(eye: SIMD3(0.5, -0.5, 0.7))
            case .frontRight2:
                camera.setView(eye: SIMD3(0.25, -0.75, 0.7))
            case .frontLeft:
                camera.setView(eye: SIMD3(-0.5, -0.5, 0.7))
            case .top:
                camera.snap(to: .top)
        }
    }
}
