//
//  SettingsView.swift
//  Magpie
//
//  The centered modal settings window (opened by the gear icon). A left sidebar
//  of tabs — General, Libraries, AI Providers, CLI Agents, About — with content
//  on the right. The dimmed backdrop and click-outside-to-close are provided by
//  the caller (GalleryGridView); this view is the card itself. Esc also closes it.
//

import SwiftUI
import AppKit
import SwiftData
import UniformTypeIdentifiers

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, libraries, providers, cli, mcp, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general:   return "General"
        case .libraries: return "Libraries"
        case .providers: return "AI Providers"
        case .cli:       return "CLI Agents"
        case .mcp:       return "MCP Server"
        case .about:     return "About"
        }
    }
    var subtitle: String {
        switch self {
        case .general:   return "Appearance and everyday behaviour."
        case .libraries: return "Keep separate libraries for separate projects."
        case .providers: return "Bring your own key. Keys are stored in the macOS Keychain, never on disk."
        case .cli:       return "Coding agents on this Mac that can work with Magpie."
        case .mcp:       return "Let local agents read and add to your library."
        case .about:     return "Version, credits and links."
        }
    }

    var icon: String {
        switch self {
        case .general:   return "gearshape"
        case .libraries: return "books.vertical"
        case .providers: return "sparkle"
        case .cli:       return "terminal"
        case .mcp:       return "network"
        case .about:     return "info.circle"
        }
    }
}

struct SettingsView: View {
    let onLoadDemo: () -> Void
    let onClearCache: () -> Void
    let onImportClaude: () -> String
    let onDismiss: () -> Void

    @AppStorage("isDarkMode") private var isDarkMode = false
    @State private var tab: SettingsTab = .general
    @State private var store = AIProviderStore()
    @State private var detector = CLIAgentDetector()
    @State private var keyMonitor: Any?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(MagpieTheme.hairline).frame(width: 1)
            content
        }
        .frame(width: 900, height: 540)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(isDarkMode ? MagpieTheme.paper : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(isDarkMode ? Color.white.opacity(0.08) : .clear, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 50, y: 40)
        .preferredColorScheme(isDarkMode ? .dark : .light)
        .onExitCommand { onDismiss() }
        // Esc closes the window regardless of which control has focus. A local
        // key monitor (the pattern used elsewhere in the app) is reliable here
        // where .onExitCommand / .onKeyPress depend on focus.
        .onAppear {
            #if DEBUG
            if let raw = UserDefaults.standard.string(forKey: "debugSettingsTab"), let t = SettingsTab(rawValue: raw) { tab = t }
            #endif
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if event.keyCode == 53 { onDismiss(); return nil }   // 53 = Esc
                return event
            }
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Settings")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(white: 0.6))
                .padding(.horizontal, 10)
                .padding(.bottom, 10)

            ForEach(SettingsTab.allCases) { item in
                tabButton(item)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 22)
        .frame(width: 220)
        .frame(maxHeight: .infinity)
        .background(isDarkMode ? MagpieTheme.paperDeep : Color(red: 247/255, green: 247/255, blue: 246/255))
    }

    private func tabButton(_ item: SettingsTab) -> some View {
        let on = tab == item
        return Button {
            withAnimation(MagpieTheme.uiMotion) { tab = item }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon)
                    .font(.system(size: 13, weight: on ? .semibold : .regular))
                    .frame(width: 18)
                Text(item.title)
                    .font(.system(size: 14, weight: on ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? MagpieTheme.ink : (isDarkMode ? Color(white: 0.72) : Color(white: 0.27)))
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(on ? (isDarkMode ? Color.white.opacity(0.09) : Color.white) : .clear)
                    .shadow(color: .black.opacity(on && !isDarkMode ? 0.05 : 0), radius: 1, y: 1)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.black.opacity(on && !isDarkMode ? 0.06 : 0), lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Content

    private var content: some View {
        VStack(spacing: 0) {
            // Title + subtitle, close button top-right.
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tab.title)
                        .font(.system(size: 21, weight: .bold))
                        .tracking(-0.2)
                        .foregroundStyle(MagpieTheme.ink)
                    Text(tab.subtitle)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color(white: 0.53))
                }
                Spacer()
                Button { onDismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(isDarkMode ? Color(white: 0.75) : Color(white: 0.33))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(isDarkMode ? Color.white.opacity(0.08) : Color(red: 241/255, green: 241/255, blue: 240/255)))
                }
                .buttonStyle(.microAnimated)
                .offset(x: 10, y: -6)
            }
            .padding(.horizontal, 30)
            .padding(.top, 26)
            .padding(.bottom, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch tab {
                    case .general:
                        GeneralSettingsView(
                            onLoadDemo: onLoadDemo,
                            onClearCache: onClearCache, onImportClaude: onImportClaude
                        )
                    case .libraries:
                        LibrariesSettingsView()
                    case .providers:
                        AIProvidersSettingsView(store: store)
                    case .cli:
                        CLIAgentsSettingsView(detector: detector)
                    case .mcp:
                        MCPSettingsView()
                    case .about:
                        AboutSettingsView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 30)
                .padding(.bottom, 26)
            }
            .scrollIndicators(.never)
        }
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    let onLoadDemo: () -> Void
    let onClearCache: () -> Void
    let onImportClaude: () -> String

    @State private var importMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Content — fill the current library with material.
            SettingsStyle.sectionHeader("Content")
            if AppFeatures.textAssets {
            SettingsStyle.actionRow(icon: "square.and.arrow.down", title: "Import from ~/.claude",
                                    subtitle: "Add your existing skills & MCP servers to the library") {
                withAnimation(MagpieTheme.uiMotion) { importMessage = onImportClaude() }
            }
            if let importMessage {
                Text(importMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            }
            SettingsStyle.actionRow(icon: "sparkles", title: "Load Demo Assets",
                                    subtitle: "Fill the library with sample content", action: onLoadDemo)

            // Storage — disk maintenance.
            SettingsStyle.sectionHeader("Storage")
            SettingsStyle.actionRow(icon: "trash", title: "Clear Image Cache",
                                    subtitle: "Free disk space; thumbnails regenerate", destructive: true, action: onClearCache)

            // Shortcuts.
            SettingsStyle.sectionHeader("Global Screenshot Hotkey")
            HotKeyRecorderView()
        }
    }
}

