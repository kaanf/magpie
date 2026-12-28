//
//  AssetDetailView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import AVKit

/// Where the open asset stands in the window; the grid flies a card there
/// before the viewer has been laid out (CardLayerCanvas.viewerStage).
enum ViewerMetrics {
    static let side: CGFloat = 24
    static let top: CGFloat = PageMetrics.top
    /// Room for the bottom menu.
    static let bottom: CGFloat = 90
}

/// The asset viewer: the asset and, if wanted, its inspector on the blurred
/// colors of the image (`ViewerStageBackdrop`). Its buttons are the window's
/// bottom menu (`ViewerMenu`). (Design: Cape → "Redesign flow" → 2.1, 2.2)
struct AssetDetailView: View {
    let pages: ViewerPages
    let showInspector: Bool
    /// Off while a menu or a window lies over the viewer.
    let takesKeys: Bool
    let onOpen: (AssetItem?) -> Void
    let onInspector: () -> Void
    let variations: VariationMaker
    let cutout: CutoutSession
    let onCutout: () -> Void
    /// Gets the point (in the gallery space) the collections menu opens at.
    let onCollections: (CGPoint) -> Void

    @Environment(\.colorScheme) private var colorScheme

    @State private var zoomScale: Double = 1.0
    @State private var keyMonitor: Any?
    @State private var keys = KeySwitch()
    @State private var lastZoomScale: Double = 1.0
    /// The pill behind the window buttons while the image lies under them.
    @State private var topEdge = PageScrollState()
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    @State private var loadedImage: NSImage? = nil
    @State private var isLoading = false
    /// The viewer's full width; with the inspector it gives the image's final
    /// fit width before SwiftUI's animation gets there.
    @State private var viewerWidth: CGFloat = 0
    @State private var loadTask: Task<Void, Never>?
    /// Whose image was loaded last.
    @State private var shownAsset: AssetItem?
    @State private var videoPlayer: AVPlayer?
    @State private var videoCover = VideoCover()
    /// Its still picture is in place: the player may cover it.
    @State private var hasVideoLanded = false
    @State private var inspected: InspectedPage?
    @State private var inspecting: Task<Void, Never>?
    @State private var lastStep: CFTimeInterval = 0

    private var asset: AssetItem? { pages.current }

    private var inspectorSpace: CGFloat { showInspector ? InspectorView.columnWidth : 0 }

