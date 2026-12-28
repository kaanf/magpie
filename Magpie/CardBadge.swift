//
//  CardBadge.swift
//  Magpie
//
//  What marks a video or a GIF in the grid: a small capsule of the menu's
//  frosted glass with a play sign and the length, or "GIF". As high as the check
//  in the other corner.
//
//  The glass is no live blur (hundreds of cards scroll and zoom): behind the
//  capsule lies the card's picture, blurred once, in the same place as the
//  sharp one.
//

import AppKit
import AVFoundation
import SwiftUI

final class CardBadge: CALayer {
    private static let height = CardStyle.checkSize
    private static let inset = CardStyle.checkInset
    /// The glass's own color over the blur: more than on the menu, whose
    /// system blur brings some of its own.
    private static let tint = 0.58
    private static let glass = ViewerBackdrop.Style(radius: 0.045, saturation: 1.3, key: "badge")
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: FloatingMetrics.captionText, weight: .medium)

    private let picture = CALayer()
    private let veil = CALayer()
    private let sign = CAShapeLayer()
    private let label = CATextLayer()
    private let isVideo: Bool
    private var text: String?
    private var ink: NSColor = .white
    private var cardSize: CGSize = .zero
    private var loading: Task<Void, Never>?

    init(path: String, isVideo: Bool) {
        self.isVideo = isVideo
        super.init()
        masksToBounds = true
        cornerRadius = Self.height / 2
        picture.contentsGravity = .resizeAspectFill
        sign.path = Self.play
        sign.lineJoin = .round
        sign.lineWidth = 1.5
        sign.isHidden = !isVideo
        for layer in [picture, veil, sign, label] { addSublayer(layer) }

        picture.contents = ViewerBackdrop.cached(for: path, style: Self.glass)
        text = isVideo ? VideoLength.known(path).flatMap(Self.text) : "GIF"
        guard picture.contents == nil || text == nil else { return }
        loading = Task { [weak self] in
            let blurred = await ViewerBackdrop.image(for: path, style: Self.glass)
            guard !Task.isCancelled else { return }
            self?.update { $0.picture.contents = blurred }
            guard isVideo else { return }
            let length = await VideoLength.of(path)
            guard !Task.isCancelled else { return }
            self?.update { $0.text = length.flatMap(Self.text); $0.writeText() }
        }
    }

    override init(layer: Any) {
        isVideo = (layer as? CardBadge)?.isVideo ?? false
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { loading?.cancel() }

    private func update(_ change: (CardBadge) -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change(self)
        place(in: cardSize)
        CATransaction.commit()
    }

    func setDark(_ dark: Bool) {
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            veil.backgroundColor = NSColor(MagpieTheme.floating).withAlphaComponent(Self.tint).cgColor
            let color = NSColor(MagpieTheme.floatingInk).cgColor
            sign.fillColor = color
            sign.strokeColor = color
            ink = NSColor(cgColor: color) ?? .white
        }
        writeText()
    }

    private func writeText() {
        label.string = text.map { NSAttributedString(string: $0, attributes: [.font: Self.font, .foregroundColor: ink]) }
    }

    /// Lower left; the lower right corner belongs to the check. On a narrow
    /// card a video keeps only its play sign; on a tiny one nothing stays.
    func place(in card: CGSize) {
        cardSize = card
        let text = (label.string as? NSAttributedString)?.size() ?? .zero
        let start: CGFloat = isVideo ? 21 : 9
        let full = start + ceil(text.width) + 9
        let showsText = text.width > 0 && card.width >= full + Self.height + 3 * Self.inset
        isHidden = min(card.width, card.height) < Self.height + 2 * Self.inset || !(showsText || isVideo)
        label.isHidden = !showsText
        frame = CGRect(x: Self.inset, y: card.height - Self.inset - Self.height,
                       width: showsText ? full : Self.height, height: Self.height)
        veil.frame = bounds
        picture.frame = CGRect(origin: CGPoint(x: -frame.minX, y: -frame.minY), size: card)
        // A triangle looks centred a little to the right.
        sign.position = CGPoint(x: showsText ? 9 : 8, y: Self.height / 2)
        label.frame = CGRect(x: start, y: (Self.height - ceil(text.height)) / 2, width: ceil(text.width) + 1, height: ceil(text.height))
    }

    private static let play: CGPath = {
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 0, y: -3.6), CGPoint(x: 6.4, y: 0), CGPoint(x: 0, y: 3.6)])
        path.closeSubpath()
        return path
    }()

    /// 0:06, 12:40, 1:02:09
    private static func text(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        let all = max(1, Int(seconds.rounded()))
        let rest = String(format: "%02d", all % 60)
        return all >= 3600 ? "\(all / 3600):" + String(format: "%02d", all / 60 % 60) + ":" + rest : "\(all / 60):" + rest
    }
}

/// Lengths of the videos shown so far.
enum VideoLength {
    private static var lengths: [String: Double] = [:]

    static func known(_ path: String) -> Double? { lengths[path] }

    static func of(_ path: String) async -> Double? {
        if let length = lengths[path] { return length }
        let asset = AVURLAsset(url: FileManagerHelper.absolutePath(for: path))
        guard let length = try? await asset.load(.duration).seconds else { return nil }
        lengths[path] = length
        return length
    }
}