// MARK: - Libraries

/// Full library management: list every library, switch, export any to a ZIP,
/// rename, delete, create new, import. Self-contained — reads/writes SwiftData
/// directly and changes the active library via the shared AppStorage key (the
/// gallery picks that up and re-filters / resets its view state).
struct LibrariesSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Library.dateCreated) private var libraries: [Library]
    @AppStorage("activeLibraryID") private var activeLibraryIDString = ""
    @AppStorage("isDarkMode") private var isDarkMode = false

    @State private var renamingID: UUID?
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool
    @State private var pendingDelete: Library?

    private var activeID: UUID? { UUID(uuidString: activeLibraryIDString) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Keep separate libraries — e.g. one per client or topic. Switch between them, export any as a shareable .zip, or import one someone sent you.")
                .font(.system(size: 12))
                .foregroundStyle(MagpieTheme.mutedInk)
                .fixedSize(horizontal: false, vertical: true)

            let counts = itemCounts()
            ForEach(libraries) { library in
                libraryRow(library, count: counts[library.id] ?? 0)
            }

            SettingsStyle.sectionHeader("Add")
            SettingsStyle.actionRow(icon: "plus", title: "New Library",
                                    subtitle: "Start an empty library and switch to it") { createLibrary() }
            SettingsStyle.actionRow(icon: "square.and.arrow.down", title: "Import Library (.zip)…",
                                    subtitle: "Rebuild a shared library from a ZIP") { importLibrary() }
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.name ?? "")”? Its assets and collections are permanently removed.",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Library", role: .destructive) {
                if let lib = pendingDelete { deleteLibrary(lib) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
    }

    private func libraryRow(_ library: Library, count: Int) -> some View {
        let isActive = library.id == activeID
        return HStack(spacing: 10) {
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 14))
                .foregroundStyle(isActive ? MagpieTheme.accent : MagpieTheme.mutedInk)
                .frame(width: 20)

            if renamingID == library.id {
                TextField("Library name", text: $renameText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MagpieTheme.ink)
                    .focused($renameFocused)
                    .onSubmit { commitRename(library) }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(library.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MagpieTheme.ink)
                        if isActive {
                            Text("ACTIVE")
                                .font(.system(size: 8, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(MagpieTheme.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(MagpieTheme.accent.opacity(0.15)))
                        }
                    }
                    Text("\(count) \(count == 1 ? "item" : "items")")
                        .font(.system(size: 11))
                        .foregroundStyle(MagpieTheme.mutedInk)
                }
            }

            Spacer(minLength: 8)

            if renamingID == library.id {
                rowButton("checkmark", "Save") { commitRename(library) }
            } else {
                if !isActive { rowButton("arrow.right.circle", "Switch to this library") { switchTo(library) } }
                rowButton("square.and.arrow.up", "Export as .zip") { exportLibrary(library) }
                rowButton("pencil", "Rename") { startRename(library) }
                rowButton("trash", "Delete", destructive: true) { pendingDelete = library }
                    .disabled(libraries.count <= 1)
                    .opacity(libraries.count <= 1 ? 0.35 : 1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsStyle.card(isDarkMode))
        .contentShape(Rectangle())
        .onTapGesture {
            if !isActive && renamingID != library.id { switchTo(library) }
        }
    }

    private func rowButton(_ icon: String, _ tooltip: String, destructive: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(destructive ? Color(red: 0.85, green: 0.30, blue: 0.28) : MagpieTheme.mutedInk)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isDarkMode ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    // MARK: - Actions

    private func itemCounts() -> [UUID: Int] {
        let all = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
        var counts: [UUID: Int] = [:]
        for asset in all where !asset.isDeleted && !asset.isTrash {
            if let id = asset.libraryID { counts[id, default: 0] += 1 }
        }
        return counts
    }

    private func createLibrary() {
        let lib = Library(name: LibraryManager.uniqueName("New Library", context: modelContext))
        modelContext.insert(lib)
        activeLibraryIDString = lib.id.uuidString
    }

    private func switchTo(_ library: Library) {
        guard library.id != activeID else { return }
        activeLibraryIDString = library.id.uuidString
    }

    private func startRename(_ library: Library) {
        renameText = library.name
        renamingID = library.id
        DispatchQueue.main.async { renameFocused = true }
    }

    private func commitRename(_ library: Library) {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let clash = libraries.contains {
                $0.id != library.id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
            }
            library.name = clash ? LibraryManager.uniqueName(trimmed, context: modelContext) : trimmed
        }
        renamingID = nil
        renameText = ""
    }

    private func deleteLibrary(_ library: Library) {
        guard libraries.count > 1 else { return }   // never delete the last library
        let all = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
        for asset in all where asset.libraryID == library.id {
            if !asset.relativeFilePath.isEmpty {
                FileManagerHelper.deleteFile(relativePath: asset.relativeFilePath)
                ImageCache.shared.removeCachedImages(for: asset.relativeFilePath)
            }
            modelContext.delete(asset)
        }
        let collections = (try? modelContext.fetch(FetchDescriptor<AssetCollection>())) ?? []
        for collection in collections where collection.libraryID == library.id {
            modelContext.delete(collection)
        }
        let wasActive = library.id == activeID
        let fallback = libraries.first { $0.id != library.id }
        modelContext.delete(library)
        if wasActive, let fallback { activeLibraryIDString = fallback.id.uuidString }
    }

    private func exportLibrary(_ library: Library) {
        let all = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
        let libAssets = all.filter { $0.libraryID == library.id && !$0.isDeleted && !$0.isTrash }
        let collections = ((try? modelContext.fetch(FetchDescriptor<AssetCollection>())) ?? [])
            .filter { $0.libraryID == library.id }
            .map(\.name)
        LibraryArchive.export(libraryName: library.name, assets: libAssets, collections: collections)
    }

    private func importLibrary() {
        let panel = NSOpenPanel()
        panel.title = "Import Library"
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Import"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let library = try LibraryArchive.importArchive(from: url, context: modelContext)
            activeLibraryIDString = library.id.uuidString
        } catch {
            let alert = NSAlert()
            alert.messageText = "Import failed"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }
}

