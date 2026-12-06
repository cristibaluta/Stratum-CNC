//
//  OperationGenerator.swift
//  Stratum CNC
//
//  Turns a `OperationData` (what the user configured in an operation cell) into
//  real operations by calling StratumCAM's `SCEngine.generateToolpaths`.
//

import Foundation
import StratumCAM

enum OperationGenerator {

    enum GenerationError: Error, LocalizedError {
        case noShapes
        case invalidDepth
        case objectNotFound
        case shapeNotFound
        case noGeometry
        case invalidOption(String)
        /// Rest machining: the linked pocket was deleted.
        case restSourceMissing
        /// Rest machining: the linked operation isn't a pocket (any more).
        case restSourceNotPocket
        /// Rest machining: the tool isn't smaller than the pocket's tool.
        case restToolNotSmaller
        /// Rest machining: the pocket's tool left nothing the smaller one can cut.
        case noRestCorners

        var errorDescription: String? {
            switch self {
            case .noShapes:
                return "Click shapes on the canvas to select them."
            case .invalidDepth:
                return "End Z must be below Start Z."
            case .objectNotFound:
                return "A selected shape belongs to an object that is no longer on the canvas."
            case .shapeNotFound:
                return "A selected shape no longer exists on its object (was the file re-imported?)."
            case .noGeometry:
                return "The selected shapes have no machinable geometry."
            case .invalidOption(let message):
                return message
            case .restSourceMissing:
                return "The pocket this rest operation belongs to is no longer in the list."
            case .restSourceNotPocket:
                return "A rest operation needs a pocket as its source, and the linked operation isn't one."
            case .restToolNotSmaller:
                return "The tool has to be smaller than the pocket's tool to reach its corners."
            case .noRestCorners:
                return "Nothing left to machine in the corners."
            }
        }
    }

    /// Everything the engine needs, captured up front so the (slow) engine
    /// run can happen on a background thread without touching the canvas.
    struct Job: Sendable {
        let contours: [SC.Contour]
        let tool: SC.ToolParams
        let settings: SC.MachineSettings
        let operation: SC.MachiningOperation
        let startZ: Double
        /// Rest machining only: the pocket whose corners are cut. The job runs it first to get the
        /// corners its tool left (`contours` is empty then, a rest operation has no shapes of its own).
        let restSource: RestSource?
        /// The selected shapes are slot *outlines*: turn each into the centre line the
        /// engine's `.slotting` expects before generating (see `run`).
        let derivesSlotCenterline: Bool
        /// The setup the contours were mapped into. The engine works in that frame; the canvas
        /// draws in the part's, so the preview is mapped back with it (see `SetupFrame.previewInPartFrame`).
        let frame: SetupFrame
    }

    /// The pocket a rest operation is linked to, as the engine needs it.
    struct RestSource: Sendable {
        let contours: [SC.Contour]
        let tool: SC.ToolParams
        let settings: SC.MachineSettings
        let operation: SC.MachiningOperation
    }

