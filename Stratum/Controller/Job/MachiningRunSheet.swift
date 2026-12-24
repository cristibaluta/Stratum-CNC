//
//  MachiningRunSheet.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 20.09.2026.
//

import SwiftUI
import StratumCAM
import StratumLink

/// Pre-run review sheet presented from `GCodeViewer`'s Play/"Send to
/// Machine" button, before anything is actually uploaded to the machine.
///
/// Mirrors what MakerStudio's "Machining Wizard" spreads across five tabs
/// (Set Stock / Set Origin / Auto Probe / Assist Options / Run) — but as one
/// fixed two-column view instead of a tab flow, since every one of those
/// settings is small enough to review at a glance together, without
/// scrolling. Unlike MakerStudio's "Set Origin" tab, the origin section here
/// is read-only: this app sets the job origin from the canvas's XY offset
/// control (`JobAreaSettingsView`), not from this sheet, so it's shown as
/// info text only — change it on the canvas, then reopen this sheet (or just
/// re-check the number here) before starting.
///
/// Sections are split by hand into `leftColumn`/`rightColumn` rather than
/// auto-flowed, so the two columns stay visually balanced (a right column of
/// mostly toggles reads taller per row than the info-only left column). A
/// new section later is just one more call in whichever column has room —
/// or, past a certain point, a third column is a straightforward addition
/// alongside these two.
///
/// Reads `ControllerModel`/`GCodeStore`/`CAMModel` directly rather than
/// taking a narrower set of bindings — same reasoning as `PanelProbe`/
/// `PanelAccessories` elsewhere in this app, which all take the whole model.
struct MachiningRunSheet: View {

    @ObservedObject var model: ControllerModel
    @ObservedObject var gCodeModel: GCodeStore
    @ObservedObject var camModel: CAMModel
    /// Observed directly, not just through `model`, so the warning banner
    /// reacts live if the connection drops while this sheet is already
    /// open — same reasoning as `GCodeViewer`/`MachineConnectSheet` observing
    /// it directly rather than through `ControllerModel`.
    @ObservedObject var connection: SL.Connection

    @Environment(\.dismiss) private var dismiss

    /// Same gate `GCodeViewer.canStartJob` uses — duplicated rather than
    /// shared because that one is `private` to the view it disables buttons
    /// in; both read the same three properties.
    private var canStartJob: Bool {
        !readinessChecks.contains { $0.state == .blocked }
    }

    private enum CheckState {
        case ok, warning, blocked
    }

    private struct ReadinessCheck: Identifiable {
        let id: String
        let state: CheckState
        let title: String
        var actionTitle: String? = nil
        var action: (() -> Void)? = nil
        var actionDisabled = false
    }

    /// Real, live checks only — nothing here is assumed to pass. `.blocked`
    /// disables Start Job; `.warning` is shown but doesn't block (e.g. a tool
    /// with no tool only limits the preview, the machine can still run it).
    private var readinessChecks: [ReadinessCheck] {
        var checks: [ReadinessCheck] = []
        let lines = gCodeModel.document.lines

        if connection.isConnected {
            checks.append(.init(id: "connection", state: .ok, title: "Machine connected"))
        } else {
            checks.append(.init(id: "connection", state: .blocked, title: "No machine connected",
                                actionTitle: "Select Machine…", action: {
                // Swaps this sheet for `MachineConnectSheet` rather than stacking
                // a second one; it hands back to a fresh review sheet once connected.
                dismiss()
                model.isShowingMachinePicker = true
            }))
        }

        if lines.isEmpty {
            checks.append(.init(id: "gcode", state: .blocked, title: "No G-code loaded"))
        } else {
            let count = gCodeModel.document.passes.count
            checks.append(.init(id: "gcode", state: .ok,
                                title: "\(lines.count) lines · \(count) pass\(count == 1 ? "" : "s")"))
        }

        let machineBusy = connection.isConnected && connection.status?.isBusy == true
        if machineBusy {
            checks.append(.init(id: "busy", state: .blocked, title: "Machine is busy with another job"))
        }

        if !lines.isEmpty {
            checks.append(sentCheck(canSend: connection.isConnected && !machineBusy))
        }

        if let fit = fitCheck {
            checks.append(fit)
        }

        let unassigned = gCodeModel.tools.filter { gCodeModel.toolAssignments[$0] == nil }
        if !unassigned.isEmpty {
            let list = unassigned.map { "T\($0)" }.joined(separator: ", ")
            checks.append(.init(id: "tools", state: .warning, title: "No tool assigned for \(list)"))
        } else if !gCodeModel.tools.isEmpty {
            checks.append(.init(id: "tools", state: .ok, title: "Tools assigned"))
        }
        return checks
    }

