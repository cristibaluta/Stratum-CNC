//
//  PanelPosition.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 26.08.2026.
//

import SwiftUI
import StratumLink

/// Everything about *where things are*, in one panel, top to bottom:
///
///     X      Y      Z      A  [refresh]
///     MCS                                 the fixed frame, zero at the home switches
///     …      …      …      …
///     WCS                                 what the G-code is written in — the line you read while jogging
///     …      …      …      …
///     JOB OFFSET  X …  Y …                the job offset: where the job's origin sits (mm), read-only
///     ───────
///     ZERO     X Y Z                XYZ   set the work origin here
///     PROBE    Probe…                     opens the probe dialog
///
/// The first two rows are live readouts of the machine; JOB OFFSET shows a setting
/// for the job (`CanvasSceneModel.xyOffset`, which Fusion's X/Y Offset header
/// also fills in) and doesn't change while jogging. It is not editable here:
/// change it from the sliders button on the canvas's "Job area" row. ZERO and PROBE are the
/// two ways of setting the work origin, so they sit under the work row
/// instead of in a box of their own. This panel replaces the old POSITION
/// and WORK SETUP boxes.
struct PanelPosition: View {

    @ObservedObject var connection: SL.Connection
    @ObservedObject var model: ControllerModel
    /// The offset lives on the canvas scene. `ControllerView` only observes
    /// `ControllerModel`, which doesn't forward the scene's changes, so the
    /// panel observes it itself (same reason `PanelOffset` did).
    @ObservedObject var scene: CanvasSceneModel

    /// GRBL-style state strings ("Alarm", "Idle", "Run", …). Unlock only
    /// matters in an alarm, so it only shows then.
    private var isAlarm: Bool {
        connection.status?.state.lowercased().hasPrefix("alarm") == true
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    axisHeader

                    if let status = connection.status {
                        positionBlock(title: "MCS",
                                      values: [status.machinePosition.x, status.machinePosition.y, status.machinePosition.z, 0],
                                      prominent: false)
                        positionBlock(title: "WCS",
                                      values: [status.workPosition.x, status.workPosition.y, status.workPosition.z, 0],
                                      prominent: true)
                    } else {
                        positionBlock(title: "MCS", values: [0, 0, 0, 0], prominent: false)
                        positionBlock(title: "WCS", values: [0, 0, 0, 0], prominent: true)
                    }
                }

                Divider()
                    .padding(.vertical, 8)

                offsetRow
                PanelCoordinate(model: model)
                PanelProbe(model: model)
            }
            .padding(8)
        }
    }

    // MARK: - Rows

    /// X Y Z A over the four value columns, with the small refresh button at the end of the row.
    private var axisHeader: some View {
        HStack(spacing: columnSpacing) {
            ForEach(["X", "Y", "Z", "A"], id: \.self) { axis in
                Text(axis)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .overlay(alignment: .trailing) {
            Button {
                model.connection.requestStatus()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .controlSize(.mini)
            .help("Ask the machine for its current position and status")
        }
    }

    private let columnSpacing: CGFloat = 4

    /// A title line, and under it the four values across the whole width of the panel.
    private func positionBlock(title: String, values: [Double], prominent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            rowTitle(title)

            HStack(spacing: columnSpacing) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    Text(value.fixed(3))
                        .font(.system(size: prominent ? 15 : 12,
                                      weight: prominent ? .medium : .regular,
                                      design: .monospaced))
                        .foregroundStyle(prominent && index < 3 ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// The job offset, read-only, shown as text (same style as the MCS row).
    /// XY only, like the canvas offset it is — Z comes from touch-off or
    /// probing. Edited in the Job area popover on the canvas.
    private var offsetRow: some View {
        HStack(spacing: 8) {
            rowTitle("JOB OFFSET")
            offsetValue(scene.xyOffset.x, axis: "X")
            offsetValue(scene.xyOffset.y, axis: "Y")
            Spacer()
        }
        .help("Job offset: the offset sent to the machine, in mm. It follows the job area's position — change that from the sliders button on the canvas's Job area row.")
    }

    private func offsetValue(_ value: Float, axis: String) -> some View {
        HStack(spacing: 3) {
            Text(axis)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            Text(value.fixed(3))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func rowTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .gridColumnAlignment(.leading)
    }
}