    /// Validates the operation and resolves its shapes against the objects'
    /// *current* position/scale/rotation on the canvas. Cheap, but reads
    /// canvas state, so call it on the main thread; then hand the `Job` to `run`.
    ///
    /// - Parameter source: for a rest operation, the operation it is linked to (`nil` when that
    ///   one is gone). Ignored by every other operation.
    /// - Parameter stepContours: resolves the operation's STEP edges (`stepTargets`) into contours.
    ///   They must already be in `frame`: the caller maps them (see `STEPWorkspace.contours(for:frame:)`).
    /// - Parameter frame: the setup the operation is cut in (`.identity` for the top).
    /// - Parameter stock: the stock of the operation's setup, for a facing of the whole stock. Without
    ///   one the canvas's stock is used.
    static func prepare(for operation: OperationData,
                        source: OperationData? = nil,
                        canvasState: D2_CanvasState,
                        frame: SetupFrame = .identity,
                        stock: StockMaterial? = nil,
                        stepContours: (OperationData) throws -> [SC.Contour] = { _ in [] }) throws -> Job {

        if operation.options.isRest {
            return try prepareRest(for: operation, source: source, canvasState: canvasState,
                                   frame: frame, stock: stock, stepContours: stepContours)
        }

        guard operation.hasGeometry else {
            throw GenerationError.noShapes
        }
        try validateOptions(of: operation)

        var machiningOperation = makeOperation(from: operation)

        var contours: [SC.Contour] = []
        if operation.cutsWholeStock {
            // The selected shapes are ignored: the facing covers the stock's footprint.
            guard let stock = stock ?? canvasState.stock else {
                throw GenerationError.invalidOption("There is no stock to face. Choose a material first.")
            }
            // On a face that is up the facing covers that face: the footprint for the top and
            // the bottom, the stock's side for the front, back, left and right.
            contours = [frame.wholeFaceContour(of: stock)]
        } else {
            // 2D shapes are drawn flat on the canvas; `placeFlat` lays them on this setup's face.
            for target in operation.targets {
                guard let object = canvasState.object(withID: target.objectID) else {
                    throw GenerationError.objectNotFound
                }
                guard object.paths.indices.contains(target.pathIndex) else {
                    throw GenerationError.shapeNotFound
                }
                contours += object.machineContours(forPathAt: target.pathIndex).map(frame.placeFlat)
            }
            contours += try stepContours(operation)
        }
        guard !contours.isEmpty else {
            throw GenerationError.noGeometry
        }

        // A facing that runs past only some sides of the selection. The library extends every
        // side by the same length, so it is given the finished rectangle (the selection's box
        // grown on the chosen sides) with no extension of its own. Same math as the popover's
        // dotted line (`FacingSides.area(of:)`).
        // (A STEP edge is already in the setup's frame, unlike the canvas shapes the sides are
        // named for: on a bottom setup the two sides that swap are right for canvas shapes only.)
        if operation.facesOnChosenSides {
            guard let box = SC.Contour.xyBounds(of: contours) else {
                throw GenerationError.noGeometry
            }
            let area = frame.placeFlat(operation.options.facingSides).area(of: box)
            contours = [StockMaterial.rectangleContour(minX: Double(area.minX), minY: Double(area.minY),
                                                       maxX: Double(area.maxX), maxY: Double(area.maxY))]
            machiningOperation = .facing(direction: operation.options.direction,
                                extensionLength: 0,
                                angle: operation.options.facingAngle)
            PerfLog.log("gen", String(format: "facing on %@: %.2f × %.2f → %.2f × %.2f mm",
                                      operation.options.facingSides.summary,
                                      Double(box.width), Double(box.height), Double(area.width), Double(area.height)))
        }

        // A pocket that runs out through the edge: each outline is pushed out on the chosen
        // sides, where it reaches them (the sides are the canvas's, as for a facing).
        if operation.extendsPocket {
            let sides = frame.placeFlat(operation.options.pocketExtension)
            contours = contours.extendingOutermost(by: sides)
            PerfLog.log("gen", "pocket extended on \(operation.options.pocketExtension.summary)")
        }

        logJobSummary(for: operation, contours: contours)

        return Job(contours: contours,
                   tool: makeTool(from: operation.tool, for: operation.options.kind),
                   settings: makeSettings(from: operation),
                   operation: machiningOperation,
                   // A chamfer's start is the top of its bevel (from the edge's Z, which the library
                   // already uses); the Start Z field is not editable for it, so a stale value is
                   // not applied.
                   startZ: operation.options.kind == .chamfer ? 0 : operation.startZ,
                   restSource: nil,
                   derivesSlotCenterline: operation.options.kind == .slotting
                       && operation.options.slotSource == .outline,
                   frame: frame)
    }

