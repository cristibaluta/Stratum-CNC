//
//  D2_Object.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 24.08.2026.
//

import Foundation
import StratumCAD
import SwiftDXF
import StratumCAM
import CoreGraphics

final class D2_Object {

    let id: UUID
    var name: String
    var sourceAssetName: String?

    /// Paths normalized so their origin is at (0, 0).
    private(set) var paths: [STBezierPath]
    private(set) var entities: [DXF.Entity]

    /// Machinable contours, index-aligned with `paths`: `contours[i]` is the
    /// geometry behind `paths[i]`, in the same local frame. The importers
    /// currently emit exactly one contour per path (SVG splits every subpath
    /// into its own path), but the type allows several. This is what a
    /// `PathSelection.pathIndex` resolves to when generating toolpaths — read
    /// it via `machineContours(forPathAt:)`.
    private(set) var contours: [[SC.Contour]]

    /// Original imported dimensions.
    private(set) var originalSize: CGSize

    /// Bottom-left corner in world/CNC coordinates.
    var position: CGPoint

    /// Current width in mm.
    var width: CGFloat

    /// Rotation around object's center.
    var rotationDegrees: CGFloat

    /// Whether this object is drawn on the canvas — the inspector's eye
    /// toggle (see `D2_CanvasState.toggleObjectVisibility`). Purely visual:
    /// geometry, position, and any already-generated toolpath are
    /// untouched, and a hidden object simply drops out of
    /// `D2_RenderObjectBuilder.renderPaths`, which also takes it out of
    /// hit-testing — a hidden shape can't be clicked back into the canvas
    /// by accident. Session-only, like the generated toolpath results; not
    /// persisted to `ProjectData`.
    var isVisible: Bool = true

    /// False while a fixture (alignment pins) isn't part of the active setup: it is then neither
    /// drawn nor clickable, like a hidden one, but the inspector's eye stays as it was. Regular
    /// objects are always true: the setup never hides them, only the eye does.
    /// Session-only, set by `CAMModel.applyActivePlacement`.
    var isInActiveSetup: Bool = true

    /// Drawn and clickable on the canvas right now.
    var isShownOnCanvas: Bool {
        isVisible && isInActiveSetup
    }

    /// Set for the alignment pins, a fixture of a stock: a parametric object. Its geometry is built
    /// from this (and the stock) rather than imported, so it has no position or size of its own: the canvas and the
    /// inspector don't move, scale or rotate it, and `adoptGeometry` rebuilds it in place.
    var alignmentPins: AlignmentPinsSpec?

    /// For a fixture: the stock it is attached to. The canvas shows it only in the setups that are
    /// on that stock and use fixtures (see `CAMModel.applyActivePlacement`).
    var fixtureStockID: UUID?

    /// Set for the object made from the 2D CAD drawing: where the drawing's lower left corner is in CAD
    /// coordinates. `position` minus this is how far the object was moved in CAM, which is kept when
    /// the drawing changes (see `CAMModel.setCADDrawing`).
    var cadOrigin: CGPoint?

    /// For the object made from the 2D drawing, index-aligned with `paths`: the CAD entities each
    /// path was chained from. After the drawing changes they tell which new path an operation's shape became.
    var cadPathSources: [Set<CAD.ID>] = []

    var isCADDrawing: Bool {
        cadOrigin != nil
    }

    /// The object is built from parameters, not placed by hand.
    var isParametric: Bool {
        alignmentPins != nil
    }

    init(id: UUID = UUID(),
         name: String,
         paths: [STBezierPath],
         entities: [DXF.Entity],
         contours: [[SC.Contour]] = [],
         position: CGPoint,
         originalSize: CGSize,
         width: CGFloat) {
        self.id = id
        self.name = name
        self.paths = paths
        self.entities = entities
        self.contours = contours
        self.position = position
        self.originalSize = originalSize
        self.width = width
        self.rotationDegrees = 0
    }

    /// Replaces this object's shapes and placement with those of `other`, keeping its identity
    /// (id, name, visibility). Used to rebuild a parametric object when its parameters or the
    /// stock change. The number and order of paths must stay the same, so operations that point
    /// at them still do.
    func adoptGeometry(of other: D2_Object) {
        paths = other.paths
        entities = other.entities
        contours = other.contours
        originalSize = other.originalSize
        position = other.position
        width = other.width
        rotationDegrees = 0
    }

    // MARK: Geometry

    var aspectRatio: CGFloat {
        originalSize.width / max(originalSize.height, 0.000001)
    }

    var height: CGFloat {
        width / max(aspectRatio, 0.000001)
    }

    var center: CGPoint {
        CGPoint(x: position.x + width / 2, y: position.y + height / 2)
    }

    var scale: CGFloat {
        width / max(originalSize.width, 0.000001)
    }

    var rotatedBounds: CGRect {
        let angle = rotationDegrees.inRadians
        let cosAngle = abs(cos(angle))
        let sinAngle = abs(sin(angle))
        let rotatedWidth = width * cosAngle + height * sinAngle
        let rotatedHeight = width * sinAngle + height * cosAngle

        return CGRect(x: center.x - rotatedWidth / 2,
                      y: center.y - rotatedHeight / 2,
                      width: rotatedWidth,
                      height: rotatedHeight)
    }

    // MARK: Editing

    func setHeight(_ value: CGFloat) {
        width = max(value * aspectRatio, 0.001)
    }

    func setRotation(_ degrees: CGFloat) {
        rotationDegrees = normalizedAngle(degrees)
    }

    func rotate(by degrees: CGFloat) {
        setRotation(rotationDegrees + degrees)
    }

