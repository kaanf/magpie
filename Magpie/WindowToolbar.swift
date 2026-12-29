//
//  WindowToolbar.swift
//  Magpie
//
//  The window has no toolbar, but it keeps an empty one: that gives the title
//  bar its height, so the window buttons stand where the design wants them.
//  In full screen there are none, and macOS would paint the empty toolbar as a
//  strip over the cards: `WindowChrome` hides it there.
//

import SwiftUI

extension View {
    /// Apply once, at the root.
    func emptyWindowToolbar() -> some View {
        background {
            Color.clear
                .toolbar {
                    ToolbarItem(placement: .navigation) { Color.clear.frame(width: 1, height: 1) }
                        .sharedBackgroundVisibility(.hidden)
                }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
    }
}
