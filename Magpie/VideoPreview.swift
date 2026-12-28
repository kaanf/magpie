//
//  VideoPreview.swift
//  Magpie
//
//  A video in the grid plays silently in its card while the pointer rests on it.
//
//  Kept cheap: one player for the whole app, made for the first video; nothing
//  is opened until the pointer has rested, and nothing plays while the grid
//  scrolls or zooms (a card is not hovered then). When the pointer leaves, the
//  file and its decoder are let go. Core Animation shows the frames; no code of
//  ours runs while it plays.
//

import AppKit
import AVFoundation

@MainActor
final class VideoPreview {
    static let shared = VideoPreview()

    /// Passing over cards must not open files.
    private static let rest = Duration.milliseconds(220)
    private static let fade = 0.18
    /// The card's still picture is taken here (ImageCache): it starts to move
    /// instead of jumping to the first frame.
    private static let still = CMTime(seconds: 1, preferredTimescale: 60)

    private lazy var player: AVPlayer = {
        let player = AVPlayer()
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        return player
    }()
    private lazy var layer: AVPlayerLayer = {
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        layer.opacity = 0
        // An HDR video must not outshine the page.
        layer.preferredDynamicRange = .standard
        return layer
    }()

    private weak var card: CardLayer?
    private var task: Task<Void, Never>?
    private var ready: NSKeyValueObservation?
    private var loop: NSObjectProtocol?
    /// Counts starts and stops: what was asked for earlier is dropped.
    private var run = 0

    private init() {
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop() }
            }
        }
    }

    func start(on card: CardLayer, path: String) {
        guard !path.isEmpty, !MotionPreference.isReduced, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        if self.card === card { return }
        stop()
        self.card = card
        let run = run
        task = Task { [weak self] in
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled else { return }
            // Read off the main thread, so that the player finds it all there.
            let asset = AVURLAsset(url: FileManagerHelper.absolutePath(for: path))
            guard let (isPlayable, length) = try? await asset.load(.isPlayable, .duration), isPlayable,
                  let self, self.run == run, !Task.isCancelled else { return }
            play(asset, from: length.seconds > 1.5 ? Self.still : .zero, run: run)
        }
    }

    /// `card`: only if it is the one that plays.
    func stop(_ card: CardLayer? = nil) {
        guard let current = self.card, card == nil || card === current else { return }
        run += 1
        self.card = nil
        task?.cancel()
        task = nil
        ready = nil
        if let loop { NotificationCenter.default.removeObserver(loop) }
        loop = nil
        // Never got as far as playing.
        guard player.currentItem != nil else { return }
        player.pause()
        let run = run
        show(false) { [weak self] in
            guard let self, self.run == run else { return }
            letGo()
        }
    }

    private func letGo() {
        layer.removeFromSuperlayer()
        player.replaceCurrentItem(with: nil)
    }

    private func play(_ asset: AVURLAsset, from start: CMTime, run: Int) {
        guard let card else { return }
        #if DEBUG
        let began = CACurrentMediaTime()
        defer { print(String(format: "PREVIEW start %.1f ms on the main thread", (CACurrentMediaTime() - began) * 1000)) }
        #endif
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAllAnimations()
        layer.opacity = 0
        card.insertPreview(layer)
        CATransaction.commit()
        player.replaceCurrentItem(with: item)
        if start > .zero { player.seek(to: start) }
        loop = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.player.seek(to: .zero)
            }
        }
        // Transparent until there is a frame: the still picture stays below.
        ready = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.run == run, self.layer.isReadyForDisplay else { return }
                self.ready = nil
                // Muted anyway; without the track it isn't even decoded.
                for track in item.tracks where track.assetTrack?.mediaType == .audio { track.isEnabled = false }
                self.player.play()
                self.show(true)
            }
        }
    }

    private func show(_ isShown: Bool, then: (() -> Void)? = nil) {
        let target: Float = isShown ? 1 : 0
        let from = layer.presentation()?.opacity ?? layer.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(then)
        layer.opacity = target
        if from != target {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = from
            fade.toValue = target
            fade.duration = Self.fade
            layer.add(fade, forKey: "fade")
        }
        CATransaction.commit()
    }
}
