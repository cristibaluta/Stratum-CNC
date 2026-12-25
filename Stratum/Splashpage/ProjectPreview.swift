//
//  ProjectPreview.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 25.08.2026.
//

import SwiftUI

struct ProjectPreview: View {

    let image: STImage?
    /// A shaded 3D picture takes the stock's color; a line drawing takes the text color.
    var isShaded = false
    /// Colors the shaded picture. Aluminum when the project has no stock.
    var material: StockMaterialType? = nil

    private var tint: Color {
        let color = (material ?? .aluminum).previewColor
        return Color(red: Double(color.x), green: Double(color.y), blue: Double(color.z))
    }

    var body: some View {
        if let image {
            // A line drawing is transparent with black strokes: shown as a template in the
            // text color, it reads on both the light and the dark card background.
            Image(stImage: image)
                .renderingMode(isShaded ? .original : .template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.primary)
                // White leaves a line drawing as it is
                .colorMultiply(isShaded ? tint : .white)
        } else {
            // TODO: this cannot be centered vertically even with spacers
            ContentUnavailableView("No Preview",
                                   systemImage: "photo",
                                   description: Text("A preview will appear here"))
        }
    }
}
