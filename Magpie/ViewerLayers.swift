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
/// corners, a soft shadow (with a shadow path, so it costs nothing per frame).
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

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> ViewerImageView { ViewerImageView() }

    func updateNSView(_ view: ViewerImageView, context: Context) {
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
    private let frameLayer = CALayer()   // shadow + transform
    private let imageLayer = CALayer()   // the pixels, clipped to the corners
    private var cgImage: CGImage?
    private var pixelSize: CGSize = .zero
    /// The asset whose pixels are on screen (may lag `update`'s id while the
    /// next image loads: the old one stays until the new one cross-fades in).
    private var displayedID: UUID?
    private var zoom: CGFloat = 1
    private var offset: CGSize = .zero
    private var fitWidth: CGFloat?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        frameLayer.shadowColor = NSColor.black.cgColor
        imageLayer.cornerRadius = 10
        imageLayer.cornerCurve = .continuous
        imageLayer.masksToBounds = true
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        imageLayer.borderWidth = 0.5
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

    func update(image: NSImage?, assetID: UUID?, zoom: CGFloat, offset: CGSize, fitWidth: CGFloat?, dark: Bool, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.shadowOpacity = dark ? 0.40 : 0.10
        frameLayer.shadowRadius = dark ? 28 : 20
        frameLayer.shadowOffset = CGSize(width: 0, height: dark ? 14 : 8)
        imageLayer.borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.08).cgColor

        let newImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        if newImage !== cgImage {
            // A different asset cross-fades; the same asset getting its sharp
            // full-size image swaps in place.
            if cgImage == nil, displayedID == nil, newImage != nil {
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
                fade.duration = 0.18
                frameLayer.add(fade, forKey: "contents")
            }
            imageLayer.contents = newImage
            cgImage = newImage
            if let image, image.size.width > 0, image.size.height > 0 {
                pixelSize = image.size
            }
            frameLayer.isHidden = newImage == nil
            displayedID = assetID
        }
        CATransaction.commit()

        self.zoom = zoom
        self.offset = offset
        self.fitWidth = fitWidth
        relayout(animated: animated)
    }

    private func relayout(animated: Bool) {
        let boxWidth = fitWidth.flatMap { $0 > 0 ? $0 : nil } ?? bounds.width
        guard pixelSize.width > 0, pixelSize.height > 0, boxWidth > 0, bounds.height > 0 else { return }
        let scale = min(boxWidth / pixelSize.width, bounds.height / pixelSize.height)
        let size = CGSize(width: pixelSize.width * scale, height: pixelSize.height * scale)

        let frameBounds = CGRect(origin: .zero, size: size)
        // The view's leading edge stays put while the inspector slides, so the
        // centre of the final box is stable in this view's coordinates.
        let position = CGPoint(x: boxWidth / 2, y: bounds.midY)
        let shadowPath = CGPath(roundedRect: frameBounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
        let imagePosition = CGPoint(x: size.width / 2, y: size.height / 2)
        let transform = CATransform3DConcat(
            CATransform3DMakeScale(zoom, zoom, 1),
            CATransform3DMakeTranslation(offset.width, offset.height, 0)
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        set(frameLayer, "bounds", NSValue(rect: frameBounds), changed: frameLayer.bounds != frameBounds, animated: animated)
        set(frameLayer, "position", NSValue(point: position), changed: frameLayer.position != position, animated: animated)
        set(frameLayer, "shadowPath", shadowPath, changed: frameLayer.shadowPath != shadowPath, animated: animated)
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

/// The viewer's ambient backdrop: the asset blurred, saturated and scaled
/// past the window edges. A pre-blurred 64 px image stretched by the GPU,
/// cross-faded when the asset changes.
struct ViewerBackdropLayer: NSViewRepresentable {
    let image: CGImage?
    var opacity: Float = 0.55
    /// How far past the edges the image extends (0.1 = 1.2× like `.scaleEffect(1.2)`).
    var overscan: CGFloat = 0.1

    func makeNSView(context: Context) -> ViewerBackdropView { ViewerBackdropView() }

    func updateNSView(_ view: ViewerBackdropView, context: Context) {
        view.overscan = overscan
        view.setOpacity(opacity)
        view.show(image)
    }
}

final class ViewerBackdropView: NSView {
    private let imageLayer = CALayer()
    private var current: CGImage?
    var overscan: CGFloat = 0.1 {
        didSet { if overscan != oldValue { needsLayout = true } }
    }

    func setOpacity(_ value: Float) {
        guard imageLayer.opacity != value else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.opacity = value
        CATransaction.commit()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.magnificationFilter = .linear
        imageLayer.opacity = 0.55
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // 1.2× like the old `.scaleEffect(1.20)`: the blurred edges stay outside.
        imageLayer.frame = bounds.insetBy(dx: -bounds.width * overscan, dy: -bounds.height * overscan)
        CATransaction.commit()
    }

    func show(_ image: CGImage?) {
        guard image !== current else { return }
        if current != nil || image != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.3
            imageLayer.add(fade, forKey: "contents")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        CATransaction.commit()
        current = image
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
        /// The viewer: old live `.blur(radius: 60).saturation(1.5)` at 1.2×.
        static let viewer = Style(radius: 0.036, saturation: 1.5, key: "v")
        /// The library window: old live `.blur(radius: 76).saturation(1.12)` at 1.24×.
        static let library = Style(radius: 0.045, saturation: 1.12, key: "l")
    }

    static func cached(for path: String, style: Style = .viewer) -> CGImage? { cache[style.key + path] }

    static func image(for path: String, style: Style = .viewer) async -> CGImage? {
        let key = style.key + path
        if let hit = cache[key] { return hit }
        guard let thumb = await ImageCache.shared.thumbnail(for: path, maxSize: 200),
              let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let blurred = await Task.detached(priority: .userInitiated) { blur(cg, style: style) }.value
        if let blurred {
            cache[key] = blurred
            order.append(key)
            if order.count > 48 { cache[order.removeFirst()] = nil }
        }
        return blurred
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
