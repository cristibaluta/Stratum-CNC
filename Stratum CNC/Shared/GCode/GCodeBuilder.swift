//
//  ToolpathGCodeBuilder.swift
//  Stratum CNC
//
//  Turns the toolpaths the user generated in CAM into a G-code program. StratumCAM only makes
//  the toolpaths (waypoints + settings); everything G-code is written here:
//    - the motion of each toolpath (`GCodeBuilder+Motion.swift`),
//    - the tool changes, spindle, air and clearance moves between and around them,
//    - the `;@MKR|…` header at the top (`MakeraGCodeHeaderWriter`) and the footer at the end.
//
//  Two steps, so the slow part can run off the main thread:
//    1. `plan(toolpaths:generations:)` — cheap. Decides which toolpaths are ready to be
//       posted and which are not (and why). Reads CAM state, so call it on the main actor.
//    2. `generate(_:)` — writes the program. Touches no shared state; safe on any thread.
//
//  Program layout (what Makera Studio writes):
//
//      ;@MKR|BEGIN … ;@MKR|END
//      G90 G21
//      ;@MKR|TOOLPATH_START|toolpath_number=1
//      ; T1-3.175*2*8mm Flat End(Metal)
//      T1 M6
//      M7
//      G0 X.. Y..            (first XY, spindle still off)
//      S12000 M3
//      G0 Z15
//      G0 Z3
//      …motion…
//      G0 Z15
//      M9
//      …next toolpath: a tool change only if the tool differs, a spindle start only if the speed does…
//      M5
//      G28
//      M2
//

import Foundation
import StratumCAM

enum GCodeBuilder {

    /// One toolpath, ready to go through the G-code engine. It keeps the settings the toolpath
    /// was generated with (feed, plunge, spindle speed, safe heights…) because those differ
    /// from one toolpath to the next, and the engine takes a single `MachineSettings` per call.
    ///
    /// `@unchecked Sendable`: same reasoning as `ComputedGeneration` in CAMModel. The engine
    /// output is never mutated after it's generated.
    struct Section: @unchecked Sendable {
        let name: String
        let tool: Tool
        let outputs: [SC.OutputToolpath]
        let settings: SC.MachineSettings
    }

    /// A toolpath left out of the program, and what the user has to do about it.
    struct Skipped {
        let name: String
        let reason: String
    }

    struct Plan {
        /// In the same order as the toolpath list in CAM.
        var sections: [Section] = []
        var skipped: [Skipped] = []
        /// How many toolpaths the project has, whether they made it into `sections` or not.
        var totalCount = 0

        /// Why nothing can be generated. Only meaningful when `sections` is empty.
        var nothingToGenerateMessage: String {
            if totalCount == 0 {
                return "This project has no toolpaths yet. In CAM, add a toolpath, select its shapes and press Generate."
            }
            return "None of the toolpaths is ready to become G-code:\n\n" + Self.bulletList(skipped)
        }

        /// Shown after a successful run that still had to leave some toolpaths out.
        var partialMessage: String {
            "G-code was generated from \(sections.count) of \(totalCount) toolpaths. Not included:\n\n"
                + Self.bulletList(skipped)
        }

        private static func bulletList(_ skipped: [Skipped]) -> String {
            skipped.map { "• \($0.name): \($0.reason)" }.joined(separator: "\n")
        }
    }

    // MARK: Step 1 — what can be posted

