//
//  StyleGuide.swift
//  Magpie
//
//  Reads a design language document (markdown) for display.
//

import Foundation

// MARK: - Markdown → sections

/// The generated document split at its `##` headings, one page per section.
enum StyleGuide {
    enum Block {
        case heading(String)
        /// "**Label:** text" bullets carry their label separately.
        case bullet(label: String?, text: String)
        case table([[String]])
        case code(String)
        case paragraph(String)
    }

    struct Section {
        var title: String
        var blocks: [Block] = []

        /// Short name for the sidebar; the document's own when it isn't a known one.
        var name: String {
            let t = title.lowercased()
            let names = [("colo", "Colors"), ("typo", "Type"), ("layout", "Spacing"), ("shape", "Shapes"),
                         ("component", "Components"), ("image", "Imagery"), ("don", "Do and don't"), ("token", "CSS tokens")]
            return names.first { t.contains($0.0) }?.1 ?? title
        }

        /// SF Symbol and the color of its tile in the sidebar.
        var icon: (symbol: String, tint: UInt32) {
            switch name {
            case "Overview": ("eye.fill", 0x858A94)
            case "Colors": ("paintpalette.fill", 0x7763D2)
            case "Type": ("textformat", 0xD98324)
            case "Spacing": ("ruler.fill", 0xD4604F)
            case "Shapes": ("square.on.circle", 0x2A9274)
            case "Components": ("switch.2", 0x4A86C9)
            case "Imagery": ("photo.fill", 0xC05A8C)
            case "Do and don't": ("checkmark", 0x4E9A51)
            case "CSS tokens": ("curlybraces", 0x5B6270)
            default: ("text.alignleft", 0x858A94)
            }
        }
    }

    static func sections(in markdown: String) -> [Section] {
        var out = [Section(title: "Overview")]
        var code: [String]?
        var table: [[String]] = []
        func add(_ block: Block) { out[out.count - 1].blocks.append(block) }
        func flushTable() { if !table.isEmpty { add(.table(table)); table = [] } }

        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let lines = code { add(.code(lines.joined(separator: "\n"))); code = nil }
                else { flushTable(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.hasPrefix("|") {
                // Skip the |---|---| separator row.
                if line.allSatisfy({ "|-: ".contains($0) }) { continue }
                var cells = line.split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                cells.removeFirst()
                if cells.last?.isEmpty == true { cells.removeLast() }
                table.append(cells)
                continue
            }
            flushTable()
            if line.isEmpty || line.allSatisfy({ $0 == "-" }) { continue }
            if line.hasPrefix("## ") { out.append(Section(title: String(line.dropFirst(3)))) }
            else if line.hasPrefix("# ") { continue } // the document title; the sheet shows its own
            else if line.hasPrefix("#") { add(.heading(line.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))) }
            else if line.hasPrefix("- ") || line.hasPrefix("* ") { add(bullet(String(line.dropFirst(2)))) }
            else { add(.paragraph(line)) }
        }
        if let lines = code { add(.code(lines.joined(separator: "\n"))) }
        flushTable()
        return out
    }

    private static func bullet(_ text: String) -> Block {
        if text.hasPrefix("**"), let end = text.dropFirst(2).range(of: "**") {
            var label = String(text[text.index(text.startIndex, offsetBy: 2)..<end.lowerBound])
            var rest = String(text[end.upperBound...])
            // Only "**Label:** …" or "**Label**: …", not a bold word in a sentence.
            if label.hasSuffix(":") { label.removeLast() }
            else if rest.hasPrefix(":") { rest.removeFirst() }
            else { return .bullet(label: nil, text: text) }
            return .bullet(label: label, text: rest.trimmingCharacters(in: .whitespaces))
        }
        return .bullet(label: nil, text: text)
    }

    /// The section as Do/Don't rows, or nil when any part of it doesn't fit
    /// that shape (it is then shown as plain text, so nothing gets lost).
    static func rules(in section: Section) -> [(yes: String?, no: String?)]? {
        guard section.title.lowercased().contains("don") else { return nil }
        var yes: [String] = [], no: [String] = []
        var heading: Bool? // true under "### Do", false under "### Don't"

        for block in section.blocks {
            switch block {
            case .heading(let text):
                heading = !text.lowercased().hasPrefix("don")
            case .bullet(let label, let text):
                let full = (label.map { "**\($0):** " } ?? "") + text
                let parts = split(full.replacingOccurrences(of: "’", with: "'"))
                if parts.yes == nil, parts.no == nil {
                    guard let heading else { return nil }
                    if heading { yes.append(full) } else { no.append(full) }
                } else {
                    if let y = parts.yes { yes.append(y) }
                    if let n = parts.no { no.append(n) }
                }
            default:
                return nil
            }
        }
        guard !yes.isEmpty || !no.isEmpty else { return nil }
        return (0..<max(yes.count, no.count)).map {
            (yes.indices.contains($0) ? yes[$0] : nil, no.indices.contains($0) ? no[$0] : nil)
        }
    }

