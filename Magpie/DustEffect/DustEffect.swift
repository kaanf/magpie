//
//  DustEffect.swift
//  Magpie
//
//  Deleted cards crumble into dust instead of just fading: one save, a whole
//  selection, or a collection.
//
//  How it works:
//  1. The moment before the cards leave the page, `DustEffect.picture` takes
//     their pictures from it (`CardCanvasView.dustCards` in the library).
//  2. `DustEffect.crumble` lays a transparent Metal overlay over the page
//     (`DustOverlay`) and plays the pictures as grains (one per point, larger ones when many
//     cards go at once), simulated on the GPU: DustEffectShaders.metal
//     (grains), DustFluidSimulation.swift + DustFluidShaders.metal (the air
//     that carries them). The cards themselves leave the page at once; the
//     overlay goes away when the last grain fades (~2.5 s).
//
//  Skipped with Reduce Motion, or if Metal is unavailable: the cards then
//  simply disappear.
//

import AppKit
import Metal
import MetalKit
import QuartzCore
import SwiftUI

// MARK: - Card frame of the hovered card

/// Window frames (SwiftUI `.global`, top-left origin) of hovered cards.
/// Plain storage, not observed: writing to it never re-renders anything.
enum CardFrameTracker {
    static var frames: [UUID: CGRect] = [:]
}

// MARK: - Effect entry point

final class DustEffect {
    static let shared = DustEffect()

    /// A card as it is on screen now.
    struct Card {
        let image: CGImage
        /// In the window (AppKit's coordinates).
        let rect: CGRect
    }

    /// How much later the last of many cards starts than the first.
    private static let spread: CGFloat = 0.35

    /// From the start of the dust until hardly a grain is left.
    static let settles = Duration.milliseconds(1400)

    private var overlay: DustOverlayView?
    /// Where the dust is drawn: over the page, below the bottom menu.
    fileprivate(set) weak var host: NSView?

    var isEnabled: Bool { MotionPreference.dustEnabled && DustRenderer.shared != nil }

    #if DEBUG
    /// Visual check without deleting anything: `--args -debugDust YES` crumbles
    /// a fixed area of the window a few seconds after launch.
    func debugDissolve(rect: CGRect) {
        guard let window = NSApp.mainWindow ?? NSApp.keyWindow, let content = window.contentView else { return }
        let area = content.isFlipped ? rect : CGRect(x: rect.minX, y: content.bounds.height - rect.maxY, width: rect.width, height: rect.height)
        crumble(Self.pictures(of: [area], in: content, radius: CardStyle.radius))
    }
    #endif

    /// Plays the dust of `cards`. With several the wind takes them one after
    /// another, from the top right as within each card.
    func crumble(_ cards: [Card]) {
        guard isEnabled, !cards.isEmpty, let host, host.window != nil else { return }

        let view: DustOverlayView
        if let overlay, overlay.superview === host {
            view = overlay
        } else {
            overlay?.removeFromSuperview()
            view = DustOverlayView(frame: host.bounds)
            view.autoresizingMask = [.width, .height]
            host.addSubview(view)
            view.onEmpty = { [weak self, weak view] in
                view?.removeFromSuperview()
                if self?.overlay === view { self?.overlay = nil }
            }
            overlay = view
        }

        // The slant of the front in DustEffectShaders.metal.
        let ways = cards.map { -0.68 * $0.rect.midX - 0.32 * $0.rect.midY }
        let first = ways.min() ?? 0, length = max((ways.max() ?? 0) - first, 1)
        view.add(zip(cards, ways).map { card, way in
            (card.image, view.convert(card.rect, from: nil), cards.count == 1 ? 0 : Float(Self.spread * (way - first) / length))
        })
    }

