//
//  AssetDetailView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import UniformTypeIdentifiers
import AVKit

// MARK: - Detail View Colors

private enum ViewerColors {
    static let background = MagpieTheme.viewerBackground
    static let navArrow = MagpieTheme.fg(0.7)
    static let tertiaryText = MagpieTheme.fg(0.4)
}

struct AssetDetailView: View {
    @Binding var selectedAsset: AssetItem?
    let assets: [AssetItem]

    @Environment(\.colorScheme) private var colorScheme
    private var isDarkMode: Bool { colorScheme == .dark }

    /// The ←/→ key shown as pressed right now (keyboard or click).
    @State private var pressedKey: String?
    @State private var pressToken = UUID()

    @State private var zoomScale: Double = 1.0
    @State private var keyMonitor: Any?
    @State private var lastZoomScale: Double = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    @State private var loadedImage: NSImage? = nil
    @State private var blurImage: NSImage? = nil
    @State private var isLoading = false
    @State private var showInspector = true
    @State private var loadTask: Task<Void, Never>?
    @State private var videoPlayer: AVPlayer?

    private var currentIndex: Int {
        guard let asset = selectedAsset else { return 0 }
        return assets.firstIndex(where: { $0.id == asset.id }) ?? 0
    }

    /// Inspector toggle when on: deep blue in light mode (pale blue washed out
    /// on the white viewer), the original pale blue in dark mode.
    private var inspectorToggleOn: Color {
        MagpieTheme.adaptive(
            light: Color(red: 37/255, green: 99/255, blue: 235/255),
            dark: Color(red: 122/255, green: 167/255, blue: 255/255)
        )
    }

    private var canGoBack: Bool { currentIndex > 0 }
    private var canGoForward: Bool { currentIndex < assets.count - 1 }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                // Full-screen width header
                topBar
                    .frame(maxWidth: .infinity)

