//
//  CAMModel+CADDrawing.swift
//  Stratum CNC
//
//  The 2D CAD drawing as an object of the CAM canvas.
//

import Foundation
import StratumCAD

extension CAMModel {

    /// The canvas object made from the 2D drawing, if there is one.
    var cadDrawingObject: D2_Object? {
        canvasState.object(withID: CADImporter.objectID)
    }

    /// Puts the drawing on the canvas, or brings the object that is there up to date.
    ///
    /// The object keeps its id, so operations that point at it keep pointing at it. How it was moved,
    /// scaled and turned stays too, relative to the drawing's origin, so shapes don't jump when
    /// the drawing grows. `placement` is used only when the object is new (a project being opened).
    /// A drawing with nothing to cut takes its object off the canvas.
    ///
    /// Operations point at shapes by index, so an edit that changes how many shapes there are, or
    /// their order, can move them to other shapes. Matching them again by CAD entity is not done yet.
    func setCADDrawing(_ document: CAD.Document, placement: CADPlacement?) {

        guard let fresh = CADImporter().parse(document: document) else {
            if cadDrawingObject != nil {
                canvasState.removeObject(CADImporter.objectID)
            }
            return
        }

        guard let existing = cadDrawingObject else {
            if let placement {
                fresh.apply(placement)
            }
            canvasState.add(fresh, select: false)
            return
        }

        let kept = existing.cadPlacement
        canvasState.objectWillChange.send()
        existing.adoptGeometry(of: fresh)
        existing.cadOrigin = fresh.cadOrigin
        if let kept {
            existing.apply(kept)
        }
        canvasState.onObjectsChanged?()
    }
}