    /// An image shown at `full`, cut to `visible` (both in the window, y up).
    static func picture(of image: CGImage, at full: CGRect, within visible: CGRect, radius: CGFloat, scale: CGFloat) -> Card? {
        let part = full.intersection(visible)
        guard part.width >= 1, part.height >= 1, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: Int(part.width * scale), height: Int(part.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .medium
        let rect = full.offsetBy(dx: -part.minX, dy: -part.minY)
        let corner = min(radius, rect.width / 2, rect.height / 2)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.clip()
        context.draw(image, in: rect)
        return context.makeImage().map { Card(image: $0, rect: part) }
    }

    /// What `view` shows at `frames` (in its coordinates), with rounded corners
    /// cut out. Only the part in view of a card that is partly scrolled away.
    static func pictures(of frames: [CGRect], in view: NSView, radius: CGFloat) -> [Card] {
        let visible = view.visibleRect
        let shown = frames.filter { !$0.intersection(visible).isEmpty }
        guard let first = shown.first else { return [] }
        // One picture for all of them: drawing the view is what takes time.
        let area = shown.dropFirst().reduce(first) { $0.union($1) }.intersection(visible).integral
        guard let rep = view.bitmapImageRepForCachingDisplay(in: area) else { return [] }
        view.cacheDisplay(in: area, to: rep)
        guard let whole = rep.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        let scale = CGFloat(whole.width) / area.width

        return shown.compactMap { frame in
            let part = frame.intersection(area)
            // In pixels of `whole`, whose origin is at the top left.
            func pixels(_ rect: CGRect) -> CGRect {
                CGRect(x: (rect.minX - area.minX) * scale, y: (view.isFlipped ? rect.minY - area.minY : area.maxY - rect.maxY) * scale,
                       width: rect.width * scale, height: rect.height * scale)
            }
            let crop = pixels(part).integral.intersection(CGRect(x: 0, y: 0, width: whole.width, height: whole.height))
            guard crop.width >= 1, crop.height >= 1, let raw = whole.cropping(to: crop),
                  let context = CGContext(
                    data: nil, width: raw.width, height: raw.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                  )
            else { return nil }
            let full = pixels(frame)
            context.addPath(CGPath(
                roundedRect: CGRect(x: full.minX - crop.minX, y: crop.maxY - full.maxY, width: full.width, height: full.height),
                cornerWidth: min(radius * scale, full.width / 2), cornerHeight: min(radius * scale, full.height / 2), transform: nil))
            context.clip()
            context.draw(raw, in: CGRect(x: 0, y: 0, width: raw.width, height: raw.height))
            guard let image = context.makeImage() else { return nil }
            return Card(image: image, rect: view.convert(part, to: nil))
        }
    }
}

// MARK: - Overlay view

/// Lies over the page and the open viewer, below the bottom menu.
struct DustOverlay: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = Host()
        DustEffect.shared.host = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class Host: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Transparent, click-through Metal layer over the window that draws the
/// dust of one or more cards: DustEffectShaders.metal (grains) carried by
/// DustFluidSimulation (the air).
final class DustOverlayView: NSView {
    private final class Item {
        /// Card rect in overlay points, top-left origin.
        let frame: CGRect
        let texture: MTLTexture
        let particleBuffer: MTLBuffer
        let columns: Int
        let rows: Int
        /// In the effect's own time (`speed`). Negative while it waits for the cards before it.
        var phase: Float
        var particleBufferIsInitialized = false

        init(frame: CGRect, texture: MTLTexture, particleBuffer: MTLBuffer, columns: Int, rows: Int, delay: Float) {
            self.frame = frame
            self.texture = texture
            self.particleBuffer = particleBuffer
            self.columns = columns
            self.rows = rows
            phase = -delay
        }

        var particleCount: Int { columns * rows }
    }

    // Matches ParticleFluidParams in DustEffectShaders.metal.
    private struct ParticleFluidParams {
        var itemOrigin: SIMD2<Float>
        var itemSize: SIMD2<Float>
        var cellSize: Float
        var isEnabled: Float
    }

    var onEmpty: (() -> Void)?

    /// How fast it all plays; every other time here and in the shaders is before this. Change the pace only here.
    private static let speed = 1.3
    /// Skipped at the start, when only a few grains have come loose: it looked like a pause after the click.
    private static let headStart: Float = 0.1

    /// The front takes `DustFluidSimulation.sweepDuration`; a grain then lives
    /// up to 1.65 s (its lifetime in DustEffectShaders.metal).
    private static let duration = DustFluidSimulation.sweepDuration + 1.7

    /// About as many grains as one frame has time for. Beyond it they get larger, up to `largestGrain` points.
    private static let grainLimit: CGFloat = 300_000
    private static let largestGrain: CGFloat = 1.7

    private let metalLayer = CAMetalLayer()
    private var items: [Item] = []
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var fluid: DustFluidSimulation?
    private var pendingFluidSplats: [DustFluidSimulation.Splat] = []
    private var randomGenerator = SystemRandomNumberGenerator()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        if let renderer = DustRenderer.shared {
            metalLayer.device = renderer.device
        }
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func makeBackingLayer() -> CALayer { metalLayer }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
    }