// MARK: - AI Providers

struct AIProvidersSettingsView: View {
    let store: AIProviderStore
    @AppStorage("isDarkMode") private var isDarkMode = false
    @State private var selectedID: String = ""

    /// Tile order from the design (4 × 2).
    private static let order = ["anthropic", "openai", "gemini", "openrouter", "xai", "deepseek", "mistral", "ollama"]
    private var providers: [AIProvider] {
        Self.order.compactMap(AIProvider.provider(id:)) + AIProvider.all.filter { !Self.order.contains($0.id) }
    }
    private var selected: AIProvider? {
        AIProvider.provider(id: selectedID) ?? providers.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(providers) { provider in
                    ProviderTile(
                        provider: provider,
                        isSelected: provider.id == selected?.id,
                        isConnected: isConnected(provider),
                        isDarkMode: isDarkMode
                    ) {
                        withAnimation(MagpieTheme.uiMotion) { selectedID = provider.id }
                        Task { await store.refreshModelsIfNeeded(provider) }
                    }
                }
            }

            if let provider = selected {
                ProviderDetailCard(provider: provider, store: store)
                    .id(provider.id)
            }

            HStack(alignment: .top, spacing: 10) {
                featureCard("Generate variation", "New takes on any image")
                featureCard("Vision auto-tag", "Tags from what's in the picture")
                featureCard("Sharpen brief", "Polish the export goal")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, -4)
        }
        .onAppear {
            if selectedID.isEmpty { selectedID = store.defaultProviderID ?? "anthropic" }
        }
    }

    private func isConnected(_ provider: AIProvider) -> Bool {
        if case .success = store.result(for: provider) { return true }
        return provider.kind.needsKey && store.hasKey(provider)
    }

    private func featureCard(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MagpieTheme.ink)
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(MagpieTheme.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isDarkMode ? Color.white.opacity(0.04) : Color(red: 250/255, green: 250/255, blue: 249/255))
        )
    }
}

