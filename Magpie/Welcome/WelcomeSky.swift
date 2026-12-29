//
//  WelcomeSky.swift
//  Magpie
//
//  Draws the sky behind the welcome screen (WelcomeSky.metal) and keeps its
//  clock: the hour, the mist at the start, the writing, and the way out.
//

import MetalKit
import SwiftUI

/// The curve of the way out: the sky here and the library below it (WelcomeView)
/// follow the same one, or the two would drift apart.
struct WelcomeGlide: CustomAnimation {
    static let duration = 2.1

    static func progress(_ time: Double) -> Double {
        let t = pow(min(max(time / duration, 0), 1), 0.86)
        return t * t * t * (t * (6 * t - 15) + 10)
    }

    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        time >= Self.duration ? nil : value.scaled(by: Self.progress(time))
    }
}

struct WelcomeSky: NSViewRepresentable {
    let welcome: Welcome
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> WelcomeSkyView { WelcomeSkyView(welcome: welcome, isDark: colorScheme == .dark) }

    func updateNSView(_ view: WelcomeSkyView, context: Context) {
        view.show(step: welcome.step, isDark: welcome.nextIsDark ?? (colorScheme == .dark), isLeaving: welcome.isLeaving)
    }

    static func dismantleNSView(_ view: WelcomeSkyView, coordinator: ()) { view.stop() }
}

/// `Params` in WelcomeSky.metal.
private nonisolated struct Params {
    var viewSize: SIMD2<Float>
    var cover: SIMD2<Float>
    var anchor: SIMD2<Float>
    var look: SIMD2<Float>
    var sunAt: SIMD2<Float>
    var time: Float
    var day: Float
    var night: Float
    var fog: Float
    var rise: Float
    var gone: Float
    var travel: Float
    var penScale: Float
    var isDark: Float
}

/// `Pen` in WelcomeSky.metal.
private nonisolated struct Pen { var time: Float, start: Float, length: Float, leaves: Float }

final class WelcomeSkyView: NSView {
    /// A number on its way to another one.
    private struct Glide {
        var from: Double, to: Double
        var start = 0.0, duration = 0.0
        var curve: (Double) -> Double = { $0 }

        init(_ value: Double) { from = value; to = value }

        func value(at time: Double) -> Double {
            guard duration > 0 else { return to }
            return from + (to - from) * curve(min(max((time - start) / duration, 0), 1))
        }

        mutating func go(to target: Double, in seconds: Double, at time: Double, curve: @escaping (Double) -> Double) {
            guard target != to else { return }
            from = value(at: time)
            (to, start, duration, self.curve) = (target, time, seconds, curve)
        }
    }

    private static let out: (Double) -> Double = { 1 - pow(1 - $0, 3) }
    private static let soft: (Double) -> Double = { 0.5 - 0.5 * cos(.pi * $0) }
    /// The size the picture was composed at.
    private static let scene = CGSize(width: 1328, height: 860)
    /// When the wind takes the writing, and when the first page comes.
    private static let writingLeaves = 4.35
    private static let introEnd = 5.15

    private let welcome: Welcome
    private let metalLayer = CAMetalLayer()
    private var link: CADisplayLink?
    private var renderer: WelcomeRenderer?
    private var sky: MTLTexture?

    private var time = 0.0
    private var lastTimestamp: CFTimeInterval?
    private var skippedAt: Double?
    private var leftAt: Double?
    private var look = SIMD2<Double>(0, 0)
    private var day = Glide(0), night: Glide, fog = Glide(1), rise = Glide(0)
    private var step: Int?
    private var isStill: Bool { MotionPreference.isReduced }

