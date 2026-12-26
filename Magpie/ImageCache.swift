//
//  ImageCache.swift
//  Magpie
//
//  Two-level image cache: a memory layer (decoded, display-ready bitmaps in
//  NSCache) over a disk layer (small JPEG/PNG thumbnails in ~/Library/Caches).
//
//  Why this shape:
//  • Thumbnails survive relaunches, so the grid never re-decodes every original
//    (or re-runs AVAssetImageGenerator for every video) on launch.
//  • Every decode happens OFF the main actor and is forced up front
//    (`kCGImageSourceShouldCacheImmediately`), so nothing decodes lazily during
//    the first draw on the main thread.
//  • Concurrent requests for the same image share one task, and a counting gate
//    caps how many decodes run at once, so a big grid appearing doesn't start
//    hundreds of decodes simultaneously.
//  • Thumbnail sizes are quantized to a few buckets and capped, so the memory
//    budget holds many tiles instead of a handful of 3000 px bitmaps.
//

import AppKit
import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

final class ImageCache {
    static let shared = ImageCache()

    /// Thumbnail sizes (longest edge, pixels). Requests are rounded UP to the
    /// next bucket and capped at the last one.
    nonisolated static let thumbnailBuckets: [Int] = [200, 300, 500, 800, 1200, 1600]

    /// Full images bigger than this are downsampled on decode. Keeps a single
    /// 12k×9k photo from costing ~430 MB of RAM in the viewer.
    nonisolated static let fullImageMaxPixels = 8192

    private let thumbnailCache = NSCache<NSString, NSImage>()
    private let fullImageCache = NSCache<NSString, NSImage>()

    /// Requests currently being produced, keyed like the memory cache. A second
    /// caller for the same key awaits the existing task instead of decoding again.
    private var inFlight: [NSString: Task<NSImage?, Never>] = [:]

    /// Caps simultaneous disk reads / decodes / video frame grabs.
    private let gate = AsyncGate(
        limit: max(2, min(6, ProcessInfo.processInfo.activeProcessorCount / 2))
    )

    private init() {
        // Budget follows the machine: smaller on 8 GB Macs so Magpie doesn't
        // crowd out whatever the user is actually working in.
        let smallMachine = ProcessInfo.processInfo.physicalMemory <= 8 * 1024 * 1024 * 1024
        thumbnailCache.totalCostLimit = (smallMachine ? 96 : 192) * 1024 * 1024
        // The viewer only needs the open image and its two neighbours.
        fullImageCache.countLimit = 3
        fullImageCache.totalCostLimit = (smallMachine ? 128 : 256) * 1024 * 1024

        // Give memory back when macOS asks for it, or when Magpie is hidden.
        // Each decoded image also has a twin in CoreAnimation for display, which
        // only goes away once the cache lets go of the image.
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            self?.thumbnailCache.removeAllObjects()
            self?.fullImageCache.removeAllObjects()
        }
        pressure.resume()
        memoryPressureSource = pressure