    var body: some View {
        ZStack(alignment: .trailing) {
            stage
                .padding(EdgeInsets(top: ViewerMetrics.top, leading: ViewerMetrics.side,
                                    bottom: ViewerMetrics.bottom, trailing: ViewerMetrics.side))
                .padding(.trailing, inspectorSpace)
            inspector
        }
        .overlay(alignment: .topLeading) { WindowButtonsPill(state: topEdge) }
        .onChange(of: isZoomed) { _, isZoomed in topEdge.isScrolled = isZoomed }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewerWidth = $0 }
        .ignoresSafeArea()
        // No background here: the blurred backdrop is ViewerStageBackdrop, under
        // the library's cards (GalleryGridView), so it never covers them.
        .onChange(of: showInspector) { _, isShown in
            guard isShown, let asset else { return }
            inspecting?.cancel()
            inspected = InspectedPage(asset: asset, position: pages.position)
        }
        .onAppear {
            updateInspector()
            loadImage()
            installKeyMonitor()
            // A text field behind the viewer can still hold the keyboard; the
            // key monitor then thinks the user is typing and lets ←/→ through.
            DispatchQueue.main.async {
                (NSApp.keyWindow ?? NSApp.mainWindow)?.makeFirstResponder(nil)
            }
        }
        .onDisappear {
            removeKeyMonitor()
            loadTask?.cancel()
            inspecting?.cancel()
            cutout.cancel()
            videoPlayer?.pause()
            videoPlayer = nil
            ImageCache.shared.releaseFullImages()
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .magpieDetailBench)) { note in
            switch note.object as? String {
            case "next": step(to: pages.next)
            case "prev": step(to: pages.previous)
            case "inspector": onInspector()
            case "zoom": setZoom(zoomScale > 1 ? 1 : 2)
            default: break
            }
        }
        #endif
        .onChange(of: takesKeys, initial: true) { _, takesKeys in keys.isOn = takesKeys }
        .onChange(of: pages.assets.map(ObjectIdentifier.init)) { _, _ in
            installKeyMonitor()
            // A cutout is opened before the library lists it.
            if let asset, inspected?.asset === asset { inspected = InspectedPage(asset: asset, position: pages.position) }
        }
        // An edited cutout is the same asset with another file.
        .onChange(of: asset?.cutoutBackground == nil ? nil : asset?.relativeFilePath) { _, _ in
            if asset === shownAsset { loadImage() }
        }
        .onChange(of: asset) { _, _ in
            if cutout.asset !== asset { cutout.cancel() }
            videoPlayer?.pause()
            videoPlayer = nil
            updateInspector()
            loadImage()
            installKeyMonitor()
        }
    }

    /// Kept alive while hidden: building it on every show cost ~150 ms in one
    /// frame (measured).
    @ViewBuilder
    private var inspector: some View {
        if let asset = inspectedPage?.asset ?? asset {
            InspectorView(asset: asset, position: inspectedPage?.position ?? pages.position, isActive: takesKeys, variations: variations,
                          onOpen: onOpen, onCollections: onCollections, onClose: onInspector)
                .padding(.top, ViewerMetrics.top)
                .padding(.trailing, InspectorView.margin)
                .offset(x: showInspector ? 0 : 24)
                .opacity(showInspector ? 1 : 0)
                .allowsHitTesting(showInspector)
                .accessibilityHidden(!showInspector)
        }
    }

    /// What the inspector shows, while that is still one of the pages.
    private var inspectedPage: InspectedPage? {
        guard let inspected, pages.assets.contains(where: { $0 === inspected.asset }) else { return nil }
        return inspected
    }

    /// The inspector follows a single step at once. While → is held down, or
    /// while it is hidden, it waits for the last page: painting its texts
    /// again took 30–70 ms a page (measured), and nobody can read them.
    private func updateInspector() {
        guard let asset else { return }
        let page = InspectedPage(asset: asset, position: pages.position)
        let now = CACurrentMediaTime()
        let isFast = now - lastStep < 0.25
        lastStep = now
        inspecting?.cancel()
        if showInspector, !isFast { inspected = page; return }
        inspecting = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            inspected = page
        }
    }

    /// No SwiftUI animation: the image layer cross-fades by itself, and an
    /// animated change made SwiftUI interpolate (and redraw on the CPU) every
    /// text in the inspector for the length of the fade.
    private func step(to asset: AssetItem?) {
        if let asset { onOpen(asset) }
    }

    // MARK: - Keyboard

    /// ←/→ step through assets, Esc closes. A local monitor works no matter
    /// which view holds focus. Keys pass through while the user is typing.
    private func installKeyMonitor() {
        removeKeyMonitor()
        // The monitor keeps this value of the view, so it is made again
        // whenever the pages change.
        let keys = keys
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // A popover of the inspector is a window of its own.
            guard keys.isOn, event.window?.canBecomeMain == true, !(event.window?.firstResponder is NSText) else { return event }
            if cutout.handleKey(event) { return nil }
            guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return event }
            switch event.keyCode {
            case 123: step(to: pages.previous) // ←
            case 124: step(to: pages.next)     // →
            case 53: onOpen(nil)               // Esc
            default:
                guard event.characters(byApplyingModifiers: [])?.lowercased() == "b", CutoutSession.canStart(on: pages.current) else { return event }
                if !event.isARepeat { onCutout() }
            }
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    // MARK: - Stage

    /// The image's width once the inspector has settled.
    private var imageFitWidth: CGFloat? {
        guard viewerWidth > 0 else { return nil }
        return max(1, viewerWidth - inspectorSpace - 2 * ViewerMetrics.side)
    }

    @ViewBuilder
    private var stage: some View {
        if let asset {
            content(of: asset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func content(of asset: AssetItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: CardStyle.viewerRadius, style: .continuous)
        switch asset.assetType {
        case .image where isLoading && loadedImage == nil:
            ProgressView().controlSize(.large)
        case .image:
            GeometryReader { geometry in
                // Core Animation draws the image (ViewerLayers.swift); a clear
                // overlay takes the gestures.
                ViewerImageLayer(image: loadedImage, assetID: asset.id, zoom: zoomScale,
                                 offset: offset, fitWidth: imageFitWidth)
                    // A cutout being edited shows the whole picture it came from.
                    .opacity(cutout.isRevealed && cutout.edited != nil ? 0 : 1)
                    .overlay {
                        zoomable(Color.clear.contentShape(Rectangle()).padding(isZoomed ? Self.stageMargins : EdgeInsets()),
                                 viewSize: geometry.size)
                    }
                    .overlay {
                        if cutout.isRevealed {
                            cutoutStage(viewSize: geometry.size)
                                // The sweep is the way in.
                                .transition(.asymmetric(insertion: cutout.sweeps ? .identity : .opacity, removal: .opacity))
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .clipShape(stageClip)
        case .gif:
            GeometryReader { geometry in
                zoomable(
                    AnimatedGifView(url: FileManagerHelper.absolutePath(for: asset.relativeFilePath))
                        .id(asset.id)
                        .scaleEffect(zoomScale)
                        .offset(offset),
                    viewSize: geometry.size
                )
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .clipShape(stageClip)
        case .video:
            GeometryReader { geometry in
                // The still picture flies in from the grid like any image; the
                // player comes on top of it once it has landed.
                ViewerImageLayer(image: loadedImage, assetID: asset.id, zoom: 1, offset: .zero, fitWidth: imageFitWidth,
                                 cover: videoCover, onShown: { hasVideoLanded = true })
                    .overlay {
                        if hasVideoLanded, let videoPlayer {
                            let size = videoSize(in: geometry.size)
                            VideoPlayerView(player: videoPlayer, cover: videoCover)
                                .frame(width: size.width, height: size.height)
                                .clipShape(shape)
                                .id(asset.id)
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        case .webLink:
            if let url = URL(string: asset.sourceURL) {
                WebView(url: url)
                    .id(asset.id)
                    .background(colorScheme == .dark ? Color.black : Color.white)
                    .clipShape(shape)
                    .elevation(.high)
            }
        case .codeSnippet, .mcpServer, .skill:
            textContentViewer(for: asset)
        }
    }

    /// The player covers exactly its still picture.
    private func videoSize(in stage: CGSize) -> CGSize {
        guard let picture = loadedImage?.size, picture.width > 0, picture.height > 0 else { return stage }
        let scale = min(stage.width / picture.width, stage.height / picture.height)
        return CGSize(width: picture.width * scale, height: picture.height * scale)
    }

    // MARK: - Zoom

    private var isZoomed: Bool { zoomScale > 1 }

    /// From the stage out to the edges of the window (negative insets).
    private static let stageMargins = EdgeInsets(top: -ViewerMetrics.top, leading: -ViewerMetrics.side,
                                                 bottom: -ViewerMetrics.bottom, trailing: -ViewerMetrics.side)

    /// A zoomed image fills the whole window, but stops at an open inspector:
    /// its text stands right on the background. At fit size nothing is cut, the
    /// soft shadow spills far out.
    private var stageClip: StageClip {
        StageClip(margins: isZoomed ? Self.stageMargins : EdgeInsets(top: -400, leading: -400, bottom: -400, trailing: -400))
    }

    /// Pinch and double-click zoom, drag moves the zoomed image.
    private func zoomable(_ content: some View, viewSize: CGSize) -> some View {
        let drag = DragGesture(minimumDistance: 3)
            .onChanged { value in
                guard zoomScale > 1 else { return }
                offset = CGSize(width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height)
            }
            .onEnded { _ in
                lastOffset = offset
                limitOffset(viewSize: viewSize, imageSize: loadedImage?.size ?? CGSize(width: 500, height: 500))
            }
        let magnify = MagnificationGesture()
            .onChanged { value in zoomScale = min(max(lastZoomScale * value, 0.25), 4) }
            .onEnded { _ in
                if zoomScale < 1 { setZoom(1) } else { lastZoomScale = zoomScale }
            }
        return content
            .gesture(drag.simultaneously(with: magnify))
            .onTapGesture(count: 2) { setZoom(zoomScale > 1 ? 1 : 2) }
    }

    /// Over the image and its gestures; it takes the mouse only while brushing.
    private func cutoutStage(viewSize: CGSize) -> some View {
        CutoutStage(
            session: cutout, look: CutoutStage.Look(cutout), zoom: zoomScale, offset: offset, fitWidth: imageFitWidth,
            onMagnify: { amount, isOver in
                zoomScale = min(max(zoomScale * (1 + amount), 0.5), 4)
                guard isOver else { return }
                if zoomScale < 1 { setZoom(1) } else { lastZoomScale = zoomScale }
            },
            onPan: { step, isOver in
                offset = CGSize(width: offset.width + step.width, height: offset.height + step.height)
                lastOffset = offset
                if isOver { limitOffset(viewSize: viewSize, imageSize: cutout.source?.size ?? viewSize) }
            }
        )
        .allowsHitTesting(cutout.phase == .touchUp)
    }

    private func setZoom(_ value: Double) {
        withAnimation(MagpieTheme.uiMotion) {
            zoomScale = value
            lastZoomScale = value
            if value <= 1 {
                offset = .zero
                lastOffset = .zero
            }
        }
    }

    // MARK: - Text Content Viewer (code / MCP / skill)

    private func textContentViewer(for asset: AssetItem) -> some View {
        let headerLabel: String = {
            switch asset.assetType {
            case .mcpServer: return asset.codeLanguage?.isEmpty == false ? asset.codeLanguage! : "MCP Server"
            case .skill: return "Skill · Markdown"
            default: return asset.codeLanguage ?? "Code"
            }
        }()

        let body: String = {
            if asset.assetType == .mcpServer {
                var parts: [String] = []
                if let cmd = asset.codeLanguage, !cmd.isEmpty { parts.append("# Launch command\n\(cmd)") }
                if let cfg = asset.codeContent, !cfg.isEmpty { parts.append("# Config\n\(cfg)") }
                return parts.joined(separator: "\n\n")
            }
            return asset.codeContent ?? ""
        }()

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                if asset.assetType == .mcpServer {
                    Image(systemName: "server.rack")
                        .font(.system(size: 11))
                        .foregroundStyle(MagpieTheme.accent)
                } else if asset.assetType == .skill {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(red: 0.85, green: 0.65, blue: 0.30))
                }

                Text(headerLabel)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(MagpieTheme.fg(0.5))
                    .lineLimit(1)

                Spacer()

                Button {
                    NSPasteboard.general.setText(body)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MagpieTheme.fg(1.0))
                }
                .buttonStyle(.microAnimated)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(MagpieTheme.fg(0.1))
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(MagpieTheme.fg(0.04))

            Divider()
                .background(MagpieTheme.fg(0.08))

            ScrollView {
                Text(body)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(MagpieTheme.fg(0.9))
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .background(MagpieTheme.adaptive(light: Color(white: 0.985), dark: Color(red: 0.09, green: 0.10, blue: 0.11)))
        .clipShape(RoundedRectangle(cornerRadius: CardStyle.viewerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CardStyle.viewerRadius, style: .continuous)
                .stroke(MagpieTheme.fg(0.08), lineWidth: 1)
        )
    }

    // MARK: - Loading

    private func loadImage() {
        guard let asset else { return }
        shownAsset = asset

        // Reset zoom & pan
        zoomScale = 1.0
        lastZoomScale = 1.0
        offset = .zero
        lastOffset = .zero
        
        // Cancel previous load
        loadTask?.cancel()
        
        // Set up video player if needed
        if asset.assetType == .video, !asset.relativeFilePath.isEmpty {
            let fileURL = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
            videoPlayer = AVPlayer(url: fileURL)
        }
        
        // For non-local files, loadedImage is nil
        if asset.relativeFilePath.isEmpty {
            self.loadedImage = nil
            return
        }

        let path = asset.relativeFilePath
        let assetID = asset.id
        let isVideo = asset.assetType == .video

        // Anything already in memory shows at once. Otherwise the previous
        // image stays up until this one is ready and cross-fades over it
        // (the spinner only shows when there is nothing at all).
        if let cached = ImageCache.shared.anyCachedImage(for: path) {
            self.loadedImage = cached
            self.isLoading = false
        } else {
            self.isLoading = true
        }

        loadTask = Task {
            // The full-resolution image for the foreground.
            let img = isVideo ? await ImageCache.shared.thumbnail(for: path, maxSize: 1600)
                : await ImageCache.shared.fullImageAsync(for: path)
            guard !Task.isCancelled, self.asset?.id == assetID else { return }
            // A failed decode must not take away the thumbnail already shown.
            self.loadedImage = img ?? ImageCache.shared.anyCachedImage(for: path)
            self.isLoading = false

            // Warm the neighbours so ← / → paging is instant (no spinner, no decode).
            prefetchNeighbors()
        }
    }

    /// Decode the previous/next images into the cache ahead of time, so paging
    /// through the library with ← / → shows them instantly instead of flashing a
    /// spinner while the full image decodes.
    private func prefetchNeighbors() {
        for neighbor in [pages.previous, pages.next].compactMap(\.self) {
            guard !neighbor.relativeFilePath.isEmpty else { continue }
            switch neighbor.assetType {
            case .image, .gif, .webLink:
                let path = neighbor.relativeFilePath
                Task(priority: .utility) {
                    _ = await ViewerBackdrop.image(for: path)
                    _ = await ImageCache.shared.fullImageAsync(for: path)
                }
            case .video:
                let path = neighbor.relativeFilePath
                Task(priority: .utility) {
                    _ = await ViewerBackdrop.image(for: path)
                    _ = await ImageCache.shared.thumbnail(for: path, maxSize: 1600)
                }
            case .codeSnippet, .mcpServer, .skill:
                break
            }
        }
    }

    private func limitOffset(viewSize: CGSize, imageSize: CGSize) {
        // Avoid NaN offsets (which make the image jump off-screen) if a size is
        // momentarily zero during layout or the image has degenerate dimensions.
        guard viewSize.width > 0, viewSize.height > 0,
              imageSize.width > 0, imageSize.height > 0 else { return }
        let viewRatio = viewSize.width / viewSize.height
        let imageRatio = imageSize.width / imageSize.height
        
        let displayedWidth: CGFloat
        let displayedHeight: CGFloat
        
        if imageRatio > viewRatio {
            displayedWidth = viewSize.width
            displayedHeight = viewSize.width / imageRatio
        } else {
            displayedWidth = viewSize.height * imageRatio
            displayedHeight = viewSize.height
        }
        
        let scaledWidth = displayedWidth * zoomScale
        let scaledHeight = displayedHeight * zoomScale
        
        let maxHorizontalOffset = max(0, (scaledWidth - viewSize.width) / 2)
        let maxVerticalOffset = max(0, (scaledHeight - viewSize.height) / 2)
        
        withAnimation(MagpieTheme.uiMotion) {
            offset = CGSize(
                width: min(max(offset.width, -maxHorizontalOffset), maxHorizontalOffset),
                height: min(max(offset.height, -maxVerticalOffset), maxVerticalOffset)
            )
            lastOffset = offset
        }
    }
}

/// A page of the viewer as the inspector shows it.
private struct InspectedPage {
    let asset: AssetItem
    let position: String
}

/// The stage's rectangle, moved out by negative insets.
private struct StageClip: Shape {
    let margins: EdgeInsets

    nonisolated func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX + margins.leading, y: rect.minY + margins.top,
                    width: rect.width - margins.leading - margins.trailing,
                    height: rect.height - margins.top - margins.bottom))
    }
}

/// Read by the key monitor when a key comes, not when the monitor is made.
private final class KeySwitch {
    var isOn = true
}
