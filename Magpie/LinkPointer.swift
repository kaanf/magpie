//
//  LinkPointer.swift
//  Magpie
//

import SwiftUI

extension View {
    /// The pointing hand over something that opens on a click. The grid's cards
    /// do the same in AppKit (CardLayerCanvas).
    func linkPointer() -> some View { modifier(LinkPointer()) }
}

/// Not `.pointerStyle(.link)`: when the click takes the view away (a collection
/// opens), macOS kept the hand everywhere on the next page.
private struct LinkPointer: ViewModifier {
    @State private var showsHand = false

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    showsHand = true
                    NSCursor.pointingHand.set()
                case .ended: release()
                }
            }
            .onDisappear { release() }
    }

    private func release() {
        guard showsHand else { return }
        showsHand = false
        NSCursor.arrow.set()
    }
}
