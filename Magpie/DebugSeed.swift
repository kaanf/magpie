//
//  DebugSeed.swift
//  Magpie
//
//  Test-only hooks for measuring the grid on a large library without touching
//  the real one (see VIRTUAL_MASONRY_SPEC.md). Compiled only into DEBUG and
//  SCROLLBENCH builds.
//
//  MAGPIE_STORE_DIR=<dir>       use <dir>/Magpie.store instead of the real store
//  MAGPIE_SEED_ASSETS=<n>       if that store has no assets, add n of them
//
//  Seeded image assets only *reference* files already in MagpieAssets (they
//  are never copied, moved or deleted). Run it from a copy of the app with
//  its own bundle id, so UserDefaults (active library, columns…) stay separate.
//

#if DEBUG || SCROLLBENCH
import Foundation
import SwiftData
import ImageIO
import CoreImage

enum DebugSeed {
    /// Alternate store directory, or nil for the real one.
    static var storeDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["MAGPIE_STORE_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// MAGPIE_FAKE_AI=1 in a test store: AI answers after a few seconds without
    /// any provider or network, so the inspector's states can be looked at.
    static let fakesAI = storeDirectory != nil && ProcessInfo.processInfo.environment["MAGPIE_FAKE_AI"] == "1"

    static func fakeDesignLanguage(_ name: String) -> String {
        """
        # \(name) — Design Language
        Calm, bright and precise. Large quiet surfaces carry one saturated accent, and photographs do the talking.

        ## Colour palette
        | Role | Hex | Usage |
        |---|---|---|
        | Background | #F6F4EF | Page background |
        | Surface | #FFFFFF | Cards and sheets |
        | Text | #16181D | Headings and body |
        | Muted text | #6B7078 | Captions |
        | Primary accent | #E4572E | Buttons, links |
        | Border | #DDD8CE | Hairlines |

        ## Typography
        - **Feel:** Geometric sans with a serif display for contrast.
        - **Scale:** 48/32/24/18/16/14 px, line height 1.1 to 1.5.

        ## Layout & spacing
        - **Grid:** Twelve columns, 24 px gutters.

        ## Shape & depth
        - **Corners:** 4 px on inputs, 12 px on cards.

        ## Components & patterns
        - **Buttons:** Solid accent, 12 px radius.

        ## Do / Don't
        - **Do** leave room around pictures. **Don't** fill every gap.
        - **Do** use one accent. **Don't** mix gradients.

        ## Design tokens
        ```css
        :root {
          --color-bg: #F6F4EF;
          --font-heading: "New York", serif;
          --font-body: "Helvetica Neue", sans-serif;
          --space-1: 8px;
          --space-2: 16px;
          --space-3: 24px;
          --space-4: 48px;
          --radius-sm: 4px;
          --radius-md: 12px;
          --radius-lg: 24px;
        }
        ```
        """
    }

    static func fakeVariation(of image: Data) async throws -> Data {
        try await Task.sleep(for: .seconds(Double.random(in: 4...8)))
        guard let source = CIImage(data: image),
              let result = CIContext().pngRepresentation(
                of: source.applyingFilter("CIHueAdjust", parameters: ["inputAngle": Double.random(in: 1...5)]),
                format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) else { throw AIError.badResponse }
        return result
    }

    @MainActor
    static func seedIfRequested(context: ModelContext) {
        guard storeDirectory != nil,
              let raw = ProcessInfo.processInfo.environment["MAGPIE_SEED_ASSETS"],
              let count = Int(raw), count > 0 else { return }
        let existing = (try? context.fetchCount(FetchDescriptor<AssetItem>())) ?? 0
        guard existing == 0 else { return }

        let images = existingImages()
        guard !images.isEmpty else { print("SEED no images in MagpieAssets"); return }

        for i in 0..<count {
            let item: AssetItem
            // Every 12th card is a text card, so their measured heights get exercised too.
            if i % 12 == 11 {
                item = textAsset(i)
            } else {
                let image = images[i % images.count]
                item = AssetItem(
                    title: "Seed \(i)",
                    relativeFilePath: image.path,
                    imageWidth: image.width,
                    imageHeight: image.height,
                    typeRaw: image.path.lowercased().hasSuffix(".gif") ? "gif" : "image",
                    collectionNames: i % 4 == 0 ? [] : [["Dark & neon", "Portfolio refs", "Typography"][i % 3]]
                )
            }
            // Spread dates so "Most recent" keeps the seeded order.
            item.dateAdded = Date().addingTimeInterval(-Double(i))
            context.insert(item)
        }
        try? context.save()
        print("SEED added \(count) assets from \(images.count) images")
    }

    private struct SeedImage { let path: String; let width: Double; let height: Double }

    /// Image files in MagpieAssets with their pixel size (header read only).
    private static func existingImages() -> [SeedImage] {
        let root = FileManagerHelper.assetsDirectory
        let exts: Set<String> = ["jpg", "jpeg", "png", "webp", "heic", "gif", "tiff"]
        guard let enumerator = FileManager.default.enumerator(atPath: root.path) else { return [] }
        var result: [SeedImage] = []
        // Paths inside the folder: cutting them from full ones went wrong behind a symlink (/tmp is /private/tmp).
        for case let path as String in enumerator where exts.contains((path as NSString).pathExtension.lowercased()) {
            guard let source = CGImageSourceCreateWithURL(root.appendingPathComponent(path) as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Double,
                  let h = props[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0 else { continue }
            result.append(SeedImage(path: path, width: w, height: h))
        }
        return result.sorted { $0.path < $1.path }
    }

    /// Skill / MCP / snippet cards with short and long contents.
    private static func textAsset(_ i: Int) -> AssetItem {
        let long = i % 24 == 11
        switch (i / 12) % 3 {
        case 0:
            return AssetItem(
                title: long ? "Frontend design review with accessibility and motion checks" : "Seed skill \(i)",
                relativeFilePath: "",
                notes: long
                    ? "Reviews a UI for hierarchy, spacing, contrast and motion, then lists concrete fixes ordered by impact, with code for each one."
                    : "Short skill description.",
                typeRaw: "skill",
                codeContent: "# Skill \(i)\n\nBody."
            )
        case 1:
            return AssetItem(
                title: "Seed MCP \(i)",
                relativeFilePath: "",
                typeRaw: "mcpServer",
                codeLanguage: long
                    ? "npx -y @modelcontextprotocol/server-filesystem /Users/someone/Projects/very/long/path/to/a/folder --read-only"
                    : "npx -y mcp-server-\(i)",
                codeContent: "{}"
            )
        default:
            let lines = long ? 8 : 3
            let code = (0..<lines).map { "let value\($0) = compute(\($0)) // line \($0)" }.joined(separator: "\n")
            return AssetItem(
                title: "Seed snippet \(i)",
                relativeFilePath: "",
                typeRaw: "codeSnippet",
                codeLanguage: "swift",
                codeContent: code
            )
        }
    }
}
#endif
