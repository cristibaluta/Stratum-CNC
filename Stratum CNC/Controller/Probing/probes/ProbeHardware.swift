//
//  ProbeHardware.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 01.12.2026.
//

import Foundation

/// The probing tools. All of them find Z and XY by touching the stock; the difference is what they
/// can touch. The laser on the laser probe is only an indicator that shows where the tip is over
/// the workpiece: it does not measure anything.
enum ProbeHardware: String, CaseIterable, Identifiable, Codable {
    /// Detects contact through the stock, so the stock has to be metal.
    case metal
    /// A ruby ball: works on any stock.
    case ruby
    /// A wired probe with a laser indicator. It touches the stock like the ruby probe.
    case laser

    /// A value saved by an older version that is not known any more becomes the ruby.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ProbeHardware(rawValue: raw) ?? .ruby
    }

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
            case .metal: "3D Probe Rod"
            case .ruby: "3D Wired Probe"
            case .laser: "Laser Wired Probe"
        }
    }

    /// A short name for the progress row.
    var shortTitle: String {
        switch self {
            case .metal: "Probe rod"
            case .ruby: "Wired probe"
            case .laser: "Laser probe"
        }
    }

    /// The tip diameter of a probe whose tip is fixed, or nil when the person enters it.
    /// PLACEHOLDER for the laser probe: set it to the real tip diameter.
    var fixedTipDiameter: Double? {
        switch self {
            case .metal, .ruby: nil
            case .laser: 2.0
        }
    }

    /// Whether the person enters the tip diameter for this probe.
    var hasEditableDiameter: Bool {
        fixedTipDiameter == nil
    }

    /// What the diameter field is called for this probe.
    var diameterTitle: String {
        switch self {
            case .metal: "Rod diameter"
            case .ruby: "Ruby tip diameter"
            case .laser: "Tip diameter"
        }
    }

    /// The part that touches the stock, for sentences ("The ruby tip is Ø2 mm").
    var tipName: String {
        switch self {
            case .metal: "rod"
            case .ruby: "ruby tip"
            case .laser: "probe tip"
        }
    }

    var detail: String {
        switch self {
            case .metal: "Conductive stock only"
            case .ruby: "Any stock"
            case .laser: "Any stock, laser indicator"
        }
    }

    var explanation: String {
        switch self {
            case .metal: "The 3D probe rod only works on conductive metallic stock."
            case .ruby: "The 3D wired probe has a ruby ball tip and works on any stock: metal, wood, plastic and composites."
            case .laser: "The laser wired probe touches the stock like the 3D wired probe and works on any stock. Its laser is only an indicator: it shows where the tip is over the workpiece and does not measure anything."
        }
    }
}
