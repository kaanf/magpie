//
//  AIProvidersSettings.swift
//  Magpie
//
//  Settings → AI providers: one card for the chosen provider, and what AI is
//  used for. (18.4, 18.7, 18.9)
//

import SwiftUI
import AppKit

/// Per-feature switches for AI. Read where each feature is offered.
enum AIFeatures {
    static let variationKey = "ai.feature.variation"
    static let autoTagKey = "ai.feature.autotag"
    static let briefKey = "ai.feature.brief"
}

/// Short provider names, for tiles and sentences.
enum ProviderBrand {
    static func shortName(_ provider: AIProvider) -> String {
        switch provider.id {
        case "gemini": return "Gemini"
        case "xai": return "xAI"
        case "ollama": return "Ollama"
        case "claudecode": return "Claude Code"
        default: return provider.displayName
        }
    }
}

struct AIProvidersSettingsView: View {
    let store: AIProviderStore
    @State private var selectedID = ""
    @AppStorage(AIFeatures.variationKey) private var variationsOn = true
    @AppStorage(AIFeatures.autoTagKey) private var tagsOn = true
    @AppStorage(AIFeatures.briefKey) private var goalOn = true

    private static let order = ["anthropic", "claudecode", "openai", "gemini", "openrouter", "xai", "deepseek", "mistral", "ollama"]
    private var providers: [AIProvider] {
        Self.order.compactMap(AIProvider.provider(id:)) + AIProvider.all.filter { !Self.order.contains($0.id) }
    }
    private var selected: AIProvider? { AIProvider.provider(id: selectedID) ?? providers.first }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            VStack(alignment: .leading, spacing: SettingsMetrics.groupSpacing) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(providers) { provider in
                        ProviderTile(provider: provider, isSelected: provider.id == selected?.id, note: note(for: provider)) {
                            selectedID = provider.id
                            Task { await store.refreshModelsIfNeeded(provider) }
                        }
                    }
                }
                if let selected {
                    VStack(alignment: .leading, spacing: 8) {
                        ProviderCard(provider: selected, store: store)
                            .id(selected.id)
                        if selected.kind.needsKey {
                            Text("Keys stay in your Mac's Keychain.")
                                .font(.system(size: 13))
                                .foregroundStyle(MagpieTheme.floatingMuted)
                                .padding(.leading, 2)
                        }
                    }
                }
            }

            SettingsSection("Use AI for") {
                SettingsRow(title: "Variations", subtitle: variationsSubtitle, isCompact: true) {
                    MagpieSwitch(isOn: $variationsOn).accessibilityLabel("Variations")
                }
                SettingsDivider()
                SettingsRow(title: "Tags", subtitle: withDefault("From what's in the picture or video"), isCompact: true) {
                    MagpieSwitch(isOn: $tagsOn).accessibilityLabel("Tags")
                }
                SettingsDivider()
                SettingsRow(title: "Export goal", subtitle: withDefault("Improves what you wrote"), isCompact: true) {
                    MagpieSwitch(isOn: $goalOn).accessibilityLabel("Export goal")
                }
            }
        }
        .onAppear {
            if selectedID.isEmpty { selectedID = store.defaultProviderID ?? "anthropic" }
        }
    }

    private func note(for provider: AIProvider) -> ProviderTile.Note? {
        if provider.id == store.defaultProviderID { return .text("Default") }
        if isConnected(provider) { return .connected }
        return provider.kind == .ollama ? .text("Local") : nil
    }

    private func isConnected(_ provider: AIProvider) -> Bool {
        switch store.result(for: provider) {
        case .success: return true
        case .failure: return false
        default: return provider.kind.needsKey && store.hasKey(provider)
        }
    }

    /// Only some providers make images; the default one may not be among them.
    private var variationsSubtitle: String {
        guard let maker = AIClient.imageProviders.first else { return "Needs a Gemini, OpenAI or xAI key" }
        return "New takes on an image, made by \(ProviderBrand.shortName(maker))"
    }

    private func withDefault(_ text: String) -> String {
        store.defaultProviderID == nil ? "Needs a default provider" : text
    }
}

