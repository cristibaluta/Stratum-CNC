//
//  StockSpec.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 29.11.2026.
//

import Foundation

/// A rectangular stock block as a header declares it, in millimeters.
/// Deliberately a plain value type rather than `StockMaterial`, so header
/// parsing stays free of the CAM module — map it to a
/// `StockMaterial.rectangular` where the header is applied.
struct StockSpec: Sendable, Equatable {
    /// Extent along the machine's X axis.
    var sizeX: Double
    /// Extent along the machine's Y axis.
    var sizeY: Double
    /// Thickness, along Z.
    var sizeZ: Double
    /// Material name as the header writes it ("Aluminum"); `nil` when it
    /// doesn't say.
    var material: String? = nil
}