    /// A rest operation: checks the link to its pocket and the tool, and captures the pocket's own
    /// job so `run` can find the corners it leaves.
    private static func prepareRest(for operation: OperationData,
                                    source: OperationData?,
                                    canvasState: D2_CanvasState,
                                    frame: SetupFrame,
                                    stock: StockMaterial?,
                                    stepContours: (OperationData) throws -> [SC.Contour]) throws -> Job {

        guard operation.options.restSourceID != nil, let source else {
            throw GenerationError.restSourceMissing
        }
        guard source.options.kind == .pocket, !source.options.isRest else {
            throw GenerationError.restSourceNotPocket
        }
        guard operation.tool.toolDiameter < source.tool.toolDiameter else {
            throw GenerationError.restToolNotSmaller
        }
        try validateOptions(of: operation)

        // The pocket and its rest operation are always in the same setup (`CAMModel` moves them together)
        let sourceJob = try prepare(for: source, canvasState: canvasState, frame: frame, stock: stock, stepContours: stepContours)
        return Job(contours: [],
                   tool: makeTool(from: operation.tool, for: .pocket),
                   settings: makeSettings(from: operation),
                   operation: makeOperation(from: operation),
                   startZ: operation.startZ,
                   restSource: RestSource(contours: sourceJob.contours,
                                          tool: sourceJob.tool,
                                          settings: sourceJob.settings,
                                          operation: sourceJob.operation),
                   derivesSlotCenterline: false,
                   frame: frame)
    }

    /// The slow part: runs StratumCAM. Touches no shared state, so it's safe
    /// to call from any thread.
    static func run(_ job: Job) throws -> [SC.OutputToolpath] {
        let t0 = PerfLog.now()
        PerfLog.log("gen", "engine: started (\(job.contours.count) contour(s))")

        let engine = SCEngine()
        let outputs: [SC.OutputToolpath]
        do {
            var contours = job.contours
            if job.derivesSlotCenterline {
                contours = try contours.map { (outline: SC.Contour) -> SC.Contour in
                    // A little looser than the library's 0.001 mm default: hand-drawn (and
                    // scaled or rotated) rectangles are never exact to a micron.
                    guard let centerline = engine.rectangleSlotCenterline(fromBoundary: outline,
                                                                           tool: job.tool,
                                                                           tolerance: 0.05) else {
                        throw GenerationError.invalidOption(
                            "A selected slot outline isn't a straight-sided rectangle exactly as wide as the tool "
                            + "(Ø\(job.tool.diameter) mm). Resize it, or set \"Selection is\" to \"Centre line\"."
                        )
                    }
                    return centerline
                }
                PerfLog.log("gen", "derived \(contours.count) slot centre line(s) from the selected outlines")
            }

            if let restSource = job.restSource {
                outputs = try runRest(job, source: restSource, engine: engine)
            } else {
                outputs = try engine.generateToolpaths(from: contours,
                                                       tool: job.tool,
                                                       settings: job.settings,
                                                       operation: job.operation)
            }
        } catch {
            PerfLog.log("gen", "engine: FAILED after \(PerfLog.fmt(PerfLog.ms(since: t0))): \(message(for: error))")
            throw error
        }
        PerfLog.log("gen", "engine: finished in \(PerfLog.fmt(PerfLog.ms(since: t0)))")
        logStats(of: outputs, label: "engine output")

        let trimmed = outputs.map { droppingPasses(above: job.startZ, from: $0) }
        let before = outputs.reduce(0) { $0 + $1.passes.count }
        let after = trimmed.reduce(0) { $0 + $1.passes.count }
        if before != after {
            PerfLog.log("gen", "dropped \(before - after) pass(es) above startZ=\(job.startZ) (\(before) → \(after))")
        }
        return trimmed
    }

