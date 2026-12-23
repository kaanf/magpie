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

    /// Cheap O(n) fingerprint of every asset field the gallery filters, sorts
    /// or lays out by. Long text fields (prompt / notes / code) contribute their
    /// UTF-8 length — O(1) for native strings — instead of their full contents.
    static func signature(of assets: [AssetItem]) -> Int {
        var hasher = Hasher()
        hasher.combine(assets.count)
        for asset in assets {
            hasher.combine(asset.id)
            hasher.combine(asset.isTrash)
            hasher.combine(asset.isDeleted)
            hasher.combine(asset.dateAdded)
            hasher.combine(asset.title)
            hasher.combine(asset.collectionNames)
            hasher.combine(asset.tags)
            hasher.combine(asset.dominantColorsHex)
            hasher.combine(asset.imageWidth)
            hasher.combine(asset.imageHeight)
            hasher.combine(asset.relativeFilePath)
            hasher.combine(asset.prompt.utf8.count)
            hasher.combine(asset.notes.utf8.count)
            hasher.combine(asset.codeContent?.utf8.count ?? -1)
        }
        return hasher.finalize()
    }

    // MARK: - Filtered + sorted list

    struct FilterKey: Equatable {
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

    // MARK: - Collection groups

    /// Live (not deleted, not trashed) assets, grouped by every collection they
    /// belong to, plus the unassigned ones. Each list is newest first.
    struct Groups {
        var live: [AssetItem] = []
        var byCollection: [String: [AssetItem]] = [:]
        var unassigned: [AssetItem] = []
        /// Sorted names of collections that have at least one live asset.
        var names: [String] = []

        func items(in name: String) -> [AssetItem] { byCollection[name] ?? [] }
    }

    private var groupsSignature: Int?
    private var groups = Groups()

    /// One pass over the assets instead of one `filter` per collection.
    func groups(_ assets: [AssetItem], signature: Int) -> Groups {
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
        groups = result
        groupsSignature = signature
        return result
    }
}
