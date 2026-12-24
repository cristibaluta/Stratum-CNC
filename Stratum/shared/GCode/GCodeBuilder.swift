//
//  GCodeBuilder.swift
//  Stratum CNC
//
//  Turns the operations the user generated in CAM into a G-code program. StratumCAM only makes
//  the operations (waypoints + settings); everything G-code is written here:
//    - the motion of each operation (`GCodeBuilder+Motion.swift`),
//    - the tool changes, spindle, air and clearance moves between and around them,
//    - the `;@MKR|…` header at the top (`MakeraGCodeHeaderWriter`) and the footer at the end.
//
//  Every height and speed comes from the operation's own `SC.MachineSettings`: nothing about the
//  machine is hardcoded here. Between operations the tool retracts to `safeZ`; between the passes
//  of one operation it only lifts `retractZ` (decided when the operation is generated, see
//  `OperationGenerator.makeSettings`).
//
//  Two steps, so the slow part can run off the main thread:
//    1. `plan(operations:generations:)` — cheap. Decides which operations are ready to be
//       posted and which are not (and why). Reads CAM state, so call it on the main actor.
//    2. `generate(_:)` — writes the program. Touches no shared state; safe on any thread.
//
//  Program layout (what Makera Studio writes):
//
//      ;@MKR|BEGIN … ;@MKR|END
//      G90 G21
//
//      ;@MKR|TOOLPATH_START|toolpath_number=1
//      ; Operation 1: Contour
//      ; T1-3.175*2*8mm Flat End(Metal)
//      T1 M6
//      M7
//      G0 X.. Y..            (first XY, spindle still off)
//      S12000 M3
//      G0 Z<safeZ>
//      …motion…
//      G0 Z<safeZ>
//      M9
//      …next operation: a tool change only if the tool differs, a spindle start only if the speed does…
//      M5
//      G28
//      M2
//

import Foundation
import StratumCAM

enum GCodeBuilder {

    /// One operation, ready to go through the G-code engine. It keeps the settings the operation
    /// was generated with (feed, plunge, spindle speed, safe heights…) because those differ
    /// from one operation to the next, and the engine takes a single `MachineSettings` per call.
    ///
    /// `@unchecked Sendable`: same reasoning as `ComputedGeneration` in CAMModel. The engine
    /// output is never mutated after it's generated.
    struct Section: @unchecked Sendable {
        let name: String
        let tool: Tool
        let outputs: [SC.OutputToolpath]
        let settings: SC.MachineSettings
    }

    /// An operation left out of the program, and what the user has to do about it.
    struct Skipped {
        let name: String
        let reason: String
    }

    struct Plan {
        /// In the same order as the operation list in CAM.
        var sections: [Section] = []
        var skipped: [Skipped] = []
        /// How many operations the project has, whether they made it into `sections` or not.
        var totalCount = 0

        /// Why nothing can be generated. Only meaningful when `sections` is empty.
        var nothingToGenerateMessage: String {
            if totalCount == 0 {
                return "This project has no operations yet. In CAM, add an operation, select its shapes and press Generate."
            }
            return "None of the operations is ready to become G-code:\n\n" + Self.bulletList(skipped)
        }

        /// Shown after a successful run that still had to leave some operations out.
        var partialMessage: String {
            "G-code was generated from \(sections.count) of \(totalCount) operations. Not included:\n\n"
                + Self.bulletList(skipped)
        }

        private static func bulletList(_ skipped: [Skipped]) -> String {
            skipped.map { "• \($0.name): \($0.reason)" }.joined(separator: "\n")
        }
    }

    // MARK: Step 1 — what can be posted

