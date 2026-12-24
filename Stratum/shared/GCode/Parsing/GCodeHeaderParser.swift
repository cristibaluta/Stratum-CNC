//
//  GCodeHeader.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 18.09.2026.
//

import Foundation

/// Reads one CAM package's header dialect. `GCodeParser` hands every
/// registered parser the leading comment block of the file, in order, and
/// uses the first one that recognises it — so adding support for another CAM
/// is a new conforming type plus one entry in `GCodeParser.init`.
protocol GCodeHeaderParser {
    /// `headerLines` is the file's leading comment/blank block, without line
    /// endings. Returns `nil` when this isn't a header this parser understands,
    /// so the next parser gets a chance.
    func parse(headerLines: [String]) -> GCodeHeader?
}
