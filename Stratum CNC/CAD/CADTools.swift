//
//  CADTools.swift
//  Stratum CNC
//
//  The shapes of the 2D CAD title bar and how an arc is clicked, as in the StratumCAD demo.
//  Every shape is sent as its own command: LINE, PLINE, RECTANG, POLYGON, SLOT, GEAR, POINT, CIRCLE,
//  ARC or SPLINE.
//

import Foundation
import StratumCAD

enum ArcMode: String, CaseIterable, Identifiable {
    case threePoints, startCenterEnd, centerStartEnd

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .threePoints: "3 Points"
        case .startCenterEnd: "Start, Center, End"
        case .centerStartEnd: "Center, Start, End"
        }
    }

    /// What the click number `index` (0, 1 or 2) sets.
    func hint(clickIndex index: Int) -> String {
        let names: [String]
        switch self {
        case .threePoints: names = ["the start point", "a point on the arc", "the end point"]
        case .startCenterEnd: names = ["the start point", "the center", "the end (sets where the arc stops)"]
        case .centerStartEnd: names = ["the center", "the start point", "the end (sets where the arc stops)"]
        }
        return "Click " + names[Swift.min(index, 2)]
    }

    /// The ARC command for three clicked points.
    func command(_ points: [SIMD2<Double>]) -> String {
        let text = points.map { CADText.format($0) }
        switch self {
        case .threePoints: return "ARC " + text.joined(separator: " ")
        case .startCenterEnd: return "ARC \(text[0]) C \(text[1]) \(text[2])"
        case .centerStartEnd: return "ARC C " + text.joined(separator: " ")
        }
    }
}

/// The shapes that can be drawn with the mouse. Every shape is sent as its own command: LINE, PLINE, RECTANG,
/// POLYGON, SLOT, GEAR, POINT, CIRCLE, ARC or SPLINE.
enum DrawTool: String, CaseIterable, Identifiable {
    case line, polyline, rectangle, polygon, slot, gear, point, circle, arc, spline

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .line: "Line"
        case .polyline: "Polyline"
        case .rectangle: "Rectangle"
        case .polygon: "Polygon"
        case .slot: "Slot"
        case .gear: "Gear"
        case .point: "Point"
        case .circle: "Circle"
        case .arc: "Arc"
        case .spline: "Spline"
        }
    }

    /// The command the tool sends, which the command line starts with while the tool is picked.
    var command: String {
        switch self {
        case .line: "LINE"
        case .polyline: "PLINE"
        case .rectangle: "RECTANG"
        case .polygon: "POLYGON"
        case .slot: "SLOT"
        case .gear: "GEAR"
        case .point: "POINT"
        case .circle: "CIRCLE"
        case .arc: "ARC"
        case .spline: "SPLINE"
        }
    }

    var symbol: String {
        switch self {
        case .line: "line.diagonal"
        case .polyline: "waveform.path"
        case .rectangle: "rectangle"
        case .polygon: "hexagon"
        case .slot: "capsule"
        case .gear: "gearshape"
        case .point: "smallcircle.filled.circle"
        case .circle: "circle"
        case .arc: "circle.bottomhalf.filled"
        case .spline: "scribble"
        }
    }

    /// How many clicks complete the shape. A line, polyline or spline has no fixed number: it goes on until it is finished.
    var clicksNeeded: Int {
        switch self {
        case .line, .polyline, .spline: return 0
        case .point, .gear: return 1
        case .rectangle, .polygon, .slot, .circle: return 2
        case .arc: return 3
        }
    }

    /// What to do next, given how many points were clicked.
    func hint(pointCount: Int) -> String {
        switch (self, pointCount) {
        case (.line, 0): "Click the first point"
        case (.line, _): "Click the next point | Right-click or Return to finish"
        case (.polyline, 0): "Click the first point"
        case (.polyline, _): "Click the next point | Right-click or Return to finish"
        case (.rectangle, 0): "Click the first corner"
        case (.rectangle, _): "Click the opposite corner"
        case (.polygon, 0): "Click the center"
        case (.polygon, _): "Click a corner (sets size and rotation)"
        case (.slot, 0): "Click the first end"
        case (.slot, _): "Click the second end (the width is set in the panel)"
        case (.gear, _): "Click the center of the gear (module, teeth and the rest are set in the panel)"
        case (.point, _): "Click the location of the point"
        case (.circle, 0): "Click the center"
        case (.circle, _): "Click a point on the circle (sets the radius)"
        case (.arc, _): "Pick an arc mode, then click"
        case (.spline, 0): "Click the first fit point"
        case (.spline, _): "Click the next fit point | Right-click or Return to finish"
        }
    }
}

