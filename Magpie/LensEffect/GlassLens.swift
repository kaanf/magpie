//
//  GlassLens.swift
//  Magpie
//
//  Saves went into a collection, new or not, while the library stays open: the page
//  softens, copies of the cards fly into a pane of frosted glass above the
//  bottom menu, the glass clears to show them as a cover with its name,
//  and it drops into the menu's Collections icon. Drawn by GlassLens.metal over
//  the live page: clicks and scrolling go through. Where everything is at which
//  moment is in `LensScene`.
//

import MetalKit
import SwiftUI

@Observable
final class GlassLens {
    fileprivate struct Run: Identifiable {
        let id = UUID()
        weak var page: NSScrollView?
        let picture: PagePicture
        /// Those for the cover first.
        let cards: [(frame: CGRect, picture: CGImage)]
        let caption: CollectionCaption
        let targetX: CGFloat
        let isRaised: Bool
    }

    fileprivate var run: Run?

    /// Cards that leave the page do it now, from the start: the page is sharp again.
    static let cardsLeaveAt: TimeInterval = 1.0

    /// As on the collection's card: the newest pictures first.
    private static func ordered(_ assets: [AssetItem]) -> [AssetItem] {
        let newest = assets.sorted { $0.dateAdded > $1.dateAdded }
        return newest.filter(\.hasPicture) + newest.filter { !$0.hasPicture }
    }

    /// The cards that fly: those for the cover, then rather the ones on screen.
    private static func flying(_ assets: [AssetItem], in layout: VirtualMasonryLayout, visible: CGRect) -> [(asset: AssetItem, frame: CGRect)] {
        let all = ordered(assets).compactMap { asset in layout.frame(of: asset.id).map { (asset: asset, frame: $0) } }
        let rest = all.dropFirst(3)
        return Array((all.prefix(3) + rest.filter { $0.frame.intersects(visible) } + rest.filter { !$0.frame.intersects(visible) })
            .prefix(LensScene.maxCards))
    }

    /// Where a card starts, in the visible part of the page. One that is scrolled away waits just past the edge it
    /// went over: from its real place it would only flash by.
    private static func start(_ frame: CGRect, visible: CGRect) -> CGRect {
        var start = frame.offsetBy(dx: -visible.minX, dy: -visible.minY)
        let gap: CGFloat = 30
        if start.maxY <= 0 { start.origin.y = max(start.minY, -gap - start.height) }
        if start.minY >= visible.height { start.origin.y = min(start.minY, visible.height + gap) }
        return start
    }

    /// Loads the pictures of cards that are scrolled away, while the collection gets its name.
    static func prepare(_ assets: [AssetItem], in layout: VirtualMasonryLayout) {
        guard !MotionPreference.isReduced, let canvas = CardCanvasView.current else { return }
        let backing = canvas.window?.backingScaleFactor ?? 2
        for (asset, frame) in flying(assets, in: layout, visible: canvas.visibleRect) where asset.hasPicture {
            let path = asset.relativeFilePath
            Task { _ = await ImageCache.shared.thumbnail(for: path, maxSize: frame.width * backing) }
        }
    }

    /// Returns whether it plays: not with Reduce Motion or without a grid of cards.
    /// `count`: the saves in the collection afterwards.
    /// `targetX`: where in the bottom menu the pane drops, from its middle.
    /// `isRaised`: the filter pill is on screen and lifts the notice above it.
    @discardableResult
    func play(name: String, emoji: String?, assets: [AssetItem], count: Int, layout: VirtualMasonryLayout, targetX: CGFloat, isRaised: Bool) -> Bool {
        guard !MotionPreference.isReduced, LensRenderer.shared != nil,
              let canvas = CardCanvasView.current, let page = canvas.enclosingScrollView
        else { return false }
        let visible = canvas.visibleRect
        let cards = Self.flying(assets, in: layout, visible: visible).compactMap { asset, frame in
            canvas.picture(of: asset, size: frame.size).map { (frame: Self.start(frame, visible: visible), picture: $0) }
        }
        guard !cards.isEmpty, let picture = PagePicture(of: page) else { return false }
        run = Run(page: page, picture: picture, cards: cards,
                  caption: CollectionCaption(name: name, emoji: emoji, count: count), targetX: targetX, isRaised: isRaised)
        return true
    }
}

/// Lies over the page, below the bottom menu.
struct GlassLensOverlay: View {
    let lens: GlassLens

