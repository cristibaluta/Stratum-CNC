//
//  GCodeViewer.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 26.08.2026.
//

import SwiftUI
#if os(macOS)
import AppKit
#endif
import StratumLink

struct GCodeViewer: View {

    @ObservedObject var model: GCodeStore
    @ObservedObject var uploader: SL.Uploader
    @ObservedObject var connection: SL.Connection
    @ObservedObject var macros: MacroStore

    var mode: GCodePanelMode = .gcode

    var highlightedLine: Int? = nil
    var onLineSelected: ((Int) -> Void)? = nil
    var onPlay: (() -> Void)? = nil
    /// Saves the displayed program to a file the person chooses.
    var onExport: (() -> Void)? = nil
    /// Copies the displayed program to the clipboard.
    var onCopy: (() -> Void)? = nil
    var onPause: (() -> Void)? = nil
    var onSuspend: (() -> Void)? = nil
    var onResume: (() -> Void)? = nil
    var onResumeFromLine: ((Int) -> Void)? = nil
    var canResumeFromLine: Bool = false
    var onStop: (() -> Void)? = nil

    /// Height of the toolpaths / macros list above the divider; the table takes the rest.
    @ObservedObject private var preferences = ControllerPreferences.shared
    private var listHeight: Double {
        get {
            preferences.gcodeListHeight
        }
        nonmutating set {
            preferences.gcodeListHeight = newValue
        }
    }
    @State private var listHeightAtDragStart: Double?
    @State private var isHoveringDivider = false

    /// Same as the default of `ControllerKey.gcodeListHeight`.
    private static let defaultListHeight = 200.0
    private static let listHeightRange = 80.0...600.0

    @State private var toolpaths: [GCodeToolpath] = []

    var body: some View {
        VStack(spacing: 4) {
            switch mode {
                case .gcode:
                    toolpathsView
                        .frame(height: listHeight)
                case .macros:
                    MacrosListView(store: macros)
                        .frame(height: listHeight)
            }

            // Separates the two scrollable sections and resizes them.
            resizeHandle

            if mode == .macros, let macro = macros.selectedMacro {
                MacroDetailView(store: macros, macro: macro)
                Divider()
                    .frame(height: 1)
            }

            switch mode {
                case .gcode:
                    GCodeTableView(document: model.document,
                                   highlightedLine: machineLine ?? highlightedLine,
                                   requestedLine: model.requestedLine, onLineSelected: onLineSelected)
                case .macros:
                    // Same table, showing the selected macro's generated G-code.
                    GCodeTableView(document: macros.document,
                                   highlightedLine: macros.scrubLine,
                                   requestedLine: macros.scrubLine, onLineSelected: onLineSelected)
            }
            jobProgress

            Divider()

            commandBar
        }
        .onAppear {
            refreshToolpaths()
        }
        .onChange(of: model.document.lines.count) { _, newCount in
            if model.analyzedLineCount != newCount {
                model.analyzedLineCount = newCount
                model.selectedToolpathID = nil
            }
            refreshToolpaths()
        }
        .onChange(of: model.document.toolpathSegments.count) { _, _ in
            refreshToolpaths()
        }
        // A reload that keeps the same line and segment counts still produces new toolpaths
        .onChange(of: model.document.toolpaths) { _, _ in
            refreshToolpaths()
        }
    }

    // MARK: - Divider

    private var isDraggingDivider: Bool {
        listHeightAtDragStart != nil
    }

