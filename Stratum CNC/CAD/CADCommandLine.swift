//
//  CADCommandLine.swift
//  Stratum CNC
//
//  The command line floating at the bottom center of the 2D CAD canvas, as in the StratumCAD demo:
//  what is typed is sent to the session as one command. Its text lives in the model and goes both
//  ways: picking a shape tool puts its command word in the line and each clicked point is added to
//  it, and what is typed (or recalled from the history) is previewed on the canvas as it will be
//  drawn, and takes the points that are clicked next. Undo and Redo are outside it, at its left,
//  as bare symbols. The button at its right end expands it into the history of the commands sent
//  so far, in a scroll view above the line; it is a timeline, so the steps that were undone are
//  dimmed there. The button next to it opens a popover, without animation, with every command the
//  library supports; picking one puts its name in the line.
//

import SwiftUI
import StratumCAD

struct CADCommandLine: View {

    @ObservedObject var model: CADModel

    @State private var isShowingCommands = false
    @State private var isExpanded = false
    /// The history entry the up and down arrows have recalled, counted from the oldest.
    @State private var recalled: Int?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if isExpanded {
                CADHistoryView(history: model.history, appliedSteps: model.timelineIndex) { command in
                    model.commandText = command
                    isFocused = true
                }
                .frame(height: 200)

                Divider()
            }
            line
        }
        .frame(width: 480)
        .canvasChrome()
    }

    /// Delete and Backspace delete the selected objects when nothing is typed on the line, so they never take
    /// a character away from a command being written.
    private func deleteSelectionKey() -> KeyPress.Result {
        guard model.commandText.isEmpty, model.canDeleteSelection else {
            return .ignored
        }
        model.deleteSelection()
        return .handled
    }

    private var line: some View {
        HStack(spacing: 8) {
            Text(">")
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)

            TextField("LINE 0,0 @100,0", text: $model.commandText)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled()
                .focused($isFocused)
                .onChange(of: model.commandText) { _, _ in
                    model.commandTextChanged()
                }
                .onSubmit {
                    recalled = nil
                    Task {
                        await model.submitCommandLine()
                    }
                    isFocused = true
                }
                .onKeyPress(.upArrow) {
                    recall(-1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    recall(1)
                    return .handled
                }
                .onKeyPress(.delete) {
                    deleteSelectionKey()
                }
                .onKeyPress(.deleteForward) {
                    deleteSelectionKey()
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
                    model.commandText = name + " "
                    isShowingCommands = false
                    isFocused = true
                }
            }

            Button {
                isExpanded.toggle()
            } label: {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
            }
            .buttonStyle(.borderless)
            .help(isExpanded ? "Hide the command history" : "Show the command history")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(alignment: .leading) {
            // Outside the line, at its left: the trailing edge of the buttons sits 8 pt before it
            undoRedo
                .alignmentGuide(.leading) { dimensions in
                    dimensions[.trailing] + 8
                }
        }
    }

    private var undoRedo: some View {
        HStack(spacing: 8) {
            Button {
                Task {
                    await model.undo()
                }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 15))
            }
            .buttonStyle(.plain)
            .disabled(!model.canUndo)
            .help("Undo")

            Button {
                Task {
                    await model.redo()
                }
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 15))
            }
            .buttonStyle(.plain)
            .disabled(!model.canRedo)
            .help("Redo")
        }
    }

    /// Up goes back through the commands sent so far, down comes forward again to an empty line.
    private func recall(_ step: Int) {
        let commands = model.history.map(\.command)
        guard !commands.isEmpty else {
            return
        }
        let next = (recalled ?? commands.count) + step
        if next >= commands.count {
            recalled = nil
            model.commandText = ""
        } else {
            let index = max(0, next)
            recalled = index
            model.commandText = commands[index]
        }
    }
}

/// Every command sent so far with what the session answered, newest at the bottom. A click on an
/// entry puts its command in the line again.
private struct CADHistoryView: View {

    let history: [CADHistoryEntry]
    /// The steps from this one on were undone: their rows are dimmed.
    let appliedSteps: Int
    let onRecall: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if history.isEmpty {
                    Text("No commands yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                } else {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(history) { entry in
                            row(for: entry)
                                .id(entry.id)
                        }
                    }
                    .padding(10)
                }
            }
            .onAppear {
                scrollToEnd(proxy)
            }
            .onChange(of: history.count) { _, _ in
                scrollToEnd(proxy)
            }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        if let last = history.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    private func row(for entry: CADHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("> " + entry.command)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(entry.succeeded ? Color.primary : Color.red)
            ForEach(Array(entry.messages.enumerated()), id: \.offset) { _, message in
                Text(message.text)
                    .font(.caption)
                    .foregroundStyle(color(of: message.severity))
                    .padding(.leading, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity((entry.stepNumber ?? -1) >= appliedSteps ? 0.4 : 1)
        .textSelection(.enabled)
        .contentShape(Rectangle())
        .onTapGesture {
            onRecall(entry.command)
        }
    }

    private func color(of severity: CommandMessage.Severity) -> Color {
        switch severity {
        case .info: .secondary
        case .warning: .orange
        case .error: .red
        }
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
