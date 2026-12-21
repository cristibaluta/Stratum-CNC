//
//  CADSelectPanel.swift
//  Stratum CNC
//
//  The options of the Select tool and of the modify tools over the canvas: how a selection
//  combines with the one before, the distance, radius or sizes of the tool, and what to click next.
//  Like the demo's drawing panel, without its demo-only controls.
//

import SwiftUI
import StratumCAD

struct CADSelectPanel: View {

    @ObservedObject var model: CADModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let modify = model.modifyTool {
                // While a corner is sized its overlay has the value and the buttons
                if model.cornerEdit == nil {
                    modifyControls(modify)
                }
                if modify.isPattern && !model.modifyChoosingObjects {
                    patternControls(modify)
                }
            } else {
                selectControls
            }

            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)

            CADCursorLabel(readout: model.readout)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .fixedSize()
        .canvasChrome()
    }

    private var hint: String {
        if model.modifyTool != nil {
            return model.modifyHint
        }
        return model.selectCorner == nil
            ? "Click an object, or empty space to start a rectangle"
            : "Click the opposite corner | right of the first corner: window, left: crossing"
    }

    private var selectControls: some View {
        HStack(spacing: 8) {
            combinePicker

            Button("Cancel box") {
                model.cancelDrawing()
            }
            .keyboardShortcut(.cancelAction)
            .disabled(model.selectCorner == nil)

            Button("Clear selection") {
                model.clearSelection()
            }
            .disabled(model.selection.isEmpty)
        }
    }

    private var combinePicker: some View {
        Picker("Combine", selection: $model.selectCombine) {
            Text("Replace").tag(CAD.SelectionCombine.replace)
            Text("Add").tag(CAD.SelectionCombine.add)
            Text("Remove").tag(CAD.SelectionCombine.remove)
            Text("Toggle").tag(CAD.SelectionCombine.toggle)
        }
        .pickerStyle(.menu)
        .fixedSize()
    }

    /// The settings of a pattern tool. The panel only collects numbers: the ARRAY command made from them does
    /// the work, and the preview on the canvas is that command run without being kept.
    @ViewBuilder
    private func patternControls(_ modify: ModifyTool) -> some View {
        switch modify {
        case .rectangularPattern:
            HStack(spacing: 12) {
                Stepper("Rows: \(model.patternRows)", value: $model.patternRows, in: 1...200)
                Stepper("Columns: \(model.patternColumns)", value: $model.patternColumns, in: 1...200)
                CADNumberField(title: "Row distance", value: $model.patternRowSpacing)
                CADNumberField(title: "Column distance", value: $model.patternColumnSpacing)
            }
        case .circularPattern:
            HStack(spacing: 12) {
                Stepper("Items: \(model.patternCount)", value: $model.patternCount, in: 2...200)
                CADNumberField(title: "Angle", value: $model.patternAngle)
                Toggle("Rotate items", isOn: $model.patternRotatesItems)
                    .toggleStyle(.button)
            }
        default:
            EmptyView()
        }
    }

    private func modifyControls(_ modify: ModifyTool) -> some View {
        HStack(spacing: 8) {
            if model.modifyChoosingObjects {
                Button("Done") {
                    Task {
                        await model.finish()
                    }
                }
                .keyboardShortcut(.return, modifiers: [])
                .disabled(model.selection.isEmpty)
            } else {
                if modify == .copy {
                    Button("Finish") {
                        Task {
                            await model.finish()
                        }
                    }
                    .keyboardShortcut(.return, modifiers: [])
                    .disabled(model.modifySeconds.isEmpty)
                }
                if modify.isPattern {
                    Button("Apply") {
                        Task {
                            await model.finish()
                        }
                    }
                    .keyboardShortcut(.return, modifiers: [])
                    .disabled(model.patternCommand(modify, center: model.modifyBase) == nil)
                }
                if modify.usesSelection {
                    Button("Change objects") {
                        model.chooseModifyObjects()
                    }
                }
            }
            switch modify {
            case .mirror:
                Toggle("Erase originals", isOn: $model.mirrorErasesOriginals)
                    .toggleStyle(.button)
            case .offset:
                Stepper("Distance: \(CADText.format(model.offsetDistance))",
                        value: $model.offsetDistance, in: 0.5...100, step: 0.5)
            case .fillet:
                Stepper("Radius: \(CADText.format(model.filletRadius))",
                        value: $model.filletRadius, in: 0...100, step: 1)
            case .chamfer:
                Stepper("First: \(CADText.format(model.chamferFirst))",
                        value: $model.chamferFirst, in: 0...100, step: 1)
                Stepper("Second: \(CADText.format(model.chamferSecond))",
                        value: $model.chamferSecond, in: 0...100, step: 1)
            case .trim, .extend:
                Button("Clear edges") {
                    model.clearSelection()
                }
                .disabled(model.selection.isEmpty)
            default:
                EmptyView()
            }
            if model.modifyChoosingObjects {
                combinePicker
            }
            Button("Cancel") {
                model.cancelDrawing()
            }
            .keyboardShortcut(.cancelAction)
            .disabled(!model.modifyInProgress)
        }
    }
}

/// A number typed into the panel, with its title in front. Whatever is typed that is not a number is ignored.
struct CADNumberField: View {

    let title: String
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 4) {
            Text(title + ":")
            TextField(title, value: $value, format: .number.precision(.fractionLength(0...4)))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
        }
    }
}