    /// "**Do** x. **Don't** y." → (x., y.)
    private static func split(_ text: String) -> (yes: String?, no: String?) {
        func tidy(_ s: Substring) -> String? {
            let t = s.trimmingCharacters(in: CharacterSet(charactersIn: " :/—–"))
            return t.isEmpty ? nil : t.prefix(1).uppercased() + t.dropFirst()
        }
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let yes = text.range(of: "^\\*\\*do:?\\*\\*", options: options)
        let no = text.range(of: "\\*\\*don't:?\\*\\*", options: options)
        switch (yes, no) {
        case let (y?, n?): return (tidy(text[y.upperBound..<n.lowerBound]), tidy(text[n.upperBound...]))
        case let (y?, nil): return (tidy(text[y.upperBound...]), nil)
        case let (nil, n?) where n.lowerBound == text.startIndex: return (nil, tidy(text[n.upperBound...]))
        default: return (nil, nil)
        }
    }

    // MARK: Colors

    static func hexCodes(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "#[0-9A-Fa-f]{6}\\b") else { return [] }
        var seen = Set<String>(), out: [String] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(match.range, in: text) else { continue }
            let hex = text[r].uppercased()
            if seen.insert(hex).inserted { out.append(hex) }
            if out.count >= 16 { break }
        }
        return out
    }

    /// The most colorful ones: a guide starts with its whites and greys.
    static func liveliest(_ hexes: [String], count: Int) -> [String] {
        func chroma(_ hex: String) -> Double {
            guard let rgb = ColorIndex.parseHex(hex) else { return 0 }
            return Double(max(rgb.r, rgb.g, rgb.b) - min(rgb.r, rgb.g, rgb.b))
        }
        return Array(hexes.sorted { chroma($0) > chroma($1) }.prefix(count))
    }

    // MARK: What the guide says in numbers

    /// The guide's colors, fonts and sizes, for showing the style instead of
    /// describing it. Whatever it doesn't name stays empty.
    struct Look {
        var colors: [(role: String, hex: String)] = []
        var headingFont: String?
        var bodyFont: String?
        var spacing: [CGFloat] = []
        var radii: [CGFloat] = []

        /// The first color whose role has one of the words, tried in order.
        func color(_ words: String..., not excluded: String = "\u{0}") -> String? {
            for word in words {
                if let match = colors.first(where: { $0.role.lowercased().contains(word) && !$0.role.lowercased().contains(excluded) }) {
                    return match.hex
                }
            }
            return nil
        }
    }

    static func look(of sections: [Section]) -> Look {
        var look = Look()
        for case .table(let rows) in sections.flatMap(\.blocks) {
            for cells in rows {
                guard let role = cells.first, let hex = hexCodes(in: cells.joined(separator: " ")).first,
                      !look.colors.contains(where: { $0.hex == hex }) else { continue }
                look.colors.append((role.trimmingCharacters(in: CharacterSet(charactersIn: "*` ")), hex))
            }
        }
        for case .code(let css) in sections.flatMap(\.blocks) {
            for (name, value) in declarations(in: css) {
                if name.contains("font"), !["size", "weight", "line"].contains(where: name.contains), let family = family(value) {
                    if ["head", "display", "title"].contains(where: name.contains) { look.headingFont = look.headingFont ?? family }
                    else if !name.contains("mono") { look.bodyFont = look.bodyFont ?? family }
                } else if name.contains("radius"), let size = points(value), size > 0, size < 100 {
                    look.radii.append(size)
                } else if name.contains("space") || name.contains("spacing"), !name.contains("letter"),
                          let size = points(value), size > 0, size <= 96 {
                    look.spacing.append(size)
                }
            }
        }
        look.radii = Array(Set(look.radii)).sorted()
        look.spacing = Array(Set(look.spacing)).sorted()
        return look
    }

    /// "--space-2: 8px;" → ("space-2", "8px")
    private static func declarations(in css: String) -> [(name: String, value: String)] {
        css.components(separatedBy: CharacterSet(charactersIn: ";\n{")).compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("--"), let colon = line.firstIndex(of: ":") else { return nil }
            return (line[line.index(line.startIndex, offsetBy: 2)..<colon].lowercased(),
                    line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
    }

    private static func points(_ value: String) -> CGFloat? {
        let first = value.split(separator: " ").first.map(String.init) ?? value
        if first.hasSuffix("rem") { return Double(first.dropLast(3)).map { $0 * 16 } }
        if first.hasSuffix("px") { return Double(first.dropLast(2)).map { CGFloat($0) } }
        return nil
    }

    private static func family(_ value: String) -> String? {
        let first = value.split(separator: ",").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) }
        guard let first, !first.isEmpty, !first.hasPrefix("var(") else { return nil }
        return first
    }
}
