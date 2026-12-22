//
//  CADParametersView.swift
//  Stratum CNC
//
//  The parameters of the 2D CAD: named values that every command can use (`CIRCLE 0,0 pocket_w/2`). The
//  button at the right of the title bar opens them in a popover, as a list that can be edited, with the
//  value each one has now, and a row to add one. Changes are sent as PARAM and PARAMDEL commands (see
//  `CADModel.setParameter`), so they are in the command history and saved with the project.
//

import SwiftUI
import StratumCAD

/// One global parameter as the popover lists it.
struct CADParameterRow: Identifiable, Equatable {

    let name: String
    /// What was typed: `10mm`, `stock_w - 2 * margin`.
    let expression: String
    /// What the expression gives now: `10 mm`, `90 deg` or a plain number.
    let value: String

    var id: String {
        name
    }

    init(parameter: CAD.Parameter, quantity: CAD.Quantity?) {
        name = parameter.name
        expression = parameter.expression
        guard let quantity else {
            value = ""
            return
        }
        let number = CADText.format(quantity.value)
        switch quantity.kind {
        case .length: value = number + " mm"
        case .angle: value = number + " deg"
        case .scalar: value = number
        }
    }
}

/// The title bar button that opens the parameters.
struct CADParametersButton: View {

    @ObservedObject var model: CADModel
    @State private var isShowing = false

    var body: some View {
        Button {
            isShowing.toggle()
        } label: {
            Label("Parameters", systemImage: "function")
        }
        .help("Parameters: named values that the commands can use")
        .instantPopover(isPresented: $isShowing) {
            CADParametersView(model: model)
        }
    }
}

struct CADParametersView: View {

    @ObservedObject var model: CADModel

    @State private var newName = ""
    @State private var newValue = ""
    @State private var error: String?

    /// More rows than this scroll.
    private static let visibleRows = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Parameters")
                .font(.headline)
            Text("Named values for the commands, such as CIRCLE 0,0 pocket_w/2. A value is a number, 10mm, 45deg "
                 + "or an expression of other parameters.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.parameters.isEmpty {
                Text("No parameters yet")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                list
            }

            Divider()
            addRow

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    @ViewBuilder
    private var list: some View {
        let rows = VStack(spacing: 6) {
            ForEach(model.parameters) { row in
                CADParameterEditor(row: row,
                                   onSet: { value in
                                       set(row.name, to: value)
                                   },
                                   onDelete: {
                                       remove(row.name)
                                   })
            }
        }
        if model.parameters.count > Self.visibleRows {
            ScrollView {
                rows
            }
            .frame(height: 300)
        } else {
            rows
        }
    }

    private var addRow: some View {
        HStack(spacing: 8) {
            TextField("name", text: $newName)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .frame(width: 100)
            TextField("value, such as 10mm or a * 2", text: $newValue)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .onSubmit {
                    add()
                }
            Button("Add") {
                add()
            }
            .disabled(isNewEmpty)
        }
    }

    private var isNewEmpty: Bool {
        newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func add() {
        guard !isNewEmpty else {
            return
        }
        Task {
            let problem = await model.setParameter(name: newName, expression: newValue)
            error = problem
            if problem == nil {
                newName = ""
                newValue = ""
            }
        }
    }

    private func set(_ name: String, to value: String) {
        Task {
            error = await model.setParameter(name: name, expression: value)
        }
    }

    private func remove(_ name: String) {
        Task {
            error = await model.removeParameter(named: name)
        }
    }
}

/// One parameter of the list: its name, its value to edit (Return applies it), what it gives now and a
/// button to remove it.
private struct CADParameterEditor: View {

    let row: CADParameterRow
    let onSet: (String) -> Void
    let onDelete: () -> Void

    @State private var draft: String

    init(row: CADParameterRow, onSet: @escaping (String) -> Void, onDelete: @escaping () -> Void) {
        self.row = row
        self.onSet = onSet
        self.onDelete = onDelete
        _draft = State(initialValue: row.expression)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(row.name)
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 120, alignment: .leading)
                .help(row.name)

            TextField("value", text: $draft)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .onSubmit {
                    if draft != row.expression {
                        onSet(draft)
                    }
                }

            Text(row.value)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 80, alignment: .trailing)

            Button {
                onDelete()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Remove \(row.name)")
        }
        .onChange(of: row.expression) { _, expression in
            draft = expression
        }
    }
}