    /// A hairline with three dots in its middle. Dragging it up or down gives the list more or
    /// less room; double-click resets the height.
    private var resizeHandle: some View {
        let isActive = isHoveringDivider || isDraggingDivider
        return ZStack {
            Divider()
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .frame(width: 3.5, height: 3.5)
                }
            }
            .foregroundStyle(isActive ? Color.accentColor : Color.secondary.opacity(0.55))
            .padding(.horizontal, 6)
            .background(.background)
        }
        .frame(height: 14)
        .contentShape(Rectangle())
        .onHover { inside in
            isHoveringDivider = inside
            #if os(macOS)
            if inside {
                NSCursor.resizeUpDown.push()
            } else {
                NSCursor.pop()
            }
            #endif
        }
        .gesture(
            // Global coordinates: the handle moves while dragging, so local ones would feed back.
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = listHeightAtDragStart ?? listHeight
                    listHeightAtDragStart = start
                    listHeight = min(max(start + value.translation.height,
                                         Self.listHeightRange.lowerBound),
                                     Self.listHeightRange.upperBound)
                }
                .onEnded { _ in
                    listHeightAtDragStart = nil
                }
        )
        .onTapGesture(count: 2) {
            listHeight = Self.defaultListHeight
        }
        .help("Drag to resize. Double-click to reset.")
    }

    /// The document already analyzed the program when it loaded (in the background); reading
    /// the whole program again here, on the main thread, is what froze the app.
    private func refreshToolpaths() {
        toolpaths = model.document.toolpaths
    }

    // MARK: - Toolpaths

    private var toolpathsView: some View {
        VStack(alignment: .leading, spacing: 0) {
            if toolpaths.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("No operations or passes detected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                List(selection: $model.selectedToolpathID) {
                    ForEach(GCodeOperation.group(toolpaths)) { operation in
                        Section {
                            ForEach(operation.passes) { toolpath in
                                ToolpathRow(toolpath: toolpath)
                                    .tag(toolpath.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        model.selectedToolpathID = toolpath.id
                                        model.requestedLine = toolpath.startLine
                                    }
                            }
                        } header: {
                            OperationHeader(operation: operation)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    model.requestedLine = operation.startLine
                                }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .onChange(of: model.selectedToolpathID) { _, newID in
                    guard let newID, let toolpath = toolpaths.first(where: { $0.id == newID }) else {
                        return
                    }
                    model.requestedLine = toolpath.startLine
                }
            }
        }
    }

    private var machineLine: Int? {
        guard let job = connection.status?.activeJob,
              job.currentLine > 0,
              job.currentLine <= model.document.lines.count
        else {
            return nil
        }
        return job.currentLine
    }

    /// The running job's progress bar lives under the canvas, in place of the
    /// scrub slider (`ScrubberOrJobProgress`); this only keeps the summary of
    /// the previous job.
    @ViewBuilder
    private var jobProgress: some View {
        let estimate = model.document.estimatedSeconds
        let last = connection.status?.activeJob == nil ? connection.status?.lastJob : nil

        if estimate > 0 || last != nil {
            HStack {
                if estimate > 0 {
                    Text(verbatim: "Est. time \(GCodeTimeEstimator.format(estimate))")
                        .help("Rough estimate from the moves and their feed rates. Acceleration and tool changes aren't included, so the real time is a little longer.")
                }
                Spacer()
                if let last {
                    Text(verbatim: "Last job: line \(last.currentLine) · \(last.percent)% · \(last.elapsedText)")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 4)
        }
    }

    /// A job can be started when there's something to send and nothing
    /// already uploading. Deliberately doesn't require a live connection:
    /// `onPlay` now opens `MachineConnectSheet` when disconnected (see
    /// `ControllerView`), so tapping Play with nothing connected is a
    /// prompt to connect, not a dead click — gating the button itself on
    /// `connection.isConnected` would disable it right when it's needed to
    /// start that flow.
    private var canStartJob: Bool {
        guard !uploader.isActive else {
            return false
        }
        // On the Macros tab the button reviews the selected macro, which needs valid parameters
        if mode == .macros {
            guard let macro = macros.selectedMacro, case .success = macros.generate(macro) else {
                return false
            }
            return true
        }
        return !model.document.lines.isEmpty
    }

    /// Exporting needs a program on screen, and a finished load: while a file is still
    /// parsing, `lines` is the previous program or nothing.
    private var canExport: Bool {
        (onExport != nil || onCopy != nil) && !model.document.isLoading && !model.document.lines.isEmpty
    }

    /// Feed-held, per the machine's own status report — so this is also
    /// true for a hold that was started from the machine's controls.
    private var isHeld: Bool {
        connection.status?.isHeld == true
    }

    /// Pause is offered while the machine is moving; resume while it's held.
    private var canPauseOrResume: Bool {
        guard connection.isConnected, let status = connection.status else {
            return false
        }
        return status.isRunning || status.isHeld || status.isSuspended
    }

    private var isSuspended: Bool {
        connection.status?.isSuspended == true
    }

    /// Held or suspended: either way the job is waiting for a resume.
    private var isPaused: Bool {
        isHeld || isSuspended
    }

    /// A job is in flight from the first upload byte until it finishes or is
    /// stopped, including while held or suspended. Pause/stop only exist
    /// then; otherwise the bar shows just "Send to Machine".
    private var isJobActive: Bool {
        uploader.isActive || connection.status?.isBusy == true || isPaused
    }

    /// Suspend needs a job that is actually playing and moving, mirroring
    /// `ControllerModel.suspendJob`'s own guard.
    private var canSuspend: Bool {
        guard connection.isConnected, let status = connection.status else {
            return false
        }
        return status.isRunning && status.activeJob != nil
    }

    /// Stop covers both an upload in flight and a job running on the
    /// machine, so it's enabled for either.
    private var canStop: Bool {
        uploader.isActive || (connection.isConnected && (connection.status?.isBusy == true || isPaused))
    }

    private var resumeLineTarget: Int? {
        model.requestedLine ?? highlightedLine
    }

    /// The line to resume from: what the person picked (or where the job is),
    /// moved back to the start of the pass it falls in.
    private var resumePoint: ResumePoint? {
        guard let target = resumeLineTarget else {
            return nil
        }
        return model.document.resumeResolver?.resolve(requestedLine: target)
            ?? ResumePoint(requestedLine: target, line: target, reason: .none)
    }

    private var progressText: String? {
        if connection.status?.isSuspended == true {
            return "Suspended"
        }
        if isHeld {
            return "Paused"
        }
        switch uploader.state {
        case let .transferring(sent, total):
            guard total > 0 else {
                return "…"
            }
            let percent = Int((Double(sent) / Double(total)) * 100)
            return "\(percent)%"
        case .arming, .verifying:
            return "…"
        case .completed:
            // Not shown: "Sent" next to the Review & Start button read as
            // part of its label. The sheet itself shows whether it's sent.
            return nil
        case .failed(let message):
            return "Failed: \(message)"
        case .idle, .cancelled:
            return nil
        }
    }

    private var commandBar: some View {
        HStack(spacing: 8) {
            if isJobActive {
                jobControls
                Spacer()
                progressLabel
                if canPauseOrResume {
                    pauseResumeButton
                }
                stopButton
            } else {
                Menu {
                    Button {
                        onExport?()
                    } label: {
                        Label("Save to File…", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        onCopy?()
                    } label: {
                        Label("Copy to Clipboard", systemImage: "doc.on.doc")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(!canExport)
                .help("Save the G-code shown here to a file, or copy it to the clipboard")
                Spacer()
                progressLabel

                // Filled native button with a larger label; while a job runs it
                // is replaced by Pause (orange) and Stop (red) in the same style.
                Button {
                    onPlay?()
                } label: {
                    Label("Review & Start...", systemImage: "play.fill")
                        .font(.body.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.green)
                .disabled(!canStartJob)
                .help(mode == .macros
                      ? (connection.isConnected
                         ? "Review the macro and run it at the current tool position"
                         : "Connect a machine, then review the macro")
                      : (connection.isConnected
                         ? "Review and upload the loaded program to the machine's SD card"
                         : "Connect a machine, then review and upload the loaded program"))
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 22)
    }

    @ViewBuilder
    private var progressLabel: some View {
        if let progressText {
            Text(progressText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var stopButton: some View {
        Button {
            onStop?()
        } label: {
            Label("Stop", systemImage: "stop.fill")
                .font(.body.weight(.medium))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(.red)
        .disabled(!canStop)
        .help("Stop: cancels an upload, or aborts the running job with a soft reset (not resumable)")
    }

    /// Pause (orange) while running, Resume (green) while held or suspended.
    /// Machine-side, so not offered while a file is still uploading.
    private var pauseResumeButton: some View {
        Button {
            if isPaused {
                onResume?()
            } else {
                onPause?()
            }
        } label: {
            Label(isPaused ? "Resume" : "Pause",
                  systemImage: isPaused ? "play.fill" : "pause.fill")
                .font(.body.weight(.medium))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(isPaused ? .green : .orange)
        .help(isPaused ? "Resume the job" : "Pause the job — feed hold (!)")
    }

    @ViewBuilder
    private var jobControls: some View {
        if isPaused, canResumeFromLine, let point = resumePoint {
            Button {
                onResumeFromLine?(point.line)
            } label: {
                Text("Resume from Line \(point.line)")
            }
            .buttonStyle(QuietButtonStyle(tint: .accentColor))
            .help("\(point.explanation) Seeks there (console \"goto \(point.line)\"), then resumes — instead of continuing from where it paused. Lift Z first.")
        }

        // Suspend sits with the secondary controls; Pause/Resume and Stop are
        // the large buttons on the right (see `commandBar`).
        if canPauseOrResume {
            if canSuspend {
                Button {
                    onSuspend?()
                } label: {
                    Image(systemName: "moon.zzz.fill")
                }
                .buttonStyle(QuietButtonStyle(tint: .secondary))
                .help("Suspend the job to continue later: stops the spindle and saves the position (console suspend). Resume brings it back.")
            }
        }
    }
}

private struct OperationHeader: View {
    let operation: GCodeOperation

    var body: some View {
        HStack(spacing: 5) {
            Text("Operation \(operation.index)")
                .font(.caption.weight(.semibold))
            if let tool = operation.toolNumber {
                Text("T\(tool)")
                    .font(.caption2.monospaced())
            }
            Spacer(minLength: 0)
            Text(operation.passes.count == 1 ? "1 pass" : "\(operation.passes.count) passes")
                .font(.caption2)
        }
        .foregroundStyle(.secondary)
        .help("Jump to lines \(operation.startLine)–\(operation.endLine)")
    }
}

private struct ToolpathRow: View {
    let toolpath: GCodeToolpath

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .frame(width: 18)
                .foregroundStyle(iconColor)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(toolpath.operation)
                        .font(.subheadline)
                        .lineLimit(1)

                    if let tool = toolpath.toolNumber {
                        Text("T\(tool)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                Text("\(toolpath.lineRangeText) · \(toolpath.motionCount) moves")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .help("Jump to \(toolpath.lineRangeText)")
    }

    private var iconName: String {
        if toolpath.operation.hasPrefix("Drilling") {
            return "arrow.down.to.line"
        }
        if toolpath.operation == "Rapid" {
            return "arrow.triangle.turn.up.right.diamond"
        }
        return "scribble.variable"
    }

    private var iconColor: Color {
        if toolpath.operation.hasPrefix("Drilling") {
            return .orange
        }
        if toolpath.operation == "Rapid" {
            return .secondary
        }
        return .secondary
    }
}
