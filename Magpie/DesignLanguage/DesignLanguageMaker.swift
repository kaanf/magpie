//
//  DesignLanguageMaker.swift
//  Magpie
//
//  "Design language" for a collection: an AI provider looks at the collection's
//  images (plus their titles, prompts, tags and extracted palettes) and writes
//  one markdown document describing the visual style they share.
//
//  The result is stored on the collection (`AssetCollection.designLanguage`) and
//  goes into its exports as `design.md`, so the agent building the project
//  follows the same style.
//

import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

// MARK: - Running

/// Lives with the window, not with the dialog: closing it doesn't stop the work.
@MainActor
@Observable
final class DesignLanguageMaker {
    private(set) var running: Set<UUID> = []
    /// Why the last try didn't work.
    private(set) var errors: [UUID: String] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]

    func start(_ collection: AssetCollection, assets: [AssetItem], provider: AIProvider,
               onEnd: @escaping (_ failed: Bool) -> Void) {
        let id = collection.id
        guard tasks[id] == nil else { return }
        errors[id] = nil
        running.insert(id)
        let name = collection.name
        tasks[id] = Task {
            var failure: String?
            do {
                let text = try await DesignLanguageExtractor.generate(collectionName: name, assets: assets, provider: provider)
                // Stopped, or the collection is gone.
                guard !Task.isCancelled, collection.modelContext != nil else { return finish(id) }
                collection.designLanguage = text
                collection.designLanguageDate = Date()
                try? collection.modelContext?.save()
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
            errors[id] = failure
            finish(id)
            onEnd(failure != nil)
        }
    }

    func stop(_ collection: AssetCollection) {
        tasks[collection.id]?.cancel()
        finish(collection.id)
    }

    private func finish(_ id: UUID) {
        tasks[id] = nil
        running.remove(id)
    }
}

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
    static func generate(collectionName: String, assets: [AssetItem], provider: AIProvider) async throws -> String {
        #if DEBUG
        if DebugSeed.fakesAI {
            try await Task.sleep(for: .seconds(6))
            return DebugSeed.fakeDesignLanguage(collectionName)
        }
        #endif
        guard let cfg = AIClient.resolve(provider) else { throw AIError.notConnected }
        let visual = visualAssets(assets)
        guard !visual.isEmpty else {
            throw AIError.http("This collection has no images to look at yet.")
        }
        let picked = picked(from: visual)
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
            cfg: cfg,
            instruction: prompt,
            images: images.map { ($0, "image/jpeg") },
            maxTokens: 6000,
            timeout: 240
        )
        return clean(text)
    }

    /// The ones that are looked at.
    static func picked(from visual: [AssetItem]) -> [AssetItem] { sample(visual, count: maxImages) }

    /// Most common extracted colors across the collection.
    static func commonColors(in assets: [AssetItem], limit: Int) -> [String] {
        var counts: [String: Int] = [:]
        for asset in assets { for hex in asset.dominantColorsHex ?? [] { counts[hex.uppercased(), default: 0] += 1 } }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).map(\.key)
    }

    /// The same without near twins, for showing.
    static func distinctColors(in assets: [AssetItem], limit: Int) -> [String] {
        var shown: [(hex: String, r: Double, g: Double, b: Double)] = []
        for hex in commonColors(in: assets, limit: 200) {
            guard shown.count < limit, let rgb = ColorIndex.parseHex(hex) else { continue }
            let (r, g, b) = (Double(rgb.r), Double(rgb.g), Double(rgb.b))
            if shown.allSatisfy({ abs($0.r - r) + abs($0.g - g) + abs($0.b - b) > 0.4 }) { shown.append((hex, r, g, b)) }
        }
        return shown.map(\.hex)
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

        let common = commonColors(in: all, limit: 14).joined(separator: " ")

        return """
        You are a senior product designer. The attached images are visual references a \
        user collected in a collection called "\(collectionName)". Study them together and \
        write the shared DESIGN LANGUAGE they imply, so a developer or AI agent can build a \
        new product that clearly belongs to the same visual family.

        What Offprint already knows about the images (machine-extracted, may be imperfect):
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
