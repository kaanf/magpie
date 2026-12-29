//
//  WelcomeView.swift
//  Magpie
//
//  The pages of the welcome screen, on the sky, and what the bottom menu shows
//  meanwhile. Their rows are those of the settings.
//

import SwiftUI

struct WelcomeView: View {
    let welcome: Welcome
    /// Of the library: the drop zone shows what has just come in.
    let assets: [AssetItem]
    let onChoose: () -> Void
    let onSamples: ([URL]) -> Void
    let onImportLibrary: () -> Void

    var body: some View {
        GeometryReader { window in
            ZStack {
                if !welcome.isLeaving { MagpieTheme.page }
                WelcomeSky(welcome: welcome)
                ZStack {
                    if let step = welcome.step {
                        page(step, height: window.size.height)
                            .id(step)
                            .transition(.opacity.animation(.easeOut(duration: 0.25)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Clear of the bottom menu.
                .padding(.bottom, 74)
                .offset(y: welcome.isLeaving ? -welcome.lift * Welcome.travel(height: window.size.height) : 0)
                .allowsHitTesting(!welcome.isLeaving)

                SkipButton { welcome.skip() }
                    .opacity(welcome.isLeaving ? 0 : 1)
                    .allowsHitTesting(!welcome.isLeaving)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 10)
                    .padding(.trailing, 14)
            }
        }
        .ignoresSafeArea()
        .environment(welcome.overlays)
        #if DEBUG
        .task { await tour() }
        #endif
    }

    #if DEBUG
    /// `-debugOpenMenu welcome` (with `-welcomePending YES`): page after page, the dark theme and back, then the way out.
    private func tour() async {
        guard UserDefaults.standard.string(forKey: "debugOpenMenu") == "welcome" else { return }
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        while welcome.step == nil { await wait(0.1) }
        await wait(2.5)
        // `-debugWelcomeDark YES`: stays dark, and leaves an empty library.
        let staysDark = UserDefaults.standard.bool(forKey: "debugWelcomeDark")
        welcome.choose(.dark)
        await wait(3)
        if !staysDark { welcome.choose(.light) }
        await wait(3)
        welcome.next()
        await wait(2)
        if !staysDark { onSamples(Welcome.samples) }
        await wait(2.5)
        welcome.next()
        await wait(4)
        welcome.next()
    }
    #endif

    @ViewBuilder
    private func page(_ step: Int, height: CGFloat) -> some View {
        switch step {
        case 0:
            WelcomePage(title: "Welcome to Cumulus", detail: "One place for everything you build from.",
                        titleSize: 44, hasIcon: height > 640) {
                SettingsGroup {
                    SettingsRow(title: "Appearance", subtitle: "Follow your Mac, or pick one") { ThemeChoice(welcome: welcome) }
                    SettingsDivider()
                    QuickCaptureRow()
                    SettingsDivider()
                    SafariExtensionRow()
                }
            }
        case 1:
            WelcomePage(title: "Bring your first saves", detail: "They are copied. Your originals stay where they are.") {
                VStack(spacing: 8) {
                    DropZone(pictures: assets.filter { $0.assetType == .image && !$0.isTrash }.prefix(3).map(\.relativeFilePath),
                             count: assets.filter { !$0.isTrash }.count, isLow: height < 600, onChoose: onChoose)
                    SettingsGroup {
                        SettingsRow(title: "Cumulus library", subtitle: "From another Mac, as a .zip") {
                            SmallPill(title: "Import", action: onImportLibrary)
                        }
                        SettingsDivider()
                        SettingsRow(title: "Sample saves", subtitle: "Six skies to look around with") {
                            SmallPill(title: welcome.hasSamples ? "Added" : "Add") {
                                welcome.hasSamples = true
                                onSamples(Welcome.samples)
                            }
                            .disabled(welcome.hasSamples)
                        }
                    }
                }
            }
        default:
            WelcomePage(title: "Hand it to your agent", detail: "Export a collection as a folder,\nand your agent builds from it.") {
                VStack(spacing: 8) {
                    WelcomeAgents(detector: welcome.detector)
                    SettingsGroup { AgentAccessRow() }
                }
            }
        }
    }
}

// MARK: - A page

/// Title and line on the sky, a glass panel below. Its parts arrive one after another.
private struct WelcomePage<Panel: View>: View {
    let title: String
    let detail: String
    var titleSize: CGFloat = 36
    var hasIcon = false
    @ViewBuilder let panel: () -> Panel

    @State private var isShown = false

    var body: some View {
        VStack(spacing: 0) {
            if hasIcon {
                Image("BrandIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 92, height: 92)
                    .shadow(color: .black.opacity(0.27), radius: 11, y: 10)
                    .padding(.bottom, 16)
                    .accessibilityHidden(true)
                    .modifier(ComesIntoFocus(order: 0, isShown: isShown))
            }
            Text(title)
                .font(.system(size: titleSize, weight: .semibold))
                .tracking(-titleSize * 0.02)
                .accessibilityAddTraits(.isHeader)
                .modifier(OnSky())
                .modifier(ComesIntoFocus(order: 1, isShown: isShown))
            Text(detail)
                .font(.system(size: 17))
                .padding(.top, 8)
                .frame(maxWidth: 440)
                .modifier(OnSky())
                .modifier(ComesIntoFocus(order: 2, isShown: isShown))
            panel()
                .padding(8)
                .floatingSurface(RoundedRectangle(cornerRadius: DialogMetrics.radius, style: .continuous))
                .frame(maxWidth: 560)
                .padding(.top, 28)
                // Only fades: the system's blur can be neither blurred nor scaled.
                .opacity(isShown ? 1 : 0)
                .animation(ComesIntoFocus.motion(order: 3), value: isShown)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .onAppear { isShown = true }
    }
}

private struct OnSky: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(.white)
            .shadow(color: Color(red: 0.07, green: 0.22, blue: 0.29).opacity(0.35), radius: 12, y: 1)
    }
}

private struct ComesIntoFocus: ViewModifier {
    let order: Int
    let isShown: Bool

    static func motion(order: Int) -> Animation {
        MotionPreference.isReduced ? .linear(duration: 0.01) : .easeOut(duration: 0.75).delay(0.2 + Double(order) * 0.08)
    }

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .blur(radius: isShown ? 0 : 14)
            .offset(y: isShown ? 0 : 10)
            .animation(Self.motion(order: order), value: isShown)
    }
}

private struct SkipButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text("Skip")
                .font(.system(size: 14))
                .modifier(OnSky())
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background { Capsule().fill(.white.opacity(isHovered ? 0.15 : 0)) }
                .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Parts of the pages

private struct ThemeChoice: View {
    let welcome: Welcome
    /// Shown at once; the theme itself waits for the sky.
    @State private var mode = ThemeStore.shared.mode

    var body: some View {
        Segments(options: [("Auto", ThemeMode.system), ("Light", .light), ("Dark", .dark)], selection: Binding { mode } set: {
            mode = $0
            welcome.choose($0)
        })
        .accessibilityLabel("Appearance")
    }
}

/// Files can be dropped anywhere on the window; this says so.
private struct DropZone: View {
    let pictures: [String]
    let count: Int
    /// In a low window: the notice about new saves needs the room below.
    let isLow: Bool
    let onChoose: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: isLow ? 6 : 10) {
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let side = CGFloat([-1, 1, 0][index])
                    picture(index)
                        .frame(width: 74, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: CardStyle.viewerRadius, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 5, y: 3)
                        .rotationEffect(.degrees(side * (isHovered ? 12 : 8)))
                        .offset(x: side * (isHovered ? 50 : 38), y: side == 0 ? (isHovered ? -4 : 0) : 5)
                }
            }
            .frame(height: 66)
            .animation(MagpieTheme.uiMotion, value: isHovered)
            Text(count == 0 ? "Drop images, videos or GIFs" : count == 1 ? "1 save in your library" : "\(count) saves in your library")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(ControlColor.ink)
                .contentTransition(.numericText())
                .animation(MagpieTheme.uiMotion, value: count)
            SmallPill(title: "Choose files", action: onChoose)
        }
        .frame(maxWidth: .infinity)
        .frame(height: isLow ? 142 : 166)
        .background {
            RoundedRectangle(cornerRadius: SettingsMetrics.groupRadius, style: .continuous).fill(ControlColor.glassGroup)
        }
        .onHover { isHovered = $0 }
    }

    /// The newest saves, and samples until there are three.
    private func picture(_ index: Int) -> some View {
        let newest = 2 - index
        return ZStack {
            if let image = Self.samples[index] { Image(nsImage: image).resizable().scaledToFill() }
            if pictures.indices.contains(newest) {
                CachedImageView(relativePath: pictures[newest], maxSize: 400, contentMode: .fill, placeholderTint: .clear)
                    .id(pictures[newest])
            }
        }
    }

    private static let samples: [Int: NSImage] = {
        var images: [Int: NSImage] = [:]
        for (index, name) in ["Golden hour", "Night clouds", "Noon"].enumerated() {
            guard let url = Bundle.main.url(forResource: name, withExtension: "jpg"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 260
                  ] as CFDictionary)
            else { continue }
            images[index] = NSImage(cgImage: image, size: .zero)
        }
        return images
    }()
}

