//
//  GalleryDerivedCache.swift
//  Magpie
//
//  Memoizes everything GalleryGridView derives from the asset list — the
//  filtered + sorted list, the masonry column split and the per-collection
//  groups — so it is recomputed only when its inputs actually change, not on
//  every body evaluation (hover, selection, menus, window resize…).
//
//  Held in `@State` as a plain (non-observable) reference: mutating it never
//  triggers a view update, it just remembers the last result.
//

import Foundation
import SwiftUI

final class GalleryDerivedCache {

    // MARK: - Content signature

    /// Asset fields a derived result can depend on. The signature reads only the
    /// fields asked for, and that matters twice over: less work per pass, and —
    /// because reading a SwiftData property inside `body` subscribes the view to
    /// it — no gallery re-render when an unrelated field changes (typing a note,
    /// a tag landing from auto-tag, colors from the backfill…).
    struct Fields: OptionSet {
        let rawValue: Int
        /// What every list depends on: membership, trash state, order, grouping.
        static let base   = Fields(rawValue: 1 << 0)
        static let title  = Fields(rawValue: 1 << 1)
        static let colors = Fields(rawValue: 1 << 2)
        /// Prompt / notes / tags / code — only read while a search is active.
        static let text   = Fields(rawValue: 1 << 3)
    }

    /// Cheap O(n) fingerprint of the requested asset fields. Long text fields
    /// contribute their UTF-8 length — O(1) for native strings — instead of
    /// their full contents.
    static func signature(of assets: [AssetItem], fields: Fields) -> Int {
        var hasher = Hasher()
        hasher.combine(assets.count)
        hasher.combine(fields.rawValue)
        for asset in assets {
            hasher.combine(asset.id)
            hasher.combine(asset.isTrash)
            hasher.combine(asset.isDeleted)
            hasher.combine(asset.dateAdded)
            hasher.combine(asset.collectionNames)
            if fields.contains(.title) {
                hasher.combine(asset.title)
            }
            if fields.contains(.colors) {
                hasher.combine(asset.dominantColorsHex)
            }
            if fields.contains(.text) {
                hasher.combine(asset.tags)
                hasher.combine(asset.prompt.utf8.count)
                hasher.combine(asset.notes.utf8.count)
                hasher.combine(asset.codeContent?.utf8.count ?? -1)
            }
        }
        return hasher.finalize()
    }

    // MARK: - Filtered + sorted list

    struct FilterKey: Equatable {
        /// Fingerprint of only the fields the current filter/sort reads.
        var signature: Int
        var category: SidebarCategory
        var collectionFilter: String?
        var colorFilter: BaseColor?
        var search: String
        var sort: SortOrder
    }

    private var filterKey: FilterKey?
    private var filtered: [AssetItem] = []

    func filtered(_ key: FilterKey, compute: () -> [AssetItem]) -> [AssetItem] {
        if key == filterKey { return filtered }
        filtered = compute()
        filterKey = key
        return filtered
    }

    // MARK: - Masonry columns

    private struct MasonryKey: Equatable {
        var items: Int       // fingerprint of ids + aspect ratios, in order
        var columns: Int
    }

    private var masonryKey: MasonryKey?
    private var masonry: [[AssetItem]] = []

    /// Shortest-column-first split, memoized on (item order + aspect ratios,
    /// column count). A window resize that keeps the column count is free.
    func masonry(_ items: [AssetItem], columns count: Int) -> [[AssetItem]] {
        var hasher = Hasher()
        hasher.combine(items.count)
        for item in items {
            hasher.combine(item.id)
            hasher.combine(item.layoutAspectRatio)
        }
        let key = MasonryKey(items: hasher.finalize(), columns: count)
        if key == masonryKey { return masonry }

        var columns = Array(repeating: [AssetItem](), count: count)
        var heights = Array(repeating: CGFloat(0), count: count)
        for item in items {
            var minIndex = 0
            for i in 1..<count where heights[i] < heights[minIndex] { minIndex = i }
            columns[minIndex].append(item)
            heights[minIndex] += 1.0 / item.layoutAspectRatio
        }
        masonry = columns
        masonryKey = key
        return columns
    }

