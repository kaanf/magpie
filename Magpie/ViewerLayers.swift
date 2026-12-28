//
//  ViewerLayers.swift
//  Magpie
//
//  The asset viewer's image and blurred backdrop, drawn by Core Animation
//  instead of SwiftUI (same reason as the library grid, see CardLayerCanvas).
//
//  Measured with Instruments (Time Profiler, `-debugOpenMenu detailBench`):
//  SwiftUI re-rendered the full-size `Image` on the main thread on the CPU
//  (`CGDrawingLayer` → `CGContextDrawImage`) on every frame of the viewer's
//  transitions, resized it on every frame of the inspector slide, and ran a
//  live 60 pt Gaussian blur over a window-sized copy for the backdrop.
//  Here the image is a layer's `contents` (uploaded once, scaled by the
//  GPU), zoom/pan is the layer's transform, paging cross-fades with a
//  `CATransition`, and the backdrop is a tiny image blurred once off the main
//  thread and stretched by the GPU — it looks the same as the live blur.
//

import AppKit
import CoreImage
import QuartzCore
import SwiftUI

// MARK: - Main image

/// The viewer's image as a CALayer: aspect-fit in its frame, 10 pt continuous
/// corners, a soft shadow (a stretched image, SoftShadow: no blur per frame).
/// Zoom and pan are applied as the layer's transform. Hit testing passes
/// through: gestures live on a SwiftUI overlay.
struct ViewerImageLayer: NSViewRepresentable {
    let image: NSImage?
    let assetID: UUID?
    let zoom: CGFloat
    let offset: CGSize
    /// The width the image fits into once the current layout change settles
    /// (the stage's final width). SwiftUI animates this view's frame one main
    /// thread step at a time when the inspector slides; fitting to each step
    /// made the image tick across. With the target known, Core Animation moves
    /// the image there in one go and the per-frame resizes are ignored.
    var fitWidth: CGFloat? = nil
    /// The player that lies on a video's still picture.
    var cover: VideoCover? = nil
    /// The image is in place: landed, or there was no flight.
    var onShown: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> ViewerImageView { ViewerImageView() }

    func updateNSView(_ view: ViewerImageView, context: Context) {
        view.cover = cover
        view.onShown = onShown
        view.update(
            image: image,
            assetID: assetID,
            zoom: zoom,
            offset: offset,
            fitWidth: fitWidth,
            dark: colorScheme == .dark,
            animated: context.transaction.animation != nil && !context.transaction.disablesAnimations
        )
    }
}

final class ViewerImageView: NSView {
    private let frameLayer = CALayer()   // transform
    private let shadowLayer = CALayer()  // pre-drawn, see SoftShadow
    private var shadowMargin: CGFloat = 0
    private var shadowDark: Bool?
    private let imageLayer = CALayer()   // the pixels, clipped to the corners
    private var cgImage: CGImage?
    private var pixelSize: CGSize = .zero
    /// The asset whose pixels are on screen (may lag `update`'s id while the
    /// next image loads: the old one stays until the new one cross-fades in).
    private var displayedID: UUID?
    private var zoom: CGFloat = 1
    private var offset: CGSize = .zero
    private var fitWidth: CGFloat?

    // Viewer transition (HeroTransition.swift).
    private var heroChecked = false
    /// Card to fly in from, until the image's final frame is known.
    private var heroSource: HeroSource?
    /// The flying copy is in the air (this image stays hidden).
    private var heroActive = false
    /// Called once when the first image arrives (a flight waiting to land).
    var onFirstImage: (() -> Void)?
    var cover: VideoCover?
    var onShown: (() -> Void)?
    var heroAssetID: UUID? { displayedID ?? pendingID }
    var hasImage: Bool { cgImage != nil }
    private var pendingID: UUID?
    private var hasCrumbled = false
    private static let cutoutShadow: Float = 0.24

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        imageLayer.cornerRadius = CardStyle.viewerRadius
        imageLayer.cornerCurve = .continuous
        imageLayer.masksToBounds = true
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        imageLayer.borderWidth = 0.5
        // Hidden until it is known whether the image flies in from the grid.
        frameLayer.opacity = 0
        frameLayer.addSublayer(shadowLayer)
        frameLayer.addSublayer(imageLayer)
        layer?.addSublayer(frameLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        relayout(animated: false)
    }

