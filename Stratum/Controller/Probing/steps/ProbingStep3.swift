//
//  ProbingStep3.swift
//  Stratum CNC
//
//  Step 3, "Position": where to jog the probe before the cycle runs. The
//  drawing on the left is where the corner is chosen; the column on the right
//  has the live position, what to do, the settings summary and a jog pad.
//

import SwiftUI
import StratumLink

struct ProbingStep3: View {

    @ObservedObject var model: ControllerModel
    /// Observed directly so the live position and the jog pad follow the machine.
    @ObservedObject var connection: SL.Connection
    @Binding var flow: ProbingFlow

    @State private var isShowingSettings = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            diagram
            sidebar
        }
    }

    // MARK: Left: the drawing

    private var diagram: some View {
        VStack(spacing: 8) {
            ProbingStockDiagram(flow: $flow, settings: model.probeSettings)
                .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 6) {
                Image(systemName: "circle.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text("\(selectionHint) The dot is where to jog the probe to, not where it is now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var selectionHint: String {
        flow.choosesPoint ? "Click a corner, an edge or the center to choose it." : ""
    }

    // MARK: Right: position, instructions, jog

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                livePosition
                instructionList
                settingsRow
                ProbingJogPad(model: model, connection: connection)
            }
        }
        .frame(width: 280)
    }

    private var livePosition: some View {
        VStack(alignment: .leading, spacing: 2) {
            ProbingSectionTitle("WORK POSITION")
            if let status = connection.status {
                Text(String(format: "X %.3f   Y %.3f   Z %.3f",
                            status.workPosition.x, status.workPosition.y, status.workPosition.z))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
            } else {
                Text("Not connected")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var instructionList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(flow.instructions(settings: model.probeSettings).enumerated()), id: \.offset) { index, text in
                HStack(alignment: .top, spacing: 8) {
                    Text("\(index + 1)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                    Text(text)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The settings that matter for this tool, and a button for the rest.
    private var settingsRow: some View {
        let settings = model.probeSettings
        return HStack(alignment: .top, spacing: 8) {
            Text(settingsSummary(settings))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                isShowingSettings.toggle()
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .buttonStyle(.quiet)
            .popover(isPresented: $isShowingSettings, arrowEdge: .bottom) {
                ProbingSettingsView(settings: $model.probeSettings)
            }
        }
    }

    private func settingsSummary(_ settings: ProbingSettings) -> String {
        let safeZ = "Safe Z \(ProbingFlow.mm(settings.safeZ))"
        let feeds = "\(ProbingFlow.mm(settings.searchFeed))/\(ProbingFlow.mm(settings.measureFeed))"
        let summary = "\(safeZ) · feed \(feeds) mm/min"
        guard settings.probe.hasEditableDiameter else {
            return summary
        }
        return "\(summary) · \(settings.probe.tipName) Ø\(ProbingFlow.mm(settings.probeDiameter))"
    }
}