/// The agents found on this Mac; the first is the default until another is picked.
private struct WelcomeAgents: View {
    let detector: CLIAgentDetector
    @AppStorage("ai.defaultCLIAgent") private var defaultAgentID = ""

    private var installed: [CLIAgent] {
        CLIAgent.all.filter { if case .installed = detector.status(for: $0) { !$0.isLegacy } else { false } }
    }

    private var isLooking: Bool {
        CLIAgent.all.contains { [.unknown, .detecting].contains(detector.status(for: $0)) }
    }

    var body: some View {
        // Until something is found: the two most likely, with how to get them.
        let shown = installed.isEmpty ? Array(CLIAgent.all.prefix(2)) : installed
        SettingsGroup {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, agent in
                if index > 0 { SettingsDivider() }
                AgentRow(agent: agent, status: detector.status(for: agent), isDefault: defaultAgentID == agent.id) {
                    defaultAgentID = defaultAgentID == agent.id ? "" : agent.id
                }
            }
        }
        .onAppear { if detector.statuses.isEmpty { detector.detectAll() } }
        .task(id: isLooking) {
            if !isLooking, defaultAgentID.isEmpty, let first = installed.first { defaultAgentID = first.id }
        }
    }
}

private struct AgentAccessRow: View {
    @AppStorage("mcpEnabled") private var isEnabled = false

