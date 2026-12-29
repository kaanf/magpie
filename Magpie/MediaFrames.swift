//
//  MediaFrames.swift
//  Magpie
//
//  Small JPEGs for AI to look at: one for a picture, a few spread over time for
//  a GIF or a video. The original file never leaves the Mac for this.
//

import Foundation
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum MediaFrames {
    /// Enough to see what moves, few enough to stay quick and cheap.
    nonisolated static let maxFrames = 5
    /// Long side, in pixels.
    nonisolated static let maxPixel = 768

    /// Writes the frames into `dir`, in playing order. Empty if the file can't be read.
    static func write(from file: URL, isVideo: Bool, into dir: URL) async -> [URL] {
        await Task.detached(priority: .utility) {
            let frames = isVideo ? await videoFrames(file) : pictureFrames(file)
            return frames.enumerated().compactMap { index, frame in
                let dest = dir.appendingPathComponent("frame-\(index + 1).jpg")
                return writeJPEG(frame, to: dest) ? dest : nil
            }
        }.value
    }

    /// The middles of equal parts: first and last frames are often black.
    nonisolated static func positions(count: Int) -> [Double] {
        (0..<count).map { (Double($0) + 0.5) / Double(count) }
    }

    nonisolated private static func videoFrames(_ file: URL) async -> [CGImage] {
        let asset = AVURLAsset(url: file)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        // The nearest key frame would do, but in a short clip all five could
        // land on the same one.
        let slack = CMTime(seconds: duration / Double(maxFrames * 2), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = slack
        generator.requestedTimeToleranceAfter = slack

        let times = positions(count: maxFrames).map { CMTime(seconds: duration * $0, preferredTimescale: 600) }
        var frames: [(time: CMTime, image: CGImage)] = []
        for await result in generator.images(for: times) {
            if case .success(let requested, let image, _) = result { frames.append((requested, image)) }
        }
        return frames.sorted { $0.time < $1.time }.map(\.image)
    }

    /// A still picture gives one frame, an animated one up to `maxFrames`.
    nonisolated private static func pictureFrames(_ file: URL) -> [CGImage] {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return [] }
        let total = CGImageSourceGetCount(source)
        // Other formats hold several images too (HEIC, TIFF), but not as a movie.
        let isAnimated = CGImageSourceGetType(source).map { $0 as String == UTType.gif.identifier } ?? false
        let indexes = isAnimated && total > 1
            ? positions(count: min(maxFrames, total)).map { Int($0 * Double(total)) }
            : [CGImageSourceGetPrimaryImageIndex(source)]
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return indexes.compactMap { CGImageSourceCreateThumbnailAtIndex(source, $0, options as CFDictionary) }
    }

    nonisolated private static func writeJPEG(_ image: CGImage, to dest: URL) -> Bool {
        guard let writer = CGImageDestinationCreateWithURL(dest as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(writer, flattened(image), [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(writer)
    }

    /// JPEG has no transparency and would turn it black, hiding a black logo.
    /// On middle gray both black and white ones can be seen.
    nonisolated private static func flattened(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(srgbRed: 0.6, green: 0.6, blue: 0.6, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }
}