    /// The pocket's operation gives the corners its tool left; the rest tool then cuts them.
    private static func runRest(_ job: Job, source: RestSource, engine: SCEngine) throws -> [SC.OutputToolpath] {
        let pocket = try engine.generateToolpaths(from: source.contours,
                                                  tool: source.tool,
                                                  settings: source.settings,
                                                  operation: source.operation)
        let corners = pocket.flatMap(\.restCorners)
        PerfLog.log("gen", "rest: the pocket leaves \(corners.count) corner(s)")
        guard !corners.isEmpty else {
            throw GenerationError.noRestCorners
        }

        var direction = SC.CutDirection.climb
        // Always a plunge in the middle of the corner's two wall ends.
        let entry = SC.EntryStrategy.plunge
        if case .pocket(let pocketDirection, _, _) = job.operation {
            direction = pocketDirection
        }
        let rest = try engine.generateRestToolpaths(corners: corners,
                                                    tool: job.tool,
                                                    settings: job.settings,
                                                    direction: direction,
                                                    entry: entry)
        guard !rest.isEmpty else {
            throw GenerationError.noRestCorners
        }
        return rest
    }

    /// The machine settings (feeds, speeds, depth, safe heights) for one operation. Used both when
    /// generating the operation and when turning its result into G-code, so the two always agree.
    static func makeSettings(from operation: OperationData) -> SC.MachineSettings {
        let cutting = SC.CuttingData(spindleSpeed: Double(operation.spindleRPM),
                                     feedRate: operation.feedRate,
                                     plungeRate: operation.plungeRate,
                                     stepdown: operation.stepDown,
                                     stepoverPercentage: operation.stepOverFraction)

        // The library measures depth down from the top of the stock (Z0).
        // `startZ` is handled afterwards by `droppingPasses(above:from:)`.
        // A counterbore has its own depth (and no End Z field); everything else cuts down to End Z.
        let depth = operation.options.kind == .counterbore
            ? operation.options.counterboreDepth
            : operation.endZ

        return SC.MachineSettings(cutting: cutting,
                                  safeZ: operation.safeZ,
                                  retractZ: min(operation.retractZ, operation.safeZ),
                                  targetDepth: abs(depth),
                                  // Between the layers of one operation the tool only lifts `retractZ`
                                  // above the layer it just cut, instead of going all the way up to
                                  // `safeZ` (which is for getting between operations). Where the hop
                                  // isn't known to be safe the engine still retracts to `safeZ`.
                                  retractPolicy: .clearance,
                                  // Only the operations that use them read these (see
                                  // `SC.OperationRequirements.usesAllowance`); the rest ignore them.
                                  allowance: operation.options.stockToLeave,
                                  finishingPass: operation.options.finishingPass,
                                  // Where the cut begins and how far above it the entry starts. A positive
                                  // Start Z is the top of the stock (see `droppingPasses`).
                                  startZ: min(operation.startZ, 0),
                                  startOffset: operation.startOffset)
    }

    /// A message fit for showing under the Generate button. `kind` (the kind of operation the
    /// error came from) lets a few generic engine errors say what actually went wrong; `operation`
    /// (the settings it was generated from) lets them name the tool and the sizes involved.
    static func message(for error: Error,
                        kind: SC.MachiningOperation.Kind? = nil,
                        operation: OperationData? = nil) -> String {

        if let error = error as? GenerationError {
            return error.errorDescription ?? "Couldn't generate the operation."
        }
        if let error = error as? SC.Error {
            switch error {
            case .contourNotClosed:
                return "This operation needs closed shapes, but a selected shape is open."
            case .invalidContour:
                return "A selected shape has no usable geometry."
            case .missingDrillPoint:
                return "A selected shape isn't a point or a closed circle. "
                    + "SVG circles are stored as lines and aren't recognised - use a DXF or drill-file circle."
            case .toolIncompatible:
                switch kind {
                    case .chamfer:
                        return "A chamfer needs a V-bit: pick a tool with a tip angle."
                    case .counterbore:
                        return "The counterbore diameter must be larger than the tool."
                    case .threadMilling:
                        return operation?.threadToolProblem ?? "Thread milling requires a thread mill bit."
                    default:
                        if let operation {
                            return String(format: "The selected tool (%@, Ø%.2f mm) can't perform the %@ operation.",
                                          operation.tool.name, operation.tool.toolDiameter, operation.options.title.lowercased())
                        }
                        return "The selected tool can't perform this operation."
                }
            case .invalidParameter(let name):
                return parameterMessage(for: name)
            case .geometryCollapsed:
                return "The tool is too large for the selected shapes (with the stock to leave, if any, on each wall) - nothing is left after offsetting."
                case .chamferExceedsToolReach(required: let required, available: let available):
                    return "The tool is too short to chamfer this shape: the required reach is \(required) mm, but the available reach is only \(available) mm."
                @unknown default:
                return "Couldn't generate the operation (\(error))."
            }
        }
        return error.localizedDescription
    }

