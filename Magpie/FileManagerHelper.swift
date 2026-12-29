//
//  FileManagerHelper.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import Foundation
import AppKit
import UniformTypeIdentifiers
import AVFoundation
import ImageIO

// MARK: - Color Extraction

struct DominantColorExtractor {

    /// Palette extraction straight from pixel memory, callable off the main
    /// actor. Returns "#RRGGBB" strings, most frequent first.
    ///
    /// 1. Sample 64×64 with nearest-neighbour scaling: every sample is a real
    ///    pixel, so edges between two flat colours don't invent in-between
    ///    shades (with smooth scaling a 2-colour logo came back with 6–8).
    /// 2. Count fine buckets (16 levels per channel).
    /// 3. Merge buckets that look alike (distance in Lab, biggest first), so a
    ///    gradient or a JPEG-noisy area becomes one colour.
    /// 4. Keep colours covering a meaningful share of the image (2.5 %), or
    ///    vivid ones that are at least visible (0.4 %).
    /// Black and white count like any other colour: in a black-and-white
    /// image they are the palette. (The colour filter ignores greys anyway.)
    nonisolated static func extractHexes(from image: CGImage, count: Int = 8) -> [String] {
        let side = 64
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return [] }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = ctx.data else { return [] }
        let px = data.bindMemory(to: UInt8.self, capacity: side * side * 4)

        struct Bucket { var r = 0.0, g = 0.0, b = 0.0, n = 0 }
        var buckets: [Int: Bucket] = [:]
        var total = 0
        for i in stride(from: 0, to: side * side * 4, by: 4) {
            let a = Double(px[i + 3]) / 255
            guard a > 0.5 else { continue }   // mostly transparent: not part of the image
            let r = min(1, Double(px[i]) / 255 / a)
            let g = min(1, Double(px[i + 1]) / 255 / a)
            let b = min(1, Double(px[i + 2]) / 255 / a)
            let key = Int(r * 15.99) << 8 | Int(g * 15.99) << 4 | Int(b * 15.99)
            var e = buckets[key, default: Bucket()]
            e.r += r; e.g += g; e.b += b; e.n += 1
            buckets[key] = e
            total += 1
        }
        guard total > 0 else { return [] }

        // Greedy merge, most frequent first: a bucket joins the first cluster
        // it is perceptually close to, otherwise it starts its own.
        struct Cluster { var sum: Bucket; var lab: (Double, Double, Double) }
        var clusters: [Cluster] = []
        let mergeDistance = 14.0   // ΔE (CIE76); ~2.3 is "just noticeable"
        for e in buckets.values.sorted(by: { $0.n > $1.n }) {
            let n = Double(e.n)
            let lab = Self.lab(e.r / n, e.g / n, e.b / n)
            if let i = clusters.firstIndex(where: { Self.distance($0.lab, lab) < mergeDistance }) {
                clusters[i].sum.r += e.r; clusters[i].sum.g += e.g; clusters[i].sum.b += e.b
                clusters[i].sum.n += e.n
            } else {
                clusters.append(Cluster(sum: e, lab: lab))
            }
        }

        // Drop specks: anti-aliasing, noise, tiny details. A vivid colour
        // stays even when small: a UI shot is mostly white, and its blue
        // button is the colour that matters.
        let kept = clusters
            .sorted { $0.sum.n > $1.sum.n }
            .enumerated()
            .filter { item in
                let share = Double(item.element.sum.n) / Double(total)
                let chroma = (item.element.lab.1 * item.element.lab.1 + item.element.lab.2 * item.element.lab.2).squareRoot()
                return item.offset == 0 || share >= 0.025 || (chroma > 30 && share >= 0.004)
            }
            .prefix(count)