/// Colours and short labels for the provider tiles.
enum ProviderBrand {
    static func shortName(_ p: AIProvider) -> String {
        switch p.id {
        case "gemini": return "Gemini"
        case "xai": return "xAI"
        case "ollama": return "Ollama"
        default: return p.displayName
        }
    }

    static func letter(_ p: AIProvider) -> String {
        switch p.id {
        case "xai": return "x"
        case "ollama": return "L"
        case "openrouter": return "R"
        default: return String(p.displayName.prefix(1)).uppercased()
        }
    }

    static func color(_ p: AIProvider) -> Color {
        func rgb(_ hex: UInt32) -> Color {
            Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }
        switch p.id {
        case "anthropic": return rgb(0xD97757)
        case "openai": return rgb(0x111111)
        case "gemini": return rgb(0x4285F4)
        case "openrouter": return rgb(0x6D28D9)
        case "xai": return rgb(0x000000)
        case "deepseek": return rgb(0x4D6BFE)
        case "mistral": return rgb(0xF97316)
        default: return rgb(0x555555)
        }
    }
}

private struct ProviderTile: View {
    let provider: AIProvider
    let isSelected: Bool
    let isConnected: Bool
    let isDarkMode: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Text(ProviderBrand.letter(provider))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(ProviderBrand.color(provider))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.white.opacity(isDarkMode ? 0.14 : 0), lineWidth: 1)
                            )
                    )
                Text(ProviderBrand.shortName(provider))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(MagpieTheme.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
                Spacer(minLength: 0)
                if provider.id == "ollama" {
                    Text("local")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MagpieTheme.mutedInk)
                }
                if isConnected {
                    Circle()
                        .fill(Color(red: 48/255, green: 164/255, blue: 108/255))
                        .frame(width: 8, height: 8)
                        .help("Connected")
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(hover && !isSelected ? (isDarkMode ? Color.white.opacity(0.04) : Color.black.opacity(0.02)) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? MagpieTheme.ink : (isDarkMode ? Color.white.opacity(0.10) : Color(white: 0.925)),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// The one configuration card under the tiles: key (or server URL), model,
/// connection status, test and "Set as default".
private struct ProviderDetailCard: View {
    let provider: AIProvider
    let store: AIProviderStore

    @AppStorage("isDarkMode") private var isDarkMode = false
    @State private var keyDraft = ""
    @State private var showKey = false
    @State private var editingKey = false
    @FocusState private var keyFocused: Bool

    private var isDefault: Bool { store.defaultProviderID == provider.id }
    private var isTesting: Bool { if case .testing = store.result(for: provider) { return true }; return false }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    if provider.kind.needsKey { keyField } else { baseURLField }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 7) {
                    label("Model")
                    modelField
                }
                .frame(width: 235)
            }

            HStack(spacing: 10) {
                statusPill
                Spacer(minLength: 8)

                Button { Task { await store.test(provider) } } label: {
                    Text("Test connection")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(store.isConfigured(provider) ? MagpieTheme.ink : MagpieTheme.mutedInk)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .background(Capsule().fill(isDarkMode ? Color.white.opacity(0.08) : Color(red: 241/255, green: 241/255, blue: 240/255)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.microAnimated)
                .disabled(!store.isConfigured(provider) || isTesting)

                defaultButton
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isDarkMode ? Color.white.opacity(0.10) : Color(white: 0.925), lineWidth: 1)
        )
        .onAppear { editingKey = !store.hasKey(provider) }
    }

    // MARK: Pieces

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(isDarkMode ? Color(white: 0.7) : Color(white: 0.33))
    }

    private func fieldBackground() -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(isDarkMode ? Color.white.opacity(0.06) : Color(red: 246/255, green: 246/255, blue: 245/255))
    }

    private var maskedKey: String {
        let key = store.apiKey(for: provider)
        guard key.count > 8 else { return String(repeating: "•", count: max(key.count, 8)) }
        let prefixLength = key.count > 14 ? min(7, (key.firstIndex(of: "-").map { key.distance(from: key.startIndex, to: $0) + 1 } ?? 3) + 4) : 3
        return String(key.prefix(prefixLength)) + String(repeating: "•", count: 16) + String(key.suffix(4))
    }

    @ViewBuilder private var keyField: some View {
        HStack {
            label("API key")
            Spacer()
            Group {
                if store.hasKey(provider) && !editingKey {
                    Button("Remove") { store.setAPIKey("", for: provider); editingKey = true }
                        .foregroundStyle(.red.opacity(0.85))
                } else if store.hasKey(provider) {
                    Button("Cancel") { editingKey = false; keyDraft = "" }
                        .foregroundStyle(MagpieTheme.mutedInk)
                } else {
                    Link("Get a key ↗", destination: URL(string: provider.docsURL)!)
                        .foregroundStyle(MagpieTheme.accent)
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
        }

        HStack(spacing: 8) {
            if store.hasKey(provider) && !editingKey {
                Text(showKey ? store.apiKey(for: provider) : maskedKey)
                    .font(.system(size: 14))
                    .tracking(showKey ? 0 : 1.6)
                    .foregroundStyle(MagpieTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.disabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { editingKey = true; keyDraft = ""; keyFocused = true }
                    .help("Double-click to replace the key")
            } else {
                Group {
                    if showKey {
                        TextField("", text: $keyDraft)
                    } else {
                        SecureField("", text: $keyDraft)
                    }
                }
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(MagpieTheme.ink)
                .focused($keyFocused)
                .inspectorPlaceholder(keyPlaceholder, when: keyDraft.isEmpty, size: 14)
                .onSubmit(saveKey)

                if !keyDraft.isEmpty {
                    Button("Save", action: saveKey)
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(MagpieTheme.accent)
                }
            }

            Button { showKey.toggle() } label: {
                Image(systemName: showKey ? "eye.slash" : "eye")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(white: 0.53))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showKey ? "Hide key" : "Show key")
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(fieldBackground())
    }

    private var keyPlaceholder: String {
        provider.keyPrefixHint.isEmpty ? "Paste API key" : "Paste API key (\(provider.keyPrefixHint)…)"
    }

    private func saveKey() {
        let trimmed = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.setAPIKey(trimmed, for: provider)
        keyDraft = ""; editingKey = false; showKey = false
        // Saved a key → immediately pull the models it can use.
        Task { await store.refreshModels(provider) }
    }

    @ViewBuilder private var baseURLField: some View {
        label("Server URL")
        TextField("", text: Binding(
            get: { store.baseURL(for: provider) },
            set: { store.setBaseURL($0, for: provider) }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 14))
        .foregroundStyle(MagpieTheme.ink)
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(fieldBackground())
    }

    @ViewBuilder private var modelField: some View {
        let models = store.discoveredModels(for: provider)
        let current = store.selectedModel(for: provider)
        Menu {
            ForEach(models, id: \.self) { model in
                Button {
                    store.setSelectedModel(model, for: provider)
                } label: {
                    if model == current { Label(model, systemImage: "checkmark") } else { Text(model) }
                }
            }
            if !models.isEmpty {
                Divider()
                Button("Reload models") { Task { await store.refreshModels(provider) } }
            }
        } label: {
            HStack(spacing: 8) {
                if isTesting && models.isEmpty {
                    ProgressView().controlSize(.small)
                    Text("Loading models…").foregroundStyle(MagpieTheme.mutedInk)
                } else if models.isEmpty {
                    Text(store.isConfigured(provider) ? "Test to load models" : "Add a key first")
                        .foregroundStyle(MagpieTheme.mutedInk)
                } else {
                    Text(current).foregroundStyle(MagpieTheme.ink)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(white: 0.53))
            }
            .font(.system(size: 14))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(fieldBackground())
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(models.isEmpty)
    }

    @ViewBuilder private var statusPill: some View {
        switch store.result(for: provider) {
        case .testing:
            pill(tint: MagpieTheme.mutedInk, fill: isDarkMode ? Color.white.opacity(0.06) : Color.black.opacity(0.04)) {
                ProgressView().controlSize(.mini)
                Text("Testing…")
            }
        case .success:
            let ms = store.latency(for: provider)
            pill(tint: isDarkMode ? Color(red: 0.36, green: 0.82, blue: 0.55) : Color(red: 24/255, green: 121/255, blue: 78/255),
                 fill: isDarkMode ? Color.green.opacity(0.14) : Color(red: 233/255, green: 248/255, blue: 239/255)) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                Text(ms.map { "Connected · \($0) ms" } ?? "Connected")
            }
        case .failure(let message):
            pill(tint: .orange, fill: Color.orange.opacity(isDarkMode ? 0.16 : 0.10)) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
                Text(message).lineLimit(1).truncationMode(.tail)
            }
            .help(message)
        case .idle:
            if store.isConfigured(provider), !store.discoveredModels(for: provider).isEmpty {
                pill(tint: MagpieTheme.mutedInk, fill: isDarkMode ? Color.white.opacity(0.06) : Color.black.opacity(0.04)) {
                    Image(systemName: "key.fill").font(.system(size: 10))
                    Text(provider.kind.needsKey ? "Key saved" : "Ready")
                }
            }
        }
    }

    private func pill<C: View>(tint: Color, fill: Color, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) { content() }
            .font(.system(size: 13))
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
    }

    @ViewBuilder private var defaultButton: some View {
        let enabled = store.isConfigured(provider)
        Button {
            store.defaultProviderID = isDefault ? nil : provider.id
        } label: {
            HStack(spacing: 6) {
                if isDefault { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
                Text(isDefault ? "Default" : "Set as default")
                    .font(.system(size: 13.5, weight: .semibold))
            }
            .foregroundStyle(MagpieTheme.accentGlassInk)
            .shadow(color: .white.opacity(0.7), radius: 0, y: 1)
            .padding(.horizontal, 18)
            .frame(height: 38)
            .background(AccentGlassCapsule())
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.microAnimated)
        .disabled(!enabled)
        .help(isDefault ? "This provider powers AI features. Click to unset." : "Use this provider for AI features")
    }
}

// MARK: - CLI Agents

struct CLIAgentsSettingsView: View {
    let detector: CLIAgentDetector
    @AppStorage("ai.defaultCLIAgent") private var defaultAgentID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Terminal coding agents installed on this Mac. The default one is pre-selected when you export a build pack.")
                    .font(.system(size: 12)).foregroundStyle(MagpieTheme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { detector.detectAll() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium))
                }.buttonStyle(.plain).foregroundStyle(MagpieTheme.accent).help("Re-scan")
            }

            ForEach(CLIAgent.all) { agent in
                CLIAgentRow(agent: agent, status: detector.status(for: agent),
                            isDefault: defaultAgentID == agent.id,
                            onSetDefault: { defaultAgentID = (defaultAgentID == agent.id ? "" : agent.id) })
            }
        }
        .onAppear { if detector.statuses.isEmpty { detector.detectAll() } }
    }
}

