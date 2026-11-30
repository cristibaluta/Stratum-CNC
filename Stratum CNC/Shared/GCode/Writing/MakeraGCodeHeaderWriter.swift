//
//  MakeraGCodeHeaderWriter.swift
//  Stratum CNC
//
//  Writes the `;@MKR|…` block Makera Studio puts at the top of its programs, plus the
//  per-toolpath markers that go between the sections of the program body. It's the
//  counterpart of `MakeraHeaderParser`, which reads the same format back.
//
//      ;@MKR|BEGIN
//      ;@MKR|SCHEMA|v=1.0.0
//      ;@MKR|MACHINE|id=CA1|name=Carvera Air
//      ;@MKR|MATERIAL|id=|name=Aluminum
//      ;@MKR|STOCK|id=cuboid|length=100|width=100|height=6|diameter=0
//      ;@MKR|CAM|id=stratum-cnc|name=Stratum CNC|v=1.0
//      ;@MKR|TOOL|number=1|id=|name=3.175*2*8mm Flat End(Metal)|type=Flat End|…
//      ;@MKR|TIME|seconds=3120
//      ;@MKR|TOOLPATH|number=1|tool_number=1|name=Contour
//      ;@MKR|END
//      G90 G21
//      ;@MKR|TOOLPATH_START|toolpath_number=1
//      ; T1-3.175*2*8mm Flat End(Metal)
//      T1 M6
//      M7
//      G0 X.. Y..            (first XY, spindle still off — as Makera Studio does)
//      S12000 M3
//      G0 Z15
//      G0 Z3
//      …engine motion for toolpath 1…
//      G0 Z15
//      M9
//      …and at the very end: M05, G28, M02
//
//  The engine's own spindle / air / dwell / safe-Z lines are removed (see `EngineOutputSplitter`):
//  the program-level G-code is written here and only here.
//
//  Pure string building — no shared state, safe on any thread.
//

import Foundation

enum MakeraGCodeHeaderWriter {

    struct Machine: Sendable {
        var id: String
        var name: String

        static let z1 = Machine(id: "Z1", name: "Makera Z1")
    }

    /// What the header says about the job besides the toolpaths themselves.
    struct JobInfo: Sendable {
        var machine: Machine = .z1
        /// `nil` → no MATERIAL / STOCK lines.
        var stock: StockMaterial?
        /// The setup this program cuts, when the project has several: named in a comment so the
        /// operator knows how to put the stock down. `nil` → no such line.
        var setup: Setup?
        var camName = "Stratum CNC"
        var camVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        /// Clearance / approach heights and the spindle-speed fallback.
        var framing = ProgramFraming()
        /// The tool number (`T<n>`) each tool has on the machine, by `Tool.id`. A tool that isn't
        /// listed gets the lowest number nobody has claimed. Two tools must not share a number:
        /// if they do, the program says so in a comment near the top.
        var toolSlots: [UUID: Int] = [:]
    }

    /// One toolpath's slice of the program, already through the G-code engine.
    struct Section: Sendable {
        let name: String
        let tool: Tool
        let gcode: String
        /// The speed from the toolpath's settings. When `nil`, it is read from the `M03 S…` line the
        /// engine still writes; when that is gone too, `ProgramFraming.fallbackSpindleSpeed` is used.
        var spindleSpeed: Double? = nil
    }

    // MARK: Program

