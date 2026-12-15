//
//  ControllerBarOptions.swift
//  Stratum CNC
//
//  The Controller's section of the title bar (`WorkspaceBar`): the connected machine and the
//  connection state. A click opens a popover to pick another machine or reconnect.
//

import SwiftUI
import StratumLink

struct ControllerBarOptions: View {

    @ObservedObject var model: ControllerModel
    /// Observed directly: `connection` is a reference inside `ControllerModel`, which doesn't
    /// republish when the connection's own `isConnected` or `status` change.
    @ObservedObject var connection: SL.Connection

    @State private var isShowingMachines = false

    private var machineName: String {
        model.selectedMachine?.name ?? "No machine"
    }

    private var stateText: String {
        guard connection.isConnected else {
            return "Disconnected"
        }
        if let status = connection.status {
            return "Connected · \(status.state)"
        }
        return "Connected"
    }

    var body: some View {
        WorkspaceBarSection(isActive: isShowingMachines,
                            help: "Machine and connection",
                            action: {
                                isShowingMachines.toggle()
                            }) {
            HStack(spacing: 8) {
                Circle()
                    .fill(connection.isConnected ? Color.green : Color.red)
                    .frame(width: 8, height: 8)

                Text(machineName)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                Spacer(minLength: 12)

                Text(stateText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .instantPopover(isPresented: $isShowingMachines) {
            ControllerMachinePopover(model: model,
                                     connection: connection) {
                isShowingMachines = false
            }
        }
    }
}

/// The popover's content: the machines found on the network, and the connection's state under them.
struct ControllerMachinePopover: View {

    @ObservedObject var model: ControllerModel
    @ObservedObject var connection: SL.Connection
    let onDone: () -> Void

    @State private var hovered: SL.MakeraMachine?

    private let width: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Machines")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)

            if model.discovery.machines.isEmpty {
                emptyState
            } else {
                ForEach(model.discovery.machines) { machine in
                    row(for: machine)
                }
            }

            Divider()
                .padding(.vertical, 4)

            footer
        }
        .padding(10)
        .frame(width: width)
    }

    private var emptyState: some View {
        VStack(spacing: 4) {
            Text(model.discovery.isScanning ? "Scanning for machines…" : "No machines found")
                .font(.system(size: 12, weight: .medium))
            Text(model.discovery.lastError ?? "Make sure your Mac and the machine are on the same network.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private func row(for machine: SL.MakeraMachine) -> some View {
        let isSelected = machine == model.selectedMachine

        return Button {
            model.selectedMachine = machine
            onDone()
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(machine.busy ? Color.orange : Color.green)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 2) {
                    Text(machine.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)

                    if machine.isMock {
                        Text("Simulated — no hardware required")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(machine.ip):\(machine.port)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 0)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                } else if machine.isMock {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Text(machine.busy ? "Busy" : "Idle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(rowBackground(isSelected: isSelected, isHovered: hovered == machine))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovered = inside ? machine : (hovered == machine ? nil : hovered)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(connection.isConnected ? Color.green : Color.red)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(connection.isConnected ? "Connected" : "Disconnected")
                    .font(.system(size: 12))

                if let proto = connection.wireProtocol {
                    Text(proto.rawValue)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            Button("Reconnect") {
                if let machine = model.selectedMachine {
                    connection.connect(to: machine)
                }
                onDone()
            }
            .disabled(model.selectedMachine == nil)
        }
        .padding(.horizontal, 8)
    }

    private func rowBackground(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected {
            return Color.accentColor.opacity(0.15)
        }
        return isHovered ? Color.primary.opacity(0.06) : Color.clear
    }
}
