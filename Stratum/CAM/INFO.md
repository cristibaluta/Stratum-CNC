# Operation panel: view tree and data flow

Source of truth: `panels/PanelOperationDetails.swift`, `operations/operations/OperationOptionsView.swift`,
`operations/ParameterFieldsView.swift`. Update this file when the sections change.

```
PanelOperationDetails
└─ GroupBox
   └─ VStack
      │
      ├─ rowHeader                         [HStack]
      │  ├─ Image(operation symbol)
      │  └─ TextField(operation.name)       → sets isNameCustom = true on edit
      ├─ rowOperation: OperationPicker(operationKindBinding)   → renames via nextName() if !isNameCustom
      ├─ InspectorNote(operation summary)
      ├─ the operation's own fields         [OperationOptionsView, part .operation]
      │     contour / chamfer: Side (ContourPicker)
      │     pocket: Clearing pattern (PatternPicker + patternDetail)
      │     thread: standard, handedness, Internal, target diameter, pitch, radial passes
      │     bore / counterbore: target diameter / diameter · chamfer: width
      │     (everything the library defines except direction, depths and what the app draws itself)
      │
      ├─ InspectorSection "Shapes"
      │  ├─ "Area" Selection / Whole stock    ← facing only
      │  ├─ "Selection is" + width note       ← slot only (OperationOptionsView, part .shapes)
      │  ├─ "Selected": shapesLabel           ("N shapes selected", "Whole stock", orange "Click shapes to select")
      │  │                                      with shapes selected the row has a chevron and expands into shapeListRows:
      │  │                                      one line per shape / STEP edge (kind, Ø / R / length, distance to Z0), from CAMModel.shapeDetails
      │
      ├─ InspectorSection "Tool"
      │  ├─ ToolPicker(operation.tool)
      │  ├─ InspectorNote(toolCompatibilityWarning)   ← tool can't do the operation
      │  ├─ InspectorNote(presetNote)
      │  ├─ preset mismatch note + "Use recommended values"   ← OperationData.presetMismatch(for:), compared live, never saved
      │  └─ Spindle
      │
      ├─ InspectorSection "XY plane"          [OperationOptionsView, part .xyMovement]
      │  ├─ cut direction (climb / conventional)
      │  ├─ Feed rate
      │  ├─ stepOverRow (% of Ø + mm note)     ← if requirements.usesStepover, or facing
      │  ├─ facingExtensionRows                ← facing: Extension + FacingSidesButton → FacingSidesEditor popover
      │  │                                       (selection top view, a handle per side, dotted faced area; saved as operation.facingSides)
      │  └─ stockToLeaveRows                   ← if requirements.usesAllowance (pocket; contour on a side)
      │
      ├─ InspectorSection "Z axis"
      │  ├─ Start Z
      │  ├─ End Z                              ← counterbore: its own depth, shown as End Z
      │  │   └─ "Through stock" button         ← drill, bore, thread mill (exactly to the underside); contour (underside + 0.2 mm overcut)
      │  ├─ Depth per pass (slot) | Stepdown   ← each with a passes caption: "5 passes to Z −3 (last one 0.4 mm)"
      │  ├─ Peck drilling + Peck depth         ← drill only
      │  ├─ the operation's own depth fields   ← bore dwell / shift before retract, chamfer depth override (+ depth note)
      │  ├─ HoldingTabsButton                  ← contour
      │  └─ Clearance Z
      │
      ├─ InspectorSection "Entry"
      │  ├─ rampingRow (Entry, Entry angle)    ← if requirements.usesEntry
      │  ├─ Entry feed                         ← always, also for drill / bore / thread mill
      │  └─ LeadInOutRow ×2 (Lead-In, Lead-Out) ← contour: switch + summary + gear → LeadInOutEditor popover
      │
      ├─ InspectorSection "Preview"
      │  ├─ rowPreview: generationStatus + "Preview" button   (disabled without shapes, and on a lead-in/entry conflict). Opening the panel generates the operation by itself
      │  │                                      when it has shapes and no current result; the button refreshes it after an edit
      │  └─ rowScrub: slider through the generated moves
      │
      └─ rowBottomBar: Delete · Next operation · Done (Esc)
```

## Data flow