        NotificationCenter.default.addObserver(
            forName: NSApplication.didHideNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.fullImageCache.removeAllObjects()
        }
    }

    private var memoryPressureSource: DispatchSourceMemoryPressure?

    /// Drops the decoded full-size images (memory only; thumbnails stay).
    /// Called when the viewer closes, so an idle window doesn't hold several
    /// full-resolution bitmaps it no longer shows.
    func releaseFullImages() {
        fullImageCache.removeAllObjects()
    }

    // MARK: - Keys

    nonisolated static func bucket(for maxSize: CGFloat) -> Int {
        thumbnailBuckets.first { CGFloat($0) >= maxSize } ?? thumbnailBuckets.last!
    }

    private func thumbnailKey(_ relativePath: String, bucket: Int) -> NSString {
        "\(relativePath)_\(bucket)" as NSString
    }

    // MARK: - Thumbnails

    /// Returns a thumbnail whose longest edge is at least `maxSize` pixels
    /// (rounded up to a bucket, capped at 1600). Images and videos.
    func thumbnail(for relativePath: String, maxSize: CGFloat = 400) async -> NSImage? {
        guard !relativePath.isEmpty else { return nil }
        let bucket = Self.bucket(for: maxSize)
        let key = thumbnailKey(relativePath, bucket: bucket)

        if let hit = thumbnailCache.object(forKey: key) { return hit }
        if let running = inFlight[key] { return await running.value }

        let gate = self.gate
        let task = Task.detached(priority: .utility) { () -> NSImage? in
            await gate.enter()
            let image = await ThumbnailPipeline.thumbnail(relativePath: relativePath, maxPixels: bucket)
            await gate.leave()
            return image
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil

        if let image {
            thumbnailCache.setObject(image, forKey: key, cost: Self.estimateCost(for: image))
        }
        return image
    }

    func cachedThumbnail(for relativePath: String, maxSize: CGFloat = 400) -> NSImage? {
        thumbnailCache.object(forKey: thumbnailKey(relativePath, bucket: Self.bucket(for: maxSize)))
    }

    // MARK: - Full images

    /// Full-resolution image, decoded off the main actor and cached.
    func fullImageAsync(for relativePath: String) async -> NSImage? {
        guard !relativePath.isEmpty else { return nil }
        let key = relativePath as NSString
        let flightKey = "full|\(relativePath)" as NSString

        if let hit = fullImageCache.object(forKey: key) { return hit }
        if let running = inFlight[flightKey] { return await running.value }

        let task = Task.detached(priority: .userInitiated) { () -> NSImage? in
            ThumbnailPipeline.decodeFullImage(at: FileManagerHelper.absolutePath(for: relativePath))
        }
        inFlight[flightKey] = task
        let image = await task.value
        inFlight[flightKey] = nil

        if let image {
            fullImageCache.setObject(image, forKey: key, cost: Self.estimateCost(for: image))
        }
        return image
    }

    /// Synchronous variant (blocks the caller). Only for code paths that cannot
    /// await, such as ImageRenderer-based export.
    func fullImage(for relativePath: String) -> NSImage? {
        let key = relativePath as NSString
        if let hit = fullImageCache.object(forKey: key) { return hit }
        guard let image = ThumbnailPipeline.decodeFullImage(at: FileManagerHelper.absolutePath(for: relativePath)) else {
            return nil
        }
        fullImageCache.setObject(image, forKey: key, cost: Self.estimateCost(for: image))
        return image
    }

    func cachedFullImage(for relativePath: String) -> NSImage? {
        fullImageCache.object(forKey: relativePath as NSString)
    }

    /// Largest image available in memory right now, or nil.
    func anyCachedImage(for relativePath: String) -> NSImage? {
        if let full = cachedFullImage(for: relativePath) { return full }
        for bucket in Self.thumbnailBuckets.reversed() {
            if let hit = thumbnailCache.object(forKey: thumbnailKey(relativePath, bucket: bucket)) {
                return hit
            }
        }
        return nil
    }

    // MARK: - Invalidation

    /// Drops everything: memory and the on-disk thumbnail cache. Returns once
    /// the files are gone, so callers can re-measure storage afterwards.
    func clearAll() async {
        thumbnailCache.removeAllObjects()
        fullImageCache.removeAllObjects()
        await Task.detached(priority: .utility) { ThumbnailPipeline.removeAllFromDisk() }.value
    }

    /// Forgets one asset's images (memory + disk), e.g. after delete or replace.
    func removeCachedImages(for relativePath: String) {
        fullImageCache.removeObject(forKey: relativePath as NSString)
        for bucket in Self.thumbnailBuckets {
            thumbnailCache.removeObject(forKey: thumbnailKey(relativePath, bucket: bucket))
        }
        Task.detached(priority: .utility) { ThumbnailPipeline.removeFromDisk(relativePath: relativePath) }
    }

    // MARK: - Cost

    /// Bytes of the backing bitmap. Uses the CGImage's real pixel size: an
    /// NSImage wrapping a CGImage reports `pixelsWide` scaled by the screen's
    /// backing factor (2× on Retina), which would overstate cost 4× and make the
    /// cache hold a quarter of what its budget allows.
    nonisolated private static func estimateCost(for image: NSImage) -> Int {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cg.width * cg.height * 4
        }
        return Int(image.size.width * image.size.height * 4)
    }
}

// MARK: - Pipeline (runs off the main actor)

