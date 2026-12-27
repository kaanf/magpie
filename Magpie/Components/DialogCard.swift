//
//  DialogCard.swift
//  Magpie
//
//  The card of every dialog shown with `.windowSheet`.
//

import SwiftUI

private struct SheetCard: ViewModifier {
    let width: CGFloat
    let padding: CGFloat
    let isSolid: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: FloatingMetrics.panelRadius, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: width)
            .clipShape(shape)
            .floatingSurface(shape, isSolid: isSolid, hasBorder: isSolid)
            .magpieColorScheme()
    }
}

extension View {
    /// At most `width` wide, as tall as its content. Not solid: the menus' blur,
    /// for short dialogs.
    func sheetCard(width: CGFloat = 440, padding: CGFloat = 22, isSolid: Bool = true) -> some View {
        modifier(SheetCard(width: width, padding: padding, isSolid: isSolid))
    }
}
