//
//  ControllerBarOptions.swift
//  Stratum CNC
//
//  The Controller's section of the title bar (`WorkspaceBar`): the connected machine and the
//  connection state. A click opens a popover to pick another machine or reconnect.
//

import SwiftUI
import StratumLink

struct ControllerBarOptions: View {

    @ObservedObject var model: ControllerModel
    /// Observed directly: `connection` is a reference inside `ControllerModel`, which doesn't
    /// republish when the connection's own `isConnected` or `status` change.
    @ObservedObject var connection: SL.Connection

    @State private var isShowingMachines = false

    private var machineName: String {
        model.selectedMachine?.name ?? "No machine"
    }

    private var stateText: String {
        guard connection.isConnected else {
            return "Disconnected"
        }
        if let status = connection.status {
            return "Connected · \(status.state)"
        }
        return "Connected"
    }

    var body: some View {
        WorkspaceBarSection(isActive: isShowingMachines,
                            help: "Machine and connection",
                            action: {
                                isShowingMachines.toggle()
                            }) {
            HStack(spacing: 8) {
                MachineGlyph(isConnected: connection.isConnected)
                    .frame(width: 26, height: 24)

                Text(machineName)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                Spacer(minLength: 12)

                Text(stateText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .instantPopover(isPresented: $isShowingMachines) {
            ControllerMachinePopover(model: model,
                                     connection: connection) {
                isShowingMachines = false
            }
        }
    }
}

/// The Controller's two groups in the center of the title bar, each with its own native
/// background: play | stop, then the machine with its connection state.
struct ControllerBarItems: ToolbarContent {

    let model: ControllerModel
    let gCodeModel: GCodeStore

    /// The title bar has a single center slot: both groups share one item, side by side, and
    /// each draws its own background. On macOS 26 the item's shared glass is hidden so each
    /// group gets a glass capsule of its own.
    var body: some ToolbarContent {
//        if #available(macOS 26, iOS 26, *) {
//            centerItem
//                .sharedBackgroundVisibility(.hidden)
//        } else {
            centerItem
//        }
    }

    private var centerItem: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 10) {
                ControllerJobButtons(model: model,
                                     gCodeModel: gCodeModel,
                                     uploader: model.uploader,
                                     connection: model.connection,
                                     macros: model.macros)
                    .padding(.horizontal, 6)
                    .frame(height: 36)
                    .barGroupBackground()

                ControllerBarOptions(model: model,
                                     connection: model.connection)
                    .frame(width: 400, height: 36)
                    .barGroupBackground()
            }
        }
    }
}

private extension View {

    /// The native background of a title bar group: Liquid Glass on macOS 26, the drawn
    /// contour before it.
    @ViewBuilder
    func barGroupBackground() -> some View {
//        if #available(macOS 26, iOS 26, *) {
//            glassEffect(.regular, in: .capsule)
//        } else {
            barContour()
//        }
    }
}

/// Play | Stop, in the left of the title bar while the Controller is showing. The first button is
/// the one of the G-code panel's command bar: Play starts a job (it opens the review, or the
/// machine picker when nothing is connected), while a job runs it becomes Pause, and while it
/// is held or suspended it becomes Resume. Stop cancels an upload or aborts the running job.
struct ControllerJobButtons: View {

    @ObservedObject var model: ControllerModel
    @ObservedObject var gCodeModel: GCodeStore
    @ObservedObject var uploader: SL.Uploader
    @ObservedObject var connection: SL.Connection
    @ObservedObject var macros: MacroStore

    private var isPaused: Bool {
        connection.status?.isHeld == true || connection.status?.isSuspended == true
    }

    /// Pause is offered while the machine is moving; resume while it's held or suspended.
    private var canPauseOrResume: Bool {
        guard connection.isConnected, let status = connection.status else {
            return false
        }
        return status.isRunning || status.isHeld || status.isSuspended
    }