private struct CLIAgentRow: View {
    let agent: CLIAgent
    let status: CLIStatus
    let isDefault: Bool
    let onSetDefault: () -> Void

    @AppStorage("isDarkMode") private var isDarkMode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "terminal").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(MagpieTheme.accent).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(agent.displayName).font(.system(size: 13, weight: .semibold)).foregroundStyle(MagpieTheme.ink)
                        if agent.isLegacy {
                            Text("LEGACY").font(.system(size: 8, weight: .bold)).foregroundStyle(MagpieTheme.mutedInk)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(MagpieTheme.mutedInk.opacity(0.15)))
                        }
                    }
                    Text(agent.summary).font(.system(size: 11)).foregroundStyle(MagpieTheme.mutedInk)
                }
                Spacer()
                statusView
            }

            if case .installed = status {
                Button { onSetDefault() } label: {
                    Text(isDefault ? "✓ Default agent" : "Set as default")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(SettingsButtonStyle(prominent: isDefault, enabled: true))
            } else if case .notFound = status {
                VStack(alignment: .leading, spacing: 6) {
                    commandRow(label: "Install", command: agent.installCommand)
                    commandRow(label: "Sign in", command: agent.authCommand)
                    Link("Docs ↗", destination: URL(string: agent.docsURL)!)
                        .font(.system(size: 11)).foregroundStyle(MagpieTheme.accent)
                }
            }
        }
        .padding(14)
        .background(SettingsStyle.card(isDarkMode))
    }

    @ViewBuilder private var statusView: some View {
        switch status {
        case .installed(let version, _):
            Label(version, systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon).font(.system(size: 11, weight: .medium))
                .foregroundStyle(.green).lineLimit(1)
        case .detecting, .unknown:
            ProgressView().controlSize(.small)
        case .notFound:
            Text("Not found").font(.system(size: 11, weight: .medium)).foregroundStyle(.orange)
        }
    }

    private func commandRow(label: String, command: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(MagpieTheme.mutedInk)
                .frame(width: 44, alignment: .leading)
            Text(command).font(.system(size: 11, design: .monospaced)).foregroundStyle(MagpieTheme.ink)
                .textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundStyle(MagpieTheme.mutedInk)
            }.buttonStyle(.plain).help("Copy")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(SettingsStyle.field(isDarkMode))
    }
}

