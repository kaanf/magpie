//
//  FloatingSurface.swift
//  Magpie
//
//  The one look of everything that floats over the cards: the bottom menu, its
//  panels, right-click menus, notices and the window buttons' pill. Frosted, one
//  hairline, one shadow. Colors are the `floating*` tokens in Theme.swift.
//

import SwiftUI

enum FloatingMetrics {
    /// Height of the bottom menu and of every pill that goes with it.
    static let height: CGFloat = 44
    static let panelRadius: CGFloat = 18
    static let menuRadius: CGFloat = 12
    /// Text of menus; of panels and lists; of captions.
    static let menuText: CGFloat = 14
    static let panelText: CGFloat = 13
    static let captionText: CGFloat = 12
    /// Highlighted row inside a panel or menu.
    static let rowRadius: CGFloat = 6
    /// Bottom menu → window edge.
    static let bottomMargin: CGFloat = 22
    /// Between the menu and what stands above it.
    static let gap: CGFloat = 12
    /// How much of the surface's own color lies over the blur.
    static let tint = 0.1
}

extension View {
    /// Frosted: the system's own blur of what lies below, as in its popovers.
    /// `isSolid` for dialogs, which hold fields and text.
    func floatingSurface(_ shape: some InsettableShape, isSolid: Bool = false, hasBorder: Bool = true) -> some View {
        background {
            if isSolid {
                shape.fill(MagpieTheme.floating).elevation(.floating)
            } else {
                FloatingShadow(shape: shape)
                // Nothing may group these into one layer: the blur would then
                // have nothing below it to blur.
                VisualEffectView(material: .popover, blendingMode: .withinWindow, state: .active)
                    .clipShape(shape)
                // Keeps icons readable over cards of the opposite brightness.
                shape.fill(MagpieTheme.floating.opacity(FloatingMetrics.tint))
            }
            if hasBorder { shape.strokeBorder(MagpieTheme.floatingStroke, lineWidth: 0.5) }
        }
    }

    /// Black in the light theme, white in the dark one: tooltips, notices, the
    /// main button of a page.
    func invertedSurface(_ shape: some InsettableShape) -> some View {
        background { shape.fill(MagpieTheme.inverted) }
    }
}

/// The shadow around a frosted surface, cut out below it: seen through the
/// glass it would only make it dirty.
private struct FloatingShadow<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        // A little smaller than the cut: at the same size its black edge showed
        // as a thin dark line around the surface.
        shape
            .inset(by: 1)
            .fill(.black)
            .elevation(.floating)
            .mask {
                Rectangle()
                    .padding(-80)
                    .overlay { shape.blendMode(.destinationOut) }
                    .compositingGroup()
            }
    }
}

/// The seven colors a save can be filtered by.
struct ColorDots: View {
    var selected: BaseColor?
    var size: CGFloat = 18
    var spacing: CGFloat = 11
    let onPick: (BaseColor) -> Void

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(BaseColor.allCases) { color in
                Button { onPick(color) } label: {
                    Circle()
                        .fill(color.swatch)
                        .frame(width: size, height: size)
                        .overlay {
                            if color == selected {
                                Circle()
                                    .inset(by: -3)
                                    .stroke(MagpieTheme.floatingInk, lineWidth: 1.5)
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.microAnimated)
                .focusable(false)
                .help(color.label)
                .accessibilityLabel(color.label)
                .accessibilityAddTraits(color == selected ? .isSelected : [])
            }
        }
    }
}
