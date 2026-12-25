//
//  ProjectPreview.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 25.08.2026.
//

import SwiftUI

struct ProjectPreview: View {

    let image: STImage?
    /// A shaded 3D picture keeps its own colors; a line drawing takes the text color.
    var isShaded = false

    var body: some View {
        if let image {
            // A line drawing is transparent with black strokes: shown as a template in the
            // text color, it reads on both the light and the dark card background.
            Image(stImage: image)
                .renderingMode(isShaded ? .original : .template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.primary)
        } else {
            // TODO: this cannot be centered vertically even with spacers
            ContentUnavailableView("No Preview",
                                   systemImage: "photo",
                                   description: Text("A preview will appear here"))
        }
    }
}
