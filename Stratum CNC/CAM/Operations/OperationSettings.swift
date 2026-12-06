//
//  OperationSettings.swift
//  Stratum CNC
//
//  What an operation *does* (contour, pocket, drill…) and the options that only make sense
//  for that operation. Mirrors StratumCAM's `SC.MachiningOperation`; the translation lives in
//  `OperationGenerator.makeOperation(from:)`.
//
//  All operations' options are kept side by side in one flat struct, so switching the
//  operation back and forth in the UI doesn't lose what was typed for the other ones.
//

import Foundation
import StratumCAM

struct OperationSettings: Codable, Hashable {

    /// Which of the library's operations this is (a rest operation is a `.pocket`: see `isRest`).
    var kind: SC.MachiningOperation.Kind = .contour
    var direction: SC.CutDirection = .climb

    // Stock to leave (pocket, and contour cut on a side: see `SC.OperationRequirements.usesAllowance`)
    /// Material the roughing leaves on the walls and, for a pocket, the floor, mm.
    var stockToLeave: Double = 0
    /// Cut the stock to leave away with a finishing pass. Only matters while `stockToLeave` > 0.
    var finishingPass: Bool = false

    // Pocket
    var pocketPattern: SC.PocketClearingPattern.Kind = .offset
    var pocketSpiral: SC.SpiralDirection = .outsideIn
    /// Trochoidal forward pitch per loop, as a percentage of the tool radius.
    var pocketTrochoidalPitch: Double = 50
    /// Adaptive clearing: the radial engagement the tool is kept at, as a percentage of the
    /// tool diameter (like the stepover). The library takes mm: see `OperationData.adaptiveLoadMM`.
    var pocketAdaptiveLoadPercent: Double = 25
    /// How far the pocket's outline is pushed out on each side of its box, mm (0 by default),
    /// for a pocket that runs out through the edge of the part. See `SC.Contour.extendedOutline`.
    var pocketExtension: FacingSides = .none
    /// Only set while decoding a project saved when the load was in mm; `OperationData` converts
    /// it with the saved tool's diameter and clears it. Never encoded.
    var legacyAdaptiveLoadMM: Double? = nil

    // Rest machining
    /// The pocket this rest operation cleans the corners of (see `isRest`).
    /// Linked by id: the corners are recomputed from that pocket on every Generate.
    var restSourceID: UUID? = nil

    /// A rest operation: a pocket cut with a smaller tool in the corners of the pocket it is
    /// linked to. Not an operation of the library (it is described to it as an offset pocket,
    /// see `OperationGenerator.makeOperation(from:)`), so it is a pocket with a source.
    var isRest: Bool {
        kind == .pocket && restSourceID != nil
    }

    /// Name shown for the operation, auto-names of operations included.
    var title: String {
        isRest ? "Rest" : kind.title
    }

    /// SF Symbol of the operation.
    var symbol: String {
        isRest ? "angle" : kind.symbol
    }

    /// What the operation does, for the picker and the panel.
    var summary: String {
        isRest
            ? "Cuts the corners the pocket's larger tool couldn't reach, with a smaller tool. Linked to its pocket: no shapes to select."
            : kind.summary
    }

    /// What to select on the canvas; `nil` when there is nothing to select or it depends on the slot source.
    var selectionHint: String? {
        isRest ? nil : kind.selectionHint
    }

    // Contour
    /// Holding tabs left in the cut, in the order the form lists them.
    var contourTabs: [SC.HoldingTab] = []
    /// The approach before the cut and the move off it afterwards. `nil` = none (the tool
    /// goes straight in / out). A ramp or helix entry is made at the lead-in's start point.
    var contourLeadIn: SC.LeadInOut? = nil
    var contourLeadOut: SC.LeadInOut? = nil

    // Facing
    /// Face the whole stock instead of the bounding box of the selected shapes. The selected
    /// shapes are kept (so switching back restores them) but ignored while this is on.
    var facingWholeStock: Bool = false
    /// How far the passes run past each side of the selection's bounding box, mm (0 by default).
    /// Ignored while `facingWholeStock` is on. See `FacingSides`.
    var facingSides: FacingSides = .none
    /// Direction of the facing passes in the XY plane, degrees. 0 runs them along X
    /// (horizontal lines), 90 along Y (vertical lines).
    var facingAngle: Double = 0

    // Slot
    var slotSource: SlotSource = .outline
    var slotDepthPerPass: Double = 0.5

    // Drill
    var drillUsesPecking: Bool = false
    var drillPeckDepth: Double = 1

    // Counterbore
    var counterboreDiameter: Double = 8
    var counterboreDepth: Double = 3

    // Bore
    var boreTargetDiameter: Double = 6
    var boreUsesDwell: Bool = false
    /// Seconds.
    var boreDwellTime: Double = 0.5
    var boreShiftRetract: Bool = true

