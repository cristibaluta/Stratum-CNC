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
    /// What is being probed: the probes that cannot do it are shown disabled.
    let type: ProbingType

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
                HStack {
                    DecimalField(title: selectedHardware.diameterTitle,
                                 value: $model.probeSettings.probeDiameter,
                                 unit: "mm")
                        .id(selectedHardware)
                    Spacer()
                }
            }

            Spacer()
            
            ProbingInfoNote(selectedHardware.explanation)
        }
    }

    private func hardwareTile(_ hardware: ProbeHardware) -> some View {
        let isSupported = type.supports(hardware)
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
                    Text(isSupported ? hardware.detail : "Z only")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isSupported)
        .opacity(isSupported ? 1 : 0.45)
        .frame(maxWidth: .infinity)
        .onHover { isHovering in
            if isHovering && isSupported {
                hoveredHardware = hardware
            } else if hoveredHardware == hardware {
                hoveredHardware = nil
            }
        }
    }
}