    /// Starts the dust of card pictures at `rect` (overlay points, y down), each after its `delay` in seconds.
    func add(_ cards: [(image: CGImage, rect: CGRect, delay: Float)]) {
        guard let renderer = DustRenderer.shared else { return }
        let area = cards.reduce(0) { $0 + $1.rect.width * $1.rect.height }
        let grain = min(max(sqrt(area / Self.grainLimit), 1), Self.largestGrain)
        for card in cards {
            let columns = Int(card.rect.width / grain), rows = Int(card.rect.height / grain)
            // Particle in DustEffectShaders.metal: offset, velocity, lifetime, age.
            guard columns >= 1, rows >= 1,
                  let texture = try? renderer.loader.newTexture(cgImage: card.image, options: [.SRGB: false as NSNumber]),
                  let buffer = renderer.device.makeBuffer(length: columns * rows * 4 * (2 + 2 + 1 + 1), options: .storageModePrivate)
            else { continue }
            items.append(Item(frame: card.rect, texture: texture, particleBuffer: buffer, columns: columns, rows: rows, delay: card.delay - Self.headStart))
        }
        updateDrawableSize()
        startLink()
        render(timeStep: 0) // first frame now, so the cards never blink away
    }

    private func startLink() {
        guard link == nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTimestamp = nil
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        lastTimestamp = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp
        var deltaTime = lastTimestamp.map { now - $0 } ?? (1.0 / 60.0)
        if deltaTime <= 0.001 || deltaTime >= 0.2 { deltaTime = 1.0 / 60.0 }
        lastTimestamp = now
        deltaTime *= Self.speed

        let containerHeight = Float(bounds.height)

        for i in (0 ..< items.count).reversed() {
            let item = items[i]
            let previousPhase = item.phase
            item.phase += Float(deltaTime)

            if item.phase >= Self.duration {
                items.remove(at: i)
            } else {
                let itemOrigin = SIMD2<Float>(Float(item.frame.minX), containerHeight - Float(item.frame.maxY))
                let itemSize = SIMD2<Float>(Float(item.frame.width), Float(item.frame.height))
                pendingFluidSplats.append(contentsOf: DustFluidSimulation.dissolveSplats(
                    itemOrigin: itemOrigin, itemSize: itemSize,
                    previousPhase: previousPhase, phase: item.phase,
                    generator: &randomGenerator
                ))
            }
        }

        if items.isEmpty {
            fluid = nil
            pendingFluidSplats.removeAll()
            stopLink()
            onEmpty?()
            return
        }
        render(timeStep: deltaTime)
    }

