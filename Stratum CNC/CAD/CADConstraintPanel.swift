//
//  CADConstraintPanel.swift
//  Stratum CNC
//
//  The options of the constraint tool over the canvas: what to click next, why a click was not taken, the
//  degrees of freedom left, the inference of constraints while drawing, and Cancel.
//

import SwiftUI

struct CADConstraintPanel: View {

    @ObservedObject var model: CADModel
    let tool: ConstraintTool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(tool.title)
                    .font(.headline)

                Spacer(minLength: 12)

                Toggle("Infer while drawing", isOn: Binding(get: { model.infersConstraints },
                                                            set: { model.setInfersConstraints($0) }))
                    .toggleStyle(.button)
                    .help("Drawing commands add the constraints their input implies: a line drawn nearly horizontal stays horizontal, an end clicked on another end stays joined to it")

                Button("Cancel") {
                    model.cancelDrawing()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(model.constraintPicks.isEmpty)
            }

            Text(tool.hint(model.constraintPicks))
                .font(.caption)
                .foregroundStyle(.secondary)

            if let error = model.constraintError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 12) {
                CADCursorLabel(readout: model.readout)
                Spacer(minLength: 0)
                CADFreedomLabel(model: model)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .fixedSize()
        .canvasChrome()
    }
}

/// How free the drawing still is: the degrees of freedom the constraints leave, or that it is fully constrained.
struct CADFreedomLabel: View {

    @ObservedObject var model: CADModel

    var body: some View {
        if let freedom = model.degreesOfFreedom {
            if freedom == 0 {
                Label("Fully constrained", systemImage: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(Color(canvasColor: CADConstraintLayout.constrainedColor))
            } else {
                Text("\(freedom) degrees of freedom left")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Each point can still move in X and Y, each circle can change its radius, less what the constraints hold. Green geometry is fully constrained")
            }
        }
    }
}
