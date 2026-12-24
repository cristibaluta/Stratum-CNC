//
//  Tool+Diagram.swift
//  Stratum CNC
//
//  How a `Tool` is handed to `ToolDiagramView`, the dimensioned drawing of the bit in the
//  tools library. Shared by the library's editor and the controller's tool-change window,
//  so both draw the same bit.
//

import Foundation

extension ToolDiagramView {

    /// The library's drawing of `tool`: its shank, flutes and tip, with the DS / H / DC callouts.
    init(tool: Tool) {
        self.init(shankDiameter: tool.shankDiameter,
                  toolDiameter: tool.toolDiameter,
                  shoulderLength: tool.diagramShoulderLength,
                  fluteLength: tool.diagramFluteLength,
                  tipStyle: tool.diagramTipStyle)
    }
}

extension Tool {

    /// The flute (LC) is the cutting height.
    var diagramFluteLength: Double {
        guard let height = cuttingHeight, height > 0 else {
            return 8
        }
        return height
    }

    /// The visible shank above the flute: the overall length minus the flute when known.
    var diagramShoulderLength: Double {
        let flute = diagramFluteLength
        if let length = toolLength, length > flute {
            return length - flute
        }
        return max(flute * 0.67, 3)
    }

    var diagramTipStyle: ToolTipStyle {
        switch type {
            case .drill, .vBit, .chamfer, .engraving: .conical(angleDegrees: tipAngle ?? 90)
            case .ballNose: .ball
            default: .flat
        }
    }
}
