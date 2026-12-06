//
//  OperationListView.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 24.08.2026.
//

import SwiftUI
import StratumCAM

/// A setup's operations as the rows under it in the Setups panel: select, reorder by dragging,
/// tick for sending, and the row's menu. The setup row owns the chevron and the +.
struct SetupOperations: View {

    @ObservedObject var projectModel: ProjectModel
    /// The operations of this setup, in order
    let operations: [OperationData]
    let selectedID: UUID?
    /// The active setup shows its column labels and its rows at full strength; the others
    /// are plain, grayed and tighter.
    var isActive = true

    var onSelect: ((UUID) -> Void)?
    var onDelete: ((UUID) -> Void)?
    /// "Duplicate" in a row's menu
    var onDuplicate: ((UUID) -> Void)?
    /// Called once when a drag ends. The index is within the operation's own setup.
    var onMove: ((UUID, Int) -> Void)?

    @StateObject private var reorder = OperationReorderModel()
    /// The operation row under the pointer, which shows its send button
    @State private var hoveredID: UUID?

    /// The strip to the left of a row that holds its send button. It is outside the row's
    /// highlight and takes no room: the row keeps its place and indentation.
    private static let sendGutter: CGFloat = 22

    var body: some View {
        if operations.isEmpty {
            Text("No operations")
                .foregroundStyle(.secondary)
                .font(.system(size: 11))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if isActive {
                    columnHeader
                }
                rows(operations)
            }
            // The same air above and below the rows. The active setup has the column labels
            // on top, so it gets as much again below.
            .padding(.top, 2)
            .padding(.bottom, isActive ? Self.columnHeaderHeight + 4 : 2)
        }
    }

    /// The widths of the two value columns, shared by the header and the rows so the numbers line up.
    private static let diameterWidth: CGFloat = 40
    private static let depthWidth: CGFloat = 44
    /// What the column labels take: their line and the gap under them.
    private static let columnHeaderHeight: CGFloat = 11

    /// Over the right-aligned values of the rows: the tool diameter and the final Z, both in mm.
    private var columnHeader: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            Text("Ø mm")
                .frame(width: Self.diameterWidth, alignment: .trailing)
            Text("Z mm")
                .frame(width: Self.depthWidth, alignment: .trailing)
        }
        .font(.system(size: 9))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
        .padding(.horizontal, 6)
    }

    // MARK: - Sending

    private var isSending: Bool {
        projectModel.isChoosingOperationsToSend
    }

    private func toggleChecked(_ id: UUID) {
        if projectModel.uncheckedOperationIDs.contains(id) {
            projectModel.uncheckedOperationIDs.remove(id)
        } else {
            projectModel.uncheckedOperationIDs.insert(id)
        }
    }

    private func send(_ operations: [OperationData]) {
        projectModel.isChoosingOperationsToSend = false
        projectModel.saveIfNeeded()
        projectModel.previewInController(operations: operations)
    }

    // MARK: - Rows

    /// One draggable list: the operations of one setup (or all of them when there is a single one).
    private func rows(_ items: [OperationData]) -> some View {
        // The shared drag state only moves rows of the list the dragged row is in
        let ownsDrag = reorder.draggingID.map { dragging in items.contains { $0.id == dragging } } ?? false

        return VStack(alignment: .leading, spacing: OperationReorderModel.rowSpacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, operation in
                let isLifted = reorder.isLifted(operation.id)

                operationRow(operation, at: index, count: items.count)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: OperationRowHeightKey.self,
                                                   value: proxy.size.height)
                        }
                    )
                    .background {
                        if isLifted {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(.thickMaterial)
                                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                        }
                    }
                    .offset(y: ownsDrag ? reorder.yOffset(for: operation.id, at: index) : 0)
                    .zIndex(operation.id == reorder.draggingID ? 1 : 0)
                    // The lifted row follows the pointer, so it must not animate
                    .transaction { transaction in
                        if isLifted {
                            transaction.animation = nil
                        }
                    }
            }
        }
        .coordinateSpace(name: OperationReorderModel.listSpace)
        .onPreferenceChange(OperationRowHeightKey.self) { height in
            if height > 0 {
                reorder.rowHeight = height
            }
        }
    }

    private func operationRow(_ operation: OperationData, at index: Int, count: Int) -> some View {
        let isSelected = operation.id == selectedID

        let isChecked = !projectModel.uncheckedOperationIDs.contains(operation.id)

        return HStack(spacing: 6) {
            if isSending {
                Button {
                    toggleChecked(operation.id)
                } label: {
                    checkboxImage(state: isChecked ? .all : .none)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isChecked ? "Untick" : "Tick")
            }

            OperationIcon(kind: operation.options.kind, isRest: operation.options.isRest, size: 12)
                .foregroundStyle(isActive ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                .frame(width: 20)

            Text(operation.name)
                .font(.system(size: 12))
                .foregroundStyle(isActive ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            // The tool's diameter and where the operation ends, in two muted, right-aligned
            // columns under the header's "Ø mm" and "Z mm". The name gives way when narrow.
            Group {
                Text(Self.diameterText(of: operation))
                    .frame(width: Self.diameterWidth, alignment: .trailing)
                Text(Self.endZText(of: operation))
                    .frame(width: Self.depthWidth, alignment: .trailing)
            }
            .foregroundStyle(.tertiary)
            .monospacedDigit()
            .lineLimit(1)
            .help("Tool: \(operation.tool.name) · Ø\(Self.diameterText(of: operation)) · final Z \(Self.endZText(of: operation))")
        }
        .font(.system(size: 11))
        .lineLimit(1)
        // An unticked operation is left out of what gets sent
        .opacity(isSending && !isChecked ? 0.45 : 1)
        .inspectorListRow(isSelected: isSelected)
        // A small accent bar on the left edge of the selected row
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: 14)
                    .padding(.leading, 1)
            }
        }
        // The whole cell is the drag target and the select target. A tap and a drag on the
        // same view don't fight: the drag only starts after a few points of movement.
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect?(operation.id)
        }
        .gesture(dragGesture(for: operation, at: index, count: count))
        // On hover, a paper plane in the gutter at the far left sends just this operation. The
        // gutter is padded in for the hover area (so the pointer can reach the button) and
        // padded out again, so the layout doesn't change.
        .padding(.leading, Self.sendGutter)
        .overlay(alignment: .leading) {
            if hoveredID == operation.id && !isSending && reorder.draggingID == nil {
                Button {
                    send([operation])
                } label: {
                    Image(systemName: "paperplane")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: Self.sendGutter, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Send \(operation.name) to the controller")
            }
        }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside {
                hoveredID = operation.id
            } else if hoveredID == operation.id {
                hoveredID = nil
            }
        }
        .padding(.leading, -Self.sendGutter)
        .contextMenu {
            Button {
                onDuplicate?(operation.id)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Button {
                send([operation])
            } label: {
                Label("Send to controller", systemImage: "paperplane")
            }
            Divider()
            Button(role: .destructive) {
                onDelete?(operation.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private static func diameterText(of operation: OperationData) -> String {
        Double(operation.tool.toolDiameter).formatted(
            .number
            .precision(.fractionLength(0...3))
            .grouping(.never)
            .locale(Locale(identifier: "en_US_POSIX"))
        )
    }

    /// A counterbore keeps its depth apart from `endZ`, as a positive number below the top.
    private static func endZText(of operation: OperationData) -> String {
        let z = operation.options.kind == .counterbore
            ? -operation.options.counterboreDepth
            : operation.endZ
        // Depth below the top, so shown without the sign: "1.5"
        return number(z)
    }

    /// A real minus sign (U+2212) for negatives, so "−0.35" reads as a number next to "Z".
    private static func number(_ value: Double) -> String {
        value.formatted(
            .number
            .precision(.fractionLength(0...2))
            .grouping(.never)
            .locale(Locale(identifier: "en_US_POSIX"))
        )
        .replacingOccurrences(of: "-", with: "\u{2212}")
    }

    // MARK: - Reordering

    private func dragGesture(for operation: OperationData, at index: Int, count: Int) -> some Gesture {
        // Measured in the list's own space: the row moves under the pointer while it is
        // dragged, so a translation in the row's space would feed back into itself.
        DragGesture(minimumDistance: 4, coordinateSpace: .named(OperationReorderModel.listSpace))
            .onChanged { value in
                reorder.dragChanged(id: operation.id,
                                    index: index,
                                    translation: value.translation.height,
                                    count: count)
            }
            .onEnded { value in
                reorder.dragEnded(id: operation.id,
                                  translation: value.translation.height,
                                  count: count) { id, target in
                    onMove?(id, target)
                }
            }
    }
}

/// The height of an operation row, so the drag knows how far a slot is.
private struct OperationRowHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// A setup's orientation as a small picture: the stock seen from the machine's right (front of
/// the machine on the left, back on the right), with a bar on the side that faces up. It is drawn
/// from the angle, so a rotary index lands between the faces without a new asset.
struct SetupGlyph: View {

    /// Rotation of the stock about X (or Y: seen from the front), degrees (see `Setup.angle`).
    let angle: Double

    var body: some View {
        Canvas { context, size in
            let box = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
            context.stroke(Path(roundedRect: box, cornerRadius: 2), with: .color(.secondary), lineWidth: 1)

            // Where the up direction leaves the stock: Rx(θ)·ẑ = (0, −sin θ, cos θ) in (Y, Z), and Y is
            // to the right and Z up on screen.
            let radians = angle.inRadians
            let direction = CGPoint(x: -sin(radians), y: -cos(radians))   // screen y points down
            let half = box.width / 2
            let center = CGPoint(x: box.midX, y: box.midY)
            let rim = CGPoint(x: center.x + direction.x * half, y: center.y + direction.y * half)
            let along = CGPoint(x: -direction.y, y: direction.x)          // along the marked side
            var bar = Path()
            bar.move(to: CGPoint(x: rim.x - along.x * half * 0.7, y: rim.y - along.y * half * 0.7))
            bar.addLine(to: CGPoint(x: rim.x + along.x * half * 0.7, y: rim.y + along.y * half * 0.7))
            context.stroke(bar, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
    }
}

/// Same look as the Controller's "Refresh from CAM" button: prominent, with the refresh
/// icon, and a spinner while the program is being generated.
private struct PreviewInControllerButton: View {

    @ObservedObject var gCodeStore: GCodeStore
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            if gCodeStore.isGeneratingFromCAM {
                ProgressView().controlSize(.small)
            } else {
                Label {
                    Text("Send to controller")
                } icon: {
                    Image(systemName: "paperplane")
                        .foregroundStyle(Color.accentColor)
                }
                .font(.system(size: 12, weight: .medium))
            }
        }
        // Clearly an action, but not a push button: a soft accent wash behind the label
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.accentColor.opacity(isHovered ? 0.22 : 0.13), in: RoundedRectangle(cornerRadius: 6))
        .onHover { isHovered = $0 }
        .contentShape(Rectangle())
        .disabled(gCodeStore.isGeneratingFromCAM)
        .help("Generate all operations and open them in the Controller")
    }
}


fileprivate enum CheckState {
    case none, some, all
}

fileprivate func checkboxImage(state: CheckState) -> some View {
    Image(systemName: state == .all ? "checkmark.square.fill"
                      : state == .some ? "minus.square.fill" : "square")
        .font(.system(size: 14))
        .foregroundStyle(state == .none ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
}

/// The bottom of the Setups panel: the send-to-controller button; in send mode the select-all
/// checkbox, with Cancel and Send at the right. `operations` is every operation of the project.
struct OperationSendBar: View {

    @ObservedObject var projectModel: ProjectModel
    let operations: [OperationData]
    /// A muted line at the right of the button, e.g. "3 setups · 6 operations"
    var summary: String?

    private var isSending: Bool {
        projectModel.isChoosingOperationsToSend
    }

    /// The operations that are ticked. Everything is, until the user unticks it.
    private var checkedIDs: Set<UUID> {
        Set(operations.map(\.id)).subtracting(projectModel.uncheckedOperationIDs)
    }

    private var allCheckedState: CheckState {
        switch checkedIDs.count {
            case 0: return .none
            case operations.count: return .all
            default: return .some
        }
    }

    private func setAll(checked: Bool) {
        let ids = Set(operations.map(\.id))
        if checked {
            projectModel.uncheckedOperationIDs.subtract(ids)
        } else {
            projectModel.uncheckedOperationIDs.formUnion(ids)
        }
    }

    private func send(_ operations: [OperationData]) {
        projectModel.isChoosingOperationsToSend = false
        projectModel.saveIfNeeded()
        projectModel.previewInController(operations: operations)
    }

    var body: some View {
        HStack(spacing: 6) {
            if isSending {
                Button {
                    setAll(checked: checkedIDs.count != operations.count)
                } label: {
                    HStack(spacing: 6) {
                        checkboxImage(state: allCheckedState)
                        Text("All")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(checkedIDs.count == operations.count ? "Untick all" : "Tick all")

                Spacer(minLength: 4)

                Button("Cancel") {
                    projectModel.isChoosingOperationsToSend = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)

                Button("Send") {
                    send(operations.filter { checkedIDs.contains($0.id) })
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.small)
                .disabled(checkedIDs.isEmpty)
                .help(checkedIDs.isEmpty ? "Tick at least one operation" : "Send the ticked operations to the Controller")
            } else {
                PreviewInControllerButton(gCodeStore: projectModel.gCodeStore) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        projectModel.isChoosingOperationsToSend = true
                    }
                }

                Spacer(minLength: 4)

                if let summary {
                    Text(summary)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
    }
}
