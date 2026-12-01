//
//  ProbeGlyphContainer.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 01.12.2026.
//

import SwiftUI

/// Shows the glyph of a probe, centered, with a 40 pt margin all around it. The glyph is
/// scaled to fit what is left, so the container's frame alone decides how large it is.
struct ProbeGlyphContainer: View {

    /// The margin between the container's edge and the glyph.
    static let padding: CGFloat = 40

    let hardware: ProbeHardware

    var body: some View {
        glyph
            .padding(Self.padding)
    }

    @ViewBuilder
    private var glyph: some View {
        switch hardware {
            case .ruby: WiredProbeGlyph()
            case .laser: LaserProbeGlyph()
            case .metal: ProbeRodGlyph()
        }
    }
}
