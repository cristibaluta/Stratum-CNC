//
//  CADDocumentAdapter.swift
//  Stratum CNC
//
//  Turns the 2D CAD drawing (`CAD.Document`) into the same `DXF.Entity` values that
//  `DXFImporter` reads from a file, without writing a file. Everything after this
//  (`EntityChainer`, `ObjectFactory`) is shared with the DXF import.
//

import Foundation
import StratumCAD
import SwiftDXF

enum CADDocumentAdapter {

    /// The most a flattened spline may be off the real curve, in mm.
    static let splineTolerance = 0.005

    struct Result {
        /// What CAM can cut, in the order of `entityIDs`.
        var entities: [DXF.Entity]
        /// `entityIDs[i]` is the CAD entity that `entities[i]` was made from. Sorted by ID, so the
        /// same drawing always gives the same order, and with it the same path indexes in CAM.
        var entityIDs: [CAD.ID]
        /// Left out because it is construction geometry.
        var constructionCount = 0
        /// Left out because the entity or its layer is hidden or frozen.
        var hiddenCount = 0
        /// Left out because the library does not draw it yet (ellipse, text, hatch...).
        var unsupportedCount = 0
    }

    static func convert(_ document: CAD.Document) -> Result {

        var result = Result(entities: [], entityIDs: [])

        for id in document.modelSpace.entities.keys.sorted() {
            guard let entity = document.modelSpace.entities[id] else {
                continue
            }
            if entity.isConstruction {
                result.constructionCount += 1
                continue
            }
            let layer = document.tables.layers[entity.layer]
            if !entity.isVisible || layer?.isHidden == true || layer?.isFrozen == true {
                result.hiddenCount += 1
                continue
            }
            guard let primitive = entity.curve.primitive(position: document.position(of:)) else {
                result.unsupportedCount += 1
                continue
            }
            let converted = dxfEntity(from: primitive, layer: layer?.name ?? "0")
            result.entities.append(converted)
            result.entityIDs.append(id)
        }
        return result
    }

    private static func dxfEntity(from primitive: CAD.Primitive, layer: String) -> DXF.Entity {

        // 256 is "by layer"
        let color = 256

        switch primitive {
            case let .point(p):
                return .point(at: dxfPoint(p), layer: layer, color: color)

            case let .line(start, end):
                return .line(a: dxfPoint(start), b: dxfPoint(end), layer: layer, color: color)

            case let .circle(center, radius):
                return .circle(center: dxfPoint(center), radius: radius, layer: layer, color: color)

            case let .arc(center, radius, startAngle, sweep):
                // DXF arcs always run counter-clockwise from start to end. A clockwise
                // arc is the same curve, walked from its other end.
                let low = sweep >= 0 ? startAngle : startAngle + sweep
                let high = low + abs(sweep)
                return .arc(center: dxfPoint(center),
                            radius: radius,
                            startDeg: degrees(low),
                            endDeg: degrees(high),
                            layer: layer,
                            color: color)

            case let .spline(spline):
                // CAM has no spline: it cuts a fine polyline instead
                let flat = spline.flattened(maxError: splineTolerance)
                let vertices = flat.points.map {
                    DXF.PolyVertex(dxfPoint($0), bulge: 0)
                }
                return .polyline(vertices: vertices, closed: flat.isClosed, layer: layer, color: color)
        }
    }

    private static func dxfPoint(_ p: SIMD2<Double>) -> DXF.Point {
        DXF.Point(p.x, p.y)
    }

    /// Radians to degrees in 0..<360.
    private static func degrees(_ radians: Double) -> Double {
        var result = (radians * 180 / Double.pi).truncatingRemainder(dividingBy: 360)
        if result < 0 {
            result += 360
        }
        return result
    }
}