private struct ProviderTile: View {
    /// A light alone says "connected": the word doesn't fit beside long names.
    enum Note: Equatable {
        case text(String)
        case connected
    }

    let provider: AIProvider
    let isSelected: Bool
    let note: Note?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                BrandLogo(name: provider.id)
                Text(ProviderBrand.shortName(provider))
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(ControlColor.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                switch note {
                case .text(let text): StatusText(text: text).fixedSize()
                case .connected: Circle().fill(ControlColor.green).frame(width: 7, height: 7)
                case nil: EmptyView()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background {
                shape.fill(ControlColor.glassGroup)
                if isHovered && !isSelected { shape.fill(ControlColor.fill.opacity(0.5)) }
                if isSelected { shape.strokeBorder(ControlColor.ink, lineWidth: 2) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(note == .connected ? "Connected" : "")
        .accessibilityValue(note == .connected ? "Connected" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Key (or server), model, state of the connection and the default choice.
private struct ProviderCard: View {
    let provider: AIProvider
    let store: AIProviderStore

    @State private var keyDraft = ""
    @State private var showsKey = false
    @State private var isEditingKey = false
    @FocusState private var isFocused: Bool

    private var isDefault: Bool { store.defaultProviderID == provider.id }
    private var isTesting: Bool { store.result(for: provider) == .testing }
    private var isKeyRejected: Bool { store.result(for: provider) == .failure(ProviderConnectionService.keyRejected) }

    var body: some View {
        SettingsGroup {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(ProviderBrand.shortName(provider))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ControlColor.ink)
                    status
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                actions
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .frame(height: 56)

            VStack(alignment: .leading, spacing: 12) {
                if provider.kind == .claudeCode {
                    Text("Uses your Claude Pro or Max sign-in, so there is no key. Needs Claude Code on this Mac and counts toward its limits. Can't make images. Experimental.")
                        .font(.system(size: 13))
                        .foregroundStyle(MagpieTheme.floatingMuted)
                        .fixedSize(horizontal: false, vertical: true)
                } else if provider.kind.needsKey {
                    formRow("API key") { keyField }
                } else {
                    formRow("Server") { serverField }
                }
                formRow("Model") { modelField }
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.bottom, SettingsMetrics.rowInset)
        }
        .onAppear { isEditingKey = !store.hasKey(provider) }
    }

    @ViewBuilder private var actions: some View {
        if !store.isConfigured(provider) {
            if let url = URL(string: provider.docsURL) {
                SmallPill(title: "Get a key", role: .primary) { NSWorkspace.shared.open(url) }
            }
        } else if isKeyRejected, !isEditingKey {
            SmallPill(title: "Replace key", action: replaceKey)
        } else {
            SmallPill(title: "Test") { Task { await store.test(provider) } }
                .disabled(isTesting)
                .help("Check the connection and load the models")
            SmallPill(title: isDefault ? "Remove default" : "Make default") {
                store.defaultProviderID = isDefault ? nil : provider.id
            }
            .help("The default provider writes tags, prompts and export goals")
        }
    }

    @ViewBuilder private var status: some View {
        switch store.result(for: provider) {
        case .testing:
            StatusText(text: "Testing…")
        case .success:
            StatusText(text: store.latency(for: provider).map { "Connected in \($0) ms" } ?? "Connected", dot: ControlColor.green)
        case .failure(let message):
            let text = isKeyRejected
                ? "\(ProviderBrand.shortName(provider)) rejected this key. Check it or paste a new one."
                : message
            StatusText(text: text, tint: ControlColor.warning).help(text)
        case .idle where !store.isConfigured(provider):
            StatusText(text: "Not connected")
        case .idle:
            StatusText(text: provider.kind.needsKey ? "Key saved" : "Not tested yet")
        }
    }

    private func formRow(_ label: String, @ViewBuilder field: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(MagpieTheme.floatingMuted)
                .frame(width: 72, alignment: .leading)
            field()
        }
        .frame(minHeight: ControlMetrics.control)
    }

    // MARK: Key

    @ViewBuilder private var keyField: some View {
        HStack(spacing: 6) {
            if store.hasKey(provider) && !isEditingKey {
                Text(showsKey ? store.apiKey(for: provider) : maskedKey)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(ControlColor.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2, perform: replaceKey)
                    .help("Double-click to replace the key")
            } else {
                Group {
                    if showsKey { TextField("", text: $keyDraft) } else { SecureField("", text: $keyDraft) }
                }
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(ControlColor.ink)
                .focused($isFocused)
                .overlay(alignment: .leading) {
                    if keyDraft.isEmpty {
                        Text("Paste your key")
                            .font(.system(size: 13))
                            .foregroundStyle(MagpieTheme.floatingMuted)
                            .allowsHitTesting(false)
                    }
                }
                .onSubmit(saveKey)
                .accessibilityLabel("API key")
            }
            if store.hasKey(provider) || !keyDraft.isEmpty {
                Button { showsKey.toggle() } label: {
                    Image(systemName: showsKey ? "eye.slash" : "eye")
                        .font(.system(size: 12))
                        .foregroundStyle(MagpieTheme.floatingMuted)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showsKey ? "Hide key" : "Show key")
                .accessibilityLabel(showsKey ? "Hide key" : "Show key")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .fieldBox(focused: isFocused)

        // The field's one next step, always in the same place.
        if !keyDraft.isEmpty {
            SmallPill(title: "Save", role: .primary, action: saveKey)
        } else if store.hasKey(provider) {
            if isEditingKey {
                SmallPill(title: "Cancel") { isEditingKey = false }
            } else {
                SmallPill(title: "Remove") {
                    store.setAPIKey("", for: provider)
                    isEditingKey = true
                }
            }
        }
    }

    private var maskedKey: String {
        let key = store.apiKey(for: provider)
        guard key.count > 8 else { return String(repeating: "•", count: max(key.count, 8)) }
        let dash = key.firstIndex(of: "-").map { key.distance(from: key.startIndex, to: $0) + 1 } ?? 3
        let shown = key.count > 14 ? min(7, dash + 4) : 3
        return key.prefix(shown) + String(repeating: "•", count: 14) + key.suffix(4)
    }

    private func replaceKey() {
        keyDraft = ""
        isEditingKey = true
        // The field is there with the next update.
        DispatchQueue.main.async { isFocused = true }
    }

    private func saveKey() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        store.setAPIKey(key, for: provider)
        keyDraft = ""
        isEditingKey = false
        showsKey = false
        // Shows at once whether it works, and which models it can use.
        Task { await store.refreshModels(provider) }
    }

    // MARK: Server and model

    private var serverField: some View {
        TextField("", text: Binding(
            get: { store.baseURL(for: provider) },
            set: { store.setBaseURL($0, for: provider) }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 13, design: .monospaced))
        .foregroundStyle(ControlColor.ink)
        .focused($isFocused)
        .padding(.horizontal, 12)
        .fieldBox(focused: isFocused)
        .accessibilityLabel("Server address")
    }

    @ViewBuilder private var modelField: some View {
        let models = store.discoveredModels(for: provider)
        let current = store.selectedModel(for: provider)
        if models.isEmpty {
            Text(isTesting ? "Loading models…" : store.isConfigured(provider) ? "Test to see the models" : "Add a key to see the models")
                .font(.system(size: 13))
                .foregroundStyle(MagpieTheme.floatingMuted)
        } else {
            PopUpMenu(title: current) {
                ForEach(models, id: \.self) { model in
                    Button {
                        store.setSelectedModel(model, for: provider)
                    } label: {
                        if model == current { Label(model, systemImage: "checkmark") } else { Text(model) }
                    }
                }
                Divider()
                Button("Reload models") { Task { await store.refreshModels(provider) } }
            }
        }
    }
}
