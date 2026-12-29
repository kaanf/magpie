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
//  and this object finds the collection under it (`spots`). As a normal drop
//  the window would also import the dragged files again.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

@Observable
final class LibraryDrag {
    enum Target: Hashable {
        case library
        case collection(String)
        case newCollection
        case more
    }

    private(set) var isActive = false
    private(set) var hovered: Target?
    /// "More" was reached: every collection is shown until the drag ends.
    private(set) var isExpanded = false
    /// Files from another app are over the window: how many, and where they go
    /// when dropped on nothing in particular.
    private(set) var files: (count: Int, home: Target)?

    @ObservationIgnored private(set) var assets: [AssetItem] = []
    /// Drop spots on screen, in window coordinates (SwiftUI `.global`).
    /// One entry per spot, not per target: the same collection can be in the
    /// menu and under "More". Spots remove themselves when they go.
    @ObservationIgnored var spots: [UUID: (target: Target, frame: CGRect)] = [:]
    @ObservationIgnored var onDrop: (([AssetItem], Target) -> Void)?

    func begin(_ assets: [AssetItem]) {
        self.assets = assets
        isExpanded = false
        hovered = nil
        isActive = true
    }

    func beginFiles(count: Int, home: Target) {
        begin([])
        files = (count, home)
        hovered = home
    }

    /// Where files go when they are dropped now.
    var fileTarget: Target? { hovered == .more ? files?.home : hovered }

    func endFiles() { reset() }

    /// Returns true over something that takes the cards.
    @discardableResult
    func move(to point: CGPoint?) -> Bool {
        let hit = point.flatMap { point in spots.values.first { $0.frame.contains(point) }?.target } ?? files?.home
        if hit != hovered { hovered = hit }
        if hit == .more, !isExpanded { isExpanded = true }
        return hit != nil && hit != .more
    }

    func end(at point: CGPoint?) {
        let takes = move(to: point)
        // First what the drop leads to, then the end of the drag: the other way
        // round the menu showed the selection for a moment before a new collection's field.
        if takes, let hovered { onDrop?(assets, hovered) }
        reset()
    }

    private func reset() {
        isActive = false
        files = nil
        hovered = nil
        isExpanded = false
        assets = []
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
    /// Where files go that are dropped on the page.
    let home: LibraryDrag.Target
    let onDrop: ([URL], LibraryDrag.Target) -> Void

    static let types: [UTType] = [.image, .movie, .fileURL]

    /// One of our own cards is being dragged. SwiftUI reports entering and
    /// leaving for it too, though the drop is refused: answering that ended the
    /// card's drag as soon as the pointer left the window.
    private var isOwnDrag: Bool { drag.isActive && drag.files == nil }

    func validateDrop(info: DropInfo) -> Bool {
        !isOwnDrag && info.hasItemsConforming(to: Self.types)
    }
    func dropEntered(info: DropInfo) {
        guard !isOwnDrag else { return }
        drag.beginFiles(count: info.itemProviders(for: Self.types).count, home: home)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard !isOwnDrag else { return DropProposal(operation: .forbidden) }
        drag.move(to: Self.pointer)
        return DropProposal(operation: .copy)
    }
    func dropExited(info: DropInfo) {
        if !isOwnDrag { drag.endFiles() }
    }
    func performDrop(info: DropInfo) -> Bool {
        guard !isOwnDrag else { return false }
        drag.move(to: Self.pointer)
        let target = drag.fileTarget ?? home
        // Last, as in `LibraryDrag.end`.
        defer { drag.endFiles() }
        // Only what this drop brings itself. Not `NSPasteboard(name: .drag)`: it can still
        // hold the file of an earlier drag, and that one was saved again instead.
        let contents = info.itemProviders(for: Self.types).map { Self.file(of: $0) }
        Task {
            var files: [URL] = []
            for file in contents {
                if let url = await file.value { files.append(url) }
            }
            onDrop(files, target)
        }
        return true
    }

    /// The dragged file: its address when the drag offers one, otherwise its
    /// contents saved as a temporary file (a browser, Photos).
    private static func file(of provider: NSItemProvider) -> Task<URL?, Never> {
        Task {
            if let url = await address(of: provider) { return url }
            return await copy(of: provider)
        }
    }

    private static func address(of provider: NSItemProvider) async -> URL? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                // Finder's may be a file reference (file:///.file/id=…), which has no name.
                let file = url.flatMap { $0.isFileURL ? ($0 as NSURL).filePathURL : nil }
                continuation.resume(returning: file.flatMap { FileManager.default.isReadableFile(atPath: $0.path) ? $0 : nil })
            }
        }
    }

    /// The dragged contents, saved as a temporary file.
    private static func copy(of provider: NSItemProvider) async -> URL? {
        guard let type = [UTType.image, .movie].first(where: {
            provider.hasItemConformingToTypeIdentifier($0.identifier)
        }) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                // The file is deleted as soon as this returns.
                let copy = url.flatMap { url -> URL? in
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    let copy = folder.appendingPathComponent(url.lastPathComponent)
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    return (try? FileManager.default.copyItem(at: url, to: copy)) == nil ? nil : copy
                }
                continuation.resume(returning: copy)
            }
        }
    }

    /// In the coordinates of `LibraryDrag.spots`. Not `info.location`: that
    /// one doesn't know the interface zoom.
    private static var pointer: CGPoint? {
        let point = NSEvent.mouseLocation
        return NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.frame.contains(point) }?
            .topLeftPoint(fromScreen: point)
    }
}