        return kept.map { item in
            let c = item.element.sum, n = Double(c.n)
            return String(format: "#%02X%02X%02X",
                          Int((c.r / n * 255).rounded()), Int((c.g / n * 255).rounded()), Int((c.b / n * 255).rounded()))
        }
    }

    /// sRGB (0–1) → CIE Lab (D65).
    nonisolated private static func lab(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (lr, lg, lb) = (linear(r), linear(g), linear(b))
        let x = (0.4124 * lr + 0.3576 * lg + 0.1805 * lb) / 0.95047
        let y = (0.2126 * lr + 0.7152 * lg + 0.0722 * lb)
        let z = (0.0193 * lr + 0.1192 * lg + 0.9505 * lb) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116.0 }
        let (fx, fy, fz) = (f(x), f(y), f(z))
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    nonisolated private static func distance(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let d0 = a.0 - b.0, d1 = a.1 - b.1, d2 = a.2 - b.2
        return (d0 * d0 + d1 * d1 + d2 * d2).squareRoot()
    }
}

// MARK: - File Manager Helper

struct FileManagerHelper {

    // MARK: - Assets Directory

    nonisolated static var assetsDirectory: URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!

        let assetsDir = appSupport
            .appendingPathComponent("MagpieAssets", isDirectory: true)

        if !FileManager.default.fileExists(atPath: assetsDir.path) {
            try? FileManager.default.createDirectory(
                at: assetsDir,
                withIntermediateDirectories: true
            )
        }

