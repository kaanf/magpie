//
//  BirthEffect.swift
//  Magpie
//
//  A new collection comes into focus: the page softens while its cards make
//  room, glass forms in the new card's place and gathers the colours around
//  it, then all of it sharpens into the page with the card on it. The drawing
//  is in BirthEffect.metal; the cards are cut out of two pictures of the page,
//  before and after, so that they can glide from their old places to the new.
//
//  The steps: `start` takes the first picture (or, if the Collections page is
//  opened later, the overlay does, with the card still hidden). The overlay
//  covers the page with it, waits until the card lies still below, takes the
//  second one and plays. With Reduce Motion the card simply appears.
//

import MetalKit
import MetalPerformanceShaders
import SwiftUI

/// The collection whose card is coming into focus, if any.
@Observable
final class CollectionBirth {
    private(set) var name: String?
    /// The page without the card lies over it: the card can be there now.
    fileprivate(set) var isCovered = false
    /// Where the card is on the page's whole length, once it is there: `index` of `count`.
    @ObservationIgnored fileprivate private(set) var place: CGRect?
    @ObservationIgnored fileprivate private(set) var index = 0
    @ObservationIgnored fileprivate private(set) var count = 0
    @ObservationIgnored fileprivate var before: PagePicture?
    /// The first picture was taken before the others made room.
    @ObservationIgnored fileprivate private(set) var makesRoom = false
    /// The Collections page.
    @ObservationIgnored weak var page: NSScrollView?

    static var isEnabled: Bool { !MotionPreference.isReduced && BirthRenderer.shared != nil }

    /// Plays now, or when the Collections page is next opened.
    /// Call before the page has changed.
    func start(_ name: String, isPageOpen: Bool) {
        guard Self.isEnabled else { return }
        place = nil
        before = isPageOpen ? PagePicture(of: page) : nil
        makesRoom = before != nil
        isCovered = before != nil
        self.name = name
    }

    /// The page has laid out the new card.
    func arrive(at place: CGRect, index: Int, of count: Int) {
        self.place = place
        self.index = index
        self.count = count
    }

    fileprivate func finish() {
        name = nil
        before = nil
    }

    func hides(_ name: String) -> Bool { name == self.name && !isCovered }
}

/// Lies over the page, below the bottom menu.
struct BirthOverlay: View {
    let birth: CollectionBirth

    var body: some View {
        if let name = birth.name {
            BirthCanvas(birth: birth)
                .id(name)
                .accessibilityHidden(true)
        }
    }
}

private struct BirthCanvas: NSViewRepresentable {
    let birth: CollectionBirth

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> BirthView { BirthView(birth: birth) }

    func updateNSView(_ view: BirthView, context: Context) {
        view.isDark = colorScheme == .dark
    }

    static func dismantleNSView(_ view: BirthView, coordinator: ()) { view.stop() }
}

/// How the cards get from their places in one picture to those in the other.
/// The new card pushes those after it one place on, the last of a row into the
/// next: as one ribbon, it leaves on the right while it enters on the left.
/// Flying across the page instead, it crossed all the others.
private struct CardMoves {
    /// `Card` in BirthEffect.metal.
    struct Card {
        var position: SIMD2<Float>
        var size: SIMD2<Float>
        var before: SIMD2<Float>
        var after: SIMD2<Float>
        var alpha: Float
        var padding: Float = 0
    }

    private struct Move {
        let start: CGPoint
        let end: CGPoint
        let before: CGPoint
        let after: CGPoint
        let delay: Double
    }

    private var moves: [Move] = []
    private let new: CGRect

    /// Outside of any picture.
    private static let nowhere = CGPoint(x: -100_000, y: -100_000)
    /// Cut out with some page around: names with an emoji make some rows a little taller.
    private static let margin: CGFloat = 8

