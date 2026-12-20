//
//  CADLayersOverlay.swift
//  Stratum CNC
//
//  The legend of the 2D CAD canvas: the same list the controller and CAM canvases have
//  (`CanvasLayersList`), with the layers the 2D CAD canvas draws. Only the background for now.
//

import SwiftUI

struct CADLayersOverlay: View {

    @ObservedObject var model: CADModel

    var body: some View {
        CanvasLayersList(layers: model.layers,
                         isVisible: { model.isVisible($0) },
                         setVisible: { model.setVisible($0, $1) })
    }
}
