//
//  CutoutMelt.swift
//  Magpie
//
//  The moment the background goes: it melts into fog and drifts off, while the
//  subject rises a little and settles again (CutoutMelt.metal draws all but the
//  subject). The layer lies between the new background and the subject and
//  removes itself at the end.
//

import AppKit
import MetalPerformanceShaders
import QuartzCore

/// What the effect is made of, prepared off the main thread. BGRA, 8 bits.
nonisolated struct CutoutMeltPictures: Sendable {
    let width: Int
    let height: Int
    let whole: Data
    /// With a hole where the subject is, so its colors do not run into the blur.
    let background: Data
    let colorSpace: CGColorSpace
}

final class CutoutMelt: NSObject {
    static let duration = 1.8

    /// How far the subject is lifted, 0...1.
    static func lift(at time: Double) -> Double {
        glide(time, 0.1, 0.8) * (1 - glide(time, 0.8, duration))
    }

    private static func glide(_ time: Double, _ start: Double, _ end: Double) -> Double {
        let t = min(max((time - start) / (end - start), 0), 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    /// For the subject's own layer.
    static var rise: CAAnimation {
        let rise = CAKeyframeAnimation(keyPath: "transform.scale")
        rise.values = (0...60).map { 1 + 0.018 * lift(at: duration * Double($0) / 60) }
        rise.duration = duration
        return rise
    }

    let layer = CAMetalLayer()

    private struct Params {
        var size: SIMD2<Float>
        var time: Float
        var isDark: Float
        var lift: Float
    }

    private let renderer: CutoutMeltRenderer
    private let textures: [MTLTexture]
    private let size: CGSize
    private let isDark: Bool
    private let onEnd: () -> Void
    private var link: CADisplayLink?
    private var time: CFTimeInterval = 0
    private var last: CFTimeInterval?

    /// `size`: of the picture on screen, in points.
    init?(_ pictures: CutoutMeltPictures, size: CGSize, isDark: Bool, onEnd: @escaping () -> Void) {
        guard let renderer = CutoutMeltRenderer.shared, size.width > 0,
              let whole = renderer.texture(pictures.whole, of: pictures),
              let background = renderer.texture(pictures.background, of: pictures),
              let levels = BlurLevels(renderer.base, of: background, scale: CGFloat(pictures.width) / size.width),
              let commands = renderer.base.queue.makeCommandBuffer() else { return nil }
        levels.encode(into: commands)
        commands.commit()
        self.renderer = renderer
        self.size = size
        self.isDark = isDark
        self.onEnd = onEnd
        textures = [whole] + levels.textures
        super.init()
        layer.device = renderer.base.device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = pictures.colorSpace
        layer.isOpaque = false
        layer.drawableSize = CGSize(width: pictures.width, height: pictures.height)
        // The first frame comes up together with the layers around it.
        layer.presentsWithTransaction = true
    }

    func start(in view: NSView) {
        render()
        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        layer.removeFromSuperlayer()
    }

    @objc private func step(_ link: CADisplayLink) {
        // A long frame holds the movement instead of skipping ahead.
        time += last.map { min(link.timestamp - $0, 1.0 / 30.0) } ?? 0
        last = link.timestamp
        guard time < Self.duration else {
            stop()
            return onEnd()
        }
        render()
    }

    private func render() {
        guard let drawable = layer.nextDrawable(), let commands = renderer.base.queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var params = Params(size: SIMD2(Float(size.width), Float(size.height)), time: Float(time), isDark: isDark ? 1 : 0,
                            lift: Float(Self.lift(at: time)))
        encoder.setRenderPipelineState(renderer.pipeline)
        encoder.setVertexBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.setFragmentTextures(textures, range: 0..<textures.count)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilScheduled()
        drawable.present()
    }
}

/// Metal objects, built once.
private final class CutoutMeltRenderer {
    static let shared = CutoutMeltRenderer()

    let base: BirthRenderer
    let pipeline: MTLRenderPipelineState

    private init?() {
        guard let base = BirthRenderer.shared, let library = base.device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "cutout::meltVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "cutout::meltFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? base.device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.base = base
        self.pipeline = pipeline
    }

    func texture(_ bytes: Data, of pictures: CutoutMeltPictures) -> MTLTexture? {
        guard let texture = base.texture(width: pictures.width, height: pictures.height) else { return nil }
        bytes.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            texture.replace(region: MTLRegionMake2D(0, 0, pictures.width, pictures.height), mipmapLevel: 0,
                            withBytes: bytes.baseAddress!, bytesPerRow: pictures.width * 4)
        }
        return texture
    }
}