    /// Only a toolpath whose last "Generate" succeeded *and* still matches its current settings
    /// and shapes goes into the program. That is exactly what the preview in CAM shows, so the
    /// G-code can never disagree with what the user looked at. Anything else is reported, not
    /// silently dropped — a missing toolpath in a CNC job should never be a surprise.
    ///
    /// A program is one setup: the stock has to be turned between setups, so a program that
    /// carried on from one into the next would cut in the wrong frame. Pass the `setup` to post.
    /// Without one, a project with several setups is refused (every toolpath is reported), never
    /// merged; a project with a single setup posts as before.
    static func plan(toolpaths allToolpaths: [ToolpathData],
                     generations: [UUID: ToolpathGeneration],
                     setup: Setup? = nil) -> Plan {

        if setup == nil, Set(allToolpaths.compactMap(\.setupID)).count > 1 {
            var refused = Plan(totalCount: allToolpaths.count)
            refused.skipped = allToolpaths.map {
                Skipped(name: $0.name, reason: "the project has several setups. Generate the G-code one setup at a time.")
            }
            return refused
        }
        let toolpaths = setup.map { setup in allToolpaths.filter { $0.setupID == setup.id } } ?? allToolpaths

        var plan = Plan(totalCount: toolpaths.count)

        for toolpath in toolpaths {
            guard toolpath.hasGeometry else {
                plan.skipped.append(Skipped(name: toolpath.name, reason: "no shapes selected."))
                continue
            }
            guard let generation = generations[toolpath.id] else {
                plan.skipped.append(Skipped(name: toolpath.name, reason: "not generated yet. Press Generate in CAM."))
                continue
            }
            switch generation.outcome {
            case .failure:
                let detail = generation.errorMessage ?? "unknown error."
                plan.skipped.append(Skipped(name: toolpath.name, reason: "generation failed. \(detail)"))

            case .success(let outputs):
                guard generation.isCurrent(for: toolpath) else {
                    plan.skipped.append(Skipped(name: toolpath.name,
                                                reason: "changed since it was generated. Press Generate in CAM again."))
                    continue
                }
                guard generation.passCount > 0 else {
                    plan.skipped.append(Skipped(name: toolpath.name, reason: "it has no cutting passes."))
                    continue
                }
                plan.sections.append(Section(name: toolpath.name,
                                             tool: toolpath.tool,
                                             outputs: outputs,
                                             settings: ToolpathGenerator.makeSettings(from: generation.source)))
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
    /// - Parameter framing: clearance / approach heights, air assist, spindle warm-up.
    /// - Returns: `""` when no section has any motion.
    static func generate(_ sections: [Section],
                         stock: StockMaterial? = nil,
                         setup: Setup? = nil,
                         toolSlots: [UUID: Int] = [:],
                         framing: ProgramFraming = ProgramFraming()) -> String {

        /// A section with its motion written, ready to be placed in the program.
        struct Piece {
            let section: Section
            let motion: String
            /// The first XY the motion goes to, when it starts with a rapid.
            let startPoint: String?
            /// Each output carries its own settings; the spindle starts once per section, at the
            /// first one's speed.
            let spindleSpeed: Double
        }

        let pieces = sections.compactMap { section -> Piece? in
            let text = motion(for: section.outputs)
            guard !text.isEmpty else {
                return nil
            }
            return Piece(section: section,
                         motion: text,
                         startPoint: startPoint(of: section.outputs),
                         spindleSpeed: section.outputs.first?.settings.cutting.spindleSpeed
                                       ?? section.settings.cutting.spindleSpeed)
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
            toolpaths: pieces.map { (name: $0.section.name, toolNumber: toolNumbers[$0.section.tool.id] ?? 0) },
            estimatedSeconds: pieces.reduce(0.0) { $0 + GCodeTimeEstimator.estimateSeconds(of: $1.motion) })

        lines.append("G90 G21")
        if let setup {
            lines.append("; Setup: \(MakeraGCodeHeaderWriter.clean(setup.name)) (\(setup.orientationTitle), stock turned \(setup.angle.roundedInt) deg about \(setup.axis.title))")
        }
        for warning in slotWarnings {
            lines.append("; WARNING: \(warning)")
        }

        // Body. What is in the spindle and how fast it turns, so that a toolpath only changes what
        // is different from the one before it (Makera does the same).
        var currentTool: Int?
        var currentSpeed: Double?

        for (index, piece) in pieces.enumerated() {
            let toolNumber = toolNumbers[piece.section.tool.id] ?? 0

            lines.append(";@MKR|TOOLPATH_START|toolpath_number=\(index + 1)")

            if currentTool != toolNumber {
                if currentTool != nil {
                    lines.append("M5") // the previous toolpath left the spindle running
                }
                lines.append("; T\(toolNumber)-\(MakeraGCodeHeaderWriter.clean(piece.section.tool.name))")
                lines.append("T\(toolNumber) M6")
                currentSpeed = nil
            }

            if framing.airAssist {
                lines.append("M7")
            }
            // Over the first cutting point with the spindle still off, then up to clearance
            // and down to the approach height.
            if let startPoint = piece.startPoint {
                lines.append("G0 \(startPoint)")
            }
            if currentSpeed != piece.spindleSpeed {
                lines.append("S\(MakeraGCodeHeaderWriter.format(piece.spindleSpeed)) M3")
                if framing.spindleWarmUpSeconds > 0 {
                    lines.append("G4 P\(MakeraGCodeHeaderWriter.format(framing.spindleWarmUpSeconds))")
                }
                currentSpeed = piece.spindleSpeed
            }
            lines.append("G0 Z\(MakeraGCodeHeaderWriter.format(framing.clearanceZ))")
            lines.append("G0 Z\(MakeraGCodeHeaderWriter.format(framing.approachZ))")

            lines.append(piece.motion)

            lines.append("G0 Z\(MakeraGCodeHeaderWriter.format(framing.clearanceZ))")
            if framing.airAssist {
                lines.append("M9")
            }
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