    /// `new`: the new card in the second picture. The grid is regular: all other places follow from it.
    /// `scrolled`: how much further down the page the second picture was taken.
    init(new: CGRect, index: Int, count: Int, makesRoom: Bool, scrolled: CGFloat, viewSize: CGSize) {
        self.new = new.insetBy(dx: -Self.margin, dy: -Self.margin)
        let step = CGSize(width: new.width + PlaceGridSpace.gap, height: new.height + PlaceGridSpace.gap)
        let columns = max(Int(((viewSize.width - 2 * PageMetrics.side + PlaceGridSpace.gap) / step.width).rounded()), 1)
        let corner = self.new.origin
        func place(_ slot: Int) -> CGPoint {
            CGPoint(x: corner.x + CGFloat(slot % columns - index % columns) * step.width,
                    y: corner.y + CGFloat(slot / columns - index / columns) * step.height)
        }
        func up(_ point: CGPoint, columnsOn: Int = 0) -> CGPoint {
            CGPoint(x: point.x + CGFloat(columnsOn) * step.width, y: point.y + scrolled)
        }
        for slot in 0..<count where slot != index {
            let after = place(slot)
            let row = slot / columns - index / columns
            let pushed = makesRoom && slot > index
            let before = up(place(pushed ? slot - 1 : slot))
            // Row after row, away from the new card.
            let delay = min(Double(abs(row)) * 0.04, 0.12)
            moves.append(Move(start: up(after, columnsOn: pushed ? -1 : 0), end: after, before: before, after: after, delay: delay))
            if pushed, slot % columns == 0 {
                let left = place(slot - 1)
                moves.append(Move(start: before, end: CGPoint(x: left.x + step.width, y: left.y), before: before, after: after,
                                  delay: min(Double(abs(row - 1)) * 0.04, 0.12)))
            }
        }
        let size = self.new.size
        let view = CGRect(origin: .zero, size: viewSize)
        moves.removeAll { !CGRect(origin: $0.start, size: size).union(CGRect(origin: $0.end, size: size)).intersects(view) }
    }

    func cards(at time: Double) -> [Card] {
        let scrolled = Self.glide(time, 0.02, 0.60)
        var cards = moves.map { move in
            let moved = Self.glide(time, 0.02 + move.delay, 0.60 + move.delay)
            return Card(
                position: SIMD2(Float(move.start.x + (move.end.x - move.start.x) * moved),
                                Float(move.start.y + (move.end.y - move.start.y) * scrolled)),
                size: SIMD2(Float(new.width), Float(new.height)),
                before: SIMD2(Float(move.before.x), Float(move.before.y)),
                after: SIMD2(Float(move.after.x), Float(move.after.y)), alpha: 1
            )
        }
        // The new one, seen through its glass.
        let origin = SIMD2(Float(new.minX), Float(new.minY))
        cards.append(Card(
            position: origin, size: SIMD2(Float(new.width), Float(new.height)),
            before: SIMD2(Float(Self.nowhere.x), Float(Self.nowhere.y)), after: origin,
            alpha: Float(Self.glide(time, 0.34, 0.62))
        ))
        return cards
    }

    private static func glide(_ time: Double, _ start: Double, _ end: Double) -> Double {
        let t = min(max((time - start) / (end - start), 0), 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }
}

private final class BirthView: NSView {
    // The last movement in BirthEffect.metal, then a short fade to the live page.
    private static let end: CFTimeInterval = 1.16
    private static let fade: CFTimeInterval = 0.10

    /// `Params` in BirthEffect.metal.
    private struct Params {
        var viewSize: SIMD2<Float>
        var cardOrigin: SIMD2<Float>
        var cardSize: SIMD2<Float>
        var cornerRadius: Float
        var time: Float
        var isDark: Float
    }

    var isDark = false

    private let birth: CollectionBirth
    private let metalLayer = CAMetalLayer()
    private var link: CADisplayLink?
    private var scene: BirthScene?
    private var moves: CardMoves?
    private var picture = CGRect.zero