```
CAMView.operationSettingsPanel(for:)
   │  operation:       Binding<OperationData>   (via binding(for:))
   │  stockMaterial / stockThickness          (the setup's stock: camModel.stock(for:))
   │  siblingNames:   Set<String>             (other operations' names, for nextName)
   │  isPicking:      camModel.pickingOperationID == operation.id
   │  generation / isGenerating               (looked up from camModel by id)
   │  onGenerate → camModel.generateToolpaths(for:)
   │  onScrub    → camModel.setToolpathScrubStep(_:)
   │  onDone     → camModel.selectedOperationID = nil
   │  onDelete   → camModel.deleteOperation(_:)
   │  onAddNext  → adds the next operation and opens it
   ▼
PanelOperationDetails
   ├─ operationKindBinding: writes operation.kind, applyDefaults(for:), and the name
   ├─ OperationOptionsView
   │    reads  operation.machiningOperation  (= OperationGenerator.makeOperation)
   │    writes operation.machiningOperation  (= OperationData.apply, in OperationData+Operation)
   │    stepover:   operation.stepOverPercent (% of Ø, clamped 10–95); mm is a read-out only
   │    pattern:    operation.pocketTrochoidalPitch (% radius), pocketAdaptiveLoadPercent (% Ø)
   │    tabs / lead-in/out: operation.contourTabs / contourLeadIn / contourLeadOut
   │    entry:      operation.ramping (shared by every operation with an entry)
   └─ rowTool / rowDepth / rowEntry write the general fields directly
        (End Z, Stepdown and Stepover follow the operation's defaults on a change of operation
         only while they still hold the old operation's default: see OperationDefaults)
```

## Where each value lives

| Value | Stored in | Notes |
|---|---|---|
| Stepover | `OperationData.stepOverPercent` | % of tool Ø; old projects stored mm and are converted on decode |
| Plunge feed | `OperationData.plungeRate` | also the ramp/helix feed |
| Stepdown | `OperationData.stepDown` | not used by slot |
| Slot depth per pass | `OperationSettings.slotDepthPerPass` | edited in Z axis |
| Peck depth | `OperationSettings.drillPeckDepth` (+ `drillUsesPecking`) | edited in Z axis |
| Counterbore depth | `OperationSettings.counterboreDepth` (positive) | shown as End Z, with the "−" in front |
| End Z | `OperationData.endZ` (negative) | typed as a positive depth |

## Rest machining

A rest operation (a `.pocket` with `OperationSettings.restSourceID` set, see `OperationSettings.isRest`) cleans the corners a pocket's larger tool couldn't reach, with a smaller tool.

- **Link:** `OperationSettings.restSourceID` is the pocket's `OperationData.id`. Corners are never stored: every Preview runs the pocket again (`OperationGenerator.runRest`), reads `restCorners` from its output and cuts them with `SCEngine.generateRestToolpaths`.
- **Created** from a previewed pocket ("Create rest operation", `CAMModel.addRestOperation(from:)`), inserted right after it. It isn't in `SC.MachiningOperation.Kind.groups`.
- **Outdated:** `CAMModel.refreshLinkedGenerations()` flags a rest result when its pocket changes (the name is ignored) or is deleted; `OperationGeneration.isCurrent(for:)` then returns false. A deleted source is kept and reported as "no longer in the list".
- **Overlay:** the pocket's `OperationGeneration.restPath` is drawn on the canvas while the pocket is open and current (`CAMModel.showsRestAreas`).
- **Limits:** only line-to-line corners, only the pocket's outer boundary (islands ignored), regions are geometric (wall minus the tool circle), not the roughing actually cut.


## Setups

A setup is one way the stock is held (`Setup`): a name, an **angle** and an **axis** (`SetupAxis`, X or Y): the rotation of the stock about that horizontal machine axis. Top 0°, Front 90° about X, Bottom 180° about X or Y, Back 270° about X, Left 90° about Y, Right 270° about Y (`SetupFace`); a rotary axis later just means other angles. The axis of the Bottom is chosen: it is the axis the stock is flipped about, so the shapes mirror in Y (about X) or in X (about Y). Front, Back, Left and Right need a 3D model, so a project of 2D shapes only offers Top and Bottom.