// MARK: - About

struct AboutSettingsView: View {
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(v) (\(b))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Magpie").font(.system(size: 18, weight: .bold)).foregroundStyle(MagpieTheme.ink)
            Text("Version \(version)").font(.system(size: 12)).foregroundStyle(MagpieTheme.mutedInk)
            Text("A personal library of references, skills, MCP servers and snippets for vibe-coders — exportable as build packs your AI agent can start from.")
                .font(.system(size: 12)).foregroundStyle(MagpieTheme.mutedInk)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }
}

// MARK: - Shared styling

// MARK: - MCP Server

/// Lets an AI agent connect to this library over a local MCP endpoint. Toggles the
/// loopback server (MCPServerManager.shared) and hands the user a ready-to-paste
/// connection command / JSON config.
struct MCPSettingsView: View {
    @AppStorage("mcpEnabled") private var enabled = false
    @AppStorage("mcpPort") private var port = 4319
    @AppStorage("isDarkMode") private var isDarkMode = false
    // Per-capability permissions (keys match MCPCapability.key). Default on.
    @AppStorage("mcpCap_browse") private var capBrowse = true
    @AppStorage("mcpCap_create") private var capCreate = true
    @AppStorage("mcpCap_add") private var capAdd = true
    @AppStorage("mcpCap_edit") private var capEdit = true
    @AppStorage("mcpCap_export") private var capExport = true
    @State private var copied: String?