    private var waited: CFTimeInterval = 0
    private var lastPlace = CGRect.zero
    private var stillFrames = 0
    private var time: CFTimeInterval = 0
    private var lastTimestamp: CFTimeInterval?

    init(birth: CollectionBirth) {
        self.birth = birth
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contentsGravity = .resize
        metalLayer.device = BirthRenderer.shared?.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = true
        metalLayer.isHidden = true
        layer?.addSublayer(metalLayer)
        layer?.contents = birth.before?.image
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Takes the page's clicks and scrolling: what is seen is a picture of it.
    override func hitTest(_ point: NSPoint) -> NSView? { birth.isCovered ? super.hitTest(point) : nil }
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}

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
        if scene == nil {
            waited += passed
            prepare()
        } else {
            time += passed
            render()
            if time >= Self.end + Self.fade { finish() }
        }
    }

    private func finish() {
        stop()
        birth.finish()
    }

    private func prepare() {
        // Its card never came (or the pictures failed): just show the page.
        guard waited < 1.5 else { return finish() }
        if birth.before == nil {
            // The page is only now being opened: let it fade in first.
            guard waited > 0.3, let picture = PagePicture(of: birth.page) else { return }
            birth.before = picture
            withoutActions { layer?.contents = picture.image }
            birth.isCovered = true
            return
        }
        // The page may still be making room for the card or scrolling to it.
        guard let page = birth.page, let place = birth.place else { return }
        let seen = place.offsetBy(dx: 0, dy: -page.documentVisibleRect.minY)
        stillFrames = seen == lastPlace ? stillFrames + 1 : 0
        lastPlace = seen
        guard stillFrames >= 3, let renderer = BirthRenderer.shared, let before = birth.before, let after = PagePicture(of: page)
        else { return }
        // The window was resized in between.
        guard before.image.width == after.image.width, before.image.height == after.image.height else { return finish() }
        guard let scene = BirthScene(renderer, before: before.image, after: after.image, pageColor: after.pageColor,
                                     scale: CGFloat(after.image.width) / max(bounds.width, 1))
        else { return finish() }
        moves = CardMoves(new: seen, index: birth.index, count: birth.count, makesRoom: birth.makesRoom,
                          scrolled: after.scrolled - before.scrolled, viewSize: bounds.size)
        self.scene = scene
        picture = CGRect(x: seen.minX, y: seen.minY, width: seen.width, height: PlaceCard<EmptyView>.previewHeight)
        withoutActions {
            metalLayer.frame = bounds
            metalLayer.colorspace = after.image.colorSpace
            metalLayer.drawableSize = CGSize(width: after.image.width, height: after.image.height)
        }
        lastTimestamp = nil
    }

    private func render() {
        guard let renderer = BirthRenderer.shared, let scene, let moves,
              let drawable = metalLayer.nextDrawable(),
              let commands = renderer.queue.makeCommandBuffer()
        else { return }

        let viewSize = SIMD2(Float(bounds.width), Float(bounds.height))
        scene.draw(moves.cards(at: time), viewSize: viewSize, into: commands)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }

        var params = Params(
            viewSize: viewSize,
            cardOrigin: SIMD2(Float(picture.minX), Float(picture.minY)),
            cardSize: SIMD2(Float(picture.width), Float(picture.height)),
            cornerRadius: Float(CardStyle.radius), time: Float(time), isDark: isDark ? 1 : 0
        )
        encoder.setRenderPipelineState(renderer.pipeline)
        encoder.setVertexBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.setFragmentTextures(scene.levels, range: 0..<scene.levels.count)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()

        withoutActions {
            // The still picture stays below until the first frames are on screen.
            metalLayer.isHidden = false
            if time > 0.1 { layer?.contents = nil }
            metalLayer.opacity = Float(1 - max(0, time - Self.end) / Self.fade)
        }
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

/// The page with its cards on their way, sharp and blurred: drawn anew each frame.
private final class BirthScene {
    var levels: [MTLTexture] { blurs.textures }

