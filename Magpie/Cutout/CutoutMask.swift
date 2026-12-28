//
//  CutoutMask.swift
//  Magpie
//
//  What is kept of the picture, as it is being touched up: a brush that keeps or
//  erases, and a click that takes a whole piece.
//

import Accelerate
import CoreGraphics
import Foundation

final class CutoutMask {
    let width: Int
    let height: Int
    private let context: CGContext
    private let bytes: UnsafeMutablePointer<UInt8>
    /// What Vision found, to bring erased pieces back.
    private let found: MaskPixels?
    private let pieces: [MaskPixels]

    private var steps: [Data] = []

    /// Below this a pixel can't be seen.
    private static let visible: UInt8 = 8

    init?(_ start: MaskPixels, found: MaskPixels?, pieces: [MaskPixels]) {
        width = start.width
        height = start.height
        self.found = found
        self.pieces = pieces
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
              context.bytesPerRow == width, let data = context.data else { return nil }
        self.context = context
        bytes = data.bindMemory(to: UInt8.self, capacity: width * height)
        // From the top left, like the pixels in memory.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        write(start.bytes)
    }

    var size: CGSize { CGSize(width: width, height: height) }
    var pixels: MaskPixels { MaskPixels(width: width, height: height, bytes: copy()) }
    /// For a mask layer.
    var image: CGImage? { context.makeImage() }

    private func copy() -> Data { Data(bytes: bytes, count: width * height) }
    private func write(_ data: Data) { data.copyBytes(to: bytes, count: min(data.count, width * height)) }

    /// Nothing worth saving is left.
    var isEmpty: Bool {
        var buffer = vImage_Buffer(data: bytes, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
        var histogram = [vImagePixelCount](repeating: 0, count: 256)
        vImageHistogramCalculation_Planar8(&buffer, &histogram, vImage_Flags(kvImageNoFlags))
        return histogram[128...].reduce(0, +) < 32
    }

    // MARK: - Undo

    var canUndo: Bool { !steps.isEmpty }

    /// Call before a change. Packed: masks shrink to a few KB.
    func remember() {
        guard let packed = try? (copy() as NSData).compressed(using: .lz4) else { return }
        steps.append(packed as Data)
        if steps.count > 50 { steps.removeFirst() }
    }

    func undo() {
        guard let last = steps.popLast(), let data = try? (last as NSData).decompressed(using: .lz4) else { return }
        write(data as Data)
    }

    // MARK: - Brush

    func brush(from start: CGPoint, to end: CGPoint, diameter: CGFloat, keep: Bool) {
        context.setBlendMode(keep ? .normal : .clear)
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(max(1, diameter))
        context.move(to: start)
        // A line of no length draws nothing.
        context.addLine(to: start == end ? CGPoint(x: end.x + 0.01, y: end.y) : end)
        context.strokePath()
    }

    // MARK: - Whole pieces

    /// Is there something a click here would change?
    func hasPiece(at point: CGPoint, keep: Bool) -> Bool {
        guard let index = index(of: point) else { return false }
        if keep { return (found?.bytes[index] ?? 0) >= Self.visible && bytes[index] < 128 }
        return bytes[index] >= Self.visible
    }

    /// Erases the piece at `point`, or brings back the one that was found there.
    func fill(at point: CGPoint, keep: Bool) {
        guard hasPiece(at: point, keep: keep), let start = index(of: point) else { return }
        if keep, let found {
            found.bytes.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                spread(from: start, within: source) { self.bytes[$0] = max(self.bytes[$0], source[$0]) }
            }
        } else {
            let source = copy()
            source.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                spread(from: start, within: source) { self.bytes[$0] = 0 }
            }
        }
    }

    private func index(of point: CGPoint) -> Int? {
        let x = Int(point.x), y = Int(point.y)
        guard point.x >= 0, point.y >= 0, x < width, y < height else { return nil }
        return y * width + x
    }

    /// Visits every connected pixel, row by row. Things that touch but that
    /// Vision told apart are separate pieces.
    private func spread(from start: Int, within source: UnsafeRawBufferPointer, visit: (Int) -> Void) {
        let owner = pieces.indices.max { pieces[$0].bytes[start] < pieces[$1].bytes[start] }
            .flatMap { pieces[$0].bytes[start] > 64 ? $0 : nil }
        // Pixels that belong to another piece more than to this one.
        var closed = [Bool](repeating: false, count: width * height)
        if let owner {
            pieces[owner].bytes.withUnsafeBytes { (own: UnsafeRawBufferPointer) in
                for (n, piece) in pieces.enumerated() where n != owner {
                    piece.bytes.withUnsafeBytes { (other: UnsafeRawBufferPointer) in
                        for i in 0..<closed.count where other[i] > own[i] { closed[i] = true }
                    }
                }
            }
        }
        closed.withUnsafeMutableBufferPointer { closed in
            func isOpen(_ i: Int) -> Bool { !closed[i] && source[i] >= Self.visible }
            var waiting = [start]
            while let seed = waiting.popLast() {
                guard isOpen(seed) else { continue }
                let row = seed / width * width
                var left = seed, right = seed
                while left > row, isOpen(left - 1) { left -= 1 }
                while right < row + width - 1, isOpen(right + 1) { right += 1 }
                for i in left...right {
                    closed[i] = true
                    visit(i)
                }
                // One seed for each open run above and below.
                for next in [row - width, row + width] where next >= 0 && next < width * height {
                    var wasOpen = false
                    for i in (left - row + next)...(right - row + next) {
                        let open = isOpen(i)
                        if open, !wasOpen { waiting.append(i) }
                        wasOpen = open
                    }
                }
            }
        }
    }
}
