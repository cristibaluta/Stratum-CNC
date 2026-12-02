//
//  ProbingStep4.swift
//  Stratum CNC
//
//  Step 4, "Run": the list of what the cycle will do, the checklist to tick
//  first, and the start / stop controls. The progress of each row comes from
//  the sequencer while it runs.
//
//  The checklist and the dry-run switch live here, so they start fresh every
//  time the step is entered. `ProbingSheet` only needs to know when the run has
//  finished (to enable Next).
//

import SwiftUI
import StratumLink

struct ProbingStep4: View {

    @ObservedObject var model: ControllerModel
    /// Observed directly so the Unlock button appears when the machine goes into alarm.
    @ObservedObject var connection: SL.Connection
    let flow: ProbingFlow
    @ObservedObject var sequencer: ProbingSequencer

    /// Indices of the ticked checklist items.
    @State private var checks = Set<Int>()
    @State private var isDryRun = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            planList
                .frame(maxWidth: .infinity, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 12) {
                if showsChecklist {
                    checklistView
                }
                runControls
            }
            .frame(width: 300)
        }
    }

    // MARK: State

    private var isInAlarm: Bool {
        connection.status?.state.lowercased().hasPrefix("alarm") == true
    }

    private var isFailed: Bool {
        if case .failed = sequencer.state {
            return true
        }
        return false
    }

    /// The checklist is only for before a run, not while or after one.
    private var showsChecklist: Bool {
        sequencer.state == .idle || sequencer.state == .stopped || isFailed
    }

    private var plan: [ProbingStepPlan] {
        ProbingCycleBuilder(flow: flow,
                            settings: model.probeSettings,
                            zeroZCommand: model.zeroCommand(z: true)).build()
    }

    private var problems: [String] {
        ProbingCycleBuilder.problems(flow: flow, settings: model.probeSettings)
    }

    // MARK: Checklist rules

    private static let checklist = [
        "The probe is in the spindle and triggers when I touch the tip.",
        "The spindle is off.",
        "The tip is above the dot and above the stock.",
        "Nothing above the stock is in the probe's way.",
    ]

    private var checklistItems: [String] {
        Self.checklist
    }

    /// The tip diameter has to be confirmed once, unless the probe's tip is fixed.
    private var needsDiameterConfirmation: Bool {
        model.probeSettings.probe.hasEditableDiameter && !model.probeSettings.hasConfirmedBallDiameter
    }

    private var allChecked: Bool {
        checks.count == checklistItems.count && !needsDiameterConfirmation
    }

    /// Why Start is disabled, or nil.
    private var startBlocker: String? {
        if let first = problems.first {
            return first
        }
        if !allChecked {
            return "Tick every item first."
        }
        if !isDryRun, let blocker = sequencer.startBlocker {
            return blocker
        }
        return nil
    }

    // MARK: Left: what will happen

    private var planList: some View {
        let rows = sequencer.rows.isEmpty ? ProbingSequencer.previewRows(of: plan) : sequencer.rows

        return VStack(alignment: .leading, spacing: 6) {
            ProbingSectionTitle("WHAT WILL HAPPEN")

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(rows) { row in
                        planRow(row)
                    }
                    resultSection
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            .probingContainer()
        }
    }

    /// One step: its title, what it does and by how much, the G-code, and what came back.
    private func planRow(_ row: ProbingSequencer.Row) -> some View {
        HStack(alignment: .top, spacing: 8) {
            rowIcon(row.status)
                .frame(width: 16, height: 16)

            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .font(.callout.weight(row.status == .running ? .semibold : .regular))
                    .foregroundStyle(row.status == .pending ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail = row.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !row.lines.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(row.lines.enumerated()), id: \.offset) { _, line in
                            codeLine(line)
                        }
                    }
                }

                if let response = row.response {
                    Label(response, systemImage: "arrow.turn.down.right")
                        .font(.caption)
                        .foregroundStyle(row.status == .failed ? Color.red : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// A line of G-code in monospace; a comment line is dimmer.
    private func codeLine(_ line: String) -> some View {
        Text(line)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(line.hasPrefix(";") ? .tertiary : .secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// How the touches become the result, at the end of the list.
    private var resultSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            ProbingSectionTitle("HOW THE RESULT IS SET")
            ForEach(resultNotes) { note in
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let code = note.code {
                        codeLine(code)
                    }
                }
            }
        }
    }

    private var resultNotes: [ProbingCycleBuilder.ResultNote] {
        ProbingCycleBuilder(flow: flow,
                            settings: model.probeSettings,
                            zeroZCommand: model.zeroCommand(z: true)).resultNotes
    }

    @ViewBuilder
    private func rowIcon(_ status: ProbingSequencer.RowStatus) -> some View {
        switch status {
            case .pending:
                Image(systemName: "circle").foregroundStyle(.tertiary)
            case .running:
                ProgressView().controlSize(.small)
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed:
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }

    // MARK: Right: checklist

    private var checklistView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProbingSectionTitle("BEFORE YOU START")

            ForEach(Array(checklistItems.enumerated()), id: \.offset) { index, text in
                Toggle(isOn: Binding(
                    get: { checks.contains(index) },
                    set: { if $0 { checks.insert(index) } else { checks.remove(index) } }
                )) {
                    Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }

            if needsDiameterConfirmation {
                Toggle(isOn: $model.probeSettings.hasConfirmedBallDiameter) {
                    Text("The \(model.probeSettings.probe.tipName) is Ø\(ProbingFlow.mm(model.probeSettings.probeDiameter)) mm.")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ForEach(problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: Right: start / stop

    private var runControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch sequencer.state {
                case .idle, .stopped:
                    Toggle("Dry run: write the G-code to the log, don't move", isOn: $isDryRun)
                        .font(.caption)
                    startButton
                    if let blocker = startBlocker {
                        Text(blocker).font(.caption).foregroundStyle(.secondary)
                    }
                    if sequencer.state == .stopped {
                        Text("Stopped. The machine may need unlocking before the next run.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if isInAlarm {
                        unlockButton
                    }

                case .running:
                    Button(role: .destructive) {
                        sequencer.stop()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    Text("Keep a hand near the machine's emergency stop.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                case .finished:
                    Label(sequencer.wasDryRun ? "Dry run done. See the log." : "Probing finished.",
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    if sequencer.wasDryRun {
                        Button("Run it for real") { sequencer.reset() }
                    } else {
                        Text("Press Next to see what was measured.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                case let .failed(message):
                    Label("Probing stopped", systemImage: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                    Text(message)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        unlockButton
                        startButton
                    }
            }
        }
    }

    private var unlockButton: some View {
        Button("Unlock the machine") { model.sendRawCommand(model.unlockCommand) }
    }

    private var startButton: some View {
        Button {
            sequencer.start(plan: plan, dryRun: isDryRun)
        } label: {
            Label(isDryRun ? "Dry run" : "Start probing", systemImage: "play.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(startBlocker != nil)
    }
}
