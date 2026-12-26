//
//  HeroTransition.swift
//  Magpie
//
//  The library ↔ viewer transition: the grid behaves like one camera.
//
//  Open: every card on screen is pushed straight away from the clicked card,
//  as if the growing image shoved it aside, and fades. Cards keep their size;
//  near cards travel a little further than far ones. The clicked card itself
//  flies into the viewer's image frame on the same spring.
//  Close: the same backwards — the image flies back into its card and the
//  others gather in around it.
//
//  Everything runs on Core Animation (render server): the grid cards get a
//  transform + opacity animation (CardCanvasView.scatter/gather), and the
//  flying image is a single temporary layer in a window-level overlay above
//  all SwiftUI content (HeroFlight). The viewer's own image layer stays
//  hidden while the flying copy is in the air and takes over when it lands.
//
//  Who does what:
//  - CardCanvasView sees the viewer open/close through its `selectedID`
//    (nil → id, id → nil), scatters/gathers, and offers the card's frame and
//    pixels (`heroSource`).
//  - ViewerImageView claims the flight when it first shows an asset that was
//    just opened from the grid, and says where the image will sit.
//
//  Reduce Motion: no transition (the viewer just fades as before).
//  Slow motion for checking: `--args -debugHeroSlow YES` (DEBUG, 6× slower).
//

import AppKit
import QuartzCore

/// What flies: the card's pixels and its frame in window coordinates.
struct HeroSource {
    let contents: CGImage
    let windowRect: CGRect
}

enum HeroMotion {
    // The numbers below were measured frame by frame from a recording of Atlas.

    /// The one spring of the transition: flying image and pushed cards.
    static let response = 0.24
    static let damping = 0.85
    /// Cuts the spring's invisible tail.
    static let settle = 0.36

    /// Cards fade at a constant rate: out while they leave, in while they return.
    static let fadeOut = 0.15
    static let fadeIn = 0.20

    /// The viewer's blurred backdrop lies under the cards (ViewerStageBackdrop),
    /// so it starts with the push-out and needs no delay.
    static let backdropIn = 0.15
    static let backdropOut = 0.20
    /// The viewer's own controls on close.
    static let viewerOut = 0.10

    /// Push distance per point the image's diagonal grows, and the distance
    /// over which the push weakens (÷ e).
    static let pushPerGrowth: CGFloat = 0.84
    static let pushFalloff: CGFloat = 840

    /// Corner radius of a grid card and of the viewer's image.
    static let cardCorner: CGFloat = 12
    static let viewerCorner: CGFloat = 10

    /// 1 normally; 6 with `-debugHeroSlow YES` (DEBUG) to watch the motion.
    static var slow: Double {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "debugHeroSlow") ? 6 : 1
        #else
        return 1
        #endif
    }

    static var allowed: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "debugHeroOff") { return false }
        #endif
        return !MotionPreference.isReduced
    }

    /// The transition's spring for one property.
    static func spring(_ keyPath: String) -> CASpringAnimation {
        let response = response * slow
        let stiffness = pow(2 * .pi / response, 2)
        let a = CASpringAnimation(keyPath: keyPath)
        a.mass = 1
        a.stiffness = stiffness
        a.damping = 2 * damping * sqrt(stiffness)
        a.initialVelocity = 0
        a.duration = settle * slow
        return a
    }

    static func fade(duration: Double) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.duration = duration * slow
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        return a
    }

    /// How far the closest cards are pushed when `card` grows to fit `stage`.
    static func push(card: CGSize, stage: CGSize) -> CGFloat {
        guard card.width > 0, card.height > 0, stage.width > 0, stage.height > 0 else { return 0 }
        let scale = min(stage.width / card.width, stage.height / card.height)
        return max(200, hypot(card.width, card.height) * (scale - 1) * pushPerGrowth)
    }

    /// A card centred at `p`, pushed straight away from `a` (canvas coordinates).
    static func pushed(center p: CGPoint, anchor a: CGPoint, push: CGFloat) -> CATransform3D {
        let dx = p.x - a.x, dy = p.y - a.y
        let distance = hypot(dx, dy)
        guard distance > 1 else { return CATransform3DIdentity }
        let travel = push * exp(-distance / pushFalloff)
        return CATransform3DMakeTranslation(dx / distance * travel, dy / distance * travel, 0)
    }
}

// MARK: - Coordinator

@MainActor
final class HeroTransition {
    static let shared = HeroTransition()

    /// The grid that opened the viewer last.
    weak var canvas: CardCanvasView?
    /// The viewer's image view on screen (or still fading out).
    weak var viewer: ViewerImageView?

    private var flight: HeroFlight?
    /// The viewer has taken over steering the flight (or it is closing).
    private var claimed = false

    // MARK: Open

