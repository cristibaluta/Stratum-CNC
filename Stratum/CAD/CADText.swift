//
//  CADText.swift
//  Stratum CNC
//
//  Command text for StratumCAD: numbers, points and the commands the mouse tools send.
//

import Foundation

enum CADText {

    /// `12.5`, `-3`, `0`: up to four decimals, a point as the separator, no trailing zeros.
    static func format(_ v: Double) -> String {
        var s = String(format: "%.4f", v)
        while s.hasSuffix("0") {
            s.removeLast()
        }
        if s.hasSuffix(".") {
            s.removeLast()
        }
        return (s == "-0" || s.isEmpty) ? "0" : s
    }

    static func format(_ p: SIMD2<Double>) -> String {
        "\(format(p.x)),\(format(p.y))"
    }

    static func lineCommand(_ points: [SIMD2<Double>]) -> String {
        "LINE " + points.map { format($0) }.joined(separator: " ")
    }

    /// The ARC command for the three clicked points of an arc tool, in the order that tool takes them.
    static func arcCommand(_ tool: DrawTool, _ points: [SIMD2<Double>]) -> String {
        let text = points.map { format($0) }
        switch tool {
        case .arcStartCenterEnd: return "ARC \(text[0]) C \(text[1]) \(text[2])"
        case .arcCenterStartEnd: return "ARC C " + text.joined(separator: " ")
        default: return "ARC " + text.joined(separator: " ")
        }
    }

    static func splineCommand(_ points: [SIMD2<Double>]) -> String {
        "SPLINE " + points.map { format($0) }.joined(separator: " ")
    }

    /// A PLINE command. `arcs[i]` says whether the segment that ends on `points[i + 1]` is an arc tangent
    /// to the one before it. The mode word (A or L) is only written when the kind of segment changes.
    static func plineCommand(_ points: [SIMD2<Double>], arcs: [Bool]) -> String {
        var parts = ["PLINE", format(points[0])]
        var isArcMode = false
        for (index, point) in points.dropFirst().enumerated() {
            let wantsArc = index < arcs.count ? arcs[index] : false
            if wantsArc != isArcMode {
                parts.append(wantsArc ? "A" : "L")
                isArcMode = wantsArc
            }
            parts.append(format(point))
        }
        return parts.joined(separator: " ")
    }
}