    /// Fingerprint of the program as it is now. The sheet is modal, so the
    /// document can't change while it is open — computed once on appear
    /// rather than per render (hashing a large program isn't free).
    @State private var currentFingerprint: String?

    /// The program's XY cutting bounds, measured once on appear (the sheet is
    /// modal, so the program can't change underneath it).
    @State private var jobBounds: SL.Bounds?

    /// Stock footprint (X, Y) in mm, from the file's header or the canvas picker.
    private var stockFootprint: (x: Double, y: Double)? {
        if let stock = gCodeModel.document.loadedHeader?.stock {
            return (Double(stock.sizeX), Double(stock.sizeY))
        }
        if case let .rectangular(width, height, _) = camModel.controllerStock.geometry {
            return (Double(width), Double(height))
        }
        return nil
    }

    /// Whether the cutting area fits the stock. Compares sizes only: where on
    /// the stock the job sits is set by the origin, which isn't known here.
    private var fitCheck: ReadinessCheck? {
        guard let bounds = jobBounds, let stock = stockFootprint else {
            return nil
        }
        let width = Double(bounds.width), height = Double(bounds.height)
        let size = "\(format(width)) × \(format(height)) mm"
        if width > stock.x + 0.01 || height > stock.y + 0.01 {
            return .init(id: "fit", state: .warning,
                         title: "Job (\(size)) is larger than the stock (\(format(stock.x)) × \(format(stock.y)) mm)")
        }
        return .init(id: "fit", state: .ok, title: "Job fits the stock · \(size)")
    }

    private var isSent: Bool {
        currentFingerprint != nil && currentFingerprint == model.sentJobFingerprint
    }

    private func sendNow() {
        model.sendJob(
            fileName: gCodeModel.document.fileName,
            contents: gCodeModel.document.lines.map { $0.text }.joined(separator: "\n")
        )
    }

    /// "Sent" is tracked for this app session only, by content: nothing is
    /// read back from the machine's SD card, since a file with the same name
    /// there isn't proof it holds this code.
    private func sentCheck(canSend: Bool) -> ReadinessCheck {
        if model.uploader.isActive {
            var title = "Sending to machine…"
            if case let .transferring(sent, total) = model.uploader.state, total > 0 {
                title = "Sending to machine… \(Int(Double(sent) / Double(total) * 100))%"
            }
            return .init(id: "sent", state: .blocked, title: title)
        }
        // Status only: sending is the footer button's job.
        if isSent {
            return .init(id: "sent", state: .ok, title: "G-code on machine")
        }
        if case let .failed(message) = model.uploader.state {
            return .init(id: "sent", state: .blocked, title: "Send failed: \(message)")
        }
        let wasEdited = model.sentJobFingerprint != nil
        return .init(id: "sent", state: .blocked,
                     title: wasEdited ? "G-code changed since it was sent" : "G-code not sent to machine yet")
    }

    /// Everything that must pass before the file can be sent (the "sent" row
    /// itself can't gate its own button).
    private var canSendNow: Bool {
        !readinessChecks.contains { $0.state == .blocked && $0.id != "sent" }
            && !model.uploader.isActive
    }

    private var sendProgressTitle: String {
        if case let .transferring(sent, total) = model.uploader.state, total > 0 {
            return "Sending… \(Int(Double(sent) / Double(total) * 100))%"
        }
        return "Sending…"
    }

