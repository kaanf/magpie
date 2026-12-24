//
//  TextAssetCards.swift
//  Magpie
//
//  Library cards for the text-only asset types — Skill, MCP server and code
//  snippet — following the Cape "01 · Library" mockup: a content area on top
//  (description / dark command / dark code) and a meta row underneath with a
//  small type chip.
//

import SwiftUI

// MARK: - Shared pieces

enum TextCardStyle {
    /// Code / command well: dark (#16171A) in the dark theme, a light gray
    /// well in the light theme.
    static let codeWell = MagpieTheme.adaptive(
        light: Color(red: 0.96, green: 0.96, blue: 0.965),
        dark: Color(red: 22/255, green: 23/255, blue: 26/255)
    )
    static let codeText = MagpieTheme.adaptive(
        light: Color(white: 0.2),
        dark: Color(red: 214/255, green: 214/255, blue: 214/255)
    )
    static let commandText = MagpieTheme.gray(170/255)
    static let codeFont = Font.system(size: 12.5, design: .monospaced)
    /// Extra leading on top of the font's own (~15 pt) → ≈1.6 line height.
    static let codeLineSpacing: CGFloat = 5

    static func surface(dark: Bool) -> Color {
        dark ? Color(white: 0.13) : .white
    }
    static func mutedText(dark: Bool) -> Color {
        dark ? Color.white.opacity(0.45) : Color(white: 0.6)
    }
}

/// Small rounded type badge ("SKILL", "MCP", "TS").
struct TypeChip: View {
    let text: String
    let foreground: Color
    let background: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(background))
            .lineLimit(1)
            .fixedSize()
    }
}

/// Bottom row: chip · title · trailing caption.
struct TextCardMetaRow: View {
    let chip: TypeChip
    let title: String?
    let caption: String
    let isDarkMode: Bool

    var body: some View {
        HStack(spacing: 8) {
            chip
            if let title, !title.isEmpty {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isDarkMode ? Color.white.opacity(0.92) : Color(white: 0.07))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            Text(caption)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(TextCardStyle.mutedText(dark: isDarkMode))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Skill card

struct SkillCardContent: View {
    let asset: AssetItem
    let isDarkMode: Bool

    private static let indigo = Color(red: 79/255, green: 70/255, blue: 229/255)
    private static let indigoTint = Color(red: 238/255, green: 242/255, blue: 255/255)

    private var tileBackground: Color {
        isDarkMode ? Self.indigo.opacity(0.22) : Self.indigoTint
    }
    private var tileInk: Color {
        isDarkMode ? Color(red: 165/255, green: 180/255, blue: 252/255) : Self.indigo
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tileBackground)
                    .frame(width: 36, height: 36)
                    .overlay(
                        Image(systemName: "star")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(tileInk)
                    )

                Text(asset.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isDarkMode ? Color.white.opacity(0.95) : Color(white: 0.07))
                    .lineLimit(2)
                    .padding(.top, 12)

                let description = SkillText.description(for: asset)
                if !description.isEmpty {
                    Text(description)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .foregroundStyle(isDarkMode ? Color.white.opacity(0.55) : Color(white: 0.47))
                        .lineLimit(3)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)

            TextCardMetaRow(
                chip: TypeChip(text: "SKILL", foreground: tileInk, background: tileBackground),
                title: nil,
                caption: "SKILL.md",
                isDarkMode: isDarkMode
            )
        }
        .background(TextCardStyle.surface(dark: isDarkMode))
    }
}

enum SkillText {
    /// One-line description: notes → prompt → frontmatter `description:` →
    /// first prose line of the markdown body.
    static func description(for asset: AssetItem) -> String {
        let notes = asset.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { return oneLine(notes) }
        let prompt = asset.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prompt.isEmpty { return oneLine(prompt) }

        let body = String((asset.codeContent ?? "").prefix(4000))
        var lines = body.components(separatedBy: .newlines)[...]
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            lines = lines.dropFirst()
            while let line = lines.first, line.trimmingCharacters(in: .whitespaces) != "---" {
                lines = lines.dropFirst()
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("description:") {
                    let value = trimmed.dropFirst("description:".count)
                        .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    if !value.isEmpty { return value }
                }
            }
            lines = lines.dropFirst()
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("```") { continue }
            return trimmed
        }
        return ""
    }

    private static func oneLine(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ")
    }
}

// MARK: - MCP server card