    /// A remark about an operation that was generated anyway (see `SC.Warning`).
    static func message(for warning: SC.Warning) -> String {
        switch warning {
            case .threadHoleLargerThanTarget(let available, let target):
                return String(format: "The selected shape is %.2f mm wide, already more than the %.2f mm thread, so there is little to cut. Check the thread size or the shape.",
                              available, target)
            case .restCornersSkipped(let count):
                return count == 1
                    ? "1 corner was skipped: this tool can't improve on what the pocket's tool left there."
                    : "\(count) corners were skipped: this tool can't improve on what the pocket's tool left there."
            case .islandBelowFloor(topZ: let topZ, floorZ: let floorZ):
                return "TODO"
            case .depthExceedsFluteLength(depth: let depth, fluteLength: let fluteLength):
                return String(format: "The tool's cutting length (%.2f mm) is less than the depth to mill (%.2f mm).",
                              fluteLength, depth)
            case .toolDoesNotFit(shapeSize: let shapeSize, toolDiameter: let toolDiameter):
                return String(format: "A shape (about %.2f mm wide) is smaller than the tool (Ø%.2f mm), so no operation was generated for it.",
                              shapeSize, toolDiameter)
        }
    }

    /// What to tell the user about a parameter the library refused (`SC.Error.invalidParameter`).
    /// The library names it by its form-field id (see `SC.MachiningOperation.validate`); the
    /// wording is the app's.
    private static func parameterMessage(for parameter: String) -> String {
        switch parameter {
            case "entry":
                return "This operation can't use that entry strategy."
            case "allowance":
                return "The stock to leave can't be negative."
            case "allowance.depth":
                return "The stock to leave must be less than the pocket's depth, because the floor is left too."
            case "pattern.trochoidal.radialEngagement":
                return "The trochoidal loop pitch must be between 5 % and 100 % of the tool radius."
            case "pattern.adaptive.optimalLoad":
                return "The adaptive optimal load must be greater than 0 and at most 95 % of the tool diameter."
            case "facing.extensionLength":
                return "The facing extension can't be negative."
            case "facing.angle":
                return "The facing angle must be between 0° and 180°."
            case "slotting.depthPerPass":
                return "Depth per pass must be greater than 0."
            case "drilling.peckDepth":
                return "The peck depth must be greater than 0."
            case "counterbore.depth":
                return "The counterbore depth must be greater than 0."
            case "boring.targetDiameter":
                return "The finished diameter must be greater than 0."
            case "boring.dwellTime":
                return "The dwell time can't be negative."
            case "threadMilling.pitch", "pitch":
                return "The thread pitch must be greater than 0."
            case "threadMilling.targetDiameter":
                return "The thread diameter must be greater than 0."
            case "threadMilling.radialPasses", "radialPasses":
                return "The thread needs between 1 and 10 radial passes."
            case "chamfer.params.width":
                return "The chamfer width must be greater than 0."
            case "chamfer.params.tipOffset":
                return "The tip offset can't be negative."
            case "tool.tipWidth":
                return "The tool's tip diameter must be smaller than its cutting diameter."
            default:
                return "Invalid parameter: \(parameter)."
        }
    }
}

// MARK: - App model -> StratumCAM model

extension OperationGenerator {

