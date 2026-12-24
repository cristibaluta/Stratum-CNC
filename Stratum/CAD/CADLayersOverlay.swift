//
//  CADLayersOverlay.swift
//  Stratum CNC
//
//  The legend of the 2D CAD canvas: the same list the controller and CAM canvases have
//  (`CanvasLayersList`), with the layers the 2D CAD canvas draws (only the background for now) and,
//  under them, the snapping option, the dimensions option and the constraints option.
//

import SwiftUI
import StratumCAD

struct CADLayersOverlay: View {

    @ObservedObject var model: CADModel

    var body: some View {
        CanvasLayersList(layers: model.layers,
                         isVisible: { model.isVisible($0) },
                         setVisible: { model.setVisible($0, $1) },
                         footer: AnyView(footer))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            CADSnapOption(model: model)
            CADDimensionsOption(model: model)
            CADConstraintsOption(model: model)
        }
    }
}

/// Shows or hides the sizes of the drawn objects. The shape being drawn always shows its sizes.
private struct CADDimensionsOption: View {

    @ObservedObject var model: CADModel

    private var tint: Color {
        Color(canvasColor: CADDraw.liveDimensionColor)
    }

    var body: some View {
        Button {
            model.showsDimensions.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.showsDimensions ? "checkmark.square.fill" : "square")
                Text("Dimensions")
                    .font(.caption)
            }
            .foregroundStyle(tint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show the sizes of the drawn objects: the length of each line, the diameter of each circle, the radius of each arc")
    }
}

/// Shows or hides the badges and dimensions of the constraints, and the green of the geometry they hold
/// completely. Under it, how many degrees of freedom the drawing has left.
private struct CADConstraintsOption: View {

    @ObservedObject var model: CADModel

    private var tint: Color {
        Color(canvasColor: CADConstraintLayout.constrainedColor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                model.showsConstraints.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.showsConstraints ? "checkmark.square.fill" : "square")
                    Text("Constraints")
                        .font(.caption)
                }
                .foregroundStyle(tint)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show the constraints and dimensions of the drawing")

            CADFreedomLabel(model: model)
        }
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
