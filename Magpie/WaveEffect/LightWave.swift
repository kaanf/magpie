//
//  LightWave.swift
//  Magpie
//
//  Saves went into a new collection while the library stays open: a wave of
//  light leaves the bottom menu, lights up the saves and returns to the menu.
//  The drawing is in LightWave.metal, from a picture of the page; the page
//  below stays live. When it scrolls or changes size, the wave fades at once.
//

import MetalKit
import SwiftUI

@Observable
final class LightWave {
    fileprivate struct Run: Identifiable {
        let id = UUID()
        weak var page: NSScrollView?
        let picture: PagePicture
        let cards: [CGRect]
        let cardsLeave: Bool
    }

    fileprivate var run: Run?

    /// Cards that leave the page do it now, from the start of the wave.
    static let cardsLeaveAt: TimeInterval = 1.0

    /// Returns whether it plays: not with Reduce Motion or without a grid on screen.
    /// `cardsLeave`: over by `cardsLeaveAt`, because the page then changes below it.
    @discardableResult
    func play(over assets: [AssetItem], cardsLeave: Bool = false) -> Bool {
        guard !MotionPreference.isReduced, WaveRenderer.shared != nil,
              let canvas = CardCanvasView.current, let page = canvas.enclosingScrollView
        else { return false }
        let cards = canvas.visibleFrames(of: Set(assets.map(\.id)))
        guard let picture = PagePicture(of: page) else { return false }
        run = Run(page: page, picture: picture, cards: Array(cards.prefix(WaveView.maxCards)), cardsLeave: cardsLeave)
        return true
    }
}

/// Lies over the page, below the bottom menu.
struct LightWaveOverlay: View {
    let wave: LightWave

    var body: some View {
        if let run = wave.run {
            WaveCanvas(run: run) { if wave.run?.id == run.id { wave.run = nil } }
                .id(run.id)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct WaveCanvas: NSViewRepresentable {
    let run: LightWave.Run
    let onEnd: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> WaveView { WaveView(run: run, isDark: colorScheme == .dark, onEnd: onEnd) }
    func updateNSView(_ view: WaveView, context: Context) {}
    static func dismantleNSView(_ view: WaveView, coordinator: ()) { view.stop() }
}

private final class WaveView: NSView {
    static let maxCards = 24
    /// The last movement in LightWave.metal.
    private static let end: CFTimeInterval = 1.40

    /// `Params` in LightWave.metal.
    private struct Params {
        var viewSize: SIMD2<Float>
        var origin: SIMD2<Float>
        var reach: Float
        var time: Float
        var isDark: Float
        var cornerRadius: Float
        var strength: Float
        var echoes: Float
        var cardCount: Int32
    }

    /// `Card` in LightWave.metal.
    private struct Card {
        var origin: SIMD2<Float>
        var size: SIMD2<Float>
        var hit: Float
        var padding: Float = 0
    }

    private let run: LightWave.Run
    private let isDark: Bool
    private let onEnd: () -> Void
    private let metalLayer = CAMetalLayer()
    private let texture: MTLTexture?
    private let scrolled: CGFloat?
    private var link: CADisplayLink?
    private var time: CFTimeInterval = 0
    private var lastTimestamp: CFTimeInterval?
    private var strength: CFTimeInterval = 1
    private let started = CACurrentMediaTime()

    init(run: LightWave.Run, isDark: Bool, onEnd: @escaping () -> Void) {
        self.run = run
        self.isDark = isDark
        self.onEnd = onEnd
        texture = WaveRenderer.shared?.texture(of: run.picture.image)
        scrolled = run.page?.documentVisibleRect.minY
        super.init(frame: .zero)
        wantsLayer = true
        metalLayer.device = WaveRenderer.shared?.base.device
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
        // A long frame holds the movement instead of skipping ahead.
        let passed = lastTimestamp.map { min(link.timestamp - $0, 1.0 / 30.0) } ?? 0
        lastTimestamp = link.timestamp
        time += passed
        // The picture no longer shows what lies below.
        let hasMoved = run.page?.window == nil || run.page?.documentVisibleRect.minY != scrolled || run.page?.bounds.size != bounds.size
        // By the clock, like the change of the page itself.
        let isLeaving = run.cardsLeave && CACurrentMediaTime() - started > LightWave.cardsLeaveAt - 0.16
        if isLeaving { strength -= passed / 0.14 } else if hasMoved || strength < 1 { strength -= passed / 0.08 }
        render()
        if time >= Self.end || strength <= 0 {
            stop()
            onEnd()
        }
    }

    private func render() {
        guard let renderer = WaveRenderer.shared, let texture, bounds.width > 0,
              let drawable = metalLayer.nextDrawable(),
              let commands = renderer.base.queue.makeCommandBuffer()
        else { return }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }

        let origin = CGPoint(x: bounds.midX, y: bounds.height - FloatingMetrics.bottomMargin - FloatingMetrics.height / 2)
        let reach = hypot(origin.x, origin.y)
        var cards = run.cards.map { frame in
            Card(origin: SIMD2(Float(frame.minX), Float(frame.minY)), size: SIMD2(Float(frame.width), Float(frame.height)),
                 hit: Float(Self.hit(distance: hypot(frame.midX - origin.x, frame.midY - origin.y), reach: reach)))
        }
        var params = Params(
            viewSize: SIMD2(Float(bounds.width), Float(bounds.height)), origin: SIMD2(Float(origin.x), Float(origin.y)),
            reach: Float(reach), time: Float(time), isDark: isDark ? 1 : 0, cornerRadius: Float(CardStyle.radius),
            strength: Float(max(strength, 0)), echoes: run.cardsLeave ? 0 : 1, cardCount: Int32(cards.count)
        )
        // Never empty: Metal wants something in the buffer.
        if cards.isEmpty { cards.append(Card(origin: .zero, size: .zero, hit: 0)) }
        encoder.setRenderPipelineState(renderer.pipeline)
        encoder.setVertexBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.setFragmentBytes(&cards, length: MemoryLayout<Card>.stride * cards.count, index: 1)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    /// When the front in LightWave.metal gets this far.
    private static func hit(distance: CGFloat, reach: CGFloat) -> Double {
        1.15 * (1 - pow(1 - min(distance / (reach + 160), 1), 1 / 1.7))
    }
}

/// Metal objects, built once.
final class WaveRenderer {
    static let shared = WaveRenderer()

    fileprivate let base: BirthRenderer
    fileprivate let pipeline: MTLRenderPipelineState

    private init?() {
        guard let base = BirthRenderer.shared, let library = base.device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "wave::waveVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "wave::waveFragment")
        // One sheet on a clear layer: no blending.
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? base.device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.base = base
        self.pipeline = pipeline
    }

    fileprivate func texture(of picture: CGImage) -> MTLTexture? {
        guard let texture = base.texture(of: picture, mipmapped: true),
              let commands = base.queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder()
        else { return nil }
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        commands.commit()
        return texture
    }
}
