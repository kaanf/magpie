//
//  MenuIcon.swift
//  Magpie
//
//  The app's icons: the system's own (SF Symbols), one meaning — one symbol.
//

import SwiftUI

enum MenuIcon: String {
    case library = "square.grid.2x2"
    case collections = "rectangle.stack"
    case boards = "rectangle.3.group"
    case search = "magnifyingglass"
    case add = "plus"
    case link = "link"
    case emoji = "face.smiling"
    case close = "xmark"
    case back = "chevron.left"
    case previous = "arrow.left"
    case next = "arrow.right"
    case preview = "eye"
    case open = "arrow.up.left.and.arrow.down.right"
    case copy = "doc.on.doc"
    case share = "square.and.arrow.up"
    case trash = "trash"
    case inspector = "sidebar.right"
    case generate = "sparkles"
    case visit = "safari"
}

struct MenuGlyph: View {
    let icon: MenuIcon
    /// Point size of the symbol.
    var size: CGFloat = 16
    var isFilled = false

    var body: some View {
        Image(systemName: icon.rawValue)
            .symbolVariant(isFilled ? .fill : .none)
            .font(.system(size: size))
            .accessibilityHidden(true)
    }
}