    /// The library's kind of tool for one of the app's: conical bits (V-bit, chamfer, engraving)
    /// are V-bits, and the flat-bottomed cutters (end mill, corn, solder mask remover) flat end mills.
    static func libraryType(for type: ToolType) -> SC.ToolType {
        switch type {
            case .endMill, .corn, .solderMaskRemover: return .flatEndMill
            case .ballNose:                           return .ballEndMill
            case .vBit, .chamfer, .engraving:         return .vBit
            case .drill:                              return .drill
            case .threadMill:                         return .threadMill
        }
    }

    static func makeTool(from tool: Tool, for kind: SC.MachiningOperation.Kind) -> SC.ToolParams {
        let vAngle = tool.tipAngle.map { Double($0) }

        // The library only knows a few kinds of tool; the app's other types are the nearest one
        // (see `libraryType(for:)`). Which kind each operation is made for is the library's call
        // (`SC.OperationRequirements.toolTypes`).
        let type = libraryType(for: tool.type)

        // The tool's length is optional (engraving bits often have none). Nothing here depends on
        // it: how deep the tool goes is End Z, which the user sets. A missing length is passed as 0,
        // meaning "unknown", rather than inventing one.
        return SC.ToolParams(id: tool.id,
                             name: tool.name,
                             type: type,
                             diameter: Double(tool.toolDiameter),
                             vAngle: vAngle,
                             // The flat at the tip of a V-bit: it moves the tool centre and
                             // shortens the flank the chamfer can use.
                             tipWidth: tool.type.hasTipDiameter ? Double(tool.tipDiameter ?? 0) : 0,
                             fluteLength: Double(tool.cuttingHeight ?? 0))
    }

    /// Rejects values the engine can't work with, with a message the user can act on.
    /// What counts as usable is up to the library (`SC.MachiningOperation.validate`); only the
    /// depth range is checked here, because Start Z is the app's own coordinate.
    static func validateOptions(of operation: OperationData) throws {
        let machiningOperation = makeOperation(from: operation)

        if machiningOperation.requirements.usesEndZ {
            guard operation.endZ < operation.startZ else {
                throw GenerationError.invalidDepth
            }
        }

        // The library only says "tool incompatible" for a thread that's too small for the cutter.
        if operation.threadToolIsTooLarge, let problem = operation.threadToolProblem {
            throw GenerationError.invalidOption(problem)
        }

        try machiningOperation.validate(tool: makeTool(from: operation.tool, for: operation.options.kind))

        // The pocket's floor is left too, so there has to be more depth than stock.
        if operation.stockToLeaveExceedsDepth {
            throw GenerationError.invalidOption(
                String(format: "The stock to leave (%.2f mm) must be less than the pocket's depth (%.2f mm), because the floor is left too.",
                       operation.options.stockToLeave, abs(operation.endZ))
            )
        }
    }

