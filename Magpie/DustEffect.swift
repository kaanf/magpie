//
//  DustEffect.swift
//  Magpie
//
//  A card removed from the grid (Move to Trash / Delete Permanently) crumbles
//  into dust instead of just fading.
//
//  How it works:
//  1. While a card is hovered it reports its window frame (`CardFrameProbe`,
//     one probe at a time — no per-card cost while scrolling).
//  2. When its right-click menu opens, `DustEffect.capture` snapshots that
//     part of the window (before the menu is drawn over it).
//  3. When the asset is then trashed/deleted, `DustEffect.dissolve` lays a
//     transparent Metal overlay over the window and plays the snapshot as
//     grains (one per point), simulated on the GPU: DustEffectShaders.metal
//     (grains), DustFluidSimulation.swift + DustFluidShaders.metal (the air
//     that carries them), loki.metal (random numbers) — used unchanged from
//     the reference. The card itself leaves the grid at once; the overlay
//     goes away when the last grain fades (~4 s).
//
//  Skipped with Reduce Motion, or if Metal is unavailable — the card then
//  simply disappears as before.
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

/// Invisible reader placed on a card only while it is hovered.
struct CardFrameProbe: View {
    let id: UUID

    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .global)
            Color.clear
                .onAppear { CardFrameTracker.frames[id] = frame }
                .onChange(of: frame) { _, newFrame in CardFrameTracker.frames[id] = newFrame }
                .onDisappear { CardFrameTracker.frames[id] = nil }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Effect entry point

final class DustEffect {
    static let shared = DustEffect()

    /// Card lift on hover (`AssetCardView`: `.scaleEffect(1.02)`).
    private let hoverScale: CGFloat = 1.02
    private let cornerRadius: CGFloat = 12

    private struct Pending {
        let id: UUID
        let image: CGImage
        let rect: CGRect
        weak var window: NSWindow?
        let date: Date
    }

    private var pending: Pending?
    private var overlay: DustOverlayView?

    private var isEnabled: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && DustRenderer.shared != nil
    }

    /// Snapshot the hovered card `id` as it is on screen now. Call right
    /// before a menu is drawn over it.
    func capture(assetID id: UUID) {
        pending = nil
        guard isEnabled,
              let frame = CardFrameTracker.frames[id], frame.width > 2, frame.height > 2,
              let window = NSApp.mainWindow ?? NSApp.keyWindow,
              let content = window.contentView
        else { return }

        let zoom = UserDefaults.standard.double(forKey: "uiZoom")
        let scale = zoom > 0 ? zoom : 1
        // The card is drawn lifted around its centre while hovered.
        let rect = frame.insetBy(dx: -frame.width * (hoverScale - 1) / 2,
                                 dy: -frame.height * (hoverScale - 1) / 2)
        guard let shot = snapshot(of: content, rect: rect, radius: cornerRadius * hoverScale * scale)
        else { return }
        pending = Pending(id: id, image: shot.image, rect: shot.rect, window: window, date: Date())
        #if DEBUG
        // `--args -debugDustOnMenu YES`: play the dust as soon as the menu
        // opens (nothing is deleted) to check the captured card lines up.
        if UserDefaults.standard.bool(forKey: "debugDustOnMenu") {
            print("DUST capture frame", frame)
            dissolve(assetID: id)
        }
        #endif
    }

    #if DEBUG
    /// Visual check without deleting anything: `--args -debugDust YES` crumbles
    /// a fixed area of the window a few seconds after launch.
    func debugDissolve(rect: CGRect) {
        guard let window = NSApp.mainWindow ?? NSApp.keyWindow, let content = window.contentView,
              let shot = snapshot(of: content, rect: rect, radius: cornerRadius)
        else { print("DUST debug: no snapshot"); return }
        let id = UUID()
        pending = Pending(id: id, image: shot.image, rect: shot.rect, window: window, date: Date())
        print("DUST debug: playing =", dissolve(assetID: id))
    }
    #endif

    /// Forget a captured card (e.g. it is being removed some other way).
    func discard() { pending = nil }

    /// Play the dust for `id` if it was captured. Returns whether it plays.
    @discardableResult
    func dissolve(assetID id: UUID) -> Bool {
        defer { pending = nil }
        guard let p = pending, p.id == id, Date().timeIntervalSince(p.date) < 120,
              isEnabled,
              let window = p.window,
              let content = window.contentView,
              let container = content.superview
        else { return false }

        let view: DustOverlayView
        if let existing = overlay, existing.superview === container {
            view = existing
        } else {
            overlay?.removeFromSuperview()
            view = DustOverlayView(frame: content.frame)
            view.autoresizingMask = [.width, .height]
            // Directly above the content, still below the traffic lights.
            container.addSubview(view, positioned: .above, relativeTo: content)
            view.onEmpty = { [weak self, weak view] in
                view?.removeFromSuperview()
                if self?.overlay === view { self?.overlay = nil }
            }
            overlay = view
        }
        return view.add(image: p.image, rect: p.rect)
    }

    /// The window region `rect` (top-left points) as an sRGB image with the
    /// card's rounded corners cut out. A card partly scrolled out yields
    /// just its visible part (and that part's rect).
    private func snapshot(of content: NSView, rect: CGRect, radius: CGFloat) -> (image: CGImage, rect: CGRect)? {
        let visible = rect.intersection(content.bounds)
        guard !visible.isEmpty else { return nil }
        var drawRect = visible
        if !content.isFlipped {
            drawRect.origin.y = content.bounds.height - visible.maxY
        }
        guard let rep = content.bitmapImageRepForCachingDisplay(in: drawRect) else { return nil }
        content.cacheDisplay(in: drawRect, to: rep)
        guard let raw = rep.cgImage else { return nil }

        let width = raw.width, height = raw.height
        let pxScale = CGFloat(width) / visible.width
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }

        // Rounded card shape in the bitmap's coordinates (origin bottom-left).
        let full = CGRect(
            x: (rect.minX - visible.minX) * pxScale,
            y: CGFloat(height) - (rect.maxY - visible.minY) * pxScale,
            width: rect.width * pxScale,
            height: rect.height * pxScale
        )
        ctx.addPath(CGPath(roundedRect: full, cornerWidth: radius * pxScale,
                           cornerHeight: radius * pxScale, transform: nil))
        ctx.clip()
        ctx.draw(raw, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else { return nil }
        return (image, visible)
    }
}