    init(welcome: Welcome, isDark: Bool) {
        self.welcome = welcome
        night = Glide(isDark ? 1 : 0)
        super.init(frame: .zero)
        wantsLayer = true
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.isOpaque = false
        // The page's own colour until there is a sky.
        layer?.addSublayer(metalLayer)
        Task {
            let made = await Task.detached(priority: .userInitiated) { WelcomeRenderer() }.value
            guard let made else { return welcome.skyFailed() }
            renderer = made
            metalLayer.device = made.device
            fog.go(to: 0, in: 2, at: time + 0.1, curve: Self.out)
            rise.go(to: 1, in: 3.2, at: time, curve: Self.out)
            if isStill { (fog, rise) = (Glide(0), Glide(1)) }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The sky lies over the library, whose cards must not be clicked.
    override func hitTest(_ point: NSPoint) -> NSView? { welcome.isLeaving ? nil : super.hitTest(point) }
    override func mouseDown(with event: NSEvent) { if welcome.step == nil { welcome.endIntro() } }
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, link == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        // Clouds are slow: nobody sees more, and it saves the battery.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    func show(step: Int?, isDark: Bool, isLeaving: Bool) {
        night.go(to: isDark ? 1 : 0, in: isStill ? 0.01 : 1.6, at: time, curve: Self.soft)
        if let step, step != self.step {
            if self.step == nil, time < Self.writingLeaves { skippedAt = time }
            self.step = step
            day.go(to: [0, 0.62, 1][min(step, 2)], in: isStill ? 0.01 : 3, at: time, curve: Self.soft)
            fog.go(to: 0, in: 0.8, at: time, curve: Self.out)
        }
        if isLeaving, leftAt == nil { leftAt = time }
    }

    @objc private func tick(_ link: CADisplayLink) {
        // A long frame holds the sky instead of skipping ahead, but not on the way out:
        // the library keeps the real time.
        let passed = lastTimestamp.map { link.timestamp - $0 } ?? 0
        lastTimestamp = link.timestamp
        guard renderer != nil else { return }
        time += leftAt == nil ? min(passed, 1.0 / 20) : passed
        if welcome.step == nil, time > Self.introEnd || isStill { welcome.endIntro() }
        if !isStill { followPointer() }
        render()
    }

    private func followPointer() {
        var aim = SIMD2<Double>(0, 0)
        if let window, window.isKeyWindow {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if bounds.contains(point) { aim = SIMD2(0.5 - point.x / bounds.width, point.y / bounds.height - 0.5) }
        }
        look += (aim - look) * 0.05
    }

    private func render() {
        guard let renderer, bounds.width > 1, bounds.height > 1 else { return }
        let scale = window?.backingScaleFactor ?? 2
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if metalLayer.frame != bounds || metalLayer.drawableSize != size {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.frame = bounds
            metalLayer.contentsScale = scale
            metalLayer.drawableSize = size
            CATransaction.commit()
        }
        // Clouds are soft: they need fewer pixels than the window has.
        let points = bounds.width * bounds.height
        let detail = min(1.2, (1_900_000 / points).squareRoot())
        let (width, height) = (Int(bounds.width * detail), Int(bounds.height * detail))
        if sky?.width != width || sky?.height != height { sky = renderer.target(width: width, height: height) }
        guard let sky, let commands = renderer.queue.makeCommandBuffer() else { return }

        let wide = (bounds.width / bounds.height) / (Self.scene.width / Self.scene.height)
        let cover = wide > 1 ? CGSize(width: 1, height: 1 / wide) : CGSize(width: wide, height: 1)
        let writing = 760 / (Self.scene.width * cover.width)
        let day = day.value(at: time)
        let gone = leftAt.map { WelcomeGlide.progress(time - $0) } ?? 0
        var params = Params(
            viewSize: SIMD2(Float(bounds.width), Float(bounds.height)), cover: SIMD2(Float(cover.width), Float(cover.height)),
            anchor: SIMD2(0.5, 0.62), look: SIMD2(Float(look.x), Float(look.y)),
            // It hardly moves: a little lower while its light comes up.
            sunAt: SIMD2(0.150, Float(0.545 - (1 - day) * 0.20)),
            time: Float(time + 20), day: Float(day), night: Float(night.value(at: time)), fog: Float(fog.value(at: time)),
            rise: Float(rise.value(at: time)), gone: Float(gone), travel: Float(Welcome.travel(height: bounds.height)),
            penScale: Float(max(1, writing / 0.78)), isDark: 0
        )
        let pen = Pen(time: isStill ? 100 : Float(time), start: 0.95, length: 2.75, leaves: Float(skippedAt ?? Self.writingLeaves))
        if gone < 1 { renderer.draw(&params, pen, into: sky, needsBlur: gone > 0, commands) }
        guard let drawable = metalLayer.nextDrawable() else { return commands.commit() }
        renderer.drawPage(&params, sky, into: drawable.texture, commands)
        commands.present(drawable)
        commands.commit()
    }
}

/// Metal objects and pictures. Made off the main thread: the pictures take a moment to decode.
private nonisolated final class WelcomeRenderer: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let skyPipeline: MTLRenderPipelineState
    private let puffPipeline: MTLRenderPipelineState
    private let pagePipeline: MTLRenderPipelineState
    private let plates: [MTLTexture]
    private let vapor: MTLTexture
    private let puffs: MTLBuffer
    private let puffCount: Int

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary()
        else { return nil }
        self.device = device
        self.queue = queue

