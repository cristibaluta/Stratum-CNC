//
//  CAMView.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 24.08.2026.
//

import SwiftUI

// The main view of the CAM screen.
// It holds the objects to model and the list of operations
// You can access also the tools lib and stocks lib from the toolbar

/*
- CAMView                                     <- the only place that talks to both CAMModel and ProjectModel;
                                                  funnels values that both sides need to agree on
                                                  (stock visibility) so no other view has to know about both.
    - CAMModel
        - D2_CanvasState (single source of truth for the canvas: objects,
          selection, stock render state, live zoom — everything the
          inspector, material panel and canvas all read from and write to)
    - ProjectModel (ProjectData)               <- persisted project data
    - CAM_Metal_View                           <- canvas (Metal), always the free 3D camera; shapes sit flat at z0
        - CAMSceneModel (D2_CanvasState -> [RenderObject] via D2_RenderObjectBuilder)
        - MetalCanvasView
    - CAMLayersOverlay                         <- legend over the canvas, bottom-left (shapes, model, stock, toolpaths, anchor, axes): show / hide, plus Z0 projections; the toolpaths row is the All toolpaths switch
    - ObjectsInspectorView                     <- reads/writes D2_CanvasState via CAMModel.canvasState
    - PanelSetupDetails                         <- the selected setup's object and stock (CAMModel.activeStock) + the shared isStockVisible flag
    - OperationListView                         <- left, under the objects panel: select / show-hide / delete operations
    - OperationCellView                         <- right, under the material panel: only while an operation is selected
*/
struct CAMView: View {

    @ObservedObject var appModel: AppModel
    @ObservedObject var camModel: CAMModel
    @ObservedObject var projectModel: ProjectModel
    @State private var fileError: String?
    /// Bumped by the fit button to frame the whole scene again.
    @State private var fitRequest = 0
    /// The setup whose details are open (its pencil or "Edit…"); nil when none is.
    @State private var editingSetupID: UUID?
    /// The object whose properties are open (its pencil or "Edit…"); nil when none is.
    @State private var editingObjectID: UUID?
    /// How tall the legend (bottom-left) is right now; the left panels' scroll stops above it.
    @State private var legendHeight: CGFloat = 0
    /// The height of the right-hand panels' content, so their scroll view is no taller than that
    @State private var rightPanelsContentHeight: CGFloat = .infinity
    /// Fixed widths of the panels over the canvas (each includes its 16 pt of padding), so a fit
    /// can centre the model in the free area between them without measuring anything.
    private enum PanelWidth {
        /// The project panel, top-left (its content is 260 wide)
        static let project: CGFloat = 292
        /// The setup details and the object properties, top-right
        static let details: CGFloat = 292 + 32
        /// The operation settings, top-right
        static let operationSettings: CGFloat = 320 + 32
        /// The toolpath preview, left of the settings, and the gap between them
        static let toolpathPreview: CGFloat = 260
        static let gap: CGFloat = 8
    }

    /// What the panels cover on the right: the stock/setup/object panel, or the operation's
    /// preview and settings.
    private var rightPanelsWidth: CGFloat {
        selectedOperation == nil
            ? PanelWidth.details
            : PanelWidth.toolpathPreview + PanelWidth.gap + PanelWidth.operationSettings
    }

    /// The mouse-icon button opens the Settings window on its Canvas tab, which
    /// edits the same `CanvasInputSettings.shared` as the controller's canvas —
    /// see `CanvasControlsSettingsView`'s doc comment.
    @Environment(\.stOpenSettings) private var openSettings