    /// Something to send and nothing already uploading. A missing connection is allowed: Play
    /// then opens the machine picker.
    private var canStartJob: Bool {
        guard !uploader.isActive else {
            return false
        }
        if model.gcodePanelMode == .macros {
            guard let macro = macros.selectedMacro, case .success = macros.generate(macro) else {
                return false
            }
            return true
        }
        return !gCodeModel.document.lines.isEmpty
    }

    private var canStop: Bool {
        uploader.isActive || (connection.isConnected && (connection.status?.isBusy == true || isPaused))
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: playPauseResume) {
                Image(systemName: playSymbol)
                    .font(.system(size: 17))
                    .foregroundStyle(canPlay ? playTint : Color.secondary.opacity(0.6))
                    .frame(width: 34, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canPlay)
            .help(playHelp)

            Divider()
                .padding(.vertical, 8)

            Button {
                model.stopJob()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(canStop ? Color.red : Color.secondary.opacity(0.6))
                    .frame(width: 34, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canStop)
            .help("Stop: cancels an upload, or aborts the running job with a soft reset (not resumable)")
        }
        .fixedSize()
    }

    private var canPlay: Bool {
        canPauseOrResume || canStartJob
    }

    private var playSymbol: String {
        if isPaused {
            return "play.fill"
        }
        return canPauseOrResume ? "pause.fill" : "play.fill"
    }

    private var playTint: Color {
        if isPaused {
            return .green
        }
        return canPauseOrResume ? .orange : .green
    }

    private var playHelp: String {
        if isPaused {
            return "Resume the job"
        }
        if canPauseOrResume {
            return "Pause the job — feed hold (!)"
        }
        return connection.isConnected
            ? "Review and upload the loaded program to the machine's SD card"
            : "Connect a machine, then review and upload the loaded program"
    }

    private func playPauseResume() {
        if isPaused {
            model.resumeJob()
        } else if canPauseOrResume {
            model.pauseJob()
        } else if connection.isConnected {
            model.showRunReview()
        } else {
            model.isShowingMachinePicker = true
        }
    }
}

/// A tiny side view of the Makera Z1, in its own colors: the dark smoked-glass window with the
/// black spindle and rotary chuck behind it, the light gray side panel cut by a black diagonal,
/// the black base and feet, and "MAKERA Z1" along the diagonal. The glyph is dimmed while the
/// machine is not connected.
struct MachineGlyph: View {

    let isConnected: Bool