                HStack(spacing: 0) {
                    // Left: Transparent Image Area
                    imageArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // Design: stage starts 40 pt in, 20 pt before the inspector.
                        .padding(.leading, 40)
                        .padding(.trailing, showInspector ? 20 : 40)

                    // Right: Floating Glassmorphic Inspector
                    if showInspector {
                        InspectorView(asset: $selectedAsset)
                            .padding(.bottom, 16)
                            .padding(.trailing, 16)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }
            .onChange(of: geometry.size.width) { oldValue, newValue in
                if newValue < 650 && showInspector {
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
                
                if let nsImage = blurImage ?? loadedImage {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .blur(radius: 60, opaque: true)
                        .saturation(1.50)
                        .opacity(0.55)
                        .scaleEffect(1.20)
                        .clipped()
                        .drawingGroup() // Rasterize blur for GPU performance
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
            case 123:                                   // ←
                if canGoBack { flashKey("←") }
                navigatePrevious(); return nil
            case 124:                                   // →
                if canGoForward { flashKey("→") }
                navigateNext(); return nil
            case 53: selectedAsset = nil; return nil   // Esc
            default: return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    // MARK: - Image Area

    private var imageArea: some View {
        ZStack {
                Color.clear // Transparent to let blurred background show through

                if isLoading && selectedAsset?.assetType != .webLink && selectedAsset?.assetType != .codeSnippet {
                    ProgressView()
                        .controlSize(.large)
                        .tint(MagpieTheme.fg(1.0))
                } else if let asset = selectedAsset {
                    let fileURL = FileManagerHelper.absolutePath(for: asset.relativeFilePath)

                    Group {
                        switch asset.assetType {
                        case .image:
                            if let nsImage = loadedImage {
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
                                            limitOffset(viewSize: geometry.size, imageSize: nsImage.size)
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
                                        Image(nsImage: nsImage)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(MagpieTheme.fg(0.08), lineWidth: 0.5)
                                            )
                                            .elevation(.high)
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
                                // Clip only while zoomed in: at fit size the soft
                                // shadow has to spill outside the frame.
                                .clipShape(Rectangle().inset(by: zoomScale > 1.0 ? 0 : -400))
                            }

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
                    // Stage inset (design: 72 pt sides leave room for the
                    // round previous / next buttons, 16 pt at the bottom).
                    .padding(.horizontal, 72)
                    .padding(.bottom, 16)

                    sideNav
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

    // MARK: - Top Bar (Inline macOS Header)

    private var topBar: some View {
        // Same row as the library toolbar: full width, under the traffic lights.
        HStack(spacing: 16) {
            // Back button + counter
            HStack(spacing: 12) {
                Button {
                    selectedAsset = nil
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(MagpieTheme.gray(0.87))
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(MagpieTheme.fg(0.10))
                        )
                }
                .buttonStyle(.microAnimated)

                Text("\(currentIndex + 1) / \(assets.count)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.gray(0.6))
                    .monospacedDigit()
            }

            Spacer()

            // Zoom controls (only show for image & gif)
            if let type = selectedAsset?.assetType, type == .image || type == .gif {
                HStack(spacing: 8) {
                    Text("\(Int(zoomScale * 100))%")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MagpieTheme.gray(0.6))
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)

                    Slider(value: Binding(
                        get: { zoomScale },
                        set: { newValue in
                            zoomScale = newValue
                            if newValue <= 1.0 {
                                offset = .zero
                                lastOffset = .zero
                            }
                            lastZoomScale = newValue
                        }
                    ), in: 0.25...4.0)
                    .frame(width: 96)
                    .controlSize(.mini)
                    .tint(MagpieTheme.fg(0.4))
                }
            } else {
                Spacer()
                    .frame(width: 150)
            }

            // Divider line
            dividerLine

            // Action buttons
            HStack(spacing: 4) {
                // Native ShareLink (only show for local files)
                if let asset = selectedAsset, !asset.relativeFilePath.isEmpty {
                    let fileURL = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
                    ShareLink(item: fileURL) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14))
                            .foregroundStyle(MagpieTheme.gray(0.73))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.microAnimated)
                    .help("Share")
                }
                
                // Save/Download button (only show for local files)
                if let asset = selectedAsset, !asset.relativeFilePath.isEmpty {
                    actionButton(icon: "arrow.down.to.line", tooltip: "Save") {
                        saveImage()
                    }
                }
                
                // Copy snippet content button (only show for code)
                if let asset = selectedAsset, asset.assetType == .codeSnippet {
                    actionButton(icon: "doc.on.doc", tooltip: "Copy Code") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(asset.codeContent ?? "", forType: .string)
                    }
                }
                
                actionButton(icon: "trash", tooltip: "Delete") {
                    if let asset = selectedAsset {
                        selectedAsset = nil
                        Task { @MainActor in
                            asset.isTrash = true
                        }
                    }
                }
            }

            // Divider line
            dividerLine

            // Toggle Inspector
            Button {
                withAnimation(MagpieTheme.uiMotion) {
                    showInspector.toggle()
                }
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 15))
                    .foregroundStyle(showInspector ? inspectorToggleOn : MagpieTheme.gray(0.73))
                    .frame(width: 28, height: 28)
                    .background(
                        // Light mode: a soft blue chip makes the "on" state read
                        // on the near-white viewer; dark mode keeps the bare icon.
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(MagpieTheme.adaptive(light: MagpieTheme.accent.opacity(0.12), dark: .clear))
                            .opacity(showInspector ? 1 : 0)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.microAnimated)
            .help("Toggle Inspector")

            // Divider line
            dividerLine

            // Close button
            Button {
                selectedAsset = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MagpieTheme.gray(0.87))
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(MagpieTheme.fg(0.10))
                    )
            }
            .buttonStyle(.microAnimated)
        }
        .frame(height: 38)
        .padding(.horizontal, 20)
        .padding(.leading, WindowChrome.shared.lightsInset)
        .padding(.top, WindowChrome.shared.toolbarRowTop)
        .padding(.bottom, 14)
        .background(
            // Scrim keeps toolbar icons readable over the ambient backdrop
            LinearGradient(
                colors: [MagpieTheme.adaptive(light: Color.white.opacity(0.45), dark: Color.black.opacity(0.45)), MagpieTheme.adaptive(light: Color.white.opacity(0.0), dark: Color.black.opacity(0.0))],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        )
    }

    // MARK: - Previous / Next (round glass buttons beside the image)

