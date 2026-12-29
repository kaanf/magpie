//
//  CardStyle.swift
//  Magpie
//
//  How every card looks — in the grid, on a collection, while it is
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

    /// Selected card: one quiet line around it, a little away from the picture,
    /// and a check in its corner.
    static let frameWidth: CGFloat = 1.5
    static let frameGap: CGFloat = 2
    /// How far the frame reaches past the card.
    static let frameReach = frameWidth + frameGap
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

    /// The check: graphite, light on the dark page.
    static func selection(dark: Bool) -> NSColor { dark ? gray(0xD9DBE0) : gray(0x55575D) }
    /// The frame: the check's grey, softer.
    static func frame(dark: Bool) -> NSColor { dark ? gray(0xB4B6BB) : gray(0x7C7E84) }
    /// The mark on the check.
    static func onSelection(dark: Bool) -> NSColor { dark ? gray(0x1B1C1E) : .white }

    private static func gray(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// Dark cards would melt into the dark page.
    static func outline(dark: Bool) -> NSColor {
        dark ? NSColor.white.withAlphaComponent(0.08) : .clear
    }
}

/// The frame of a selected card around a SwiftUI view: `.overlay { SelectionFrame(radius: …) }`.
/// The cards of the grid draw the same one as a layer (`CardLayer.setPicked`).
struct SelectionFrame: View {
    /// Of the view inside it.
    let radius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        RoundedRectangle(cornerRadius: radius + CardStyle.frameReach, style: .continuous)
            .strokeBorder(Color(nsColor: CardStyle.frame(dark: colorScheme == .dark)), lineWidth: CardStyle.frameWidth)
            .padding(-CardStyle.frameReach)
            .allowsHitTesting(false)
    }
}
