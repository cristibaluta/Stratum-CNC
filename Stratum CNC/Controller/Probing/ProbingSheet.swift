//
//  ProbingSheet.swift
//  Stratum CNC
//
//  The guided 3D probing dialog. This view only coordinates: it owns the state
//  that outlives a single step (the flow and the sequencer), draws the header,
//  the step indicator and the footer, and shows the view of the current step.
//
//      ProbingStep1  What      the ProbingType: Z, or a boss / pocket by corner / center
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
                ProbingStep2(model: model, type: flow.type)
            case .position:
                ProbingStep3(model: model, connection: connection, flow: $flow)
            case .probe:
                ProbingStep4(model: model, connection: connection, flow: flow, sequencer: sequencer)
            case .result:
                ProbingStep5(model: model, flow: flow, sequencer: sequencer)
        }
    }

    // MARK: Header / step indicator / footer

    /// The title with the step progress to its right, on one row.
    private var header: some View {
        HStack(spacing: 24) {
            Text("Probing")
                .font(.headline)
            ProbingStepIndicator(flow: flow, hardware: model.probeSettings.probe)
        }
        .padding(16)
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
        // A probe that cannot do what was chosen is not accepted.
        if flow.step == .tool, !flow.type.supports(model.probeSettings.probe) {
            return false
        }
        // The run step is left only after the cycle has finished.
        if flow.step == .probe {
            return sequencer.state == .finished
        }
        return true
    }

    private func goNext() {
        guard canGoNext else {
            return
        }
        if flow.step == .what, !flow.type.supports(model.probeSettings.probe),
           let supported = flow.type.supportedProbes.first {
            // The saved probe cannot do this: start from one that can.
            model.probeSettings.hardware = supported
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