    /// SwiftUI may fill this view in before it is in the window and send no
    /// further update (the image was already in memory). AppKit doesn't
    /// promise a layout pass then, and without one `updateHero` never ran:
    /// the flying copy timed out and the image stayed hidden.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { needsLayout = true }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    func update(image: NSImage?, assetID: UUID?, zoom: CGFloat, offset: CGSize, fitWidth: CGFloat?, dark: Bool, animated: Bool) {
        HeroTransition.shared.viewer = self
        pendingID = assetID
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if shadowDark != dark, let soft = SoftShadow.viewer(dark: dark) {
            shadowDark = dark
            soft.apply(to: shadowLayer)
            shadowMargin = soft.margin
        }
        imageLayer.borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.08).cgColor

        let newImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        if newImage !== cgImage {
            // A different asset cross-fades; the same asset getting its sharp
            // full-size image swaps in place.
            if cgImage == nil, displayedID == nil, newImage != nil, !heroActive {
                // First image after the viewer opens: a small zoom-in, done by
                // Core Animation. (A SwiftUI scale transition over the whole
                // viewer re-rendered every control on each frame: ~400 ms of
                // dropped frames per open, measured.)
                let grow = CABasicAnimation(keyPath: "transform.scale")
                grow.fromValue = 0.94
                grow.toValue = 1
                grow.duration = 0.32
                grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                grow.isAdditive = false
                imageLayer.add(grow, forKey: "open")
            } else if assetID != displayedID, cgImage != nil, newImage != nil {
                let fade = CATransition()
                fade.type = .fade
                // Into the empty place after the dust it comes more softly.
                fade.duration = hasCrumbled ? 0.35 : 0.18
                frameLayer.add(fade, forKey: "contents")
            }
            imageLayer.contents = newImage
            cgImage = newImage
            if hasCrumbled, assetID != displayedID {
                hasCrumbled = false
                frameLayer.opacity = 1
            }
            // Around a cutout they would draw the frame it no longer has.
            let isCutout = newImage.map(ThumbnailPipeline.usesAlpha) ?? false
            imageLayer.borderWidth = isCutout ? 0 : 0.5
            shadowLayer.isHidden = isCutout
            // Its shadow follows its outline.
            imageLayer.masksToBounds = !isCutout
            imageLayer.shadowOpacity = isCutout ? Self.cutoutShadow : 0
            imageLayer.shadowRadius = 18
            imageLayer.shadowOffset = CGSize(width: 0, height: 14)
            if let image, image.size.width > 0, image.size.height > 0 {
                pixelSize = image.size
            }
            frameLayer.isHidden = newImage == nil
            displayedID = assetID
        }
        CATransaction.commit()

        if newImage != nil, let first = onFirstImage {
            onFirstImage = nil
            first()
        }

        self.zoom = zoom
        self.offset = offset
        self.fitWidth = fitWidth
        relayout(animated: animated)
    }

    /// Where an image of `pixel` size sits at fit (zoom 1), in view
    /// coordinates. The view's leading edge stays put while the inspector
    /// slides, so the centre of the final box is stable here.
    private func fitRect(for pixel: CGSize) -> CGRect? {
        let boxWidth = fitWidth.flatMap { $0 > 0 ? $0 : nil } ?? bounds.width
        guard pixel.width > 0, pixel.height > 0, boxWidth > 0, bounds.height > 0 else { return nil }
        let scale = min(boxWidth / pixel.width, bounds.height / pixel.height)
        let size = CGSize(width: pixel.width * scale, height: pixel.height * scale)
        return CGRect(x: boxWidth / 2 - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// Starts (or steers) the flight in from the grid once the image's final
    /// frame is known — from the card's shape when the image is still loading.
    private func updateHero() {
        // Claimed at the first layout pass, not the first update: by then the
        // grid has seen the selection too, whichever SwiftUI updated first.
        if !heroChecked, let id = pendingID, window != nil, bounds.height > 0 {
            heroChecked = true
            heroSource = HeroTransition.shared.claimOpen(assetID: id)
            if heroSource != nil {
                heroActive = true
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                frameLayer.opacity = 0
                imageLayer.removeAnimation(forKey: "open")
                CATransaction.commit()
            } else {
                heroFinished()
            }
        }
        guard heroActive, window != nil else { return }
        let pixel = pixelSize.width > 0 ? pixelSize : heroSource?.windowRect.size ?? .zero
        guard let rect = fitRect(for: pixel) else { return }
        let target = convert(rect, to: nil)
        if let source = heroSource {
            heroSource = nil
            HeroTransition.shared.startOpen(source, to: target, viewer: self)
        } else {
            HeroTransition.shared.retarget(target, viewer: self)
        }
    }

    /// The flying copy landed: this image takes over.
    func heroFinished() {
        let hasFlown = heroActive
        heroActive = false
        heroSource = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.opacity = 1
        if !hasFlown, !MotionPreference.isReduced {
            // Another kind of save was here before, or its dust.
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.25
            frameLayer.add(fade, forKey: "arrive")
        }
        if imageLayer.shadowOpacity > 0 {
            // The flying copy had none.
            let fade = HeroMotion.fade(duration: 0.2)
            fade.keyPath = "shadowOpacity"
            fade.fromValue = 0
            fade.toValue = Self.cutoutShadow
            imageLayer.add(fade, forKey: "shadow")
        }
        CATransaction.commit()
        // Not within SwiftUI's own layout pass.
        if let onShown { DispatchQueue.main.async(execute: onShown) }
    }

    /// The viewer is closing and its image flies back into the grid.
    func hideForHero() {
        heroActive = false
        heroSource = nil
        onFirstImage = nil
        cover?.hide()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.opacity = 0
        CATransaction.commit()
    }

    /// The image as it is on screen now (window coordinates), to fly back
    /// from. Only at fit size: a zoomed-in image just fades with the viewer.
    func heroCloseSource() -> HeroSource? {
        guard let cgImage, window != nil, !hasCrumbled, abs(zoom - 1) < 0.01,
              offset == .zero, !heroActive else { return nil }
        let shown = frameLayer.presentation() ?? frameLayer
        return HeroSource(contents: cgImage, windowRect: convert(shown.frame, to: nil))
    }

    /// The picture as it stands on screen, for its dust (DustEffect); it is gone
    /// from here at once, until another one is shown.
    func crumble() -> DustEffect.Card? {
        guard let cgImage, let window, let content = window.contentView, !heroActive, !hasCrumbled else { return nil }
        let full = convert((frameLayer.presentation() ?? frameLayer).frame, to: nil)
        guard let card = DustEffect.picture(of: cgImage, at: full, within: content.convert(content.bounds, to: nil),
                                            radius: CardStyle.viewerRadius * zoom, scale: window.backingScaleFactor) else { return nil }
        hasCrumbled = true
        cover?.hide()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.opacity = 0
        CATransaction.commit()
        return card
    }

    private func relayout(animated: Bool) {
        updateHero()
        guard let fit = fitRect(for: pixelSize) else { return }
        let size = fit.size
        let frameBounds = CGRect(origin: .zero, size: size)
        let position = CGPoint(x: fit.midX, y: fit.midY)
        let shadowBounds = CGRect(x: 0, y: 0, width: size.width + shadowMargin * 2, height: size.height + shadowMargin * 2)
        let imagePosition = CGPoint(x: size.width / 2, y: size.height / 2)
        let transform = CATransform3DConcat(
            CATransform3DMakeScale(zoom, zoom, 1),
            CATransform3DMakeTranslation(offset.width, offset.height, 0)
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        set(frameLayer, "bounds", NSValue(rect: frameBounds), changed: frameLayer.bounds != frameBounds, animated: animated)
        set(frameLayer, "position", NSValue(point: position), changed: frameLayer.position != position, animated: animated)
        set(shadowLayer, "bounds", NSValue(rect: shadowBounds), changed: shadowLayer.bounds != shadowBounds, animated: animated)
        set(shadowLayer, "position", NSValue(point: imagePosition), changed: shadowLayer.position != imagePosition, animated: animated)
        set(frameLayer, "transform", NSValue(caTransform3D: transform),
            changed: !CATransform3DEqualToTransform(frameLayer.transform, transform), animated: animated)
        set(imageLayer, "bounds", NSValue(rect: frameBounds), changed: imageLayer.bounds != frameBounds, animated: animated)
        set(imageLayer, "position", NSValue(point: imagePosition), changed: imageLayer.position != imagePosition, animated: animated)
        CATransaction.commit()
    }

    /// Sets a layer property. Animated: a spring from what is on screen now
    /// (so an interrupted slide continues smoothly), matching SwiftUI's
    /// `MagpieTheme.uiMotion` (response 0.34, damping 0.9) so the image moves
    /// with the inspector. Not animated and changed: snaps and drops any
    /// running slide (e.g. a live window resize).
    private func set(_ layer: CALayer, _ key: String, _ value: Any, changed: Bool, animated: Bool) {
        guard changed else { return }
        let animKey = "fit." + key
        if animated {
            let spring = CASpringAnimation(keyPath: key)
            spring.mass = 1
            spring.stiffness = 341.5   // (2π / 0.34)²
            spring.damping = 33.26     // 4π · 0.9 / 0.34
            spring.fromValue = (layer.presentation() ?? layer).value(forKeyPath: key)
            spring.toValue = value
            spring.duration = spring.settlingDuration
            layer.add(spring, forKey: animKey)
        } else {
            layer.removeAnimation(forKey: animKey)
        }
        layer.setValue(value, forKeyPath: key)
    }
}

// MARK: - Blurred backdrop

/// The open viewer's background: base colour, blurred image, vignette. It sits
/// in the gallery UNDER the library's cards, so on open it can fade in from the
/// first frame while the cards are still flying off above it. (On top of them
/// it had to wait for the cards to leave.) One Core Animation opacity fade for
/// the whole stack; nothing here runs on the main thread while it plays.
struct ViewerStageBackdrop: NSViewRepresentable {
    /// The open asset's file (nil: viewer closed; "": an asset without a file).
    let path: String?
    /// The side the inspector's text stands on is lighter (darker in dark).
    let isInspectorOpen: Bool
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> ViewerStageBackdropView { ViewerStageBackdropView() }

    func updateNSView(_ view: ViewerStageBackdropView, context: Context) {
        view.update(path: path, dark: colorScheme == .dark)
        view.setInspectorVeil(isInspectorOpen)
    }
}

final class ViewerStageBackdropView: NSView {
    private let stack = CALayer()
    private let imageLayer = CALayer()
    /// Page color over the image's colors.
    private let veil = CALayer()
    /// More of it on the right, under the inspector.
    private let inspectorVeil = CAGradientLayer()
    private var path: String?
    private var dark: Bool?
    private var loadTask: Task<Void, Never>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        stack.opacity = 0
        stack.masksToBounds = true
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.magnificationFilter = .linear
        inspectorVeil.startPoint = CGPoint(x: 0, y: 0.5)
        inspectorVeil.endPoint = CGPoint(x: 1, y: 0.5)
        inspectorVeil.locations = [0.3, 0.52, 0.72, 1]
        inspectorVeil.opacity = 0
        [imageLayer, veil, inspectorVeil].forEach(stack.addSublayer)
        layer?.addSublayer(stack)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stack.frame = bounds
        veil.frame = bounds
        inspectorVeil.frame = bounds
        // 1.2×: the blurred edges stay outside.
        imageLayer.frame = bounds.insetBy(dx: -bounds.width * 0.1, dy: -bounds.height * 0.1)
        CATransaction.commit()
    }

    func update(path newPath: String?, dark newDark: Bool) {
        if newDark != dark { applyColors(dark: newDark) }
        guard newPath != path else { return }
        let wasOpen = path != nil
        path = newPath
        loadTask?.cancel()
        guard let newPath else {
            fadeStack(to: 0, duration: HeroMotion.backdropOut)
            return
        }
        if newPath.isEmpty {
            show(nil, fade: wasOpen)
        } else if let ready = ViewerBackdrop.cached(for: newPath) {
            show(ready, fade: wasOpen)
        } else {
            // Paging keeps the previous blur until the new one is ready.
            if !wasOpen { show(nil, fade: false) }
            loadTask = Task { [weak self] in
                let image = await ViewerBackdrop.image(for: newPath)
                guard !Task.isCancelled, let self, self.path == newPath else { return }
                self.show(image, fade: true)
            }
        }
        if !wasOpen { fadeStack(to: 1, duration: HeroMotion.backdropIn) }
    }

    private func show(_ image: CGImage?, fade: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if fade {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.15
            imageLayer.add(transition, forKey: "contents")
        } else {
            imageLayer.removeAnimation(forKey: "contents")
        }
        imageLayer.contents = image
        CATransaction.commit()
    }

    /// From what is on screen now, so closing mid-open turns around smoothly.
    private func fadeStack(to value: Float, duration: Double) {
        let fade = HeroMotion.fade(duration: duration)
        fade.fromValue = (stack.presentation() ?? stack).opacity
        fade.toValue = value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stack.opacity = value
        stack.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    func setInspectorVeil(_ isShown: Bool) {
        let opacity: Float = isShown ? 1 : 0
        guard inspectorVeil.opacity != opacity else { return }
        let fade = HeroMotion.fade(duration: 0.22)
        fade.fromValue = (inspectorVeil.presentation() ?? inspectorVeil).opacity
        fade.toValue = opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inspectorVeil.opacity = opacity
        inspectorVeil.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    private func applyColors(dark: Bool) {
        self.dark = dark
        let page = NSColor(MagpieTheme.page).resolved(dark: dark)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stack.backgroundColor = page.cgColor
        veil.backgroundColor = page.withAlphaComponent(dark ? 0.55 : 0.45).cgColor
        inspectorVeil.colors = [0, 0.27, 0.58, 0.71].map { page.withAlphaComponent($0).cgColor }
        CATransaction.commit()
    }
}

/// Makes and caches the backdrop images (64 px, blurred + saturated once).
@MainActor
enum ViewerBackdrop {
    private static var cache: [String: CGImage] = [:]
    private static var order: [String] = []
    nonisolated private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Blur strength (share of the image width) and saturation.
    struct Style: Sendable {
        var radius: CGFloat
        var saturation: CGFloat
        var key: String
        static let viewer = Style(radius: 0.05, saturation: 1.15, key: "v2")
    }

    static func cached(for path: String, style: Style = .viewer) -> CGImage? { cache[style.key + path] }

    /// Blurs under way, so a hover, a click and the viewer share one.
    private static var running: [String: Task<CGImage?, Never>] = [:]

    /// `pixels`: the asset's image when the caller already has it (a card's
    /// thumbnail on screen), which saves reading a thumbnail from disk.
    static func image(for path: String, style: Style = .viewer, pixels: CGImage? = nil) async -> CGImage? {
        let key = style.key + path
        if let hit = cache[key] { return hit }
        if let task = running[key] { return await task.value }
        let task = Task { () -> CGImage? in
            var source = pixels
            if source == nil {
                source = await ImageCache.shared.thumbnail(for: path, maxSize: 200)?
                    .cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            guard let source else { return nil }
            return await Task.detached(priority: .userInitiated) { blur(source, style: style) }.value
        }
        running[key] = task
        let blurred = await task.value
        running[key] = nil
        if let blurred, cache[key] == nil {
            cache[key] = blurred
            order.append(key)
            // 16 KB each; the badges in the grid keep theirs here, too.
            if order.count > 400 { cache[order.removeFirst()] = nil }
        }
        return blurred
    }

    /// Makes the backdrop ahead of the click, while the pointer is on the card.
    static func prepare(_ path: String, pixels: CGImage?) {
        guard !path.isEmpty, let pixels, cached(for: path) == nil, running[Style.viewer.key + path] == nil else { return }
        Task { _ = await image(for: path, pixels: pixels) }
    }

    /// Same look as the old live blur over a window-sized copy: the radius is
    /// the same share of the image width.
    nonisolated private static func blur(_ cg: CGImage, style: Style) -> CGImage? {
        let input = CIImage(cgImage: cg)
        let longest = max(input.extent.width, input.extent.height)
        guard longest > 0 else { return nil }
        let scale = 64 / longest
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let extent = small.extent
        let radius = extent.width * style.radius
        let output = small
            .clampedToExtent()
            .applyingGaussianBlur(sigma: radius)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: style.saturation])
            .cropped(to: extent)
        return context.createCGImage(output, from: extent)
    }
}

private extension NSColor {
    /// The color of one theme, for layers (they don't follow it themselves).
    func resolved(dark: Bool) -> NSColor {
        var color = self
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            color = usingColorSpace(.sRGB) ?? self
        }
        return color
    }
}
