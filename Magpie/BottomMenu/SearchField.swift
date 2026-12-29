//
//  SearchField.swift
//  Magpie
//
//  The bottom menu while searching, and the panel above it before anything is
//  typed: last searches, types and colors.
//

import SwiftUI

struct SearchField: View {
    let search: LibrarySearch

    static let width: CGFloat = 440
    private static let prompt = AppFeatures.textAssets
        ? "Names, prompts, notes, tags, sites, code" : "Names, prompts, notes, tags, sites"

    @FocusState private var isFocused: Bool
    @State private var text: String
    @State private var clickMonitor: Any?
    /// Saves found, filled in by the gallery's result count.
    @Environment(\.searchResultCount) private var resultCount

    init(search: LibrarySearch) {
        self.search = search
        // The field comes back after a selection with the search still on.
        _text = State(initialValue: search.query)
    }

    var body: some View {
        HStack(spacing: 0) {
            MenuGlyph(icon: .search)
                .foregroundStyle(MagpieTheme.floatingInk)
                .frame(width: FloatingMetrics.height)
                .menuPiece()

            TextField("", text: $text,
                      prompt: Text(Self.prompt).foregroundStyle(MagpieTheme.floatingMuted))
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(MagpieTheme.floatingInk)
                .focused($isFocused)
                .onKeyPress(.escape) {
                    search.close()
                    return .handled
                }
                // Return keeps the search; the arrow keys go to the results.
                .onKeyPress(.return) {
                    search.query = text
                    search.remember()
                    leave()
                    return .handled
                }
                .menuText(text, prompt: Self.prompt)

            if !search.trimmedQuery.isEmpty {
                Text(savesLabel(resultCount))
                    .font(.system(size: FloatingMetrics.panelText))
                    .monospacedDigit()
                    .foregroundStyle(MagpieTheme.floatingMuted)
                    .padding(.horizontal, 6)
                    .menuPiece()
            }

            BottomMenuButton(icon: .close, title: "Close", key: "Esc") { search.close() }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: Self.width)
        .onAppear { isFocused = true }
        .onDisappear { stopClickMonitor() }
        .onChange(of: search.focusRequest) { _, _ in isFocused = true }
        .onChange(of: search.query) { _, query in
            // Picked in the panel.
            if query != text { text = query }
        }
        .onChange(of: isFocused) { _, focused in
            if focused { startClickMonitor() } else { stopClickMonitor() }
        }
        // Applied once typing pauses; clearing applies at once.
        .task(id: text) {
            guard text != search.query else { return }
            if !text.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled else { return }
            search.query = text
        }
    }

    /// Gives the keyboard back to the cards.
    private func leave() {
        isFocused = false
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// SwiftUI on macOS keeps a text field focused when the user clicks
    /// something else. The click itself still goes through.
    private func startClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            guard let content = event.window?.contentView else { return event }
            let hit = content.hitTest(content.convert(event.locationInWindow, from: nil))
            let inTextField = sequence(first: hit, next: { $0?.superview }).prefix(3)
                .contains { $0 is NSTextView || $0 is NSTextField }
            if !inTextField { leave() }
            return event
        }
    }

    private func stopClickMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }
}

extension EnvironmentValues {
    /// Saves the open search has found.
    @Entry var searchResultCount = 0
}

// MARK: - Panel

struct SearchPanel: View {
    let search: LibrarySearch
    /// Everything that can be found.
    let assets: [AssetItem]
    /// "Trash, Blue": what the search is limited to.
    var scope: String?
    var color: BaseColor?
    let onWiden: () -> Void
    let onType: (AssetType) -> Void
    let onColor: (BaseColor) -> Void

    /// Counted once per opening, not on every render.
    @State private var recentCounts: [String: Int] = [:]
    @State private var typeCounts: [AssetType: Int] = [:]

