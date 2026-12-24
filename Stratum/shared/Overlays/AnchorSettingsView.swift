//
//  AnchorSettingsView.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 25.10.2026.
//
//  Popover behind the gear on the objects list's Anchor row: pick which
//  anchor the work is clamped against, adjust where it is in machine
//  coordinates (shown under the chosen one), and add or remove anchors.
//  See `MachineLayout`.
//

import SwiftUI

struct AnchorSettingsView: View {

    @ObservedObject var scene: CanvasSceneModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ANCHOR")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach($scene.machineLayout.anchors) { $anchor in
                        anchorRow($anchor)
                    }
                }
            }
            .frame(maxHeight: 320)

            Divider()

            HStack {
                Button {
                    scene.machineLayout.addAnchor()
                } label: {
                    Label("Add anchor", systemImage: "plus")
                }
                .controlSize(.small)

                Spacer()

                Button("Reset positions") {
                    scene.machineLayout.resetAnchors()
                }
                .controlSize(.small)
            }
        }
        .frame(width: 300)
        .padding(12)
    }

    /// The radio row of one anchor. The chosen one shows its position underneath: machine
    /// coordinates (mm) of a bracket's inside corner or of the vise's bottom-left corner.
    private func anchorRow(_ anchor: Binding<Anchor>) -> some View {
        let isSelected = scene.machineLayout.selectedID == anchor.wrappedValue.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    scene.machineLayout.selectedID = anchor.wrappedValue.id
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                        Text("\(anchor.wrappedValue.name) · \(anchor.wrappedValue.detail)")
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !anchor.wrappedValue.isBuiltIn {
                    Button {
                        scene.machineLayout.removeAnchor(id: anchor.wrappedValue.id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove this anchor")
                }
            }

            if isSelected {
                VStack(alignment: .leading, spacing: 6) {
                    if !anchor.wrappedValue.isBuiltIn {
                        TextField("Name", text: anchor.name)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        field("X", value: anchor.position.x)
                        field("Y", value: anchor.position.y)
                    }

                    Text("mm, machine coordinates")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 22)
            }
        }
    }

    private func field(_ label: String, value: Binding<Float>) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(label, value: value, format: .number.precision(.fractionLength(0...3)))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .font(.caption.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
        }
    }
}