/// Disk cache + decoding. Everything here is nonisolated and is only ever called
/// from detached tasks, so none of it touches the main thread.
nonisolated enum ThumbnailPipeline {

    static var directory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let bundle = Bundle.main.bundleIdentifier ?? "magpie"
        return caches.appendingPathComponent(bundle, isDirectory: true)
            .appendingPathComponent("Thumbnails-v2", isDirectory: true)
    }

    /// The pre-v2 cache kept a near-copy of every original at every size. It is
    /// deleted once, the first time any thumbnail is requested.
    private static let legacyCleanup: Void = {
        let legacy = directory.deletingLastPathComponent()
            .appendingPathComponent("Thumbnails", isDirectory: true)
        try? FileManager.default.removeItem(at: legacy)
    }()

    /// A thumbnail is only written to disk when the original is clearly bigger
    /// than it. Otherwise the original is nearly the same size, so decoding it
    /// again is cheap and a stored copy would just double the disk use.
    private static let minShrinkFactor = 1.5

    private static func longestEdge(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(w, h)
    }

    /// One folder per asset path, so an asset's thumbnails can be removed even
    /// after its original file is gone.
    private static func folder(for relativePath: String) -> URL {
        let digest = SHA256.hash(data: Data(relativePath.utf8))
        let name = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name, isDirectory: true)
    }

    /// File name encodes the bucket and the original's modification time, so a
    /// replaced original never serves a stale thumbnail.
    private static func cacheFile(for relativePath: String, bucket: Int, stamp: Int) -> URL {
        folder(for: relativePath).appendingPathComponent("\(bucket)_\(stamp)")
    }

    private static func modificationStamp(of url: URL) -> Int? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attrs[.modificationDate] as? Date else { return nil }
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        return Int(date.timeIntervalSince1970) ^ size
    }

    static func thumbnail(relativePath: String, maxPixels: Int) async -> NSImage? {
        _ = legacyCleanup
        let source = FileManagerHelper.absolutePath(for: relativePath)
        guard let stamp = modificationStamp(of: source) else { return nil }
        let cached = cacheFile(for: relativePath, bucket: maxPixels, stamp: stamp)

        // 1. Disk hit: decode the small cached file, fully, right here.
        if let image = decodeDownsampled(url: cached, maxPixels: maxPixels) {
            return wrap(image)
        }

        // 2. Miss: build it from the original.
        let generated: CGImage?
        if isVideo(source) {
            generated = await videoFrame(url: source, maxPixels: maxPixels)
        } else {
            generated = decodeDownsampled(url: source, maxPixels: maxPixels)
                ?? rasterizeWithAppKit(url: source, maxPixels: maxPixels)
        }
        guard let generated else { return nil }

        // Videos always store their frame (grabbing it is slow). Images only
        // when the original is much bigger than the thumbnail.
        let worthStoring = isVideo(source)
            || (longestEdge(of: source).map { Double($0) > Double(maxPixels) * minShrinkFactor } ?? true)
        if worthStoring {
            store(generated, at: cached, bucket: maxPixels)
        }
        return wrap(generated)
    }

    /// Full-resolution decode (downsampled only past `fullImageMaxPixels`).
    /// Falls back to AppKit for formats ImageIO can't read (PDF, etc.).
    static func decodeFullImage(at url: URL) -> NSImage? {
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
            let longest = max(w, h)
            if longest > 0 {
                let target = min(longest, ImageCache.fullImageMaxPixels)
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: target,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    return wrap(cg, maxConvert: 4096)
                }
            }
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        // Force AppKit to decode now (off-main) rather than at first draw.
        _ = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        return image
    }

    static func removeFromDisk(relativePath: String) {
        try? FileManager.default.removeItem(at: folder(for: relativePath))
    }

    static func removeAllFromDisk() {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Decoding

    private static func decodeDownsampled(url: URL, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// For files ImageIO declines (PDF, some vector formats): let AppKit render
    /// them into a bitmap of the requested size.
    private static func rasterizeWithAppKit(url: URL, maxPixels: Int) -> CGImage? {
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        let scale = CGFloat(maxPixels) / max(image.size.width, image.size.height)
        let width = max(1, Int(image.size.width * scale))
        let height = max(1, Int(image.size.height * scale))
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let nsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private static func isVideo(_ url: URL) -> Bool {
        ["mp4", "mov", "m4v", "avi"].contains(url.pathExtension.lowercased())
    }

    private static func videoFrame(url: URL, maxPixels: Int) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
        if let (image, _) = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 60)) {
            return image
        }
        return try? await generator.image(at: .zero).image
    }

    private static func wrap(_ cg: CGImage, maxConvert: Int = 2048) -> NSImage {
        let ready = displayReady(cg, maxConvert: maxConvert) ?? cg
        return NSImage(cgImage: ready, size: NSSize(width: ready.width, height: ready.height))
    }

    /// The color space of the window the grid is in (`CardCanvasView` sets
    /// it). Thumbnails are converted into it here, off the main thread;
    /// otherwise Core Animation color-matches each one on the main thread
    /// the first time it is shown. Written once from the main thread.
    nonisolated(unsafe) static var displayColorSpace: CGColorSpace?

    /// Redraws a decoded image as 8-bit BGRA, premultiplied — the layout
    /// Core Animation draws as is. ImageIO hands back the file's own layout
    /// (RGBX, 16-bit, grayscale, a P3 or camera color space…), which Core
    /// Animation then converted on the main thread when the image was first
    /// shown (`prepare_contents`, color matching included): ~17 ms in one
    /// frame when a zoom brought a screenful of new cards in. Done here, off
    /// the main thread, once per decode, into the display's color space.
    private static func displayReady(_ cg: CGImage, maxConvert: Int = 2048) -> CGImage? {
        let info = cg.bitmapInfo
        let alpha = cg.alphaInfo
        let space: CGColorSpace
        if let display = displayColorSpace {
            space = display
        } else if let own = cg.colorSpace, own.model == .rgb, own.supportsOutput {
            space = own
        } else {
            space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }
        let isReady = cg.bitsPerComponent == 8 && cg.bitsPerPixel == 32
            && info.contains(.byteOrder32Little)
            && (alpha == .premultipliedFirst || alpha == .noneSkipFirst)
            && cg.colorSpace == space
        // Thumbnails, and viewer images up to 4096 px (the viewer otherwise
        // paid the conversion on the main thread when the image first
        // appeared). Bigger ones would briefly need two huge copies in memory.
        if isReady || max(cg.width, cg.height) > maxConvert { return nil }
        let opaque = alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue
            | (opaque ? CGImageAlphaInfo.noneSkipFirst.rawValue : CGImageAlphaInfo.premultipliedFirst.rawValue)
        guard let ctx = CGContext(
            data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: bitmapInfo
        ) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return ctx.makeImage()
    }

    // MARK: Disk writes

    /// JPEG unless the pixels actually use transparency: a photo thumbnail as PNG
    /// costs several times more disk and decode time for nothing. The file name
    /// has no extension — ImageIO sniffs the bytes.
    private static func store(_ image: CGImage, at url: URL, bucket: Int) {
        let transparent = usesAlpha(image)
        let type = transparent ? UTType.png : UTType.jpeg
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, type.identifier as CFString, 1, nil
        ) else { return }
        let options = transparent ? nil : [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { return }

        let folder = url.deletingLastPathComponent()
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Drop stale versions of this bucket (original was replaced).
        if let existing = try? fm.contentsOfDirectory(atPath: folder.path) {
            for name in existing where name.hasPrefix("\(bucket)_") && name != url.lastPathComponent {
                try? fm.removeItem(at: folder.appendingPathComponent(name))
            }
        }
        try? (data as Data).write(to: url, options: .atomic)
    }

    /// Samples a 32×32 render and reports whether any pixel is meaningfully
    /// transparent. The alpha flag alone proves nothing (most PNGs carry one).
    private static func usesAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let side = 32
        guard let ctx = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return true }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = ctx.data else { return true }
        let pixels = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        for i in stride(from: 3, to: side * side * 4, by: 4) where pixels[i] < 250 {
            return true
        }
        return false
    }
}

// MARK: - AsyncGate

/// A counting gate for async work. Up to `limit` tasks proceed at once; the rest
/// wait in FIFO order. Leaving hands the slot straight to the next waiter.
actor AsyncGate {
    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = limit
    }

    func enter() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func leave() {
        if waiters.isEmpty {
            active -= 1
        } else {
            waiters.removeFirst().resume()
        }
    }
}