    /// The operation's operation and options as StratumCAM's `SC.MachiningOperation`.
    ///
    /// Not offered: the slot patterns `.trochoidal`/`.adaptive` and `EntryStrategy.fromOpenEnd` (they only make
    /// sense for slot outlines open at one or both ends, which the app doesn't derive yet).
    /// A contour's lead-in works with every entry (a ramp or helix is made at its start). An engraving takes a plunge or a ramp but no helix
    /// (see `SC.MachiningOperation.requirements`).
    ///
    /// Internal (unlike the rest of this extension) because `OperationData.machiningOperation`
    /// reads it to build the form.
    public static func makeOperation(from operation: OperationData) -> SC.MachiningOperation {
        let options = operation.options
        let direction = options.direction
        let entry = makeEntry(from: operation.ramping, toolDiameter: Double(operation.tool.toolDiameter))

        switch options.kind {

            case .contour:
                return .contour(side: operation.contour,
                                direction: direction,
                                entry: entry,
                                leadIn: options.contourLeadIn,
                                leadOut: options.contourLeadOut,
                                tabs: options.contourTabs)

            case .pocket:
                // A rest operation is not a library operation: the rest pass is generated by
                // `generateRestToolpaths`. It is described as an offset pocket, which is what it
                // cuts in each corner, so the form and the requirements (End Z, stepdown,
                // stepover, entry) are the pocket's.
                if options.isRest {
                    return .pocket(direction: direction, pattern: .offset, entry: entry)
                }
                return .pocket(direction: direction,
                               pattern: makePocketPattern(from: options, toolDiameter: Double(operation.tool.toolDiameter)),
                               entry: entry)

            case .pocket3D:
                // No rest pass for a 3D pocket (a rest operation is made from a `.pocket`).
                return .pocket3D(direction: direction,
                                 pattern: makePocketPattern(from: options, toolDiameter: Double(operation.tool.toolDiameter)),
                                 entry: entry)

            case .facing:
                return .facing(direction: direction,
                               extensionLength: 0,
                               angle: options.facingAngle)

            case .slotting:
                // The pattern only matters together with `.fromOpenEnd` entry; for a plunge, ramp or
                // helix entry the engine just traces the centre line.
                return .slotting(depthPerPass: options.slotDepthPerPass,
                                 pattern: .raster,
                                 entry: entry)

            case .engrave:
                return .engrave(entry: entry)

            case .drilling:
                return .drilling(peckDepth: options.drillUsesPecking ? options.drillPeckDepth : nil)

            case .counterbore:
                return .counterbore(diameter: options.counterboreDiameter,
                                    depth: options.counterboreDepth,
                                    direction: direction,
                                    entry: entry)

            case .boring:
                return .boring(targetDiameter: options.boreTargetDiameter,
                               dwellTime: options.boreUsesDwell ? options.boreDwellTime : nil,
                               shiftRetract: options.boreShiftRetract)

            case .threadMilling:
                return .threadMilling(pitch: options.threadPitch,
                                      isInternal: options.threadIsInternal,
                                      direction: options.threadHandedness,
                                      radialPasses: options.threadRadialPasses,
                                      targetDiameter: options.threadTargetDiameter)

            case .chamfer:
                let side: SC.CutSide
                switch options.chamferSide {
                    case .outside:   side = .outside
                    case .inside:    side = .inside
                    case .onContour: side = .onContour
                }
                // The depth always comes from the width and the V-bit's angle.
                let params = SC.ChamferParams(width: options.chamferWidth,
                                              side: side,
                                              direction: direction,
                                              edge: options.chamferUsesBottomEdge ? .bottom : .top,
                                              // Where the selected edge really is (nil: the stock's top).
                                              edgeZ: options.chamferEdgeZ,
                                              tipOffset: options.chamferTipOffset)
                return .chamfer(params: params)
        }
    }

    static func makePocketPattern(from options: OperationSettings, toolDiameter: Double) -> SC.PocketClearingPattern {
        switch options.pocketPattern {
            case .offset:
                return .offset
            case .raster:
                return .raster
            case .spiral:
                return .spiral(direction: options.pocketSpiral)
            case .trochoidal:
                // `radialEngagement` is a fraction of the tool radius; the pocket ignores `loopRadius`.
                return .trochoidal(settings: SC.TrochoidalSettings(radialEngagement: options.pocketTrochoidalPitch / 100,
                                                                   loopRadius: 0))
            case .adaptive:
                // `optimalLoad` is in mm; the app stores a percentage of the tool diameter.
                return .adaptive(settings: SC.AdaptiveSettings(optimalLoad: toolDiameter * options.pocketAdaptiveLoadPercent / 100))
            case .concentric:
                return .concentric(direction: options.pocketSpiral)
        }
    }

    static func makeEntry(from ramping: RampingSettings, toolDiameter: Double) -> SC.EntryStrategy {
        guard ramping.enabled else {
            return .plunge
        }
        switch ramping.type {
            case .none:
                return .plunge
            case .linear:
                return .ramp(angleDegrees: ramping.angle)
            case .helix:
                return .helix(rampAngleDegrees: ramping.angle)
        }
    }

