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

    /// Fast, thread-safe palette extraction straight from pixel memory: draws a
    /// 40×40 sample into a raw RGBA buffer and buckets it. Same algorithm as
    /// `extractColors`, without per-pixel NSColor allocation, and callable off
    /// the main actor. Returns "#RRGGBB" strings, most frequent first.
    nonisolated static func extractHexes(from image: CGImage, count: Int = 8) -> [String] {
        let side = 40
        guard let ctx = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = ctx.data else { return [] }
        let px = data.bindMemory(to: UInt8.self, capacity: side * side * 4)

        // Key = quantized (r,g,b) packed into one Int; value = running sums.
        var buckets: [Int: (r: Double, g: Double, b: Double, n: Int)] = [:]
        for i in stride(from: 0, to: side * side * 4, by: 4) {
            let a = Double(px[i + 3]) / 255
            guard a > 0.06 else { continue }
            // Un-premultiply.
            let r = min(1, Double(px[i]) / 255 / a)
            let g = min(1, Double(px[i + 1]) / 255 / a)
            let b = min(1, Double(px[i + 2]) / 255 / a)

            // Skip near-white and near-black (not useful for palette)
            let brightness = (r + g + b) / 3
            if brightness > 0.95 || brightness < 0.05 { continue }

            let key = Int(r * 7) << 8 | Int(g * 7) << 4 | Int(b * 7)
            var entry = buckets[key] ?? (0, 0, 0, 0)
            entry.r += r; entry.g += g; entry.b += b; entry.n += 1
            buckets[key] = entry
        }

        return buckets.values
            .sorted { $0.n > $1.n }
            .prefix(count)
            .map { e in
                let n = Double(e.n)
                return String(format: "#%02X%02X%02X",
                              Int(e.r / n * 255), Int(e.g / n * 255), Int(e.b / n * 255))
            }
    }

    /// Extracts the top dominant colors from an NSImage.
    static func extractColors(from image: NSImage, count: Int = 8) -> [NSColor] {
        let sampleSize = 40

        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: sampleSize,
            pixelsHigh: sampleSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return [] }

        // Draw the image into the small bitmap
        let ctx = NSGraphicsContext(bitmapImageRep: bitmapRep)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx?.imageInterpolation = .high
        image.draw(
            in: NSRect(x: 0, y: 0, width: sampleSize, height: sampleSize),
            from: NSRect(origin: .zero, size: image.size),
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        // Sample all pixels and group by quantized color
        var buckets: [String: (r: CGFloat, g: CGFloat, b: CGFloat, count: Int)] = [:]

        for x in 0..<sampleSize {
            for y in 0..<sampleSize {
                guard let color = bitmapRep.colorAt(x: x, y: y)?
                    .usingColorSpace(.deviceRGB) else { continue }

                let r = color.redComponent
                let g = color.greenComponent
                let b = color.blueComponent

                // Skip near-white and near-black (not useful for palette)
                let brightness = (r + g + b) / 3.0
                if brightness > 0.95 || brightness < 0.05 { continue }

                // Quantize to ~8 levels per channel
                let qr = Int(r * 7)
                let qg = Int(g * 7)
                let qb = Int(b * 7)
                let key = "\(qr),\(qg),\(qb)"

                if let existing = buckets[key] {
                    let n = existing.count + 1
                    buckets[key] = (
                        (existing.r * CGFloat(existing.count) + r) / CGFloat(n),
                        (existing.g * CGFloat(existing.count) + g) / CGFloat(n),
                        (existing.b * CGFloat(existing.count) + b) / CGFloat(n),
                        n
                    )
                } else {
                    buckets[key] = (r, g, b, 1)
                }
            }
        }

        // Sort by frequency, take top N
        let sorted = buckets.values
            .sorted { $0.count > $1.count }
            .prefix(count)

        return sorted.map { NSColor(red: $0.r, green: $0.g, blue: $0.b, alpha: 1.0) }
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
    }

    nonisolated static func displayName(from url: URL) -> String {
        return url.deletingPathExtension().lastPathComponent
    }

    static func fileExists(relativePath: String) -> Bool {
        let fileURL = absolutePath(for: relativePath)
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    // MARK: - Format & Dimensions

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

    /// Legacy convenience — use ImageCache.shared.fullImage instead for cached access.
    static func loadImage(relativePath: String) -> NSImage? {
        return ImageCache.shared.fullImage(for: relativePath)
    }
}

