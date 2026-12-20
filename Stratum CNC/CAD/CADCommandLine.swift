//
//  CADCommandLine.swift
//  Stratum CNC
//
//  The command line floating at the bottom center of the 2D CAD canvas, as in the StratumCAD demo:
//  what is typed is sent to the session as one command. The button next to it opens a popover,
//  without animation, with every command the library supports; picking one puts its name in the line.
//

import SwiftUI
import StratumCAD

struct CADCommandLine: View {

    @ObservedObject var model: CADModel

    @State private var text = ""
    @State private var isShowingCommands = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(">")
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)

            TextField("LINE 0,0 @100,0", text: $text)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled()
                .focused($isFocused)
                .onSubmit {
                    let command = text
                    text = ""
                    Task {
                        await model.submit(command)
                    }
                    isFocused = true
                }

            Button {
                isShowingCommands.toggle()
            } label: {
                Image(systemName: "list.bullet")
            }
            .buttonStyle(.borderless)
            .help("Supported commands")
            .instantPopover(isPresented: $isShowingCommands) {
                CADCommandList(commands: model.session.registry.commands.map(\.spec)) { name in
                    text = name + " "
                    isShowingCommands = false
                    isFocused = true
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: 420)
        .canvasChrome()
    }
}

/// Every command with its aliases, what it does and its arguments.
private struct CADCommandList: View {

    let commands: [CommandSpec]
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(commands, id: \.name) { spec in
                    row(for: spec)
                }
            }
            .padding(8)
        }
        .frame(width: 380, height: 360)
    }

    private func row(for spec: CommandSpec) -> some View {
        Button {
            onSelect(spec.name)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(spec.name)
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                    if !spec.aliases.isEmpty {
                        Text(spec.aliases.joined(separator: ", "))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(spec.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !spec.arguments.isEmpty {
                    Text(usage(of: spec))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// `LINE <point> [<point>...]`: optional arguments in brackets, repeating ones with dots.
    private func usage(of spec: CommandSpec) -> String {
        let parts = spec.arguments.map { argument -> String in
            var part = "<\(argument.name)>"
            if argument.repeats {
                part += "..."
            }
            return argument.isRequired ? part : "[\(part)]"
        }
        return ([spec.name] + parts).joined(separator: " ")
    }
}
