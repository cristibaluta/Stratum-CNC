//
//  ProbingSheet.swift
//  Stratum CNC
//
//  The guided 3D probing dialog. This view only coordinates: it owns the state
//  that outlives a single step (the flow and the sequencer), draws the header,
//  the step indicator and the footer, and shows the view of the current step.
//
//      ProbingStep1  What      Z, or an XY feature (boss / pocket, corner / center)
//      ProbingStep2  Probe     which probe, and the diameter of its tip
//      ProbingStep3  Position  where to jog the probe
//      ProbingStep4  Run       checklist, then the cycle itself
//      ProbingStep5  Result    what was measured, apply the origin
//
//  The rules live in `ProbingFlow`; the steps only present them. No sizes are asked for.
//

import SwiftUI
import StratumLink

struct ProbingSheet: View {

    @ObservedObject var model: ControllerModel
    /// Kept so the call site does not change. The probe does not use the stock.
    let geometry: StockGeometry
    /// Observed directly so the live position and the jog pad follow the machine.
    @ObservedObject var connection: SL.Connection

    @Environment(\.dismiss) private var dismiss
    @State private var flow = ProbingFlow()
    @StateObject private var sequencer: ProbingSequencer

    init(model: ControllerModel, geometry: StockGeometry, connection: SL.Connection) {
        self.model = model
        self.geometry = geometry
        self.connection = connection
        _sequencer = StateObject(wrappedValue: ProbingSequencer(model: model))
    }

    static let dialogSize = CGSize(width: 780, height: 560)

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            stepIndicator
                .padding(.horizontal, 16)
                .padding(.top, 12)

            // Each step is its own view, so whatever a step keeps in @State
            // (the checklist, what was applied) starts fresh when it is entered.
            currentStep
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(16)

            Divider()
            footer
        }
        // One size for every step, so the dialog doesn't jump between them.
        .frame(width: Self.dialogSize.width, height: Self.dialogSize.height)
        .onDisappear {
            sequencer.stopIfRunning()
        }
    }

    @ViewBuilder
    private var currentStep: some View {
        switch flow.step {
            case .what:
                ProbingStep1(flow: $flow, onAdvance: goNext)
            case .tool:
                ProbingStep2(model: model)
            case .position:
                ProbingStep3(model: model, connection: connection, flow: $flow)
            case .probe:
                ProbingStep4(model: model, connection: connection, flow: flow, sequencer: sequencer)
            case .result:
                ProbingStep5(model: model, flow: flow, sequencer: sequencer)
        }
    }

    // MARK: Header / step indicator / footer

    private var header: some View {
        HStack {
            Text("3D Probe")
                .font(.headline)
            Spacer()
        }
        .padding(16)
    }

    private var stepIndicator: some View {
        HStack(spacing: 8) {
            ForEach(ProbingFlow.Step.allCases, id: \.rawValue) { step in
                let isCurrent = step == flow.step
                let isDone = step.rawValue < flow.step.rawValue
                HStack(spacing: 6) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "\(step.rawValue + 1).circle\(isCurrent ? ".fill" : "")")
                        .foregroundStyle(isDone ? Color.green : (isCurrent ? Color.accentColor : Color.secondary))
                    Text(step.title)
                        .font(.caption)
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                }
                if step != ProbingFlow.Step.allCases.last {
                    Rectangle().fill(.quaternary).frame(height: 1)
                }
            }
        }
    }

    private var footer: some View {
        SheetFooter(showsBack: flow.step != .what) {
            FooterButton(flow.step == .result ? "Done" : "Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
        } back: {
            FooterButton("Back", action: goBack)
                .disabled(sequencer.isRunning)
        } primary: {
            FooterButton("Next", action: goNext)
                .keyboardShortcut(.defaultAction)
                .disabled(!canGoNext)
        }
    }

    // MARK: Moving between steps

    private var canGoNext: Bool {
        guard flow.canAdvance else {
            return false
        }
        // The run step is left only after a real run, not a dry run.
        if flow.step == .probe {
            return sequencer.state == .finished && !sequencer.wasDryRun
        }
        return true
    }

    private func goNext() {
        guard canGoNext else {
            return
        }
        if flow.step == .tool {
            // The tip diameter was on screen: it counts as confirmed.
            model.probeSettings.hasConfirmedBallDiameter = true
        }
        flow.advance()
    }

    private func goBack() {
        sequencer.reset()
        flow.goBack()
    }
}
