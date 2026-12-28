//
//  CardStyle.swift
//  Magpie
//
//  How every card looks — in the grid, on a collection or a board, while it is
//  dragged and in the viewer. AppKit types: most cards are Core Animation
//  layers (CardLayerCanvas.swift).
//

import AppKit
import Observation
import SwiftUI

/// How the cards of the library are laid out and cut (Settings → Appearance).
/// Observed, so the grid follows the sliders while they move.
@Observable
final class CardAppearance {
    static let shared = CardAppearance()

    static let defaultSpacing: Double = 18
    static let defaultRadius: Double = 4
    static let spacingRange: ClosedRange<Double> = 0...32
    static let radiusRange: ClosedRange<Double> = 0...24
    private static let spacingKey = "cardSpacing"
    private static let radiusKey = "cardRadius"

    /// Gap between cards at up to five columns; denser grids tighten it.
    var spacing: Double {
        didSet { if spacing != oldValue { UserDefaults.standard.set(spacing, forKey: Self.spacingKey) } }
    }
    var radius: Double {
        didSet { if radius != oldValue { UserDefaults.standard.set(radius, forKey: Self.radiusKey) } }
    }

    var isDefault: Bool { spacing == Self.defaultSpacing && radius == Self.defaultRadius }

    func reset() {
        spacing = Self.defaultSpacing
        radius = Self.defaultRadius
    }

    private init() {
        func stored(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            guard let value = UserDefaults.standard.object(forKey: key) as? Double else { return fallback }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        spacing = stored(Self.spacingKey, Self.spacingRange, Self.defaultSpacing)
        radius = stored(Self.radiusKey, Self.radiusRange, Self.defaultRadius)
    }
}

enum CardStyle {
    /// Chosen in Settings → Appearance. A view that reads it follows changes.
    static var radius: CGFloat { CardAppearance.shared.radius }

    /// The open picture keeps its fine corner whatever the cards have.
    static let viewerRadius: CGFloat = 4

    /// The check's circle appearing under the pointer. The picture itself
    /// doesn't move or change (owner's call).
    static let hoverDuration: CFTimeInterval = 0.12

    /// Selected card: a frame around it and a check in its corner.
    static let frameWidth: CGFloat = 2.5
    static let checkSize: CGFloat = 22
    static let checkInset: CGFloat = 8

    /// Several cards dragged together, front to back: how far each one is
    /// turned and moved so that the ones behind clearly show.
    static let pile: [(angle: CGFloat, offset: CGSize)] = [
        (0, .zero),
        (-11, CGSize(width: 14, height: 7)),
        (10, CGSize(width: -14, height: 5)),
    ]
    static let pileEdge: CGFloat = 2

    /// The check: graphite, light on the dark page (`MagpieTheme.selection` in SwiftUI).
    static func selection(dark: Bool) -> NSColor { dark ? gray(0xD9DBE0) : gray(0x55575D) }
    /// The mark on it.
    static func onSelection(dark: Bool) -> NSColor { dark ? gray(0x1B1C1E) : .white }

    /// The frame, from the bottom left corner to the top right one: light
    /// running over a titanium edge.
    static func frameColors(dark: Bool) -> [(place: CGFloat, color: NSColor)] {
        let tones: [UInt32] = dark ? [0x74777E, 0xE6E8EC, 0x8A8D94, 0x7C7F86, 0xFFFFFF, 0x9A9DA4, 0xCDD0D6]
                                   : [0x3E4046, 0xA9ACB3, 0x5A5D64, 0x4A4C52, 0xC4C7CE, 0x5E6168, 0x85888F]
        // Uneven, with narrow highlights: evenly spread they look like plain grey.
        return zip([0.03, 0.22, 0.34, 0.56, 0.70, 0.80, 0.98], tones).map { ($0, gray($1)) }
    }

    private static func gray(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// Dark cards would melt into the dark page.
    static func outline(dark: Bool) -> NSColor {
        dark ? NSColor.white.withAlphaComponent(0.08) : .clear
    }
}

/// The frame of a selected card as one small image, stretched as a nine-part
/// image: its corners keep their size and the colours run through the wide
/// middle. A gradient layer would need a mask, drawn anew for every card.
struct CardFrame {
    private let image: CGImage
    private let cap: CGFloat
    private static let scale: CGFloat = 2
    private static var last: (radius: CGFloat, dark: Bool, frame: CardFrame)?

    /// `radius`: of the card inside it.
    static func around(radius: CGFloat, dark: Bool) -> CardFrame? {
        if let last, last.radius == radius, last.dark == dark { return last.frame }
        guard let frame = CardFrame(radius: radius, dark: dark) else { return nil }
        last = (radius, dark, frame)
        return frame
    }

    private init?(radius: CGFloat, dark: Bool) {
        let colors = CardStyle.frameColors(dark: dark)
        let width = CardStyle.frameWidth, scale = Self.scale
        cap = width + radius + 4
        let side = cap * 2 + 60
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(side * scale), height: Int(side * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: space, colors: colors.map(\.color.cgColor) as CFArray,
                                        locations: colors.map(\.place))
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        func outline(_ inset: CGFloat, _ corner: CGFloat) -> CGPath {
            // SwiftUI's path has the same continuous corners as the card's layer.
            RoundedRectangle(cornerRadius: corner, style: .continuous).path(in: rect.insetBy(dx: inset, dy: inset)).cgPath
        }
        context.addPath(outline(0, radius + width))
        context.addPath(outline(width, radius))
        context.clip(using: .evenOdd)
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        // Light on the ridge of the edge.
        context.addPath(outline(width / 2, radius + width / 2))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
        context.setLineWidth(0.5)
        context.strokePath()
        guard let image = context.makeImage() else { return nil }
        self.image = image
    }

    func apply(to layer: CALayer) {
        layer.contents = image
        layer.contentsScale = Self.scale
        layer.contentsGravity = .resize
        let edge = cap * Self.scale / CGFloat(image.width)
        layer.contentsCenter = CGRect(x: edge, y: edge, width: 1 - 2 * edge, height: 1 - 2 * edge)
    }
}