- **Frame:** `SetupFrame.make(setup:stock:)` rotates the part by −angle about the stock's centre line (along X or Y) and puts z0 on the surface that faces up. STEP edges are mapped through it before they become contours (`STEPWorkspace.contours(for:frame:)`), so the engine sees what the machine sees and every Z field stays "depth below this setup's z0".
- **Stock:** the project keeps a list of stocks (`CAMModel.stocks`, `ProjectStock`, saved as `projectData.stocks`) and a setup is cut from one of them (`Setup.stockID`); several setups can share one, which is how the two sides of a part keep the same stock and the same fixtures. One part is milled in two materials by putting its setups on two stocks (each setup has its own z0, program and stock change). A new setup is cut from the active one's stock (`CAMModel.addSetup`). `CAMModel.stock(for:)` / `activeStock` give the stock a setup is cut from: the frame (`setupFrame(for:)`), the facing of the whole stock (`OperationGenerator.prepare(stock:)`), the preview frames, the canvas stock (`canvasState.stock` follows the active setup), the details panel's material (tool presets, feeds, Through stock) and the G-code header. The right-hand `PanelSetupDetails` shows for the selected setup: the object it cuts (`CAMModel.setSetupObjects`), the stock picker (`assignStock`, "New stock from this one" = `addStock`, the library = `useLibraryStock`, which replaces the stock when only this setup is on it and otherwise adds a new one, "Remove unused stocks"), the stock's definition (`CAMModel.setStock`: it edits the stock for every setup on it) and the fixtures. Changing a stock's shape or size outdates the results of the setups that depend on it (turned setups, whole-stock facing). A project saved with a stock per setup (and the pins as objects) is converted on open by `ProjectStocks.migrate`; `projectData.stock` only seeds the list of a project that had none. The part's position in another stock is not handled yet (it is centred: see the controller's offset).
- **Fixtures:** attached to a stock (`ProjectStock.fixtures`; today the alignment pins, `AlignmentPinsData`: diameter and offset from the stock's edges), so every setup on that stock can use them. They are not created or listed in the Objects panel any more: the Fixtures checkbox of the setup's details (`Setup.usesFixtures`, `CAMModel.setSetupUsesFixtures`) turns them on for that setup, makes the pins on the stock when it has none, and shows their Diameter and Offset (`CAMModel.setAlignmentPins`; editing them changes the stock's pins for every setup on it). `CAMModel.syncFixtureObjects` keeps one canvas object per fixture (same id as the fixture, so operations that cut the pins keep pointing at them), built against its own stock and tagged with `D2_Object.fixtureStockID`; the canvas shows it only in the setups that are on that stock and use fixtures (`applyActivePlacement`). Resizing a stock pulls its pins back to what fits (`setStock`). A new setup made from the active one (flipping the part) keeps its fixtures (`addSetup(inheritingFixtures:)`).
- **Link:** `OperationData.setupID` (nil only in old projects: `CAMModel` puts those in the first setup). `CAMModel.setups` is never empty, and `operations` is kept in setup order, so a setup's operations are one contiguous run.
- **Results:** an operation's setup is part of its settings, so moving it outdates its result; turning a setup or changing the stock discards all results.
- **Preview:** drawn in the part's frame for Top and Bottom (Bottom is mirrored back in Y, or in X when flipped about Y); nothing for the side faces and no scrub for turned setups yet. Only the open operation is on the canvas (drawn in the one operation blue, `CAMSceneModel.Style.toolpathColor`): selecting an operation shows it, closing the panel removes it. The results of the other operations are kept, for G-code, just not drawn.
- **All operations:** the legend's Toolpaths row, labelled "All toolpaths" (`CAMModel.showsAllToolpaths`, session-only; the old hide-the-layer switch is gone). With none open it calculates every operation that has no current result (`generateAllIfNeeded`; the rest come from the cache) and draws all of them, from every setup; a setup that isn't the active one is drawn at 30% (`FaceToolpaths.opacity`: the orange mixed toward the background color, because the line renderer ignores alpha). Opening an operation still shows only that one. Results discarded by an edit are recalculated after a short pause (`scheduleAllOperationsRefresh`).
- **Limits for now:** 2D shapes (SVG/DXF/Gerber) are cut from the Top only; whole-stock facing is not offered on the side faces; the side faces need rectangular stock. Stock is assumed to sit with its front-left corner at X = 0, Y = 0 (`StockMaterial.setupExtents`).
- **G-code:** one program per setup. `GCodeBuilder.plan(…, setup:)` takes the setup to post; with several setups and no `setup` it refuses everything rather than merge them, because the stock has to be turned between setups.
- **Panel:** `PanelOperations` lists the active setup's operations. The Setups dropdown lists the project's setups only (the setup's own stock in parentheses: "Top (Acrylic 3 mm)"); the "+" next to it opens Add setup (the faces the project doesn't have yet on its stock; the bottom turns the existing one when only the flip axis differs; "On different stock" lists every face and adds the setup with a copy of the project stock, then opens the stock panel) and Remove (asks first when the setup has operations). Side faces are listed disabled when the stock isn't a rectangular block. Drag reorders inside a setup; "Move to setup" is in the row's menu.