extension NSWindow {
    /// Screen point → window point with a top-left origin (SwiftUI `.global`);
    /// nil outside the window.
    func topLeftPoint(fromScreen point: NSPoint) -> CGPoint? {
        guard let contentView, frame.contains(point) else { return nil }
        let p = convertPoint(fromScreen: point)
        return CGPoint(x: p.x, y: contentView.bounds.height - p.y)
    }
}

/// Pales the page while files are over it, so the places to drop them stand out.
struct FileDropScrim: View {
    let drag: LibraryDrag

    var body: some View {
        MagpieTheme.scrim
            .opacity(drag.files == nil ? 0 : 1)
            .animation(MagpieTheme.uiMotion, value: drag.files == nil)
            .allowsHitTesting(false)
    }
}

// MARK: - Drop spots

/// A collection as menus and drop spots show it: name and emoji or round picture.
struct CollectionCover: Identifiable, Equatable {
    let name: String
    let emoji: String?
    let coverPath: String?
    var id: String { name }
}

/// The bottom menu during a drag: the newest collections, the rest behind
/// "More", and a new collection at the end. For files, first the place they go
/// to when dropped anywhere else. (Design: Cape → "Redesign flow" → 3.3, 8.4)
struct CollectionDropSpots: View {
    let drag: LibraryDrag
    let collections: [CollectionCover]

    var body: some View {
        // As many collections as the window has room for.
        ViewThatFits(in: .horizontal) {
            row(shown: 3)
            row(shown: 2)
            row(shown: 1)
        }
        .padding(8)
        .overlay(alignment: .top) {
            // The guide goes on the stack: inside the branches it was ignored
            // and the hint covered the menu.
            ZStack {
                if drag.isExpanded {
                    MoreDropSpots(drag: drag, collections: collections)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                } else if let count = drag.files?.count {
                    HintPill(text: count == 1 ? "Drop to add 1 file" : "Drop to add \(count) files")
                }
            }
            .fixedSize()
            .alignmentGuide(.top) { $0[.bottom] + FloatingMetrics.gap }
        }
        .animation(MagpieTheme.uiMotion, value: drag.isExpanded)
    }

    private func row(shown: Int) -> some View {
        HStack(spacing: 4) {
            switch drag.files?.home {
            case .library:
                DropSpot(drag: drag, target: .library, title: "Library") { MenuGlyph(icon: .library, isFilled: true) }
            case .collection(let name):
                DropSpot(drag: drag, target: .collection(name), title: name) { MenuGlyph(icon: .collections, isFilled: true) }
            default:
                EmptyView()
            }
            ForEach(collections.prefix(shown)) { collection in
                DropSpot(drag: drag, target: .collection(collection.name), title: collection.name) {
                    PlaceThumb(cover: collection)
                }
            }
            if collections.count > shown {
                DropSpot(drag: drag, target: .more, title: "More") { EmptyView() }
            }
            DropSpot(drag: drag, target: .newCollection, title: "New") { MenuGlyph(icon: .add, size: 18) }
        }
        .fixedSize()
    }
}

/// Every collection, once "More" was reached.
private struct MoreDropSpots: View {
    let drag: LibraryDrag
    let collections: [CollectionCover]

    private static let columns = 3
    private static let limit = 24

    var body: some View {
        let columns = Array(repeating: GridItem(.fixed(190), spacing: 4, alignment: .leading), count: Self.columns)
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(collections.prefix(Self.limit)) { collection in
                DropSpot(drag: drag, target: .collection(collection.name), title: collection.name) {
                    PlaceThumb(cover: collection)
                }
            }
        }
        .padding(10)
        .fixedSize()
        .floatingSurface(RoundedRectangle(cornerRadius: FloatingMetrics.panelRadius, style: .continuous))
    }
}

private struct DropSpot<Icon: View>: View {
    let drag: LibraryDrag
    let target: LibraryDrag.Target
    let title: String
    @ViewBuilder let icon: Icon

    @State private var id = UUID()

    var body: some View {
        let isHovered = drag.hovered == target
        HStack(spacing: 10) {
            icon
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 130)
                .fixedSize()
        }
        .foregroundStyle(isHovered ? MagpieTheme.onInverted : MagpieTheme.floatingInk)
        .padding(.leading, Icon.self == PlaceThumb.self ? 8 : 18)
        .padding(.trailing, 18)
        .frame(height: FloatingMetrics.height)
        .background { if isHovered { Capsule().fill(MagpieTheme.inverted) } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { drag.spots[id] = (target, $0) }
        .onDisappear { drag.spots[id] = nil }
    }
}
