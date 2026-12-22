//
//  CADLayersOverlay.swift
//  Stratum CNC
//
//  The legend of the 2D CAD canvas: the same list the controller and CAM canvases have
//  (`CanvasLayersList`), with the layers the 2D CAD canvas draws (only the background for now) and,
//  under them, the snapping option.
//

import SwiftUI
import StratumCAD

struct CADLayersOverlay: View {

    @ObservedObject var model: CADModel

    var body: some View {
        CanvasLayersList(layers: model.layers,
                         isVisible: { model.isVisible($0) },
                         setVisible: { model.setVisible($0, $1) },
                         footer: AnyView(CADSnapOption(model: model)))
    }
}

/// The snapping option under the legend's layers: a checkbox like theirs, and a gear for the kinds
/// of snap (end, middle, center...).
private struct CADSnapOption: View {

    @ObservedObject var model: CADModel
    @State private var isShowingKinds = false

    private var tint: Color {
        Color(canvasColor: CADOverlay.snapColor)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                model.snapsToObjects.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.snapsToObjects ? "checkmark.square.fill" : "square")
                    Text("Snap")
                        .font(.caption)
                }
                .foregroundStyle(tint)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Snap points to the ends, middles, centers... of the drawn objects, or to the grid")

            Spacer(minLength: 0)

            Button {
                isShowingKinds.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption)
                    .foregroundStyle(tint)
            }
            .buttonStyle(.borderless)
            .help("Snap settings")
            .popover(isPresented: $isShowingKinds, arrowEdge: .trailing) {
                kindsList
            }
        }
    }

    private var kindsList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(CAD.SnapKind.allCases, id: \.self) { kind in
                Toggle(name(of: kind), isOn: binding(for: kind))
            }

            Divider()

            Toggle("Grid intersections", isOn: $model.snapsToGrid)
                .help("Snap points to where the grid lines cross, when the cursor is close. Zoom in for a finer grid")

            Toggle("Alignment tracking", isOn: $model.snapTracking)
                .help("Rest the cursor on a snap point, then move away: its horizontal and vertical lines snap the cursor")
        }
        .padding(12)
    }

    private func binding(for kind: CAD.SnapKind) -> Binding<Bool> {
        Binding(get: {
                    model.snapKinds.contains(kind)
                },
                set: { isOn in
                    if isOn {
                        model.snapKinds.insert(kind)
                    } else {
                        model.snapKinds.remove(kind)
                    }
                })
    }

    private func name(of kind: CAD.SnapKind) -> String {
        switch kind {
        case .endpoint: "Endpoint"
        case .midpoint: "Midpoint"
        case .center: "Center"
        case .intersection: "Intersection"
        case .tangent: "Tangent"
        case .perpendicular: "Perpendicular"
        case .nearest: "Nearest"
        }
    }
}
