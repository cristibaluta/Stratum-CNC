//
//  CommandPaletteView.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 26.08.2026.
//

import SwiftUI
import StratumLink

struct PaletteCommandView: View {

    @ObservedObject var model: ControllerModel
    @State private var tab: PaletteTab = .commands

    var body: some View {
        ZStack {
            Color.black
                .opacity(0.25)
                .ignoresSafeArea()
                .onTapGesture {
                    model.isShowingCommandPalette = false
                }

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image(systemName: "command")

                    Text("Command Palette")
                        .font(.headline)

                    Spacer()

                    Button {
                        model.isShowingCommandPalette = false
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                }
                .padding(12)

                Picker("", selection: $tab) {
                    ForEach(PaletteTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if tab != .commands {
                            codeRows(for: tab)
                        } else {
                        paletteSection(title: "Favorites", commands: model.favoriteCommands)

                        paletteSection(
                            title: "Machine",
                            commands: [
                                PaletteCommand(title: "Home", rawCommand: model.homeCommand),
                                PaletteCommand(title: "Unlock", rawCommand: model.unlockCommand),
                                PaletteCommand(title: "Get status", rawCommand: model.statusCommand),
                                PaletteCommand(title: "Feed hold", rawCommand: model.feedHoldCommand),
                                PaletteCommand(title: "Resume", rawCommand: model.resumeCommand),
                                PaletteCommand(title: "Soft reset", rawCommand: model.softResetCommand),
                                PaletteCommand(title: "Turn light on", command: CNC.lightOn),
                                PaletteCommand(title: "Turn light off",command: CNC.lightOff)
                            ]
                        )

                        paletteSection(title: "Spindle",
                                       commands: [
                                        PaletteCommand(title: "Spindle stop", command: CNC.spindleOff),
                                        PaletteCommand(title: "Spindle on", command: CNC.spindleOn.with(rpm: Int(model.spindleRPM) ?? 12000))
                                        // Note: firmware only implements M3/M5 — no
                                        // M4/CCW support exists to offer here.
                                       ]
                        )

                        paletteSection(
                            title: "Coordinates",
                            commands: [
                                PaletteCommand(title: "Set X zero", rawCommand: model.zeroCommand(x: true)),
                                PaletteCommand(title: "Set Y zero", rawCommand: model.zeroCommand(y: true)),
                                PaletteCommand(title: "Set Z zero", rawCommand: model.zeroCommand(z: true)),
                                PaletteCommand(title: "Set XYZ zero", rawCommand: model.zeroCommand(x: true, y: true, z: true))
                            ]
                        )

                        paletteSection(title: "Recent", commands:
                                        model.commandHistory
                            .reversed()
                            .prefix(10)
                            .map {
                                PaletteCommand(title: $0, rawCommand: $0)
                            }
                        )
                        }
                    }
                    .padding(10)
                }
            }
            .frame( width: 500, height: 500)
            .background(Color.stWindowBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(radius: 30)
        }
    }

    /// Tapping a code puts its example in the MDI field instead of sending it, so the
    /// parameters can be adjusted first (most of them move the machine or change its state).
    private func codeRows(for tab: PaletteTab) -> some View {
        ForEach(tab.codes) { item in
            Button {
                model.mdiInput = item.example
                model.isShowingCommandPalette = false
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(item.code)
                            .font(.system(.body, design: .monospaced).weight(.semibold))

                        Spacer()

                        Text(item.example)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Text(item.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()
        }
    }

    private func paletteSection<S: Sequence>(title: String,
                                             commands: S) -> some View where S.Element == PaletteCommand {
        let commands = Array(commands)
        if commands.isEmpty {
            return AnyView(EmptyView())
        }

        return AnyView(
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.top, 6)

                ForEach(commands) { item in
                    Button {
                        model.sendPaletteCommand(item)
                        model.isShowingCommandPalette = false
                    } label: {
                        HStack {
                            Text(item.title)

                            Spacer()

                            Text(item.rawCommand)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        )
    }
}
