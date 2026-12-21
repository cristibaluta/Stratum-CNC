//
//  CADToolPanel.swift
//  Stratum CNC
//
//  The options of the picked shape tool over the canvas: what to click next, the settings of the
//  shape (arc mode, slot width, polygon sides, gear module and teeth...) and Finish / Close / Cancel for the shapes that
//  go on until they are finished. Like the demo's drawing panel, without its demo-only controls.
//

import SwiftUI

struct CADToolPanel: View {

    @ObservedObject var model: CADModel
    let tool: DrawTool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if tool == .line || tool == .polyline || tool == .spline {
                    Button("Finish") {
                        Task {
                            await model.finish()
                        }
                    }
                    .keyboardShortcut(.return, modifiers: [])
                    .disabled(model.pending.count < 2)

                    Button("Close") {
                        Task {
                            await model.finish(close: true)
                        }
                    }
                    .disabled(model.pending.count < 3)
                }
                if tool == .polyline {
                    Toggle("Tangent arcs", isOn: $model.polylineArcs)
                        .toggleStyle(.button)
                }
                if tool == .arc {
                    Picker("Arc", selection: $model.arcMode) {
                        ForEach(ArcMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                if tool == .slot {
                    Stepper("Width: \(CADText.format(model.slotWidth))", value: $model.slotWidth, in: 1...100)
                    Toggle("Overall", isOn: $model.slotOverall)
                        .toggleStyle(.button)
                }
                if tool == .polygon {
                    Stepper("Sides: \(model.polygonSides)", value: $model.polygonSides, in: 3...12)
                    Toggle("Circumscribed", isOn: $model.polygonCircumscribed)
                        .toggleStyle(.button)
                }
                if tool == .gear {
                    Stepper("Module: \(CADText.format(model.gearModule))",
                            value: $model.gearModule,
                            in: 0.1...50,
                            step: 0.25)
                    Stepper("Teeth: \(model.gearTeeth)", value: $model.gearTeeth, in: 6...300)
                    Picker("Pressure angle", selection: $model.gearPressureAngle) {
                        Text("14.5°").tag(14.5)
                        Text("20°").tag(20.0)
                        Text("25°").tag(25.0)
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                Button("Cancel") {
                    model.cancelDrawing()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(model.pending.isEmpty && !model.isTypingCommand)
            }

            if tool == .gear {
                HStack(spacing: 8) {
                    Stepper("Shift: \(CADText.format(model.gearShift))",
                            value: $model.gearShift,
                            in: -1...1,
                            step: 0.1)
                    Stepper("Backlash: \(CADText.format(model.gearBacklash))",
                            value: $model.gearBacklash,
                            in: 0...2,
                            step: 0.01)
                    Stepper(model.gearBore > 0 ? "Bore: \(CADText.format(model.gearBore))" : "Bore: none",
                            value: $model.gearBore,
                            in: 0...500,
                            step: 1)
                }
            }

            Text(tool == .arc
                 ? model.arcMode.hint(clickIndex: model.pending.count)
                 : tool.hint(pointCount: model.pending.count))
                .font(.caption)
                .foregroundStyle(.secondary)

            CADCursorLabel(readout: model.readout)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .fixedSize()
        .canvasChrome()
    }
}

/// The cursor position. Only this view redraws when the mouse moves.
struct CADCursorLabel: View {

    @ObservedObject var readout: CADCursorReadout

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(readout.text)
            if let pick = readout.pick {
                Text(pick)
            }
        }
        .font(.system(.caption, design: .monospaced))
    }
}
