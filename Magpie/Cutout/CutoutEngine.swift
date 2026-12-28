//
//  CutoutEngine.swift
//  Magpie
//
//  The pixel work of "Remove background": finds the subject with Apple's Vision
//  (on this Mac, nothing is downloaded or sent), cleans the old background's
//  color out of the edges and writes the finished picture.
//

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import Vision

/// What stands behind a cut-out subject. Saved as text in `AssetItem.cutoutBackground`.
nonisolated enum CutoutBackground: Hashable, Sendable {
    case transparent
    case color(hex: String)

    static let white = CutoutBackground.color(hex: "#FFFFFF")
    static let black = CutoutBackground.color(hex: "#111111")

    init(stored: String) {
        self = stored == Self.transparentName ? .transparent : .color(hex: stored)
    }

    var stored: String {
        switch self {
        case .transparent: Self.transparentName
        case .color(let hex): hex
        }
    }

    var title: String {
        switch self {
        case .transparent: "Transparent"
        case .white: "White"
        case .black: "Black"
        case .color(let hex): hex
        }
    }

    private static let transparentName = "transparent"
}

/// One byte per pixel, 255 = kept; the first row is the top one.
nonisolated struct MaskPixels: Sendable {
    let width: Int
    let height: Int
    var bytes: Data

    var size: CGSize { CGSize(width: width, height: height) }
}

/// The picture in the sizes the steps need, all upright.
nonisolated struct CutoutSource: Sendable {
    /// For saving.
    let full: CGImage
    /// For the screen, also zoomed in.
    let preview: CGImage
    let maskWidth: Int
    let maskHeight: Int

    init?(_ image: CGImage) {
        guard image.width > 0, image.height > 0 else { return nil }
        full = image
        preview = CutoutEngine.scaled(image, longestSide: 3072) ?? image
        let scale = min(1, 2048 / CGFloat(max(image.width, image.height)))
        maskWidth = max(1, Int((CGFloat(image.width) * scale).rounded()))
        maskHeight = max(1, Int((CGFloat(image.height) * scale).rounded()))
    }

    var size: CGSize { CGSize(width: full.width, height: full.height) }
}

