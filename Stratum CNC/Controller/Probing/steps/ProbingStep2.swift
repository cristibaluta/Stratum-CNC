//
//  ProbingStep2.swift
//  Stratum CNC
//
//  Step 2, "Probe": which probe does the probing, and the diameter of its tip.
//
//  The diameter is shown for Z as well as for XY, for the probes whose tip the
//  person enters (not the laser probe, whose tip is fixed). The next step counts
//  it as confirmed (see `ProbingSheet.goNext`), so it has to be on screen
//  whenever it counts.
//

import SwiftUI

struct ProbingStep2: View {

    @ObservedObject var model: ControllerModel

    /// The tile the pointer is over; it lights up like the selected one.
    @State private var hoveredHardware: ProbeHardware?

    private var selectedHardware: ProbeHardware {
        model.probeSettings.probe
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ForEach(ProbeHardware.allCases) { hardware in
                    hardwareTile(hardware)
                }
            }

            if selectedHardware.hasEditableDiameter {
                MeasurementField(title: selectedHardware.diameterTitle, value: $model.probeSettings.probeDiameter, unit: "mm")
            }

            Spacer()
            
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
