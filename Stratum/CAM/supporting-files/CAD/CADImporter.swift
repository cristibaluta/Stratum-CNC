//
//  CADImporter.swift
//  Stratum CNC
//
//  Makes the CAM canvas object of the 2D drawing, the way `DXFImporter` makes one from a file:
//  entities are chained into contours, each contour becomes a path, and `ObjectFactory`
//  normalizes them. The drawing's lower left corner becomes the object's position, so a point
//  at (x, y) in CAD is at (x, y) on the CAM canvas until the object is moved.
//

import Foundation
import StratumCAD
import StratumCAM
import SwiftDXF

struct CADImporter {

    /// The canvas object of the drawing keeps this id in every project, so operations that point at it
    /// still do after the drawing is rebuilt or the project is reopened.
    static let objectID = UUID(uuidString: "5D0C4D00-0000-4000-8000-00000000CAD0")!
    static let objectName = "Drawing"

    private let factory = ObjectFactory()

    /// Nil when nothing in the drawing can be cut.
    func parse(document: CAD.Document) -> D2_Object? {

        let converted = CADDocumentAdapter.convert(document)
        let contours = EntityChainer.chain(converted.entities)

        // The chainer gives back the geometry it was given, so each chained piece is matched to
        // the entity it came from by what it is. Entities that are exactly alike are used up in order.
        var unmatched: [String: [Int]] = [:]
        for (index, entity) in converted.entities.enumerated() {
            if let geometry = SC.Geometry(dxf: entity) {
                unmatched[String(describing: geometry), default: []].append(index)
            }
        }

        var paths: [STBezierPath] = []
        // Index-aligned with `paths` — see D2_Object.contours
        var pathContours: [[SC.Contour]] = []
        // Index-aligned with `paths` too
        var pathSources: [Set<CAD.ID>] = []

        for contour in contours {

            let path = STBezierPath()
            for (index, chained) in contour.entities.enumerated() {
                chained.geometry.appendTo(path, isFirst: index == 0, reversed: chained.reversed)
            }
            if contour.isClosed {
                path.close()
            }
            guard !path.isEmpty else {
                continue
            }
            var sources = Set<CAD.ID>()
            for chained in contour.entities {
                let key = String(describing: chained.geometry)
                if let index = unmatched[key]?.first {
                    unmatched[key]?.removeFirst()
                    sources.insert(converted.entityIDs[index])
                } else {
                    print("CAD import: a chained piece matches none of the drawing's entities, so its shape can't be followed through edits")
                }
            }
            paths.append(path)
            pathContours.append([contour])
            pathSources.append(sources)
        }

        guard let object = factory.makeObject(id: Self.objectID,
                                              name: Self.objectName,
                                              paths: paths,
                                              entities: converted.entities,
                                              contours: pathContours) else {
            return nil
        }
        object.cadOrigin = object.position
        object.cadPathSources = pathSources
        return object
    }
}
