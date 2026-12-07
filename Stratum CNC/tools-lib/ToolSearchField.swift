//
//  ToolSearchField.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 07/12/2026.
//

import SwiftUI

struct LibrarySearchField: View {

    let prompt: String
    @Binding var query: String

    var body: some View {
        TextField(prompt, text: $query)
            .textFieldStyle(.roundedBorder)
    }
}

struct ToolSearchField: View {

    @Binding var query: String

    var body: some View {
        LibrarySearchField(prompt: "Search name or diameter", query: $query)
    }
}
