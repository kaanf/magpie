//
//  LibraryViewOptions.swift
//  Magpie
//
//  What the library shows and in which order: one value, edited by the view
//  panel, the search panel and the filter pill.
//

import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case library = "Library"
    case collections = "Collections"
    case spaces = "Boards"

    var id: String { rawValue }

    var icon: MenuIcon {
        switch self {
        case .library: return .library
        case .collections: return .collections
        case .spaces: return .boards
        }
    }

    var key: String {
        switch self {
        case .library: return "⌘1"
        case .collections: return "⌘2"
        case .spaces: return "⌘3"
        }
    }
}

enum SidebarCategory: String, CaseIterable, Identifiable {
    case all = "All"
    case unsorted = "Unsorted"
    case trash = "Trash"

    var id: String { rawValue }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case mostRecent = "Newest"
    case oldestFirst = "Oldest"
    case nameAZ = "A–Z"
    case nameZA = "Z–A"

    var id: String { rawValue }
}

struct LibraryViewOptions: Equatable {
    var category: SidebarCategory = .all
    var type: AssetType?
    var color: BaseColor?
    var sort: SortOrder = .mostRecent

    /// Something is hidden: the filter pill says what.
    var isFiltered: Bool { category != .all || type != nil || color != nil }

    /// "Trash", "Unsorted, Videos, Blue".
    var filterTitle: String {
        [category == .all ? nil : category.rawValue, type?.pluralName, color?.label]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    /// The saves to show for these options and a search, in order.
    func apply(to assets: [AssetItem], matching query: String) -> [AssetItem] {
        let shown = assets.filter { asset in
            switch category {
            case .all: guard !asset.isTrash else { return false }
            case .unsorted: guard !asset.isTrash, asset.isUnassigned else { return false }
            case .trash: guard asset.isTrash else { return false }
            }
            if let type, asset.assetType != type { return false }
            if let color {
                guard let hexes = asset.dominantColorsHex, !hexes.isEmpty,
                      ColorIndex.buckets(forHexes: hexes).contains(color) else { return false }
            }
            return query.isEmpty || asset.matches(query)
        }
        switch sort {
        case .mostRecent: return shown.sorted { $0.dateAdded > $1.dateAdded }
        case .oldestFirst: return shown.sorted { $0.dateAdded < $1.dateAdded }
        case .nameAZ: return shown.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .nameZA: return shown.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending }
        }
    }

    mutating func clearFilters() {
        category = .all
        type = nil
        color = nil
    }
}

extension AssetType {
    /// The types the app shows today, in the search panel's order.
    static var searchable: [AssetType] {
        let media: [AssetType] = [.image, .webLink, .video, .gif]
        return AppFeatures.textAssets ? media + [.skill, .codeSnippet, .mcpServer] : media
    }

    var pluralName: String {
        switch self {
        case .image: return "Images"
        case .gif: return "GIFs"
        case .video: return "Videos"
        case .webLink: return "Links"
        case .codeSnippet: return "Snippets"
        case .mcpServer: return "MCP servers"
        case .skill: return "Skills"
        }
    }
}

/// "1 save", "7 saves".
func savesLabel(_ count: Int) -> String { "\(count) \(count == 1 ? "save" : "saves")" }