struct MCPCardContent: View {
    let asset: AssetItem
    let isDarkMode: Bool

    var body: some View {
        let info = MCPLaunchInfo(asset: asset)
        VStack(alignment: .leading, spacing: 0) {
            Text(info.display.isEmpty ? "—" : info.display)
                .font(TextCardStyle.codeFont)
                .lineSpacing(TextCardStyle.codeLineSpacing)
                .foregroundStyle(TextCardStyle.commandText)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(TextCardStyle.codeWell)

            TextCardMetaRow(
                chip: TypeChip(
                    text: "MCP",
                    foreground: isDarkMode ? Color(red: 0.45, green: 0.85, blue: 0.62) : Color(red: 24/255, green: 121/255, blue: 78/255),
                    background: isDarkMode ? Color(red: 0.18, green: 0.6, blue: 0.38).opacity(0.22) : Color(red: 233/255, green: 248/255, blue: 239/255)
                ),
                title: asset.title,
                caption: info.transport,
                isDarkMode: isDarkMode
            )
            .background(TextCardStyle.surface(dark: isDarkMode))
        }
    }
}

/// What to show for an MCP server: the launch command (stored in
/// `codeLanguage`) or, failing that, the command/url from the JSON config.
struct MCPLaunchInfo {
    let display: String
    let transport: String

    init(asset: AssetItem) {
        let stored = (asset.codeLanguage ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let server = Self.firstServer(in: asset.codeContent)

        var url = server?["url"] as? String
        if url == nil, stored.hasPrefix("http://") || stored.hasPrefix("https://") { url = stored }
        let type = (server?["type"] as? String ?? server?["transport"] as? String)?.lowercased()

        if let type, ["http", "sse", "streamable-http", "streamablehttp"].contains(type) {
            transport = type == "sse" ? "sse" : "http"
        } else {
            transport = url != nil ? "http" : "stdio"
        }

        // "MCP Server" is the old placeholder used when no command was known.
        if !stored.isEmpty, stored != "MCP Server" {
            display = stored
        } else if let url {
            display = url
        } else if let command = server?["command"] as? String {
            let args = (server?["args"] as? [Any])?.compactMap { $0 as? String } ?? []
            display = ([command] + args).joined(separator: " ")
        } else {
            display = ""
        }
    }

    /// Accepts `{"mcpServers": {"name": {...}}}`, `{"name": {...}}` or a bare
    /// server object.
    private static func firstServer(in json: String?) -> [String: Any]? {
        guard let data = json?.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if root["command"] != nil || root["url"] != nil { return root }
        let container = (root["mcpServers"] as? [String: Any]) ?? (root["servers"] as? [String: Any]) ?? root
        for key in container.keys.sorted() {
            if let server = container[key] as? [String: Any],
               server["command"] != nil || server["url"] != nil {
                return server
            }
        }
        return nil
    }
}

// MARK: - Code snippet card

struct SnippetCardContent: View {
    let asset: AssetItem
    let isDarkMode: Bool

    private static let maxLines = 8

    var body: some View {
        let lines = Self.previewLines(asset.codeContent ?? "")
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: TextCardStyle.codeLineSpacing) {
                ForEach(lines.indices, id: \.self) { index in
                    Text(SnippetHighlighter.highlight(lines[index]))
                        .font(TextCardStyle.codeFont)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(TextCardStyle.codeWell)

            TextCardMetaRow(
                chip: TypeChip(
                    text: Self.languageBadge(asset.codeLanguage),
                    foreground: isDarkMode ? Color.white.opacity(0.7) : Color(white: 0.33),
                    background: isDarkMode ? Color.white.opacity(0.10) : Color(white: 0.93)
                ),
                title: asset.title,
                caption: "Snippet",
                isDarkMode: isDarkMode
            )
            .background(TextCardStyle.surface(dark: isDarkMode))
        }
    }

    private static func previewLines(_ code: String) -> [String] {
        var lines = String(code.prefix(2000))
            .replacingOccurrences(of: "\t", with: "  ")
            .components(separatedBy: .newlines)
        while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
        lines = Array(lines.prefix(maxLines))
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        return lines.isEmpty ? [" "] : lines
    }

