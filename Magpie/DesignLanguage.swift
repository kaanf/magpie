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

    @Environment(\.sheetDismiss) private var dismiss
    @State private var isGenerating = false
    @State private var errorText: String?
    /// The last text put on the clipboard, for the "Copied" feedback.
    @State private var copied: String?
    @State private var selection = 0
    @State private var confirmRemove = false

    private var markdown: String { collection.designLanguage ?? "" }
    private var visuals: [AssetItem] { DesignLanguageExtractor.visualAssets(assets) }

    var body: some View {
        // The style guide is a wide two-pane sheet: it needs to know how much
        // window there is, so it never runs past the edges of a small one.
        GeometryReader { geo in
            Group {
                if isGenerating {
                    generatingState
                        .sheetCard(width: 460)
                } else if markdown.isEmpty {
                    emptyState
                        .sheetCard(width: 460)
                } else {
                    guide
                        .frame(height: max(320, min(600, geo.size.height - 72)))
                        .sheetCard(width: min(860, geo.size.width - 48))
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    // MARK: Before there is a guide

    private var emptyState: some View {
        VStack(spacing: 0) {
            ReferenceFan(items: visuals)
                .padding(.top, 8)
                .padding(.bottom, 22)
            Text(visuals.isEmpty ? "Nothing to look at yet" : "Turn “\(collection.name)” into a style guide")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(MagpieTheme.ink)
                .multilineTextAlignment(.center)
            Text(visuals.isEmpty
                 ? "Add a few images or web links to this collection first. AI reads its style from them."
                 : "AI studies \(imagePhrase) and writes down the colors, type, spacing and components they share. The guide goes into every export as design.md.")
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(MagpieTheme.mutedInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 360)
                .padding(.top, 8)
            errorLine
                .padding(.top, 14)
            HStack(spacing: 10) {
                Spacer()
                secondaryButton("Cancel") { dismiss() }
                primaryButton("Create Style Guide", enabled: !visuals.isEmpty) { generate() }
            }
            .padding(.top, 26)
        }
        .frame(maxWidth: .infinity)
    }

    private var generatingState: some View {
        VStack(spacing: 0) {
            ReferenceFan(items: visuals)
                .padding(.top, 8)
                .padding(.bottom, 22)
            Text("Studying \(imagePhrase)…")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(MagpieTheme.ink)
            Text("Usually 20–60 seconds. You can close this; the guide is saved to the collection when it's ready.")
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(MagpieTheme.mutedInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
                .padding(.top, 8)
            ProgressView()
                .progressViewStyle(.linear)
                .frame(width: 220)
                .padding(.top, 20)
            HStack {
                Spacer()
                secondaryButton("Close") { dismiss() }
            }
            .padding(.top, 22)
        }
        .frame(maxWidth: .infinity)
    }

    private var imagePhrase: String {
        let total = visuals.count, used = min(total, DesignLanguageExtractor.maxImages)
        if used < total { return "\(used) of \(total) images" }
        return total == 1 ? "1 image" : "\(total) images"
    }

    // MARK: The guide

    private var guide: some View {
        let sections = StyleGuide.sections(in: markdown)
        let index = min(selection, max(0, sections.count - 1))
        return VStack(alignment: .leading, spacing: 16) {
            SheetHeader(
                title: "Design Language",
                subtitle: collection.name + (collection.designLanguageDate.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
            )

            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(sections.enumerated()), id: \.offset) { i, section in
                            sidebarRow(section.title, icon: section.icon, isSelected: i == index) { selection = i }
                        }
                    }
                }
                .frame(width: 176)

                ScrollView {
                    if sections.indices.contains(index) {
                        page(sections[index], isOverview: index == 0)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .id(index) // every page opens at its top
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .background(AquaFieldBezel(shape: RoundedRectangle(cornerRadius: 10, style: .continuous)))
            }
            .frame(maxHeight: .infinity)

            errorLine

            HStack(spacing: 10) {
                secondaryButton("Remove") { confirmRemove = true }
                secondaryButton("Regenerate") { generate() }
                    .disabled(visuals.isEmpty)
                    .opacity(visuals.isEmpty ? 0.45 : 1)
                Spacer()
                secondaryButton(copied == markdown ? "Copied" : "Copy Markdown") { copy(markdown) }
                primaryButton("Done", enabled: true) { dismiss() }
            }
        }
        .confirmationDialog("Remove this design language?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                withAnimation(MagpieTheme.uiMotion) {
                    collection.designLanguage = nil
                    collection.designLanguageDate = nil
                }
            }
        } message: {
            Text("The guide is deleted from “\(collection.name)”. Your images stay.")
        }
    }

    private func sidebarRow(_ title: String, icon: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MagpieTheme.ink.opacity(isSelected ? 0.9 : 0.55))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(MagpieTheme.ink.opacity(isSelected ? 1 : 0.8))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(MagpieTheme.fg(isSelected ? 0.1 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func page(_ section: StyleGuide.Section, isOverview: Bool) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(isOverview ? collection.name : section.title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(MagpieTheme.ink)
            if isOverview { colorStrip }
            StyleGuidePage(section: section, isLead: isOverview, copied: copied, copy: copy)
            if isOverview { references }
        }
    }

    /// Every color of the guide as one painted bar; a click copies the hex.
    @ViewBuilder private var colorStrip: some View {
        let hexes = Self.hexCodes(in: markdown)
        if !hexes.isEmpty {
            HStack(spacing: 0) {
                ForEach(hexes, id: \.self) { hex in
                    Button { copy(hex) } label: {
                        Rectangle().fill(Self.color(hex))
                            .overlay {
                                if copied == hex {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Self.ink(on: hex))
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Copy \(hex)")
                    .accessibilityLabel("Copy \(hex)")
                }
            }
            .frame(height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MagpieTheme.fg(0.14), lineWidth: 0.5))
        }
    }

    @ViewBuilder private var references: some View {
        if !visuals.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("References")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.ink)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(visuals.prefix(DesignLanguageExtractor.maxImages)) { item in
                        // The color sets the size, so a wide image can't stretch its cell.
                        Color.clear
                            .frame(height: 64)
                            .overlay(CachedImageView(relativePath: item.relativeFilePath, maxSize: 200, contentMode: .fill,
                                                     placeholderTint: MagpieTheme.fg(0.08)))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(MagpieTheme.fg(0.1), lineWidth: 0.5))
                            .help(item.title)
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    // MARK: Small parts

    @ViewBuilder private var errorLine: some View {
        if let errorText {
            Label(errorText, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(MagpieTheme.adaptive(light: Color(red: 0.72, green: 0.26, blue: 0.1), dark: Color(red: 1, green: 0.6, blue: 0.42)))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .aquaSecondaryInk()
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(AquaSecondary(shape: RoundedRectangle(cornerRadius: 7, style: .continuous)))
        }
        .buttonStyle(.microAnimated)
    }

    private func primaryButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .sheetPrimaryFace(enabled: enabled)
        }
        .buttonStyle(.microAnimated)
        .disabled(!enabled)
    }

    // MARK: Actions

    private func generate() {
        errorText = nil
        withAnimation(MagpieTheme.uiMotion) { isGenerating = true }
        let name = collection.name
        let items = assets
        Task {
            var failure: String?
            do {
                let text = try await DesignLanguageExtractor.generate(collectionName: name, assets: items)
                // Saved on the collection even if the sheet was closed meanwhile.
                collection.designLanguage = text
                collection.designLanguageDate = Date()
                selection = 0
            } catch {
                failure = error.localizedDescription
            }
            withAnimation(MagpieTheme.uiMotion) {
                errorText = failure
                isGenerating = false
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if copied == text { copied = nil }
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

    /// Black or white, whichever reads better on the swatch.
    static func ink(on hex: String) -> Color {
        guard let rgb = ColorIndex.parseHex(hex) else { return .white }
        return 0.299 * rgb.r + 0.587 * rgb.g + 0.114 * rgb.b > 0.6 ? .black.opacity(0.75) : .white
    }
}

/// Up to five of the collection's images, fanned out like prints on a desk.
private struct ReferenceFan: View {
    let items: [AssetItem]

    var body: some View {
        let shown = Array(items.prefix(5))
        let middle = Double(shown.count - 1) / 2
        if shown.isEmpty {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40, weight: .ultraLight))
                .foregroundStyle(MagpieTheme.fg(0.35))
                .frame(height: 120)
        } else {
            ZStack {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                    let step = Double(i) - middle
                    CachedImageView(relativePath: item.relativeFilePath, maxSize: 300, contentMode: .fill,
                                    placeholderTint: MagpieTheme.fg(0.1))
                        .frame(width: 88, height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
                        .elevation(.mid)
                        .rotationEffect(.degrees(step * 6))
                        .offset(x: step * 58, y: abs(step) * abs(step) * 5)
                }
            }
            .frame(height: 136)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Markdown → sections

/// The generated document split at its `##` headings, one page per section.
private enum StyleGuide {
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

        var icon: String {
            let t = title.lowercased()
            let icons: [(String, String)] = [
                ("overview", "text.alignleft"), ("colo", "paintpalette"), ("typo", "textformat"),
                ("layout", "square.grid.2x2"), ("shape", "square.on.circle"), ("component", "switch.2"),
                ("image", "photo"), ("don", "checkmark.circle"), ("token", "curlybraces"),
            ]
            return icons.first { t.contains($0.0) }?.1 ?? "doc.text"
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
}

// MARK: - One page of the guide

/// Lays a section out by what it holds: colors as swatch cards, labelled
/// bullets as spec rows, Do / Don't in two columns, tokens as copyable code.
private struct StyleGuidePage: View {
    let section: StyleGuide.Section
    /// The overview's mood paragraph is set larger.
    let isLead: Bool
    let copied: String?
    let copy: (String) -> Void

    private static let labelWidth: CGFloat = 124

    var body: some View {
        Group {
            if let rules = StyleGuide.rules(in: section) {
                rulesView(rules)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                        view(for: block)
                    }
                }
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func view(for block: StyleGuide.Block) -> some View {
        switch block {
        case .heading(let text):
            Text(inline(text))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MagpieTheme.ink)
                .padding(.top, 6)
        case .bullet(let label?, let text):
            specRow(label, text)
        case .bullet(nil, let text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(MagpieTheme.fg(0.35)).frame(width: 4, height: 4)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                bodyText(text)
            }
        case .paragraph(let text):
            if isLead {
                Text(inline(text))
                    .font(.system(size: 15))
                    .lineSpacing(5)
                    .foregroundStyle(MagpieTheme.ink.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 560, alignment: .leading)
            } else {
                bodyText(text)
            }
        case .table(let rows):
            if rows.contains(where: { !DesignLanguageSheet.hexCodes(in: $0.joined(separator: " ")).isEmpty }) {
                palette(rows)
            } else {
                table(rows)
            }
        case .code(let code):
            codeBlock(code)
        }
    }

    private func bodyText(_ text: String) -> some View {
        Text(inline(text))
            .font(.system(size: 13))
            .lineSpacing(3)
            .foregroundStyle(MagpieTheme.ink.opacity(0.86))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 580, alignment: .leading)
    }

    private func specRow(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(inline(label))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: Self.labelWidth, alignment: .leading)
                bodyText(text)
                Spacer(minLength: 0)
            }
            hairline
        }
    }

    private var hairline: some View {
        Rectangle().fill(MagpieTheme.fg(0.08)).frame(height: 1)
    }

    // MARK: Palette

    private func palette(_ rows: [[String]]) -> some View {
        let entries = rows.map { cells -> (role: String, hexes: [String], usage: String) in
            let hexes = DesignLanguageSheet.hexCodes(in: cells.joined(separator: " "))
            let words = cells.enumerated().filter { i, cell in
                i == 0 || DesignLanguageSheet.hexCodes(in: cell).isEmpty
            }.map(\.element)
            return (words.first ?? "", hexes, words.dropFirst().filter { $0 != "—" && $0 != "-" }.joined(separator: " · "))
        }
        // The header row has no colors and is not a role; other rows without a
        // hex ("not visible in the references") are listed under the cards.
        let colors = entries.filter { !$0.hexes.isEmpty }
        let rest = entries.dropFirst().filter { $0.hexes.isEmpty }

        return VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 16, alignment: .top)], alignment: .leading, spacing: 20) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 0) {
                            ForEach(entry.hexes, id: \.self) { swatch($0, showsHex: entry.hexes.count < 3) }
                        }
                        .frame(height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(MagpieTheme.fg(0.14), lineWidth: 0.5))
                        .padding(.bottom, 4)
                        Text(inline(entry.role))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MagpieTheme.ink)
                        Text(inline(entry.usage))
                            .font(.system(size: 12))
                            .lineSpacing(1.5)
                            .foregroundStyle(MagpieTheme.mutedInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            ForEach(Array(rest.enumerated()), id: \.offset) { _, entry in
                specRow(entry.role, entry.usage)
            }
        }
    }

    private func swatch(_ hex: String, showsHex: Bool) -> some View {
        Button { copy(hex) } label: {
            Rectangle().fill(DesignLanguageSheet.color(hex))
                .overlay(alignment: .bottomLeading) {
                    Group {
                        if copied == hex {
                            showsHex ? Text("Copied") : Text(Image(systemName: "checkmark"))
                        } else if showsHex {
                            Text(hex)
                        }
                    }
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(DesignLanguageSheet.ink(on: hex))
                    .padding(9)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy \(hex)")
        .accessibilityLabel("Copy \(hex)")
    }

    // MARK: Table

    private func table(_ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, cells in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { c, cell in
                        Text(inline(cell))
                            .font(.system(size: i == 0 ? 12 : 13, weight: i > 0 && c == 0 ? .semibold : .regular))
                            .foregroundStyle(i == 0 ? MagpieTheme.mutedInk : MagpieTheme.ink.opacity(c == 0 ? 1 : 0.86))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: c == 0 ? Self.labelWidth : 0,
                                   maxWidth: c == 0 ? Self.labelWidth : .infinity, alignment: .leading)
                    }
                }
                hairline
            }
        }
        .padding(.top, 6)
    }

    // MARK: Do / Don't

    private func rulesView(_ rules: [(yes: String?, no: String?)]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(rules.enumerated()), id: \.offset) { i, rule in
                if i > 0 { hairline }
                HStack(alignment: .top, spacing: 24) {
                    ruleCell(rule.yes, allowed: true)
                    ruleCell(rule.no, allowed: false)
                }
            }
        }
    }

    private func ruleCell(_ text: String?, allowed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            if let text {
                Image(systemName: allowed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(allowed ? Color(red: 0.2, green: 0.62, blue: 0.32) : Color(red: 0.85, green: 0.27, blue: 0.24))
                    .accessibilityLabel(allowed ? "Do" : "Don't")
                bodyText(text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Code

    private func codeBlock(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Paste into your project's stylesheet.")
                    .font(.system(size: 13))
                    .foregroundStyle(MagpieTheme.mutedInk)
                Spacer()
                GhostPillButton(title: copied == code ? "Copied" : "Copy code",
                                icon: copied == code ? "checkmark" : "doc.on.doc") { copy(code) }
            }
            Text(code)
                .font(.system(size: 12, design: .monospaced))
                .lineSpacing(3)
                .foregroundStyle(MagpieTheme.ink.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(MagpieTheme.fg(0.045)))
        }
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}