    /// What gets sent: where the G-code's own 0,0 goes. Derived from the job
    /// area's position (see `CanvasSceneModel.jobAreaOffset`).
    private var offset: SIMD2<Float> {
        model.scene.xyOffset
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 24) {
                    stockSection
                    originSection
                    toolsSection
                }
                .frame(maxWidth: .infinity, alignment: .top)

                VStack(alignment: .leading, spacing: 24) {
                    autoProbeSection
                    assistOptionsSection
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .padding(24)

            airCutRow
                .padding(.horizontal, 24)
                .padding(.bottom, 20)

            if let problem = blockingProblem {
                problem
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
            }

            Divider()

            footer
        }
        .frame(width: 800)
        .onAppear {
            jobBounds = SL.Bounds.cutting(in: programContents)
            currentFingerprint = ControllerModel.fingerprint(
                fileName: gCodeModel.document.fileName,
                contents: gCodeModel.document.lines.map { $0.text }.joined(separator: "\n")
            )
        }
    }

    // MARK: - Header / footer

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Review & Start")
                    .font(.title3.weight(.semibold))
                Text(gCodeModel.document.fileName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                headerStatus
                    .font(.callout)
                machineStatus
                    .font(.caption)
            }
        }
        .padding(24)
    }

    /// The machine's live state on its own row, apart from the readiness
    /// warning above it: a dot for the connection and the controller's state
    /// text (Idle, Run, Hold…). Green when idle, orange when busy, red when
    /// not connected.
    @ViewBuilder
    private var machineStatus: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(machineStatusColor)
                .frame(width: 7, height: 7)
            Text(machineStatusText)
                .foregroundStyle(.secondary)
        }
    }

    private var machineStatusText: String {
        guard connection.isConnected else {
            return "Machine not connected"
        }
        if let state = connection.status?.state, !state.isEmpty {
            return "Machine \(state)"
        }
        return "Machine connected"
    }

    private var machineStatusColor: Color {
        guard connection.isConnected else {
            return .red
        }
        return connection.status?.isBusy == true ? .orange : .green
    }

    /// Right side of the header: a green tick when everything is ready to run,
    /// otherwise a warning saying what's missing (usually "not sent yet").
    @ViewBuilder
    private var headerStatus: some View {
        if isSent && canStartJob {
            statusLabel(model.airCutEnabled ? "Ready to run · air cut" : "Ready to run",
                        model.airCutEnabled ? .warning : .ok)
        } else if model.uploader.isActive {
            statusLabel(sendProgressTitle, .warning)
        } else if !isSent && !readinessChecks.contains(where: { $0.state == .blocked && $0.id != "sent" }) {
            statusLabel("File not sent to the machine yet", .warning)
        } else if let blocker = readinessChecks.first(where: { $0.state == .blocked && $0.id != "sent" }) {
            HStack(spacing: 8) {
                statusLabel(blocker.title, .blocked)
                if let title = blocker.actionTitle, let action = blocker.action {
                    Button(title, action: action)
                        .stLinkButtonStyle()
                }
            }
        }
    }

    private func statusLabel(_ text: String, _ state: CheckState) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon(for: state))
                .foregroundStyle(color(for: state))
            Text(text)
                .foregroundStyle(state == .ok ? Color.secondary : color(for: state))
        }
    }

    /// Something the header can't carry: a failed upload. Shown only when it
    /// happens, so it costs no space otherwise.
    private var blockingProblem: Text? {
        if case let .failed(message) = model.uploader.state, !isSent {
            return Text("Send failed: \(message)")
                .font(.caption)
                .foregroundColor(.red)
        }
        return nil
    }

    private var footer: some View {
        SheetFooter {
            FooterButton("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
        } primary: {
            if model.uploader.isActive {
                Button {} label: {
                    Label(sendProgressTitle, systemImage: "arrow.up.circle")
                        .lineLimit(1)
                        .frame(width: primaryButtonWidth)
                }
                .prominentButtonStyle()
                .controlSize(.large)
                .disabled(true)
            } else if isSent {
                // Press-and-hold, with no Return-key shortcut: this starts the
                // machine, so it can't be reached by a stray keypress or click
                // meant for "Send to Machine" a moment ago.
                HoldToStartButton(width: primaryButtonWidth) {
                    model.startSentJob()
                    dismiss()
                }
                .disabled(!canStartJob)
            } else {
                Button {
                    sendNow()
                } label: {
                    Label("Send to Machine", systemImage: "arrow.up.circle")
                        .lineLimit(1)
                        .frame(width: primaryButtonWidth)
                }
                .prominentButtonStyle()
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSendNow)
            }
        }
    }

    /// Wide enough for "Send to Machine" and "Sending… 42%" on one line; the same for all three
    /// primary buttons, so the footer doesn't change size as the job goes through them.
    private let primaryButtonWidth: CGFloat = 170

    // MARK: - Stock

    /// Prefers the loaded file's own header (what the CAM program actually
    /// says it was cut for — `StockSpec`, mm) over the canvas's stock
    /// picker, falling back to the picker only when the header says nothing
    /// (see `GCodeHeader.stock`'s doc comment). Either way this is read-only
    /// here — the picker itself (`MaterialPanelView`) lives on the canvas
    /// toolbar, not in this sheet.
    private var stockSection: some View {
        section("STOCK", systemImage: "cube", status: fitCheck?.state) {
            if let stock = gCodeModel.document.loadedHeader?.stock {
                infoRow("Size", "\(format(stock.sizeX)) × \(format(stock.sizeY)) × \(format(stock.sizeZ)) mm")
                if let material = stock.material {
                    infoRow("Material", material)
                }
                if let bounds = jobBounds {
                    infoRow("Job", "\(format(bounds.width)) × \(format(bounds.height)) mm")
                }
                fitWarning
                Text("From the file's header")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                switch camModel.controllerStock.geometry {
                    case let .rectangular(width, height, depth):
                        infoRow("Size", "\(format(width)) × \(format(height)) × \(format(depth)) mm")
                    case let .cylindrical(diameter, length):
                        infoRow("Size", "Ø\(format(diameter)) × \(format(length)) mm")
                    case let .disk(outer, inner, depth):
                        infoRow("Size", "Ø\(format(outer)) / Ø\(format(inner)) × \(format(depth)) mm")
                }
                infoRow("Material", "\(camModel.controllerStock.material)")
                fitWarning
                Text("From the canvas stock picker")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Only shown when the job doesn't fit; the title tick covers the good case.
    @ViewBuilder
    private var fitWarning: some View {
        if let fit = fitCheck, fit.state == .warning {
            Text(fit.title)
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    // MARK: - Origin (info only — see type doc comment)

    private var originSection: some View {
        section("WORK ORIGIN", systemImage: "scope") {
            infoRow("X Offset", "\(format(offset.x)) mm", emphasized: true)
            infoRow("Y Offset", "\(format(offset.y)) mm", emphasized: true)
            infoRow("Z", model.airCutEnabled
                    ? "Air cut +\(format(model.airCutHeight)) mm"
                    : (model.autoZBeforeRun ? "Auto probe" : "Current zero"),
                    emphasized: true)
            Text("Change the offset in the legend settings of the job area.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Tools

    private var toolsState: CheckState? {
        gCodeModel.tools.isEmpty
            ? nil
            : (gCodeModel.tools.contains { gCodeModel.toolAssignments[$0] == nil } ? .warning : .ok)
    }

    @ViewBuilder
    private var toolsSection: some View {
        if !gCodeModel.tools.isEmpty {
            section("TOOLS", systemImage: "wrench.and.screwdriver", status: toolsState) {
                ForEach(gCodeModel.tools, id: \.self) { number in
                    HStack {
                        Text("T\(number)")
                            .font(.caption.monospaced())
                            .frame(width: 32, alignment: .leading)
                        if let tool = gCodeModel.toolAssignments[number] {
                            Text(tool.displayName)
                                .font(.caption)
                        } else {
                            Text("Not assigned")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    // MARK: - Auto Probe

    private var programContents: String {
        gCodeModel.document.lines.map { $0.text }.joined(separator: "\n")
    }

    private var autoProbeSection: some View {
        section("PROBING", systemImage: "arrow.down.to.line", tag: "Runs at start") {
            scanRow

            Divider()

            Toggle("Auto Z Height Probing", isOn: $model.autoZBeforeRun)
                .help("Probes the surface and sets work Z zero at the trigger point, before anything else runs")
                .disabled(model.airCutEnabled)

            Divider()

            Toggle("Auto Workpiece Leveling", isOn: $model.levelBeforeRun)
                .help("Probes a height-map grid over the cutting area plus a margin. Does not change work zero")
                .disabled(model.airCutEnabled)

            if model.levelBeforeRun && !model.airCutEnabled {
                HStack(spacing: 20) {
                    Stepper(
                        "Grid \(model.levelGridPoints)×\(model.levelGridPoints)",
                        value: $model.levelGridPoints,
                        in: 2...10
                    )
                    Stepper(
                        "Margin \(Int(model.levelMargin)) mm",
                        value: $model.levelMargin,
                        in: 0...20,
                        step: 1
                    )
                }
                .font(.caption)
            }
        }
    }

    /// Test run in the air: Z zero goes above the tool instead of onto the
    /// stock, and probing/leveling are skipped (so they're disabled above).
    /// Not part of Probing and not in a card: it's a separate, run-level mode.
    private var airCutRow: some View {
        HStack(spacing: 12) {
            Toggle("Air cut (test run)", isOn: $model.airCutEnabled)
                .help("Sets work Z zero above the tool's current position and skips probing and leveling, so the whole program runs in the air")
            if model.airCutEnabled {
                Text("Z zero")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("mm", value: $model.airCutHeight, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .onChange(of: model.airCutHeight) { value in
                        // Keep it a sane, positive distance.
                        if value < 1 {
                            model.airCutHeight = 1
                        } else if value > 100 {
                            model.airCutHeight = 100
                        }
                    }
                Text("mm above the tool")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Put the tool above the stock first. Probing and leveling are skipped.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            } else {
                Spacer()
            }
        }
    }

    /// Scan is an action, not a setting: it moves the machine now, so it has
    /// its own states (ready, scanning with a Stop, done) and says why it's
    /// unavailable.
    private var scanRow: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Scan machining area")
                    Text("Optional")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.15))
                        .clipShape(Capsule())
                }
                Text(scanStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isScanning {
                Button("Stop") { model.stopScan() }
            } else {
                Button(model.hasScanned ? "Scan again" : "Scan") {
                    model.scanMachiningArea(contents: programContents)
                }
                .disabled(!model.canScanMachiningArea(contents: programContents))
            }
        }
        .help("Traces the cutting area with the probe laser so you can see where the job lands on the stock. Doesn't change work zero")
    }

    private var scanStatus: String {
        if model.isScanning {
            return "Tracing the outline with the probe laser…"
        }
        if model.hasScanned {
            return "Done. The laser traced the cutting area."
        }
        if !connection.isConnected {
            return "Connect a machine to scan."
        }
        if connection.status?.isBusy == true || model.uploader.isActive {
            return "Unavailable while the machine is busy."
        }
        if jobBounds == nil {
            return "No XY cutting moves to scan."
        }
        return "Check the cutting area before machining."
    }

    // MARK: - Assist options

    private var assistOptionsSection: some View {
        section("MACHINE ASSISTANCE", systemImage: "wind", tag: "Applies now") {
            assistToggles
        }
    }

    @ViewBuilder
    private var assistToggles: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Auto Vacuum", isOn: Binding(
                get: { model.autoVacuumEnabled },
                set: { model.setAutoVacuum($0) }
            ))
            .help("Ties the vacuum to the spindle: on while the spindle runs, off when it stops (M331/M332)")

            Toggle("Auto Blow", isOn: Binding(
                get: { model.autoBlowEnabled },
                set: { model.setAutoBlow($0) }
            ))
            .help("Blow chips away automatically (M331.1 / M332.1)")

            Toggle("Auto Bed Clean", isOn: Binding(
                get: { model.autoBedCleanEnabled },
                set: { model.setAutoBedClean($0) }
            ))
            .help("Clean the bed automatically (M331.2 / M332.2)")

            // TODO: double-check M331.4 / M332.4 on the machine (inferred, not
            // captured from MakerStudio; see `ControllerModel.setAntiStatic`).
            Toggle("Anti-Static", isOn: Binding(
                get: { model.antiStaticEnabled },
                set: { model.setAntiStatic($0) }
            ))
            .help("Anti-static mode (M331.4 / M332.4)")

            Toggle("Auto Time-Lapse", isOn: Binding(
                get: { model.timeLapseEnabled },
                set: { model.setTimeLapse($0) }
            ))
            .help("Record a time-lapse (M951 start / M952 stop)")
        }
    }

    // MARK: - Readiness

    private func icon(for state: CheckState) -> String {
        switch state {
            case .ok: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .blocked: return "xmark.octagon.fill"
        }
    }

    private func color(for state: CheckState) -> Color {
        switch state {
            case .ok: return .green
            case .warning: return .orange
            case .blocked: return .red
        }
    }

    // MARK: - Shared row/section helpers

    /// `tag` is a short timing note beside the title ("Runs at start" /
    /// "Applies now"), since the two kinds of option behave differently.
    private func section<Content: View>(_ title: String,
                                        systemImage: String,
                                        tag: String? = nil,
                                        status: CheckState? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                if let status {
                    Image(systemName: icon(for: status))
                        .font(.caption)
                        .foregroundStyle(color(for: status))
                }
                Spacer()
                if let tag {
                    Text(tag)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.stControlBackground)
            .cornerRadius(8)
        }
    }

    private func infoRow(_ label: String, _ value: String, emphasized: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(emphasized ? .callout.monospacedDigit().weight(.semibold) : .caption.monospacedDigit())
        }
    }

    /// Generic over `Double`/`Float`/`CGFloat` so it works whichever numeric
    /// type `StockSpec` and `StockMaterial.geometry`'s associated values
    /// happen to use, without a cast at every call site.
    private func format<T: BinaryFloatingPoint>(_ value: T) -> String {
        let value = Double(value)
        return value.truncatingRemainder(dividingBy: 1) == 0
            ? value.fixed(0)
            : value.fixed(2)
    }
}

/// Primary footer button that only fires after being held down for a moment.
/// Used for Start Job: a stray click or Return press shouldn't be enough to
/// start the machine. Releasing early cancels; VoiceOver users get a plain
/// activate action instead.
///
/// The button itself is the system's prominent one, so it has the shape and look of a native button
/// on every OS; only the press-and-hold and the progress fill drawn over it are custom.
@MainActor
private struct HoldToStartButton: View {

    let width: CGFloat
    let action: () -> Void
    private let duration = 0.8

    @Environment(\.isEnabled) private var isEnabled
    @State private var progress: CGFloat = 0
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        // Only draws: the hold below is what starts the job, never this button's own click
        Button {} label: {
            Label("Hold to Start", systemImage: "play.fill")
                .lineLimit(1)
                .frame(width: width)
        }
        .prominentButtonStyle()
        .controlSize(.large)
        .allowsHitTesting(false)
        .overlay {
            // The fill grows across the whole button, whatever padding the system style adds
            GeometryReader { proxy in
                Color.white.opacity(0.3)
                    .frame(width: proxy.size.width * progress, height: proxy.size.height)
            }
            .clipShape(NativeButtonShape())
            .allowsHitTesting(false)
        }
        .contentShape(NativeButtonShape())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in begin() }
                .onEnded { _ in cancel() }
        )
        .allowsHitTesting(isEnabled)
        .help("Press and hold to start. The machine will begin moving.")
        .accessibilityLabel("Start Job")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }

    private func begin() {
        guard isEnabled, holdTask == nil else {
            return
        }
        withAnimation(.linear(duration: duration)) {
            progress = 1
        }
        holdTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else {
                return
            }
            holdTask = nil
            progress = 0
            action()
        }
    }

    private func cancel() {
        holdTask?.cancel()
        holdTask = nil
        withAnimation(.easeOut(duration: 0.15)) {
            progress = 0
        }
    }
}