    static func languageBadge(_ language: String?) -> String {
        let raw = (language ?? "").trimmingCharacters(in: .whitespaces)
        if raw.isEmpty { return "Code" }
        let known: [String: String] = [
            "typescript": "TS", "javascript": "JS", "python": "PY", "swift": "Swift",
            "rust": "RS", "golang": "Go", "go": "Go", "kotlin": "KT", "ruby": "RB",
            "markdown": "MD", "shell": "SH", "bash": "SH", "zsh": "SH",
            "html": "HTML", "css": "CSS", "json": "JSON", "yaml": "YAML",
            "tsx": "TSX", "jsx": "JSX", "c++": "C++", "csharp": "C#", "c#": "C#",
            "objective-c": "ObjC", "sql": "SQL", "text": "Text", "plain text": "Text",
        ]
        if let short = known[raw.lowercased()] { return short }
        return raw.count <= 6 ? raw : String(raw.prefix(6))
    }
}

/// A tiny, language-agnostic highlighter for card previews: comments, strings,
/// numbers, common keywords and `name(` calls. Not meant to be exact.
enum SnippetHighlighter {
    static let plain = TextCardStyle.codeText
    // Dark values: Material palette; light values: GitHub-light-like, readable on the light well.
    static let comment = MagpieTheme.adaptive(
        light: Color(white: 0.5),
        dark: Color(white: 0.4)                                // #666
    )
    static let keyword = MagpieTheme.adaptive(
        light: Color(red: 130/255, green: 80/255, blue: 223/255),  // #8250df
        dark: Color(red: 199/255, green: 146/255, blue: 234/255)   // #c792ea
    )
    static let string = MagpieTheme.adaptive(
        light: Color(red: 17/255, green: 99/255, blue: 41/255),    // #116329
        dark: Color(red: 195/255, green: 232/255, blue: 141/255)   // #c3e88d
    )
    static let function = MagpieTheme.adaptive(
        light: Color(red: 5/255, green: 80/255, blue: 174/255),    // #0550ae
        dark: Color(red: 130/255, green: 170/255, blue: 255/255)   // #82aaff
    )

    static let keywords: Set<String> = [
        "const", "let", "var", "function", "return", "if", "else", "for", "while", "in", "of",
        "import", "export", "from", "default", "class", "struct", "enum", "func", "def",
        "async", "await", "new", "this", "self", "true", "false", "null", "nil", "None",
        "True", "False", "public", "private", "static", "type", "interface", "extends",
        "guard", "switch", "case", "break", "continue", "try", "catch", "throw", "fn",
        "pub", "use", "mut", "impl", "package", "lambda", "yield", "with", "as",
    ]

    static func highlight(_ line: String) -> AttributedString {
        var result = AttributedString()
        let chars = Array(line)
        var i = 0

        func append(_ s: String, _ color: Color) {
            var piece = AttributedString(s)
            piece.foregroundColor = color
            result += piece
        }

        while i < chars.count {
            let c = chars[i]
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil

            // Line comments: //, #, --
            if (c == "/" && next == "/") || (c == "#" && (i == 0 || chars[i - 1] == " ")) || (c == "-" && next == "-") {
                append(String(chars[i...]), comment)
                break
            }
            if c == "\"" || c == "'" || c == "`" {
                var j = i + 1
                while j < chars.count, chars[j] != c {
                    if chars[j] == "\\" { j += 1 }
                    j += 1
                }
                let end = min(j + 1, chars.count)
                append(String(chars[i..<end]), string)
                i = end
                continue
            }
            if c.isNumber {
                var j = i
                while j < chars.count, chars[j].isNumber || chars[j] == "." || chars[j] == "_" { j += 1 }
                append(String(chars[i..<j]), string)
                i = j
                continue
            }
            if c.isLetter || c == "_" || c == "$" {
                var j = i
                while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "_" || chars[j] == "$" { j += 1 }
                let word = String(chars[i..<j])
                let color: Color
                if keywords.contains(word) {
                    color = keyword
                } else if j < chars.count, chars[j] == "(" {
                    color = function
                } else if i > 0, chars[i - 1] == ".", j < chars.count, chars[j] == "(" {
                    color = function
                } else {
                    color = plain
                }
                append(word, color)
                i = j
                continue
            }
            // Run of other characters.
            var j = i
            while j < chars.count {
                let d = chars[j]
                if d.isLetter || d.isNumber || d == "_" || d == "$" || d == "\"" || d == "'" || d == "`" || d == "/" || d == "#" || d == "-" { break }
                j += 1
            }
            if j == i { j = i + 1 }
            append(String(chars[i..<j]), plain)
            i = j
        }
        return result
    }
}
