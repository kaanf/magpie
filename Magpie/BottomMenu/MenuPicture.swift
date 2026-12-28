//
//  MenuPicture.swift
//  Magpie
//
//  A state of the bottom menu as pictures: every piece on its own, sharp and
//  blurred. MenuStage moves them; blurring them live would cost every frame.
//

import SwiftUI
import Accelerate

nonisolated struct MenuPicture: @unchecked Sendable {
    /// Taken on the main thread; the blurring can happen elsewhere.
    struct Shot: @unchecked Sendable {
        let image: CGImage
        let frames: [(frame: CGRect, isText: Bool)]
        let scale: CGFloat
    }

    struct Piece {
        /// Centre, from the centre of the menu; y up.
        var x: CGFloat
        var y: CGFloat
        var size: CGSize
        var isText: Bool
        /// Sharp first, then more and more blurred.
        var images: [(image: CGImage, size: CGSize)]
    }

    let size: CGSize
    let pieces: [Piece]

    private static let blurs: [CGFloat] = [3.5, 9]
    /// Room for the blur to spread.
    private static let room: CGFloat = 26

    @MainActor
    static func shot(of state: MenuChange.State, width: CGFloat, isDark: Bool, scale: CGFloat) -> Shot? {
        let info = MenuPictureInfo(text: state.text)
        let view = state.view
            .coordinateSpace(.named(MenuPictureInfo.space))
            .environment(\.menuPicture, info)
            .environment(\.hidesMenuTooltips, true)
            .environment(\.colorScheme, isDark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: width, height: FloatingMetrics.height)
        guard let image = renderer.cgImage, !info.pieces.isEmpty else { return nil }
        return Shot(image: image, frames: info.pieces.values.map { ($0.frame, $0.isText) }, scale: scale)
    }

    init(_ shot: Shot) {
        let whole = shot.image, scale = shot.scale
        let size = CGSize(width: CGFloat(whole.width) / scale, height: CGFloat(whole.height) / scale)
        self.size = size
        let all = CGRect(x: 0, y: 0, width: whole.width, height: whole.height)
        pieces = shot.frames.compactMap { piece in
            let frame = piece.frame
            let pixels = CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: frame.height * scale)
                .integral.intersection(all)
            guard !pixels.isEmpty, let sharp = whole.cropping(to: pixels) else { return nil }
            let sharpSize = CGSize(width: pixels.width / scale, height: pixels.height / scale)
            var images = [(image: sharp, size: sharpSize)]
            for blur in Self.blurs {
                if let image = Self.blurred(sharp, size: sharpSize, radius: blur) { images.append(image) }
            }
            return Piece(x: pixels.midX / scale - size.width / 2, y: size.height / 2 - pixels.midY / scale,
                         size: sharpSize, isText: piece.isText, images: images)
        }
    }

    /// How much of picture `index` shows at this blur.
    static func weight(of index: Int, blur: CGFloat) -> CGFloat {
        let steps = [0] + blurs
        guard index < steps.count else { return 0 }
        for i in 1..<steps.count where blur <= steps[i] || i == steps.count - 1 {
            let part = min(max((blur - steps[i - 1]) / (steps[i] - steps[i - 1]), 0), 1)
            // Two half-clear pictures over each other look paler than one.
            if index == i - 1 { return min(1, (1 - part) * 1.25) }
            if index == i { return min(1, part * 1.25) }
            return 0
        }
        return 0
    }

    /// At one pixel per point: a blur needs no more. Three box blurs in a row
    /// look like a Gaussian one.
    private static func blurred(_ image: CGImage, size: CGSize, radius: CGFloat) -> (image: CGImage, size: CGSize)? {
        let width = Int((size.width + room * 2).rounded(.up)), height = Int((size.height + room * 2).rounded(.up))
        func canvas() -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        }
        guard let a = canvas(), let b = canvas(), let dataA = a.data, let dataB = b.data else { return nil }
        a.interpolationQuality = .high
        let full = CGSize(width: width, height: height)
        a.draw(image, in: CGRect(x: (full.width - size.width) / 2, y: (full.height - size.height) / 2,
                                 width: size.width, height: size.height))
        var one = vImage_Buffer(data: dataA, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: a.bytesPerRow)
        var two = vImage_Buffer(data: dataB, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: b.bytesPerRow)
        let box = UInt32(radius * 1.88) | 1
        for pass in 0..<3 {
            if pass % 2 == 0 {
                vImageBoxConvolve_ARGB8888(&one, &two, nil, 0, 0, box, box, nil, vImage_Flags(kvImageEdgeExtend))
            } else {
                vImageBoxConvolve_ARGB8888(&two, &one, nil, 0, 0, box, box, nil, vImage_Flags(kvImageEdgeExtend))
            }
        }
        guard let result = b.makeImage() else { return nil }
        return (result, full)
    }
}