        return assetsDir
    }

    // MARK: - File Operations

    /// Copies a file into the assets folder under a unique name. Blocking —
    /// call `copyFileToSandboxAsync` from UI code so large videos don't freeze it.
    nonisolated static func copyFileToSandbox(from sourceURL: URL) -> String? {
        let accessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let fileExtension = sourceURL.pathExtension
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let directory = assetsDirectory

        // Try the original name, then name_1, name_2… Claiming the name via the
        // copy itself (not a separate exists-check) keeps concurrent imports of
        // same-named files from racing for one slot.
        for counter in 0..<10_000 {
            let name: String
            if counter == 0 {
                name = sourceURL.lastPathComponent
            } else if fileExtension.isEmpty {
                name = "\(baseName)_\(counter)"
            } else {
                name = "\(baseName)_\(counter).\(fileExtension)"
            }
            do {
                try FileManager.default.copyItem(at: sourceURL, to: directory.appendingPathComponent(name))
                return name
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                print("Failed to copy file: \(error.localizedDescription)")
                return nil
            }
        }
        return nil
    }

    /// Writes raw image data (e.g. a pasted bitmap or a screenshot) into the
    /// sandbox under a unique file name and returns the relative path. Blocking —
    /// prefer `saveImageDataAsync` from UI code.
    nonisolated static func saveImageData(_ data: Data, baseName: String, ext: String) -> String? {
        let safeBase = baseName.isEmpty ? "Image" : baseName
        let directory = assetsDirectory

        for counter in 0..<10_000 {
            let name = counter == 0 ? "\(safeBase).\(ext)" : "\(safeBase) \(counter).\(ext)"
            do {
                // .withoutOverwriting fails atomically if the name is taken.
                try data.write(to: directory.appendingPathComponent(name), options: .withoutOverwriting)
                return name
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                print("Failed to save image data: \(error.localizedDescription)")
                return nil
            }
        }
        return nil
    }

    /// `copyFileToSandbox` on a background thread.
    @concurrent
    nonisolated static func copyFileToSandboxAsync(from sourceURL: URL) async -> String? {
        copyFileToSandbox(from: sourceURL)
    }

    /// `saveImageData` on a background thread.
    @concurrent
    nonisolated static func saveImageDataAsync(_ data: Data, baseName: String, ext: String) async -> String? {
        saveImageData(data, baseName: baseName, ext: ext)
    }

    /// Copies `source` to a place the user chose, over a file already there. That file is only
    /// replaced once the copy is complete: if copying fails, it is still whole.
    nonisolated static func copyReplacing(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: destination.path) else {
            return try fm.copyItem(at: source, to: destination)
        }
        // On the same disk as the destination, so the swap is a rename.
        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? fm.removeItem(at: folder) }
        let copy = folder.appendingPathComponent(destination.lastPathComponent)
        try fm.copyItem(at: source, to: copy)
        _ = try fm.replaceItemAt(destination, withItemAt: copy, options: .usingNewMetadataOnly)
    }

    /// `copyReplacing` on a background thread.
    @concurrent
    nonisolated static func copyReplacingAsync(_ source: URL, to destination: URL) async throws {
        try copyReplacing(source, to: destination)
    }

    /// Reads a text file on a background thread (code snippets can be large).
    @concurrent
    nonisolated static func readTextAsync(at url: URL) async -> String? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    nonisolated static func absolutePath(for relativePath: String) -> URL {
        return assetsDirectory.appendingPathComponent(relativePath)
    }

    nonisolated static func deleteFile(relativePath: String) {
        let fileURL = absolutePath(for: relativePath)
        try? FileManager.default.removeItem(at: fileURL)
        // A cutout's mask lies next to it.
        try? FileManager.default.removeItem(at: CutoutEngine.maskURL(for: relativePath))
    }

    nonisolated static func displayName(from url: URL) -> String {
        return url.deletingPathExtension().lastPathComponent
    }

    // MARK: - Format & Dimensions

    /// The app can show this file: `detectAssetType` calls anything unknown an image.
    @concurrent
    nonisolated static func isSupported(_ url: URL) async -> Bool {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue else { return false }
        guard detectAssetType(for: url) == "image" else { return true }
        // ImageIO can't read SVG, `ImageCache` can.
        if url.pathExtension.lowercased() == "svg" { return true }
        return CGImageSourceCreateWithURL(url as CFURL, nil).map { CGImageSourceGetCount($0) > 0 } ?? false
    }

    nonisolated static func detectAssetType(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ["mp4", "mov", "m4v", "avi"].contains(ext) {
            return "video"
        } else if ext == "gif" {
            return "gif"
        } else if ["swift", "js", "ts", "json", "txt", "py", "html", "css", "cpp", "c", "h", "rs", "go", "xml", "yaml", "yml", "sh", "md"].contains(ext) {
            return "codeSnippet"
        } else {
            return "image"
        }
    }

    @concurrent
    nonisolated static func imageDimensions(from url: URL) async -> (width: Double, height: Double)? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let ext = url.pathExtension.lowercased()
        let isVideo = ["mp4", "mov", "m4v", "avi"].contains(ext)
        
        if isVideo {
            let asset = AVURLAsset(url: url)
            if let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first {
                if let size = try? await track.load(.naturalSize),
                   let transform = try? await track.load(.preferredTransform) {
                    let finalSize = size.applying(transform)
                    return (Double(abs(finalSize.width)), Double(abs(finalSize.height)))
                }
            }
            return (640, 360) // Fallback video size
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double,
              let h = props[kCGImagePropertyPixelHeight] as? Double,
              w > 0, h > 0 else {
            return nil
        }
        return (w, h)
    }

    @concurrent
    nonisolated static func imageDimensions(relativePath: String) async -> (width: Double, height: Double)? {
        let url = absolutePath(for: relativePath)
        let ext = url.pathExtension.lowercased()
        let isVideo = ["mp4", "mov", "m4v", "avi"].contains(ext)
        
        if isVideo {
            let asset = AVURLAsset(url: url)
            if let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first {
                if let size = try? await track.load(.naturalSize),
                   let transform = try? await track.load(.preferredTransform) {
                    let finalSize = size.applying(transform)
                    return (Double(abs(finalSize.width)), Double(abs(finalSize.height)))
                }
            }
            return (640, 360) // Fallback
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double,
              let h = props[kCGImagePropertyPixelHeight] as? Double,
              w > 0, h > 0 else {
            return nil
        }
        return (w, h)
    }
}

