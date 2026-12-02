//
//  ProbingStepIndicator.swift
//  Stratum CNC
//
//  The progress row of the probing dialog: the five steps, the current one
//  highlighted. A step that is done shows a checkmark, except the three steps
//  where something was chosen: those show what was chosen, as a small icon and
//  a short label in place of the step's title ("Boss corner", "Wired probe",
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
    private static let iconSize: CGFloat = 24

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
        switch flow.kind {
            case .zSurface:
                return Choice(label: "Top", name: "Top of the surface",
                              icon: AnyView(ProbingMiniPointIcon(kind: .zSurface)))
            case .point:
                let point = flow.effectivePoint
                return Choice(label: point.title,
                              name: "\(flow.feature.thing.capitalized) · \(point.title)",
                              icon: AnyView(ProbingMiniPointIcon(kind: .point, feature: flow.feature, point: point)))
        }
    }

    private var whatChoice: Choice {
        switch flow.kind {
            case .zSurface:
                return Choice(label: "Z", name: "Z surface", icon: AnyView(ProbingMiniIcon(kind: .zSurface)))
            case .point:
                return Choice(label: flow.feature.shortTitle,
                              name: flow.feature.title,
                              icon: AnyView(ProbingMiniIcon(kind: .point, feature: flow.feature)))
        }
    }

    private var probeIcon: some View {
        ProbeMiniGlyph(hardware: hardware)
    }
}
