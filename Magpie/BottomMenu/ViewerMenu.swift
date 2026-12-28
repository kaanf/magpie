//
//  ViewerMenu.swift
//  Magpie
//
//  The bottom menu while an asset is open.
//

import SwiftUI

/// The assets the open viewer pages through.
struct ViewerPages {
    let assets: [AssetItem]
    let current: AssetItem?

    private var index: Int? {
        guard let current else { return nil }
        return assets.firstIndex { $0 === current }
    }

    var previous: AssetItem? { neighbor(-1) }
    var next: AssetItem? { neighbor(1) }

    /// "8 of 48"
    var position: String { index.map { "\($0 + 1) of \(assets.count)" } ?? "" }

    private func neighbor(_ step: Int) -> AssetItem? {
        guard let index, assets.indices.contains(index + step) else { return nil }
        return assets[index + step]
    }
}

struct ViewerMenu: View {
    let pages: ViewerPages
    let isInspectorOpen: Bool
    let cutout: CutoutSession
    let onCutout: () -> Void
    let onOpen: (AssetItem?) -> Void
    let onTrash: () -> Void
    let onInspector: () -> Void

    var body: some View {
        // In one place, so they cross-fade while the menu stretches.
        ZStack {
            if cutout.isActive {
                CutoutMenu(session: cutout).transition(.opacity)
            } else {
                buttons.transition(.opacity)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            BottomMenuButton(icon: .back, title: "Back", key: "Esc", isOn: true) { onOpen(nil) }
            step(.previous, "Previous", key: "←", to: pages.previous)
            step(.next, "Next", key: "→", to: pages.next)
            if CutoutSession.canStart(on: pages.current) {
                BottomMenuButton(icon: .cutout, title: pages.current?.cutoutBackground == nil ? "Remove background" : "Edit cutout",
                                 key: "B", action: onCutout)
            }
            if let url = pages.current?.shareURL {
                ShareLink(item: url) {
                    BottomMenuIconLabel(icon: .share, title: "Share")
                }
                .buttonStyle(.microAnimated)
                .focusable(false)
            }
            BottomMenuButton(icon: .trash, title: "Move to Trash", key: "⌘⌫", action: onTrash)
            BottomMenuButton(icon: .inspector, title: isInspectorOpen ? "Hide inspector" : "Show inspector",
                             isOn: isInspectorOpen, action: onInspector)
        }
        .padding(.horizontal, 6)
        .fixedSize()
    }

    private func step(_ icon: MenuIcon, _ title: String, key: String, to asset: AssetItem?) -> some View {
        BottomMenuButton(icon: icon, title: title, key: key) {
            if let asset { onOpen(asset) }
        }
        .disabled(asset == nil)
        .opacity(asset == nil ? 0.4 : 1)
    }
}

private extension AssetItem {
    /// The file, or the address of a link.
    var shareURL: URL? {
        if assetType == .webLink { return URL(string: sourceURL) }
        return relativeFilePath.isEmpty ? nil : FileManagerHelper.absolutePath(for: relativeFilePath)
    }
}
