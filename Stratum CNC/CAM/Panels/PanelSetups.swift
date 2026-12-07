//
//  PanelSetups.swift
//  Stratum CNC
//
//  The project's setups (stock orientations), a section of the project tree under the Objects.
//  A setup can use any combination of the objects (chosen in its details), so the list is flat:
//  the setups under the "Setups" row, each with its operations under it.
//

import SwiftUI
import StratumCAM
struct PanelSetups: View {

    /// An object a setup can cut: its id and the name shown for it.
    struct ObjectItem: Identifiable {
        let id: UUID
        let name: String
    }

    /// The objects that can have setups: everything except the fixtures.
    let objects: [ObjectItem]
    let setups: [Setup]
    var activeSetupID: UUID?
    /// The setup whose details are open: the only row that is highlighted. The active setup is
    /// marked by its "Active" tag, whatever else is selected (an operation, an object).
    var editingSetupID: UUID?
    /// How many operations each setup contains, by setup id
    var operationCounts: [UUID: Int] = [:]
    /// Every operation of the project: each setup lists its own under it.
    var operations: [OperationData] = []
    var selectedOperationID: UUID?
    /// Needed by the operation rows (ticking, sending) and the send bar
    var projectModel: ProjectModel?
    /// The "+" of a setup: adds an operation of the chosen operation to it.
    var onAddOperation: ((UUID, SC.MachiningOperation.Kind) -> Void)?
    var onSelectOperation: ((UUID) -> Void)?
    var onDeleteOperation: ((UUID) -> Void)?
    var onDuplicateOperation: ((UUID) -> Void)?
    var onMoveOperation: ((UUID, Int) -> Void)?
    /// Front, back, left and right need a 3D model.
    var sideFacesAvailable = false
    /// The selected 2D objects that can be combined into one setup.
    var combinableSelection: [UUID] = []

    var onSelectSetup: ((UUID) -> Void)?
    /// The pencil / "Edit…": opens the setup's details.
    var onEditSetup: ((UUID) -> Void)?
    /// A new setup on a face; the object is nil for one that includes every object.
    var onAddSetup: ((UUID?, SetupFace, SetupAxis?) -> Void)?
    var onRenameSetup: ((UUID, String) -> Void)?
    var onDeleteSetup: ((UUID) -> Void)?
    /// "Duplicate Setup": a copy with its operations, to be given another stock.
    var onDuplicateSetup: ((UUID) -> Void)?
    /// "Combine into one setup": a new setup on a face that includes all the given objects.
    var onAddCombinedSetup: (([UUID], SetupFace, SetupAxis?) -> Void)?
    /// Context menu: a new setup on a face, on the same objects as the given setup.
    var onAddSetupLike: ((UUID, SetupFace, SetupAxis?) -> Void)?
    /// Adds the setup on the opposite face, sharing the stock (see `Setup.oppositeID`).
    /// The axis is the one the part is flipped on, when the opposite face is the bottom.
    var onAddOppositeSetup: ((UUID, SetupAxis?) -> Void)?

    /// Drawn as a section of `PanelProject`: no card of its own, and no send bar (the project's footer has it).
    var embedded = false

    /// Collapsed, the panel is one line (title and count). Clicking it opens the list.
    @State private var isExpanded = true
    @State private var renamingSetupID: UUID?
    @State private var renameText = ""
    /// The setups whose operations are listed under them
    @State private var expandedSetupIDs: Set<UUID> = []
    /// The setup whose "+" is open, to choose the operation of the new operation
    @State private var choosingOperationFor: UUID?
    /// The setup row under the pointer, which shows its pencil
    @State private var hoveredSetupID: UUID?
    /// The "Setups" header is under the pointer, which shows its +
    @State private var isHeaderHovered = false

