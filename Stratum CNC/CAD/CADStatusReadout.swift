//
//  CADStatusReadout.swift
//  Stratum CNC
//
//  The cursor position at the bottom of the 2D CAD canvas. The arc tools have no options panel, so
//  what to click next is here too, and so is the Escape key that drops the points clicked so far.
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
        .background {
            if model.tool?.isArc == true {
                cancelShortcut
            }
        }
    }

    /// An invisible button that only carries the shortcut.
    private var cancelShortcut: some View {
        Button("Cancel") {
            model.cancelDrawing()
        }
        .keyboardShortcut(.cancelAction)
        .disabled(model.pending.isEmpty && !model.isTypingCommand)
        .opacity(0)
        .accessibilityHidden(true)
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
