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
    case remove = "rectangle.stack.badge.minus"
    case inspector = "sidebar.right"
    case again = "arrow.clockwise"
    case generate = "sparkles"
    case visit = "safari"
    case done = "checkmark"
    case cutout = "dot.viewfinder"
    case undo = "arrow.uturn.backward"
    // Pages of the settings.
    case general = "slider.horizontal.3"
    case appearance = "circle.lefthalf.filled"
    case libraries = "books.vertical"
    case agents = "terminal"
    case about = "info.circle"
    // Groups of the emoji panel.
    case recent = "clock"
    case people = "hand.wave"
    case nature = "leaf"
    case food = "fork.knife"
    case travel = "airplane"
    case activities = "soccerball"
    case objects = "lightbulb"
    case symbols = "heart"
    case flags = "flag"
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
            // Outline and fill change at once: animated, both stood half gray until the end.
            .contentTransition(.identity)
            .transaction(value: isFilled) { $0.animation = nil }
            .accessibilityHidden(true)
    }
}
