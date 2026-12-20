//
//  CADModel.swift
//  Stratum CNC
//
//  The state of the 2D CAD screen, the CAD side of a project: what its 2D canvas shows and the
//  StratumCAD session that will hold the drawing. For now the canvas has the demo's background
//  and nothing else; the legend lists that one layer (`CADLayersOverlay`).
//

import SwiftUI
import StratumCAD

@MainActor
final class CADModel: ObservableObject {

    /// The drawing. Nothing draws it yet; the tools of the StratumCAD demo come here later.
    let session = CADSession()

    /// The layers the person switched off in the legend.
    @Published var hiddenLayers: Set<CanvasLayer> = []

    /// Changing this value puts the camera back to the start view.
    @Published private(set) var resetViewToken = 0

    /// The layers the canvas has, in the order the legend lists them.
    let layers: [CanvasLayer] = [.background]

    func isVisible(_ layer: CanvasLayer) -> Bool {
        !hiddenLayers.contains(layer)
    }

    func setVisible(_ layer: CanvasLayer, _ visible: Bool) {
        if visible {
            hiddenLayers.remove(layer)
        } else {
            hiddenLayers.insert(layer)
        }
    }

    func resetView() {
        resetViewToken += 1
    }
}