    private func normalizedAngle(_ degrees: CGFloat) -> CGFloat {
        var result = degrees.truncatingRemainder(dividingBy: 360)

        if result < 0 {
            result += 360
        }

        return result
    }

    // MARK: G-code / export geometry

    /// `entities` transformed into world/machine space using this object's
    /// *current* position, scale and rotation.
    ///
    /// `entities` itself is stored once, at import time, in the same local
    /// (origin-at-0,0, unrotated, 1:1) frame `paths` uses — it never changes
    /// when the object is moved/resized/rotated. G-code generation should
    /// always read `machineEntities`, computed fresh here, and never
    /// `entities` directly: that guarantees the operation always matches
    /// whatever is currently drawn on screen, instead of wherever the object
    /// happened to sit at import time.
    var machineEntities: [DXF.Entity] {
        entities.map {
            $0.resolved(worldPoint: worldPoint(fromLocal:),
                       worldVector: worldVector(fromLocal:),
                       scale: scale,
                       rotationDegrees: rotationDegrees)
        }
    }

    /// The contours behind `paths[index]`, mapped into world/machine space
    /// with this object's *current* position, scale and rotation — the same
    /// rule as `machineEntities`, so operations always match what's drawn.
    func machineContours(forPathAt index: Int) -> [SC.Contour] {
        guard contours.indices.contains(index) else {
            return []
        }
        return contours[index].map {
            $0.resolved(worldPoint: worldPoint(fromLocal:),
                        worldVector: worldVector(fromLocal:),
                        scale: scale,
                        rotationDegrees: rotationDegrees)
        }
    }

    /// Maps a point in this object's local coordinate space into world
    /// space, using the exact same translate/scale/rotate math
    /// `D2_ObjectNode.update` uses to place the CALayer on screen. Keeping
    /// this in sync with that method is what keeps drawing and machining
    /// in agreement.
    func worldPoint(fromLocal local: CGPoint) -> CGPoint {
        let half = CGPoint(x: originalSize.width / 2, y: originalSize.height / 2)
        let centered = CGPoint(x: (local.x - half.x) * scale, y: (local.y - half.y) * scale)
        let angle = rotationDegrees.inRadians
        let rotated = CGPoint(x: centered.x * cos(angle) - centered.y * sin(angle),
                              y: centered.x * sin(angle) + centered.y * cos(angle))
        return CGPoint(x: center.x + rotated.x, y: center.y + rotated.y)
    }

    /// Maps a local *direction* (e.g. an ellipse's `majorAxis`, which is
    /// relative to its own center) into world space: rotated and scaled like
    /// `worldPoint`, but never translated.
    func worldVector(fromLocal local: CGPoint) -> CGPoint {
        let scaled = CGPoint(x: local.x * scale, y: local.y * scale)
        let angle = rotationDegrees.inRadians
        return CGPoint(x: scaled.x * cos(angle) - scaled.y * sin(angle),
                       y: scaled.x * sin(angle) + scaled.y * cos(angle))
    }
}

// MARK: Shape for previews

extension D2_Object {

    /// The outline behind `paths[index]` in world/machine space (y up, like the CNC), with this
    /// object's *current* position, scale and rotation. Same mapping as `machineContours`, so
    /// it is the shape an operation is built from; used to draw it in the panel (see
    /// `HoldingTabsEditor`).
    func worldCGPath(forPathAt index: Int) -> CGPath? {
        guard paths.indices.contains(index) else {
            return nil
        }
        let result = CGMutablePath()
        paths[index].cgPath.applyWithBlock { pointer in
            let element = pointer.pointee
            let p = element.points
            switch element.type {
                case .moveToPoint:
                    result.move(to: worldPoint(fromLocal: p[0]))
                case .addLineToPoint:
                    result.addLine(to: worldPoint(fromLocal: p[0]))
                case .addQuadCurveToPoint:
                    result.addQuadCurve(to: worldPoint(fromLocal: p[1]),
                                        control: worldPoint(fromLocal: p[0]))
                case .addCurveToPoint:
                    result.addCurve(to: worldPoint(fromLocal: p[2]),
                                    control1: worldPoint(fromLocal: p[0]),
                                    control2: worldPoint(fromLocal: p[1]))
                case .closeSubpath:
                    result.closeSubpath()
                @unknown default:
                    break
            }
        }
        return result
    }
}

// MARK: Placement of the 2D drawing

/// How the object of the 2D drawing was moved, scaled and turned in CAM, relative to the drawing,
/// so it can be put back after the drawing changes or the project is reopened.
struct CADPlacement: Codable, Hashable {
    /// From the drawing's lower left corner, mm.
    var offsetX: Double
    var offsetY: Double
    /// Width on the canvas over the drawing's width; 1 when it was never resized.
    var scale: Double
    var rotation: Double
}

extension D2_Object {

    /// Nil unless this is the object of the 2D drawing.
    var cadPlacement: CADPlacement? {
        guard let cadOrigin else {
            return nil
        }
        return CADPlacement(offsetX: position.x - cadOrigin.x,
                            offsetY: position.y - cadOrigin.y,
                            scale: scale,
                            rotation: rotationDegrees)
    }

    /// Moves, scales and turns the object as `placement` says. It must hold the drawing's geometry already.
    func apply(_ placement: CADPlacement) {
        guard let cadOrigin else {
            return
        }
        position = CGPoint(x: cadOrigin.x + placement.offsetX, y: cadOrigin.y + placement.offsetY)
        width = max(originalSize.width * placement.scale, 0.001)
        setRotation(placement.rotation)
    }
}
