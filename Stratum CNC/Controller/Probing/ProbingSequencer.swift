//
//  ProbingSequencer.swift
//  Stratum CNC
//
//  Runs a probing cycle (`ProbingStepPlan`s) on the machine, one step at a time.
//
//  Each step goes through `jobRunner`, which sends a line only after the
//  previous one was acknowledged. That matters for probing: the machine's `ok`
//  for a probe move comes after the probe stopped, so the next line starts
//  from the contact point (the same thing `autoZeroProbe` relies on).
//
//  The runner has one pair of finish/failure hooks and `JobCoordinator` owns
//  it, so this listens through `job.onMacroFinished` / `onMacroFailed`.
//
//  After a step that measures, the machine's position is read from the status
//  report once the machine is Idle. The probe stops on the contact, so that
//  position is the contact point. (If `StratumLink` exposes the probe's own
//  `[PRB:…]` report, reading that would replace `readPosition()`.)
//

import Foundation
import StratumLink

@MainActor
final class ProbingSequencer: ObservableObject {

    enum State: Equatable {
        case idle
        case running
        case finished
        case failed(String)
        case stopped
    }

    enum RowStatus: Equatable {
        case pending
        case running
        case done
        case failed
    }

    struct Row: Identifiable, Equatable {
        let id: Int
        let title: String
        /// What the step does and by how much.
        var detail: String?
        /// The G-code of the step. Before the run, a preview (a line that needs a position
        /// from an earlier step is a comment); once the step starts, the lines really sent.
        var lines: [String] = []
        /// What came back: the contact that was read, "ok", or why it failed.
        var response: String?
        var status: RowStatus = .pending
    }

