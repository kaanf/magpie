//
//  MenuStage.swift
//  Magpie
//
//  The bottom menu's frosted capsule, and the stage on which it changes
//  (MenuStretch). Between the icons and a field it takes pictures of the old and
//  the new content, works out the whole movement at once and hands it to Core
//  Animation: the system plays it, however busy the app is. The real content is built below meanwhile, all
//  but invisible, and takes over at the end. In the other changes SwiftUI stretches the menu, and the
//  glass only gets its shape here.
//
//  Nothing of the content is drawn while the stage plays: SwiftUI drew shadow and
//  glass again for every new width, and each drawing waited 5–28 ms for the
//  window server (Instruments, Animation Hitches).
//

import SwiftUI

struct MenuStage: NSViewRepresentable {
    let change: MenuChange
    /// Runs that are over: of the text, which is ready first, and of the rest.
    let textRun: Int
    let doneRun: Int
    let onStart: (Int) -> Void
    let onText: (Int) -> Void
    let onDone: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> MenuStageView { MenuStageView() }

    func updateNSView(_ view: MenuStageView, context: Context) {
        view.onStart = onStart
        view.onText = onText
        view.onDone = onDone
        view.isDark = colorScheme == .dark
        view.show(change, textRun: textRun, doneRun: doneRun)
    }
}

final class MenuStageView: NSView {
    var isDark: Bool? { didSet { if isDark != oldValue { applyColors(); prepareSoon() } } }
    var onStart: (Int) -> Void = { _ in }
    var onText: (Int) -> Void = { _ in }
    var onDone: (Int) -> Void = { _ in }

    /// Everything stands in here, around its centre: this view gets its new size
    /// in the middle of the movement.
    private let root = NSView()
    private static let rootWidth: CGFloat = 1200
    private let shadowLayer = CALayer()
    /// Cuts the blur to the capsule: at rest by its corners, in movement by
    /// `outline`, which the system's blur follows just as well.
    private let capsule = NSView()
    private let outline = CAShapeLayer()
    /// Of the moving glass, with nothing below it. At rest a picture does.
    private let liquidShadow = CALayer()
    private let liquidShadowHole = CAShapeLayer()
    private let blur = NSVisualEffectView()
    private let tint = NSView()
    private let actors = NSView()
    private var textActor: CALayer?
    private var shadowPicture: SoftShadow?

    private var change: MenuChange?
    private var run = 0
    /// To be played in the coming layout, outside SwiftUI's update.
    private var isPending = false
    private var isPlaying = false
    private var started: CFTimeInterval = 0
    private var placedWidth: CGFloat = 0
    private var keyMonitor: Any?
    private var stretch: MenuStretch?
    /// A change SwiftUI is stretching the menu for.
    private var drift: (start: CFTimeInterval, from: CGFloat)?

