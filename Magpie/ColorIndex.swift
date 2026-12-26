//
//  ColorIndex.swift
//  Magpie
//
//  7 base color buckets for palette filtering. Each asset's dominant colors
//  are classified by hue into buckets; the toolbar swatches filter by bucket.
//

import SwiftUI
import AppKit

// MARK: - Base Colors (filter swatches)

enum BaseColor: String, CaseIterable, Identifiable, Codable {
    case red, orange, yellow, green, blue, purple, pink

    var id: String { rawValue }

    /// Swatch color shown in the filter row
    var swatch: Color {
        switch self {
        case .red:    return Color(red: 229/255, green: 72/255, blue: 77/255)
        case .orange: return Color(red: 247/255, green: 107/255, blue: 21/255)
        case .yellow: return Color(red: 245/255, green: 197/255, blue: 24/255)
        case .green:  return Color(red: 48/255, green: 164/255, blue: 108/255)
        case .blue:   return Color(red: 59/255, green: 130/255, blue: 246/255)
        case .purple: return Color(red: 142/255, green: 78/255, blue: 198/255)
        case .pink:   return Color(red: 233/255, green: 61/255, blue: 130/255)
        }
    }

    var label: String { rawValue.capitalized }

    /// Classify a hue (0–360) into a bucket. Caller must pre-filter grays.
    static func bucket(forHue hue: Double) -> BaseColor {
        switch hue {
        case ..<15:    return .red
        case ..<45:    return .orange
        case ..<70:    return .yellow
        case ..<170:   return .green
        case ..<260:   return .blue
        case ..<300:   return .purple
        case ..<345:   return .pink
        default:       return .red
        }
    }
}

// MARK: - Hex Classification

enum ColorIndex {

    /// Parse "#RRGGBB" → (r, g, b) in 0–1, or nil.
    static func parseHex(_ hexString: String) -> (r: Double, g: Double, b: Double)? {
        var hex = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let int = UInt64(hex, radix: 16) else { return nil }
        return (
            Double((int >> 16) & 0xFF) / 255.0,
            Double((int >> 8) & 0xFF) / 255.0,
            Double(int & 0xFF) / 255.0
        )
    }

    /// RGB (0–1) → (hue 0–360, saturation 0–1, brightness 0–1)
    static func rgbToHSB(r: Double, g: Double, b: Double) -> (h: Double, s: Double, v: Double) {
        let maxC = max(r, g, b)
        let minC = min(r, g, b)
        let delta = maxC - minC

        var hue: Double = 0
        if delta > 0.0001 {
            if maxC == r {
                hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == g {
                hue = 60 * ((b - r) / delta + 2)
            } else {
                hue = 60 * ((r - g) / delta + 4)
            }
        }
        if hue < 0 { hue += 360 }

        let saturation = maxC > 0.0001 ? delta / maxC : 0
        return (hue, saturation, maxC)
    }

    /// Classify one hex color into a bucket; nil for grays / too dark / too light.
    static func bucket(forHex hex: String) -> BaseColor? {
        guard let rgb = parseHex(hex) else { return nil }
        let hsb = rgbToHSB(r: rgb.r, g: rgb.g, b: rgb.b)
        // Grays and extremes carry no hue information
        guard hsb.s >= 0.18, hsb.v >= 0.14, hsb.v <= 0.98 || hsb.s > 0.3 else { return nil }
        return BaseColor.bucket(forHue: hsb.h)
    }

    /// All buckets present in an asset's dominant palette. Every colour in
    /// the palette already covers a real share of the image (specks are
    /// dropped at extraction), and greys come first now, so all are counted.
    static func buckets(forHexes hexes: [String]) -> Set<BaseColor> {
        var result = Set<BaseColor>()
        for hex in hexes {
            if let bucket = bucket(forHex: hex) {
                result.insert(bucket)
            }
        }
        return result
    }
}

// MARK: - Background Color Indexer

/// Extracts dominant colors for assets that don't have them yet (backfill +
/// at-import). Serial queue so we never decode many images at once.
@MainActor
final class ColorIndexer {
    static let shared = ColorIndexer()

