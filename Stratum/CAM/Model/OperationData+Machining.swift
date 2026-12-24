//
//  OperationData+Operation.swift
//  Stratum CNC
//
//  Lets the form built by `SC.MachiningOperation.formFields` edit a `OperationData`.
//
//  Reading goes through `OperationGenerator.makeOperation(from:)`, the same translation the
//  generator uses, so the form always shows exactly what would be generated. Writing is its
//  inverse: whatever `formFields` hands back is stored in the app's own (Codable) settings.
//
//  What is deliberately *not* written back, because the app keeps it elsewhere or doesn't
//  offer it:
//   - the entry strategy: it lives in `OperationData.ramping`, edited by the ramping editor
//   - contour holding tabs: edited in `HoldingTabsEditor` straight on `OperationSettings.contourTabs`
//   - the slot clearing pattern: not stored yet
//

import Foundation
import StratumCAM

extension OperationData {

    var machiningOperation: SC.MachiningOperation {
        get {
            OperationGenerator.makeOperation(from: self)
        }
        set {
            apply(newValue)
        }
    }

    private mutating func apply(_ newValue: SC.MachiningOperation) {
        // Every operation that has a direction stores it in the same place.
        if let direction = newValue.direction {
            options.direction = direction
        }

        switch newValue {

            case .facing(_, _, let angle):
                // The extension is per side (`facingSides`), not the library's single length
                options.facingAngle = angle

            case .slotting(let depthPerPass, _, _):
                options.slotDepthPerPass = depthPerPass

            case .threadMilling(let pitch, let isInternal, let direction, let radialPasses, let targetDiameter):
                options.threadPitch = pitch
                options.threadIsInternal = isInternal
                options.threadHandedness = direction
                options.threadRadialPasses = radialPasses
                options.threadTargetDiameter = targetDiameter

            case .engrave:
                break

            case .contour(let side, _, _, let leadIn, let leadOut, _):
                contour = side
                options.contourLeadIn = leadIn
                options.contourLeadOut = leadOut

            case .pocket(_, let pattern, _), .pocket3D(_, let pattern, _):
                switch pattern {
                    case .offset:
                        options.pocketPattern = .offset
                    case .raster:
                        options.pocketPattern = .raster
                    case .spiral(let spiralDirection):
                        options.pocketPattern = .spiral
                        options.pocketSpiral = spiralDirection
                    case .trochoidal(let settings):
                        options.pocketPattern = .trochoidal
                        // The app keeps the loop pitch as a percentage of the tool radius.
                        options.pocketTrochoidalPitch = settings.radialEngagement * 100
                    case .concentric(let spiralDirection):
                        options.pocketPattern = .concentric
                        options.pocketSpiral = spiralDirection
                    case .adaptive(let settings):
                        options.pocketPattern = .adaptive
                        // The library speaks mm; the app keeps a percentage of the tool diameter.
                        let diameter = Double(tool.toolDiameter)
                        if diameter > 0 {
                            options.pocketAdaptiveLoadPercent = Self.clampedAdaptiveLoad(settings.optimalLoad / diameter * 100)
                        }
                }

            case .drilling(let peckDepth):
                options.drillUsesPecking = peckDepth != nil
                if let peckDepth {
                    options.drillPeckDepth = peckDepth
                }

            case .chamfer(let params):
                options.chamferWidth = params.width
                options.chamferSide = params.side
                options.chamferUsesBottomEdge = params.edge == .bottom
                options.chamferTipOffset = params.tipOffset
                options.chamferUpperEdgeZ = params.edgeZ
                options.chamferLowerEdgeZ = params.edgeZ

            case .boring(let targetDiameter, let dwellTime, let shiftRetract):
                options.boreTargetDiameter = targetDiameter
                options.boreUsesDwell = dwellTime != nil
                if let dwellTime {
                    options.boreDwellTime = dwellTime
                }
                options.boreShiftRetract = shiftRetract

            case .counterbore(let diameter, let depth, _, _):
                options.counterboreDiameter = diameter
                options.counterboreDepth = depth
        }
    }
}
