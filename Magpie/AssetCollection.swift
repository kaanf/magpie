//
//  AssetCollection.swift
//  Magpie
//
//  A user-created collection.
//
//  Before, a collection only "existed" while at least one asset wore its name —
//  so you could never make an empty one, and there was no obvious way to create
//  one at all. This is a real, persistent object: an empty collection (one you
//  just made, before adding anything) sticks around, exactly like a folder in
//  Finder or an album in Photos.
//
//  Assets still point at a collection by its `name` (AssetItem.collectionName),
//  so all the existing grouping / filtering / export code keeps working unchanged.
//  Named AssetCollection (not Collection) to avoid clashing with Swift's built-in
//  Collection protocol.
//

import Foundation
import SwiftData

@Model
final class AssetCollection {
    @Attribute(.unique) var id: UUID
    var name: String
    var dateAdded: Date
    // Which library this collection belongs to (nil = adopted by the default
    // library on first launch — see LibraryManager.adoptOrphans).
    var libraryID: UUID? = nil
    /// AI-written style guide for the collection (markdown; see DesignLanguage.swift).
    /// Exported with the collection as `design.md`. nil = not extracted yet.
    var designLanguage: String? = nil
    var designLanguageDate: Date? = nil
    /// Shown before the name, and instead of the cover where that is a small circle.
    var emoji: String? = nil

    init(name: String, libraryID: UUID? = nil) {
        self.id = UUID()
        self.name = name
        self.dateAdded = Date()
        self.libraryID = libraryID ?? LibraryManager.activeLibraryID
    }
}
