//
//  AssetDetailView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import AVKit

// MARK: - Detail View Colors

private enum ViewerColors {
    static let navArrow = MagpieTheme.fg(0.7)
    static let tertiaryText = MagpieTheme.fg(0.4)
}

/// The asset viewer (design: Cape → "Golden Gate × Aqua" → 05 Asset detail).
/// It owns the top of the window while open: one 56 pt toolbar band with the
/// real traffic lights in it (the same `ToolbarBand` as the library), a flat
/// stage with a filmstrip, and the inspector docked to the right edge.
struct AssetDetailView: View {
    @Binding var selectedAsset: AssetItem?
    let assets: [AssetItem]
    /// Where the asset was opened from (a collection's name); nil = the active library.
    var contextTitle: String? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \Library.dateCreated) private var libraries: [Library]
    @AppStorage("activeLibraryID") private var activeLibraryIDString: String = ""

    @State private var zoomScale: Double = 1.0
    @State private var keyMonitor: Any?
    @State private var lastZoomScale: Double = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    @State private var loadedImage: NSImage? = nil
    /// Pre-blurred 64 px backdrop (see `ViewerBackdrop`).
    @State private var backdrop: CGImage? = nil
    @State private var isLoading = false
    @State private var showInspector = true
    /// The viewer's full width; with `showInspector` it gives the image's
    /// final fit width before SwiftUI's slide animation gets there.
    @State private var viewerWidth: CGFloat = 0
    @State private var loadTask: Task<Void, Never>?
    @State private var videoPlayer: AVPlayer?

    private var currentIndex: Int {
        guard let asset = selectedAsset else { return 0 }
        return assets.firstIndex(where: { $0.id == asset.id }) ?? 0
    }

    private var canGoBack: Bool { currentIndex > 0 }
    private var canGoForward: Bool { currentIndex < assets.count - 1 }

    /// "My Library" / the collection's name, shown under the title.
    private var contextName: String {
        if let contextTitle { return contextTitle }
        return libraries.first { $0.id.uuidString == activeLibraryIDString }?.name ?? "Library"
    }

    private var isZoomable: Bool {
        guard let type = selectedAsset?.assetType else { return false }
        return type == .image || type == .gif
    }

    var body: some View {
        GeometryReader { geometry in
            // Golden Gate composition: [ content ] | [ inspector ]. The
            // toolbar band covers the content column only; the inspector is a
            // full-height adjacent pane (top edge to bottom edge) with one
            // straight divider, and the toolbar's inspector controls sit on it.
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    topBar
                    stage
                }
                // Kept alive while hidden (width 0): building it again on every
                // show cost ~150 ms in one frame (measured).
                inspectorPane
                    .frame(width: showInspector ? InspectorView.width : 0, alignment: .leading)
                    .clipped()
                    .allowsHitTesting(showInspector)
                    .accessibilityHidden(!showInspector)
            }
            .clipped()
            .onChange(of: geometry.size.width, initial: true) { _, newValue in
                viewerWidth = newValue
                if newValue > 0, newValue < 650, showInspector {
                    withAnimation(MagpieTheme.uiMotion) {
                        showInspector = false
                    }
                }
            }
        }
        .ignoresSafeArea()
        .background(
            ZStack {
                MagpieTheme.adaptive(light: MagpieTheme.viewerBackground, dark: Color.black)

                if let backdrop {
                    // Blurred once off the main thread, stretched by the GPU.
                    ViewerBackdropLayer(image: backdrop)
                } else {
                    // Fallback ambient gradient if no image is available (e.g. code snippets)
                    LinearGradient(
                        colors: [
                            MagpieTheme.adaptive(light: Color(white: 0.97), dark: Color(red: 0.05, green: 0.08, blue: 0.12)),
                            MagpieTheme.adaptive(light: Color(red: 0.95, green: 0.95, blue: 0.94), dark: Color(red: 0.02, green: 0.03, blue: 0.05))
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }

                // Vignette gradient for readability
                LinearGradient(
                    colors: [
                        MagpieTheme.adaptive(light: Color.white.opacity(0.65), dark: Color.black.opacity(0.65)),
                        MagpieTheme.adaptive(light: Color.white.opacity(0.15), dark: Color.black.opacity(0.15)),
                        MagpieTheme.adaptive(light: Color.white.opacity(0.70), dark: Color.black.opacity(0.70))
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea()
        )
        .onAppear {
            loadImage()
            installKeyMonitor()
            // The gallery's search field stays on screen behind the viewer and
            // can still hold the keyboard; the key monitor then thinks the user
            // is typing and lets ←/→ through. Drop that focus on open.
            DispatchQueue.main.async {
                (NSApp.keyWindow ?? NSApp.mainWindow)?.makeFirstResponder(nil)
            }
        }
        .onDisappear {
            removeKeyMonitor()
            loadTask?.cancel()
            videoPlayer?.pause()
            videoPlayer = nil
            ImageCache.shared.releaseFullImages()
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .magpieDetailBench)) { note in
            switch note.object as? String {
            case "next": navigateNext()
            case "prev": navigatePrevious()
            case "inspector": withAnimation(MagpieTheme.uiMotion) { showInspector.toggle() }
            default: break
            }
        }
        #endif
        .onChange(of: selectedAsset) { _, _ in
            videoPlayer?.pause()
            videoPlayer = nil
            loadImage()
        }
    }

    // MARK: - Keyboard

    /// ←/→ step through assets, Esc closes. A local monitor works no matter
    /// which view holds focus (onKeyPress needed this view to be focused, and
    /// nothing in the detail screen takes focus). Keys pass through while the
    /// user is typing in a text field (inspector name, notes, tags…).
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard selectedAsset != nil else { return event }
            if NSApp.keyWindow?.firstResponder is NSText { return event }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty else { return event }
            switch event.keyCode {
            case 123: navigatePrevious(); return nil   // ←
            case 124: navigateNext(); return nil       // →
            case 53: selectedAsset = nil; return nil   // Esc
            default: return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    // MARK: - Stage

    private var stage: some View {
        ZStack(alignment: .bottom) {
            imageArea
                .padding(.horizontal, 48)
                .padding(.top, 36)
                .padding(.bottom, showsFilmstrip ? 104 : 36)
            if showsFilmstrip {
                filmstrip
                    .padding(.bottom, 22)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Filmstrip

    private var showsFilmstrip: Bool { assets.count > 1 }

    /// Up to seven neighbours, the open asset kept in the middle where possible.
    private var filmstripRange: Range<Int> {
        let count = assets.count, window = 7
        guard count > window else { return 0..<count }
        let start = min(max(0, currentIndex - window / 2), count - window)
        return start..<(start + window)
    }

    private var filmstrip: some View {
        let selectedID = selectedAsset?.id
        return HStack(spacing: 6) {
            ForEach(Array(filmstripRange), id: \.self) { i in
                let item = assets[i]
                let isCurrent = item.id == selectedID
                let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
                Button {
                    selectedAsset = item
                } label: {
                    FilmstripThumb(asset: item)
                        .frame(width: isCurrent ? 40 : 34, height: isCurrent ? 48 : 40)
                        .clipShape(shape)
                        .overlay(shape.strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                        .overlay {
                            // Selection ring 2 pt outside the thumbnail.
                            if isCurrent {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .inset(by: -3)
                                    .stroke(MagpieTheme.fg(0.55), lineWidth: 2)
                            }
                        }
                        .opacity(isCurrent ? 1 : 0.85)
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(item.title)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(MagpieTheme.adaptive(light: Color.white.opacity(0.75), dark: Color(white: 0.2).opacity(0.85)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(MagpieTheme.fg(0.16), lineWidth: 0.5)
        )
        .elevation(.mid)
        .animation(MagpieTheme.microMotion, value: currentIndex)
    }

    // MARK: - Image Area

    /// The image area's width once the inspector slide settles (stage minus
    /// its 48 pt side padding); nil until the viewer has been measured.
    private var imageFitWidth: CGFloat? {
        guard viewerWidth > 0 else { return nil }
        let width = viewerWidth - (showInspector ? InspectorView.width : 0) - 96
        return width > 0 ? width : nil
    }

    private var imageArea: some View {
        ZStack {
                Color.clear // Transparent to let blurred background show through

                if isLoading && loadedImage == nil && selectedAsset?.assetType != .webLink && selectedAsset?.assetType != .codeSnippet {
                    ProgressView()
                        .controlSize(.large)
                        .tint(MagpieTheme.fg(1.0))
                } else if let asset = selectedAsset {
                    let fileURL = FileManagerHelper.absolutePath(for: asset.relativeFilePath)

                    Group {
                        switch asset.assetType {
                        case .image:
                            GeometryReader { geometry in
                                let imageSize = loadedImage?.size ?? .zero
                                let dragGesture = DragGesture(minimumDistance: 3)
                                    .onChanged { value in
                                        guard zoomScale > 1.0 else { return }
                                        offset = CGSize(
                                            width: lastOffset.width + value.translation.width,
                                            height: lastOffset.height + value.translation.height
                                        )
                                    }
                                    .onEnded { value in
                                        lastOffset = offset
                                        limitOffset(viewSize: geometry.size, imageSize: imageSize)
                                    }

                                let magnifyGesture = MagnificationGesture()
                                    .onChanged { value in
                                        let newScale = lastZoomScale * value
                                        zoomScale = min(max(newScale, 0.25), 4.0)
                                    }
                                    .onEnded { value in
                                        if zoomScale < 1.0 {
                                            withAnimation(MagpieTheme.uiMotion) {
                                                zoomScale = 1.0
                                                offset = .zero
                                                lastOffset = .zero
                                            }
                                        }
                                        lastZoomScale = zoomScale
                                    }

                                // Core Animation draws the image (ViewerLayers.swift);
                                // a clear overlay takes the gestures.
                                ViewerImageLayer(
                                    image: loadedImage,
                                    assetID: asset.id,
                                    zoom: zoomScale,
                                    offset: offset,
                                    fitWidth: imageFitWidth
                                )
                                .overlay {
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .gesture(dragGesture.simultaneously(with: magnifyGesture))
                                        .onTapGesture(count: 2) {
                                            withAnimation(MagpieTheme.uiMotion) {
                                                if zoomScale > 1.0 {
                                                    zoomScale = 1.0
                                                    offset = .zero
                                                    lastOffset = .zero
                                                } else {
                                                    zoomScale = 2.0
                                                }
                                                lastZoomScale = zoomScale
                                            }
                                        }
                                }
                                .frame(width: geometry.size.width, height: geometry.size.height)
                            }
                            // Clip only while zoomed in: at fit size the soft
                            // shadow has to spill outside the frame.
                            .clipShape(Rectangle().inset(by: zoomScale > 1.0 ? 0 : -400))

                        case .gif:
                            GeometryReader { geometry in
                                let dragGesture = DragGesture(minimumDistance: 3)
                                    .onChanged { value in
                                        guard zoomScale > 1.0 else { return }
                                        offset = CGSize(
                                            width: lastOffset.width + value.translation.width,
                                            height: lastOffset.height + value.translation.height
                                        )
                                    }
                                    .onEnded { value in
                                        lastOffset = offset
                                        let size = loadedImage?.size ?? CGSize(width: 500, height: 500)
                                        limitOffset(viewSize: geometry.size, imageSize: size)
                                    }

                                let magnifyGesture = MagnificationGesture()
                                    .onChanged { value in
                                        let newScale = lastZoomScale * value
                                        zoomScale = min(max(newScale, 0.25), 4.0)
                                    }
                                    .onEnded { value in
                                        if zoomScale < 1.0 {
                                            withAnimation(MagpieTheme.uiMotion) {
                                                zoomScale = 1.0
                                                offset = .zero
                                                lastOffset = .zero
                                            }
                                        }
                                        lastZoomScale = zoomScale
                                    }

                                ZStack {
                                    AnimatedGifView(url: fileURL)
                                        .id(asset.id)
                                        .scaleEffect(zoomScale)
                                        .offset(offset)
                                        .gesture(dragGesture.simultaneously(with: magnifyGesture))
                                        .onTapGesture(count: 2) {
                                            withAnimation(MagpieTheme.uiMotion) {
                                                if zoomScale > 1.0 {
                                                    zoomScale = 1.0
                                                    offset = .zero
                                                    lastOffset = .zero
                                                } else {
                                                    zoomScale = 2.0
                                                }
                                                lastZoomScale = zoomScale
                                            }
                                        }
                                }
                                .frame(width: geometry.size.width, height: geometry.size.height)
                            }
                            .clipped()

                        case .video:
                            if let videoPlayer {
                                VideoPlayer(player: videoPlayer)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .elevation(.high)
                                    .id(asset.id)
                            }

                        case .webLink:
                            if let url = URL(string: asset.sourceURL) {
                                WebView(url: url)
                                    .id(asset.id)
                                    .background(colorScheme == .dark ? Color.black : Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(MagpieTheme.fg(0.08), lineWidth: 0.5)
                                    )
                                    .elevation(.high)
                            }

                        case .codeSnippet, .mcpServer, .skill:
                            textContentViewer(for: asset)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo")
                            .font(.system(size: 40, weight: .ultraLight))
                            .foregroundStyle(ViewerColors.tertiaryText)
                        Text("Image not available")
                            .font(.system(size: 13))
                            .foregroundStyle(ViewerColors.tertiaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(body, forType: .string)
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
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(MagpieTheme.fg(0.08), lineWidth: 1)
        )
    }

    // MARK: - Toolbar (the window's one toolbar while the viewer is open)

    private var topBar: some View {
        HStack(spacing: 12) {
            if !WindowChrome.shared.isFullScreen {
                EtchedDivider(vertical: true, length: 20)
            }
            backForward
            titleBlock
            Spacer(minLength: 12)

            if isZoomable {
                zoomControl
                EtchedDivider(vertical: true, length: 20)
            }

            // Task groups: getting the file out (share · save · copy code)
            // as one segmented capsule, the destructive trash on its own.
            HStack(spacing: 8) {
                exportGroup
                roundButton(icon: "trash", help: "Move to Trash (⌘⌫)") {
                    if let asset = selectedAsset {
                        selectedAsset = nil
                        Task { @MainActor in
                            asset.isTrash = true
                        }
                    }
                }
            }

            // With the inspector open, its controls live on the inspector pane.
            if !showInspector {
                EtchedDivider(vertical: true, length: 20)
                viewControls
            }
        }
        .frame(height: WindowChrome.rowHeight)
        .padding(.horizontal, 20)
        .padding(.leading, WindowChrome.shared.lightsInset)
        .padding(.top, WindowChrome.shared.toolbarRowTop)
        .padding(.bottom, WindowChrome.bandHeight - WindowChrome.rowHeight - WindowChrome.shared.toolbarRowTop)
        .background(ToolbarBand().ignoresSafeArea(edges: .top))
    }

    /// Share · Save (· Copy code) as one segmented capsule.
    @ViewBuilder
    private var exportGroup: some View {
        let hasFile = selectedAsset.map { !$0.relativeFilePath.isEmpty } ?? false
        let isCode = selectedAsset?.assetType == .codeSnippet
        if hasFile || isCode {
            HStack(spacing: 0) {
                if let asset = selectedAsset, hasFile {
                    let fileURL = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
                    ShareLink(item: fileURL) {
                        segmentFace(icon: "square.and.arrow.up", width: 36)
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help("Share")
                    EtchedDivider(vertical: true)
                    segmentButton(icon: "arrow.down.to.line", width: 36, help: "Save a copy…") { saveImage() }
                }
                if let asset = selectedAsset, isCode {
                    if hasFile { EtchedDivider(vertical: true) }
                    segmentButton(icon: "doc.on.doc", width: 36, help: "Copy code") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(asset.codeContent ?? "", forType: .string)
                    }
                }
            }
            .frame(height: Self.controlHeight)
            .clipShape(Capsule())
            .background(AquaSecondary(shape: Capsule()))
        }
    }

    /// Inspector toggle + close.
    private var viewControls: some View {
        HStack(spacing: 8) {
            roundButton(icon: "sidebar.right",
                        help: showInspector ? "Hide inspector" : "Show inspector",
                        pressed: showInspector) {
                withAnimation(MagpieTheme.uiMotion) { showInspector.toggle() }
            }
            roundButton(icon: "xmark", help: "Close (Esc)") { selectedAsset = nil }
        }
    }

    // MARK: - Inspector pane

    /// Golden Gate inspector: an adjacent, full-height pane (not a floating
    /// card). System material shaded a touch darker than the content, one
    /// straight divider with a highlight beside it, and the toolbar's
    /// inspector controls in its top band. The blurred backdrop flows
    /// behind it.
    private var inspectorPane: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer(minLength: 0)
                viewControls
            }
            .frame(height: WindowChrome.rowHeight)
            .padding(.horizontal, 18)
            .padding(.top, WindowChrome.shared.toolbarRowTop)
            .padding(.bottom, WindowChrome.bandHeight - WindowChrome.rowHeight - WindowChrome.shared.toolbarRowTop)

            InspectorView(asset: $selectedAsset)
        }
        .frame(width: InspectorView.width)
        .frame(maxHeight: .infinity)
        .background {
            ZStack {
                // A translucent tint, not a live material: what is behind it
                // is already the blurred backdrop, so it reads as frosted
                // glass without a backdrop blur recomputed every frame.
                MagpieTheme.adaptive(
                    light: Color(white: 0.965).opacity(0.84),
                    dark: Color(white: 0.115).opacity(0.80)
                )
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .leading) {
            // Darker material edge + bright highlight (Golden Gate depth cue).
            HStack(spacing: 0) {
                Rectangle().fill(MagpieTheme.adaptive(light: Color.black.opacity(0.13), dark: Color.black.opacity(0.65)))
                    .frame(width: 1)
                Rectangle().fill(MagpieTheme.adaptive(light: Color.white.opacity(0.7), dark: Color.white.opacity(0.06)))
                    .frame(width: 1)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    /// Previous / next as one Aqua segmented pair.
    private var backForward: some View {
        HStack(spacing: 0) {
            segmentButton(icon: "chevron.left", enabled: canGoBack, help: "Previous (←)") { navigatePrevious() }
            EtchedDivider(vertical: true)
            segmentButton(icon: "chevron.right", enabled: canGoForward, help: "Next (→)") { navigateNext() }
        }
        .frame(height: Self.controlHeight)
        .clipShape(Capsule())
        .background(AquaSecondary(shape: Capsule()))
    }

    private var titleBlock: some View {
        let title = selectedAsset.map { $0.title.isEmpty ? "Untitled" : $0.title } ?? ""
        return VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(MagpieTheme.fg(0.92))
                .lineLimit(1)
                .truncationMode(.middle)
            Text("\(contextName) · \(currentIndex + 1) of \(assets.count)")
                .font(.system(size: 11))
                .foregroundStyle(MagpieTheme.gray(0.55))
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(maxWidth: 340, alignment: .leading)
    }

    /// − 100% + : steps through fixed zoom levels; the percentage resets to 100%.
    private var zoomControl: some View {
        HStack(spacing: 0) {
            segmentButton(icon: "minus", enabled: zoomScale > Self.zoomLevels.first! + 0.001, help: "Zoom out") {
                setZoom(Self.zoomLevels.last { $0 < zoomScale - 0.001 } ?? Self.zoomLevels.first!)
            }
            EtchedDivider(vertical: true)
            segmentButton(label: "\(Int((zoomScale * 100).rounded()))%", width: 58, help: "Actual size") {
                setZoom(1)
            }
            EtchedDivider(vertical: true)
            segmentButton(icon: "plus", enabled: zoomScale < Self.zoomLevels.last! - 0.001, help: "Zoom in") {
                setZoom(Self.zoomLevels.first { $0 > zoomScale + 0.001 } ?? Self.zoomLevels.last!)
            }
        }
        .frame(height: Self.controlHeight)
        .clipShape(Capsule())
        .background(AquaSecondary(shape: Capsule()))
    }

    /// One height for every toolbar control (segmented groups and round buttons).
    private static let controlHeight: CGFloat = 28

    private static let zoomLevels: [Double] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4]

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

    // MARK: - Toolbar controls

    private func segmentButton(icon: String? = nil, label: String? = nil, width: CGFloat = 32,
                               enabled: Bool = true, help: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            segmentFace(icon: icon, label: label, width: width, enabled: enabled)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!enabled)
        .help(help)
    }

    private func segmentFace(icon: String? = nil, label: String? = nil, width: CGFloat = 32,
                             enabled: Bool = true) -> some View {
        Group {
            if let label {
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .aquaSecondaryInk()
        .opacity(enabled ? 1 : 0.35)
        .frame(width: width, height: Self.controlHeight)
        .contentShape(Rectangle())
    }

    private func roundButton(icon: String, help: String, pressed: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) { roundFace(icon: icon, pressed: pressed) }
            .buttonStyle(.microAnimated)
            .focusable(false)
            .help(help)
    }

    /// 30 pt round Aqua lens; pressed grey while its state is on.
    private func roundFace(icon: String, pressed: Bool = false) -> some View {
        Image(systemName: icon)
            .font(.system(size: 12.5, weight: .medium))
            .aquaSecondaryInk()
            .frame(width: Self.controlHeight, height: Self.controlHeight)
            .background {
                if pressed {
                    AquaPressed(shape: Circle())
                } else {
                    AquaSecondary(shape: Circle())
                }
            }
            .contentShape(Circle())
    }

    private func navigatePrevious() {
        let idx = currentIndex
        guard idx > 0, idx - 1 < assets.count else { return }
        // No SwiftUI animation: the image layer cross-fades by itself, and an
        // animated change made SwiftUI interpolate (and redraw on the CPU)
        // every text and chip in the inspector for the length of the fade.
        selectedAsset = assets[idx - 1]
    }

    private func navigateNext() {
        let idx = currentIndex
        guard idx >= 0, idx + 1 < assets.count else { return }
        selectedAsset = assets[idx + 1]
    }

    private func loadImage() {
        guard let asset = selectedAsset else { return }
        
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
            self.backdrop = nil
            return
        }

        let path = asset.relativeFilePath
        let assetID = asset.id

        // Anything already in memory shows at once. Otherwise the previous
        // image stays up until this one is ready and cross-fades over it
        // (the spinner only shows when there is nothing at all).
        if let cached = ImageCache.shared.anyCachedImage(for: path) {
            self.loadedImage = cached
            self.isLoading = false
        } else {
            self.isLoading = true
        }
        if let cachedBackdrop = ViewerBackdrop.cached(for: path) {
            self.backdrop = cachedBackdrop
        }

        loadTask = Task {
            if ViewerBackdrop.cached(for: path) == nil {
                let blurred = await ViewerBackdrop.image(for: path)
                guard !Task.isCancelled, self.selectedAsset?.id == assetID else { return }
                self.backdrop = blurred
            }

            // Then the full-resolution image for the foreground.
            let img = await ImageCache.shared.fullImageAsync(for: path)
            guard !Task.isCancelled, self.selectedAsset?.id == assetID else { return }
            self.loadedImage = img
            self.isLoading = false

            // Warm the neighbours so ← / → paging is instant (no spinner, no decode).
            prefetchNeighbors()
        }
    }

    /// Decode the previous/next images into the cache ahead of time, so paging
    /// through the library with ← / → shows them instantly instead of flashing a
    /// spinner while the full image decodes.
    private func prefetchNeighbors() {
        let idx = currentIndex
        for n in [idx - 1, idx + 1] where n >= 0 && n < assets.count {
            let neighbor = assets[n]
            guard !neighbor.relativeFilePath.isEmpty else { continue }
            switch neighbor.assetType {
            case .image, .gif, .webLink:
                let path = neighbor.relativeFilePath
                Task(priority: .utility) {
                    _ = await ViewerBackdrop.image(for: path)
                    _ = await ImageCache.shared.fullImageAsync(for: path)
                }
            case .video, .codeSnippet, .mcpServer, .skill:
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

    private func saveImage() {
        guard let asset = selectedAsset, !asset.relativeFilePath.isEmpty else { return }
        
        let savePanel = NSSavePanel()
        let ext = (asset.relativeFilePath as NSString).pathExtension
        if let type = UTType(filenameExtension: ext) {
            savePanel.allowedContentTypes = [type]
        } else {
            savePanel.allowedContentTypes = [.image]
        }
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = asset.title
        
        savePanel.begin { response in
            if response == .OK, let destinationURL = savePanel.url {
                let sourceURL = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
                do {
                    if FileManager.default.fileExists(atPath: destinationURL.path) {
                        try FileManager.default.removeItem(at: destinationURL)
                    }
                    try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
                } catch {
                    print("Error saving file: \(error.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - Filmstrip thumbnail

private struct FilmstripThumb: View {
    let asset: AssetItem

    private var hasPicture: Bool {
        !asset.relativeFilePath.isEmpty
            && (asset.assetType == .image || asset.assetType == .gif || asset.assetType == .webLink)
    }

    var body: some View {
        if hasPicture {
            Color.clear
                .overlay {
                    CachedImageView(relativePath: asset.relativeFilePath, maxSize: 200, contentMode: .fill)
                }
                .clipped()
        } else {
            ZStack {
                MagpieTheme.fg(0.08)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MagpieTheme.fg(0.5))
            }
        }
    }

    private var icon: String {
        switch asset.assetType {
        case .video: return "play.fill"
        case .webLink: return "globe"
        case .codeSnippet: return "chevron.left.forwardslash.chevron.right"
        case .mcpServer: return "server.rack"
        case .skill: return "sparkles"
        case .image, .gif: return "photo"
        }
    }
}

