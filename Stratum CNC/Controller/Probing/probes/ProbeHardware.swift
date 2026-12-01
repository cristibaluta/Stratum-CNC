//
//  ProbeHardware.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 01.12.2026.
//

import Foundation

/// The probing tools. The 3D probe rod (`metal`) and the 3D wired probe (`ruby`) are touched the same way; the
/// difference is what they can touch. The laser touches nothing: the person
/// focuses it on the surface, and it only finds a height (Z).
enum ProbeHardware: String, CaseIterable, Identifiable, Codable {
    /// Detects contact through the stock, so the stock has to be metal.
    case metal
    /// A ruby ball: works on any stock.
    case ruby
    /// The laser module's beam, focused by eye on the surface. No contact, so
    /// any stock works, but it can only set Z.
    case laser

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

    /// Touches the stock (and so has a ball and a trigger to check).
    var isContact: Bool {
        self != .laser
    }

    /// The tools that can be offered for `kind`. The laser only finds a height.
    static func options(for kind: ProbingKind) -> [ProbeHardware] {
        kind == .zSurface ? allCases : allCases.filter { $0 != .laser }
    }

    /// What the diameter field is called for this probe.
    var diameterTitle: String {
        switch self {
            case .metal: "Rod diameter"
            case .ruby: "Ruby tip diameter"
            case .laser: "Diameter"
        }
    }

    /// The part that touches the stock, for sentences ("The ruby tip is Ø2 mm").
    var tipName: String {
        switch self {
            case .metal: "rod"
            case .ruby: "ruby tip"
            case .laser: "laser"
        }
    }

    var detail: String {
        switch self {
            case .metal: "Conductive stock only"
            case .ruby: "Any stock"
            case .laser: "Z only"
        }
    }

    var explanation: String {
        switch self {
            case .metal: "The 3D probe rod only works on conductive metallic stock."
            case .ruby: "The 3D wired probe has a ruby ball tip and works on any stock: metal, wood, plastic and composites."
            case .laser: "The laser probe can find only the Z, do a heightmap measurement, and show the work area."
        }
    }
}
