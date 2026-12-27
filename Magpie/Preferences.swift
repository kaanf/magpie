//
//  Preferences.swift
//  Magpie
//
//  User choices that code outside the settings window has to respect:
//  motion, what happens to a new save, and how long the trash keeps things.
//

import AppKit
import SwiftData

// MARK: - Motion

/// Every "should this move?" check in the app goes through here, never straight
/// to `NSWorkspace`, so the in-app choice always wins.
enum MotionPreference: String {
    case system, on, off

    static let key = "reduceMotion"
    static let dustKey = "dustEffectEnabled"

    static var current: MotionPreference {
        UserDefaults.standard.string(forKey: key).flatMap(MotionPreference.init) ?? .system
    }

    static var isReduced: Bool {
        switch current {
        case .on: return true
        case .off: return false
        case .system: return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
    }

    /// Cards crumbling to dust when deleted.
    static var dustEnabled: Bool {
        !isReduced && (UserDefaults.standard.object(forKey: dustKey) as? Bool ?? true)
    }
}

// MARK: - New saves

/// Filing and tagging for things saved in the app itself (drop, import, paste,
/// screenshot, web link). Safari and MCP saves carry their own choices.
enum NewSaves {
    static let autoTagKey = "newSaves.autoTag"

    /// The target is stored per library, by collection id, so renames keep it.
    static func collectionKey(for libraryID: UUID?) -> String {
        "newSaves.collection.\(libraryID?.uuidString ?? "none")"
    }

    /// Call right before inserting a freshly saved asset. `collection`: where
    /// it was put on purpose, instead of the chosen default.
    static func prepare(_ asset: AssetItem, to collection: String? = nil, in context: ModelContext) {
        if let collection { asset.addToCollection(collection) } else { file(asset, in: context) }
        if UserDefaults.standard.bool(forKey: autoTagKey) { enqueueTagging(asset) }
    }

    private static func file(_ asset: AssetItem, in context: ModelContext) {
        guard asset.collectionNames.isEmpty,
              let raw = UserDefaults.standard.string(forKey: collectionKey(for: asset.libraryID)),
              let id = UUID(uuidString: raw),
              let collections = try? context.fetch(FetchDescriptor<AssetCollection>()),
              let target = collections.first(where: { $0.id == id && $0.libraryID == asset.libraryID })
        else { return }   // none chosen, or it was deleted: stays Unsorted
        asset.addToCollection(target.name)
    }

    private static var tail: Task<Void, Never>?

    /// One at a time: dropping fifty images must not start fifty AI calls at once.
    private static func enqueueTagging(_ asset: AssetItem) {
        guard asset.assetType == .image || asset.assetType == .gif else { return }
        let previous = tail
        tail = Task { @MainActor in
            await previous?.value
            // `modelContext` is nil once the asset was deleted while waiting.
            guard UserDefaults.standard.object(forKey: AIFeatures.autoTagKey) as? Bool ?? true,
                  asset.modelContext != nil, !asset.isDeleted, !asset.isTrash,
                  let tags = try? await AIClient.suggestTags(for: asset),
                  asset.modelContext != nil
            else { return }
            for tag in tags where !asset.tags.contains(tag) { asset.tags.append(tag) }
        }
    }
}

// MARK: - Trash

/// Remembers when things were trashed and, if the user asked for it, deletes
/// them for good after a while. The dates live in UserDefaults on purpose: a new
/// model field would change the database schema.
enum TrashCleaner {
    static let daysKey = "trash.autoEmptyDays"   // 0 = never
    private static let datesKey = "trash.dates"
    private static var didRun = false

    private static var dates: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: datesKey) as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: datesKey) }
    }

    static func noteTrashed(_ id: UUID) { dates[id.uuidString] = Date().timeIntervalSince1970 }
    static func noteRestored(_ id: UUID) { dates[id.uuidString] = nil }

    /// Once per launch, before anything can be open in the viewer. Items with no
    /// known date start counting now, so old trash is never deleted by surprise.
    static func runAtLaunch(context: ModelContext) {
        guard !didRun else { return }
        didRun = true
        guard let trashed = try? context.fetch(FetchDescriptor<AssetItem>(predicate: #Predicate { $0.isTrash }))
        else { return }

        let now = Date().timeIntervalSince1970
        let days = UserDefaults.standard.integer(forKey: daysKey)
        let known = dates
        var kept: [String: Double] = [:]
        for asset in trashed {
            let id = asset.id.uuidString
            let date = known[id] ?? now
            guard days > 0, now - date >= Double(days) * 86_400 else { kept[id] = date; continue }
            let path = asset.relativeFilePath
            context.delete(asset)
            if !path.isEmpty {
                ImageCache.shared.removeCachedImages(for: path)
                FileManagerHelper.deleteFile(relativePath: path)
            }
        }
        dates = kept
        if kept.count != trashed.count { try? context.save() }
    }
}