    private var inFlight = Set<UUID>()

    /// Bumped when `DominantColorExtractor` changes enough that stored
    /// palettes should be redone. 2: Lab merging + minimum share (2-colour
    /// images used to come back with 6–8 colours).
    private static let paletteVersion = 2
    private static let paletteVersionKey = "paletteVersion"
    private var palettesStale: Bool {
        UserDefaults.standard.integer(forKey: Self.paletteVersionKey) < Self.paletteVersion
    }

    /// True if the asset still needs its dominant-color palette extracted.
    private func needsColors(_ asset: AssetItem, redoStale: Bool = false) -> Bool {
        (asset.dominantColorsHex == nil || asset.dominantColorsHex?.isEmpty == true || redoStale)
        && !asset.relativeFilePath.isEmpty
        && (asset.assetType == .image || asset.assetType == .gif || asset.assetType == .video)
    }

    /// Extract and persist dominant colors for one asset (no-op if present or already running).
    func ensureColors(for asset: AssetItem) {
        guard needsColors(asset), !inFlight.contains(asset.id) else { return }
        inFlight.insert(asset.id)
        Task { await extractAndStore(for: asset) }
    }

    /// Backfill colors for a batch of assets missing them.
    /// Extraction runs off the main actor (a few images at a time, through
    /// ImageCache's gate); results are written back in batches, because every
    /// write to an AssetItem refreshes the gallery's @Query — one write per
    /// image would re-render the grid once per image.
    func backfill(assets: [AssetItem]) {
        // Old-algorithm palettes are redone once, in the same background pass.
        let stale = palettesStale
        let pending = assets.filter { needsColors($0, redoStale: stale) && !inFlight.contains($0.id) }
        guard !pending.isEmpty else {
            if stale { UserDefaults.standard.set(Self.paletteVersion, forKey: Self.paletteVersionKey) }
            return
        }
        pending.forEach { inFlight.insert($0.id) }

        Task {
            let batchSize = 24
            var buffer: [(AssetItem, [String])] = []
            var lastFlush = ContinuousClock.now

            // An asset stays in `inFlight` until its palette is actually written,
            // so ensureColors can't start a duplicate extraction in between.
            @MainActor func flush() {
                for (asset, hexes) in buffer {
                    asset.dominantColorsHex = hexes
                    inFlight.remove(asset.id)
                }
                buffer.removeAll(keepingCapacity: true)
                lastFlush = .now
            }

            for asset in pending {
                if let hexes = await extractHexes(path: asset.relativeFilePath), !hexes.isEmpty {
                    buffer.append((asset, hexes))
                } else {
                    inFlight.remove(asset.id)
                }
                if buffer.count >= batchSize || ContinuousClock.now - lastFlush > .seconds(1) {
                    flush()
                }
            }
            flush()
            if stale { UserDefaults.standard.set(Self.paletteVersion, forKey: Self.paletteVersionKey) }
        }
    }

    /// Extracts and stores the palette for one asset.
    /// Caller must have already inserted the asset id into `inFlight`.
    private func extractAndStore(for asset: AssetItem) async {
        let id = asset.id
        defer { inFlight.remove(id) }
        if let hexes = await extractHexes(path: asset.relativeFilePath), !hexes.isEmpty {
            asset.dominantColorsHex = hexes
        }
    }

    /// Decodes a small thumbnail (off-main, cached) and extracts the palette on a
    /// background thread. Touches no model object, so it is safe to run anywhere.
    private func extractHexes(path: String) async -> [String]? {
        guard let thumb = await ImageCache.shared.thumbnail(for: path, maxSize: 200),
              let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await Task.detached(priority: .utility) {
            DominantColorExtractor.extractHexes(from: cg, count: 8)
        }.value
    }
}