    var body: some View {
        if let run = lens.run {
            LensCanvas(run: run) { if lens.run?.id == run.id { lens.run = nil } }
                .id(run.id)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct LensCanvas: NSViewRepresentable {
    let run: GlassLens.Run
    let onEnd: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> LensView { LensView(run: run, isDark: colorScheme == .dark, onEnd: onEnd) }
    func updateNSView(_ view: LensView, context: Context) {}
    static func dismantleNSView(_ view: LensView, coordinator: ()) { view.stop() }
}

/// The line under the cover: like that of the collection's card.
private struct CollectionCaption {
    let name: String
    let emoji: String?
    let count: Int

    func draw(in size: CGSize, isDark: Bool) {
        func color(_ color: Color) -> NSColor {
            var resolved = NSColor(color)
            NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                resolved = NSColor(cgColor: resolved.cgColor) ?? resolved
            }
            return resolved
        }
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        let title = NSAttributedString(string: [emoji, name].compactMap { $0 }.joined(separator: " "), attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: color(MagpieTheme.floatingInk), .paragraphStyle: line,
        ])
        let number = NSAttributedString(string: "\(count)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: color(MagpieTheme.floatingMuted),
        ])
        let side = LensScene.padding + 2
        let numberWidth = ceil(number.size().width)
        let y = (size.height - title.size().height) / 2 + 2
        title.draw(with: CGRect(x: side, y: y, width: size.width - 2 * side - numberWidth - 8, height: title.size().height),
                   options: [.usesLineFragmentOrigin])
        number.draw(at: CGPoint(x: size.width - side - numberWidth, y: y))
    }
}

/// What is where at a moment.
private struct LensScene {
    /// As many as GlassLens.metal takes.
    static let maxCards = 8
    static let end: Double = 2.10

    static let padding: CGFloat = 10
    static let captionHeight: CGFloat = 34
    private static let cover = CGSize(width: 208, height: 156)
    static let pane = CGSize(width: cover.width + 2 * padding, height: cover.height + padding + captionHeight)

    /// `Params` in GlassLens.metal.
    struct Params {
        var viewSize: SIMD2<Float> = .zero
        var middle: SIMD2<Float> = .zero
        var size: SIMD2<Float> = .zero
        var cornerRadius: Float = 0
        var opacity: Float = 0
        var frost: Float = 0
        var scale: Float = 0
        var captionOpacity: Float = 0
        var captionHeight: Float = 0
        var defocus: Float = 0
        var pageOpacity: Float = 0
        var glow: Float = 0
        var target: SIMD2<Float> = .zero
        var targetGlow: Float = 0
        var isDark: Float = 0
        var pixelsPerPoint: Float = 0
        var cardCount: Int32 = 0
    }

    /// `Card` in GlassLens.metal.
    struct Card {
        var middle: SIMD2<Float>
        var size: SIMD2<Float>
        var pixels: SIMD2<Float>
        var opacity: Float
        var lift: Float
    }

    let cards: [(frame: CGRect, pixels: CGSize)]
    let slots: [CGRect]
    let viewSize: CGSize
    let targetX: CGFloat
    let isRaised: Bool

    init(cards: [(frame: CGRect, pixels: CGSize)], name: String, viewSize: CGSize, targetX: CGFloat, isRaised: Bool) {
        self.cards = cards
        self.viewSize = viewSize
        self.targetX = targetX
        self.isRaised = isRaised
        slots = CollectionMosaic.slots(count: cards.count, name: name, in: Self.cover)
    }

