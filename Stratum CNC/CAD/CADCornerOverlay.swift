//
//  CADCornerOverlay.swift
//  Stratum CNC
//
//  The card next to the corner being filleted or chamfered: the size, OK and Cancel.
//  It follows the corner when the canvas pans or zooms.
//

#if os(macOS)
import SwiftUI

struct CADCornerOverlay: View {

    @ObservedObject var model: CADModel
    /// Counts drawn frames, so the card is placed again after a pan or zoom.
    @State private var frame = 0

    var body: some View {
        GeometryReader { geometry in
            if let edit = model.cornerEdit {
                card(edit)
                    .position(position(edit, in: geometry.size))
            }
        }
        .onReceive(model.zoomModel.frameRendered.receive(on: DispatchQueue.main)) { _ in
            if model.cornerEdit != nil {
                frame &+= 1
            }
        }
    }

    private func position(_ edit: CornerEdit, in size: CGSize) -> CGPoint {
        _ = frame
        let meet = CGPoint(x: edit.meet.x, y: edit.meet.y)
        guard let point = model.zoomModel.normalizedViewPoint(forWorld: meet) else {
            return CGPoint(x: size.width / 2, y: size.height / 2)
        }
        // Beside the corner, on the side away from the kept lines, so it does not cover the handles
        let away = edit.directionA + edit.directionB
        let x = point.x * size.width + (away.x > 0 ? -130 : 130)
        let y = point.y * size.height + (away.y > 0 ? 70 : -70)
        return CGPoint(x: min(max(x, 110), max(110, size.width - 110)),
                       y: min(max(y, 80), max(80, size.height - 80)))
    }

    private func card(_ edit: CornerEdit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(edit.tool.title)
                .font(.headline)

            if edit.tool == .fillet {
                CADCornerField(title: "Radius", value: edit.first) {
                    model.setCornerSize(.radius, $0)
                }
            } else {
                CADCornerField(title: edit.linked ? "Distance" : "First", value: edit.first) {
                    model.setCornerSize(.first, $0)
                }
                if !edit.linked {
                    CADCornerField(title: "Second", value: edit.second) {
                        model.setCornerSize(.second, $0)
                    }
                }
                Toggle("Equal distances", isOn: Binding(get: { edit.linked },
                                                        set: { model.setCornerLinked($0) }))
            }

            if let error = model.cornerError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    model.cancelCornerEdit()
                }
                .keyboardShortcut(.cancelAction)
                Button("OK") {
                    Task {
                        await model.applyCornerEdit()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.cornerError != nil)
            }
        }
        .padding(10)
        .frame(width: 200)
        .canvasChrome()
    }
}

/// A size that can be typed while the handle also changes it. A comma works as the decimal separator.
private struct CADCornerField: View {

    let title: String
    let value: Double
    let onChange: (Double) -> Void
    @State private var text = ""

    var body: some View {
        HStack {
            Text(title + ":")
            Spacer()
            TextField(title, text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
                .onChange(of: text) { _, new in
                    if let number = parse(new), number != value {
                        onChange(number)
                    }
                }
        }
        .onChange(of: value, initial: true) { _, new in
            // Not while the text already says this, so "2." can be typed on to "2.5"
            if parse(text) != new {
                text = CADText.format(new)
            }
        }
    }

    private func parse(_ string: String) -> Double? {
        Double(string.replacingOccurrences(of: ",", with: "."))
    }
}
#endif