    /// The horizontal padding of a list row (`inspectorListRow`).
    private static let rowInset: CGFloat = 6
    /// How far the rows sit in from the section header (the chevron's width)
    private static let indent: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if isExpanded {
                list
                    .padding(.top, 4)

                if !embedded, let projectModel, !operations.isEmpty {
                    Divider()
                        .padding(.vertical, 8)

                    OperationSendBar(projectModel: projectModel, operations: operations)
                }
            }
        }
        .onAppear {
            if let activeSetupID {
                expandedSetupIDs.insert(activeSetupID)
            }
        }
        // Choosing a setup (or opening an operation, which makes its setup the active one) shows its operations
        .onChange(of: activeSetupID) { _, id in
            if let id {
                expandedSetupIDs.insert(id)
            }
        }
        .modifier(PanelCardChrome(isCard: !embedded))
        .alert("Rename Setup", isPresented: Binding(get: { renamingSetupID != nil },
                                                    set: { if !$0 { renamingSetupID = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                if let id = renamingSetupID {
                    onRenameSetup?(id, renameText)
                }
                renamingSetupID = nil
            }
            Button("Cancel", role: .cancel) {
                renamingSetupID = nil
            }
        }
    }

    // MARK: - Header

    /// The chevron, the title and how many setups there are; the + is at the top right.
    private var header: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    InspectorChevron(isExpanded: isExpanded)

                    Text("Setups")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)

                    if !setups.isEmpty {
                        Text("\(setups.count)")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Hide setups" : "Show setups")

            addMenu
                // Only while the header is hovered; it keeps its place so the row doesn't shift
                .opacity(isHeaderHovered ? 1 : 0)
                .allowsHitTesting(isHeaderHovered)
        }
        .contentShape(Rectangle())
        .onHover { isHeaderHovered = $0 }
    }

    /// The + at the top right: a new setup, for one object or for all of them.
    private var addMenu: some View {
        Menu {
            if objects.count <= 1 {
                faceMenu(title: "Add New Setup", systemImage: "plus.square.on.square") { face, axis in
                    onAddSetup?(objects.first?.id, face, axis)
                }
            } else {
                ForEach(objects) { object in
                    faceMenu(title: "Add New Setup for \(object.name)", systemImage: "plus.square.on.square") { face, axis in
                        onAddSetup?(object.id, face, axis)
                    }
                }
                faceMenu(title: "Add New Setup for All Objects", systemImage: "square.on.square") { face, axis in
                    onAddSetup?(nil, face, axis)
                }
            }
            if combinableSelection.count >= 2 {
                Divider()
                faceMenu(title: "Combine \(combinableSelection.count) Selected into One Setup",
                         systemImage: "square.on.square") { face, axis in
                    onAddCombinedSetup?(combinableSelection, face, axis)
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .medium))
                .padding(3)
        }
        .stBorderlessMenuStyle()
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("Add a setup")
    }

    // MARK: - List

    @ViewBuilder
    private var list: some View {
        if setups.isEmpty {
            Text("No setups")
                .foregroundStyle(.secondary)
                .font(.system(size: 12))
                .padding(.vertical, 2)
                .padding(.leading, Self.indent)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(setupGroups, id: \.first?.id) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(group) { setup in
                            setupRow(setup)
                        }
                    }
                    // Opposite faces share a stock: a line at the level of the section's chevron joins them
                    .overlay(alignment: .leading) {
                        if group.count > 1 {
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(width: 2)
                                .padding(.vertical, 3)
                                .offset(x: -(Self.indent - Self.rowInset) + 4)
                        }
                    }
                }
            }
            // Rows pad their content by 6: grow them outward by as much, then indent
            // them under the header's chevron
            .padding(.leading, Self.indent - Self.rowInset)
            .padding(.trailing, -Self.rowInset)
        }
    }

    /// The setups in list order, with each pair of opposite faces next to each other
    /// whatever the order they were created in.
    private var setupGroups: [[Setup]] {
        var placed = Set<UUID>()
        var groups: [[Setup]] = []
        for setup in setups where !placed.contains(setup.id) {
            placed.insert(setup.id)
            var group = [setup]
            // The linked partner first; otherwise the opposite face with the same objects
            let objectIDs = Set(setup.items.map(\.objectID))
            let linked = setups.first(where: { !placed.contains($0.id)
                                                && ($0.id == setup.oppositeID || $0.oppositeID == setup.id) })
            let sameObjects = setups.first(where: { other in
                !placed.contains(other.id)
                    && setup.face != nil
                    && other.face == setup.face?.opposite
                    && Set(other.items.map(\.objectID)) == objectIDs
            })
            if let partner = linked ?? sameObjects {
                placed.insert(partner.id)
                group.append(partner)
            }
            groups.append(group)
        }
        return groups
    }

    /// The operations of a setup. One without a setup, or whose setup is gone, belongs to the first.
    private func operations(of setup: Setup) -> [OperationData] {
        let known = Set(setups.map(\.id))
        let first = setups.first?.id
        return operations.filter { operation in
            (operation.setupID.flatMap { known.contains($0) ? $0 : nil } ?? first) == setup.id
        }
    }

    /// While choosing what to send only the active setup is open (only its operations can be sent),
    /// so its checkboxes are all in view and the other setups stay closed.
    private func isOpen(_ setup: Setup) -> Bool {
        if projectModel?.isChoosingOperationsToSend ?? false {
            return setup.id == activeSetupID
        }
        return expandedSetupIDs.contains(setup.id)
    }

    /// A setup: its row, and under it (when open) its operations.
    private func setupRow(_ setup: Setup) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            setupHeader(setup)
            if isOpen(setup), let projectModel {
                SetupOperations(projectModel: projectModel,
                               operations: operations(of: setup),
                               selectedID: selectedOperationID,
                               isActive: setup.id == activeSetupID,
                               onSelect: onSelectOperation,
                               onDelete: onDeleteOperation,
                               onDuplicate: onDuplicateOperation,
                               onMove: onMoveOperation)
                    .padding(.leading, 12)
            }
        }
    }

    /// The pencil and the + only show on the row under the pointer, or while the
    /// operation picker is open, so a list of setups isn't a column of buttons.
    private func showsRowActions(_ setup: Setup) -> Bool {
        hoveredSetupID == setup.id || choosingOperationFor == setup.id
    }


    private func setupHeader(_ setup: Setup) -> some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if expandedSetupIDs.contains(setup.id) {
                        expandedSetupIDs.remove(setup.id)
                    } else {
                        expandedSetupIDs.insert(setup.id)
                    }
                }
            } label: {
                InspectorChevron(isExpanded: isOpen(setup))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(projectModel?.isChoosingOperationsToSend ?? false)
            .help(isOpen(setup) ? "Hide operations" : "Show operations")

            Button {
                onSelectSetup?(setup.id)
            } label: {
                HStack(spacing: 6) {
                    // The stock as a cube with the face the setup cuts filled
                    SetupFaceIcon(face: setup.face)
                        .frame(width: 14, height: 14)
                        .foregroundStyle(Color.accentColor)
                    // Only the active setup reads as such; the others recede
                    Text(setup.name)
                        .font(.system(size: 12, weight: setup.id == activeSetupID ? .medium : .regular))
                        .foregroundStyle(setup.id == activeSetupID ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let count = operationCounts[setup.id], count > 0 {
                        Text(count == 1 ? "1 op" : "\(count) ops")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .fixedSize()
                            .help(count == 1 ? "1 operation" : "\(count) operations")
                    }
                    // The setup that new operations go to: a tag, as the selected row is already highlighted.
                    // It stays when an object is selected instead, and only the highlight goes.
                    if setup.id == activeSetupID {
                        Text("Active")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                            .fixedSize()
                            .help("Active setup: new operations go here")
                    }
                    Spacer(minLength: 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Double click: the same as the pencil
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                onEditSetup?(setup.id)
            })

            // The pencil and the + take the place of the count at the right only while the row is
            // hovered: the count then moves left, next to the name.
            if showsRowActions(setup) {
                Button {
                    onEditSetup?(setup.id)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .medium))
                        .padding(2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Edit \(setup.name)")
            }
            // The active setup always shows its +, the others only while hovered
            if showsRowActions(setup) || setup.id == activeSetupID {
                addOperationButton(for: setup)
            }
        }
        .inspectorListRow(isSelected: setup.id == editingSetupID && selectedOperationID == nil)
        .onHover { inside in
            if inside {
                hoveredSetupID = setup.id
            } else if hoveredSetupID == setup.id {
                hoveredSetupID = nil
            }
        }
        .contextMenu {
            setupContextMenu(setup)
        }
    }

    private func addOperationButton(for setup: Setup) -> some View {
        Button {
            choosingOperationFor = setup.id
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .medium))
                .padding(2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .disabled(onAddOperation == nil || (projectModel?.isChoosingOperationsToSend ?? false))
        .help("Add an operation to \(setup.name)")
        .popover(isPresented: Binding(get: { choosingOperationFor == setup.id },
                                      set: { if !$0 { choosingOperationFor = nil } }),
                 attachmentAnchor: .rect(.bounds), arrowEdge: .leading) {
            OperationGridPickerTwoColumns(selected: nil) { kind in
                choosingOperationFor = nil
                expandedSetupIDs.insert(setup.id)
                onAddOperation?(setup.id, kind)
            }
        }
    }

    @ViewBuilder
    private func setupContextMenu(_ setup: Setup) -> some View {
            Button {
                onEditSetup?(setup.id)
            } label: {
                Label("Edit…", systemImage: "slider.horizontal.3")
            }
            Button {
                onDuplicateSetup?(setup.id)
            } label: {
                Label("Duplicate Setup", systemImage: "plus.square.on.square")
            }
            if let opposite = setup.face?.opposite, !opposite.isSide || sideFacesAvailable {
                let hasPartner = setups.contains { $0.id == setup.oppositeID }
                if opposite.hasChoiceOfAxis {
                    // The bottom: the part can be turned over about X or about Y
                    Menu {
                        ForEach(SetupAxis.allCases, id: \.self) { axis in
                            Button("Flip on \(axis.title)") {
                                onAddOppositeSetup?(setup.id, axis)
                            }
                        }
                    } label: {
                        Label("Add \(opposite.title) Setup (same stock)", systemImage: "arrow.up.arrow.down.square")
                    }
                    .disabled(hasPartner)
                } else {
                    Button {
                        onAddOppositeSetup?(setup.id, nil)
                    } label: {
                        Label("Add \(opposite.title) Setup (same stock)", systemImage: "arrow.up.arrow.down.square")
                    }
                    .disabled(hasPartner)
                }
            }
            faceMenu(title: "Add Setup on Same Objects", systemImage: "plus.square.on.square") { face, axis in
                onAddSetupLike?(setup.id, face, axis)
            }
            Divider()
            Button(role: .destructive) {
                onDeleteSetup?(setup.id)
            } label: {
                Label("Delete Setup", systemImage: "trash")
            }
            .disabled(setups.count <= 1)
    }

    // MARK: - Faces

    /// What a "new setup" menu offers: each face, with the bottom split in two by the axis it is flipped on.
    private var setupFaceChoices: [(id: String, title: String, face: SetupFace, axis: SetupAxis?)] {
        var choices: [(id: String, title: String, face: SetupFace, axis: SetupAxis?)] = []
        for face in SetupFace.allCases where !face.isSide || sideFacesAvailable {
            if face.hasChoiceOfAxis {
                for axis in SetupAxis.allCases {
                    choices.append((id: "\(face.rawValue)-\(axis.rawValue)",
                                    title: "\(face.title) (flip on \(axis.title))",
                                    face: face, axis: axis))
                }
            } else {
                choices.append((id: "\(face.rawValue)", title: face.title, face: face, axis: nil))
            }
        }
        return choices
    }

    /// A submenu with a face to pick.
    private func faceMenu(title: String,
                          systemImage: String,
                          pick: @escaping (SetupFace, SetupAxis?) -> Void) -> some View {
        Menu {
            ForEach(setupFaceChoices, id: \.id) { choice in
                Button(choice.title) {
                    pick(choice.face, choice.axis)
                }
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
    }
}

/// An isometric cube with one face filled solid and the other two visible faces faint.
/// Top, Front and Right are seen from above; Bottom, Left and Back from below, so each
/// of the six faces has its own icon. A setup that isn't on a plain face gets the top.
private struct SetupFaceIcon: View {

    let face: SetupFace?

    /// Which of the three visible quads is filled: 0 = upper, 1 = left, 2 = right.
    private var filledQuad: Int {
        switch face {
            case .front, .left:  return 1
            case .right, .back:  return 2
            default:             return 0
        }
    }

    private var seenFromBelow: Bool {
        switch face {
            case .bottom, .left, .back: return true
            default:                    return false
        }
    }

    var body: some View {
        Canvas { context, size in
            let r = min(size.width, size.height) / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let dx = r * 0.866
            let dy = r * 0.5
            let top = CGPoint(x: c.x, y: c.y - r)
            let upRight = CGPoint(x: c.x + dx, y: c.y - dy)
            let lowRight = CGPoint(x: c.x + dx, y: c.y + dy)
            let bottom = CGPoint(x: c.x, y: c.y + r)
            let lowLeft = CGPoint(x: c.x - dx, y: c.y + dy)
            let upLeft = CGPoint(x: c.x - dx, y: c.y - dy)
            let quads = [[top, upRight, c, upLeft],
                         [upLeft, c, bottom, lowLeft],
                         [c, upRight, lowRight, bottom]]
            for (index, points) in quads.enumerated() {
                var path = Path()
                // Seen from below the cube is mirrored vertically
                let mapped = points.map { seenFromBelow ? CGPoint(x: $0.x, y: size.height - $0.y) : $0 }
                path.addLines(mapped)
                path.closeSubpath()
                context.opacity = index == filledQuad ? 1 : 0.3; context.fill(path, with: .foreground)
            }
        }
    }
}