    private let glass = Color(red: 0.42, green: 0.45, blue: 0.58)
    private let panel = Color(red: 0.78, green: 0.78, blue: 0.79)
    private let black = Color(red: 0.08, green: 0.08, blue: 0.1)

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height

            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: w * x, y: h * y)
            }
            func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
                CGRect(x: w * x, y: h * y, width: w * width, height: h * height)
            }

            // The silhouette: leaning front, rounded top corners, upright back
            var body = Path()
            body.move(to: point(0.24, 0))
            body.addLine(to: point(0.88, 0))
            body.addQuadCurve(to: point(1, 0.14), control: point(1, 0))
            body.addLine(to: point(1, 0.92))
            body.addLine(to: point(0.07, 0.92))
            body.addQuadCurve(to: point(0.02, 0.8), control: point(0.0, 0.92))
            body.addLine(to: point(0.14, 0.1))
            body.addQuadCurve(to: point(0.24, 0), control: point(0.16, 0))
            body.closeSubpath()

            // Feet
            context.fill(Path(rect(0.1, 0.9, 0.09, 0.1)), with: .color(black))
            context.fill(Path(rect(0.82, 0.9, 0.09, 0.1)), with: .color(black))

            var inside = context
            inside.clip(to: body)

            // Smoked glass, and what is behind it
            inside.fill(Path(rect(0, 0, 1, 1)), with: .color(glass))
            inside.fill(Path(rect(0.42, 0.2, 0.16, 0.38)), with: .color(black))
            inside.fill(Path(rect(0.15, 0.58, 0.18, 0.1)), with: .color(black))
            inside.stroke(Path { path in
                path.move(to: point(0.4, 0.2))
                path.addLine(to: point(0.4, 0.1))
            }, with: .color(black), lineWidth: 1)
            inside.fill(Path(ellipseIn: rect(0.37, 0.05, 0.07, 0.07)), with: .color(black))

            // Black base along the bottom of the window
            inside.fill(Path(rect(0, 0.72, 1, 0.2)), with: .color(black))

            // The light side panel, cut diagonally, and the black edge along the cut
            var side = Path()
            side.move(to: point(0.8, -0.05))
            side.addLine(to: point(1.05, -0.05))
            side.addLine(to: point(1.05, 1.05))
            side.addLine(to: point(0.1, 1.05))
            side.closeSubpath()
            inside.fill(side, with: .color(panel))
            inside.stroke(Path { path in
                path.move(to: point(0.8, -0.05))
                path.addLine(to: point(0.1, 1.05))
            }, with: .color(black), lineWidth: 1.4)

            // "MAKERA Z1" along the cut, on the side panel
            let angle = Angle(radians: -atan2(h * 1.1, w * 0.7))
            var label = inside
            label.translateBy(x: w * 0.56, y: h * 0.6)
            label.rotate(by: angle)
            label.draw(Text("MAKERA Z1")
                        .font(.system(size: 3.6, weight: .heavy))
                        .foregroundColor(.white),
                       at: .zero)

            context.stroke(body, with: .color(Color.black.opacity(0.35)), lineWidth: 0.5)
        }
        // Not connected: the machine is shown dimmed
        .opacity(isConnected ? 1 : 0.45)
        .accessibilityHidden(true)
    }
}

/// The popover's content: the machines found on the network, and the connection's state under them.
struct ControllerMachinePopover: View {

    @ObservedObject var model: ControllerModel
    @ObservedObject var connection: SL.Connection
    let onDone: () -> Void

    @State private var hovered: SL.MakeraMachine?

    private let width: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Machines")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)

            if model.discovery.machines.isEmpty {
                emptyState
            } else {
                ForEach(model.discovery.machines) { machine in
                    row(for: machine)
                }
            }

            Divider()
                .padding(.vertical, 4)

            footer
        }
        .padding(10)
        .frame(width: width)
    }

    private var emptyState: some View {
        VStack(spacing: 4) {
            Text(model.discovery.isScanning ? "Scanning for machines…" : "No machines found")
                .font(.system(size: 12, weight: .medium))
            Text(model.discovery.lastError ?? "Make sure your Mac and the machine are on the same network.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private func row(for machine: SL.MakeraMachine) -> some View {
        let isSelected = machine == model.selectedMachine

        return Button {
            model.selectedMachine = machine
            onDone()
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(machine.busy ? Color.orange : Color.green)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2) {
                    Text(machine.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)

                    if machine.isMock {
                        Text("Simulated — no hardware required")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(machine.ip):\(machine.port)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 0)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                } else if machine.isMock {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Text(machine.busy ? "Busy" : "Idle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowBackground(isSelected: isSelected, isHovered: hovered == machine))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovered = inside ? machine : (hovered == machine ? nil : hovered)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(connection.isConnected ? Color.green : Color.red)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(connection.isConnected ? "Connected" : "Disconnected")
                    .font(.system(size: 12))

                if let proto = connection.wireProtocol {
                    Text(proto.rawValue)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            Button("Reconnect") {
                if let machine = model.selectedMachine {
                    connection.connect(to: machine)
                }
                onDone()
            }
            .disabled(model.selectedMachine == nil)
        }
        .padding(.horizontal, 8)
    }

    private func rowBackground(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected {
            return Color.accentColor.opacity(0.15)
        }
        return isHovered ? Color.primary.opacity(0.06) : Color.clear
    }
}
