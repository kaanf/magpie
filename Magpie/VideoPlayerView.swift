//
//  VideoPlayerView.swift
//  Magpie
//
//  AppKit's player with its own controls. Not SwiftUI's `VideoPlayer`: with it
//  the app was not linked to AVKit itself, and aborted as soon as a video was
//  opened (the superclass of its player view was missing).
//
//  In the viewer it lies on the video's still picture (ViewerImageLayer), which
//  flies in from the grid like any image; the player fades in once that has
//  landed and the video has a frame to show.
//

import AVKit
import SwiftUI

/// The player over the still picture: gone at once when the picture flies back.
final class VideoCover {
    fileprivate weak var view: AVPlayerView?

    func hide() {
        view?.player?.pause()
        view?.isHidden = true
    }
}

struct VideoPlayerView: NSViewRepresentable {
    let player: AVPlayer
    let cover: VideoCover

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.alphaValue = 0
        view.player = player
        cover.view = view
        context.coordinator.showWhenReady(view)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        guard view.player !== player else { return }
        view.player?.pause()
        view.player = player
    }

    /// The sound must not go on after the viewer is closed.
    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        view.player?.pause()
        view.player = nil
    }

    @MainActor
    final class Coordinator {
        private var observation: NSKeyValueObservation?
        private var isShown = false

        /// Before its first frame the player is black.
        func showWhenReady(_ view: AVPlayerView) {
            observation = view.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self, weak view] _, _ in
                DispatchQueue.main.async {
                    guard let view, view.isReadyForDisplay else { return }
                    self?.show(view)
                }
            }
            // A file that can't be played never gets ready: the player says so.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak view] in
                if let view { self?.show(view) }
            }
        }

        private func show(_ view: AVPlayerView) {
            guard !isShown else { return }
            isShown = true
            observation = nil
            NSAnimationContext.runAnimationGroup { context in
                context.duration = MotionPreference.isReduced ? 0 : 0.2
                view.animator().alphaValue = 1
            }
        }
    }
}