    private var manager: MCPServerManager { .shared }
    private var token: String { manager.token }
    private var endpoint: String { "http://127.0.0.1:\(port)/mcp" }
    private var claudeCommand: String {
        "claude mcp add --transport http magpie \(endpoint) --header \"Authorization: Bearer \(token)\""
    }
    private var jsonConfig: String {
        """
        {
          "mcpServers": {
            "magpie": {
              "type": "http",
              "url": "\(endpoint)",
              "headers": { "Authorization": "Bearer \(token)" }
            }
          }
        }
        """
    }

    private var statusText: String {
        guard enabled else { return "Off" }
        return manager.isRunning ? "Running — listening on 127.0.0.1:\(port)" : "Starting…"
    }
    private var statusColor: Color {
        (enabled && manager.isRunning) ? MagpieTheme.accent : MagpieTheme.mutedInk
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Let an AI agent (Claude Code, Cursor…) browse this library and add to it over a local connection. The server only listens on 127.0.0.1 and requires the token below. Keep Magpie running while you use it.")
                .font(.system(size: 12))
                .foregroundStyle(MagpieTheme.mutedInk)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Enable MCP server")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(MagpieTheme.ink)
                    Text(statusText)
                        .font(.system(size: 11))
                        .foregroundStyle(statusColor)
                }
                Spacer()
                Toggle("Enable MCP server", isOn: $enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(MagpieTheme.accent)
            }
            .padding(12)
            .background(SettingsStyle.card(isDarkMode))
            .onChange(of: enabled) { _, newValue in manager.apply(enabled: newValue) }