    /// Everything moves on one curve, except the drop.
    private static func glide(_ time: Double, _ start: Double, _ end: Double) -> Double {
        let t = min(max((time - start) / (end - start), 0), 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    private static let flight = 0.52

    /// When card `i` leaves; the last ones close together however many there are.
    private func departure(_ i: Int) -> Double { 0.10 + Double(i) * min(0.06, 0.28 / Double(max(cards.count, 1))) }

    private func mix(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * t }

    /// The Collections icon, or the middle of the menu when it shows something else.
    private var target: CGPoint {
        CGPoint(x: viewSize.width / 2 + targetX,
                y: viewSize.height - FloatingMetrics.bottomMargin - FloatingMetrics.height / 2)
    }

    private func pane(at time: Double) -> (middle: CGPoint, scale: CGFloat) {
        // Above the menu and the notice over it.
        let rest = CGPoint(x: viewSize.width / 2,
                           y: viewSize.height - FloatingMetrics.bottomMargin - FloatingMetrics.height - (isRaised ? 124 : 68) - Self.pane.height / 2)
        // Grows as the saves come in, breathes in once, then falls: slow at first.
        let grown = 0.34 + 0.30 * Self.glide(time, 0.04, 0.32) + 0.36 * Self.glide(time, 0.34, 0.90)
        let fall = min(max((time - 1.42) / 0.38, 0), 1)
        let dropped = fall * fall * (3 - 2 * fall) * (0.4 + 0.6 * fall)
        let anticipation = 0.03 * sin(.pi * Self.glide(time, 1.26, 1.50))
        return (CGPoint(x: mix(rest.x, target.x, Self.glide(time, 1.42, 1.80)), y: mix(rest.y, target.y, dropped)),
                mix(grown + anticipation, 0.12, dropped))
    }

    /// `sharpness`: 0 when the page below has moved and its picture may not show any more.
    func params(at time: Double, sharpness: Double, isDark: Bool, pixelsPerPoint: CGFloat) -> Params {
        let (middle, scale) = pane(at: time)
        let away = Self.glide(time, 0.02, 0.26) * (1 - Self.glide(time, 0.58, 0.96))
        let glow = cards.indices.reduce(0.0) { sum, i in
            let since = (time - departure(i) - Self.flight * 0.86) / 0.13
            return sum + exp(-since * since)
        }
        let arrived = (time - 1.80) / 0.12
        var params = Params()
        params.viewSize = SIMD2(Float(viewSize.width), Float(viewSize.height))
        params.middle = SIMD2(Float(middle.x), Float(middle.y))
        params.size = SIMD2(Float(Self.pane.width * scale), Float(Self.pane.height * scale))
        params.cornerRadius = Float((14 + 14 * (1 - Self.glide(time, 0.60, 0.98))) * scale)
        params.opacity = Float(Self.glide(time, 0.04, 0.24) * (1 - Self.glide(time, 1.70, 1.82)))
        params.frost = Float(1 - Self.glide(time, 0.70, 1.06))
        params.scale = Float(scale)
        params.captionOpacity = Float(Self.glide(time, 0.84, 1.08))
        params.captionHeight = Float(Self.captionHeight)
        params.defocus = Float(9 * away)
        params.pageOpacity = Float(min(away * 8, 1) * sharpness)
        params.glow = Float(min(glow, 1.2))
        params.target = SIMD2(Float(target.x), Float(target.y))
        params.targetGlow = Float(0.75 * exp(-arrived * arrived * (arrived < 0 ? 4 : 0.5)))
        params.isDark = isDark ? 1 : 0
        params.pixelsPerPoint = Float(pixelsPerPoint)
        params.cardCount = Int32(cards.count)
        return params
    }

    func cards(at time: Double) -> [Card] {
        let (middle, scale) = pane(at: time)
        let corner = CGPoint(x: middle.x - Self.pane.width / 2 * scale, y: middle.y - Self.pane.height / 2 * scale)
        let gone = Self.glide(time, 1.70, 1.82)
        return cards.indices.map { i in
            let (frame, pixels) = cards[i]
            let start = departure(i)
            let flown = Self.glide(time, start, start + Self.flight)
            let isCover = i < slots.count
            // Those that are not on the cover go under it.
            let slot = isCover ? slots[i] : CGRect(origin: .zero, size: Self.cover).insetBy(dx: 40, dy: 30)
            let place = CGRect(x: corner.x + (Self.padding + slot.minX) * scale, y: corner.y + (Self.padding + slot.minY) * scale,
                               width: slot.width * scale, height: slot.height * scale)
            // Up a little first, then in a shallow arc.
            let up = Self.glide(time, 0, 0.14 + start * 0.5)
            let arc = sin(.pi * flown) * min(abs(place.midX - frame.midX) * 0.12, 46)
            let size = 1 + 0.03 * up * (1 - flown)
            return Card(
                middle: SIMD2(Float(mix(frame.midX, place.midX, flown)), Float(mix(frame.midY, place.midY, flown) - arc - 4 * up * (1 - flown))),
                size: SIMD2(Float(mix(frame.width, place.width, flown) * size), Float(mix(frame.height, place.height, flown) * size)),
                pixels: SIMD2(Float(pixels.width), Float(pixels.height)),
                opacity: Float((isCover ? 1 : 1 - Self.glide(time, start + Self.flight * 0.7, start + Self.flight)) * (1 - gone) * min(time / 0.04, 1)),
                lift: Float(up * (1 - Self.glide(time, start + Self.flight * 0.5, start + Self.flight * 0.9)))
            )
        }
        // The cover lies on top.
        .reversed()
    }
}

private final class LensView: NSView {
    private let run: GlassLens.Run
    private let isDark: Bool
    private let onEnd: () -> Void
    private let metalLayer = CAMetalLayer()
    private var textures: [MTLTexture] = []
    private var scene: LensScene?
    private let scrolled: CGFloat?
    private var link: CADisplayLink?
    private var time: CFTimeInterval = 0
    private var lastTimestamp: CFTimeInterval?
    private var sharpness: Double = 1

    init(run: GlassLens.Run, isDark: Bool, onEnd: @escaping () -> Void) {
        self.run = run
        self.isDark = isDark
        self.onEnd = onEnd
        scrolled = run.page?.documentVisibleRect.minY
        super.init(frame: .zero)
        wantsLayer = true
        metalLayer.device = LensRenderer.shared?.base.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = false
        metalLayer.colorspace = run.picture.image.colorSpace
        metalLayer.drawableSize = CGSize(width: run.picture.image.width, height: run.picture.image.height)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func makeBackingLayer() -> CALayer { metalLayer }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, link == nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        guard bounds.width > 0 else { return }
        if scene == nil, !prepare() { return finish() }
        // A long frame holds the movement instead of skipping ahead.
        let passed = lastTimestamp.map { min(link.timestamp - $0, 1.0 / 30.0) } ?? 0
        lastTimestamp = link.timestamp
        time += passed
        // The picture no longer shows what lies below: the page comes back, the cards fly on.
        let hasMoved = run.page?.window == nil || run.page?.documentVisibleRect.minY != scrolled || run.page?.bounds.size != bounds.size
        if hasMoved || sharpness < 1 { sharpness = max(sharpness - passed / 0.10, 0) }
        render()
        if time >= LensScene.end { finish() }
    }

    private func finish() {
        stop()
        onEnd()
    }

    private func prepare() -> Bool {
        guard let renderer = LensRenderer.shared, let space = run.picture.image.colorSpace else { return false }
        let scale = metalLayer.drawableSize.width / bounds.width
        var pictures: [(CGRect, MTLTexture)] = []
        for card in run.cards {
            guard let texture = renderer.texture(of: card.picture, space: space) else { continue }
            pictures.append((card.frame, texture))
        }
        let captionSize = CGSize(width: LensScene.pane.width, height: LensScene.captionHeight)
        guard !pictures.isEmpty,
              let page = renderer.base.texture(of: run.picture.image),
              let levels = BlurLevels(renderer.base, of: page, scale: scale),
              let caption = renderer.texture(size: captionSize, scale: scale, space: space, draw: { run.caption.draw(in: captionSize, isDark: isDark) }),
              let commands = renderer.base.queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder()
        else { return false }
        for texture in pictures.map(\.1) + [caption] { blit.generateMipmaps(for: texture) }
        blit.endEncoding()
        levels.encode(into: commands)
        commands.commit()
        // Drawn from the back: the same order as `LensScene.cards`. Every place needs a texture.
        let drawn = Array(pictures.map(\.1).reversed())
        let rest = Array(repeating: drawn[0], count: LensScene.maxCards - drawn.count)
        textures = levels.textures + drawn + rest + [caption]
        scene = LensScene(cards: pictures.map { ($0.0, CGSize(width: $0.1.width, height: $0.1.height)) },
                          name: run.caption.name, viewSize: bounds.size, targetX: run.targetX, isRaised: run.isRaised)
        return true
    }

    private func render() {
        guard let renderer = LensRenderer.shared, let scene,
              let drawable = metalLayer.nextDrawable(),
              let commands = renderer.base.queue.makeCommandBuffer()
        else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var params = scene.params(at: time, sharpness: sharpness, isDark: isDark,
                                  pixelsPerPoint: metalLayer.drawableSize.width / bounds.width)
        var cards = scene.cards(at: time)
        encoder.setRenderPipelineState(renderer.pipeline)
        encoder.setVertexBytes(&params, length: MemoryLayout<LensScene.Params>.stride, index: 0)
        encoder.setFragmentBytes(&params, length: MemoryLayout<LensScene.Params>.stride, index: 0)
        encoder.setFragmentBytes(&cards, length: MemoryLayout<LensScene.Card>.stride * cards.count, index: 1)
        encoder.setFragmentTextures(textures, range: 0..<textures.count)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }
}

/// Metal objects, built once.
final class LensRenderer {
    static let shared = LensRenderer()

    fileprivate let base: BirthRenderer
    fileprivate let pipeline: MTLRenderPipelineState

    private init?() {
        guard let base = BirthRenderer.shared, let library = base.device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "lens::lensVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "lens::lensFragment")
        // One sheet on a clear layer: no blending.
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? base.device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.base = base
        self.pipeline = pipeline
    }

    /// A card's thumbnail, no larger than it is needed.
    fileprivate func texture(of picture: CGImage, space: CGColorSpace) -> MTLTexture? {
        let part = min(900 / CGFloat(max(picture.width, picture.height)), 1)
        let size = CGSize(width: max((CGFloat(picture.width) * part).rounded(), 1), height: max((CGFloat(picture.height) * part).rounded(), 1))
        return texture(size: size, scale: 1, space: space) {
            NSGraphicsContext.current?.cgContext.draw(picture, in: CGRect(origin: .zero, size: size))
        }
    }

    fileprivate func texture(size: CGSize, scale: CGFloat, space: CGColorSpace, draw: () -> Void) -> MTLTexture? {
        guard let context = CGContext(
            data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()),
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().flatMap { base.texture(of: $0, mipmapped: true) }
    }
}
