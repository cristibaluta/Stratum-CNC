//
//  ProbingStepIndicator.swift
//  Stratum CNC
//
//  The progress row of the probing dialog: the five steps, the current one
//  highlighted. A step that is done shows a checkmark, except the three steps
//  where something was chosen: those show what was chosen, as a small icon and
//  a short label in place of the step's title ("Round boss", "Wired probe",
//  "Top left"), with the full name as a tooltip:
//
//      What      the probing type          ProbingMiniIcon
//      Probe     the probe                 ProbeMiniGlyph
//      Position  the corner, center or top ProbingMiniPointIcon
//

import SwiftUI

struct ProbingStepIndicator: View {

    let flow: ProbingFlow
    let hardware: ProbeHardware

    /// Side of the square an icon is drawn in.
    private static let iconSize: CGFloat = 28

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ProbingFlow.Step.allCases, id: \.rawValue) { step in
                let isCurrent = step == flow.step
                let isDone = step.rawValue < flow.step.rawValue
                HStack(spacing: 6) {
                    marker(for: step, isCurrent: isCurrent, isDone: isDone)
                    Text(isDone ? (choice(for: step)?.label ?? step.title) : step.title)
                        .font(.caption)
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                }
                .help(isDone ? (choice(for: step)?.name ?? "") : "")
                if step != ProbingFlow.Step.allCases.last {
                    Rectangle().fill(.quaternary).frame(height: 1)
                }
            }
        }
    }

    // MARK: Marker

    @ViewBuilder
    private func marker(for step: ProbingFlow.Step, isCurrent: Bool, isDone: Bool) -> some View {
        if isDone, let choice = choice(for: step) {
            choice.icon
                .frame(width: Self.iconSize, height: Self.iconSize)
        } else {
            Image(systemName: isDone ? "checkmark.circle.fill" : "\(step.rawValue + 1).circle\(isCurrent ? ".fill" : "")")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(isDone ? Color.green : (isCurrent ? Color.accentColor : Color.secondary))
                .frame(width: Self.iconSize, height: Self.iconSize)
        }
    }

    // MARK: What was chosen

    private struct Choice {
        /// Short, replaces the step's title once the step is done ("Boss corner").
        let label: String
        /// Full, for the tooltip.
        let name: String
        let icon: AnyView
    }

    /// What the person chose at `step`, or nil for the steps with no choice.
    private func choice(for step: ProbingFlow.Step) -> Choice? {
        switch step {
            case .what:
                return whatChoice
            case .tool:
                return Choice(label: hardware.shortTitle, name: hardware.title, icon: AnyView(probeIcon))
            case .position:
                return positionChoice
            case .probe, .result:
                return nil
        }
    }

    private var positionChoice: Choice {
        guard let point = flow.type.point else {
            return Choice(label: "Top", name: "Top of the surface",
                          icon: AnyView(ProbingMiniPointIcon(type: .z)))
        }
        return Choice(label: point.title,
                      name: "\(flow.type.thing.capitalized) · \(point.title(inside: flow.isInside))",
                      icon: AnyView(ProbingMiniPointIcon(type: flow.type)))
    }

    private var whatChoice: Choice {
        if flow.type == .z {
            return Choice(label: "Z", name: "Z surface", icon: AnyView(ProbingMiniIcon(type: .z)))
        }
        return Choice(label: flow.type.shortTitle,
                      name: flow.type.title,
                      icon: AnyView(ProbingMiniIcon(type: flow.type)))
    }

    private var probeIcon: some View {
        ProbeMiniGlyph(hardware: hardware)
    }
}
