//
//  ReleaseNotes.swift
//  Magpie
//
//  Highlights of the installed version for the About page, read from the
//  CHANGELOG.md bundled with the app — writing the changelog is all a release needs.
//

import Foundation

struct ReleaseNotes {
    struct Highlight: Identifiable {
        let id: Int
        let title: String
        let detail: String
    }

    let version: String
    let highlights: [Highlight]

    /// Notes for `version`, or the newest released section if it has none.
    static func load(version: String, limit: Int = 4) -> ReleaseNotes? {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return parse(text, version: version, limit: limit)
    }

    static func parse(_ text: String, version: String, limit: Int) -> ReleaseNotes? {
        // "## [0.1.18] — 2026-12-26" starts a section.
        var sections: [(version: String, bullets: [String])] = []
        var inBullet = false
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("## [") {
                let name = line.dropFirst(4).prefix { $0 != "]" }
                sections.append((String(name), []))
                inBullet = false
            } else if line.hasPrefix("- "), !sections.isEmpty {
                sections[sections.count - 1].bullets.append(String(line.dropFirst(2)))
                inBullet = true
            } else if inBullet, line.hasPrefix("  "), let last = sections.indices.last {
                // A bullet wrapped onto the next line.
                sections[last].bullets[sections[last].bullets.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                inBullet = false
            }
        }

        let filled = sections.filter { !$0.bullets.isEmpty && $0.version != "Unreleased" }
        guard let section = filled.first(where: { $0.version == version }) ?? filled.first else { return nil }

        // Bullets with a bold lead are the headline changes; plain ones fill up.
        let bold = section.bullets.filter { $0.hasPrefix("**") }
        let plain = section.bullets.filter { !$0.hasPrefix("**") }
        let highlights = (bold + plain).prefix(limit).enumerated().map { index, bullet in
            split(bullet, id: index)
        }
        return ReleaseNotes(version: section.version, highlights: highlights)
    }

    /// "**Native toolbar**, the same everywhere." → "Native toolbar" / "The same everywhere."
    private static func split(_ bullet: String, id: Int) -> Highlight {
        func clean(_ s: some StringProtocol) -> String {
            s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        }
        let edges = CharacterSet(charactersIn: " .,:;—–")
        if bullet.hasPrefix("**"), let end = bullet.dropFirst(2).range(of: "**") {
            let title = clean(bullet[bullet.index(bullet.startIndex, offsetBy: 2)..<end.lowerBound])
                .trimmingCharacters(in: edges)
            let rest = String(clean(bullet[end.upperBound...]).drop { " .,:;—–".contains($0) })
            return Highlight(id: id, title: title, detail: rest.prefix(1).uppercased() + rest.dropFirst())
        }
        return Highlight(id: id, title: clean(bullet).trimmingCharacters(in: edges), detail: "")
    }
}
