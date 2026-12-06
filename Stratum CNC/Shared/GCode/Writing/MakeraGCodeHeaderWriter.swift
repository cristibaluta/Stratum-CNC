//
//  MakeraGCodeHeaderWriter.swift
//  Stratum CNC
//
//  Writes the `;@MKR|…` block Makera Studio puts at the top of its programs. It's the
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
//
//  Only the header records are written here. The program itself (tool changes, spindle, air,
//  motion, footer) is `GCodeBuilder.generate`.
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

    /// What the header says about the job besides the operations themselves.
    struct JobInfo: Sendable {
        var machine: Machine = .z1
        /// `nil` → no MATERIAL / STOCK lines.
        var stock: StockMaterial?
        var camName = "Stratum CNC"
        var camVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// `;@MKR|BEGIN` … `;@MKR|END`, one line each.
    /// - Parameter tools: the tools used, in order of first use, with their `T<n>`.
    /// - Parameter operations: every operation in program order, with the `T<n>` it cuts with.
    static func header(job: JobInfo,
                       tools: [(tool: Tool, number: Int)],
                       operations: [(name: String, toolNumber: Int)],
                       estimatedSeconds: Double) -> [String] {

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

        for entry in tools {
            lines.append(toolRecord(entry.tool, number: entry.number))
        }

        lines.append(record("TIME", [("seconds", String(estimatedSeconds.roundedInt))]))

        for (index, operation) in operations.enumerated() {
            lines.append(record("TOOLPATH", [("number", String(index + 1)),
                                             ("tool_number", String(operation.toolNumber)),
                                             ("name", operation.name)]))
        }
        lines.append(";@MKR|END")
        return lines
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
    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "/")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    /// `3.175`, `12`, `0.1` — no trailing zeros, no exponent.
    static func format(_ value: Double) -> String {
        var text = value.fixed(4)

        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.removeLast()
        }
        return text == "-0" ? "0" : text
    }
}