    var body: some View {
        let types = AssetType.searchable.filter { typeCounts[$0, default: 0] > 0 }
        VStack(alignment: .leading, spacing: 0) {
            if let scope {
                HStack {
                    Text("Searching in \(scope)")
                        .font(.system(size: FloatingMetrics.panelText))
                        .foregroundStyle(MagpieTheme.floatingInk)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    SmallPill(title: "Search everything", action: onWiden)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            if !search.recents.isEmpty {
                heading("Recent")
                ForEach(search.recents, id: \.self) { recent in
                    SearchPanelRow(title: recent, count: recentCounts[recent] ?? 0) { search.query = recent }
                }
            }
            if !types.isEmpty {
                heading("Type")
                LazyVGrid(columns: [GridItem(spacing: 8), GridItem()], spacing: 0) {
                    ForEach(types, id: \.self) { type in
                        SearchPanelRow(title: type.pluralName, count: typeCounts[type] ?? 0) { onType(type) }
                    }
                }
            }
            heading("Color")
            ColorDots(selected: color, onPick: onColor)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 8)
        }
        .padding(8)
        .frame(maxWidth: SearchField.width)
        .floatingSurface(RoundedRectangle(cornerRadius: FloatingMetrics.panelRadius, style: .continuous))
        .onAppear {
            typeCounts = Dictionary(grouping: assets, by: \.assetType).mapValues(\.count)
            recentCounts = Dictionary(uniqueKeysWithValues: search.recents.map { recent in
                (recent, assets.count { $0.matches(recent) })
            })
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: FloatingMetrics.captionText, weight: .medium))
            .foregroundStyle(MagpieTheme.floatingMuted)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 4)
    }
}

// MARK: - Scope and filters

/// Above the menu once something is typed: where the search looks, and a type
/// and color to narrow it by.
struct SearchFilters: View {
    /// "Trash", "Unsorted" or a collection; nil when everything is searched.
    let scope: String?
    let options: LibraryViewOptions
    let onWiden: () -> Void
    let onType: (AssetType?) -> Void
    let onColor: (BaseColor?) -> Void

    var body: some View {
        HStack(spacing: 14) {
            if let scope {
                HStack(spacing: 2) {
                    Text("In \(scope)")
                        .fontWeight(.medium)
                        .foregroundStyle(MagpieTheme.floatingInk)
                        .lineLimit(1)
                        .frame(maxWidth: 220)
                        .fixedSize()
                    Button(action: onWiden) {
                        MenuGlyph(icon: .close, size: 13)
                            .foregroundStyle(MagpieTheme.floatingIdle)
                            .frame(width: 32, height: FloatingMetrics.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.microAnimated)
                    .focusable(false)
                    .help("Search everything")
                    .accessibilityLabel("Search everything")
                }
            }
            PopUpMenu(title: options.type?.pluralName ?? "Any type", width: 112) {
                typeRow("Any type", nil)
                ForEach(AssetType.searchable, id: \.self) { typeRow($0.pluralName, $0) }
            }
            ColorDots(selected: options.color) { onColor(options.color == $0 ? nil : $0) }
        }
        .font(.system(size: 14))
        .padding(.leading, scope == nil ? 8 : 18)
        .padding(.trailing, 18)
        .frame(height: FloatingMetrics.height)
        .floatingSurface(Capsule())
    }

    private func typeRow(_ title: String, _ type: AssetType?) -> some View {
        Button { onType(type) } label: {
            if options.type == type { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}

private struct SearchPanelRow: View {
    let title: String
    let count: Int
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: FloatingMetrics.menuText))
                    .foregroundStyle(MagpieTheme.floatingInk)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("\(count)")
                    .font(.system(size: FloatingMetrics.captionText))
                    .monospacedDigit()
                    .foregroundStyle(MagpieTheme.floatingMuted)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: FloatingMetrics.rowRadius, style: .continuous).fill(MagpieTheme.floatingHighlight)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
    }
}