    /// Called with the push-out, in the same frame: the image leaves towards
    /// where the viewer is expected to put it. The viewer itself needs a few
    /// frames to build; it then corrects the course (`startOpen`).
    func takeOff(canvas: CardCanvasView, assetID: UUID, towards estimate: CGRect, dark: Bool) {
        finishFlight()
        guard let window = canvas.window, let source = canvas.heroSource(for: assetID),
              let flight = HeroFlight(window: window, contents: source.contents,
                                      from: source.windowRect, corner: HeroMotion.cardCorner, dark: dark) else { return }
        self.flight = flight
        claimed = false
        canvas.setHeroHidden(assetID, true)
        flight.fly(to: estimate, corner: HeroMotion.viewerCorner, lifted: true)
        // No viewer picked it up (should not happen): don't leave it hanging.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 * HeroMotion.slow) { [weak self, weak canvas, weak flight] in
            guard let self, let flight, self.flight === flight, !self.claimed else { return }
            canvas?.setHeroHidden(assetID, false)
            // Never leave an open viewer without its image.
            self.viewer?.heroFinished()
            self.endFlight(fadeOut: true)
        }
    }

    /// Asked by the viewer the first time it shows `assetID`. Returns the
    /// card to fly from when the viewer was just opened from a visible card.
    func claimOpen(assetID: UUID) -> HeroSource? {
        guard HeroMotion.allowed, let canvas, canvas.takeOpening(assetID) else { return nil }
        return canvas.heroSource(for: assetID)
    }

    /// Starts the open flight; the viewer's image is hidden until it lands.
    func startOpen(_ source: HeroSource, to target: CGRect, viewer: ViewerImageView) {
        guard let window = viewer.window else { viewer.heroFinished(); return }
        guard let flight = flight ?? HeroFlight(window: window, contents: source.contents,
                                                from: source.windowRect, corner: HeroMotion.cardCorner,
                                                dark: canvas?.isDark ?? false) else {
            viewer.heroFinished()
            return
        }
        self.flight = flight
        claimed = true
        if let assetID = viewer.heroAssetID { canvas?.setHeroHidden(assetID, true) }
        flight.onLand = { [weak self, weak viewer] in
            guard let self else { return }
            // Hand over to the viewer's own (sharper) image with a short
            // cross-fade; it may still be loading — then wait for it.
            if let viewer, !viewer.hasImage {
                viewer.onFirstImage = { [weak self, weak viewer] in
                    viewer?.heroFinished()
                    self?.endFlight(fadeOut: true)
                }
                return
            }
            viewer?.heroFinished()
            self.endFlight(fadeOut: true)
        }
        flight.fly(to: target, corner: HeroMotion.viewerCorner, lifted: true)
    }

    /// The viewer's image frame moved while the copy is in the air (the
    /// window inspector sliding in): steer to the new spot.
    func retarget(_ target: CGRect, viewer: ViewerImageView) {
        guard let flight, flight.target.map({ !$0.isClose(to: target) }) ?? false else { return }
        flight.fly(to: target, corner: HeroMotion.viewerCorner, lifted: true)
    }

    // MARK: Close

    /// The viewer closed on `assetID`. Flies its image back into the card
    /// when both are on screen. Returns false when there is nothing to fly.
    @discardableResult
    func startClose(canvas: CardCanvasView, assetID: UUID) -> Bool {
        guard HeroMotion.allowed, let card = canvas.heroSource(for: assetID) else {
            finishFlight()
            return false
        }
        // Closed mid-open: the copy still in the air turns around.
        if let flight {
            claimed = true
            viewer?.onFirstImage = nil
            viewer?.hideForHero()
            canvas.setHeroHidden(assetID, true)
            flight.onLand = { [weak self, weak canvas] in
                canvas?.setHeroHidden(assetID, false)
                self?.endFlight(fadeOut: true)
            }
            flight.fly(to: card.windowRect, corner: HeroMotion.cardCorner, lifted: false)
            return true
        }
        guard let viewer, viewer.window === canvas.window, viewer.heroAssetID == assetID,
              let from = viewer.heroCloseSource(), let window = canvas.window,
              let flight = HeroFlight(window: window, contents: from.contents,
                                      from: from.windowRect, corner: HeroMotion.viewerCorner,
                                      dark: canvas.isDark, lifted: true)
        else { return false }
        self.flight = flight
        viewer.hideForHero()
        canvas.setHeroHidden(assetID, true)
        flight.onLand = { [weak self, weak canvas] in
            canvas?.setHeroHidden(assetID, false)
            // The card is identical, so the fade only shows where the copy
            // covered the navigation dock: the dock no longer pops back.
            self?.endFlight(fadeOut: true)
        }
        flight.fly(to: card.windowRect, corner: HeroMotion.cardCorner, lifted: false)
        return true
    }

    // MARK: Flight

    /// Lands whatever is in the air now (a new transition starts).
    private func finishFlight() {
        guard let flight else { return }
        let land = flight.onLand
        flight.onLand = nil
        land?()
        endFlight(fadeOut: false)
    }

    private func endFlight(fadeOut: Bool) {
        flight?.remove(fadeOut: fadeOut)
        flight = nil
    }
}

private extension CGRect {
    func isClose(to other: CGRect) -> Bool {
        abs(minX - other.minX) < 1 && abs(minY - other.minY) < 1
            && abs(width - other.width) < 1 && abs(height - other.height) < 1
    }
}