nonisolated enum CutoutEngine {
    struct Subject: Sendable {
        let mask: MaskPixels
        /// Each thing Vision told apart, when there are several: only to tell
        /// which one a pixel belongs to, their edges are soft.
        let pieces: [MaskPixels]
    }

    struct Result: Sendable {
        let png: Data
        let width: Int
        let height: Int
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    // MARK: - Reading

    @concurrent
    static func load(_ url: URL) async -> CutoutSource? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: min(8192, max(width, height)),
              ] as CFDictionary) else { return nil }
        return CutoutSource(image)
    }

    static func scaled(_ image: CGImage, longestSide: CGFloat) -> CGImage? {
        let scale = longestSide / CGFloat(max(image.width, image.height))
        guard scale < 1 else { return image }
        let small = CIImage(cgImage: image).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
        return context.createCGImage(small, from: small.extent.integral, format: .RGBA8, colorSpace: colorSpace(of: image))
    }

    private static func colorSpace(of image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb, space.supportsOutput { return space }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    // MARK: - Finding the subject

    /// nil: nothing stands out from the background.
    @concurrent
    static func subject(of source: CutoutSource) async throws -> Subject? {
        let seen = try await seenSubject(of: source)
        try Task.checkCancellation()
        return onPlainGround(source, seen: seen?.outline) ?? seen?.subject
    }

    /// What Vision finds, and its smooth outline.
    private static func seenSubject(of source: CutoutSource) async throws -> (subject: Subject, outline: MaskPixels)? {
        let handler = ImageRequestHandler(source.preview)
        let found: InstanceMaskObservation?
        do {
            found = try await handler.perform(GenerateForegroundInstanceMaskRequest())
        } catch {
            // Without a subject Vision reports "request cancelled", not an empty
            // answer. The brush still works then.
            try Task.checkCancellation()
            return nil
        }
        try Task.checkCancellation()
        guard let found, !found.allInstances.isEmpty else { return nil }
        /// 0.5 along Vision's edge, without its steps.
        func outline(_ instances: IndexSet) throws -> MaskPixels {
            let buffer = try found.generateScaledMask(for: instances, scaledToImageFrom: handler)
            let size = CGSize(width: source.maskWidth, height: source.maskHeight)
            let mask = stretched(CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()]), to: size)
            return maskPixels(blurred(ramp(mask, from: 0.45, to: 0.55), radius: stepSize(size)),
                              width: source.maskWidth, height: source.maskHeight)
        }
        let whole = try outline(found.allInstances)
        let mask = refined(whole, on: source.preview, step: stepSize(whole.size))
        guard coverage(mask) > 0.0005 else { return nil }
        let instances = found.allInstances.prefix(12)
        let pieces = instances.count > 1 ? try instances.map { try outline([$0]) } : []
        return (Subject(mask: mask, pieces: pieces), whole)
    }

    // MARK: - A plain background

    /// Vision looks for what stands out, not for what the background is: of a
    /// mockup it may keep the photos in the screen and drop the screen. On a
    /// plain background there is no need to guess: its color is followed inwards
    /// from the border, and all it does not reach is kept.
    /// nil: the background is not plain, or Vision missed nothing on it.
    private static func onPlainGround(_ source: CutoutSource, seen: MaskPixels?) -> Subject? {
        let width = source.maskWidth, height = source.maskHeight
        guard width > 8, height > 8 else { return nil }
        let size = CGSize(width: width, height: height)
        let picture = bytes(stretched(CIImage(cgImage: source.preview, options: [.colorSpace: NSNull()]), to: size), size: size)
        var border = Array(0..<width) + Array((height - 1) * width..<height * width)
        for y in 1..<height - 1 { border += [y * width, y * width + width - 1] }

        var mask = MaskPixels(width: width, height: height, bytes: Data(repeating: 255, count: width * height))
        let isPlain = picture.withUnsafeBytes { (picture: UnsafeRawBufferPointer) -> Bool in
            // A picture that is transparent already has no plain color.
            guard border.allSatisfy({ picture[$0 * 4 + 3] == 255 }) else { return false }
            // The color most of the border has. Not the middle one: a screen that
            // runs out of the picture takes a part of the border.
            var counts: [Int: Int] = [:]
            func shade(_ i: Int) -> Int { (0..<3).reduce(0) { $0 << 5 | Int(picture[i * 4 + $1]) >> 3 } }
            for i in border { counts[shade(i), default: 0] += 1 }
            guard let most = counts.max(by: { $0.value < $1.value })?.key else { return false }
            let alike = border.filter { shade($0) == most }
            let ground = (0..<3).map { c in alike.map { Int(picture[$0 * 4 + c]) }.sorted()[alike.count / 2] }
            func difference(_ i: Int) -> Int {
                let at = i * 4
                return max(abs(Int(picture[at]) - ground[0]), abs(Int(picture[at + 1]) - ground[1]), abs(Int(picture[at + 2]) - ground[2]))
            }
            func isDarker(_ i: Int) -> Bool {
                let at = i * 4
                return (0..<3).allSatisfy { Int(picture[at + $0]) <= ground[$0] + 2 }
            }
            func step(_ i: Int, _ j: Int) -> Int {
                let a = i * 4, b = j * 4
                return max(abs(Int(picture[a]) - Int(picture[b])), abs(Int(picture[a + 1]) - Int(picture[b + 1])),
                           abs(Int(picture[a + 2]) - Int(picture[b + 2])))
            }
            let same = 10
            let starts = border.filter { difference($0) <= same }
            guard starts.count * 2 >= border.count else { return false }

            var missed = 0, kept = 0, edge = 0
            mask.bytes.withUnsafeMutableBytes { (mask: UnsafeMutableRawBufferPointer) in
                var waiting = starts
                for i in starts { mask[i] = 0 }
                while let i = waiting.popLast() {
                    let x = i % width
                    func visit(_ j: Int) {
                        guard mask[j] != 0 else { return }
                        // A soft shadow is background too: it gets darker little by
                        // little. Lighter is a white card on gray.
                        let far = difference(j)
                        guard far <= same || (far <= 90 && isDarker(j) && step(i, j) <= 3) else { return }
                        mask[j] = 0
                        waiting.append(j)
                    }
                    if x > 0 { visit(i - 1) }
                    if x < width - 1 { visit(i + 1) }
                    if i >= width { visit(i - width) }
                    if i < width * (height - 1) { visit(i + width) }
                }
                func count(_ isSeen: (Int) -> Bool) {
                    for i in 0..<mask.count where mask[i] != 0 {
                        kept += 1
                        if (i % width > 0 && mask[i - 1] == 0) || (i >= width && mask[i - width] == 0) { edge += 1 }
                        // Ground shut in by a line is no loss.
                        if !isSeen(i), difference(i) > same * 2 { missed += 1 }
                    }
                }
                if let seen {
                    seen.bytes.withUnsafeBytes { (seen: UnsafeRawBufferPointer) in
                        count { seen[$0] > 60 }
                        // White on white: the color ran in, Vision knows better.
                        for i in 0..<mask.count where seen[i] >= 250 { mask[i] = 255 }
                    }
                } else {
                    count { _ in false }
                }
            }
            // Mostly edge: lines of text and scraps, the color ran into the subject.
            return missed * 20 > kept && edge * 25 < kept
        }
        guard isPlain, coverage(mask) > 0.0005, coverage(mask) < 0.98 else { return nil }
        let outline = maskPixels(blurred(ciImage(mask), radius: 1.5), width: width, height: height)
        return Subject(mask: refined(outline, on: source.preview, step: 1.5), pieces: [])
    }

    // MARK: - The edge

    /// Vision looks at a small copy of the picture: its edge comes back as
    /// steps about this many mask pixels wide.
    private static func stepSize(_ size: CGSize) -> CGFloat { max(1.5, max(size.width, size.height) / 512) }

    /// Draws the edge again from the picture itself. Near Vision's outline every
    /// pixel is compared with the colors just inside and just outside: how far
    /// it lies between the two is how much of it is subject. Where the two look
    /// alike, or the pixel is like neither, the smooth outline stays.
    /// `reach`: how far the outline may be off.
    private static func refined(_ outline: MaskPixels, on picture: CGImage, step reach: CGFloat) -> MaskPixels {
        let size = outline.size
        let image = stretched(CIImage(cgImage: picture, options: [.colorSpace: NSNull()]), to: size)
        let line = ciImage(outline)
        let clear = CIImage(color: .clear).cropped(to: image.extent)
        /// The colors of one side, spread over the edge; clear where none is near.
        func colors(_ side: CIImage) -> Data {
            let spread = blurred(blend(image, over: clear, mask: side), radius: reach * 2)
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 200)])
                .applyingFilter("CIColorClamp")
            return bytes(spread, size: size)
        }
        let inside = colors(ramp(line, from: 0.96, to: 0.985))
        let outside = colors(ramp(line, from: 0.04, to: 0.015))
        let own = bytes(image, size: size)
        var result = outline
        func step(_ x: Float, _ low: Float, _ high: Float) -> Float {
            let t = min(1, max(0, (x - low) / (high - low)))
            return t * t * (3 - 2 * t)
        }
        result.bytes.withUnsafeMutableBytes { (mask: UnsafeMutableRawBufferPointer) in
            inside.withUnsafeBytes { (inside: UnsafeRawBufferPointer) in
                outside.withUnsafeBytes { (outside: UnsafeRawBufferPointer) in
                    own.withUnsafeBytes { (own: UnsafeRawBufferPointer) in
                        for i in 0..<mask.count {
                            if mask[i] >= 250 { mask[i] = 255; continue }
                            if mask[i] <= 5 { mask[i] = 0; continue }
                            let line = Float(mask[i]) / 255
                            var alpha = min(1, max(0, (line - 0.2) / 0.6))
                            let at = i * 4
                            if inside[at + 3] == 255, outside[at + 3] == 255 {
                                var length: Float = 0, along: Float = 0
                                for c in at..<at + 3 {
                                    let way = Float(inside[c]) - Float(outside[c])
                                    length += way * way
                                    along += (Float(own[c]) - Float(outside[c])) * way
                                }
                                let share = min(1, max(0, along / max(length, 0.01)))
                                var off: Float = 0
                                for c in at..<at + 3 {
                                    let rest = Float(own[c]) - share * Float(inside[c]) - (1 - share) * Float(outside[c])
                                    off += rest * rest
                                }
                                let distance = length.squareRoot()
                                let trust = step(distance / 255, 0.06, 0.16)
                                    * (1 - step(off.squareRoot() / max(distance, 1), 0.35, 0.8))
                                // A little off each end: grain is not an edge.
                                alpha += (min(1, max(0, (share - 0.08) / 0.84)) - alpha) * trust
                            }
                            // Never far from what Vision saw, or specks appear.
                            alpha = max(min(alpha, step(line, 0.03, 0.2)), step(line, 0.8, 0.97))
                            mask[i] = UInt8(alpha * 255)
                        }
                    }
                }
            }
        }
        return result
    }

    private static func blurred(_ image: CIImage, radius: CGFloat) -> CIImage {
        image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: image.extent)
    }

    private static func bytes(_ image: CIImage, size: CGSize) -> Data {
        let width = Int(size.width), height = Int(size.height)
        var data = Data(count: width * height * 4)
        data.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) in
            context.render(image, toBitmap: target.baseAddress!, rowBytes: width * 4,
                           bounds: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: nil)
        }
        return data
    }

    private static func ramp(_ mask: CIImage, from low: CGFloat, to high: CGFloat) -> CIImage {
        let scale = 1 / (high - low)
        return mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: scale, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: scale, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: -low * scale, y: -low * scale, z: -low * scale, w: 0),
        ]).applyingFilter("CIColorClamp")
    }

    /// The part of the picture that is kept, 0…1.
    static func coverage(_ mask: MaskPixels) -> Double {
        var sum = 0
        mask.bytes.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            // Every seventh pixel is plenty.
            for i in stride(from: 0, to: bytes.count, by: 7) { sum += Int(bytes[i]) }
        }
        return Double(sum) / 255 / Double(max(1, mask.bytes.count / 7))
    }

    // MARK: - Masks and images

    private static func maskPixels(_ image: CIImage, width: Int, height: Int) -> MaskPixels {
        let fitted = stretched(image, to: CGSize(width: width, height: height))
        var bytes = Data(count: width * height)
        bytes.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) in
            context.render(fitted, toBitmap: target.baseAddress!, rowBytes: width,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .R8, colorSpace: nil)
        }
        return MaskPixels(width: width, height: height, bytes: bytes)
    }

    private static func ciImage(_ mask: MaskPixels) -> CIImage {
        CIImage(bitmapData: mask.bytes, bytesPerRow: mask.width, size: mask.size, format: .L8, colorSpace: nil)
    }

    private static func stretched(_ image: CIImage, to size: CGSize) -> CIImage {
        let from = image.extent
        guard from.size != size else { return image }
        return image.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: size.width / from.width, y: size.height / from.height))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// An edge pixel is part subject, part old background; on another
    /// background that shows as a fringe. The colors just inside the subject
    /// are spread outwards and take the place of the mixed ones.
    private static func cleaned(_ image: CIImage, mask: CIImage) -> CIImage {
        let extent = image.extent
        let clear = CIImage(color: .clear).cropped(to: extent)
        let solid = ramp(mask, from: 0.9, to: 1)
        let inside = blend(image, over: clear, mask: solid)
        let radius = max(1, max(extent.width, extent.height) * 0.002)
        let spread = inside
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: extent)
            // The blurred color itself, not its faded rim.
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 25)])
            .applyingFilter("CIColorClamp")
        return blend(image, over: spread.composited(over: image), mask: solid)
    }

    private static func blend(_ image: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
        image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask,
        ])
    }

    /// The picture with clean edges, not cut yet: the screen cuts it itself.
    @concurrent
    static func cleanedPreview(_ source: CutoutSource, mask: MaskPixels) async -> CGImage? {
        let image = CIImage(cgImage: source.preview)
        let result = cleaned(image, mask: stretched(ciImage(mask), to: image.extent.size))
        return context.createCGImage(result, from: image.extent, format: .RGBA8, colorSpace: colorSpace(of: source.preview))
    }

    /// For the moment the background goes (`CutoutMelt`).
    @concurrent
    static func meltPictures(_ source: CutoutSource, mask: MaskPixels) async -> CutoutMeltPictures? {
        guard let small = scaled(source.preview, longestSide: 1800) else { return nil }
        let image = CIImage(cgImage: small)
        let clear = CIImage(color: .clear).cropped(to: image.extent)
        let cover = stretched(ciImage(mask), to: image.extent.size)
        let space = colorSpace(of: small)
        func bytes(_ image: CIImage) -> Data {
            var data = Data(count: small.width * small.height * 4)
            data.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) in
                context.render(image, toBitmap: target.baseAddress!, rowBytes: small.width * 4,
                               bounds: CGRect(x: 0, y: 0, width: small.width, height: small.height), format: .BGRA8, colorSpace: space)
            }
            return data
        }
        // The soft edge of the subject belongs to it as well.
        return CutoutMeltPictures(width: small.width, height: small.height, whole: bytes(image),
                                   background: bytes(blend(clear, over: image, mask: ramp(cover, from: 0, to: 0.3))), colorSpace: space)
    }

    /// A color of the subject that works as a background.
    @concurrent
    static func subjectColor(_ source: CutoutSource, mask: MaskPixels) async -> String? {
        let image = CIImage(cgImage: source.preview)
        let clear = CIImage(color: .clear).cropped(to: image.extent)
        let cut = blend(image, over: clear, mask: stretched(ciImage(mask), to: image.extent.size))
        let scale = min(1, 256 / max(image.extent.width, image.extent.height))
        let small = cut.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let picture = context.createCGImage(small, from: small.extent) else { return nil }
        return DominantColorExtractor.extractHexes(from: picture).first { hex in
            guard let value = UInt32(hex.dropFirst(), radix: 16) else { return false }
            let light = (0.299 * Double(value >> 16) + 0.587 * Double(value >> 8 & 0xFF) + 0.114 * Double(value & 0xFF)) / 255
            return light > 0.14 && light < 0.9
        }
    }

    // MARK: - Writing

    /// Transparent is trimmed to the subject, a color keeps the full frame.
    @concurrent
    static func export(_ source: CutoutSource, mask: MaskPixels, background: CutoutBackground) async -> Result? {
        let image = CIImage(cgImage: source.full)
        let extent = image.extent
        let large = stretched(ciImage(mask), to: extent.size)
        let subject = cleaned(image, mask: large)
        var result: CIImage
        switch background {
        case .transparent:
            guard let box = bounds(of: mask) else { return nil }
            let scale = CGSize(width: extent.width / CGFloat(mask.width), height: extent.height / CGFloat(mask.height))
            let crop = CGRect(x: box.minX * scale.width, y: extent.height - box.maxY * scale.height,
                              width: box.width * scale.width, height: box.height * scale.height)
                .integral.intersection(extent)
            result = blend(subject, over: CIImage(color: .clear).cropped(to: extent), mask: large)
                .cropped(to: crop)
                .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        case .color(let hex):
            guard let color = CIColor(hex: hex) else { return nil }
            result = blend(subject, over: CIImage(color: color).cropped(to: extent), mask: large)
        }
        guard let png = context.pngRepresentation(of: result, format: .RGBA8, colorSpace: colorSpace(of: source.full)) else { return nil }
        return Result(png: png, width: Int(result.extent.width), height: Int(result.extent.height))
    }

    /// From the top left, in mask pixels.
    private static func bounds(of mask: MaskPixels) -> CGRect? {
        var left = mask.width, right = -1, top = -1, bottom = -1
        mask.bytes.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for y in 0..<mask.height {
                let row = y * mask.width
                guard let first = (0..<mask.width).first(where: { bytes[row + $0] > 10 }) else { continue }
                var last = mask.width - 1
                while bytes[row + last] <= 10 { last -= 1 }
                left = min(left, first)
                right = max(right, last)
                if top < 0 { top = y }
                bottom = y
            }
        }
        guard right >= left, bottom >= top else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    // MARK: - The mask beside a saved cutout

    /// Kept next to the picture, so touching it up can go on later. Deleted
    /// with it (`FileManagerHelper.deleteFile`).
    static func maskURL(for relativePath: String) -> URL {
        FileManagerHelper.absolutePath(for: relativePath + ".mask")
    }

    @concurrent
    static func saveMask(_ mask: MaskPixels, for relativePath: String) async {
        guard let provider = CGDataProvider(data: mask.bytes as CFData),
              let image = CGImage(width: mask.width, height: mask.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: mask.width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent),
              let file = CGImageDestinationCreateWithURL(maskURL(for: relativePath) as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(file, image, nil)
        CGImageDestinationFinalize(file)
    }

    /// Only when it belongs to this picture.
    @concurrent
    static func savedMask(for relativePath: String, source: CutoutSource) async -> MaskPixels? {
        guard let data = try? Data(contentsOf: maskURL(for: relativePath)),
              let file = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(file, 0, nil),
              image.width == source.maskWidth, image.height == source.maskHeight else { return nil }
        return maskPixels(CIImage(cgImage: image, options: [.colorSpace: NSNull()]), width: source.maskWidth, height: source.maskHeight)
    }

    /// The transparency a picture has already.
    @concurrent
    static func alphaMask(of source: CutoutSource) async -> MaskPixels {
        let alpha = CIImage(cgImage: source.preview).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        return maskPixels(alpha, width: source.maskWidth, height: source.maskHeight)
    }
}

private extension CIColor {
    nonisolated convenience init?(hex: String) {
        guard let value = UInt32(hex.dropFirst(), radix: 16), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        self.init(red: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255,
                  colorSpace: space)
    }
}