    // Chamfer
    /// Horizontal width of the bevel, mm.
    var chamferWidth: Double = 0.5
    var chamferSide: SC.CutSide = .outside
    /// The selected edge is the bevel's lower edge (the part's wall) instead of its upper one.
    /// A single picked edge is a top edge; a picked chamfer face (both of its rails) is cut from
    /// its bottom edge.
    var chamferUsesBottomEdge: Bool = false
    /// The Z of the picked STEP edge, read from the geometry (0 = the top of the stock). `upper` and
    /// `lower` differ when a chamfer was picked by its face (its two rails); a single edge has the
    /// same height for both. `nil` when the shapes aren't from a STEP model: the library's default
    /// then applies (the bevel's top at the top of the stock).
    var chamferUpperEdgeZ: Double? = nil
    var chamferLowerEdgeZ: Double? = nil
    /// Height above the tool's tip at which the bevel's lowest point is cut, mm. 0 uses the tip;
    /// more cuts with a higher part of the flank (wear compensation).
    var chamferTipOffset: Double = 0

    // Thread mill
    var threadTargetDiameter: Double = 3
    var threadPitch: Double = 0.5
    var threadRadialPasses: Int = 3
    var threadIsInternal: Bool = true
    var threadHandedness: SC.ThreadDirection = .rightHand
    /// "Custom" was picked in the standard thread dropdown, which unlocks the diameter and pitch.
    var threadIsCustom: Bool = false

    /// Keys of older projects.
    private enum LegacyCodingKeys: String, CodingKey {
        case pocketAdaptiveLoad
        /// The one extension of every side, before each side had its own.
        case facingExtension
    }

    private enum CodingKeys: String, CodingKey {
        case kind, direction
        case stockToLeave, finishingPass
        case restSourceID
        case pocketPattern, pocketSpiral, pocketTrochoidalPitch, pocketAdaptiveLoadPercent, pocketExtension
        case contourTabs, contourLeadIn, contourLeadOut
        case facingWholeStock, facingSides, facingAngle
        case slotSource, slotDepthPerPass
        case chamferWidth, chamferSide, chamferUsesBottomEdge, chamferTipOffset, chamferUpperEdgeZ, chamferLowerEdgeZ
        case drillUsesPecking, drillPeckDepth
        case counterboreDiameter, counterboreDepth
        case boreTargetDiameter, boreUsesDwell, boreDwellTime, boreShiftRetract
        case threadPitch, threadIsInternal, threadHandedness, threadRadialPasses, threadTargetDiameter, threadIsCustom
    }
}

// In an extension so the memberwise / default initializers survive.
extension OperationSettings {

    /// Every key is optional, so projects saved before an option existed still open,
    /// and options can be added later without breaking saved projects.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = OperationSettings()