    private func render(timeStep lastTimeStep: Double) {
        guard let renderer = DustRenderer.shared,
              bounds.width > 0, bounds.height > 0,
              let drawable = metalLayer.nextDrawable(),
              let commandBuffer = renderer.queue.makeCommandBuffer()
        else { return }

        let containerSize = bounds.size

        let fluidSize = SIMD2<Float>(Float(containerSize.width), Float(containerSize.height))
        if !items.isEmpty && fluid?.size != fluidSize {
            fluid = DustFluidSimulation(device: renderer.device, size: fluidSize)
        }

        if let computeEncoder = commandBuffer.makeComputeCommandEncoder() {
            if let fluid, lastTimeStep != 0.0 {
                fluid.encode(encoder: computeEncoder, pipelines: renderer.fluidPipelines,
                             timeStep: Float(lastTimeStep) * 2.0, splats: pendingFluidSplats)
                pendingFluidSplats.removeAll()
            }

            for item in items {
                // Particle space: points, origin at the bottom left.
                var itemFrame = item.frame
                itemFrame.origin.y = containerSize.height - item.frame.maxY

                var particleCount = SIMD2<UInt32>(UInt32(item.columns), UInt32(item.rows))
                let threadgroupSize = MTLSize(width: 32, height: 1, depth: 1)
                let threadgroupCount = MTLSize(width: (item.particleCount + threadgroupSize.width - 1) / threadgroupSize.width, height: 1, depth: 1)

                computeEncoder.setBuffer(item.particleBuffer, offset: 0, index: 0)

                if !item.particleBufferIsInitialized {
                    item.particleBufferIsInitialized = true
                    computeEncoder.setComputePipelineState(renderer.initializeParticle)
                    computeEncoder.setBytes(&particleCount, length: 4 * 2, index: 1)
                    computeEncoder.dispatchThreadgroups(threadgroupCount, threadsPerThreadgroup: threadgroupSize)
                }

                if lastTimeStep != 0.0 {
                    computeEncoder.setComputePipelineState(renderer.updateParticle)
                    computeEncoder.setBytes(&particleCount, length: 4 * 2, index: 1)
                    var phase = item.phase
                    computeEncoder.setBytes(&phase, length: 4, index: 2)
                    var timeStep = Float(lastTimeStep)
                    computeEncoder.setBytes(&timeStep, length: 4, index: 3)

                    var fluidParams = ParticleFluidParams(
                        itemOrigin: SIMD2<Float>(Float(itemFrame.minX), Float(itemFrame.minY)),
                        itemSize: SIMD2<Float>(Float(itemFrame.width), Float(itemFrame.height)),
                        cellSize: fluid?.cellSize ?? 1.0,
                        isEnabled: fluid != nil ? 1.0 : 0.0
                    )
                    computeEncoder.setBytes(&fluidParams, length: MemoryLayout<ParticleFluidParams>.stride, index: 4)
                    // Without a fluid the kernel does not read the texture, but one must still be bound.
                    computeEncoder.setTexture(fluid?.streamFunctionTexture ?? item.texture, index: 0)
                    computeEncoder.dispatchThreadgroups(threadgroupCount, threadsPerThreadgroup: threadgroupSize)
                }
            }
            computeEncoder.endEncoding()
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
            encoder.setRenderPipelineState(renderer.renderPipeline)
            for item in items {
                var itemFrame = item.frame
                itemFrame.origin.y = containerSize.height - item.frame.maxY

                // The item's rect as a fraction of the drawable (y up).
                var rect = SIMD4<Float>(
                    Float(itemFrame.minX / containerSize.width),
                    Float(itemFrame.minY / containerSize.height),
                    Float(itemFrame.width / containerSize.width),
                    Float(itemFrame.height / containerSize.height)
                )
                encoder.setVertexBytes(&rect, length: 4 * 4, index: 0)
                var size = SIMD2<Float>(Float(itemFrame.width), Float(itemFrame.height))
                encoder.setVertexBytes(&size, length: 4 * 2, index: 1)
                var particleResolution = SIMD2<UInt32>(UInt32(item.columns), UInt32(item.rows))
                encoder.setVertexBytes(&particleResolution, length: 4 * 2, index: 2)
                encoder.setVertexBuffer(item.particleBuffer, offset: 0, index: 3)
                encoder.setFragmentTexture(item.texture, index: 0)

                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: item.particleCount)
            }
            encoder.endEncoding()
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

// MARK: - Metal objects (built once)

final class DustRenderer {
    static let shared: DustRenderer? = DustRenderer()

    /// Builds the shaders ahead of the first dust, off the main thread: made on
    /// the spot they froze the window for ~100 ms (measured). Metal keeps them,
    /// so `shared` finds them ready.
    static func warmUp() {
        Task.detached(priority: .utility) {
            buildShaders()
            await MainActor.run {
                _ = DustRenderer.shared
                _ = BirthRenderer.shared
                _ = LensRenderer.shared
            }
        }
    }

    nonisolated private static func buildShaders() {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return }
        for name in library.functionNames {
            guard let function = library.makeFunction(name: name), function.functionType == .kernel else { continue }
            _ = try? device.makeComputePipelineState(function: function)
        }
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let loader: MTKTextureLoader
    let initializeParticle: MTLComputePipelineState
    let updateParticle: MTLComputePipelineState
    let fluidPipelines: DustFluidSimulation.Pipelines
    let renderPipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let initFn = library.makeFunction(name: "dustEffectInitializeParticle"),
              let updateFn = library.makeFunction(name: "dustEffectUpdateParticle"),
              let vertexFn = library.makeFunction(name: "dustEffectVertex"),
              let fragmentFn = library.makeFunction(name: "dustEffectFragment"),
              let initializeParticle = try? device.makeComputePipelineState(function: initFn),
              let updateParticle = try? device.makeComputePipelineState(function: updateFn),
              let fluidPipelines = DustFluidSimulation.Pipelines(library: library, makePipelineState: { function in
                  try? device.makeComputePipelineState(function: function)
              })
        else { return nil }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertexFn
        desc.fragmentFunction = fragmentFn
        let color = desc.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled = true
        color.rgbBlendOperation = .add
        color.alphaBlendOperation = .add
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let renderPipeline = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }

        self.device = device
        self.queue = queue
        self.loader = MTKTextureLoader(device: device)
        self.initializeParticle = initializeParticle
        self.updateParticle = updateParticle
        self.fluidPipelines = fluidPipelines
        self.renderPipeline = renderPipeline
    }
}
