//
//  ProbingStep2.swift
//  Stratum CNC
//
//  Step 2, "Probe": which tool does the probing, and the diameter of its ball.
//
//  The diameter is shown for every tool that touches the stock, for Z as well
//  as for XY. The next step counts it as confirmed (see `ProbingSheet.goNext`),
//  so it has to be on screen whenever it counts. The laser touches nothing and
//  has no ball.
//

import SwiftUI

struct ProbingStep2: View {

    @ObservedObject var model: ControllerModel
    let flow: ProbingFlow

    /// The tile the pointer is over; it lights up like the selected one.
    @State private var hoveredHardware: ProbeHardware?

    private var selectedHardware: ProbeHardware {
        model.probeSettings.probe(for: flow.kind)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ForEach(ProbeHardware.options(for: flow.kind)) { hardware in
                    hardwareTile(hardware)
                }
            }

            if selectedHardware.isContact {
                MeasurementField(title: selectedHardware.diameterTitle, value: $model.probeSettings.probeDiameter, unit: "mm")
            }

            ProbingInfoNote(selectedHardware.explanation)
        }
    }

    private func hardwareTile(_ hardware: ProbeHardware) -> some View {
        let isSelected = hardware == selectedHardware
        return Button {
            model.probeSettings.hardware = hardware
        } label: {
            VStack(spacing: 8) {
                ProbeGlyphContainer(hardware: hardware, isHighlighted: isSelected || hoveredHardware == hardware)
                    .frame(height: 240)
                    .probingContainer(isSelected: isSelected)
                VStack(spacing: 2) {
                    Text(hardware.title)
                        .font(.callout.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    Text(hardware.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .onHover { isHovering in
            if isHovering {
                hoveredHardware = hardware
            } else if hoveredHardware == hardware {
                hoveredHardware = nil
            }
        }
    }
}
