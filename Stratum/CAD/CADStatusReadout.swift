//
//  CADStatusReadout.swift
//  Stratum CNC
//
//  The cursor position at the bottom of the 2D CAD canvas. The arc tools have no options panel, so
//  what to click next is here too.
//

import SwiftUI

struct CADStatusReadout: View {

    @ObservedObject var model: CADModel

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let tool = model.tool, tool.isArc {
                Text(tool.hint(pointCount: model.pending.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            CADCursorLabel(readout: model.readout)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .fixedSize()
        .canvasChrome()
    }
}

/// The cursor position. Only this view redraws when the mouse moves.
private struct CADCursorLabel: View {

    @ObservedObject var readout: CADCursorReadout

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(readout.text)
            if let pick = readout.pick {
                Text(pick)
            }
        }
        .font(.system(.caption, design: .monospaced))
    }
}