/// The tools of the title bar that change objects that are already drawn. Each one is sent as its own
/// command: MOVE, COPY, ROTATE, SCALE, MIRROR, ARRAY, OFFSET, TRIM, EXTEND, FILLET or CHAMFER.
///
/// Move, Copy, Rotate, Scale and Mirror work on the selection and then take points. The two patterns work on the
/// selection too: the rectangular one is set up in the panel alone, the circular one also takes a click for its center. Offset, Trim, Extend, Fillet
/// and Chamfer take the objects from the clicks themselves (Trim and Extend use the selection as the boundary
/// edges when something is selected, and every drawn object when nothing is).
enum ModifyTool: String, CaseIterable, Identifiable {
    case move, copy, rotate, scale, mirror, rectangularPattern, circularPattern, offset, trim, extend, fillet, chamfer

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .move: "Move"
        case .copy: "Copy"
        case .rotate: "Rotate"
        case .scale: "Scale"
        case .mirror: "Mirror"
        case .rectangularPattern: "Rectangular Pattern"
        case .circularPattern: "Circular Pattern"
        case .offset: "Offset"
        case .trim: "Trim"
        case .extend: "Extend"
        case .fillet: "Fillet"
        case .chamfer: "Chamfer"
        }
    }

    var symbol: String {
        switch self {
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .copy: "plus.square.on.square"
        case .rotate: "rotate.right"
        case .scale: "arrow.up.left.and.arrow.down.right"
        case .mirror: "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .rectangularPattern: "square.grid.3x3"
        case .circularPattern: "circle.dotted"
        case .offset: "square.dashed"
        case .trim: "scissors"
        case .extend: "arrow.right.to.line"
        case .fillet: "point.topleft.down.curvedto.point.bottomright.up"
        case .chamfer: "line.diagonal"
        }
    }

    var command: String {
        switch self {
        case .move: "MOVE"
        case .copy: "COPY"
        case .rotate: "ROTATE"
        case .scale: "SCALE"
        case .mirror: "MIRROR"
        case .rectangularPattern, .circularPattern: "ARRAY"
        case .offset: "OFFSET"
        case .trim: "TRIM"
        case .extend: "EXTEND"
        case .fillet: "FILLET"
        case .chamfer: "CHAMFER"
        }
    }

    /// True for the tools that act on the selected objects and then take points.
    var usesSelection: Bool {
        switch self {
        case .move, .copy, .rotate, .scale, .mirror, .rectangularPattern, .circularPattern: true
        case .offset, .trim, .extend, .fillet, .chamfer: false
        }
    }

    /// True for the two pattern tools, which copy the selection many times from settings in the panel.
    var isPattern: Bool {
        switch self {
        case .rectangularPattern, .circularPattern: true
        default: false
        }
    }

    /// The tooltip of the title bar button.
    var help: String {
        switch self {
        case .move: "Move: select objects, click a base point, then the second point"
        case .copy: "Copy: select objects, click a base point, then one or more second points"
        case .rotate: "Rotate: select objects, click a base point, then a point that sets the angle"
        case .scale: "Scale: select objects, click a base point, a reference point, then the new distance"
        case .mirror: "Mirror: select objects, then click the two points of the mirror line"
        case .rectangularPattern: "Rectangular pattern: select objects, then set the rows, the columns and the distances in the panel"
        case .circularPattern: "Circular pattern: select objects, click the center, then set the number of items and the angle in the panel"
        case .offset: "Offset: set the distance, click an object, then the side to offset to"
        case .trim: "Trim: click the part of an object to cut away (selected objects are the edges)"
        case .extend: "Extend: click near the end of an object to run it on to an edge (selected objects are the edges)"
        case .fillet: "Fillet: set the radius, then click two lines on the parts to keep"
        case .chamfer: "Chamfer: set the distances, then click two lines on the parts to keep"
        }
    }
}

/// An object clicked for OFFSET, FILLET or CHAMFER: its reference (`#12`), the nearest point of it to the click
/// (a point that is on the object, as the commands want it) and its ID for highlighting.
struct ModifyPick: Equatable {
    let reference: String
    let point: SIMD2<Double>
    let entity: CAD.ID?
}

/// A point clicked for a modify tool: the command text of the click (`#11.center`, or `x,y` when nothing was
/// in reach) and where it is.
struct ModifyPoint: Equatable {
    let text: String
    let position: SIMD2<Double>
}
