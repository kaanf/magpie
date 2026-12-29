//
//  LibrarySearch.swift
//  Magpie
//
//  The state of the search: open or not, the applied query and the last
//  searches. The text being typed lives in `SearchField`; the gallery only
//  follows `query`, so a keystroke never re-renders it.
//

import Foundation

@Observable
final class LibrarySearch {
    private(set) var isOpen = false
    /// The applied query.
    var query = ""
    /// Raised to put the cursor in the field (⌘F while it is already open).
    private(set) var focusRequest = 0
    private(set) var recents: [String]

    private static let recentsKey = "recentSearches"
    private static let recentsLimit = 3

    init() {
        recents = UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? []
    }

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    func open() {
        isOpen = true
        focusRequest += 1
    }

    func close() {
        remember()
        query = ""
        isOpen = false
    }

    /// Keeps the query for the "Recent" list, newest first.
    func remember() {
        let used = trimmedQuery
        guard !used.isEmpty else { return }
        let others = recents.filter { $0.caseInsensitiveCompare(used) != .orderedSame }
        recents = Array(([used] + others).prefix(Self.recentsLimit))
        UserDefaults.standard.set(recents, forKey: Self.recentsKey)
    }
}

extension AssetItem {
    /// Matches the name, prompt, notes, tags, site, code and the collections it is in,
    /// ignoring case and accents (without copying the fields: snippets can be
    /// large).
    func matches(_ query: String) -> Bool {
        func has(_ text: String) -> Bool {
            text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return has(title) || has(prompt) || has(notes) || tags.contains(where: has)
            || collectionNames.contains(where: has)
            || (codeContent.map(has) ?? false)
            || matchesSite(query)
    }

    /// The site and page it came from. Only what a person would type: with "https" or "www"
    /// left in, those letters would find every link.
    private func matchesSite(_ query: String) -> Bool {
        guard sourceURL.contains("://") else { return false }
        let wanted = Self.site(query)
        return !wanted.isEmpty && Self.site(sourceURL).range(of: wanted, options: .caseInsensitive) != nil
    }

    /// "https://www.linear.app/features/?ref=x" → "linear.app/features".
    private static func site(_ address: String) -> Substring {
        var rest = address[...]
        if let scheme = rest.range(of: "://") { rest = rest[scheme.upperBound...] }
        if rest.lowercased().hasPrefix("www.") { rest = rest.dropFirst(4) }
        rest = rest.prefix { $0 != "?" && $0 != "#" }
        if rest.hasSuffix("/") { rest = rest.dropLast() }
        return rest
    }
}
