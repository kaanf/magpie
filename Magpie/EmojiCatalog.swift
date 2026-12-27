//
//  EmojiCatalog.swift
//  Magpie
//
//  Every emoji this Mac can draw, by group, with the words it is found by.
//  The list is Emoji.txt, read once and off the main thread.
//

import CoreText
import Foundation

nonisolated struct Emoji: Hashable, Sendable {
    let text: String
    let name: String
    /// Lowercase, one by one: the name's own, then the other ones.
    let nameWords: [String]
    let otherWords: [String]
}

nonisolated enum EmojiGroup: String, CaseIterable, Sendable {
    case recent = "Recent"
    case smileys = "Smileys & Emotion"
    case people = "People & Body"
    case nature = "Animals & Nature"
    case food = "Food & Drink"
    case travel = "Travel & Places"
    case activities = "Activities"
    case objects = "Objects"
    case symbols = "Symbols"
    case flags = "Flags"
}

@Observable
final class EmojiCatalog {
    static let shared = EmojiCatalog()

    typealias Section = (group: EmojiGroup, emojis: [Emoji])

    private(set) var sections: [Section] = []
    @ObservationIgnored private var isLoading = false

    private static let recentsKey = "recentEmojis"
    static let recentLimit = 18

    /// Called ahead of the panel, so that it opens with its emojis.
    func load() {
        guard !isLoading else { return }
        isLoading = true
        Task {
            sections = await Task.detached(priority: .userInitiated) {
                let sections = Self.read()
                // What the panel opens with.
                let first = sections.first?.emojis.prefix(EmojiPanel.columns * 8) ?? []
                for start in stride(from: 0, to: first.count, by: EmojiPanel.columns) {
                    _ = EmojiRowImage.image(of: Array(first[start..<min(start + EmojiPanel.columns, first.count)]))
                }
                return sections
            }.value
        }
    }

    var recents: [Emoji] {
        let texts = UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? []
        guard !texts.isEmpty else { return [] }
        let known = Dictionary(sections.flatMap(\.emojis).map { ($0.text, $0) }, uniquingKeysWith: { first, _ in first })
        return texts.compactMap { known[$0] }
    }

    func remember(_ emoji: Emoji) {
        var texts = UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? []
        texts.removeAll { $0 == emoji.text }
        texts.insert(emoji.text, at: 0)
        UserDefaults.standard.set(Array(texts.prefix(Self.recentLimit)), forKey: Self.recentsKey)
    }

    /// Those with a word starting with each word of `query`; by name first.
    func matching(_ query: String) -> [Emoji] {
        let parts = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !parts.isEmpty else { return [] }
        var byName: [Emoji] = [], byOther: [Emoji] = []
        for emoji in sections.lazy.flatMap(\.emojis) {
            let inName = parts.allSatisfy { part in emoji.nameWords.contains { $0.hasPrefix(part) } }
            if inName {
                byName.append(emoji)
            } else if parts.allSatisfy({ part in (emoji.nameWords + emoji.otherWords).contains { $0.hasPrefix(part) } }) {
                byOther.append(emoji)
            }
        }
        return byName + byOther
    }

    private nonisolated static func read() -> [Section] {
        guard let url = Bundle.main.url(forResource: "Emoji", withExtension: "txt"),
              let file = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
        var sections: [Section] = []
        for line in file.split(separator: "\n") {
            if line.hasPrefix("## ") {
                if let group = EmojiGroup(rawValue: String(line.dropFirst(3))) { sections.append((group, [])) }
                continue
            }
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 3, !sections.isEmpty, canDraw(parts[0], font) else { continue }
            sections[sections.count - 1].emojis.append(Emoji(
                text: String(parts[0]), name: String(parts[1]),
                nameWords: parts[1].lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init),
                otherWords: parts[2].split(separator: " ").map(String.init)))
        }
        return sections
    }

    /// The list is newer than some versions of macOS: what the font lacks comes
    /// out as a box or as several glyphs.
    private nonisolated static func canDraw(_ text: Substring, _ font: CTFont) -> Bool {
        let string = NSAttributedString(string: String(text), attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(string)) as? [CTRun] ?? []
        guard runs.count == 1, CTRunGetGlyphCount(runs[0]) == 1 else { return false }
        var glyph = CGGlyph()
        CTRunGetGlyphs(runs[0], CFRange(location: 0, length: 1), &glyph)
        guard glyph != 0,
              let used = (CTRunGetAttributes(runs[0]) as NSDictionary)[kCTFontAttributeName] else { return false }
        return CTFontCopyPostScriptName(used as! CTFont) as String == "AppleColorEmoji"
    }
}