    /// Only an operation whose last "Generate" succeeded *and* still matches its current settings
    /// and shapes goes into the program. That is exactly what the preview in CAM shows, so the
    /// G-code can never disagree with what the user looked at. Anything else is reported, not
    /// silently dropped — a missing operation in a CNC job should never be a surprise.
    ///
    /// A program is one setup: the stock has to be turned between setups, so a program that
    /// carried on from one into the next would cut in the wrong frame. Pass the `setup` to post.
    /// Without one, a project with several setups is refused (every operation is reported), never
    /// merged; a project with a single setup posts as before.
    static func plan(operations allOperations: [OperationData],
                     generations: [UUID: OperationGeneration],
                     setup: Setup? = nil) -> Plan {

        if setup == nil, Set(allOperations.compactMap(\.setupID)).count > 1 {
            var refused = Plan(totalCount: allOperations.count)
            refused.skipped = allOperations.map {
                Skipped(name: $0.name, reason: "the project has several setups. Generate the G-code one setup at a time.")
            }
            return refused
        }
        let operations = setup.map { setup in allOperations.filter { $0.setupID == setup.id } } ?? allOperations

        var plan = Plan(totalCount: operations.count)

        for operation in operations {
            guard operation.hasGeometry else {
                plan.skipped.append(Skipped(name: operation.name, reason: "no shapes selected."))
                continue
            }
            guard let generation = generations[operation.id] else {
                plan.skipped.append(Skipped(name: operation.name, reason: "not generated yet. Press Generate in CAM."))
                continue
            }
            switch generation.outcome {
            case .failure:
                let detail = generation.errorMessage ?? "unknown error."
                plan.skipped.append(Skipped(name: operation.name, reason: "generation failed. \(detail)"))

            case .success(let outputs):
                guard generation.isCurrent(for: operation) else {
                    plan.skipped.append(Skipped(name: operation.name,
                                                reason: "changed since it was generated. Press Generate in CAM again."))
                    continue
                }
                guard generation.passCount > 0 else {
                    plan.skipped.append(Skipped(name: operation.name, reason: "it has no cutting passes."))
                    continue
                }
                plan.sections.append(Section(name: operation.name,
                                             tool: operation.tool,
                                             outputs: outputs,
                                             settings: OperationGenerator.makeSettings(from: generation.source)))
            }
        }
        return plan
    }

    // MARK: Step 2 — the program

