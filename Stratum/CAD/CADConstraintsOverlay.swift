//
//  CADConstraintsOverlay.swift
//  Stratum CNC
//
//  The badges of the constraints over the 2D CAD canvas (see `CADConstraintLayout`). A click selects a
//  constraint and Delete removes it; a right click has its menu. The value of a dimension is changed with a
//  double click, and its label is moved by dragging it. The badges follow the canvas when it pans or zooms.
//

#if os(macOS)
import SwiftUI
import AppKit
import StratumCAD

struct CADConstraintsOverlay: View {

    @ObservedObject var model: CADModel
    /// Where two world points are on screen, so the badges are placed again only when the view moved.
    @State private var projection: [CGFloat] = []

    var body: some View {
        GeometryReader { geometry in
            ForEach(model.constraintMarks) { mark in
                if let point = position(of: mark, in: geometry.size) {
                    CADConstraintBadge(model: model,
                                       mark: mark,
                                       isSelected: model.selectedConstraints.contains(mark.constraint),
                                       isConflicting: model.conflictingConstraints.contains(mark.constraint))
                        .position(point)
                }
            }
        }
        .onReceive(model.zoomModel.frameRendered.receive(on: DispatchQueue.main)) { _ in
            guard !model.constraintMarks.isEmpty else {
                return
            }
            let key = currentProjection()
            if key != projection {
                projection = key
            }
        }
    }

    private func currentProjection() -> [CGFloat] {
        let a = model.zoomModel.normalizedViewPoint(forWorld: .zero) ?? .zero
        let b = model.zoomModel.normalizedViewPoint(forWorld: CGPoint(x: 100, y: 100)) ?? .zero
        return [a.x, a.y, b.x, b.y]
    }

    /// Where the badge goes on screen, nil when it is off screen. A geometric badge sits beside what it holds,
    /// side by side with the others there; a dimension sits on its label position.
    private func position(of mark: ConstraintMark, in size: CGSize) -> CGPoint? {
        _ = projection
        let world = CGPoint(x: mark.anchor.x, y: mark.anchor.y)
        guard let point = model.zoomModel.normalizedViewPoint(forWorld: world) else {
            return nil
        }
        var x = point.x * size.width
        var y = point.y * size.height
        if !mark.isDimension {
            x += 14 + CGFloat(mark.slot) * 20
            y -= 14
        }
        guard x > -40, y > -20, x < size.width + 40, y < size.height + 20 else {
            return nil
        }
        return CGPoint(x: x, y: y)
    }
}

/// One badge: the symbol of a geometric constraint, or the value of a dimension.
private struct CADConstraintBadge: View {

    let model: CADModel
    let mark: ConstraintMark
    let isSelected: Bool
    let isConflicting: Bool

    @State private var dragOffset: CGSize = .zero
    @State private var isHovered = false

    private var tint: Color {
        if isConflicting {
            return Color(canvasColor: CADConstraintLayout.conflictColor)
        }
        if mark.isDimension && !mark.isDriving {
            return Color(canvasColor: CADConstraintLayout.drivenColor)
        }
        return Color(canvasColor: CADConstraintLayout.dimensionColor)
    }

    private var isEditing: Binding<Bool> {
        Binding(get: {
                    mark.isDimension && model.editingDimension == mark.constraint
                },
                set: { isOn in
                    if !isOn && model.editingDimension == mark.constraint {
                        model.editingDimension = nil
                    }
                })
    }

    var body: some View {
        content
            .font(.system(size: mark.isDimension ? 11 : 10, weight: .semibold, design: .rounded))
            .foregroundStyle(tint)
            .padding(.horizontal, mark.isDimension ? 5 : 3)
            .padding(.vertical, 2)
            .frame(minWidth: 16, minHeight: 16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(border, lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(Rectangle())
            .offset(dragOffset)
            .onHover { inside in
                isHovered = inside
            }
            .onTapGesture {
                let flags = NSEvent.modifierFlags
                model.selectConstraint(mark.constraint, extending: flags.contains(.shift) || flags.contains(.command))
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                if mark.isDimension {
                    model.editingDimension = mark.constraint
                }
            })
            .gesture(labelDrag)
            .contextMenu {
                menu
            }
            .help(mark.help)
            .popover(isPresented: isEditing, arrowEdge: .bottom) {
                CADDimensionEditor(model: model, id: mark.constraint)
            }
    }

    @ViewBuilder
    private var content: some View {
        if let symbol = mark.symbol {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
        } else {
            Text(mark.text)
                .monospacedDigit()
        }
    }

    private var border: Color {
        if isSelected {
            return Color(canvasColor: CADOverlay.selectedColor)
        }
        return isHovered ? tint : tint.opacity(0.4)
    }

    /// Dragging the label of a dimension moves it; the other badges stay beside what they hold.
    private var labelDrag: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                if mark.isDimension {
                    dragOffset = value.translation
                }
            }
            .onEnded { value in
                guard mark.isDimension else {
                    return
                }
                // The screen goes down where the model goes up
                let size = model.viewPixelSize
                let offset = SIMD2(Double(value.translation.width) * size, -Double(value.translation.height) * size)
                dragOffset = .zero
                model.moveDimensionLabel(mark.constraint, by: offset)
            }
    }

    @ViewBuilder
    private var menu: some View {
        Text(CADConstraintLayout.title(of: mark.kind) + " #\(mark.constraint)")
        if mark.isDimension {
            Button("Change Value…") {
                model.editingDimension = mark.constraint
            }
            .disabled(!mark.isDriving)
            if mark.isDriving {
                Button("Make Driven") {
                    model.setDimension(mark.constraint, driving: false)
                }
            } else {
                Button("Make Driving") {
                    model.setDimension(mark.constraint, driving: true)
                }
            }
        }
        Divider()
        Button("Delete") {
            var ids = model.selectedConstraints
            if !ids.contains(mark.constraint) {
                ids = [mark.constraint]
            }
            model.deleteConstraints(ids)
        }
    }
}

/// The value of a dimension, typed. A number keeps the units of the drawing; `2in`, a parameter or an expression
/// work too. An angle is in degrees.
private struct CADDimensionEditor: View {

    let model: CADModel
    let id: CAD.ID

    @State private var text = ""
    @State private var error: String?
    @State private var isApplying = false
    @FocusState private var isFocused: Bool

    private var title: String {
        guard let constraint = model.constraint(id) else {
            return "Dimension"
        }
        return CADConstraintLayout.title(of: constraint.kind)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)

            TextField("Value", text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 180)
                .focused($isFocused)
                .onSubmit {
                    apply()
                }

            Text(model.constraint(id)?.kind == .angle
                 ? "Degrees, a parameter or an expression"
                 : "A number, 2in, a parameter or an expression")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(width: 180, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    model.editingDimension = nil
                }
                .keyboardShortcut(.cancelAction)
                Button("OK") {
                    apply()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isApplying)
            }
        }
        .padding(12)
        .onAppear {
            text = model.editText(ofDimension: id)
            isFocused = true
        }
    }

    private func apply() {
        guard !isApplying else {
            return
        }
        isApplying = true
        Task {
            error = await model.editDimension(id, value: text)
            isApplying = false
        }
    }
}
#endif