    var body: some View {
        SettingsRow(title: "Let agents use your library", subtitle: "They can search and add saves, only on this Mac") {
            MagpieSwitch(isOn: $isEnabled).accessibilityLabel("Let agents use your library")
        }
        .onChange(of: isEnabled) { _, isOn in MCPServerManager.shared.apply(enabled: isOn) }
    }
}

// MARK: - The bottom menu meanwhile

struct WelcomeMenu: View {
    let welcome: Welcome

    var body: some View {
        let step = welcome.step ?? 0
        HStack(spacing: 0) {
            if step > 0 {
                BottomMenuButton(icon: .back, title: "Back", key: "←", isOn: true) { welcome.back() }
                    .padding(.trailing, -4)
                    .transition(.opacity)
            }
            ForEach(Array(Welcome.pages.enumerated()), id: \.offset) { index, title in
                Button { welcome.go(to: index) } label: {
                    Text(title)
                        .font(.system(size: FloatingMetrics.menuText, weight: index == step ? .medium : .regular))
                        .foregroundStyle(index == step ? MagpieTheme.floatingInk : MagpieTheme.floatingMuted)
                        .fixedSize()
                        .padding(.horizontal, 13)
                        .frame(height: 32)
                        .background { if index == step { Capsule().fill(ControlColor.fill).transition(.opacity) } }
                        .frame(height: FloatingMetrics.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.microAnimated)
                .focusable(false)
                .accessibilityAddTraits(index == step ? .isSelected : [])
            }
            PillButton(title: step == Welcome.pages.count - 1 ? "Open Cumulus" : "Continue") { welcome.next() }
                .padding(.leading, 8)
        }
        .padding(.horizontal, 6)
        .fixedSize()
    }
}
