//
//  DesignLanguage.swift
//  Magpie
//
//  "Design language" for a collection: the default AI provider looks at the
//  collection's images (plus their titles, prompts, tags and extracted palettes)
//  and writes one markdown document describing the shared visual style —
//  palette with roles, typography, layout & spacing, shapes, components,
//  imagery, do/don't, and ready-to-use CSS design tokens.
//
//  The result is stored on the collection (`AssetCollection.designLanguage`) and
//  written into every export of that collection as `design.md`, so the agent
//  building the project follows the same style.
//

import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Generator

enum DesignLanguageExtractor {

    /// At most this many images are sent; larger collections are sampled evenly.
    static let maxImages = 12

    /// Visual assets in the collection that have an image file to look at.
    static func visualAssets(_ assets: [AssetItem]) -> [AssetItem] {
        assets.filter {
            !$0.isTrash && !$0.isDeleted && !$0.relativeFilePath.isEmpty &&
            ($0.assetType == .image || $0.assetType == .gif || $0.assetType == .webLink)
        }
    }

    /// Generates the document. Throws `AIError.notConnected` without a provider.
    static func generate(collectionName: String, assets: [AssetItem]) async throws -> String {
        let visual = visualAssets(assets)
        guard !visual.isEmpty else {
            throw AIError.http("This collection has no images to look at yet.")
        }
        let picked = sample(visual, count: maxImages)
        let sources = picked.map { FileManagerHelper.absolutePath(for: $0.relativeFilePath) }

        // Downscale to ~1024 px JPEGs: plenty for reading a style, and keeps the
        // request small and fast for every provider.
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("magpie-design-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }
        let images = await Task.detached { downscaledJPEGs(sources, into: workDir) }.value
        guard !images.isEmpty else { throw AIError.http("Couldn't read the collection's images.") }

        let prompt = instruction(collectionName: collectionName, picked: picked, all: assets)
        let text = try await AIClient.visionChat(
            cfg: try resolved(),
            instruction: prompt,
            images: images.map { ($0, "image/jpeg") },
            maxTokens: 6000,
            timeout: 240
        )
        return clean(text)
    }

    private static func resolved() throws -> ResolvedProvider {
        guard let cfg = AIClient.resolveDefault() else { throw AIError.notConnected }
        return cfg
    }

    /// Evenly spread pick so a big collection isn't judged by its newest items only.
    private static func sample(_ items: [AssetItem], count: Int) -> [AssetItem] {
        guard items.count > count else { return items }
        let step = Double(items.count) / Double(count)
        return (0..<count).map { items[Int(Double($0) * step)] }
    }

    private static func instruction(collectionName: String, picked: [AssetItem], all: [AssetItem]) -> String {
        // Per-image notes, in the same order the images are attached.
        let perImage = picked.enumerated().map { i, asset -> String in
            var parts = ["Image \(i + 1): \"\(asset.title)\" (\(asset.assetType == .webLink ? "website screenshot" : asset.fileFormat))"]
            if let colors = asset.dominantColorsHex, !colors.isEmpty { parts.append("palette \(colors.joined(separator: " "))") }
            if !asset.tags.isEmpty { parts.append("tags: \(asset.tags.joined(separator: ", "))") }
            if !asset.prompt.isEmpty { parts.append("prompt: \(asset.prompt.prefix(220))") }
            if !asset.notes.isEmpty { parts.append("notes: \(asset.notes.prefix(160))") }
            return "- " + parts.joined(separator: " · ")
        }.joined(separator: "\n")

        // Most common extracted colours across the whole collection.
        var counts: [String: Int] = [:]
        for asset in all { for hex in asset.dominantColorsHex ?? [] { counts[hex.uppercased(), default: 0] += 1 } }
        let common = counts.sorted { $0.value > $1.value }.prefix(14).map(\.key).joined(separator: " ")

        return """
        You are a senior product designer. The attached images are visual references a \
        user collected in a collection called "\(collectionName)". Study them together and \
        write the shared DESIGN LANGUAGE they imply, so a developer or AI agent can build a \
        new product that clearly belongs to the same visual family.

        What Magpie already knows about the images (machine-extracted, may be imperfect):
        \(perImage)
        Most frequent colours across the collection: \(common.isEmpty ? "unknown" : common)

        Write a Markdown document with exactly these sections:

        # \(collectionName) — Design Language
        One short paragraph: the overall mood and personality in plain words.

        ## Colour palette
        A table: | Role | Hex | Usage |. Roles such as background, surface, text, muted \
        text, primary accent, secondary accent, border, success/warning if visible. Prefer \
        the extracted hex values when they fit what you see; correct them when they don't.

        ## Typography
        The type feel (serif/sans/mono, geometric/humanist, weight contrast, case, \
        tracking), a suggested heading and body font pairing (free Google Fonts or system \
        fonts), and a size scale (e.g. 48/32/24/18/16/14 px) with line heights.

        ## Layout & spacing
        Grid, density, whitespace, alignment, a spacing scale, max content width.

        ## Shape & depth
        Corner radii, borders, shadows/elevation, gradients, glass/blur, textures.

        ## Components & patterns
        Buttons, cards, navigation, inputs and other UI patterns seen in the references, \
        each described concretely enough to build.

        ## Imagery & iconography
        Photo/illustration style, icon style, how images are framed.

        ## Do / Don't
        5–8 bullet pairs that keep a new design on-style.

        ## Design tokens
        A single ```css code block with a :root { } of CSS custom properties: colours, \
        font families, font sizes, spacing, radii, shadows.

        Rules: describe only what the images support; say "not visible in the references" \
        rather than inventing. Don't name brands or copy logos. Be concrete (numbers, hex \
        codes) rather than vague. Output ONLY the Markdown document — no preamble, no \
        closing remarks.
        """
    }

    /// Strips a wrapping ```markdown fence or chatter some models add.
    private static func clean(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            if let firstNewline = t.firstIndex(of: "\n") { t = String(t[t.index(after: firstNewline)...]) }
            if t.hasSuffix("```") { t = String(t.dropLast(3)) }
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let heading = t.range(of: "# "), heading.lowerBound != t.startIndex,
           t[t.startIndex..<heading.lowerBound].count < 200 {
            t = String(t[heading.lowerBound...])
        }
        return t
    }

    /// Writes each readable image as a JPEG no larger than `maxPixel` on its long side.
    nonisolated static func downscaledJPEGs(_ sources: [URL], maxPixel: Int = 1024, into dir: URL) -> [URL] {
        var out: [URL] = []
        for (i, src) in sources.enumerated() {
            guard let source = CGImageSourceCreateWithURL(src as CFURL, nil) else { continue }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { continue }
            let dest = dir.appendingPathComponent("ref-\(i + 1).jpg")
            guard let writer = CGImageDestinationCreateWithURL(dest as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(writer, cg, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
            if CGImageDestinationFinalize(writer) { out.append(dest) }
        }
        return out
    }
}

// MARK: - Sheet

/// Identifies which collection's design-language sheet is open.
struct DesignLanguageTarget: Identifiable {
    let name: String
    var id: String { name }
}

struct DesignLanguageSheet: View {
    let collection: AssetCollection
    let assets: [AssetItem]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var isGenerating = false
    @State private var errorText: String?
    @State private var copied = false

    private var doc: String { collection.designLanguage ?? "" }
    private var imageCount: Int { DesignLanguageExtractor.visualAssets(assets).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if isGenerating {
                generatingState
            } else if doc.isEmpty {
                emptyState
            } else {
                swatches
                ScrollView {
                    MarkdownBlocksView(markdown: doc)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(fieldBackground)
                .frame(minHeight: 340)
            }

            if let errorText {
                Text(errorText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color(red: 0.90, green: 0.45, blue: 0.30))
                    .fixedSize(horizontal: false, vertical: true)
            }

            footer
        }
        .padding(20)
        .frame(width: 640)
        .frame(maxHeight: 720)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(MagpieTheme.paper)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(MagpieTheme.hairline, lineWidth: 1))
        )
        .magpieColorScheme()
    }

    // MARK: Parts

    private var header: some View {
        VStack(spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "swatchpalette")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MagpieTheme.accent)
                Text("Design Language")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MagpieTheme.ink)
            }
            Text("“\(collection.name)”" + (collection.designLanguageDate.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MagpieTheme.mutedInk)
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "eyedropper.halffull")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(MagpieTheme.mutedInk.opacity(0.6))
            Text("Turn this collection into a style guide")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MagpieTheme.ink)
            Text("AI looks at \(min(imageCount, DesignLanguageExtractor.maxImages)) of the \(imageCount) images and writes the shared colours, typography, spacing, components and CSS design tokens. It's added to every export of this collection as design.md, so the agent builds in the same style.")
                .font(.system(size: 12))
                .foregroundStyle(MagpieTheme.mutedInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }

    private var generatingState: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Studying \(min(imageCount, DesignLanguageExtractor.maxImages)) images…")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MagpieTheme.ink)
            Text("This usually takes 20–60 seconds.")
                .font(.system(size: 11.5))
                .foregroundStyle(MagpieTheme.mutedInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }

    /// Every hex code in the document, as clickable chips (click copies).
    @ViewBuilder private var swatches: some View {
        let hexes = Self.hexCodes(in: doc)
        if !hexes.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(hexes, id: \.self) { hex in
                        Button { copy(hex) } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Self.color(hex))
                                    .overlay(Circle().strokeBorder(MagpieTheme.fg(0.15), lineWidth: 0.5))
                                    .frame(width: 16, height: 16)
                                Text(hex)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(MagpieTheme.ink.opacity(0.8))
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                            .background(Capsule().fill(MagpieTheme.fg(0.06)))
                        }
                        .buttonStyle(.microAnimated)
                        .help("Copy \(hex)")
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if !doc.isEmpty && !isGenerating {
                GhostPillButton(title: copied ? "Copied" : "Copy", height: 32, icon: copied ? "checkmark" : "doc.on.doc") {
                    copy(doc)
                }
                GhostPillButton(title: "Remove", height: 32) {
                    collection.designLanguage = nil
                    collection.designLanguageDate = nil
                }
            }
            Spacer()
            GhostPillButton(title: "Done", height: 32) { dismiss() }
            if !isGenerating {
                GelPillButton(title: doc.isEmpty ? "Extract design language" : "Regenerate",
                              icon: doc.isEmpty ? "sparkles" : "arrow.clockwise") { generate() }
                    .disabled(imageCount == 0)
                    .opacity(imageCount == 0 ? 0.45 : 1)
            }
        }
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.03))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(MagpieTheme.hairline, lineWidth: 1))
    }

    // MARK: Actions

    private func generate() {
        errorText = nil
        isGenerating = true
        let name = collection.name
        let items = assets
        Task {
            do {
                let text = try await DesignLanguageExtractor.generate(collectionName: name, assets: items)
                // Saved on the collection even if the sheet was closed meanwhile.
                collection.designLanguage = text
                collection.designLanguageDate = Date()
            } catch {
                errorText = error.localizedDescription
            }
            isGenerating = false
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        if text == doc {
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
        }
    }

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

    static func color(_ hex: String) -> Color {
        guard let rgb = ColorIndex.parseHex(hex) else { return .gray }
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

// MARK: - Minimal Markdown renderer

/// Renders the block structure we ask the model for: headings, bullets, tables,
/// fenced code and paragraphs (inline bold/italic/code via AttributedString).
private struct MarkdownBlocksView: View {
    let markdown: String

    private enum Block: Hashable {
        case heading(Int, String)
        case bullet(String)
        case table([String])
        case code(String)
        case paragraph(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func view(for block: Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(.system(size: level == 1 ? 18 : level == 2 ? 14.5 : 13, weight: .bold))
                .foregroundStyle(MagpieTheme.ink)
                .padding(.top, level == 1 ? 0 : 8)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(MagpieTheme.mutedInk)
                Text(inline(text)).foregroundStyle(MagpieTheme.ink.opacity(0.88))
            }
            .font(.system(size: 12.5))
        case .table(let rows):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    let cells = row.split(separator: "|", omittingEmptySubsequences: false)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .dropFirst().dropLast()
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { c, cell in
                            HStack(spacing: 5) {
                                let bare = cell.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
                                if bare.hasPrefix("#"), bare.count == 7, ColorIndex.parseHex(bare) != nil {
                                    Circle().fill(DesignLanguageSheet.color(bare)).frame(width: 9, height: 9)
                                }
                                Text(inline(cell))
                            }
                            .frame(width: c == 2 ? nil : 130, alignment: .leading)
                            .frame(maxWidth: c == 2 ? .infinity : nil, alignment: .leading)
                        }
                    }
                    .font(.system(size: 12, weight: i == 0 ? .semibold : .regular))
                    .foregroundStyle(i == 0 ? MagpieTheme.mutedInk : MagpieTheme.ink.opacity(0.88))
                }
            }
        case .code(let code):
            Text(code)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(MagpieTheme.ink.opacity(0.85))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MagpieTheme.fg(0.05)))
        case .paragraph(let text):
            Text(inline(text))
                .font(.system(size: 12.5))
                .foregroundStyle(MagpieTheme.ink.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }

    private var blocks: [Block] {
        var out: [Block] = []
        var code: [String]? = nil
        var table: [String] = []
        func flushTable() { if !table.isEmpty { out.append(.table(table)); table = [] } }

        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil }
                else { flushTable(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.hasPrefix("|") {
                // Skip the |---|---| separator row.
                if !line.contains(where: { $0.isLetter || $0.isNumber || $0 == "#" }) { continue }
                table.append(line); continue
            }
            flushTable()
            if line.isEmpty { continue }
            if line.hasPrefix("### ") { out.append(.heading(3, String(line.dropFirst(4)))) }
            else if line.hasPrefix("## ") { out.append(.heading(2, String(line.dropFirst(3)))) }
            else if line.hasPrefix("# ") { out.append(.heading(1, String(line.dropFirst(2)))) }
            else if line.hasPrefix("- ") || line.hasPrefix("* ") { out.append(.bullet(String(line.dropFirst(2)))) }
            else { out.append(.paragraph(line)) }
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flushTable()
        return out
    }
}
