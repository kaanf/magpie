//
//  LinkPointer.swift
//  Magpie
//

import SwiftUI

extension View {
    /// The pointing hand over something that opens on a click. The grid's cards
    /// do the same in AppKit (CardLayerCanvas).
    @ViewBuilder
    func linkPointer() -> some View {
        if #available(macOS 15.0, *) {
            pointerStyle(.link)
        } else {
            onContinuousHover { phase in
                switch phase {
                case .active: NSCursor.pointingHand.set()
                case .ended: NSCursor.arrow.set()
                }
            }
        }
    }
}