    /// The rows of `plan` before anything ran, with a preview of each step's lines.
    static func previewRows(of plan: [ProbingStepPlan]) -> [Row] {
        plan.enumerated().map { index, step in
            Row(id: index, title: step.title, detail: step.detail, lines: step.lines(ProbingContacts()))
        }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var rows: [Row] = []
    /// Machine positions read so far, for the result step.
    @Published private(set) var contacts = ProbingContacts()
    /// True when the last run only logged its lines.
    @Published private(set) var wasDryRun = false
    /// The work origin (X, Y) on the machine just before the cycle began:
    /// machine position minus work position. Kept so Apply can be undone.
    /// A stale G92 shift would show up in it too.
    private(set) var originBeforeRun: SIMD2<Double>?

    private let model: ControllerModel
    private var task: Task<Void, Never>?
    private var pending: CheckedContinuation<Bool, Never>?

    init(model: ControllerModel) {
        self.model = model
    }

    var isRunning: Bool {
        state == .running
    }

    // MARK: Start / stop

    /// Why a run can't start right now, or nil.
    var startBlocker: String? {
        let connection = model.connection
        guard connection.isConnected else {
            return "Connect to a machine first."
        }
        guard let status = connection.status else {
            return "Waiting for the machine's status."
        }
        guard status.state.hasPrefix("Idle") else {
            return "The machine is \(status.state.lowercased()), not idle."
        }
        if model.jobRunner.isActive {
            return "Another sequence is running."
        }
        return nil
    }

    func start(plan: [ProbingStepPlan], dryRun: Bool) {
        guard !isRunning else {
            return
        }

        if !dryRun, let blocker = startBlocker {
            state = .failed(blocker)
            return
        }

        rows = Self.previewRows(of: plan)
        contacts = ProbingContacts()
        wasDryRun = dryRun
        originBeforeRun = nil
        if !dryRun, let status = model.connection.status {
            originBeforeRun = SIMD2(Double(status.machinePosition.x) - Double(status.workPosition.x),
                                    Double(status.machinePosition.y) - Double(status.workPosition.y))
        }
        state = .running

        task = Task { await run(plan: plan, dryRun: dryRun) }
    }

    /// Stops the machine and the sequence. Safe to call at any time.
    func stop() {
        guard isRunning else {
            return
        }
        task?.cancel()
        model.stopJob()
        resume(false)
        if let index = rows.firstIndex(where: { $0.status == .running }) {
            rows[index].status = .failed
        }
        state = .stopped
        model.connection.appendLog("3D probe: stopped.")
    }

    /// For when the dialog goes away mid-run.
    func stopIfRunning() {
        if isRunning {
            stop()
        }
    }

    func reset() {
        guard !isRunning else {
            return
        }
        rows = []
        contacts = ProbingContacts()
        state = .idle
    }

    // MARK: Running

    private func run(plan: [ProbingStepPlan], dryRun: Bool) async {
        let log = model.connection

        for (index, step) in plan.enumerated() {
            guard !Task.isCancelled, state == .running else {
                return
            }
            rows[index].status = .running

            let lines = step.lines(contacts)
            rows[index].lines = lines

            if dryRun {
                log.appendLog("3D probe (dry run): \(step.title)")
                lines.forEach { log.appendLog("    \($0)") }
                rows[index].response = "Dry run: not sent."
                rows[index].status = .done
                continue
            }

            // Comments only means there was nothing to send.
            let toSend = lines.filter { !$0.hasPrefix(";") }
            if !toSend.isEmpty {
                log.appendLog("3D probe: \(step.title)")
                guard await send(toSend) else {
                    rows[index].response = "Error from the machine."
                    await fail(index, step, "The machine reported an error during “\(step.title)”. If a probe move found nothing, the probe did not touch within the search distance. Unlock the machine, then check the probe and try again.")
                    return
                }
            }

            if let key = step.measure {
                guard let position = await readPosition() else {
                    rows[index].response = "Could not read the position."
                    await fail(index, step, "Could not read the machine's position after “\(step.title)”.")
                    return
                }
                contacts[key] = position
                rows[index].response = String(format: "Stopped at X %.3f  Y %.3f  Z %.3f (machine)", position.x, position.y, position.z)
                log.appendLog(String(format: "    %@: X %.3f  Y %.3f  Z %.3f (machine)", key, position.x, position.y, position.z))
            }

            if let message = step.check?(contacts) {
                rows[index].response = "Check failed."
                await fail(index, step, message)
                return
            }

            if rows[index].response == nil, !toSend.isEmpty {
                rows[index].response = "ok"
            }
            rows[index].status = .done
        }

        guard state == .running else {
            return
        }
        state = .finished
        log.appendLog("3D probe: finished.")
    }

    private func fail(_ index: Int, _ step: ProbingStepPlan, _ message: String) async {
        guard state == .running else {
            return
        }
        rows[index].status = .failed
        state = .failed(message)
        model.connection.appendLog("3D probe: \(message)")

        await recover(with: step.recovery)
    }

    /// Gets the probe away from the stock and leaves the machine in absolute mode.
    ///
    /// A probe move that touches nothing leaves the machine in Alarm, and an alarm
    /// refuses every move, so the raise would be ignored with the probe still down.
    /// When there is something to raise, unlock first and wait for the alarm to clear.
    /// (`stop()` never comes here: it sets `.stopped` first, and the person's Stop
    /// should leave the machine alone.)
    private func recover(with lines: [String]) async {
        let connection = model.connection
        guard connection.isConnected else {
            return
        }

        if !lines.isEmpty, await isInAlarm() {
            connection.appendLog("3D probe: unlocking the alarm to raise the probe.")
            model.sendRawCommand(model.unlockCommand)
            guard await waitForAlarmToClear() else {
                connection.appendLog("3D probe: the alarm did not clear. Unlock the machine and raise the probe by hand.")
                return
            }
        }

        for line in lines + ["G90"] {
            model.sendRawCommand(line)
        }
    }

    private func isInAlarm() async -> Bool {
        await machineState().hasPrefix("Alarm")
    }

    /// Polls the status for a few seconds until the machine leaves Alarm.
    private func waitForAlarmToClear() async -> Bool {
        for _ in 0..<8 {
            guard !(await machineState()).hasPrefix("Alarm") else {
                continue
            }
            return true
        }
        return false
    }

    /// The machine's state word ("Idle", "Alarm", …), after asking for a fresh status:
    /// a report sent before the last event would show the wrong state.
    private func machineState() async -> String {
        let connection = model.connection
        connection.requestStatus()
        try? await Task.sleep(nanoseconds: 600_000_000)
        return connection.status?.state ?? ""
    }

    // MARK: Talking to the machine

    /// Sends the lines through the job runner and waits until the last one
    /// was acknowledged. False if the runner failed.
    private func send(_ lines: [String]) async -> Bool {
        let job = model.job
        defer {
            job.onMacroFinished = nil
            job.onMacroFailed = nil
        }

        return await withCheckedContinuation { continuation in
            pending = continuation
            job.onMacroFinished = { [weak self] in self?.resume(true) }
            job.onMacroFailed = { [weak self] in self?.resume(false) }
            model.jobRunner.start(lines: lines)
        }
    }

    private func resume(_ result: Bool) {
        guard let continuation = pending else {
            return
        }
        pending = nil
        continuation.resume(returning: result)
    }

    /// The machine position in machine coordinates, once it reports Idle.
    /// Asks for a status and gives the answer time to arrive: a report that
    /// was sent before the last move would show the wrong place.
    private func readPosition() async -> SIMD3<Double>? {
        let connection = model.connection
        for _ in 0..<8 {
            guard connection.isConnected, !Task.isCancelled else {
                return nil
            }

            connection.requestStatus()
            try? await Task.sleep(nanoseconds: 600_000_000)

            guard let status = connection.status else {
                continue
            }
            if status.state.hasPrefix("Alarm") {
                return nil
            }
            if status.state.hasPrefix("Idle") {
                return SIMD3(Double(status.machinePosition.x),
                            Double(status.machinePosition.y),
                            Double(status.machinePosition.z))
            }
        }
        return nil
    }
}