            // Everything below only shows while the server is enabled.
            if enabled {
                if let err = manager.lastError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SettingsStyle.sectionHeader("Connection")
                HStack(spacing: 10) {
                    SettingsStyle.fieldLabel("Port")
                    TextField("4319", value: $port, format: .number.grouping(.never))
                        .textFieldStyle(.plain)
                        .frame(width: 70)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(SettingsStyle.field(isDarkMode))
                        .onChange(of: port) { _, _ in manager.restart() }
                    Spacer()
                }
                copyRow(label: "Endpoint", value: endpoint, id: "endpoint")
                copyRow(label: "Token", value: token, id: "token")

                SettingsStyle.sectionHeader("Permissions")
                Text("Choose what a connected agent may do. Changes apply immediately — a disabled action disappears from the agent's tool list.")
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                permissionToggle(.browse, $capBrowse)
                permissionToggle(.create, $capCreate)
                permissionToggle(.add, $capAdd)
                permissionToggle(.edit, $capEdit)
                permissionToggle(.export, $capExport)

                SettingsStyle.sectionHeader("Connect your agent")
                actionButton("Copy Claude Code command", icon: "terminal", id: "cmd") { copy(claudeCommand, id: "cmd") }
                actionButton("Copy JSON config", icon: "curlybraces", id: "json") { copy(jsonConfig, id: "json") }

                Text("Paste the command in a terminal, or add the JSON to your agent's MCP config. Then ask it to search your library, add images/snippets, or export a context pack.")
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(MagpieTheme.uiMotion, value: enabled)
    }

    private func permissionToggle(_ capability: MCPCapability, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(capability.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MagpieTheme.ink)
                Text(capability.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(MagpieTheme.mutedInk)
            }
        }
        .toggleStyle(.switch)
        .tint(MagpieTheme.accent)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(SettingsStyle.card(isDarkMode))
    }

    private func copyRow(label: String, value: String, id: String) -> some View {
        HStack(spacing: 10) {
            SettingsStyle.fieldLabel(label).frame(width: 64, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(MagpieTheme.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { copy(value, id: id) } label: {
                Text(copied == id ? "Copied" : "Copy").font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(SettingsButtonStyle(prominent: false, enabled: true))
        }
        .padding(10)
        .background(SettingsStyle.field(isDarkMode))
    }

    private func actionButton(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 12, weight: .medium))
                Text(copied == id ? "Copied to clipboard" : title).font(.system(size: 12, weight: .medium))
                Spacer()
            }
        }
        .buttonStyle(SettingsButtonStyle(prominent: false, enabled: true))
    }

    private func copy(_ text: String, id: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(MagpieTheme.uiMotion) { copied = id }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            withAnimation(MagpieTheme.uiMotion) { if copied == id { copied = nil } }
        }
    }
}

enum SettingsStyle {
    static func card(_ dark: Bool) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(dark ? Color.white.opacity(0.04) : Color.white.opacity(0.6))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(MagpieTheme.hairline, lineWidth: 1))
    }

    static func field(_ dark: Bool) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(MagpieTheme.hairline, lineWidth: 1))
    }

    static func sectionHeader(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(MagpieTheme.mutedInk)
            .textCase(.uppercase).tracking(0.6).padding(.top, 4)
    }

    static func fieldLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(MagpieTheme.mutedInk)
            .textCase(.uppercase).tracking(0.5)
    }

    static func actionRow(icon: String, title: String, subtitle: String,
                          destructive: Bool = false, action: @escaping () -> Void) -> some View {
        ActionRow(icon: icon, title: title, subtitle: subtitle, destructive: destructive, action: action)
    }
}

private struct ActionRow: View {
    let icon: String, title: String, subtitle: String
    let destructive: Bool
    let action: () -> Void
    @AppStorage("isDarkMode") private var isDarkMode = false
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(destructive ? .red : MagpieTheme.accent).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(destructive ? .red : MagpieTheme.ink)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(MagpieTheme.mutedInk)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(MagpieTheme.mutedInk)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(hover ? (isDarkMode ? Color.white.opacity(0.05) : Color.black.opacity(0.04)) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct SettingsButtonStyle: ButtonStyle {
    let prominent: Bool
    let enabled: Bool
    @AppStorage("isDarkMode") private var isDarkMode = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(prominent ? .white : (enabled ? MagpieTheme.ink : MagpieTheme.mutedInk))
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(prominent ? MagpieTheme.accent
                          : (isDarkMode ? Color.white.opacity(0.08) : Color.black.opacity(0.05)))
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