    /// Writes the whole program: header, then every section with its tool change and spindle
    /// start, then the footer. A tool is only changed when it differs from the one before it, and
    /// the spindle is only (re)started when its speed differs, so nothing is written twice.
    ///
    /// - Parameter stock: the stock the setup is cut from (`CAMModel.stock(for:)`): it goes in the header.
    /// - Parameter toolSlots: the `T<n>` each tool has on the machine, by `Tool.id`. Tools that
    ///   aren't listed are numbered in order of first use, which only matches the machine by luck.
    /// - Returns: `""` when no section has any motion.
    static func generate(_ sections: [Section],
                         stock: StockMaterial? = nil,
                         setup: Setup? = nil,
                         toolSlots: [UUID: Int] = [:]) -> String {

        /// A section with its motion written, ready to be placed in the program.
        struct Piece {
            let section: Section
            let motion: String
            /// The first XY the motion goes to, when it starts with a rapid.
            let startPoint: String?
            /// Each output carries its own settings; the section's spindle speed and heights are
            /// the first one's (the spindle starts once per section).
            let settings: SC.MachineSettings

            var spindleSpeed: Double { settings.cutting.spindleSpeed }
            /// Retract height between operations: the operation's safe Z.
            var clearanceZ: Double { settings.safeZ }
        }

        let pieces = sections.compactMap { section -> Piece? in
            let text = motion(for: section.outputs)
            guard !text.isEmpty else {
                return nil
            }
            return Piece(section: section,
                         motion: text,
                         startPoint: startPoint(of: section.outputs),
                         settings: section.outputs.first?.settings ?? section.settings)
        }
        guard !pieces.isEmpty else {
            return ""
        }

        // Tools the program uses, in order of first use.
        var toolsInOrder: [Tool] = []
        var seenTools = Set<UUID>()
        for piece in pieces where seenTools.insert(piece.section.tool.id).inserted {
            toolsInOrder.append(piece.section.tool)
        }
        let (toolNumbers, slotWarnings) = assignToolNumbers(toolsInOrder, slots: toolSlots)

        // Header.
        var lines = MakeraGCodeHeaderWriter.header(
            job: MakeraGCodeHeaderWriter.JobInfo(stock: stock),
            tools: toolsInOrder.map { (tool: $0, number: toolNumbers[$0.id] ?? 0) },
            operations: pieces.map { (name: $0.section.name, toolNumber: toolNumbers[$0.section.tool.id] ?? 0) },
            estimatedSeconds: pieces.reduce(0.0) { $0 + GCodeTimeEstimator.estimateSeconds(of: $1.motion) })

        lines.append("G90 G21")
        if let setup {
            lines.append("; Setup: \(MakeraGCodeHeaderWriter.clean(setup.name)) (\(setup.orientationTitle), stock turned \(setup.angle.roundedInt) deg about \(setup.axis.title))")
        }
        for warning in slotWarnings {
            lines.append("; WARNING: \(warning)")
        }

        // Body. What is in the spindle and how fast it turns, so that an operation only changes what
        // is different from the one before it (Makera does the same).
        var currentTool: Int?
        var currentSpeed: Double?

        for (index, piece) in pieces.enumerated() {
            let toolNumber = toolNumbers[piece.section.tool.id] ?? 0

            lines.append("") // blank line between operations
            lines.append(";@MKR|TOOLPATH_START|toolpath_number=\(index + 1)")
            lines.append("; Operation \(index + 1): \(MakeraGCodeHeaderWriter.clean(piece.section.name))")

            if currentTool != toolNumber {
                if currentTool != nil {
                    lines.append("M5") // the previous operation left the spindle running
                }
                lines.append("; T\(toolNumber)-\(MakeraGCodeHeaderWriter.clean(piece.section.tool.name))")
                lines.append("T\(toolNumber) M6")
                currentSpeed = nil
            }

            lines.append("M7")
            // Over the first cutting point with the spindle still off, then up to safe Z; the
            // motion's own first move takes it down from there.
            if let startPoint = piece.startPoint {
                lines.append("G0 \(startPoint)")
            }
            if currentSpeed != piece.spindleSpeed {
                lines.append("S\(MakeraGCodeHeaderWriter.format(piece.spindleSpeed)) M3")
                currentSpeed = piece.spindleSpeed
            }
            lines.append("G0 Z\(MakeraGCodeHeaderWriter.format(piece.clearanceZ))")

            lines.append(piece.motion)

            lines.append("G0 Z\(MakeraGCodeHeaderWriter.format(piece.clearanceZ))")
            lines.append("M9")
            currentTool = toolNumber
        }

        // Footer: spindle off, park, stop.
        lines.append("M5")
        lines.append("G28")
        lines.append("M2")

        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Tool numbers

    /// A tool with a slot in `slots` gets it; the others get the lowest number nobody has claimed,
    /// in order of first use. Returns what to say about two tools claiming the same slot.
    private static func assignToolNumbers(_ tools: [Tool], slots: [UUID: Int]) -> (numbers: [UUID: Int], warnings: [String]) {

        var numbers: [UUID: Int] = [:]
        var owner: [Int: Tool] = [:]
        var warnings: [String] = []

        for tool in tools {
            guard let slot = slots[tool.id] else {
                continue
            }
            if let other = owner[slot] {
                warnings.append("tools \(MakeraGCodeHeaderWriter.clean(other.name)) and \(MakeraGCodeHeaderWriter.clean(tool.name)) both use T\(slot)")
            } else {
                owner[slot] = tool
            }
            numbers[tool.id] = slot
        }

        var next = 1
        for tool in tools where numbers[tool.id] == nil {
            while owner[next] != nil {
                next += 1
            }
            numbers[tool.id] = next
            owner[next] = tool
        }
        return (numbers, warnings)
    }
}