    /// Header + every section, with the markers between them.
    static func program(sections: [Section], job: JobInfo) -> String {

        // Tools the program uses, in order of first use.
        var toolsInOrder: [Tool] = []
        var seenTools = Set<UUID>()
        for section in sections where seenTools.insert(section.tool.id).inserted {
            toolsInOrder.append(section.tool)
        }
        let (toolNumbers, slotWarnings) = assignToolNumbers(toolsInOrder, slots: job.toolSlots)

        // Engine text taken apart once: the motion goes into the program, the rest is only read.
        let parts = sections.map { EngineOutputSplitter.split($0.gcode) }

        var lines: [String] = []
        lines.append(";@MKR|BEGIN")
        lines.append(";@MKR|SCHEMA|v=1.0.0")
        lines.append(record("MACHINE", [("id", job.machine.id), ("name", job.machine.name)]))

        if let stock = job.stock {
            lines.append(record("MATERIAL", [("id", ""), ("name", materialName(stock.material))]))
            if let stockRecord = stockRecord(stock.geometry) {
                lines.append(stockRecord)
            }
        }

        lines.append(record("CAM", [("id", "stratum-cnc"), ("name", job.camName), ("v", job.camVersion)]))

        for tool in toolsInOrder {
            lines.append(toolRecord(tool, number: toolNumbers[tool.id] ?? 0))
        }

        let seconds = parts.reduce(0.0) { $0 + estimateSeconds(of: $1.body) }
        lines.append(record("TIME", [("seconds", String(seconds.roundedInt))]))

        for (index, section) in sections.enumerated() {
            lines.append(record("TOOLPATH", [("number", String(index + 1)),
                                             ("tool_number", String(toolNumbers[section.tool.id] ?? 0)),
                                             ("name", section.name)]))
        }
        lines.append(";@MKR|END")

        lines.append("G90 G21")

        if let setup = job.setup {
            lines.append("; Setup: \(clean(setup.name)) (\(setup.orientationTitle), stock turned \(setup.angle.roundedInt) deg about \(setup.axis.title))")
        }

        for warning in slotWarnings {
            lines.append("; WARNING: \(warning)")
        }

        // What is in the spindle and how fast it turns, so that a toolpath only changes what
        // is different from the one before it (Makera does the same).
        let framing = job.framing
        var currentTool: Int?
        var currentSpeed: Double?

        for (index, section) in sections.enumerated() {
            let toolNumber = toolNumbers[section.tool.id] ?? 0
            let part = parts[index]
            let knownSpeed = section.spindleSpeed ?? part.spindleSpeed
            let speed = knownSpeed ?? framing.fallbackSpindleSpeed
            let toolChanged = currentTool != toolNumber

            lines.append(";@MKR|TOOLPATH_START|toolpath_number=\(index + 1)")

            if toolChanged {
                if currentTool != nil {
                    lines.append("M5") // the previous toolpath left the spindle running
                }
                lines.append("; T\(toolNumber)-\(clean(section.tool.name))")
                // StratumCAM doesn't know the tool's number, so it can't write the change itself.
                lines.append("T\(toolNumber) M6")
                currentSpeed = nil
            }
            if knownSpeed == nil {
                lines.append("; WARNING: no spindle speed for this toolpath, using \(format(speed))")
            }

            lines.append("M7")
            // Over the first cutting point with the spindle still off, then up to clearance
            // and down to the approach height.
            if let startPoint = part.startPoint {
                lines.append("G0 \(startPoint)")
            }
            if currentSpeed != speed {
                lines.append("S\(format(speed)) M3")
                currentSpeed = speed
            }
            lines.append("G0 Z\(format(framing.clearanceZ))")
            lines.append("G0 Z\(format(framing.approachZ))")

            lines.append(part.body)

            lines.append("G0 Z\(format(framing.clearanceZ))")
            lines.append("M9")
            currentTool = toolNumber
        }

        // End of program: spindle off, park, stop.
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
                warnings.append("tools \(clean(other.name)) and \(clean(tool.name)) both use T\(slot)")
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

    // MARK: Records

    private static func toolRecord(_ tool: Tool, number: Int) -> String {
        let flute = tool.cuttingHeight ?? 0
        let angle = tool.tipAngle ?? 0
        let cornerRadius = tool.type == .ballNose ? tool.toolDiameter / 2 : 0

        return record("TOOL", [
            ("number", String(number)),
            // Makera's own catalogue id. Stratum's tools don't have one.
            ("id", ""),
            ("name", tool.name),
            ("type", typeName(tool.type)),
            ("handlediameter", format(tool.shankDiameter)),
            ("sticklength", "0"),
            ("shoulderlength", format(flute)),
            ("flutelength", format(flute)),
            ("diameter", format(tool.toolDiameter)),
            ("tipdiameter", format(tool.toolDiameter)),
            ("cornerradius", format(cornerRadius)),
            ("angle", format(angle)),
            ("halfAngle", format(angle / 2))
        ])
    }

    /// Length is along X, width along Y, height along Z. Disks have no Makera equivalent
    /// that this reader knows, so they get no STOCK line.
    private static func stockRecord(_ geometry: StockGeometry) -> String? {
        switch geometry {
        case let .rectangular(width, height, depth):
            return record("STOCK", [("id", "cuboid"),
                                    ("length", format(width)),
                                    ("width", format(height)),
                                    ("height", format(depth)),
                                    ("diameter", "0")])
        case let .cylindrical(diameter, length):
            return record("STOCK", [("id", "cylinder"),
                                    ("length", "0"),
                                    ("width", "0"),
                                    ("height", format(length)),
                                    ("diameter", format(diameter))])
        case .disk:
            return nil
        }
    }

    private static func typeName(_ type: ToolType) -> String {
        switch type {
            case .endMill:            return "Flat End"
            case .ballNose:           return "Ball End"
            case .engraving:          return "Engraving"
            case .drill:              return "Drill"
            case .vBit:               return "V-Bit"
            case .corn:               return "Corn"
            case .chamfer:            return "Chamfer"
            case .solderMaskRemover:  return "Solder Mask Remover"
            case .threadMill:         return "Thread Mill"
        }
    }

    private static func materialName(_ type: StockMaterialType) -> String {
        type == .custom ? "other" : type.displayName
    }

    // MARK: Formatting

    private static func record(_ name: String, _ fields: [(String, String)]) -> String {
        ";@MKR|\(name)|" + fields.map { "\($0.0)=\(clean($0.1))" }.joined(separator: "|")
    }

    /// `|` separates fields and a newline ends the record, so neither can appear in a value.
    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "/")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    /// `3.175`, `12`, `0.1` — no trailing zeros, no exponent.
    private static func format(_ value: Double) -> String {
        var text = value.fixed(4)

        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.removeLast()
        }
        return text == "-0" ? "0" : text
    }

    // MARK: Time estimate

    /// Rough machining time, see `GCodeTimeEstimator`.
    static func estimateSeconds(of gcode: String) -> Double {
        GCodeTimeEstimator.estimateSeconds(of: gcode)
    }
}
