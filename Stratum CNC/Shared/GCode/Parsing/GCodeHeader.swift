//
//  GCodeHeader.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 29.11.2026.
//

import Foundation
import simd

/// Metadata a CAM package embeds in a comment block at the top of a program
struct GCodeHeader: Sendable, Equatable {
    /// Tools declared by the header, keyed by tool number (the `T` in
    /// `T4 M6`). Built from what the header says (`Tool(fromHeader:…)`), not from the library.
    var tools: [Int: Tool] = [:]

    /// XY position of the part relative to the work origin
    var xyOffset: SIMD2<Float>? = nil

    /// Stock the header says the program was made for. `nil` when the
    /// header doesn't say.
    var stock: StockSpec? = nil
}