    // MARK: - Virtual masonry layout (experimental, see VIRTUAL_MASONRY_SPEC.md)

    private var virtualLayout: VirtualMasonryLayout?

    private struct TextHeightKey: Hashable {
        var id: UUID
        var width: CGFloat
        var content: Int
    }
    /// Measured text-card heights, so a relayout only measures cards it
    /// hasn't seen at this width. Cleared when it grows past a few widths' worth.
    private var textHeights: [TextHeightKey: CGFloat] = [:]

    /// Frames for every card, memoized on (item order + everything that sizes
    /// a card, column count, content width).
    func virtualLayout(_ items: [AssetItem], columns count: Int, width: CGFloat, spacing: CGFloat) -> VirtualMasonryLayout {
        var hasher = Hasher()
        hasher.combine(items.count)
        var contentHashes: [Int] = []
        contentHashes.reserveCapacity(items.count)
        for item in items {
            hasher.combine(item.id)
            let content = Self.sizingHash(of: item)
            contentHashes.append(content)
            hasher.combine(content)
        }
        let key = VirtualMasonryLayout.Key(items: hasher.finalize(), columns: count, width: width)
        if let virtualLayout, virtualLayout.key == key { return virtualLayout }

        if textHeights.count > 20_000 { textHeights.removeAll(keepingCapacity: true) }
        var index = 0
        let layout = VirtualMasonryLayout.make(key: key, items: items, spacing: spacing) { item, colWidth in
            defer { index += 1 }
            switch item.assetType {
            case .image, .gif, .video, .webLink:
                return CardHeightMetrics.height(of: item, width: colWidth)
            case .codeSnippet, .mcpServer, .skill:
                let textKey = TextHeightKey(id: item.id, width: colWidth, content: contentHashes[index])
                if let h = textHeights[textKey] { return h }
                let h = CardHeightMetrics.height(of: item, width: colWidth)
                textHeights[textKey] = h
                return h
            }
        }
        virtualLayout = layout
        return layout
    }

    /// Everything a card's height depends on. Text fields are read only for
    /// text cards, so media cards don't subscribe the grid to them.
    private static func sizingHash(of item: AssetItem) -> Int {
        var hasher = Hasher()
        hasher.combine(item.assetType)
        switch item.assetType {
        case .image, .gif, .video, .webLink:
            hasher.combine(item.layoutAspectRatio)
        case .codeSnippet, .mcpServer, .skill:
            hasher.combine(item.title)
            hasher.combine(item.notes)
            hasher.combine(item.prompt)
            hasher.combine(item.codeLanguage)
            hasher.combine(item.codeContent?.prefix(4000))
        }
        return hasher.finalize()
    }

    // MARK: - Collection groups

    /// Live (not deleted, not trashed) assets, grouped by every collection they
    /// belong to, plus the unassigned ones. Each list is newest first.
    struct Groups {
        var live: [AssetItem] = []
        var byCollection: [String: [AssetItem]] = [:]
        var unassigned: [AssetItem] = []
        /// Sorted names of collections that have at least one live asset.
        var names: [String] = []
        /// Saves in the trash (the "Trash N" counter).
        var trashCount = 0

        func items(in name: String) -> [AssetItem] { byCollection[name] ?? [] }
    }

    private var groupsSignature: Int?
    private var groups = Groups()

    /// One pass over the assets instead of one `filter` per collection. Depends
    /// only on the `.base` fields, so it fingerprints them itself.
    func groups(_ assets: [AssetItem]) -> Groups {
        let signature = Self.signature(of: assets, fields: .base)
        if signature == groupsSignature { return groups }

        var result = Groups()
        result.live = assets
            .filter { !$0.isDeleted && !$0.isTrash }
            .sorted { $0.dateAdded > $1.dateAdded }
        for asset in result.live {
            if asset.isUnassigned {
                result.unassigned.append(asset)
            } else {
                for name in asset.collectionNames {
                    result.byCollection[name, default: []].append(asset)
                }
            }
        }
        result.names = result.byCollection.keys.sorted()
        result.trashCount = assets.reduce(0) { !$1.isDeleted && $1.isTrash ? $0 + 1 : $0 }
        groups = result
        groupsSignature = signature
        return result
    }
}
