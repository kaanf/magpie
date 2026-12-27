//
//  CardStyle.swift
//  Magpie
//
//  How every card looks — in the grid, on a collection or a board, while it is
//  dragged and in the viewer. AppKit types: most cards are Core Animation
//  layers (CardLayerCanvas.swift).
//

import AppKit

enum CardStyle {
    static let radius: CGFloat = 4

    /// The check's circle appearing under the pointer. The picture itself
    /// doesn't move or change (owner's call).
    static let hoverDuration: CFTimeInterval = 0.12

    /// Selected card: a frame around it and a check in its corner.
    static let frameWidth: CGFloat = 4
    static let checkSize: CGFloat = 22
    static let checkInset: CGFloat = 8

    /// Several cards dragged together, front to back: how far each one is
    /// turned and moved so that the ones behind clearly show.
    static let pile: [(angle: CGFloat, offset: CGSize)] = [
        (0, .zero),
        (-11, CGSize(width: 14, height: 7)),
        (10, CGSize(width: -14, height: 5)),
    ]
    static let pileEdge: CGFloat = 2

    /// Blue, like Photos (`MagpieTheme.selection` in SwiftUI).
    static func selection(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 43/255, green: 140/255, blue: 1, alpha: 1)
             : NSColor(srgbRed: 10/255, green: 122/255, blue: 1, alpha: 1)
    }

    /// Dark cards would melt into the dark page.
    static func outline(dark: Bool) -> NSColor {
        dark ? NSColor.white.withAlphaComponent(0.08) : .clear
    }
}