    /// The library always starts cutting from the top of the stock (Z0). When
    /// the user's Start Z is lower than that, the passes that would only cut
    /// air above it are dropped so the job effectively starts at Start Z.
    static func droppingPasses(above startZ: Double, from toolpath: SC.OutputToolpath) -> SC.OutputToolpath {
        guard startZ < 0 else {
            return toolpath
        }

        let kept = toolpath.passes.filter { $0.depthZ <= startZ + 1e-9 }
        guard kept.count != toolpath.passes.count else {
            return toolpath
        }

        var result = toolpath
        result.passes = kept.enumerated().map { index, pass in
            SC.ToolpathPass(passIndex: index, depthZ: pass.depthZ, waypoints: pass.waypoints)
        }
        return result
    }
}


// MARK: - Diagnostics (PerfLog)

extension OperationGenerator {

    /// What we hand to the engine. `entities` is the number of line/arc pieces the
    /// contours are chained from — SVG curves are flattened to short lines on import,
    /// so a visually simple shape can still be tens of thousands of entities.
    static func logJobSummary(for operation: OperationData, contours: [SC.Contour]) {
        let entityCounts = contours.map { $0.entities.count }
        let totalEntities = entityCounts.reduce(0, +)
        let expectedPasses = operation.stepDown > 0
            ? Int((abs(operation.endZ - min(operation.startZ, 0)) / operation.stepDown).rounded(.up))
            : 0
        let ramp = operation.ramping.enabled
            ? "\(operation.ramping.type) angle=\(operation.ramping.angle)° length=\(operation.ramping.length)"
            : "off"

        PerfLog.log("gen", "job '\(operation.name)': \(operation.targets.count) shape(s) → \(contours.count) contour(s), "
                    + "\(totalEntities) entities (largest contour: \(entityCounts.max() ?? 0))")
        let kindLabel = operation.options.kind == .contour
            ? "contour/\(operation.contour)"
            : "\(operation.options.kind)"
        var stock = ""
        if operation.leavesStock {
            let finishing = operation.options.finishingPass ? " + finishing pass" : ""
            stock = "stock to leave \(operation.options.stockToLeave) mm\(finishing) · "
        }
        PerfLog.log("gen", "job '\(operation.name)': \(kindLabel) · tool Ø\(operation.tool.toolDiameter) · "
                    + stock
                    + "stepdown \(operation.stepDown) · stepover \(operation.stepOverPercent)% (\(operation.stepOverMM.fixed(2)) mm) · Z \(operation.startZ)…\(operation.endZ) "
                    + "(≈\(expectedPasses) passes) · ramp: \(ramp)")
    }

    /// Size and shape of what the engine produced.
    static func logStats(of outputs: [SC.OutputToolpath], label: String) {
        var passes = 0
        var waypoints = 0
        var rapid = 0, linear = 0, arcCW = 0, arcCCW = 0
        var perPass: [Int] = []
        var waypointStride = 0

        for output in outputs {
            for pass in output.passes {
                passes += 1
                waypoints += pass.waypoints.count
                perPass.append(pass.waypoints.count)

                if waypointStride == 0, let first = pass.waypoints.first {
                    waypointStride = MemoryLayout.stride(ofValue: first)
                }
                for waypoint in pass.waypoints {
                    switch waypoint.motion {
                    case .rapid: rapid += 1
                    case .linear: linear += 1
                    case .arcCW: arcCW += 1
                    case .arcCCW: arcCCW += 1
                    }
                }
            }
        }

        let megabytes = Double(waypoints * waypointStride) / 1_048_576
        let average = passes > 0 ? waypoints / passes : 0
        PerfLog.log("gen", "\(label): \(outputs.count) toolpath(s), \(passes) pass(es), \(waypoints) waypoints "
                    + "(rapid \(rapid), linear \(linear), arcCW \(arcCW), arcCCW \(arcCCW))")
        PerfLog.log("gen", "\(label): waypoints/pass min \(perPass.min() ?? 0) · avg \(average) · max \(perPass.max() ?? 0) · "
                    + "first passes \(Array(perPass.prefix(6))) · ≈\(megabytes.fixed(0)) MB in memory "
                    + "(\(waypointStride) B per waypoint, arrays only)")
    }
}