    private let renderer: BirthRenderer
    private let pictures: [MTLTexture]
    private let pageColor: MTLClearColor
    private let blurs: BlurLevels

    /// `scale`: pixels per point.
    init?(_ renderer: BirthRenderer, before: CGImage, after: CGImage, pageColor: MTLClearColor, scale: CGFloat) {
        guard let first = renderer.texture(of: before), let second = renderer.texture(of: after),
              let sharp = renderer.texture(width: after.width, height: after.height),
              let blurs = BlurLevels(renderer, of: sharp, scale: scale)
        else { return nil }
        self.renderer = renderer
        self.pageColor = pageColor
        pictures = [first, second]
        self.blurs = blurs
    }

    func draw(_ cards: [CardMoves.Card], viewSize: SIMD2<Float>, into commands: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = levels[0]
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = pageColor
        guard let buffer = renderer.device.makeBuffer(bytes: cards, length: MemoryLayout<CardMoves.Card>.stride * cards.count),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        var viewSize = viewSize
        encoder.setRenderPipelineState(renderer.cardPipeline)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&viewSize, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
        encoder.setFragmentTextures(pictures, range: 0..<2)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: cards.count)
        encoder.endEncoding()
        blurs.encode(into: commands)
    }
}

/// A picture of the page, sharp and at a few fixed blurs: the levels of `look` in the shaders.
final class BlurLevels {
    /// Sharp, then 4, 12, 30 and 70 points.
    private(set) var textures: [MTLTexture]

    private let shrink: MPSImageBilinearScale
    private var steps: [(small: MTLTexture, blur: MPSImageGaussianBlur)] = []

    /// `scale`: pixels per point.
    init?(_ renderer: BirthRenderer, of sharp: MTLTexture, scale: CGFloat) {
        shrink = MPSImageBilinearScale(device: renderer.device)
        textures = [sharp]
        for (points, part) in [(4.0, 2), (12.0, 4), (30.0, 8), (70.0, 16)] {
            let width = max(sharp.width / part, 1), height = max(sharp.height / part, 1)
            guard let small = renderer.texture(width: width, height: height),
                  let blurred = renderer.texture(width: width, height: height)
            else { return nil }
            let blur = MPSImageGaussianBlur(device: renderer.device, sigma: Float(points * scale * 0.9) / Float(part))
            blur.edgeMode = .clamp
            steps.append((small, blur))
            textures.append(blurred)
        }
    }

    /// Blurs what the sharp one shows by then.
    func encode(into commands: MTLCommandBuffer) {
        for (i, step) in steps.enumerated() {
            shrink.encode(commandBuffer: commands, sourceTexture: textures[i], destinationTexture: step.small)
            step.blur.encode(commandBuffer: commands, sourceTexture: step.small, destinationTexture: textures[i + 1])
        }
    }
}

/// Metal objects, built once.
final class BirthRenderer {
    static let shared = BirthRenderer()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let cardPipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary()
        else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.vertexFunction = library.makeFunction(name: "birth::birthVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "birth::birthFragment")
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        descriptor.vertexFunction = library.makeFunction(name: "birth::cardVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "birth::cardFragment")
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .zero
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .one
        guard let cardPipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.cardPipeline = cardPipeline
    }

    /// Of a `PagePicture`: BGRA, 8 bits.
    func texture(of picture: CGImage, mipmapped: Bool = false) -> MTLTexture? {
        guard let data = picture.dataProvider?.data, let bytes = CFDataGetBytePtr(data),
              let texture = texture(width: picture.width, height: picture.height, mipmapped: mipmapped)
        else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, picture.width, picture.height), mipmapLevel: 0,
                        withBytes: bytes, bytesPerRow: picture.bytesPerRow)
        return texture
    }

    func texture(width: Int, height: Int, mipmapped: Bool = false) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: mipmapped)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        return device.makeTexture(descriptor: descriptor)
    }
}
