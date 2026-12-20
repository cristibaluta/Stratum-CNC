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
                modifyControls(modify)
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
