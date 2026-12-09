//
//  ToolChangeView.swift
//  Stratum CNC
//
//  The window shown when the machine asks for another tool: the tool in the spindle now,
//  drawn as the tools library draws it, an arrow, and the tool to put in. A probe is drawn
//  with its own glyph, and an empty spindle (before the program's first change) as an empty
//  slot. What goes where is decided by `ToolChangeContext`.
//

import SwiftUI

struct ToolChangeView: View {

    let title: String
    let message: String
    let context: ToolChangeContext
    /// Drawn whenever a slot is the probe.
    let probe: ProbeHardware
    /// Nil when the alert doesn't offer to resume the job.
    let onResume: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    /// Room for each drawing; the same for every slot so the two sides line up.
    private static let drawingSize = CGSize(width: 150, height: 250)

    var body: some View {
        VStack(spacing: 20) {
            header

            HStack(alignment: .center, spacing: 20) {
                if let outgoing = context.outgoing {
                    card(for: outgoing, role: "In spindle")
                    arrow
                }
                card(for: context.incoming, role: "Insert")
            }

            footer
        }
        .padding(24)
        .frame(minWidth: 380)
    }

    // MARK: Header / footer

    private var header: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if let onResume {
                FooterButton("Dismiss") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                FooterButton("Resume Job", systemImage: "play.fill") {
                    onResume()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            } else {
                FooterButton("OK") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 34, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.bottom, 20)
    }

    // MARK: Slots

    private func card(for slot: ToolChangeSlot, role: String) -> some View {
        VStack(spacing: 8) {
            Text(role)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            drawing(for: slot)
                .frame(width: Self.drawingSize.width, height: Self.drawingSize.height)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

            VStack(spacing: 1) {
                Text(heading(for: slot))
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                Text(detail(for: slot))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(width: Self.drawingSize.width)
        }
    }

    @ViewBuilder
    private func drawing(for slot: ToolChangeSlot) -> some View {
        switch slot {
            case .empty:
                placeholder("Empty", systemImage: "circle.dashed")
            case .probe:
                ProbeGlyphContainer(hardware: probe)
            case .tool(_, let tool):
                if let tool {
                    ToolDiagramView(tool: tool)
                } else {
                    placeholder("Not assigned", systemImage: "questionmark")
                }
        }
    }

    private func placeholder(_ text: String, systemImage: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .light))
            Text(text)
                .font(.caption)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.secondary.opacity(0.5),
                              style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
    }

    private func heading(for slot: ToolChangeSlot) -> String {
        switch slot {
            case .empty: return "No tool"
            case .probe(let number): return "T\(number)"
            case .tool(let number, _): return "T\(number)"
        }
    }

    private func detail(for slot: ToolChangeSlot) -> String {
        switch slot {
            case .empty: return "The spindle is empty"
            case .probe: return probe.title
            case .tool(_, let tool): return tool?.displayName ?? "Assign a tool to this number"
        }
    }
}

// MARK: - Previews

private let previewEndMill = Tool(name: "6 mm end mill",
                                  shankDiameter: 6,
                                  toolDiameter: 6,
                                  cuttingHeight: 20,
                                  toolLength: 50,
                                  type: .endMill)

private let previewVBit = Tool(name: "60° V bit",
                               shankDiameter: 3.175,
                               toolDiameter: 6,
                               cuttingHeight: 10,
                               toolLength: 38,
                               type: .vBit,
                               tipAngle: 60)

#Preview("First step: probe, nothing loaded") {
    ToolChangeView(title: "Tool change",
                   message: "Insert the probe (T0) and resume.",
                   context: ToolChangeContext(outgoing: .empty, incoming: .probe(number: 0)),
                   probe: .ruby,
                   onResume: {})
}

#Preview("Probe to tool") {
    ToolChangeView(title: "Tool change",
                   message: "Insert T1 and resume.",
                   context: ToolChangeContext(outgoing: .probe(number: 0),
                                              incoming: .tool(number: 1, tool: previewEndMill)),
                   probe: .laser,
                   onResume: {})
}

#Preview("Tool to tool") {
    ToolChangeView(title: "Tool change",
                   message: "Insert T2 and resume.",
                   context: ToolChangeContext(outgoing: .tool(number: 1, tool: previewEndMill),
                                              incoming: .tool(number: 2, tool: previewVBit)),
                   probe: .ruby,
                   onResume: {})
}

#Preview("Unassigned tool") {
    ToolChangeView(title: "Tool change",
                   message: "Insert T3 and resume.",
                   context: ToolChangeContext(outgoing: .tool(number: 2, tool: previewVBit),
                                              incoming: .tool(number: 3, tool: nil)),
                   probe: .ruby,
                   onResume: nil)
}