        func pipeline(_ vertex: String, _ fragment: String, _ format: MTLPixelFormat = .bgra8Unorm, adds: Bool = false) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "welcome::" + vertex)
            descriptor.fragmentFunction = library.makeFunction(name: "welcome::" + fragment)
            let target = descriptor.colorAttachments[0]!
            target.pixelFormat = format
            if adds {
                target.isBlendingEnabled = true
                (target.sourceRGBBlendFactor, target.destinationRGBBlendFactor) = (.one, .one)
            }
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let sky = pipeline("screenVertex", "skyFragment"), let page = pipeline("screenVertex", "pageFragment"),
              let puff = pipeline("puffVertex", "puffFragment", .r8Unorm, adds: true)
        else { return nil }
        (skyPipeline, pagePipeline, puffPipeline) = (sky, page, puff)

        plates = ["far", "big", "sea", "near", "stars"].compactMap { Self.picture("Sky-" + $0, device) }
        let vaporSize = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 664, height: 430, mipmapped: false)
        vaporSize.usage = [.renderTarget, .shaderRead]
        vaporSize.storageMode = .private
        guard plates.count == 5, let vapor = device.makeTexture(descriptor: vaporSize),
              // Position, birth, size and phase of each puff along the pen's line: five floats.
              let url = Bundle.main.url(forResource: "Sky-pen", withExtension: "dat"), let data = try? Data(contentsOf: url), !data.isEmpty,
              let puffs = data.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: data.count) })
        else { return nil }
        self.vapor = vapor
        self.puffs = puffs
        puffCount = data.count / 20
    }

    private static func picture(_ name: String, _ device: MTLDevice) -> MTLTexture? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "webp"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              // The numbers in it are light, not colours: into its own space nothing is converted.
              let space = image.colorSpace,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: image.width, height: image.height, mipmapped: false)
        guard let bytes = context.data, let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: image.width * 4)
        return texture
    }

    func target(width: Int, height: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: true)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    private func pass(_ texture: MTLTexture, _ commands: MTLCommandBuffer) -> MTLRenderCommandEncoder? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        return commands.makeRenderCommandEncoder(descriptor: pass)
    }

    func draw(_ params: inout Params, _ pen: Pen, into sky: MTLTexture, needsBlur: Bool, _ commands: MTLCommandBuffer) {
        var pen = pen
        if let encoder = pass(vapor, commands) {
            encoder.setRenderPipelineState(puffPipeline)
            encoder.setVertexBuffer(puffs, offset: 0, index: 0)
            encoder.setVertexBytes(&pen, length: MemoryLayout<Pen>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: puffCount)
            encoder.endEncoding()
        }
        if let encoder = pass(sky, commands) {
            encoder.setRenderPipelineState(skyPipeline)
            encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
            encoder.setFragmentTextures(plates + [vapor], range: 0..<6)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        if needsBlur, let encoder = commands.makeBlitCommandEncoder() {
            encoder.generateMipmaps(for: sky)
            encoder.endEncoding()
        }
    }

    func drawPage(_ params: inout Params, _ sky: MTLTexture, into target: MTLTexture, _ commands: MTLCommandBuffer) {
        guard let encoder = pass(target, commands) else { return }
        encoder.setRenderPipelineState(pagePipeline)
        encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.setFragmentTexture(sky, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
