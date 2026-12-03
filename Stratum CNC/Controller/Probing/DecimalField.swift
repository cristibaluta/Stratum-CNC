//
//  DecimalField.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 03.12.2026.
//

import SwiftUI

/// A number field that takes a dot or a comma as the decimal separator, whatever the Mac's
/// region is, and shows the value with a dot.
///
/// The usual `TextField(value:format:)` follows the region, so with a comma region the dot is
/// rejected. Here the text is parsed by hand: a comma typed is turned into a dot right away, and
/// the value is updated while typing, as soon as the text is a number. When the field loses focus
/// or Return is pressed, the text goes back to the value as it was understood, so an unfinished
/// "1." or an unreadable text never stays.
///
/// Same arguments as `MeasurementField`, plus `fillsWidth`: by default the title is on the left
/// and the field on the right; without it everything sits together on the left, and the caller
/// adds the `Spacer`.
struct DecimalField: View {

    let title: String
    @Binding var value: Double
    var unit = ""

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack {
            Text(title)
            TextField("", text: $text)
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
                .frame(width: 72)
                .focused($isFocused)
                .onChange(of: text) { _, newText in
                    if newText.contains(",") {
                        text = newText.replacingOccurrences(of: ",", with: ".")
                        return
                    }
                    if let parsed = Self.parse(newText), parsed != value {
                        value = parsed
                    }
                }
                .onChange(of: isFocused) { _, focused in
                    if !focused {
                        text = Self.format(value)
                    }
                }
                .onSubmit {
                    text = Self.format(value)
                }
            if !unit.isEmpty {
                Text(unit)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            text = Self.format(value)
        }
        .onChange(of: value) { _, newValue in
            // Changed from outside (another probe, a reset): show it, even while the field has
            // focus, since clicking a button does not take the focus away. What is being typed
            // already reads as this value, so it is left alone ("1." stays "1.").
            if Self.parse(text) != newValue {
                text = Self.format(newValue)
            }
        }
    }

    // MARK: Text and number

    /// The number in `text`, with a dot or a comma as the separator. Nil when it is not a
    /// number (empty, a lone separator, letters).
    static func parse(_ text: String) -> Double? {
        let cleaned = text
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, cleaned != ".", cleaned != "-",
              let number = Double(cleaned), number.isFinite else {
            return nil
        }
        return number
    }

    /// The value with a dot, up to three decimals and no trailing zeros ("1.99", "2").
    static func format(_ value: Double) -> String {
        var result = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
        while result.contains("."), result.hasSuffix("0") || result.hasSuffix(".") {
            result.removeLast()
        }
        return result
    }
}
