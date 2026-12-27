//
//  CachedImageView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI

struct CachedImageView: View {
    let relativePath: String
    let maxSize: CGFloat? // nil means load full image
    /// How the image fills its frame. `.fit` (default) keeps the whole image
    /// visible; `.fill` crops it to the frame — used for square collection tiles.
    var contentMode: ContentMode = .fit
    /// While loading, fill with this color (the image's dominant color) instead
    /// of a spinner, so a card that scrolls or zooms into view is never empty.
    var placeholderTint: Color? = nil

    /// Core Animation shows the picture (always filling, cropped). SwiftUI
    /// may paint its own `Image` again while something around it animates.
    /// Not for views drawn by `ImageRenderer`, it leaves AppKit views out.
    var usesLayer = false

    @State private var image: NSImage?
    @State private var loadedPath: String? // which path the displayed image belongs to
    /// Pixel bucket of the displayed image (Int.max = full image). Lets a growing
    /// `maxSize` (e.g. zooming in on a board) upgrade to a sharper thumbnail.
    @State private var loadedBucket: Int = 0
    @State private var isLoading = false
    @State private var hasFailed = false
    @State private var loadTask: Task<Void, Never>?

    var body: some View {
        Group {
            if let image, usesLayer {
                LayerImage(image: image)
            } else if let image = image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .frame(maxWidth: contentMode == .fit ? .infinity : nil)
            } else if hasFailed {
                fallbackPlaceholder
            } else if let placeholderTint {
                Rectangle().fill(placeholderTint)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(MagpieTheme.fg(0.04))
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .onAppear {
            loadImage()
        }
        .onChange(of: relativePath) { _, _ in
            loadImage()
        }
        .onChange(of: maxSize) { _, _ in
            loadImage()
        }
        .onDisappear {
            loadTask?.cancel()
        }
    }

    /// Best synchronously-available cached image for the current path, or nil.
    /// Prefers one at least as sharp as wanted; otherwise falls back to the
    /// sharpest smaller one, so a card re-created by a relayout (column count
    /// change) shows its picture at once instead of a blank placeholder.
    private func bestCachedImage() -> (image: NSImage, bucket: Int)? {
        if let cached = ImageCache.shared.cachedFullImage(for: relativePath) {
            return (cached, Int.max)
        }
        guard let maxSize = maxSize else { return nil }
        let wanted = ImageCache.bucket(for: maxSize)
        for bucket in ImageCache.thumbnailBuckets.reversed() where bucket >= wanted {
            if let cached = ImageCache.shared.cachedThumbnail(for: relativePath, maxSize: CGFloat(bucket)) {
                return (cached, bucket)
            }
        }
        for bucket in ImageCache.thumbnailBuckets.reversed() where bucket < wanted {
            if let cached = ImageCache.shared.cachedThumbnail(for: relativePath, maxSize: CGFloat(bucket)) {
                return (cached, bucket)
            }
        }
        return nil
    }

    private var wantedBucket: Int {
        maxSize.map { ImageCache.bucket(for: $0) } ?? Int.max
    }

    private func loadImage() {
        let path = relativePath

        let wanted = wantedBucket

        // Already displaying a sharp-enough image for this exact path — nothing
        // to do. (loadedPath check is what prevents the stale-thumbnail bug: a
        // cache hit for the NEW path must still replace the OLD displayed image.)
        if image != nil && loadedPath == path && loadedBucket >= wanted { return }
        let isUpgrade = image != nil && loadedPath == path

        hasFailed = false
        loadTask?.cancel()

        // Synchronous cache hit — show it immediately, no spinner and no
        // fade (a fade-in from empty is exactly the "blink" on relayout).
        if let cached = bestCachedImage() {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                self.image = cached.image
                self.loadedPath = path
                self.loadedBucket = cached.bucket
                self.isLoading = false
            }
            // Only a smaller cached size was there: keep it on screen and
            // fetch the sharp one quietly (handled as an upgrade below).
            guard cached.bucket < wanted else { return }
            return loadUpgrade(path: path, wanted: wanted)
        }

        // Upgrading resolution: keep the current (softer) image on screen while
        // the sharper one loads. A different path: clear it, otherwise navigation
        // appears stuck on the previous asset.
        if !isUpgrade {
            withAnimation(MagpieTheme.fade) {
                self.image = nil
                self.loadedPath = nil
            }
            isLoading = true
        }

        loadTask = Task {
            let loadedImage: NSImage?
            if let maxSize = maxSize {
                loadedImage = await ImageCache.shared.thumbnail(for: path, maxSize: maxSize)
            } else {
                loadedImage = await ImageCache.shared.fullImageAsync(for: path)
            }

            guard !Task.isCancelled else { return }
            // Discard result if the view has moved on to a different path
            guard path == relativePath else { return }

            if isUpgrade {
                // Silent swap to the sharper bitmap; keep the old one on failure.
                if let loadedImage {
                    self.image = loadedImage
                    self.loadedBucket = wanted
                }
                return
            }
            withAnimation(MagpieTheme.fade) {
                self.image = loadedImage
                self.loadedPath = loadedImage != nil ? path : nil
                self.loadedBucket = wanted
                self.isLoading = false
                if loadedImage == nil {
                    self.hasFailed = true
                }
            }
        }
    }

    /// Loads a sharper bitmap while the current one stays visible.
    private func loadUpgrade(path: String, wanted: Int) {
        guard let maxSize else { return }
        loadTask = Task {
            let sharper = await ImageCache.shared.thumbnail(for: path, maxSize: maxSize)
            guard !Task.isCancelled, path == relativePath, let sharper else { return }
            self.image = sharper
            self.loadedBucket = wanted
        }
    }

    private var fallbackPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            MagpieTheme.adaptive(light: Color(white: 0.94), dark: Color(red: 0.16, green: 0.17, blue: 0.19)),
                            MagpieTheme.adaptive(light: Color(white: 0.90), dark: Color(red: 0.11, green: 0.12, blue: 0.13))
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            VStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(.red.opacity(0.6))
                Text("Load Error")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A picture as the contents of a layer, filling the view.
private struct LayerImage: NSViewRepresentable {
    let image: NSImage

    final class ImageView: NSView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
            layer?.contentsGravity = .resizeAspectFill
            layer?.masksToBounds = true
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func makeBackingLayer() -> CALayer { CALayer() }
        // Clicks belong to the card.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> ImageView { ImageView() }

    func updateNSView(_ view: ImageView, context: Context) {
        view.layer?.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
