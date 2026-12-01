//
//  ProbingSheet.swift
//  Stratum CNC
//
//  The guided 3D probing dialog. This view only coordinates: it owns the state
//  that outlives a single step, draws the header, the step indicator and the
//  footer, and shows the view of the current step.
//
//      ProbingStep1  What      Z, or an XY feature (boss / pocket, corner / center)
//      ProbingStep2  Probe     which tool, and its ball diameter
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
    /// The laser was switched on from the position step and has not been
    /// switched off yet (the cycle does that). Turned off if the dialog goes away first.
    @State private var isLaserOn = false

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
        .onChange(of: sequencer.state) { _, state in
            // The cycle turns the beam off and leaves laser mode itself.
            if isLaser, !sequencer.wasDryRun, state == .finished {
                isLaserOn = false
            }
        }
        .onDisappear {
            sequencer.stopIfRunning()
            switchLaserOff()
        }
    }

    @ViewBuilder
    private var currentStep: some View {
        switch flow.step {
            case .what:
                ProbingStep1(flow: $flow, onAdvance: goNext)
            case .tool:
                ProbingStep2(model: model, flow: flow)
            case .position:
                ProbingStep3(model: model,
                             connection: connection,
                             flow: $flow,
                             isLaser: isLaser,
                             isLaserOn: isLaserOn,
                             laserBlocker: sequencer.startBlocker,
                             onToggleLaser: toggleLaser)
            case .probe:
                ProbingStep4(model: model, flow: flow, sequencer: sequencer, isLaserOn: isLaserOn)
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
        if flow.step == .tool, !isLaser {
            // The ball diameter was on screen: it counts as confirmed.
            model.probeSettings.hasConfirmedBallDiameter = true
        }
        flow.advance()
    }

    private func goBack() {
        sequencer.reset()
        // Back from the run step to refocus keeps the beam on; leaving
        // the position step switches it off.
        if flow.step == .position {
            switchLaserOff()
        }
        flow.goBack()
    }

    // MARK: Laser

    /// The laser is the tool for this run.
    private var isLaser: Bool {
        flow.usesLaser(settings: model.probeSettings)
    }

    private func toggleLaser() {
        if isLaserOn {
            switchLaserOff()
        } else {
            switchLaserOn()
        }
    }

    private func switchLaserOn() {
        guard sequencer.startBlocker == nil else {
            return
        }
        model.connection.appendLog("3D probe: laser on.")
        ProbingCycleBuilder.laserOn.forEach { model.sendRawCommand($0) }
        isLaserOn = true
    }

    /// Beam off and out of laser mode, if it was on. The cycle does this itself
    /// when it runs, so this is for going back or closing the dialog.
    private func switchLaserOff() {
        guard isLaserOn else {
            return
        }
        isLaserOn = false
        model.connection.appendLog("3D probe: laser off.")
        [ProbingCycleBuilder.laserTestOff, ProbingCycleBuilder.laserModeOff].forEach { model.sendRawCommand($0) }
    }
}