        // Projects saved when a rest operation had a kind of its own ("restMachining"): it is a
        // pocket now, told apart by its `restSourceID`.
        if let rawKind = try c.decodeIfPresent(String.self, forKey: .kind) {
            kind = rawKind == "restMachining" ? .pocket : (SC.MachiningOperation.Kind(rawValue: rawKind) ?? d.kind)
        } else {
            kind = d.kind
        }
        direction = try c.decodeLegacyOption(SC.CutDirection.self, forKey: .direction) ?? d.direction
        stockToLeave = try c.decodeIfPresent(Double.self, forKey: .stockToLeave) ?? d.stockToLeave
        finishingPass = try c.decodeIfPresent(Bool.self, forKey: .finishingPass) ?? d.finishingPass
        restSourceID = try c.decodeIfPresent(UUID.self, forKey: .restSourceID)
        pocketPattern = try c.decodeLegacyOption(SC.PocketClearingPattern.Kind.self, forKey: .pocketPattern) ?? d.pocketPattern
        pocketSpiral = try c.decodeLegacyOption(SC.SpiralDirection.self, forKey: .pocketSpiral) ?? d.pocketSpiral
        pocketTrochoidalPitch = try c.decodeIfPresent(Double.self, forKey: .pocketTrochoidalPitch) ?? d.pocketTrochoidalPitch
        if let percent = try c.decodeIfPresent(Double.self, forKey: .pocketAdaptiveLoadPercent) {
            pocketAdaptiveLoadPercent = percent
        } else {
            // Projects saved when the load was in mm
            let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
            legacyAdaptiveLoadMM = try legacy.decodeIfPresent(Double.self, forKey: .pocketAdaptiveLoad)
        }
        pocketExtension = try c.decodeIfPresent(FacingSides.self, forKey: .pocketExtension) ?? d.pocketExtension
        contourTabs = try c.decodeIfPresent([SC.HoldingTab].self, forKey: .contourTabs) ?? d.contourTabs
        contourLeadIn = try c.decodeIfPresent(SC.LeadInOut.self, forKey: .contourLeadIn) ?? d.contourLeadIn
        contourLeadOut = try c.decodeIfPresent(SC.LeadInOut.self, forKey: .contourLeadOut) ?? d.contourLeadOut
        facingWholeStock = try c.decodeIfPresent(Bool.self, forKey: .facingWholeStock) ?? d.facingWholeStock
        let legacyExtension = try decoder.container(keyedBy: LegacyCodingKeys.self)
            .decodeIfPresent(Double.self, forKey: .facingExtension)
        if c.contains(.facingSides) {
            facingSides = try FacingSides(from: c.superDecoder(forKey: .facingSides), legacyLength: legacyExtension ?? 1)
        } else if let legacyExtension {
            facingSides = .all(legacyExtension)
        } else {
            facingSides = d.facingSides
        }
        facingAngle = try c.decodeIfPresent(Double.self, forKey: .facingAngle) ?? d.facingAngle
        slotSource = try c.decodeIfPresent(SlotSource.self, forKey: .slotSource) ?? d.slotSource
        chamferWidth = try c.decodeIfPresent(Double.self, forKey: .chamferWidth) ?? d.chamferWidth
        chamferSide = try c.decodeIfPresent(SC.CutSide.self, forKey: .chamferSide) ?? d.chamferSide
        chamferUsesBottomEdge = try c.decodeIfPresent(Bool.self, forKey: .chamferUsesBottomEdge) ?? d.chamferUsesBottomEdge
        chamferTipOffset = try c.decodeIfPresent(Double.self, forKey: .chamferTipOffset) ?? d.chamferTipOffset
        chamferUpperEdgeZ = try c.decodeIfPresent(Double.self, forKey: .chamferUpperEdgeZ)
        chamferLowerEdgeZ = try c.decodeIfPresent(Double.self, forKey: .chamferLowerEdgeZ)
        slotDepthPerPass = try c.decodeIfPresent(Double.self, forKey: .slotDepthPerPass) ?? d.slotDepthPerPass
        drillUsesPecking = try c.decodeIfPresent(Bool.self, forKey: .drillUsesPecking) ?? d.drillUsesPecking
        drillPeckDepth = try c.decodeIfPresent(Double.self, forKey: .drillPeckDepth) ?? d.drillPeckDepth
        counterboreDiameter = try c.decodeIfPresent(Double.self, forKey: .counterboreDiameter) ?? d.counterboreDiameter
        counterboreDepth = try c.decodeIfPresent(Double.self, forKey: .counterboreDepth) ?? d.counterboreDepth
        boreTargetDiameter = try c.decodeIfPresent(Double.self, forKey: .boreTargetDiameter) ?? d.boreTargetDiameter
        boreUsesDwell = try c.decodeIfPresent(Bool.self, forKey: .boreUsesDwell) ?? d.boreUsesDwell
        boreDwellTime = try c.decodeIfPresent(Double.self, forKey: .boreDwellTime) ?? d.boreDwellTime
        boreShiftRetract = try c.decodeIfPresent(Bool.self, forKey: .boreShiftRetract) ?? d.boreShiftRetract
        threadPitch = try c.decodeIfPresent(Double.self, forKey: .threadPitch) ?? d.threadPitch
        threadIsInternal = try c.decodeIfPresent(Bool.self, forKey: .threadIsInternal) ?? d.threadIsInternal
        threadHandedness = try c.decodeLegacyOption(SC.ThreadDirection.self, forKey: .threadHandedness) ?? d.threadHandedness
        threadRadialPasses = try c.decodeIfPresent(Int.self, forKey: .threadRadialPasses) ?? d.threadRadialPasses
        threadTargetDiameter = try c.decodeIfPresent(Double.self, forKey: .threadTargetDiameter) ?? d.threadTargetDiameter
        threadIsCustom = try c.decodeIfPresent(Bool.self, forKey: .threadIsCustom) ?? d.threadIsCustom
    }
}

private extension KeyedDecodingContainer {

    /// Decodes one of the library's option enums. Projects saved before the app used them
    /// stored the title instead ("Climb", "Right-hand", "Outside in"), so a value that isn't
    /// a raw value is matched to a case ignoring case, spaces and hyphens.
    func decodeLegacyOption<T: RawRepresentable & CaseIterable>(_ type: T.Type,
                                                                forKey key: Key) throws -> T? where T.RawValue == String {
        guard let stored = try decodeIfPresent(String.self, forKey: key) else {
            return nil
        }
        if let exact = T(rawValue: stored) {
            return exact
        }
        func normalized(_ text: String) -> String {
            text.filter { $0.isLetter || $0.isNumber }.lowercased()
        }
        return T.allCases.first { normalized($0.rawValue) == normalized(stored) }
    }
}

extension OperationSettings {

    /// The Z of the selected chamfer edge: the lower rail's height for a bottom edge, the upper
    /// one's for a top edge. `nil` when it isn't read from geometry.
    var chamferEdgeZ: Double? {
        chamferUsesBottomEdge ? chamferLowerEdgeZ : chamferUpperEdgeZ
    }
}
