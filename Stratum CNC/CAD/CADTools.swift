//
//  CADTools.swift
//  Stratum CNC
//
//  The shapes of the 2D CAD title bar and how an arc is clicked, as in the StratumCAD demo.
//  Every shape is sent as its own command: LINE, PLINE, RECTANG, POLYGON, SLOT, POINT, CIRCLE,
//  ARC or SPLINE.
//

import Foundation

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
/// POLYGON, SLOT, POINT, CIRCLE, ARC or SPLINE.
enum DrawTool: String, CaseIterable, Identifiable {
    case line, polyline, rectangle, polygon, slot, point, circle, arc, spline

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
        case .point: "Point"
        case .circle: "Circle"
        case .arc: "Arc"
        case .spline: "Spline"
        }
    }

    var symbol: String {
        switch self {
        case .line: "line.diagonal"
        case .polyline: "waveform.path"
        case .rectangle: "rectangle"
        case .polygon: "hexagon"
        case .slot: "capsule"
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
        case .point: return 1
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
        case (.point, _): "Click the location of the point"
        case (.circle, 0): "Click the center"
        case (.circle, _): "Click a point on the circle (sets the radius)"
        case (.arc, _): "Pick an arc mode, then click"
        case (.spline, 0): "Click the first fit point"
        case (.spline, _): "Click the next fit point | Right-click or Return to finish"
        }
    }
}