// MARK: - Overlay view

/// Transparent, click-through Metal layer over the window that draws the
/// dust of one or more cards. A macOS host for the original dust pipeline:
/// it drives DustEffectShaders.metal (grains), DustFluidSimulation (the air
/// that carries them) and loki.metal (random numbers) unchanged, the way
/// DustEffectLayer.swift (iOS reference, not compiled) does.
final class DustOverlayView: NSView {
    private final class Item {
        /// Card rect in overlay points, top-left origin.
        let frame: CGRect
        let texture: MTLTexture
        let particleBuffer: MTLBuffer
        var phase: Float = 0
        var duration: Double = 0
        var particleBufferIsInitialized = false

        init(frame: CGRect, texture: MTLTexture, particleBuffer: MTLBuffer) {
            self.frame = frame
            self.texture = texture
            self.particleBuffer = particleBuffer
        }

        var columns: Int { Int(frame.width) }
        var rows: Int { Int(frame.height) }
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

    private let animationSpeed: Float = 1.0
    private let animateDown = false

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

    /// Starts the dust of a card snapshot at `rect` (overlay points, y down).
    func add(image: CGImage, rect: CGRect) -> Bool {
        guard let renderer = DustRenderer.shared,
              rect.width >= 1, rect.height >= 1,
              let texture = try? renderer.loader.newTexture(cgImage: image, options: [.SRGB: false as NSNumber])
        else { return false }
        let count = Int(rect.width) * Int(rect.height)
        // Particle in DustEffectShaders.metal: offset, velocity, lifetime, age, displacement.
        guard let buffer = renderer.device.makeBuffer(length: count * 4 * (2 + 2 + 1 + 1 + 2),
                                                      options: .storageModePrivate)
        else { return false }

        items.append(Item(frame: rect, texture: texture, particleBuffer: buffer))
        updateDrawableSize()
        startLink()
        render(timeStep: 0) // first frame now, so the card never blinks away
        return true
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

        let containerHeight = Float(bounds.height)
        let verticalDirection: Float = animateDown ? -1.0 : 1.0

        for i in (0 ..< items.count).reversed() {
            let item = items[i]
            let previousPhase = item.phase
            item.phase += Float(deltaTime) * animationSpeed
            item.duration += deltaTime

            // The last grains come loose when the sweep ends, at phase 0.8, and
            // then live for up to 2.1 seconds whatever the speed.
            if item.phase >= 4.0 && item.duration >= 0.8 / Double(animationSpeed) + 2.1 {
                items.remove(at: i)
            } else {
                let itemOrigin = SIMD2<Float>(Float(item.frame.minX), containerHeight - Float(item.frame.maxY))
                let itemSize = SIMD2<Float>(Float(item.frame.width), Float(item.frame.height))
                pendingFluidSplats.append(contentsOf: DustFluidSimulation.dissolveSplats(
                    itemOrigin: itemOrigin, itemSize: itemSize,
                    previousPhase: previousPhase, phase: item.phase,
                    verticalDirection: verticalDirection, generator: &randomGenerator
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
        var verticalDirection: Float = animateDown ? -1.0 : 1.0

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
                    computeEncoder.setBytes(&verticalDirection, length: 4, index: 1)
                    computeEncoder.setBytes(&particleCount, length: 4 * 2, index: 2)
                    computeEncoder.dispatchThreadgroups(threadgroupCount, threadsPerThreadgroup: threadgroupSize)
                }

                if lastTimeStep != 0.0 {
                    computeEncoder.setComputePipelineState(renderer.updateParticle)
                    computeEncoder.setBytes(&particleCount, length: 4 * 2, index: 1)
                    var phase = item.phase
                    computeEncoder.setBytes(&phase, length: 4, index: 2)
                    var timeStep = Float(lastTimeStep) * 2.0
                    computeEncoder.setBytes(&timeStep, length: 4, index: 3)
                    computeEncoder.setBytes(&verticalDirection, length: 4, index: 4)

                    var fluidParams = ParticleFluidParams(
                        itemOrigin: SIMD2<Float>(Float(itemFrame.minX), Float(itemFrame.minY)),
                        itemSize: SIMD2<Float>(Float(itemFrame.width), Float(itemFrame.height)),
                        cellSize: fluid?.cellSize ?? 1.0,
                        isEnabled: fluid != nil ? 1.0 : 0.0
                    )
                    computeEncoder.setBytes(&fluidParams, length: MemoryLayout<ParticleFluidParams>.stride, index: 5)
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

                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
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
        color.destinationAlphaBlendFactor = .one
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
