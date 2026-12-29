//
//  SelectionActions.swift
//  Magpie
//
//  The bottom menu while cards are selected.
//

import SwiftUI

struct SelectionActions: View {
    let count: Int
    let isTrash: Bool
    let onClear: () -> Void
    let onPreview: () -> Void
    let onOpen: () -> Void
    /// Gets the button's frame in the gallery space; the menu opens there.
    let onCollections: (CGRect) -> Void
    /// Inside a collection: takes the cards out of it.
    let onRemove: (() -> Void)?
    let onCopy: () -> Void
    let onRestore: () -> Void
    let onTrash: () -> Void

    @State private var collectionsFrame: CGRect = .zero

    var body: some View {
        HStack(spacing: 0) {
            BottomMenuButton(icon: .close, title: "Clear selection", key: "Esc", isOn: true, action: onClear)
            Text("\(count) selected")
                .font(.system(size: 14, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(MagpieTheme.floatingInk)
                .padding(.leading, 2)
                .padding(.trailing, 13)
                .menuPiece()
            if isTrash {
                BottomMenuTextButton(title: "Restore", action: onRestore)
                BottomMenuTextButton(title: "Delete permanently", isDestructive: true, action: onTrash)
            } else {
                if count == 1 {
                    BottomMenuButton(icon: .preview, title: "Preview", key: "Space", isOn: true, action: onPreview)
                    BottomMenuButton(icon: .open, title: "Open", key: "↩", isOn: true, action: onOpen)
                }
                BottomMenuButton(icon: .collections, title: "Add to collection", isOn: true) {
                    onCollections(collectionsFrame)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("gallerySpace")) } action: { collectionsFrame = $0 }
                if let onRemove {
                    BottomMenuButton(icon: .remove, title: "Remove from this collection", key: "⌫", isOn: true, action: onRemove)
                }
                BottomMenuButton(icon: .copy, title: "Copy", key: "⌘C", isOn: true, action: onCopy)
                BottomMenuButton(icon: .trash, title: "Move to Trash", key: "⌘⌫", isOn: true, action: onTrash)
            }
        }
        .padding(.horizontal, 6)
        .fixedSize()
    }
}
