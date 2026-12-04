//
//  MachineLayout.swift
//  Stratum CNC
//
//  Where the work bed and the anchors sit in the machine's own
//  coordinates (MCS), which is also the frame the controller's canvas is
//  drawn in.
//
//  Home (0, 0) is the bed's top-right corner and the bed extends to
//  `-bedSize` at the bottom-left, so every position on the canvas reads as
//  a real machine coordinate. Three things sit at three places:
//
//      work bed                  fixed:  -bedSize … (0, 0)
//      anchor, stock, axes       at the active anchor's inside corner
//      toolpath, tool, bounds    at the work origin = active anchor + G-code offset
//
//  Only X and Y are in machine coordinates. Z stays relative to the work
//  origin (0 at the top of the stock): the machine's Z offset depends on how
//  the job is touched off, which the canvas doesn't know.
//

import Foundation
import simd
import RCPreferences

/// Something the work is clamped against, and where its reference corner is in machine
/// coordinates: the inside corner of an L bracket, the bottom-left corner of a vise. The
/// built-in ones can't be removed; the rest are added in the anchor settings.
struct Anchor: Codable, Equatable, Identifiable {

    var id: String
    var name: String
    /// Where it sits, shown next to the name ("bottom-left").
    var detail: String
    var position: SIMD2<Float>
    var isBuiltIn: Bool

    static let bracketBottomLeftID = "bracketBottomLeft"
    static let bracketCenterID = "bracketCenter"
    static let lowProfileViseID = "lowProfileVise"

    /// The original drawing: a 15 mm bracket flush with the bed's bottom-left corner, and a
    /// bracket whose corner is at the bed's center. The vise position is a placeholder until
    /// it is measured. Enter the machine's real values in the anchor settings.
    static let builtIn: [Anchor] = [
        Anchor(id: bracketBottomLeftID, name: "L bracket", detail: "bottom-left",
               position: SIMD2<Float>(-185, -185), isBuiltIn: true),
        Anchor(id: bracketCenterID, name: "L bracket", detail: "center",
               position: SIMD2<Float>(-100, -100), isBuiltIn: true),
        Anchor(id: lowProfileViseID, name: "Makera low profile vise", detail: "bottom-left",
               position: SIMD2<Float>(-185, -185), isBuiltIn: true)
    ]
}

struct MachineLayout: Codable, Equatable {

    /// The bed spans `-bedSize` … `(0, 0)` in machine coordinates.
    var bedSize = SIMD2<Float>(200, 200)

    /// The built-in anchors first, then the ones added by hand.
    var anchors = Anchor.builtIn

    /// Id of the anchor the work is clamped against.
    var selectedID = Anchor.bracketBottomLeftID

    init() {}

    // Saved layouts changed shape twice: first two fixed anchors (`anchor1`, `anchor2`), then
    // three named ones with an Int `selected`. Both are read; what is missing gets the defaults.
    private enum CodingKeys: String, CodingKey {
        case bedSize, anchors, selectedID
        case selected, anchor1, anchor2, bracketBottomLeft, bracketCenter, lowProfileVise
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bedSize = try container.decodeIfPresent(SIMD2<Float>.self, forKey: .bedSize) ?? bedSize

        var saved = try container.decodeIfPresent([Anchor].self, forKey: .anchors) ?? []
        if saved.isEmpty {
            func position(_ key: CodingKeys, _ legacyKey: CodingKeys?, _ id: String) throws -> SIMD2<Float> {
                if let value = try container.decodeIfPresent(SIMD2<Float>.self, forKey: key) {
                    return value
                }
                if let legacyKey, let value = try container.decodeIfPresent(SIMD2<Float>.self, forKey: legacyKey) {
                    return value
                }
                return Anchor.builtIn.first { $0.id == id }?.position ?? .zero
            }
            saved = Anchor.builtIn
            let keys: [(CodingKeys, CodingKeys?)] = [(.bracketBottomLeft, .anchor1),
                                                      (.bracketCenter, .anchor2),
                                                      (.lowProfileVise, nil)]
            for (index, (key, legacyKey)) in keys.enumerated() {
                saved[index].position = try position(key, legacyKey, saved[index].id)
            }
        }

        // The built-in ones always exist, with their own names; only their position is saved.
        var merged = Anchor.builtIn
        for index in merged.indices {
            if let match = saved.first(where: { $0.id == merged[index].id }) {
                merged[index].position = match.position
            }
        }
        anchors = merged + saved.filter { !$0.isBuiltIn }

        if let id = try container.decodeIfPresent(String.self, forKey: .selectedID) {
            selectedID = id
        } else if let legacy = try container.decodeIfPresent(Int.self, forKey: .selected) {
            selectedID = [Anchor.bracketBottomLeftID, Anchor.bracketCenterID, Anchor.lowProfileViseID][
                max(0, min(2, legacy - 1))]
        }
        if !anchors.contains(where: { $0.id == selectedID }) {
            selectedID = Anchor.bracketBottomLeftID
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bedSize, forKey: .bedSize)
        try container.encode(anchors, forKey: .anchors)
        try container.encode(selectedID, forKey: .selectedID)
    }

    /// The anchor in use.
    var selected: Anchor {
        anchors.first { $0.id == selectedID } ?? anchors[0]
    }

    /// Reference corner of the anchor in use, in machine coordinates.
    var activeAnchor: SIMD2<Float> {
        selected.position
    }

    /// Adds an anchor starting at the position of the one in use, and selects it.
    mutating func addAnchor() {
        let number = anchors.filter { !$0.isBuiltIn }.count + 1
        let anchor = Anchor(id: UUID().uuidString, name: "Anchor \(number)", detail: "custom",
                            position: activeAnchor, isBuiltIn: false)
        anchors.append(anchor)
        selectedID = anchor.id
    }

    /// Removes a custom anchor. If it was the one in use, the first anchor takes over.
    mutating func removeAnchor(id: String) {
        guard let anchor = anchors.first(where: { $0.id == id }), !anchor.isBuiltIn else {
            return
        }
        anchors.removeAll { $0.id == id }
        if selectedID == id {
            selectedID = anchors[0].id
        }
    }

    /// The bed's far (bottom-left) corner.
    var bedMin: SIMD2<Float> {
        -bedSize
    }

    /// The bed's home (top-right) corner: machine (0, 0).
    var bedMax: SIMD2<Float> {
        .zero
    }

    /// Machine position of the job's origin: the anchor's inside corner
    /// plus the G-code offset (`CanvasSceneModel.xyOffset`).
    func workOrigin(xyOffset: SIMD2<Float>) -> SIMD2<Float> {
        activeAnchor + xyOffset
    }

    /// Puts the built-in anchors back at their default positions. The added ones are kept.
    mutating func resetAnchors() {
        for builtIn in Anchor.builtIn {
            if let index = anchors.firstIndex(where: { $0.id == builtIn.id }) {
                anchors[index].position = builtIn.position
            }
        }
    }

    // MARK: Persistence

    static func load() -> MachineLayout {
        RCPreferences<ControllerKey>().decoded(MachineLayout.self, forKey: .machineLayout) ?? MachineLayout()
    }

    func save() {
        RCPreferences<ControllerKey>().setEncoded(self, forKey: .machineLayout)
    }
}
