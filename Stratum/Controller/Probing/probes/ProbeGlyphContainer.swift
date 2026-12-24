//
//  ProbeGlyphContainer.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 01.12.2026.
//

import SwiftUI

/// Shows the glyph of a probe, centered, with a 40 pt margin all around it. The glyph is
/// scaled to fit what is left, so the container's frame alone decides how large it is.
///
/// The glyph is given the whole frame, not just the part inside the margin. The probe stays
/// clear of the margin, and a highlight (a laser beam, say) may reach out into it.
struct ProbeGlyphContainer: View {

    /// The margin between the container's edge and the probe.
    static let padding: CGFloat = 40

    let hardware: ProbeHardware

    /// Lights the probe up (hovered or selected). Only the wired and the laser probe have a
    /// highlighted look.
    var isHighlighted = false

    var body: some View {
        glyph
    }

    @ViewBuilder
    private var glyph: some View {
        switch hardware {
            case .ruby: WiredProbeGlyph(isHighlighted: isHighlighted, margin: Self.padding)
            case .laser: LaserProbeGlyph(isHighlighted: isHighlighted, margin: Self.padding)
            case .metal: ProbeRodGlyph(margin: Self.padding)
        }
    }
}
