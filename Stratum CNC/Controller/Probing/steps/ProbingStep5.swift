//
//  ProbingStep5.swift
//  Stratum CNC
//
//  Step 5, "Result": what was measured, the new work origin, and the controls
//  to apply it to the machine (and undo it).
//
//  `applied` lives here, so leaving the step and coming back starts with
//  nothing applied, the same as running the cycle again.
//

import SwiftUI

struct ProbingStep5: View {

    @ObservedObject var model: ControllerModel
    let flow: ProbingFlow
    @ObservedObject var sequencer: ProbingSequencer

    /// Set once Apply has written the origin, so it can be undone.
    @State private var applied: ProbingAppliedOrigin?

    var body: some View {
        let result = probingResult
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                measuredTable(result)
                originBox(result)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 12) {
                ForEach(result.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                runStartBox(result)
                applyControls(result)
            }
            .frame(width: 300)
        }
    }

    // MARK: State

    private var isLaser: Bool {
        flow.usesLaser(settings: model.probeSettings)
    }

    private var probingResult: ProbingResult {
        let layout = model.scene.machineLayout
        return ProbingResult(flow: flow,
                             settings: model.probeSettings,
                             contacts: sequencer.contacts,
                             bedMin: SIMD2(Double(layout.bedMin.x), Double(layout.bedMin.y)),
                             bedMax: SIMD2(Double(layout.bedMax.x), Double(layout.bedMax.y)))
    }

    private var connectionIsBusy: Bool {
        guard model.connection.isConnected, let status = model.connection.status else {
            return true
        }
        return !status.state.hasPrefix("Idle")
    }

    // MARK: Left: measured values and the origin

    private func measuredTable(_ result: ProbingResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ProbingSectionTitle("MEASURED")

            if result.rows.isEmpty {
                Text("Nothing was measured.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(result.rows) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.label)
                        .font(.callout)
                    Spacer(minLength: 8)
                    Text(row.value)
                        .font(.system(size: 12, design: .monospaced))
                }
            }

            if !isLaser {
                // The ball radius is part of every XY edge, so say which ball was assumed.
                Text("\(model.probeSettings.probe.diameterTitle) \(ProbingFlow.mm(model.probeSettings.probeDiameter)) mm")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .probingContainer()
    }

    private func originBox(_ result: ProbingResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ProbingSectionTitle("NEW WORK ORIGIN")

            if result.hasOrigin {
                Text(flow.originDescription)
                    .font(.callout)
                let x = result.originX.map { ProbingResult.format($0) } ?? "unchanged"
                let y = result.originY.map { ProbingResult.format($0) } ?? "unchanged"
                Text("Machine X \(x)   Y \(y)")
                    .font(.system(size: 12, design: .monospaced))
            } else if let z = result.surfaceZ {
                Text("Z0 was set on \(zSurfaceDescription) (machine Z \(ProbingResult.format(z))). Nothing else to apply.")
                    .font(.callout)
            } else {
                Text("No origin could be worked out from the measurements.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Which surface Z0 was set on, in words.
    private var zSurfaceDescription: String {
        if flow.kind == .zSurface {
            return isLaser ? "the surface under the laser focus" : "the surface under the tip"
        }
        return flow.isInside ? "the floor of the pocket" : "the top of the boss"
    }

    // MARK: Right: what a run sends, and Apply

    /// What a run would write at its start, next to what was probed. If they
    /// differ, starting a run moves the origin.
    private func runStartBox(_ result: ProbingResult) -> some View {
        let lines = model.runStartLines(forProbed: result, previousOffset: applied?.previousXYOffset ?? model.scene.xyOffset)
        return VStack(alignment: .leading, spacing: 6) {
            ProbingSectionTitle("AT THE START OF A RUN THE APP SENDS")
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.system(size: 11, design: .monospaced))
            }
            if result.hasOrigin, !result.isCarried(by: lines) {
                Label("These numbers are not the origin measured here. That is fine if the machine adds its anchor itself. If not, a run would move the origin.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func applyControls(_ result: ProbingResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let applied {
                Label("Origin written to \(model.probeSettings.workCoordinateSystemName).", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("The canvas job offset moved with it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    if result.originX != nil, result.originY != nil {
                        Button("Move over the origin") { model.moveOverProbedOrigin(result) }
                    }
                    Button("Undo") {
                        model.revertProbedOrigin(applied)
                        self.applied = nil
                    }
                    .disabled(applied.revertCommand == nil && applied.previousXYOffset == model.scene.xyOffset)
                }
                if applied.revertCommand == nil {
                    Text("The origin before probing wasn't known, so Undo only restores the canvas offset.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if result.hasOrigin {
                Button {
                    applied = model.applyProbedOrigin(result,
                                                      workCoordinateSystem: model.probeSettings.workCoordinateSystem,
                                                      previousMachineOrigin: sequencer.originBeforeRun)
                } label: {
                    Label("Apply origin", systemImage: "scope")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(connectionIsBusy)

                Text("Done without applying leaves the origin as it was. \(flow.setsZ(settings: model.probeSettings) ? "Z0 was already set during probing." : "Z0 was not changed.")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
