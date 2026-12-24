//
//  ProbingStep1.swift
//  Stratum CNC
//
//  Step 1, "What": the five `ProbingType`s, drawn as tiles. Z, and the four XY
//  types (a boss or a pocket, by corner or by center).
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
                    ForEach(ProbingType.xyTiles.prefix(2), id: \.tileID) { type in
                        typeTile(type)
                    }
                }
                HStack(spacing: 12) {
                    ForEach(ProbingType.xyTiles.dropFirst(2), id: \.tileID) { type in
                        typeTile(type)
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
        tile(title: ProbingType.z.title,
             isSelected: flow.isChosen(.z),
             select: { flow.choose(.z) }) {
            ProbingZDrawing()
        }
    }

    private func typeTile(_ type: ProbingType) -> some View {
        tile(title: type.title,
             isSelected: flow.isChosen(type),
             select: { flow.choose(type) }) {
            ProbingFeatureDrawing(type: type)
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