    var body: some View {
        let _ = Self._printChanges()
        Group {
            if camModel.canvasState.objects.isEmpty && camModel.stepWorkspace.sources.isEmpty {
                emptyView
            } else {
                camView
            }
        }
        .onAppear {
            camModel.ensureDefaultSetups()
        }
        // Selecting an object (list or canvas) ends the active setup
        .onChange(of: !camModel.canvasState.selectedObjectIDs.isEmpty || camModel.stepWorkspace.selectedModelID != nil) { _, hasSelection in
            if hasSelection, camModel.isSetupSelected {
                camModel.isSetupSelected = false
            }
        }
        // Selecting an object or a body on the canvas opens its properties, like a click in the list
        .onChange(of: camModel.canvasState.selectedObjectIDs) { _, _ in
            openPropertiesOfSelection()
        }
        .onChange(of: camModel.stepWorkspace.selectedModelID) { _, _ in
            openPropertiesOfSelection()
        }
        // Clicking empty canvas deselects: the properties panel closes with it
        .onChange(of: camModel.canvasState.selectedObjectIDs.isEmpty && camModel.stepWorkspace.selectedModelID == nil) { _, isEmpty in
            if isEmpty {
                editingObjectID = nil
            }
        }
        .onChange(of: camModel.projectObjects.map(\.id)) { _, _ in
            camModel.ensureDefaultSetups()
        }
        .alert("File operation failed", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
            Button("OK", role: .cancel) { fileError = nil }
        } message: {
            Text(fileError ?? "")
        }
        .fileImporter(isPresented: $camModel.showingFilePicker,
                      allowedContentTypes: camModel.supportedFiles,
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    guard url.startAccessingSecurityScopedResource() else {
                        fileError = "Could not access \(url.lastPathComponent)"
                        return
                    }
                    defer {
                        url.stopAccessingSecurityScopedResource()
                    }
                    // Imports asset to project directory
                    do {
                        let asset = try projectModel.importAsset(from: url)
                        if ProjectModel.isSTEPAsset(asset.name) {
                            try projectModel.loadSTEPAsset(asset, generatePreview: true)
                        } else {
                            let url = projectModel.paths.assetsDirectory.appendingPathComponent(asset.name)
                            if url.pathExtension.lowercased() == "stl" {
                                camModel.loadAndParseFileAt(url, onSTEPFinished: {
                                    let scenes = camModel.stepWorkspace.sources.compactMap {
                                        camModel.stepWorkspace.documents[$0.id]
                                    }
                                    projectModel.updatePreview(from: scenes)
                                })
                            } else {
                                camModel.loadAndParseFileAt(url)
                                projectModel.updatePreview(from: camModel.canvasState.objects)
                            }
                        }
                    } catch {
                        fileError = String(describing: error)
                    }
                }

            case .failure(let error):
                fileError = String(describing: error)
            }
        }
    }

    /// There is a STEP model in the project.
    private var hasSTEP: Bool {
        !camModel.stepWorkspace.sources.isEmpty
    }

    /// Stock visibility is UI state only (never saved): D2_CanvasState is its source of truth.
    private var stockVisibleBinding: Binding<Bool> {
        Binding(
            get: { camModel.canvasState.isStockVisible },
            set: { camModel.canvasState.isStockVisible = $0 }
        )
    }

    private var emptyView: some View {
        VStack(spacing: 20) {
            Text("No model to work with yet")
                .font(.headline)
            HStack(spacing: 16) {
                startOption(title: "Design a new model",
                            detail: "Draw it in 2D CAD",
                            symbol: "pencil.and.ruler") {
                    projectModel.workspace = .design
                }
                startOption(title: "Import from file",
                            detail: "STEP, SVG, DXF, Gerber (zipped)",
                            symbol: "square.and.arrow.down") {
                    camModel.showingFilePicker = true
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One of the two ways to start, as a large button.
    private func startOption(title: String,
                             detail: String,
                             symbol: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 32))
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 220, height: 140)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private var camView: some View {
        ZStack {
            CAM_Metal_View(canvasState: camModel.canvasState,
                           zoomModel: camModel.canvasZoomModel,
                           stepWorkspace: camModel.stepWorkspace,
                           startsTopDown: !hasSTEP,
                           partFrame: camModel.activeSetupFrame,
                           addOperationShapeCount: camModel.shapesForNewOperation.count,
                           canAddOperationFromEdges: camModel.selectedOperationID == nil,
                           fitRequest: fitRequest,
                           fitInsets: CanvasFitInsets(left: PanelWidth.project, right: rightPanelsWidth,
                                                      top: 16, bottom: 16),
                           skipsFlip: { camModel.skipsFlipAnimation },
                           // A selected 2D object wins, like in the objects list
                           selectedStepModelID: camModel.canvasState.selectedObjectIDs.isEmpty
                               ? camModel.stepWorkspace.selectedModelID : nil,
                           selectedStepBody: camModel.canvasState.selectedObjectIDs.isEmpty
                               ? camModel.stepWorkspace.selectedModelID.flatMap { camModel.stepWorkspace.body(ofModel: $0) }
                               : nil,
                           onMoveStepModel: { id, dx, dy in
                               var position = camModel.stepWorkspace.position(of: id)
                               position.x += Float(dx)
                               position.y += Float(dy)
                               camModel.setStepPosition(position, for: id)
                           },
                           onDeselectStepModel: {
                               camModel.stepWorkspace.selectedModelID = nil
                           },
                           onEmptyDoubleClick: {
                               // Closes the open operation's details, like its Done button
                               guard camModel.selectedOperationID != nil else {
                                   return
                               }
                               projectModel.saveIfNeeded()
                               withAnimation(.easeOut(duration: 0.15)) {
                                   camModel.selectedOperationID = nil
                               }
                           },
                           onAddOperation: {
                               withAnimation(.easeOut(duration: 0.15)) {
                                   camModel.addOperationFromSelection()
                               }
                           },
                           onAddStepOperation: { kind in
                               withAnimation(.easeOut(duration: 0.15)) {
                                   camModel.addOperationFromSelection(kind: kind)
                               }
                           })
                .id(ObjectIdentifier(camModel.canvasState))

            // Centered at the bottom of the canvas, above everything else.
            VStack {
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        fitRequest &+= 1
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.bordered)
                    .help("Fit to view")

                    CanvasZoomButton(zoomModel: camModel.canvasZoomModel)

                    // The options are shared by every file on the canvas
                    let stepScenes = camModel.stepWorkspace.loadedScenes
                    if let primary = stepScenes.first(where: \.hasSurfaces) ?? stepScenes.first {
                        STEPDisplayOptionsButton(scene: primary,
                                                 others: stepScenes.filter { $0 !== primary })
                    }

                    Button {
                        SettingsTab.canvas.select()
                        openSettings()
                    } label: {
                        Image(systemName: "computermouse")
                    }
                    .buttonStyle(.bordered)
                    .help("Mouse Controls")
                }
                .padding(.bottom, 16)
            }

            // Align inspector to top-left
            // Align materials and operations to top-right
            HStack(alignment: .top) {
                // Scrolls when the two panels are taller than the room above the legend, which
                // stays where it is (bottom-left): the scroll view ends right over it.
                FittingScrollView {
                    PanelProject {
                        inspectorPanel
                        Divider()
                            .padding(.vertical, 8)
                        setupsPanel
                    } footer: {
                        if !camModel.operations.isEmpty {
                            Divider()
                                .padding(.vertical, 8)
                            // Sending is for the active setup: picking only offers its operations
                            OperationSendBar(projectModel: projectModel,
                                            operations: activeSetupOperations,
                                            summary: projectSummary)
                        }
                    }
                    .frame(width: PanelWidth.project - 32)
                    .padding(16)
                }
                .frame(width: PanelWidth.project)
                // The legend's own bottom margin (16) and its height
                .padding(.bottom, legendHeight + 16)
                .frame(maxHeight: .infinity, alignment: .top)
                Spacer()
//                    VStack {
//                        CanvasZoomToolbar(viewModel: camModel)
//                        Spacer()
//                    }
                Spacer()
                // The scroll view takes the whole height it is given, so it is only there while
                // an operation's settings are open (the column can then be taller than the window).
                // Without it the stock panel is all there is, and the empty space under it
                // passes clicks and scrolls to the canvas.
                // Everything on the right, measured as one: what the fit leaves free on that side
                // is the width of all of it (the operation's preview and settings too, not just
                // the stock panel).
                HStack(alignment: .top) {
                    if let operation = selectedOperation {
                        // The preview is not part of the scrolling column: always in view, top-left
                        // of the settings, so a change can be checked without scrolling to it.
                        toolpathPreviewPanel(for: operation)
                            .frame(width: PanelWidth.toolpathPreview)
                            .padding(.top, 16)
                            .frame(maxHeight: .infinity, alignment: .top)
                        // As tall as the panels are, up to the window's height. A scroll view takes
                        // the clicks on all of its area, so one taller than its content would
                        // cover the orientation cube in the bottom-right corner for nothing.
                        ScrollView(.vertical, showsIndicators: true) {
                            rightPanels
                                .onGeometryChange(for: CGFloat.self) {
                                    $0.size.height
                                } action: {
                                    rightPanelsContentHeight = $0
                                }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(maxHeight: rightPanelsContentHeight, alignment: .top)
                        .frame(maxHeight: .infinity, alignment: .top)
                    } else {
                        rightPanels
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }

            // The canvas's objects list (and the Z0 projections option): only what this
            // project's canvas has. Floats at the canvas's bottom-left.
            VStack {
                Spacer()
                HStack {
                    CAMLayersOverlay(canvasState: camModel.canvasState,
                                     workspace: camModel.stepWorkspace,
                                     isStockVisible: stockVisibleBinding,
                                     showsAllToolpaths: $camModel.showsAllToolpaths,
                                     hasOperations: !camModel.operations.isEmpty)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        legendHeight = $0
                    }
                    Spacer()
                }
            }
            .padding(16)
        }
    }

    /// The selected setup's details (its object, stock and fixtures) or the selected object's placement,
    /// and the selected operation's settings under it.
    private var rightPanels: some View {
        VStack(alignment: .trailing, spacing: 16) {
            // One selection at a time: a setup shows its object, stock and fixtures, an object its face up, position, size
            if let setup = camModel.setups.first(where: { $0.id == editingSetupID }), selectedOperation == nil {
                let projectStock = camModel.projectStock(for: setup)
                PanelSetupDetails(setup: setup,
                                  objects: setupObjects,
                                  stocks: camModel.stocks,
                                  setupCounts: camModel.setupCountsByStock,
                                  projectStock: projectStock,
                                  // Editing it gives this setup a stock of its own when others share it
                                  stock: Binding(get: { camModel.projectStock(for: setup).stock },
                                                 set: { camModel.updateStock(ofSetup: setup.id, to: $0) }),
                                  isStockVisible: stockVisibleBinding,
                                  stocksStore: appModel.stocksStore,
                                  warning: camModel.activeStockWarning,
                                  onSetObjects: { ids in
                                      // Choosing the objects by hand makes it a plain setup, no longer a group's
                                      camModel.setSetupGroup(setup.id, to: nil)
                                      camModel.setSetupObjects(setup.id, to: ids)
                                  },
                                  placements: camModel.setupObjectPlacements(for: setup),
                                  oppositeName: setup.oppositeID.flatMap { partnerID in
                                      camModel.setups.first { $0.id == partnerID }?.name
                                  },
                                  onSetCoordinate: { objectID, field, value in
                                      camModel.setSetupObjectCoordinate(field, to: value, for: objectID, inSetup: setup.id)
                                  },
                                  onSnapZ: { objectID, anchor in
                                      camModel.snapSetupObjectZ(anchor, for: objectID, inSetup: setup.id)
                                  },
                                  onResetPlacement: { objectID in
                                      camModel.resetSetupObjectPosition(objectID, inSetup: setup.id)
                                  },
                                  onSelectStock: { id in
                                      camModel.assignStock(id, to: setup.id)
                                  },
                                  onNewStock: {
                                      camModel.addStock(projectStock.stock, fixtures: projectStock.fixtures, for: setup.id)
                                  },
                                  onPickLibraryStock: { stock in
                                      camModel.useLibraryStock(stock, for: setup.id)
                                  },
                                  onRemoveUnusedStocks: {
                                      camModel.removeUnusedStocks()
                                  },
                                  onSetUsesFixtures: { uses in
                                      camModel.setSetupUsesFixtures(setup.id, uses)
                                  },
                                  onFixtureChanged: { fixtureID, diameter, offset in
                                      camModel.setAlignmentPins(stockID: projectStock.id, fixtureID: fixtureID,
                                                                diameter: diameter, offset: offset)
                                  },
                                  onRemoveFixtures: {
                                      camModel.removeFixtures(from: projectStock.id)
                                  },
                                  onDone: {
                                       editingSetupID = nil
                                   },
                                  onRename: { name in
                                      camModel.renameSetup(setup.id, to: name)
                                  })
                .frame(width: PanelWidth.details - 32)
            } else if editingObjectID != nil, selectedOperation == nil {
                objectPropertiesPanel
            }
            // Only while an operation is selected in the list
            if let operation = selectedOperation {
                operationSettingsPanel(for: operation)
                .transition(.opacity)
                .frame(width: PanelWidth.operationSettings - 32)
            }
        }
        .padding(16)
    }

    /// The operations of the active setup: the only ones that can be sent to the controller.
    private var activeSetupOperations: [OperationData] {
        camModel.operations.filter { camModel.setup(for: $0).id == camModel.activeSetupID }
    }

    /// "6 operations", under the send button: what can be sent (the active setup's)
    private var projectSummary: String {
        let count = activeSetupOperations.count
        return "\(count) \(count == 1 ? "operation" : "operations")"
    }

    /// The imported objects a setup can cut: everything except the fixtures.
    private var setupObjects: [PanelSetups.ObjectItem] {
        camModel.canvasState.objects.filter { !$0.isParametric }.map { PanelSetups.ObjectItem(id: $0.id, name: $0.name) }
            + stepModelItems.map { PanelSetups.ObjectItem(id: $0.id, name: $0.name) }
    }

    /// Opens the properties panel for what is selected: the one 2D object, or the STEP body or file
    /// when no 2D object is. Several objects selected together (to combine them) open nothing.
    private func openPropertiesOfSelection() {
        let objects = camModel.canvasState.selectedObjectIDs
        if objects.count == 1, let id = objects.first {
            editingSetupID = nil
            editingObjectID = id
        } else if objects.isEmpty, let model = camModel.stepWorkspace.selectedModelID {
            editingSetupID = nil
            editingObjectID = model
        }
    }

    /// The objects, their setups and the STEP models, in the list on the left.
    private var inspectorPanel: some View {
        // The list shows the canvas's selection (several objects can be selected to combine them)
        let realSelection = camModel.canvasState.selectedObjectIDs
        return PanelObjectsInspector(
            elements: camModel.canvasState.objects,
            selectedIDs: realSelection,
            onSelectionChanged: { id, extend in
                editingObjectID = nil
                camModel.stepWorkspace.selectedModelID = nil
                if extend {
                    camModel.canvasState.toggleObjectSelection(id)
                } else if camModel.canvasState.selectedObjectIDs == [id] {
                    // Clicking the selected object again deselects it
                    camModel.canvasState.clearSelection()
                } else {
                    camModel.canvasState.selectObject(id)
                }
            },
            onToggleVisibility: { id in
                camModel.canvasState.toggleObjectVisibility(id)
            },
            onAddNew: {
                camModel.showingFilePicker = true
            },
            embedded: true,
            onDelete: { id in
                camModel.canvasState.removeObject(id)
            },
            onGeneratePreview: { id in
                // Just this object, even while it is hidden on the canvas
                guard let object = camModel.canvasState.object(withID: id) else {
                    return
                }
                projectModel.updatePreview(from: [object], ignoringVisibility: true)
            },
            stepModels: stepModelItems,
            // A selected 2D object wins: the model's fields only show when none is selected.
            selectedStepModelID: camModel.canvasState.selectedObjectIDs.isEmpty ? camModel.stepWorkspace.selectedModelID : nil,
            onSelectStepModel: { id in
                editingObjectID = nil
                camModel.canvasState.clearSelection()
                if camModel.stepWorkspace.selectedModelID == id {
                    // Clicking the selected model again deselects it
                    camModel.stepWorkspace.selectedModelID = nil
                } else {
                    camModel.stepWorkspace.select(model: id)
                }
            },
            onToggleStepModelVisibility: { id in
                camModel.stepWorkspace.toggleVisibility(of: id)
            },
            onDeleteStepModel: { id in
                do {
                    try projectModel.removeSTEPModel(id)
                }
                catch {
                    fileError = String(describing: error)
                }
            },
            onEditGroup: { sourceID in
                // All the bodies of the file are selected together: the panel edits them as one
                editingSetupID = nil
                camModel.selectedOperationID = nil
                if let first = camModel.stepWorkspace.groupBodies(ofModel: sourceID).first {
                    camModel.focusObject(first)
                }
                camModel.canvasState.clearSelection()
                camModel.stepWorkspace.select(model: sourceID)
                editingObjectID = sourceID
            },
            focusedObjectID: camModel.focusedObjectID,
            onSelectObject: { id in
                // Selecting an object or a body opens its properties
                editingSetupID = nil
                let focusChanges = id != camModel.focusedObjectID
                if focusChanges {
                    camModel.skipsFlipAnimation = true
                    DispatchQueue.main.async { camModel.skipsFlipAnimation = false }
                }
                camModel.focusObject(id)
                if camModel.canvasState.object(withID: id) != nil {
                    camModel.stepWorkspace.selectedModelID = nil
                    camModel.canvasState.selectObject(id)
                } else {
                    camModel.canvasState.clearSelection()
                    camModel.stepWorkspace.select(model: id)
                }
                editingObjectID = id
            },
            onEditObject: { id in
                editingSetupID = nil
                let focusChanges = id != camModel.focusedObjectID
                if focusChanges {
                    camModel.skipsFlipAnimation = true
                    DispatchQueue.main.async { camModel.skipsFlipAnimation = false }
                }
                camModel.focusObject(id)
                if camModel.canvasState.object(withID: id) != nil {
                    camModel.stepWorkspace.selectedModelID = nil
                    camModel.canvasState.selectObject(id)
                } else {
                    camModel.canvasState.clearSelection()
                    camModel.stepWorkspace.select(model: id)
                }
                editingObjectID = id
            },
            isSetupSelected: camModel.isSetupSelected,
            onAddSetup: { objectID, face, axis in
                editingObjectID = nil
                withAnimation(.easeOut(duration: 0.15)) {
                    let id = camModel.addSetup(face: face, axis: axis, inheritingFixtures: true)
                    camModel.setSetupObjects(id, to: [objectID])
                    camModel.isSetupSelected = true
                    editingSetupID = id
                }
            },
            sideFacesAvailable: hasSTEP,
            setupChoices: camModel.setups.map {
                PanelObjectsInspector.SetupChoice(id: $0.id, name: $0.name, objectIDs: Set($0.items.map(\.objectID)))
            },
            onAddToSetup: { objectID, setupID in
                guard let setup = camModel.setups.first(where: { $0.id == setupID }),
                      !setup.items.isEmpty else {
                    return
                }
                let ids = setup.items.map(\.objectID)
                guard !ids.contains(objectID) else {
                    return
                }
                // Choosing the objects by hand makes it a plain setup, no longer a group's
                camModel.setSetupGroup(setupID, to: nil)
                camModel.setSetupObjects(setupID, to: ids + [objectID])
            }
        )
    }

    /// The selected object's face up, position and size, in a panel of its own on the right.
    private var objectPropertiesPanel: some View {
        // The panel shows the focused object, or the group when several are selected
        let realSelection = camModel.canvasState.selectedObjectIDs
        let focus = camModel.focusedObjectID
        let focusIs2D = focus.map { camModel.canvasState.object(withID: $0) != nil } ?? false
        var propertyIDs: Set<UUID> = []
        if realSelection.count > 1 {
            propertyIDs = realSelection
        } else if let focus, focusIs2D {
            propertyIDs = [focus]
        }
        let focusedStepID = focusIs2D ? nil : focus
        // A selected group (every body of a file) is edited as one
        let selectedGroupID = camModel.stepWorkspace.selectedModelID.flatMap {
            camModel.stepWorkspace.isGroup($0) ? $0 : nil
        }
        return PanelObjectProperties(
            elements: camModel.canvasState.objects,
            selectedIDs: propertyIDs,
            selectionBounds: camModel.canvasState.selectionBounds,
            onValueChanged: { id, property, value in
                camModel.canvasState.setValue(value, for: property, objectID: id)
            },
            onNudge: { id, property, amount in
                camModel.canvasState.nudge(id, property: property, amount: amount)
            },
            onScale: { id, factor in
                camModel.canvasState.scaleWidth(id, factor: factor)
            },
            onRotate: { id, degrees in
                camModel.canvasState.rotateObject(id, by: degrees)
            },
            onGroupValueChanged: { property, value in
                camModel.canvasState.setSelectionValue(value, for: property)
            },
            onGroupNudge: { property, amount in
                switch property {
                    case .x: camModel.canvasState.moveSelection(dx: amount, dy: 0)
                    case .y: camModel.canvasState.moveSelection(dx: 0, dy: amount)
                    default: break
                }
            },
            onGroupScale: { factor in
                camModel.canvasState.scaleSelection(factor: factor)
            },
            stepModels: stepModelItems + stepGroupItems,
            selectedStepModelID: selectedGroupID ?? focusedStepID,
            onStepModelValueChanged: { id, axis, value in
                moveSTEPModel(id, axis: axis, to: Float(value))
            },
            onStepModelNudge: { id, axis, amount in
                let workspace = camModel.stepWorkspace
                let current = workspace.position(of: id)
                let value: Float
                switch axis {
                    case .x: value = current.x
                    case .y: value = current.y
                    case .z: value = current.z
                }
                moveSTEPModel(id, axis: axis, to: value + Float(amount))
            },
            onStepModelOrientationChanged: { id, face in
                camModel.stepWorkspace.setOrientation(face, for: id)
            },
            onStepModelWidthChanged: { id, width in
                camModel.stepWorkspace.setWidth(Float(width), for: id)
            },
            onStepModelScale: { id, factor in
                camModel.stepWorkspace.scaleModel(id, factor: factor)
            },
            // A setup's own positions are only in effect while the setup is selected
            overriddenObjectIDs: Set(camModel.placingSetup?
                .items.filter { $0.positionOverride != nil }.map(\.objectID) ?? []),
            offersPlacementScope: camModel.setups.count > 1 && camModel.isSetupSelected,
            onPlacementOverrideChanged: { id, enabled in
                camModel.setPlacementOverride(enabled, for: id)
            },
            onDone: {
                editingObjectID = nil
            }
        )
        .frame(width: PanelWidth.details - 32)
    }

    private var stepModelItems: [STEPModelItem] {
        let workspace = camModel.stepWorkspace
        // One row per body of every loaded file (a file still loading has one row of its own)
        return workspace.modelEntries.map { entry -> STEPModelItem in
            guard let scene = workspace.documents[entry.sourceID], let body = entry.body else {
                return STEPModelItem(id: entry.id, name: entry.name,
                                     isVisible: workspace.documents[entry.sourceID]?.isModelVisible ?? true,
                                     position: nil, size: nil, orientation: nil, detail: nil,
                                     sourceID: entry.sourceID, sourceName: entry.sourceName)
            }
            return STEPModelItem(id: entry.id, name: entry.name,
                                 isVisible: scene.isBodyVisible(body),
                                 position: scene.position(of: body),
                                 size: scene.content.size(of: body),
                                 orientation: scene.content.orientation(of: body),
                                 detail: entry.detail,
                                 sourceID: entry.sourceID,
                                 sourceName: entry.sourceName,
                                 bodyName: entry.bodyName)
        }
    }

    /// One item per file of several bodies, standing for all its bodies together (its id is the file's):
    /// the properties panel edits it like a single body, without a face up.
    private var stepGroupItems: [STEPModelItem] {
        let workspace = camModel.stepWorkspace
        return workspace.sources.compactMap { source in
            guard let bounds = workspace.groupBounds(ofModel: source.id) else {
                return nil
            }
            return STEPModelItem(id: source.id, name: source.name, isVisible: true,
                                 position: bounds.position, size: bounds.size, orientation: nil, detail: nil,
                                 sourceID: source.id, sourceName: source.name)
        }
    }

    private func moveSTEPModel(_ id: UUID, axis: STEPModelAxis, to value: Float) {
        var position = camModel.stepWorkspace.position(of: id)
        switch axis {
            case .x: position.x = value
            case .y: position.y = value
            case .z: position.z = value
        }
        camModel.setStepPosition(position, for: id)
    }

    /// The operation open in the settings panel, if any. Looked up by id on every
    /// render so an operation removed behind our back (project reload) just closes the panel.
    private var selectedOperation: OperationData? {
        guard let id = camModel.selectedOperationID else {
            return nil
        }
        return camModel.operations.first { $0.id == id }
    }

    /// The setups, in a panel of their own under the objects. Choosing, adding and removing them is here.
    private var setupsPanel: some View {
        PanelSetups(
            // The objects that can have setups: everything except the alignment pins
            objects: setupObjects,
            setups: camModel.setups,
            // No setup is active while an object or a body is selected
            activeSetupID: camModel.isSetupSelected ? camModel.activeSetupID : nil,
            editingSetupID: editingSetupID,
            operationCounts: Dictionary(camModel.operations.compactMap { operation in
                operation.setupID.map { ($0, 1) }
            }, uniquingKeysWith: +),
            operations: camModel.operations,
            selectedOperationID: camModel.selectedOperationID,
            projectModel: projectModel,
            onAddOperation: { setupID, kind in
                withAnimation(.easeOut(duration: 0.15)) {
                    // The operation goes to the active setup: the one whose + was used becomes it
                    camModel.activateSetup(setupID)
                    camModel.addOperation(kind: kind)
                }
            },
            onSelectOperation: { id in
                editingObjectID = nil
                withAnimation(.easeOut(duration: 0.15)) {
                    camModel.toggleOperationSelection(id)
                }
            },
            onDeleteOperation: { id in
                withAnimation(.easeOut(duration: 0.15)) {
                    camModel.deleteOperation(id)
                }
            },
            onDuplicateOperation: { id in
                editingObjectID = nil
                withAnimation(.easeOut(duration: 0.15)) {
                    camModel.duplicateOperation(id)
                }
            },
            onMoveOperation: { id, index in
                camModel.moveOperation(id, toIndexInSetup: index)
            },
            sideFacesAvailable: hasSTEP,
            combinableSelection: camModel.canvasState.objects
                .filter { !$0.isParametric && camModel.canvasState.selectedObjectIDs.contains($0.id) }
                .map(\.id),
            onSelectSetup: { id in
                // A setup is selected instead of an object: no object keeps its handles
                // A setup of another object than the focused one replaces the whole view of the
                // canvas and the panels: it appears at once, not animated
                let owner = camModel.setups.first { $0.id == id }?.items.first?.objectID
                let changesObject = owner != nil && owner != camModel.focusedObjectID
                let select = {
                    editingSetupID = nil
                    editingObjectID = nil
                    camModel.canvasState.clearSelection()
                    camModel.stepWorkspace.selectedModelID = nil
                    camModel.activateSetup(id)
                    camModel.isSetupSelected = true
                }
                if changesObject {
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        camModel.withoutFlipAnimation(select)
                    }
                } else {
                    select()
                }
            },
            onEditSetup: { id in
                // An open operation gives way: the setup's details only show while none is
                camModel.selectedOperationID = nil
                editingObjectID = nil
                camModel.canvasState.clearSelection()
                camModel.stepWorkspace.selectedModelID = nil
                camModel.activateSetup(id)
                camModel.isSetupSelected = true
                editingSetupID = id
            },
            onAddSetup: { objectID, face, axis in
                withAnimation(.easeOut(duration: 0.15)) {
                    // A new setup is cut from the active setup's stock, and keeps its fixtures
                    let id = camModel.addSetup(face: face, axis: axis, inheritingFixtures: true)
                    if let objectID {
                        camModel.setSetupObjects(id, to: [objectID])
                    }
                    camModel.isSetupSelected = true
                    editingSetupID = id
                }
            },
            onRenameSetup: { id, name in
                camModel.renameSetup(id, to: name)
            },
            onDeleteSetup: { id in
                withAnimation(.easeOut(duration: 0.15)) {
                    camModel.deleteSetup(id)
                }
            },
            onDuplicateSetup: { id in
                // The copy opens in editing mode: it is made to be given another stock
                camModel.selectedOperationID = nil
                editingObjectID = nil
                camModel.canvasState.clearSelection()
                camModel.stepWorkspace.selectedModelID = nil
                withAnimation(.easeOut(duration: 0.15)) {
                    if let copyID = camModel.duplicateSetup(id) {
                        camModel.isSetupSelected = true
                        editingSetupID = copyID
                    }
                }
            },
            onAddCombinedSetup: { ids, face, axis in
                withAnimation(.easeOut(duration: 0.15)) {
                    let id = camModel.addSetup(face: face, axis: axis, inheritingFixtures: true)
                    camModel.setSetupObjects(id, to: ids)
                    camModel.isSetupSelected = true
                    editingSetupID = id
                }
            },
            onAddSetupLike: { sourceID, face, axis in
                guard let source = camModel.setups.first(where: { $0.id == sourceID }) else {
                    return
                }
                withAnimation(.easeOut(duration: 0.15)) {
                    let id = camModel.addSetup(face: face, axis: axis, inheritingFixtures: true)
                    // The same objects (positions are the new setup's own)
                    camModel.setSetupObjects(id, to: source.items.map(\.objectID))
                    camModel.setSetupGroup(id, to: source.groupID)
                    camModel.isSetupSelected = true
                    editingSetupID = id
                }
            },
            onAddOppositeSetup: { sourceID, axis in
                withAnimation(.easeOut(duration: 0.15)) {
                    if let id = camModel.addOppositeSetup(of: sourceID, axis: axis) {
                        camModel.isSetupSelected = true
                        editingSetupID = id
                    }
                }
            },
            embedded: true
        )
    }

    /// Generate, its status and the scrub slider for the open operation, in a panel of its own.
    private func toolpathPreviewPanel(for operation: OperationData) -> some View {
        PanelToolpathPreview(operation: camModel.operations.first { $0.id == operation.id } ?? operation,
                             generation: camModel.generations[operation.id],
                             isGenerating: camModel.generatingIDs.contains(operation.id),
                             showsRestAreas: $camModel.showsRestAreas,
                             onCreateRest: {
                                 projectModel.saveIfNeeded()
                                 camModel.addRestOperation(from: operation.id)
                             },
                             onGenerate: {
                                 projectModel.saveIfNeeded()
                                 camModel.generateToolpaths(for: operation.id)
                             },
                             onScrub: { step in
                                 camModel.setToolpathScrubStep(step)
                             },
                             showsFirstAndLastPassOnly: $camModel.showsFirstAndLastPassOnly)
        .id(operation.id)
    }

    private func operationSettingsPanel(for operation: OperationData) -> some View {
        PanelOperationDetails(operation: binding(for: operation),
                             stockMaterial: camModel.stock(for: operation).material,
                             stockThickness: camModel.stock(for: operation).thickness,
                             siblingNames: Set(camModel.operations.filter { $0.id != operation.id }.map(\.name)),
                             isPicking: camModel.pickingOperationID == operation.id,
                             restSource: operation.options.restSourceID.flatMap { sourceID in
                                 camModel.operations.first { $0.id == sourceID }
                             },
                             onDone: {
                                projectModel.saveIfNeeded()
                                withAnimation(.easeOut(duration: 0.15)) {
                                    camModel.selectedOperationID = nil
                                }
                             },
                             onDelete: {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    camModel.deleteOperation(operation.id)
                                }
                             },
                             targetShapes: {
                                // Read when asked (the holding tabs popover), not on every redraw
                                let targets = camModel.operations.first { $0.id == operation.id }?.targets ?? []
                                return targets.compactMap { target in
                                    camModel.canvasState.object(withID: target.objectID)?
                                        .worldCGPath(forPathAt: target.pathIndex)
                                }
                             },
                             shapeDetails: {
                                camModel.shapeDetails(for: operation.id)
                             }
        )
        .id(operation.id)
    }

    /// Edits go straight into `camModel.operations`, looked up by id (not index)
    /// so the binding stays safe if the array changes while a field is being edited.
    private func binding(for operation: OperationData) -> Binding<OperationData> {
        let id = operation.id
        return Binding(
            get: { camModel.operations.first { $0.id == id } ?? operation },
            set: { newValue in
                if let index = camModel.operations.firstIndex(where: { $0.id == id }) {
                    camModel.operations[index] = newValue
                }
            }
        )
    }

}
