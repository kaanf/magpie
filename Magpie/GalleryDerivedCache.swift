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
        /// Prompt / notes / tags / address / code — only read while a search is active.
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
                hasher.combine(asset.sourceURL.utf8.count)
                hasher.combine(asset.codeContent?.utf8.count ?? -1)
            }
        }
        return hasher.finalize()
    }

    /// Tells the views that something a remembered fingerprint had read changed.
    @Observable
    final class Changes {
        fileprivate(set) var count = 0
    }

    private let changes = Changes()
    private struct Fingerprint {
        let assets: [AssetItem]
        let value: Int
    }
    private var fingerprints: [Int: Fingerprint] = [:]

    /// The same fingerprint, but the assets are read again only after one of the
    /// fields changed. Reading them all took ~2 ms for 600 assets, several times
    /// in every body (measured).
    func signature(of assets: [AssetItem], fields: Fields) -> Int {
        // The body follows this one counter instead of every asset.
        _ = changes.count
        if let known = fingerprints[fields.rawValue],
           known.assets.count == assets.count,
           zip(known.assets, assets).allSatisfy({ $0 === $1 && !$1.isDeleted }) {
            return known.value
        }
        let value = withObservationTracking {
            Self.signature(of: assets, fields: fields)
        } onChange: { [weak self] in
            // The models belong to the main context.
            MainActor.assumeIsolated {
                self?.fingerprints[fields.rawValue] = nil
                self?.changes.count += 1
            }
        }
        fingerprints[fields.rawValue] = Fingerprint(assets: assets, value: value)
        return value
    }

    // MARK: - Filtered + sorted list

    struct FilterKey: Equatable {
        /// Fingerprint of only the fields the current filter/sort reads.
        var signature: Int
        var options: LibraryViewOptions
        var query: String
        /// The open collection the list is for; nil for the library.
        var collection: String?
    }

    /// The last list of the library and of an open collection: both are asked for in one pass.
    private var libraryList: (key: FilterKey, assets: [AssetItem])?
    private var collectionList: (key: FilterKey, assets: [AssetItem])?

    func filtered(_ key: FilterKey, compute: () -> [AssetItem]) -> [AssetItem] {
        if let known = key.collection == nil ? libraryList : collectionList, known.key == key { return known.assets }
        let assets = compute()
        if key.collection == nil { libraryList = (key, assets) } else { collectionList = (key, assets) }
        return assets
    }

    // MARK: - Virtual masonry layout (see VIRTUAL_MASONRY_SPEC.md)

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
        // One pass over the assets reads everything the layout needs (each
        // read also subscribes the grid to that property).
        var hasher = Hasher()
        hasher.combine(items.count)
        var contentHashes: [Int] = []
        var ids: [UUID] = []
        var aspects: [CGFloat] = []
        var isText: [Bool] = []
        contentHashes.reserveCapacity(items.count)
        ids.reserveCapacity(items.count)
        aspects.reserveCapacity(items.count)
        isText.reserveCapacity(items.count)
        for item in items {
            let id = item.id
            let type = item.assetType
            let aspect = item.layoutAspectRatio
            let text = type == .codeSnippet || type == .mcpServer || type == .skill
            ids.append(id)
            aspects.append(aspect)
            isText.append(text)
            hasher.combine(id)
            let content = Self.sizingHash(of: item, type: type, aspect: aspect)
            contentHashes.append(content)
            hasher.combine(content)
        }
        let key = VirtualMasonryLayout.Key(items: hasher.finalize(), columns: count, width: width, spacing: spacing)
        if let virtualLayout, virtualLayout.key == key { return virtualLayout }

        if textHeights.count > 20_000 { textHeights.removeAll(keepingCapacity: true) }
        let layout = VirtualMasonryLayout.make(
            key: key, items: items, ids: ids, aspects: aspects, spacing: spacing
        ) { index, colWidth in
            // Media and links: width ÷ aspect (`CardHeightMetrics`), no reads.
            guard isText[index] else { return colWidth / max(aspects[index], 0.01) }
            let item = items[index]
            let textKey = TextHeightKey(id: ids[index], width: colWidth, content: contentHashes[index])
            if let h = textHeights[textKey] { return h }
            let h = CardHeightMetrics.height(of: item, width: colWidth)
            textHeights[textKey] = h
            return h
        }
        virtualLayout = layout
        return layout
    }

    /// Everything a card's height depends on. Text fields are read only for
    /// text cards, so media cards don't subscribe the grid to them.
    private static func sizingHash(of item: AssetItem, type: AssetType, aspect: CGFloat) -> Int {
        var hasher = Hasher()
        hasher.combine(type)
        switch type {
        case .image, .gif, .video, .webLink:
            hasher.combine(aspect)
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
        /// Saves in the trash, newest first.
        var trashed: [AssetItem] = []

        func items(in name: String) -> [AssetItem] { byCollection[name] ?? [] }
    }

    private var groupsSignature: Int?
    private var groups = Groups()

    /// One pass over the assets instead of one `filter` per collection. Depends
    /// only on the `.base` fields, so it fingerprints them itself.
    func groups(_ assets: [AssetItem]) -> Groups {
        let signature = signature(of: assets, fields: .base)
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
        result.trashed = assets
            .filter { !$0.isDeleted && $0.isTrash }
            .sorted { $0.dateAdded > $1.dateAdded }
        groups = result
        groupsSignature = signature
        return result
    }
}