    private static let opening = Spring(response: 0.38, dampingRatio: 0.74)
    private static let closing = Spring(response: 0.30, dampingRatio: 0.86)
    private static let drifting = Spring(response: MagpieTheme.liquidSpring.response, dampingRatio: MagpieTheme.liquidSpring.damping)
    private static let duration = 0.72
    /// The text stands still and sharp from here on.
    private static let textDuration = 0.36
    private static let steps = 90

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        root.wantsLayer = true
        addSubview(root)
        root.layer?.addSublayer(shadowLayer)
        blur.material = .popover
        blur.blendingMode = .withinWindow
        blur.state = .active
        for view in [capsule, blur, tint, actors] { view.wantsLayer = true }
        capsule.layer?.masksToBounds = true
        capsule.addSubview(blur)
        capsule.addSubview(tint)
        root.addSubview(capsule)
        root.layer?.insertSublayer(liquidShadow, above: shadowLayer)
        liquidShadowHole.fillRule = .evenOdd
        liquidShadow.mask = liquidShadowHole
        liquidShadow.isHidden = true
        root.addSubview(actors)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Clicks belong to the buttons above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopKeyMonitor() }
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsLayout = true
    }

    func show(_ change: MenuChange, textRun: Int, doneRun: Int) {
        if self.change !== change {
            self.change = change
            change.onNewLook = { [weak self] in self?.prepareSoon() }
            prepareSoon()
        }
        if change.run != run {
            run = change.run
            isPending = change.isStaged
            drift = nil
            if !change.isStaged {
                clear()
                if change.isLiquid, placedWidth > 0 { startDrift() }
            }
            needsLayout = true
        } else if isPlaying {
            if doneRun == run { clear(); prepareSoon() } else if textRun == run { removeText() }
        }
    }

    override func layout() {
        super.layout()
        withoutActions {
            root.frame = CGRect(x: bounds.midX - Self.rootWidth / 2, y: 0, width: Self.rootWidth, height: bounds.height)
        }
        if isPending, bounds.width > 0 {
            isPending = false
            play()
        } else if !isPlaying {
            place(width: bounds.width)
        }
    }

    // MARK: - At rest

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func place(width: CGFloat) {
        placedWidth = width
        if let drift, let progress = driftProgress(drift) {
            // How far it will go in all, from how far it has got.
            let distance = (width - drift.from) / max(progress, 0.05)
            let pull = MenuStretch.pull(at: progress, distance: distance)
            let path = MenuStretch.outline(width: width, height: bounds.height, pull: pull)
            withoutActions {
                loosen(widest: width)
                outline.path = path
                liquidShadow.shadowPath = path
                liquidShadowHole.path = hole(around: path)
            }
            return
        }
        let frame = CGRect(x: (Self.rootWidth - width) / 2, y: 0, width: width, height: bounds.height)
        withoutActions {
            capsule.layer?.mask = nil
            liquidShadow.isHidden = true
            shadowLayer.isHidden = false
            capsule.frame = frame
            capsule.layer?.cornerRadius = bounds.height / 2
            blur.frame = capsule.bounds
            tint.frame = capsule.bounds
            actors.frame = root.bounds
            if let shadowPicture { shadowLayer.frame = shadowPicture.frame(around: frame) }
        }
    }

    /// All that the stage plays is as high as the menu at rest. This view may still
    /// have the height of what was there before: the places to drop on are higher.
    private var height: CGFloat { isPlaying ? FloatingMetrics.height : bounds.height }

    /// Glass wide enough for all of the movement; `outline` cuts it.
    private func loosen(widest: CGFloat) {
        let frame = CGRect(x: (Self.rootWidth - widest) / 2, y: 0, width: widest, height: height).insetBy(dx: -40, dy: -4)
        capsule.frame = frame
        capsule.layer?.cornerRadius = 0
        blur.frame = capsule.bounds
        tint.frame = capsule.bounds
        actors.frame = root.bounds
        outline.position = CGPoint(x: frame.width / 2, y: frame.height / 2)
        capsule.layer?.mask = outline
        shadowLayer.isHidden = true
        liquidShadow.isHidden = false
        liquidShadow.position = CGPoint(x: Self.rootWidth / 2, y: height / 2)
    }

    /// Seen through the glass, a shadow would only make it dirty.
    private func hole(around path: CGPath) -> CGPath {
        let hole = CGMutablePath()
        hole.addRect(CGRect(x: -Self.rootWidth / 2, y: -100, width: Self.rootWidth, height: 200))
        hole.addPath(path)
        return hole
    }

    private func startDrift() {
        drift = (CACurrentMediaTime(), placedWidth)
        let run = run
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.run == run else { return }
            drift = nil
            needsLayout = true
        }
    }

    private func driftProgress(_ drift: (start: CFTimeInterval, from: CGFloat)) -> CGFloat? {
        let time = CACurrentMediaTime() - drift.start
        guard time < 0.7 else { return nil }
        return Self.drifting.value(target: 1.0, time: time)
    }

    private func applyColors() {
        let isDark = isDark ?? false
        shadowPicture = .menu(dark: isDark)
        withoutActions {
            shadowPicture?.apply(to: shadowLayer)
            // As in `SoftShadow.menu`.
            liquidShadow.shadowColor = .black
            liquidShadow.shadowRadius = isDark ? 12 : 11
            liquidShadow.shadowOffset = CGSize(width: 0, height: isDark ? -8 : -6)
            liquidShadow.shadowOpacity = isDark ? 0.50 : 0.14
            NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                tint.layer?.backgroundColor = NSColor(MagpieTheme.floating).withAlphaComponent(FloatingMetrics.tint).cgColor
            }
        }
        needsLayout = true
    }

    private func clear() {
        isPlaying = false
        stretch = nil
        stopKeyMonitor()
        withoutActions {
            actors.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            textActor = nil
            for layer in [outline, liquidShadow, liquidShadowHole] { layer.removeAllAnimations() }
        }
        needsLayout = true
    }

    private func removeText() {
        stopKeyMonitor()
        withoutActions { textActor?.removeFromSuperlayer() }
        textActor = nil
    }

    // MARK: - Pictures

    /// The latest ones, newest last. Taking them costs a frame or two, so it
    /// happens while the menu rests and not at the click.
    private var pictures: [(key: PictureKey, picture: MenuPicture)] = []
    private var preparation: Task<Void, Never>?

    private struct PictureKey: Equatable, Sendable {
        var look: String
        var text: String
        var width: CGFloat
        var isDark: Bool
        var scale: CGFloat
    }

    /// Of the room there is, a field takes what it needs.
    private var room: CGFloat {
        max(placedWidth, (window?.contentView?.bounds.width ?? bounds.width) / UserDefaultsZoom.value - 32)
    }

    private func key(of state: MenuChange.State, width: CGFloat) -> PictureKey {
        PictureKey(look: state.look, text: state.text,
                   width: state.content.isField ? min(width, SearchField.width).rounded() : 0,
                   isDark: isDark ?? false, scale: (window?.backingScaleFactor ?? 2) * UserDefaultsZoom.value)
    }

    private func shot(of state: MenuChange.State, width: CGFloat, for key: PictureKey) -> MenuPicture.Shot? {
        MenuPicture.shot(of: state, width: state.content.isField ? key.width : width, isDark: key.isDark, scale: key.scale)
    }

    private func keep(_ picture: MenuPicture, for key: PictureKey) {
        guard !key.look.isEmpty else { return }
        pictures.removeAll { $0.key == key }
        pictures.append((key, picture))
        if pictures.count > 8 { pictures.removeFirst() }
    }

    /// Ready, or taken now.
    private func picture(of state: MenuChange.State, width: CGFloat) -> MenuPicture? {
        let key = key(of: state, width: width)
        if !key.look.isEmpty, let ready = pictures.first(where: { $0.key == key }) { return ready.picture }
        guard let shot = shot(of: state, width: width, for: key) else { return nil }
        let picture = MenuPicture(shot)
        keep(picture, for: key)
        return picture
    }

    /// Once nothing has changed for a moment: not at every letter, and not
    /// while a page is changing.
    private func prepareSoon() {
        preparation?.cancel()
        guard !MotionPreference.isReduced else { return }
        preparation = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, let change, let now = change.now else { return }
            for state in [now] + change.upcoming() where !state.look.isEmpty {
                guard !isPlaying, !isPending, window != nil else { return }
                let width = state.content == now.content && state.content.isField ? placedWidth : room
                let key = key(of: state, width: width)
                if pictures.contains(where: { $0.key == key }) { continue }
                guard let shot = shot(of: state, width: width, for: key) else { continue }
                let picture = await Task.detached(priority: .utility) { MenuPicture(shot) }.value
                keep(picture, for: key)
                // One at a time, so that none of them costs more than a frame.
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
            }
        }
    }

    // MARK: - The movement

    private func play() {
        guard let change, let before = change.before, let now = change.now else { return }
        // Turned round halfway: it starts from the width on screen, and what
        // was only half there leaves from there.
        var fromWidth = placedWidth
        var presence: CGFloat = 1
        var startPull: CGFloat = 0
        if isPlaying, let stretch {
            let progress = Self.progress(at: CACurrentMediaTime() - started, opens: stretch.opens)
            fromWidth = stretch.width(at: progress)
            startPull = stretch.pull(at: progress)
            presence = MenuStretch.smooth(progress * 1.2)
        }
        clear()
        let room = room
        guard fromWidth > 0,
              let old = picture(of: before, width: before.content.isField ? placedWidth : room),
              let new = picture(of: now, width: room),
              // Opened and closed again before anything was seen.
              abs(new.size.width - fromWidth) > 1
        else {
            let run = run
            DispatchQueue.main.async { [weak self] in self?.onDone(run) }
            return
        }
        let toWidth = new.size.width

        let opens = now.content.isField
        let stretch = MenuStretch(opens: opens, small: (opens ? old : new).size.width, large: (opens ? new : old).size.width,
                                  from: fromWidth, to: toWidth, startPull: startPull)
        self.stretch = stretch
        isPlaying = true
        started = CACurrentMediaTime()
        placedWidth = toWidth
        withoutActions {
            loosen(widest: max(fromWidth, toWidth))
            let paths = Self.progresses(opens: opens).map { stretch.outline(at: $0, height: height) }
            animate(outline, "path", paths)
            animate(liquidShadow, "shadowPath", paths)
            animate(liquidShadowHole, "path", paths.map(hole))
            add(old, stretch: stretch, isLeaving: true, presence: presence)
            add(new, stretch: stretch, isLeaving: false, presence: 1)
        }
        let run = run
        // Two frames later: at once, it still came before the first picture was sent.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in
            guard let self, self.run == run else { return }
            onStart(run)
        }
        if opens {
            startKeyMonitor(run)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.textDuration) { [weak self] in
                guard let self, self.run == run, isPlaying else { return }
                onText(run)
            }
        }
        finish(run, after: Self.duration)
    }

    private func finish(_ run: Int, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.run == run else { return }
            onDone(run)
        }
    }

    private static func progress(at time: Double, opens: Bool) -> CGFloat {
        guard time < duration else { return 1 }
        let spring = opens ? opening : closing
        // Ends exactly at 1.
        return spring.value(target: 1.0, time: max(0, time)) / spring.value(target: 1.0, time: duration)
    }

    private static let openingProgresses = (0...steps).map { progress(at: duration * Double($0) / Double(steps), opens: true) }
    private static let closingProgresses = (0...steps).map { progress(at: duration * Double($0) / Double(steps), opens: false) }
    private static func progresses(opens: Bool) -> [CGFloat] { opens ? openingProgresses : closingProgresses }

    /// The whole movement of one property, worked out beforehand.
    private func animate(_ layer: CALayer, _ keyPath: String, _ values: [Any]) {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.duration = Self.duration
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: keyPath)
    }

    private func add(_ picture: MenuPicture, stretch: MenuStretch, isLeaving: Bool, presence: CGFloat) {
        for piece in picture.pieces {
            let looks = Self.progresses(opens: stretch.opens).map {
                stretch.look(at: $0, x: piece.x, isText: piece.isText, isLeaving: isLeaving)
            }
            let actor = CALayer()
            actor.bounds.size = piece.size
            actor.position = CGPoint(x: Self.rootWidth / 2 + piece.x, y: height / 2 + piece.y)
            for (index, image) in piece.images.enumerated() {
                let layer = CALayer()
                layer.contents = image.image
                layer.bounds.size = image.size
                layer.position = CGPoint(x: piece.size.width / 2, y: piece.size.height / 2)
                actor.addSublayer(layer)
                animate(layer, "opacity", looks.map { $0.opacity * presence * MenuPicture.weight(of: index, blur: $0.blur) })
            }
            let x = actor.position.x
            animate(actor, "position.x", looks.map { x + $0.offset })
            animate(actor, "transform.scale", looks.map { $0.scale })
            actors.layer?.addSublayer(actor)
            if piece.isText, !isLeaving { textActor = actor }
        }
    }

    // MARK: - Typing

    /// Whoever types at once sees the real field at once.
    private func startKeyMonitor(_ run: Int) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if let self, self.run == run, event.keyCode != 53 { onText(run) }
            return event
        }
    }

    private func stopKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

private enum UserDefaultsZoom {
    static var value: CGFloat {
        let zoom = UserDefaults.standard.double(forKey: "uiZoom")
        return zoom > 0 ? zoom : 1
    }
}