// MARK: - The flying image

/// A transparent view over the window's content (in the window's frame view,
/// above the SwiftUI content) holding one image layer. It ends at the toolbar
/// and clips there: a card half scrolled under the toolbar used to be drawn on
/// top of it until the copy landed.
private final class HeroOverlayView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class HeroFlight {
    private let overlay: HeroOverlayView
    private let layer = CALayer()
    /// The viewer image's shadow, growing in on the way there and out on the
    /// way back. Without it the shadow popped up when the copy landed.
    private let shadow = CALayer()
    private var token = 0
    var onLand: (() -> Void)?
    private(set) var target: CGRect?

    /// `rect` in window coordinates. `lifted`: starts with the viewer's shadow.
    init?(window: NSWindow, contents: CGImage, from rect: CGRect, corner: CGFloat, dark: Bool, lifted: Bool = false) {
        guard let frameView = window.contentView?.superview else { return nil }
        var area = frameView.bounds
        let toolbar = WindowChrome.shared.toolbarHeight
        area.size.height -= toolbar
        if frameView.isFlipped { area.origin.y += toolbar }
        overlay = HeroOverlayView(frame: area)
        overlay.autoresizingMask = [.width, .height]
        overlay.wantsLayer = true
        overlay.clipsToBounds = true
        frameView.addSubview(overlay, positioned: .above, relativeTo: nil)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = contents
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.cornerCurve = .continuous
        layer.cornerRadius = corner
        layer.minificationFilter = .trilinear
        layer.contentsScale = window.backingScaleFactor
        let local = overlay.convert(rect, from: nil)
        layer.bounds = CGRect(origin: .zero, size: local.size)
        layer.position = CGPoint(x: local.midX, y: local.midY)
        // Same hairline as the viewer's image.
        layer.borderWidth = 0.5
        layer.borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(0.08).cgColor
        if let soft = SoftShadow.viewer(dark: dark) {
            soft.apply(to: shadow)
            shadow.frame = soft.frame(around: local)
        }
        shadow.opacity = lifted ? 1 : 0
        overlay.layer?.addSublayer(shadow)
        overlay.layer?.addSublayer(layer)
        CATransaction.commit()
    }

    /// Flies to `rect` (window coordinates). Additive springs: a new target
    /// (the layout still settling, or closing mid-open) bends the motion that
    /// is already running. Restarting the spring from the current spot instead
    /// dropped its speed to zero on every call and the image crawled.
    func fly(to rect: CGRect, corner: CGFloat, lifted: Bool) {
        target = rect
        token += 1
        let current = token
        let local = overlay.convert(rect, from: nil)
        let old = (bounds: layer.bounds, position: layer.position, corner: layer.cornerRadius)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.token == current else { return }
                let land = self.onLand
                self.onLand = nil
                land?()
            }
        }
        layer.bounds = CGRect(origin: .zero, size: local.size)
        layer.position = CGPoint(x: local.midX, y: local.midY)
        layer.cornerRadius = corner
        // The shadow keeps its margin around the image: same offsets.
        let margin = shadow.bounds.width - old.bounds.width
        shadow.bounds = CGRect(x: 0, y: 0, width: local.width + margin, height: local.height + margin)
        shadow.position = layer.position
        let lift: Float = lifted ? 1 : 0
        if shadow.opacity != lift {
            let fade = HeroMotion.fade(duration: HeroMotion.response)
            fade.fromValue = (shadow.presentation() ?? shadow).opacity
            fade.toValue = lift
            shadow.opacity = lift
            shadow.add(fade, forKey: "hero.lift")
        }
        let offsets: [(String, Any, Any)] = [
            // Width and height on their own: a growing image has a negative
            // offset, and a CGRect with a negative size gets normalised.
            ("bounds.size.width", old.bounds.width - local.width, CGFloat(0)),
            ("bounds.size.height", old.bounds.height - local.height, CGFloat(0)),
            ("position",
             NSValue(point: CGPoint(x: old.position.x - local.midX, y: old.position.y - local.midY)),
             NSValue(point: .zero)),
            ("cornerRadius", old.corner - corner, CGFloat(0))
        ]
        for (key, from, to) in offsets {
            let a = HeroMotion.spring(key)
            a.isAdditive = true
            a.fromValue = from
            a.toValue = to
            layer.add(a, forKey: "hero.\(key).\(current)")
            if key != "cornerRadius" { shadow.add(a, forKey: "hero.\(key).\(current)") }
        }
        CATransaction.commit()
    }

    func remove(fadeOut: Bool) {
        guard fadeOut else {
            overlay.removeFromSuperview()
            return
        }
        let overlay = overlay
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated { overlay.removeFromSuperview() }
        }
        let fade = HeroMotion.fade(duration: 0.14)
        fade.fromValue = 1
        fade.toValue = 0
        layer.opacity = 0
        layer.add(fade, forKey: "hero.fade")
        // The viewer's own, identical shadow is there already: two would show
        // as a dark blink.
        CATransaction.setDisableActions(true)
        shadow.isHidden = true
        CATransaction.commit()
    }
}
