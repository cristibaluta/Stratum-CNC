//
//  PanelStyle.swift
//  Stratum CNC
//
//  Shared low-weight styling for the controller's dense panels and the
//  canvas overlays. The default bordered buttons carry a lot of visual
//  weight when a panel has four or five of them in a row; these keep the
//  controls discoverable while letting the data (positions, the 3D view)
//  stay the loudest thing on screen. `PanelJog` is deliberately untouched.
//

import SwiftUI

/// Small, flat button with a faint fill — for rows of short actions
/// ("X Y Z", "Probe", "Start") where `.bordered` is too heavy.
struct QuietButtonStyle: ButtonStyle {
    var tint: Color = .primary

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .frame(minHeight: 22)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(tint.opacity(configuration.isPressed ? 0.22 : 0.10))
            )
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 5))
    }
}

struct JobButtonStyle: ButtonStyle {
    var tint: Color = .primary

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .frame(minHeight: 22)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(tint.opacity(configuration.isPressed ? 0.22 : 0.10))
            )
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 5))
    }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle {
        QuietButtonStyle()
    }
}

/// Fixed-width caption that names a row inside a panel ("ZERO", "PROBE"),
/// so the buttons of consecutive rows line up in a column.
struct PanelRowLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 44, alignment: .leading)
    }
}

/// A vertical scroll view that is only as tall as its content, up to the room it is given. Past
/// that it scrolls (with a scroller), and short of it the empty space under the content is not part
/// of the view, so clicks and scrolls there still reach the canvas behind.
struct FittingScrollView<Content: View>: View {

    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat?

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(maxHeight: contentHeight)
    }
}

/// The look behind `canvasChrome()`. In dark mode the material barely differs from the canvas, so
/// it gets a light veil and a stronger edge to set the panel apart; light mode is left as it is.
private struct CanvasChrome: ViewModifier {

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        content
            // A later background sits behind an earlier one: the veil lies over the material
            .background(Color.white.opacity(isDark ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8))
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.primary.opacity(isDark ? 0.2 : 0.12), lineWidth: 1)
            )
    }
}

extension View {
    /// Translucent rounded chrome for controls floating over the 3D canvas.
    /// Replaces the flat `.gray` backgrounds, which read as opaque slabs on
    /// top of the model and clashed with light mode.
    func canvasChrome() -> some View {
        modifier(CanvasChrome())
    }
}


// MARK: - Native prominent buttons

extension View {

    /// The system's prominent (filled, tinted) button, in the shape each OS gives it: Liquid Glass on
    /// macOS and iOS 26, the bordered-prominent look before. Use it instead of drawing a filled
    /// rounded rectangle, so the button follows the platform's shape and states.
    @ViewBuilder
    func prominentButtonStyle() -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            // TODO: this must be uncommented in Xcode27
//            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }
}

/// The outline of the system's large prominent button: a capsule with Liquid Glass (macOS and iOS
/// 26), a rounded rectangle before. For what has to follow a native button's edge, like the
/// progress fill of a press-and-hold button drawn over a real one.
struct NativeButtonShape: Shape {

    func path(in rect: CGRect) -> Path {
        if #available(macOS 26.0, iOS 26.0, *) {
            return Capsule().path(in: rect)
        }
        return RoundedRectangle(cornerRadius: 6).path(in: rect)
    }
}
