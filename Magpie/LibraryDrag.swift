//
//  LibraryDrag.swift
//  Magpie
//
//  Dragging cards out of the grid: into another app (Finder, Figma, a chat)
//  as files, or onto a collection. While a drag is on, the bottom bar shows
//  the collections to drop on.
//
//  The drag itself is an AppKit session started by `CardCanvasView`. Inside
//  Magpie nothing accepts it as a drop: the canvas reports the pointer here
//  and this object finds the collection under it (`targets`). As a normal drop
//  the window would also import the dragged files again.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

@Observable
final class LibraryDrag {
    enum Target: Hashable {
        case collection(String)
        case newCollection
        case more
    }

    private(set) var isActive = false
    private(set) var hovered: Target?
    /// "More" was reached: every collection is shown until the drag ends.
    private(set) var isExpanded = false

    @ObservationIgnored private(set) var assets: [AssetItem] = []
    /// Drop spots on screen, in window coordinates (SwiftUI `.global`).
    @ObservationIgnored var targets: [Target: CGRect] = [:]
    @ObservationIgnored var onDrop: (([AssetItem], Target) -> Void)?

    func begin(_ assets: [AssetItem]) {
        self.assets = assets
        isExpanded = false
        hovered = nil
        isActive = true
    }

    /// Returns true over something that takes the cards.
    func move(to point: CGPoint?) -> Bool {
        let hit = point.flatMap { point in targets.first { $0.value.contains(point) }?.key }
        if hit != hovered { hovered = hit }
        if hit == .more, !isExpanded { isExpanded = true }
        return hit != nil && hit != .more
    }

    func end(at point: CGPoint?) {
        let takes = move(to: point)
        let dropped = assets, target = hovered
        isActive = false
        hovered = nil
        isExpanded = false
        assets = []
        targets = [:]
        if takes, let target { onDrop?(dropped, target) }
    }

    /// What another app receives: the file, or the address of a link.
    static func pasteboardItem(for asset: AssetItem) -> NSPasteboardWriting? {
        if asset.assetType == .webLink { return URL(string: asset.sourceURL).map { $0 as NSURL } }
        guard !asset.relativeFilePath.isEmpty else { return nil }
        let url = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
        return FileManager.default.fileExists(atPath: url.path) ? url as NSURL : nil
    }
}

// MARK: - Files dropped on the window

/// Imports files dragged in from other apps. Our own cards are refused here,
/// before the drop: the window would otherwise take them (whatever the drag
/// session's operation mask says) and the collection under them got nothing.
struct WindowDrop: DropDelegate {
    let drag: LibraryDrag
    @Binding var isTargeted: Bool
    let onDrop: ([NSItemProvider]) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        !drag.isActive && info.hasItemsConforming(to: [.image, .movie, .fileURL])
    }
    func dropEntered(info: DropInfo) { isTargeted = true }
    func dropExited(info: DropInfo) { isTargeted = false }
    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        onDrop(info.itemProviders(for: [.image, .movie, .fileURL]))
        return true
    }
}

// MARK: - Drop bar

/// The bottom bar during a drag: newest collections first, the rest behind
/// "More", and a new collection at the end.
struct CollectionDropBar: View {
    let drag: LibraryDrag
    let collections: [String]

    private static let shown = 3
    private static let columns = 4

    var body: some View {
        let first = Array(collections.prefix(Self.shown))
        let rest = Array(collections.dropFirst(Self.shown).prefix(24))
        VStack(spacing: 8) {
            if drag.isExpanded, !rest.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(stride(from: 0, to: rest.count, by: Self.columns)), id: \.self) { start in
                        HStack(spacing: 4) {
                            ForEach(rest[start..<min(start + Self.columns, rest.count)], id: \.self) { name in
                                DropSpot(drag: drag, target: .collection(name), icon: "folder", title: name)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                        }
                    }
                }
                .padding(6)
                .menuPanelChrome()
                .transition(.opacity.combined(with: .offset(y: 8)))
            }

            HStack(spacing: 0) {
                ForEach(first, id: \.self) { name in
                    DropSpot(drag: drag, target: .collection(name), icon: "folder", title: name)
                    LeopardDivider()
                }
                if !rest.isEmpty {
                    DropSpot(drag: drag, target: .more, icon: "ellipsis", title: "More")
                    LeopardDivider()
                }
                DropSpot(drag: drag, target: .newCollection, icon: "plus", title: "New")
            }
            .fixedSize()
            .frame(height: LeopardCapsule.height)
            .modifier(LeopardCapsule())
        }
        .animation(MagpieTheme.uiMotion, value: drag.isExpanded)
    }
}

private struct DropSpot: View {
    let drag: LibraryDrag
    let target: LibraryDrag.Target
    let icon: String
    let title: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let isHovered = drag.hovered == target
        HStack(spacing: 6) {
            Image(systemName: isHovered && icon == "folder" ? "folder.fill" : icon)
                .font(.system(size: 11.5, weight: .semibold))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(isHovered ? Color.white.opacity(0.96) : dark ? Color.white.opacity(0.85) : Color(white: 0.2))
        .padding(.horizontal, 12)
        // Five spots have to fit the narrowest window (720).
        .frame(width: 128, height: LeopardCapsule.height)
        // The dock's pressed segment: "let go here".
        .background { if isHovered { LeopardPressedFill(dark: dark) } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { drag.targets[target] = $0 }
        .onDisappear { drag.targets[target] = nil }
    }
}
