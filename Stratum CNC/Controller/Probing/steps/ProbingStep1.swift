//
//  ProbingStep1.swift
//  Stratum CNC
//
//  Step 1, "What": the five things that can be probed, drawn as tiles. Z, and
//  the four XY features (a boss or a pocket, by corner or by center).
//
//  Click a tile to select it. Double-click a tile to select it and go straight
//  to the next step.
//

import SwiftUI

struct ProbingStep1: View {

    @Binding var flow: ProbingFlow
    /// Goes to the next step. Called after a double-click, once the tile is selected.
    let onAdvance: () -> Void

    /// Least height of the drawing in a tile; they grow beyond it to fill the step.
    private static let drawingMinHeight: CGFloat = 90

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // The two rows share whatever height the step has, so the drawings grow to fill it.
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    zTile
                    ForEach(ProbingFeature.allCases.prefix(2)) { feature in
                        featureTile(feature)
                    }
                }
                HStack(spacing: 12) {
                    ForEach(ProbingFeature.allCases.dropFirst(2)) { feature in
                        featureTile(feature)
                    }
                    Color.clear.frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 6) {
                ProbingInfoNote(flow.summary)
                Text("Double-click a tile to choose it and continue.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: Tiles

    private var zTile: some View {
        tile(title: "Find Z Surface",
             isSelected: flow.kind == .zSurface,
             select: { flow.chooseZSurface() }) {
            ProbingZDrawing()
        }
    }

    private func featureTile(_ feature: ProbingFeature) -> some View {
        tile(title: feature.title,
             isSelected: flow.isChosen(feature),
             select: { flow.choose(feature) }) {
            ProbingFeatureDrawing(feature: feature, corner: .bottomLeft)
        }
    }

    private func tile<Drawing: View>(title: String,
                                     isSelected: Bool,
                                     select: @escaping () -> Void,
                                     @ViewBuilder drawing: () -> Drawing) -> some View {
        Button(action: select) {
            VStack(spacing: 8) {
                drawing()
                    .frame(minHeight: Self.drawingMinHeight, maxHeight: .infinity)
                    .probingContainer(isSelected: isSelected)
                Text(title)
                    .font(.callout.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Simultaneous, so the single click still selects while the double-click is recognized.
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            select()
            onAdvance()
        })
    }
}
