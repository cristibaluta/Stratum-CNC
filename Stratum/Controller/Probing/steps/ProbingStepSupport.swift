//
//  ProbingStepSupport.swift
//  Stratum CNC
//
//  Small pieces that more than one probing step draws the same way.
//

import SwiftUI

/// The small capitalized heading above a block ("MEASURED", "BEFORE YOU START").
struct ProbingSectionTitle: View {

    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

/// An info icon with a sentence next to it, at the bottom of a step.
struct ProbingInfoNote: View {

    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