    private var sideNav: some View {
        HStack {
            sideNavButton(icon: "chevron.left", key: "←", enabled: canGoBack, help: "Previous") {
                navigatePrevious()
            }
            Spacer()
            sideNavButton(icon: "chevron.right", key: "→", enabled: canGoForward, help: "Next") {
                navigateNext()
            }
        }
        .padding(.horizontal, 12)
        // Centre on the image, not on the stage's 16 pt bottom inset.
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sideNavButton(icon: String, key: String, enabled: Bool, help: String,
                               action: @escaping () -> Void) -> some View {
        let pressed = pressedKey == key
        return Button {
            flashKey(key)
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(enabled ? MagpieTheme.gray(0.91) : MagpieTheme.gray(0.42))
                .frame(width: 48, height: 48)
                .background(
                    Circle()
                        .fill(.ultraThinMaterial)
                        .overlay(Circle().fill(MagpieTheme.adaptive(light: Color.white.opacity(0.62), dark: Color(red: 32/255, green: 32/255, blue: 36/255).opacity(0.62))))
                        .overlay(Circle().strokeBorder(MagpieTheme.fg(enabled ? 0.14 : 0.08), lineWidth: 0.5))
                        .elevation(pressed ? .low : .mid)
                )
                .contentShape(Circle())
                // Keyboard presses get the same "pushed in" feel as a click.
                .scaleEffect(pressed ? 0.9 : 1)
        }
        .buttonStyle(.microAnimated)
        .disabled(!enabled)
        .help(help)
        // Key hint under the button; overlaid so the button stays centred.
        .overlay(alignment: .bottom) {
            keycap(key, enabled: enabled, pressed: pressed)
                .fixedSize()
                .offset(y: 32)
                .allowsHitTesting(false)
        }
    }

    /// A small keyboard key showing the shortcut. Lights up in the accent
    /// color and sinks a point while the key is pressed.
    private func keycap(_ key: String, enabled: Bool, pressed: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Text(key)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(pressed ? MagpieTheme.onAccent : MagpieTheme.fg(0.75))
            .frame(minWidth: 26, minHeight: 22)
            .background(
                shape.fill(pressed
                    ? MagpieTheme.accent
                    : MagpieTheme.adaptive(light: .white, dark: Color(white: 0.22)))
            )
            .overlay(shape.strokeBorder(pressed ? Color.clear : MagpieTheme.fg(0.14), lineWidth: 0.5))
            .elevation(pressed ? nil : .low)
            .scaleEffect(pressed ? 0.92 : 1)
            .offset(y: pressed ? 1 : 0)
            .opacity(enabled ? 1 : 0.45)
    }

    /// Briefly shows `key` as pressed (keyboard or click).
    private func flashKey(_ key: String) {
        withAnimation(MagpieTheme.microMotion) { pressedKey = key }
        let token = UUID()
        pressToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            // A newer press keeps the key down; only the last one releases it.
            guard pressToken == token else { return }
            withAnimation(MagpieTheme.microMotion) { pressedKey = nil }
        }
    }

    // MARK: - Helpers

    private var dividerLine: some View {
        RoundedRectangle(cornerRadius: 0.5)
            .fill(MagpieTheme.fg(0.12))
            .frame(width: 1, height: 16)
    }

    private func actionButton(
        icon: String,
        tooltip: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(MagpieTheme.gray(0.73))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.microAnimated)
        .help(tooltip)
    }

    private func navigatePrevious() {
        let idx = currentIndex
        guard idx > 0, idx - 1 < assets.count else { return }
        withAnimation(MagpieTheme.fade) {
            selectedAsset = assets[idx - 1]
        }
    }

    private func navigateNext() {
        let idx = currentIndex
        guard idx >= 0, idx + 1 < assets.count else { return }
        withAnimation(MagpieTheme.fade) {
            selectedAsset = assets[idx + 1]
        }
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
            self.blurImage = nil
            return
        }
        
        // Check for any cached image instantly (synchronously) to avoid black flash / loading spinners
        if let cached = ImageCache.shared.anyCachedImage(for: asset.relativeFilePath) {
            withAnimation(MagpieTheme.fade) {
                self.loadedImage = cached
                self.isLoading = false
            }
        } else {
            withAnimation(MagpieTheme.fade) {
                self.loadedImage = nil
                self.isLoading = true
            }
        }
        
        // Try cached blur thumbnail
        if let cachedBlur = ImageCache.shared.cachedThumbnail(for: asset.relativeFilePath, maxSize: 200) {
            withAnimation(MagpieTheme.fade) {
                self.blurImage = cachedBlur
            }
        } else {
            withAnimation(MagpieTheme.fade) {
                self.blurImage = nil
            }
        }
        
        let path = asset.relativeFilePath
        let assetID = asset.id
        
        loadTask = Task {
            // Small thumbnail first for the background blur (fast) if not cached.
            if self.blurImage == nil {
                let blurThumb = await ImageCache.shared.thumbnail(for: path, maxSize: 200)
                guard !Task.isCancelled, self.selectedAsset?.id == assetID else { return }
                withAnimation(MagpieTheme.fade) {
                    self.blurImage = blurThumb
                }
            }

            // Then the full-resolution image for the foreground.
            let img = await ImageCache.shared.fullImageAsync(for: path)
            guard !Task.isCancelled, self.selectedAsset?.id == assetID else { return }

            withAnimation(MagpieTheme.fade) {
                self.loadedImage = img
                self.isLoading = false
            }
            // Keep `blurImage` (a tiny 200px thumb) as the background source — never
            // null it. Otherwise the background would blur the full-resolution image
            // every time, stalling a frame on open and on each navigation.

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
                    _ = await ImageCache.shared.thumbnail(for: path, maxSize: 200)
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
