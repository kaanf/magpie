//
//  GalleryGridView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

enum SidebarCategory: String, CaseIterable, Identifiable {
    case all = "All"
    case unsorted = "Unsorted"
    case trash = "Trash"
    var id: String { rawValue }
}

enum MainTab: String, CaseIterable, Identifiable {
    case library = "Library"
    case collections = "Collections"
    case spaces = "Boards" // third tab now shows the user's boards collection
                           // (the Projects grid code is parked for later reuse)

    var id: String { rawValue }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case mostRecent = "Most recent"
    case oldestFirst = "Oldest first"
    case nameAZ = "Name A-Z"
    case nameZA = "Name Z-A"

    var id: String { rawValue }

    /// Label in the View panel's sort segments.
    var shortLabel: String {
        switch self {
        case .mostRecent: return "Newest"
        case .oldestFirst: return "Oldest"
        case .nameAZ: return "A–Z"
        case .nameZA: return "Z–A"
        }
    }
}

/// Posted by the app menu ("Settings…", "About Magpie"); `object` is the
/// `SettingsTab` to open on.
extension Notification.Name {
    static let magpieOpenSettings = Notification.Name("magpieOpenSettings")
}

/// The asset whose custom context menu is open, plus where the pointer was
/// (in the gallery coordinate space) — the menu opens there.
/// Holds the card under the pointer for the shared right-click catcher.
final class HoveredCard {
    var asset: AssetItem?
}

struct ContextTarget {
    let asset: AssetItem
    let point: CGPoint
}

/// A collection or board card whose right-click menu is open.
enum CardMenuTarget {
    case collection(name: String, point: CGPoint)
    case board(Board, point: CGPoint)

    var point: CGPoint {
        switch self {
        case .collection(_, let point), .board(_, let point): return point
        }
    }
}

/// What the rename prompt is renaming.
enum RenameTarget {
    case collection(String)
    case board(Board)
}

/// A pending collection export: which collection, its assets and the chosen
/// target. Held while the goal sheet is shown, then handed to ContextPackExporter.
struct PendingExport: Identifiable {
    let id = UUID()
    let name: String
    let assets: [AssetItem]
    let target: ExportTarget
}

struct GalleryGridView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.displayScale) private var displayScale
    let assets: [AssetItem]
    @Binding var selectedAsset: AssetItem?
    let animationNamespace: Namespace.ID

    // State only this screen uses lives here, not in ContentView: a change to it
    // then re-renders the gallery alone instead of the whole window (which also
    // re-filters every asset of every library).
    @State private var selectedCategory: SidebarCategory = .all
    @AppStorage(GridDensity.key) private var columnCount: Double = 4
    /// Experimental virtual grid (VIRTUAL_MASONRY_SPEC.md). Hidden: set with
    /// `defaults write` or `--args -virtualGrid YES`.
    @AppStorage("virtualGrid") private var virtualGrid = false
    @State private var isImporting = false

    /// The rendered theme (source of truth: ThemeStore, applied at the root).
    @Environment(\.colorScheme) private var colorScheme
    private var isDarkMode: Bool { colorScheme == .dark }
    @State private var selectedTab: MainTab = .library
    @State private var activeCollectionFilter: String? = nil
    @State private var activeColorFilter: BaseColor? = nil
    @State private var showSettings = false
    /// Tab the settings window opens on (the app menu's "About" opens on .about).
    @State private var settingsTab: SettingsTab = .general
    /// Whether the toolbar "View" panel (category · color · columns · sort) is open.
    @State private var showViewPanel = false
    /// Column count when the current trackpad pinch began.
    @State private var pinchStartColumns: Double?
    /// Lets a card glide between columns when the column count changes.
    @Namespace private var gridNamespace
    @State private var sortOrder: SortOrder = .mostRecent
    @FocusState private var isSearchFocused: Bool
    @State private var assetToDelete: AssetItem? = nil
    @State private var showDeleteConfirmation = false

    @State private var contextTarget: ContextTarget?
    /// Card under the pointer, read only on right-click. A plain reference
    /// (not observed), so hovering never re-renders the gallery.
    @State private var hoveredCard = HoveredCard()
    /// Right-click menu of a collection / board card.
    @State private var cardMenu: CardMenuTarget?
    /// Rename prompt (collections and boards).
    @State private var renameTarget: RenameTarget?
    @State private var renameText = ""
    /// Whether the custom "+" (add) menu is open.
    @State private var showAddMenu = false
    /// Whether the "Library ▾" switcher menu is open.
    @State private var showLibraryMenu = false

    // Boards tab: all boards the user created (across projects).
    @Query(sort: \Board.dateModified, order: .reverse) private var allBoards: [Board]
    @State private var openBoard: Board?
    @State private var showNewBoardSheet = false

    @Query(sort: \AssetCollection.dateAdded, order: .reverse) private var savedCollections: [AssetCollection]
    @State private var showNewCollectionSheet = false

    // Libraries the user can switch between (the "Library ▾" menu). The active
    // one is mirrored in AppStorage so model code can read it too.
    @Query(sort: \Library.dateCreated) private var libraries: [Library]
    @AppStorage("activeLibraryID") private var activeLibraryIDString: String = ""
    /// When set, the Collections tab shows this collection's contents in-place
    /// (a dedicated browse screen) instead of the grid of collection folders.
    @State private var openCollection: String? = nil

    @State private var isDropTargeted = false
    @State private var showWebLinkSheet = false
    @State private var showCodeSnippetSheet = false
    @State private var showMCPServerSheet = false
    @State private var showSkillSheet = false

    // A collection export awaiting its goal sheet (set from the export menus).
    @State private var pendingExport: PendingExport?
    @State private var designLanguageTarget: DesignLanguageTarget?

    /// Memoized filter/sort, masonry split and collection groups (see
    /// GalleryDerivedCache). Not observable: it never triggers an update.
    @State private var derived = GalleryDerivedCache()
    /// The search query the library is filtered by — the single source of truth
    /// for "is a search active". The text being typed lives inside
    /// `GallerySearchField`, which commits it here ~150 ms after typing pauses,
    /// so a keystroke re-renders only the field, not the whole gallery.
    @State private var debouncedSearch = ""

    private var isTrashView: Bool {
        selectedCategory == .trash
    }

    // MARK: - Active library

    private var activeLibraryID: UUID? { UUID(uuidString: activeLibraryIDString) }

    /// Collections belonging to the active library (before seeding, when no id is
    /// set, fall back to all so nothing disappears).
    private var activeCollections: [AssetCollection] {
        guard let id = activeLibraryID else { return savedCollections }
        return savedCollections.filter { $0.libraryID == id }
    }

    private var currentLibraryName: String {
        libraries.first { $0.id == activeLibraryID }?.name ?? libraries.first?.name ?? "Library"
    }

    /// Live assets grouped by collection, plus the category counters; recomputed
    /// only when membership / trash state / order / collections change.
    private var groups: GalleryDerivedCache.Groups {
        derived.groups(assets)
    }

    // Names of collections that have live assets — passed into cards to avoid per-card @Query
    private var allCollections: [String] { groups.names }

    /// The canonical list of every collection: real `AssetCollection` objects
    /// (including empty ones) plus any legacy names still living only on assets.
    private var collectionNames: [String] {
        Set(activeCollections.map(\.name)).union(allCollections).sorted()
    }

    /// Live assets belonging to `name` ("Unassigned" = saves not in any
    /// collection), newest first.
    private func assets(inCollection name: String) -> [AssetItem] {
        name == "Unassigned" ? groups.unassigned : groups.items(in: name)
    }

    /// Assets of the collection currently open in the Collections tab.
    private var openCollectionAssets: [AssetItem] {
        guard let name = openCollection else { return [] }
        return assets(inCollection: name)
    }

    private var categoryAssets: [AssetItem] {
        switch selectedCategory {
        case .all:
            return assets.filter { !$0.isTrash }
        case .unsorted:
            return assets.filter { !$0.isTrash && $0.isUnassigned }
        case .trash:
            return assets.filter { $0.isTrash }
        }
    }

    private var filteredAssets: [AssetItem] {
        // Fingerprint only what this filter + sort actually reads (see
        // GalleryDerivedCache.Fields for why that matters).
        let isSearching = !debouncedSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var fields: GalleryDerivedCache.Fields = .base
        if isSearching || sortOrder == .nameAZ || sortOrder == .nameZA { fields.insert(.title) }
        if activeColorFilter != nil { fields.insert(.colors) }
        if isSearching { fields.insert(.text) }

        let key = GalleryDerivedCache.FilterKey(
            signature: GalleryDerivedCache.signature(of: assets, fields: fields),
            category: selectedCategory,
            collectionFilter: activeCollectionFilter,
            colorFilter: activeColorFilter,
            search: debouncedSearch,
            sort: sortOrder
        )
        return derived.filtered(key) { computeFilteredAssets(search: key.search) }
    }

    private func computeFilteredAssets(search: String) -> [AssetItem] {
        var items = categoryAssets

        if let collectionFilter = activeCollectionFilter {
            items = items.filter { $0.inCollection(collectionFilter) }
        }

        if let colorFilter = activeColorFilter {
            items = items.filter { asset in
                guard let hexes = asset.dominantColorsHex, !hexes.isEmpty else { return false }
                return ColorIndex.buckets(forHexes: hexes).contains(colorFilter)
            }
        }

        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [AssetItem]
        if query.isEmpty {
            filtered = items
        } else {
            // Case/diacritic-insensitive match without lowercasing (= copying)
            // every field — code snippets can be large.
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            func has(_ text: String) -> Bool { text.range(of: query, options: options) != nil }
            filtered = items.filter {
                has($0.title) ||
                has($0.prompt) ||
                has($0.notes) ||
                $0.tags.contains(where: has) ||
                ($0.codeContent.map(has) ?? false)
            }
        }

        switch sortOrder {
        case .mostRecent:
            return filtered.sorted { $0.dateAdded > $1.dateAdded }
        case .oldestFirst:
            return filtered.sorted { $0.dateAdded < $1.dateAdded }
        case .nameAZ:
            return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .nameZA:
            return filtered.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending }
        }
    }

    /// Distributes items across columns for masonry layout (shortest column first).
    /// Memoized: only recomputed when the items or the column count change.
    private func distributeToColumns(_ items: [AssetItem], availableWidth: CGFloat) -> [[AssetItem]] {
        // The column grid stays at 2–6 (the virtual grid can go denser).
        let baseCount = min(6, max(1, Int(columnCount)))
        // Target about 160pt minimum width per column to prevent squishing
        let maxColumnsForWidth = max(1, Int(availableWidth / 160))
        return derived.masonry(items, columns: min(baseCount, maxColumnsForWidth))
    }

    var body: some View {
        // Compute the filtered + sorted list once per render and reuse it for the
        // empty check, the grid layout and the detail view. Previously each of
        // those re-ran the whole filter+sort, and the grid did it again on every
        // layout pass (e.g. while resizing the window) — the main source of lag.
        let visibleAssets = filteredAssets
        return ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // Top toolbar
                topBar

                // Content
                ZStack {
                    if selectedTab == .library {
                        Group {
                            if visibleAssets.isEmpty {
                                emptyStateView
                            } else {
                                VStack(spacing: 0) {
                                    filterBadgeBar
                                    masonryGrid(visibleAssets)
                                }
                            }
                        }
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    } else if selectedTab == .collections {
                        Group {
                            if let name = openCollection {
                                collectionDetailView(name)
                            } else {
                                collectionsGrid
                            }
                        }
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    } else {
                        boardsGrid
                            .transition(.opacity.combined(with: .offset(y: 10)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if selectedAsset != nil {
                AssetDetailView(
                    selectedAsset: $selectedAsset,
                    assets: openCollection != nil ? openCollectionAssets : visibleAssets
                )
                // Smooth zoom-in/out instead of a flat fade.
                .transition(.scale(scale: 0.93).combined(with: .opacity))
            }

            // Custom right-click context menu (dark panel + dimmed backdrop)
            if let target = contextTarget {
                contextMenuOverlay(target)
            }

            // Right-click menu of a collection / board card.
            if let target = cardMenu {
                cardMenuOverlay(target)
                    .zIndex(12)
            }

            // Custom "+" add menu (same style as the right-click menu).
            if showAddMenu {
                addMenuOverlay
                    .zIndex(12)
            }

            // Custom "Library ▾" switcher menu (same styled panel).
            if showLibraryMenu {
                libraryMenuOverlay
                    .zIndex(13)
            }

            // Settings — centered modal window.
            if showSettings {
                settingsOverlay
                    .zIndex(13)
            }

            // A board opened from the Boards tab.
            if let board = openBoard {
                BoardView(board: board) {
                    withAnimation(MagpieTheme.overlayMotion) {
                        openBoard = nil
                    }
                }
                .transition(.scale(scale: 0.96).combined(with: .opacity))
                .zIndex(11)
            }
        }
        .coordinateSpace(name: "gallerySpace")
        .onChange(of: selectedTab) { _, _ in
            // Leaving (or re-entering) the Collections tab returns to the folder list.
            openCollection = nil
        }
        .focusEffectDisabled()
        .overlay(
            // Drop target overlay
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(MagpieTheme.accent.opacity(0.85), lineWidth: 2)
                .padding(14)
                .opacity(isDropTargeted ? 1 : 0)
                .scaleEffect(isDropTargeted ? 1.01 : 1.0)
                .animation(MagpieTheme.uiMotion, value: isDropTargeted)
        )
        .onDrop(of: [.image, .movie, .fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
            return true
        }
        // ⌘V — smart-paste whatever is on the clipboard straight into the library.
        // Fires only when a text field isn't the paste target, so search/inputs
        // keep their own paste behaviour.
        .onPasteCommand(of: [UTType.fileURL, UTType.image, UTType.url, UTType.plainText]) { _ in
            AssetIngest.ingestPasteboard(.general, into: modelContext)
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: AppFeatures.textAssets ? [.image, .movie, .text, .sourceCode, .json] : [.image, .movie],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result: result)
        }
        .sheet(isPresented: $showWebLinkSheet) {
            AddWebLinkSheet()
        }
        .sheet(isPresented: $showCodeSnippetSheet) {
            AddCodeSnippetSheet()
        }
        .sheet(isPresented: $showMCPServerSheet) {
            AddMCPServerSheet()
        }
        .sheet(isPresented: $showSkillSheet) {
            AddSkillSheet()
        }
        .sheet(isPresented: $showNewBoardSheet) {
            NewBoardSheet(projectName: "") { newBoard in
                withAnimation(MagpieTheme.overlayMotion) { openBoard = newBoard }
            }
        }
        .sheet(isPresented: $showNewCollectionSheet) {
            NewCollectionSheet(existingNames: collectionNames) { _ in }
        }
        .sheet(item: $designLanguageTarget) { target in
            if let collection = activeCollections.first(where: { $0.name == target.name }) {
                DesignLanguageSheet(collection: collection, assets: assets(inCollection: target.name))
            }
        }
        .sheet(item: $pendingExport) { pending in
            ExportGoalSheet(target: pending.target, collectionName: pending.name, assets: pending.assets) { goal, gitInit in
                ContextPackExporter.export(
                    projectName: pending.name,
                    assets: pending.assets,
                    target: pending.target,
                    goal: goal,
                    designLanguage: activeCollections.first { $0.name == pending.name }?.designLanguage ?? "",
                    gitInit: gitInit
                )
            }
        }
        .onAppear {
            // A TextField becomes first responder when the window opens; give the
            // keyboard back to the library so ⌘V / ⌘⌫ work right away.
            DispatchQueue.main.async {
                isSearchFocused = false
                (NSApp.keyWindow ?? NSApp.mainWindow)?.makeFirstResponder(nil)
            }
            #if DEBUG || SCROLLBENCH
            // Scripted list changes for the grid's insert/delete motion:
            // `--args -debugListChange YES` trashes a card, restores it, repeats.
            if UserDefaults.standard.bool(forKey: "debugListChange") {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    for index in [1, 4] {
                        guard visibleAssets.indices.contains(index) else { break }
                        let asset = visibleAssets[index]
                        asset.isTrash = true
                        try? await Task.sleep(for: .seconds(1.5))
                        asset.isTrash = false
                        try? await Task.sleep(for: .seconds(1.5))
                    }
                }
            }
            #endif
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "debugDust") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    DustEffect.shared.debugDissolve(rect: CGRect(x: 28, y: 120, width: 320, height: 360))
                }
            }
            // Screenshot hook: `open Magpie.app --args -debugOpenMenu asset|collection|add|library|detail`
            switch UserDefaults.standard.string(forKey: "debugOpenMenu") {
            case "asset":
                if let first = visibleAssets.first {
                    contextTarget = ContextTarget(asset: first, point: CGPoint(x: 420, y: 380))
                }
            case "collection":
                selectedTab = .collections
                if let name = collectionNames.first {
                    cardMenu = .collection(name: name, point: CGPoint(x: 330, y: 230))
                }
            case "add": showAddMenu = true
            case "library": showLibraryMenu = true
            case "collections": selectedTab = .collections
            case "boards": selectedTab = .spaces
            case "board": openBoard = allBoards.first
            case "settings": showSettings = true
            case "about": settingsTab = .about; showSettings = true
            case "columns":
                // Relayout test: 4 → 2 → 5 columns, one step every 1.5 s.
                for (i, n) in [2, 5, 3].enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2 + Double(i) * 1.5) { setColumns(n) }
                }
            case "view": DispatchQueue.main.asyncAfter(deadline: .now() + 1) { showViewPanel = true }
            case "detail": selectedAsset = visibleAssets.first { $0.assetType == .image } ?? visibleAssets.first
            default: break
            }
            #endif
            // Make sure a library exists and is active before any seeding below,
            // so new collection objects get stamped with the right library.
            LibraryManager.ensureActive(context: modelContext)
            let pendingLinks = assets.filter { $0.assetType == .webLink && $0.relativeFilePath.isEmpty }
            for asset in pendingLinks {
                WebsiteScreenshotManager.shared.generateScreenshot(for: asset, in: modelContext)
            }
            // Backfill palette data so color filtering works for older imports
            ColorIndexer.shared.backfill(assets: assets.filter { !$0.isTrash })
            // Projects were merged into Collections — fold any old project tag
            // into a collection of the same name (one-time, idempotent).
            mergeProjectsIntoCollections()
            // Backfill multi-collection membership for assets saved before it existed.
            migrateToMultiCollections()
            // Turn any collection names still living only on assets into real
            // AssetCollection objects, so they can be managed like the rest.
            seedCollectionsFromAssets()
        }
        .onChange(of: activeLibraryIDString) { _, _ in
            resetLibraryViewState()
        }
        // Leaving a category closes the viewer (the asset may not be in the new list).
        .onChange(of: selectedCategory) { _, _ in
            selectedAsset = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .magpieOpenSettings)) { note in
            openSettings(on: note.object as? SettingsTab ?? .general)
        }
        .alert(renameTitle, isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("Name", text: $renameText)
            Button("Rename") { commitRename() }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
        .confirmationDialog(
            "Are you sure you want to permanently delete \"\(assetToDelete?.title ?? "")\"?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let asset = assetToDelete {
                    deleteAssetPermanently(asset)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This action cannot be undone and the file will be deleted from your disk.")
        }
        .background(
            Group {
                Button("") {
                    expandSearch()
                }
                .keyboardShortcut("f", modifiers: .command)
                
                Button("") {
                    withAnimation(MagpieTheme.uiMotion) {
                        selectedTab = .library
                    }
                }
                .keyboardShortcut("1", modifiers: .command)
                
                Button("") {
                    withAnimation(MagpieTheme.uiMotion) {
                        selectedTab = .collections
                    }
                }
                .keyboardShortcut("2", modifiers: .command)
                
                Button("") {
                    withAnimation(MagpieTheme.uiMotion) {
                        selectedTab = .spaces
                    }
                }
                .keyboardShortcut("3", modifiers: .command)
                
                Button("") {
                    if let asset = selectedAsset {
                        // Removed from the open viewer, not the grid: no dust.
                        DustEffect.shared.discard()
                        if isTrashView {
                            assetToDelete = asset
                            showDeleteConfirmation = true
                        } else {
                            moveAssetToTrash(asset)
                        }
                    }
                }
                .keyboardShortcut(.delete, modifiers: .command)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
        )
    }

    // MARK: - Top Bar

    private var topBar: some View {
        VStack(spacing: 0) {
            // Row 1 sits under the traffic lights (as in Manather): library
            // switcher + search on the left, tab capsule centred, app actions
            // on the right. When the window gets narrow the tabs move right
            // of the left group, then drop their labels — they never overlap.
            // Tabs always centred; the search field is dropped when it can't
            // sit beside them, and the tabs lose their labels only as a last
            // resort. Decided in one layout pass (no measured @State).
            ViewThatFits(in: .horizontal) {
                CenteredToolbarRow {
                    HStack(spacing: 12) {
                        brandMark
                        searchControl
                    }
                    topSegmentedControl(compact: false)
                    appActions
                }
                CenteredToolbarRow {
                    brandMark
                    topSegmentedControl(compact: false)
                    appActions
                }
                CenteredToolbarRow {
                    brandMark
                    topSegmentedControl(compact: true)
                    appActions
                }
            }
            .frame(height: 38)
            .padding(.horizontal, 20)
            .padding(.top, WindowChrome.shared.isFullScreen ? 18 : MagpieTheme.titleBarInset + 4)
            .padding(.bottom, 14)
        }
    }

    // MARK: - Search (Manather's field, always open)

    private var searchControl: some View {
        GallerySearchField(query: $debouncedSearch, isFocused: $isSearchFocused)
    }

    private func expandSearch() {
        isSearchFocused = true
    }

    // MARK: - Library switcher

    /// The "My Library 48 ⇅" capsule. Opens a custom styled menu (see
    /// libraryMenuOverlay) instead of a native Menu, so it matches the app's
    /// other menus and shows no focus ring.
    private var brandMark: some View {
        libraryMenu
    }

    private var libraryMenu: some View {
        Button {
            withAnimation(MagpieTheme.menuMotion) { showLibraryMenu.toggle() }
        } label: {
            HStack(spacing: 5) {
                Text(currentLibraryName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.primary)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.3))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    /// Dimmed backdrop + the styled library menu, anchored under the brand mark.
    private var libraryMenuOverlay: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { closeLibraryMenu() }

            LibraryMenuView(
                isDarkMode: isDarkMode,
                libraries: libraries,
                activeID: activeLibraryID,
                onSelect: { switchLibrary(to: $0) },
                onNewLibrary: { createLibrary() },
                onImport: { importLibrary() },
                onDismiss: { closeLibraryMenu() }
            )
            // Hang just below the "My Library" capsule.
            .padding(.leading, 20)
            .padding(.top, MagpieTheme.titleBarInset + 4 + 38 + 2)
            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .topLeading)))
        }
        .onExitCommand { closeLibraryMenu() }
    }

    private func closeLibraryMenu() {
        withAnimation(MagpieTheme.menuMotion) { showLibraryMenu = false }
    }

    private func switchLibrary(to library: Library) {
        guard library.id != activeLibraryID else { return }
        LibraryManager.setActive(library.id)
        // View-state reset is handled centrally by onChange(activeLibraryIDString)
        // so it runs no matter where the switch came from (this menu or Settings).
    }

    /// Drop any view state tied to the library we're leaving. Fires for every
    /// switch path — the "Library ▾" menu and the Libraries settings tab.
    private func resetLibraryViewState() {
        activeCollectionFilter = nil
        activeColorFilter = nil
        openCollection = nil
        selectedAsset = nil
        selectedTab = .library
    }

    /// Create a brand-new empty library and switch to it (from the "Library ▾" menu).
    private func createLibrary() {
        let lib = Library(name: LibraryManager.uniqueName("New Library", context: modelContext))
        modelContext.insert(lib)
        switchLibrary(to: lib)
    }

    /// Pick a `.zip` exported from Magpie and rebuild it as a new library, then
    /// switch to it. Uses a modal panel so the work stays on the main actor.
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
            switchLibrary(to: library)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Import failed"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    private func topSegmentedControl(compact: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(MainTab.allCases) { tab in
                let isSelected = selectedTab == tab

                let textColor: Color = {
                    if isSelected {
                        return isDarkMode ? Color(white: 0.07) : Color.white
                    } else {
                        return isDarkMode ? Color.white.opacity(0.8) : Color(white: 0.07).opacity(0.85)
                    }
                }()

                Button {
                    withAnimation(MagpieTheme.uiMotion) {
                        selectedTab = tab
                    }
                } label: {
                    tabLabel(for: tab, compact: compact)
                        .foregroundStyle(textColor)
                        .padding(.horizontal, compact ? 13 : 15)
                        .frame(height: 30)
                        .background(
                            // The active capsule is a single shared shape that
                            // slides between tabs instead of popping in place.
                            ZStack {
                                if isSelected {
                                    Capsule()
                                        .fill(isDarkMode ? Color.white.opacity(0.94) : Color(white: 0.07))
                                        .elevation(.low)
                                        .matchedGeometryEffect(id: "activeTabCapsule", in: animationNamespace)
                                }
                            }
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        // No track behind the tabs: only the active capsule shows, like the
        // flat toolbar icons beside it.
        .padding(3)
    }

    @ViewBuilder
    private func tabLabel(for tab: MainTab, compact: Bool) -> some View {
        HStack(spacing: 7) {
            switch tab {
            case .library:
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 11, weight: .semibold))
            case .collections:
                Image(systemName: "folder.fill")
                    .font(.system(size: 11, weight: .semibold))
            case .spaces:
                Image(systemName: "rectangle.3.group.fill")
                    .font(.system(size: 11, weight: .semibold))
            }
            if !compact {
                Text(tab.rawValue)
                    .font(.system(size: 13, weight: .semibold))
            }
        }
        .help(tab.rawValue)
    }

    /// Right-hand group: Aqua "+ Add" │ View │ theme · settings. Plain icons
    /// with hairline dividers and no capsule behind them — the same style as
    /// the asset viewer's toolbar, so both screens read alike.
    private var appActions: some View {
        HStack(spacing: 4) {
            if !isTrashView {
                addButton
                pillDivider
            }
            if selectedTab == .library {
                viewControls
                pillDivider
            }
            toolbarIconButton(icon: isDarkMode ? "sun.max" : "moon", tooltip: "Toggle Dark Mode") {
                ThemeStore.shared.toggle()
            }
            toolbarIconButton(icon: "gearshape", tooltip: "Settings") {
                openSettings(on: .general)
            }
        }
        .frame(height: 32)
    }

    /// Dimmed backdrop + the centered settings window. Clicking the backdrop or
    /// pressing Esc closes it; clicks on the card itself are absorbed by it.
    private var settingsOverlay: some View {
        ZStack {
            Color(red: 8/255, green: 8/255, blue: 10/255).opacity(0.55)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { closeSettings() }

            SettingsView(
                initialTab: settingsTab,
                onLoadDemo: { loadDemoAssets() },
                onImportClaude: { ClaudeImporter.importAll(into: modelContext).summary },
                onDismiss: { closeSettings() }
            )
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    private func closeSettings() {
        withAnimation(MagpieTheme.overlayMotion) { showSettings = false }
    }

    /// Opens the settings window on `tab` (toolbar gear, app menu, ⌘,).
    private func openSettings(on tab: SettingsTab) {
        showViewPanel = false
        if showSettings {
            // Already open: rebuild it on the requested tab.
            settingsTab = tab
            showSettings = false
            DispatchQueue.main.async {
                withAnimation(MagpieTheme.overlayMotion) { showSettings = true }
            }
            return
        }
        settingsTab = tab
        withAnimation(MagpieTheme.overlayMotion) { showSettings = true }
    }

    /// Plain toolbar icon — matches the asset viewer's `actionButton`.
    private func toolbarIconButton(icon: String, tooltip: String, action: @escaping () -> Void) -> some View {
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

    private func loadDemoAssets() {
        let snippet = AssetItem(
            title: "Standard QuickSort",
            relativeFilePath: "",
            prompt: "QuickSort algorithm implemented in Swift 6.2",
            notes: "Useful reference for sorting arrays in Swift",
            typeRaw: "codeSnippet",
            codeLanguage: "Swift",
            codeContent: "func quickSort<T: Comparable>(_ array: [T]) -> [T] {\n    guard array.count > 1 else { return array }\n    let pivot = array[array.count / 2]\n    let less = array.filter { $0 < pivot }\n    let equal = array.filter { $0 == pivot }\n    let greater = array.filter { $0 > pivot }\n    return quickSort(less) + equal + quickSort(greater)\n}",
            collectionName: "Typography",
            spaceName: "Mobile App"
        )
        
        let link1 = AssetItem(
            title: "Apple Developer Documentation",
            relativeFilePath: "",
            sourceURL: "https://developer.apple.com",
            prompt: "Apple portal for developers",
            notes: "WWDC documentation, API references, and Human Interface Guidelines",
            typeRaw: "webLink",
            collectionName: "Branding",
            spaceName: "Design System"
        )
        
        let link2 = AssetItem(
            title: "SwiftUI tutorials",
            relativeFilePath: "",
            sourceURL: "https://developer.apple.com/xcode/swiftui/",
            prompt: "Learn SwiftUI",
            notes: "Official Apple tutorials and layout patterns",
            typeRaw: "webLink",
            collectionName: "Branding",
            spaceName: "Design System"
        )
        
        if AppFeatures.textAssets { modelContext.insert(snippet) }
        modelContext.insert(link1)
        modelContext.insert(link2)
        
        try? modelContext.save()
    }

    // MARK: - Add Button

    /// The Aqua gel "+ Add" pill in the right toolbar capsule; opens the add menu.
    private var addButton: some View {
        Button {
            withAnimation(MagpieTheme.menuMotion) { showAddMenu.toggle() }
        } label: {
            // Same size as the board's "Export PNG" button.
            HStack(spacing: 7) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    // Spin into an "×" while the menu is open.
                    .rotationEffect(.degrees(showAddMenu ? 45 : 0))
                Text("Add")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(MagpieTheme.accentGlassInk)
            .aquaInk()
            .padding(.leading, 13)
            .padding(.trailing, 16)
            .frame(height: 36)
            .background(AccentGlassCapsule())
            .contentShape(Capsule())
            .animation(MagpieTheme.menuMotion, value: showAddMenu)
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .help("Add")
    }

    /// Dimmed backdrop + custom add menu dropping down from the toolbar "+".
    private var addMenuOverlay: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { closeAddMenu() }

            AddMenuView(
                isDarkMode: isDarkMode,
                onDismiss: { closeAddMenu() },
                onImport: { isImporting = true },
                onWebLink: { showWebLinkSheet = true },
                onCodeSnippet: { showCodeSnippetSheet = true },
                onSkill: { showSkillSheet = true },
                onMCPServer: { showMCPServerSheet = true }
            )
            // Hang under the toolbar capsule, right-aligned with it.
            .padding(.trailing, 20)
            .padding(.top, MagpieTheme.titleBarInset + 4 + 38 + 2)
            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .topTrailing)))
        }
        .onExitCommand { closeAddMenu() }
    }

    private func closeAddMenu() {
        withAnimation(MagpieTheme.menuMotion) { showAddMenu = false }
    }

    /// Category counters come from the memoized groups instead of three extra
    /// passes over every asset on each render.
    private func count(for category: SidebarCategory, in groups: GalleryDerivedCache.Groups) -> Int {
        switch category {
        case .all: return groups.live.count
        case .unsorted: return groups.unassigned.count
        case .trash: return groups.trashCount
        }
    }

    private var filterBadgeBar: some View {
        Group {
            if activeCollectionFilter != nil || activeColorFilter != nil {
                HStack(spacing: 8) {
                    Text("Filters:")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(isDarkMode ? Color.white.opacity(0.5) : Color.black.opacity(0.4))

                    if let col = activeCollectionFilter {
                        filterBadge(text: "Collection: \(col)") {
                            activeCollectionFilter = nil
                        }
                    }

                    if let colorF = activeColorFilter {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(colorF.swatch)
                                .frame(width: 9, height: 9)
                            Text(colorF.label)
                                .font(.system(size: 11, weight: .medium))
                            Button {
                                withAnimation(MagpieTheme.uiMotion) {
                                    activeColorFilter = nil
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(isDarkMode ? Color.white : Color.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(isDarkMode ? Color.white.opacity(0.12) : Color.black.opacity(0.05))
                        )
                    }

                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(Color.clear)
            }
        }
    }

    private func filterBadge(text: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 11, weight: .medium))
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(isDarkMode ? Color.white : Color.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(isDarkMode ? Color.white.opacity(0.12) : Color.black.opacity(0.05))
        )
    }

    private var collectionsGrid: some View {
        // An asset can belong to several collections, so each named bucket is built
        // from membership rather than a single grouping key. Loose (uncollected)
        // saves go into "Unassigned".
        let groups = self.groups
        let query = debouncedSearch.trimmingCharacters(in: .whitespaces)
        let allNames = collectionNames // real collections (incl. empty) + legacy names
        let names = query.isEmpty ? allNames : allNames.filter { $0.localizedCaseInsensitiveContains(query) }
        let unassigned = groups.unassigned
        let showUnassigned = !unassigned.isEmpty && (query.isEmpty || "Unassigned".localizedCaseInsensitiveContains(query))
        let saves = assets.reduce(0) { $1.isTrash ? $0 : $0 + 1 }
        let columns = [GridItem(.adaptive(minimum: 230), spacing: 20)]

        return VStack(spacing: 0) {
            PageHeader(
                title: "Collections",
                subtitle: "\(allNames.count) \(allNames.count == 1 ? "collection" : "collections") · \(saves) \(saves == 1 ? "save" : "saves")",
                actionTitle: "New collection",
                isDarkMode: isDarkMode
            ) { showNewCollectionSheet = true }
            .padding(.horizontal, 32)
            .padding(.top, 10)

            ScrollView {
                LazyVGrid(columns: columns, spacing: 20) {
                    // Every real collection, including empty ones.
                    ForEach(names, id: \.self) { name in
                        let items = groups.items(in: name)
                        Button {
                            withAnimation(MagpieTheme.uiMotion) { openCollection = name }
                        } label: {
                            CollectionFolderCard(title: name, count: items.count, items: items,
                                                 isDarkMode: isDarkMode,
                                                 isMenuTarget: isMenuTarget(collection: name))
                                .hoverLift()
                        }
                        .buttonStyle(.plain)
                        .onRightClick(in: .named("gallerySpace")) { point in
                            withAnimation(MagpieTheme.menuMotion) {
                                cardMenu = .collection(name: name, point: point)
                            }
                        }
                    }

                    // Loose saves that aren't in any collection (read-only).
                    if showUnassigned {
                        Button {
                            withAnimation(MagpieTheme.uiMotion) { openCollection = "Unassigned" }
                        } label: {
                            CollectionFolderCard(title: "Unassigned", count: unassigned.count, items: unassigned,
                                                 isDarkMode: isDarkMode, isUnassigned: true)
                                .hoverLift()
                        }
                        .buttonStyle(.plain)
                    }

                    // Create a new (possibly empty) collection — always last.
                    Button {
                        showNewCollectionSheet = true
                    } label: {
                        NewItemCard(title: "New collection", height: CollectionFolderCard.height,
                                    radius: 18, isDarkMode: isDarkMode)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 32)
                .padding(.top, 28)
                .padding(.bottom, 32)
            }
            .scrollTopFade()
        }
    }

    private func isMenuTarget(collection name: String) -> Bool {
        if case .collection(let target, _) = cardMenu { return target == name }
        return false
    }

    private func isMenuTarget(board: Board) -> Bool {
        if case .board(let target, _) = cardMenu { return target.id == board.id }
        return false
    }

    // MARK: - Collection detail (browse inside one collection)

    @ViewBuilder
    private func collectionDetailView(_ name: String) -> some View {
        let items = openCollectionAssets
        let isUnassigned = name == "Unassigned"

        VStack(spacing: 0) {
            // Back button
            HStack {
                Button {
                    withAnimation(MagpieTheme.uiMotion) { openCollection = nil }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .bold))
                        Text("Collections")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(MagpieTheme.mutedInk)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.microAnimated)

                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 6)

            // Title row + actions
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: isUnassigned ? "tray" : "folder.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MagpieTheme.accent)
                Text(name)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(MagpieTheme.ink)
                Text("\(items.count) \(items.count == 1 ? "save" : "saves")")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MagpieTheme.mutedInk)

                Spacer()

                if !isUnassigned {
                    Menu {
                        Menu {
                            ForEach(ExportTarget.allCases) { target in
                                Button(target.menuLabel) {
                                    pendingExport = PendingExport(name: name, assets: items, target: target)
                                }
                            }
                        } label: {
                            Label("Export for…", systemImage: "shippingbox.and.arrow.backward")
                        }
                        Button {
                            designLanguageTarget = DesignLanguageTarget(name: name)
                        } label: {
                            Label("Design Language…", systemImage: "swatchpalette")
                        }
                        Divider()
                        Button(role: .destructive) {
                            deleteCollection(name)
                            withAnimation(MagpieTheme.uiMotion) { openCollection = nil }
                        } label: {
                            Label("Delete Collection", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(MagpieTheme.mutedInk)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 4)

            if items.isEmpty {
                collectionEmptyState
            } else {
                masonryGrid(items, showsCollectionRow: false)
            }
        }
    }

    private var collectionEmptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "tray")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(MagpieTheme.mutedInk.opacity(0.42))
            Text("This collection is empty")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(MagpieTheme.ink.opacity(0.72))
            Text("Right-click any save in your library → Add to Collection")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MagpieTheme.mutedInk.opacity(0.70))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Boards tab

    private var boardsGrid: some View {
        let query = debouncedSearch.trimmingCharacters(in: .whitespaces)
        let boards = query.isEmpty ? allBoards : allBoards.filter { $0.title.localizedCaseInsensitiveContains(query) }
        // Paths for the image items the mini canvases draw.
        var imagePaths: [UUID: String] = [:]
        for asset in assets where !asset.relativeFilePath.isEmpty {
            imagePaths[asset.id] = asset.relativeFilePath
        }

        return VStack(spacing: 0) {
            PageHeader(
                title: "Boards",
                subtitle: "Moodboards for your next build",
                actionTitle: "New board",
                isDarkMode: isDarkMode
            ) { showNewBoardSheet = true }
            .padding(.horizontal, 32)
            .padding(.top, 10)

            GeometryReader { geo in
                // Three columns like the design; two when the window is narrow.
                let count = geo.size.width < 900 ? 2 : 3
                let columns = Array(repeating: GridItem(.flexible(), spacing: 24), count: count)
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 24) {
                        ForEach(boards) { board in
                            Button {
                                withAnimation(MagpieTheme.overlayMotion) { openBoard = board }
                            } label: {
                                BoardCard(board: board, imagePaths: imagePaths, isDarkMode: isDarkMode,
                                          isMenuTarget: isMenuTarget(board: board)) { point in
                                    withAnimation(MagpieTheme.menuMotion) {
                                        cardMenu = .board(board, point: point)
                                    }
                                }
                                .hoverLift(scale: 1.01)
                            }
                            .buttonStyle(.plain)
                            .onRightClick(in: .named("gallerySpace")) { point in
                                withAnimation(MagpieTheme.menuMotion) {
                                    cardMenu = .board(board, point: point)
                                }
                            }
                        }

                        Button {
                            showNewBoardSheet = true
                        } label: {
                            NewItemCard(title: "New board", height: BoardCard.height,
                                        radius: 20, isDarkMode: isDarkMode)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, 28)
                    .padding(.bottom, 32)
                }
                .scrollTopFade()
            }
        }
    }

    /// Projects were merged into Collections: move any old project tag into a
    /// collection of the same name, then clear the project field. Idempotent.
    private func mergeProjectsIntoCollections() {
        for asset in assets where asset.spaceName != nil {
            if let space = asset.spaceName, !space.isEmpty {
                asset.addToCollection(space)
            }
            asset.spaceName = nil
        }
    }

    /// One-time backfill: assets persisted before many-to-many only carry the
    /// single `collectionName`. Lift it into `collectionNames`. Idempotent.
    private func migrateToMultiCollections() {
        for asset in assets where asset.collectionNames.isEmpty {
            if let name = asset.collectionName, !name.isEmpty {
                asset.collectionNames = [name]
            }
        }
    }

    /// Promote any collection name that only lives on an asset into a real
    /// AssetCollection object, so older libraries gain manageable collections.
    /// Idempotent — safe to run on every launch.
    private func seedCollectionsFromAssets() {
        let existing = Set(activeCollections.map(\.name))
        let fromAssets = Set(assets.filter { !$0.isDeleted }.flatMap { $0.collectionNames })
        for name in fromAssets where !existing.contains(name) {
            modelContext.insert(AssetCollection(name: name))
        }
    }

    /// Create a collection object for `name` if one doesn't already exist
    /// (case-insensitive). Used by the right-click "New collection…" flow.
    private func createCollectionEntity(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let exists = activeCollections.contains {
            $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if !exists {
            modelContext.insert(AssetCollection(name: trimmed))
        }
    }

    /// Delete a collection. Assets in it aren't deleted — they just fall back to
    /// "Unassigned" (so nothing is lost).
    private func deleteCollection(_ name: String) {
        for asset in assets where asset.inCollection(name) {
            asset.removeFromCollection(name)
        }
        for collection in activeCollections where collection.name == name {
            modelContext.delete(collection)
        }
        if activeCollectionFilter == name {
            activeCollectionFilter = nil
        }
    }

    private func duplicateBoard(_ board: Board) {
        let copy = Board(
            title: board.title + " copy",
            details: board.details,
            projectName: board.projectName,
            cameraX: board.cameraX,
            cameraY: board.cameraY,
            zoom: board.zoom
        )
        modelContext.insert(copy)
        for item in board.items {
            let newItem = BoardItem(
                kind: item.kind,
                x: item.x,
                y: item.y,
                width: item.width,
                height: item.height,
                zIndex: item.zIndex,
                assetID: item.assetID,
                text: item.text,
                fillColorHex: item.fillColorHex,
                shapeKind: item.shapeKindRaw == nil ? nil : item.shapeKind,
                frameTitle: item.frameTitle
            )
            newItem.board = copy
            modelContext.insert(newItem)
        }
    }

    // MARK: - View controls (toolbar icons)

    /// Same hairline as the asset viewer's toolbar divider.
    private var pillDivider: some View {
        RoundedRectangle(cornerRadius: 0.5)
            .fill(MagpieTheme.fg(0.12))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 8)
    }

    /// Number of view settings that differ from the default (shown as a badge).
    private var activeViewSettings: Int {
        (selectedCategory != .all ? 1 : 0)
            + (activeColorFilter != nil ? 1 : 0)
            + (sortOrder != .mostRecent ? 1 : 0)
    }

    /// One "View" button: category · color · columns · sort live together in
    /// a single panel instead of four toolbar icons.
    private var viewControls: some View {
        let count = activeViewSettings
        return Button {
            showViewPanel.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 14))
                .foregroundStyle(MagpieTheme.gray(showViewPanel ? 0.9 : 0.73))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(Color.primary.opacity(showViewPanel ? 0.08 : 0))
                )
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 13, minHeight: 13)
                            .background(Circle().fill(MagpieTheme.accent))
                            .offset(x: 2, y: -1)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(MagpieTheme.microMotion, value: count)
                .contentShape(Circle())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
        .help("View options")
        .popover(isPresented: $showViewPanel, arrowEdge: .bottom) {
            viewPanel
                .magpieColorScheme()
        }
    }

    private var viewPanel: some View {
        let groups = self.groups // fingerprint once, not once per segment
        return VStack(alignment: .leading, spacing: 16) {
            viewPanelSection("Show") {
                ViewPanelSegments(
                    options: SidebarCategory.allCases,
                    selection: selectedCategory,
                    label: { "\($0.rawValue)  \(count(for: $0, in: groups))" }
                ) { category in
                    withAnimation(MagpieTheme.uiMotion) { selectedCategory = category }
                }
            }

            viewPanelSection("Color", trailing: activeColorFilter == nil ? nil : AnyView(
                Button("Clear") {
                    withAnimation(MagpieTheme.uiMotion) { activeColorFilter = nil }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(MagpieTheme.accent)
            )) {
                HStack(spacing: 0) {
                    ForEach(BaseColor.allCases) { base in
                        ColorFilterSwatch(base: base, isActive: activeColorFilter == base) {
                            withAnimation(MagpieTheme.uiMotion) {
                                activeColorFilter = (activeColorFilter == base) ? nil : base
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            viewPanelSection("Sort") {
                ViewPanelSegments(
                    options: SortOrder.allCases,
                    selection: sortOrder,
                    label: { $0.shortLabel }
                ) { order in
                    withAnimation(MagpieTheme.uiMotion) { sortOrder = order }
                }
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    viewPanelCaption("Columns")
                    Text("Or pinch on the trackpad")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                columnStepper
                    .padding(.horizontal, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func viewPanelCaption(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }

    private func viewPanelSection<Content: View>(
        _ title: String,
        trailing: AnyView? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                viewPanelCaption(title)
                Spacer()
                if let trailing { trailing }
            }
            .frame(height: 14)
            content()
        }
    }

    private var columnStepper: some View {
        let ink = isDarkMode ? Color.white.opacity(0.7) : Color(red: 85/255, green: 85/255, blue: 90/255)
        let columns = Int(columnCount)
        return HStack(spacing: 2) {
            stepperButton("minus", enabled: columns > columnLimits.lowerBound, help: "Fewer columns") { setColumns(columns - 1) }
            HStack(spacing: 5) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 11, weight: .medium))
                Text("\(columns)")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(ink)
            .frame(minWidth: 40)
            stepperButton("plus", enabled: columns < columnLimits.upperBound, help: "More columns") { setColumns(columns + 1) }
        }
        .foregroundStyle(ink)
    }

    /// Column counts the user can pick. The virtual grid shrinks cards further
    /// (its gaps tighten with density); the column grid stops at 6.
    private var columnLimits: ClosedRange<Int> { virtualGrid ? 2...12 : 2...6 }

    private func setColumns(_ value: Int) {
        let limits = columnLimits
        withAnimation(virtualGrid ? VirtualMasonryMotion.settle : MagpieTheme.uiMotion) {
            columnCount = Double(min(limits.upperBound, max(limits.lowerBound, value)))
        }
    }

    private func stepperButton(_ symbol: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
                .opacity(enabled ? 1 : 0.3)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    /// Trackpad pinch on the grid changes the column count: spreading the
    /// fingers makes cards bigger (fewer columns), pinching makes them smaller.
    /// One column per ~30 % of pinch, with a light haptic tick on each step.
    private var pinchToResize: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = pinchStartColumns ?? columnCount
                if pinchStartColumns == nil { pinchStartColumns = start }
                let steps = (log(max(value.magnification, 0.01)) / log(1.3)).rounded()
                let target = min(6, max(2, start - steps))
                guard target != columnCount else { return }
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                withAnimation(MagpieTheme.uiMotion) { columnCount = target }
            }
            .onEnded { _ in pinchStartColumns = nil }
    }

    // MARK: - Masonry Grid

    /// Pixel size for the thumbnail's longest edge so the card's WIDTH renders
    /// crisply. `kCGImageSourceThumbnailMaxPixelSize` caps the LONGEST side, but
    /// the masonry column constrains width — so a tall image needs a larger cap
    /// (its height) to avoid being upscaled and looking soft. Landscape images
    /// keep a small cap, so memory stays proportional to the pixels we actually
    /// show. The result is quantized into a few buckets so the thumbnail cache
    /// stays reusable instead of regenerating on every tiny resize.
    private func thumbnailMaxSize(colWidth: CGFloat, aspectRatio: CGFloat) -> CGFloat {
        let widthPx = colWidth * displayScale
        // Longest side in pixels: width for landscape, height (= widthPx / ar) for portrait.
        let longestPx = widthPx * max(1, 1 / max(aspectRatio, 0.01))
        // Rounded up to ImageCache's buckets (capped at 1600 px) so the cache
        // stays reusable and a single tall image can't cost tens of MB.
        return CGFloat(ImageCache.bucket(for: longestPx))
    }

    /// Library / collection grid. The hidden `virtualGrid` default switches to
    /// the experimental one-canvas grid (VIRTUAL_MASONRY_SPEC.md) while the two
    /// are measured side by side.
    @ViewBuilder
    private func masonryGrid(_ items: [AssetItem], showsCollectionRow: Bool = true) -> some View {
        if virtualGrid {
            virtualMasonryGrid(items, showsCollectionRow: showsCollectionRow)
        } else {
            columnMasonryGrid(items, showsCollectionRow: showsCollectionRow)
        }
    }

    private func virtualMasonryGrid(_ items: [AssetItem], showsCollectionRow: Bool) -> some View {
        // `width` is the measured content width (without the 28 pt margins).
        VirtualMasonryGrid(makeLayout: { width in
            let columns = min(max(1, Int(columnCount)), VirtualMasonryLayout.maxColumns(width: width))
            return derived.virtualLayout(
                items, columns: columns, width: width,
                spacing: VirtualMasonryLayout.spacing(forColumns: columns)
            )
        }, columnRange: columnLimits, onPinchColumns: { columnCount = Double($0) },
           pinchEnabled: selectedAsset == nil && !showSettings && contextTarget == nil
               && cardMenu == nil && !showViewPanel && !showAddMenu) {
            if AppFeatures.libraryCollectionRow && showsCollectionRow && selectedCategory == .all && activeCollectionFilter == nil
                && debouncedSearch.isEmpty {
                collectionStackRow
            }
        } card: { asset, size in
            AssetCardView(
                asset: asset,
                isSelected: selectedAsset?.id == asset.id,
                isTrashView: isTrashView,
                maxImageSize: thumbnailMaxSize(colWidth: size.width, aspectRatio: asset.aspectRatio),
                slotHeight: size.height,
                onSelect: { selectedAsset = asset },
                onHoverChange: { hovering in
                    if hovering {
                        hoveredCard.asset = asset
                    } else if hoveredCard.asset === asset {
                        hoveredCard.asset = nil
                    }
                }
            )
            .equatable()
        }
        // Same single right-click catcher as the column grid (see there).
        .onRightClick(in: .named("gallerySpace")) { point in
            guard let asset = hoveredCard.asset, items.contains(where: { $0 === asset }) else { return }
            // Snapshot the card before the menu covers it (dust on delete).
            DustEffect.shared.capture(assetID: asset.id)
            withAnimation(MagpieTheme.menuMotion) {
                contextTarget = ContextTarget(asset: asset, point: point)
            }
        }
        .scrollTopFade()
        // Pinch is handled inside the grid (live scale + anchored relayout).
    }

    private func columnMasonryGrid(_ items: [AssetItem], showsCollectionRow: Bool) -> some View {
        GeometryReader { geometry in
            let spacing: CGFloat = 16
            let columns = distributeToColumns(items, availableWidth: geometry.size.width)

            // Calculate column width in points (28 pt side margins)
            let colWidth = max(100, (geometry.size.width - CGFloat(columns.count - 1) * spacing - 56) / CGFloat(columns.count))

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                // Collection stack cards (only on "All", no filters/search)
                if AppFeatures.libraryCollectionRow && showsCollectionRow && selectedCategory == .all && activeCollectionFilter == nil
                    && debouncedSearch.isEmpty {
                    collectionStackRow
                }

                HStack(alignment: .top, spacing: spacing) {
                    ForEach(0..<columns.count, id: \.self) { colIndex in
                        LazyVStack(spacing: spacing) {
                            ForEach(columns[colIndex]) { asset in
                                AssetCardView(
                                    asset: asset,
                                    isSelected: selectedAsset?.id == asset.id,
                                    isTrashView: isTrashView,
                                    maxImageSize: thumbnailMaxSize(colWidth: colWidth, aspectRatio: asset.aspectRatio),
                                    onSelect: {
                                        // Animation is driven once by ContentView's
                                        // .animation(value: selectedAsset != nil).
                                        selectedAsset = asset
                                    },
                                    onHoverChange: { hovering in
                                        if hovering {
                                            hoveredCard.asset = asset
                                        } else if hoveredCard.asset === asset {
                                            hoveredCard.asset = nil
                                        }
                                    }
                                )
                                .equatable() // skip cards whose inputs didn't change
                                // When the column count changes, a card that lands
                                // in another column is a new view there. Matching
                                // it by id makes it glide from its old spot to the
                                // new one instead of fading out and in (the blink).
                                .matchedGeometryEffect(id: asset.id, in: gridNamespace)
                                .transition(.asymmetric(
                                    insertion: .opacity.combined(with: .scale(scale: 0.94)),
                                    removal: .opacity.combined(with: .scale(scale: 0.96))
                                ))
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                }
                .padding(.horizontal, 28)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            // One right-click catcher for the whole grid instead of one per
            // card. Each per-card catcher was an embedded AppKit view, and the
            // window re-measured all of them (with their rounded shapes) on
            // every scroll event and frame — measured at ~30% of main-thread
            // time while scrolling. The hovered card tells us the target.
            .onRightClick(in: .named("gallerySpace")) { point in
                // Skip a stale hover (the card was removed while under the pointer).
                guard let asset = hoveredCard.asset, items.contains(where: { $0 === asset }) else { return }
                // Snapshot the card before the menu covers it (dust on delete).
                DustEffect.shared.capture(assetID: asset.id)
                withAnimation(MagpieTheme.menuMotion) {
                    contextTarget = ContextTarget(asset: asset, point: point)
                }
            }
            .scrollTopFade()
            #if DEBUG
            .debugInitialScroll()
            #endif
        }
        .simultaneousGesture(pinchToResize)
    }

    // MARK: - Collection Stack Cards (library header row)

    private var collectionStackRow: some View {
        let groups = self.groups

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(groups.names, id: \.self) { name in
                    let items = groups.items(in: name)
                    Button {
                        withAnimation(MagpieTheme.uiMotion) {
                            activeCollectionFilter = name
                        }
                    } label: {
                        collectionStackCard(name: name, items: items)
                            .hoverLift(scale: 1.03)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showNewCollectionSheet = true
                } label: {
                    newCollectionTile
                }
                .buttonStyle(.plain)
            }
            .padding(4) // room for card shadows
        }
    }

    /// One preview tile of a collection card: the asset's thumbnail, or its
    /// code / type icon on a code-well tile when it has no picture.
    @ViewBuilder
    private func stackTile(_ item: AssetItem, width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Group {
            if !item.relativeFilePath.isEmpty, item.assetType != .codeSnippet {
                CachedImageView(relativePath: item.relativeFilePath, maxSize: 300, contentMode: .fill)
            } else if let code = item.codeContent, !code.isEmpty {
                Text(code)
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(MagpieTheme.gray(0.55))
                    .lineLimit(5)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(TextCardStyle.codeWell)
            } else {
                MagpieTheme.adaptive(
                    light: Color(white: 0.93),
                    dark: Color(red: 42/255, green: 43/255, blue: 48/255)
                )
                    .overlay(
                        Image(systemName: item.assetType.iconName)
                            .font(.system(size: 20))
                            .foregroundStyle(MagpieTheme.fg(0.6))
                    )
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .elevation(.low)
    }

    private func collectionStackCard(name: String, items: [AssetItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Two fanned previews: the second save tilted behind the newest.
            ZStack(alignment: .topLeading) {
                if items.count > 1 {
                    stackTile(items[1], width: 110, height: 84)
                        .rotationEffect(.degrees(5))
                        .offset(x: 22, y: 4)
                }
                if let first = items.first {
                    stackTile(first, width: 118, height: 92)
                        .offset(x: 10, y: 16)
                }
            }
            .frame(width: 136, height: 120, alignment: .topLeading)

            Text(name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .padding(.top, 14)
                .padding(.bottom, 2)
            Text("\(items.count) \(items.count == 1 ? "save" : "saves")")
                .font(.system(size: 13))
                .foregroundStyle(isDarkMode ? Color.white.opacity(0.5) : Color(white: 0.53))
        }
        .padding(14)
        .frame(width: 164, height: 206, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isDarkMode ? Color.white.opacity(0.05) : Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isDarkMode ? Color.white.opacity(0.08) : Color.black.opacity(0.05), lineWidth: 1)
                )
        )
    }

    /// Dashed "+ New collection" tile at the end of the library's collection row.
    private var newCollectionTile: some View {
        VStack(spacing: 10) {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .regular))
            Text("New collection")
                .font(.system(size: 14))
        }
        .foregroundStyle(isDarkMode ? Color.white.opacity(0.45) : Color(white: 0.47))
        .frame(width: 164, height: 206)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isDarkMode ? Color.white.opacity(0.18) : Color(white: 0.8),
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            Spacer()

            if !debouncedSearch.isEmpty {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(MagpieTheme.mutedInk.opacity(0.42))

                Text("No results for \"\(debouncedSearch)\"")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MagpieTheme.ink.opacity(0.72))

                Text("Try a different search term")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MagpieTheme.mutedInk.opacity(0.70))
            } else if let colorF = activeColorFilter {
                Circle()
                    .fill(colorF.swatch.opacity(0.8))
                    .frame(width: 40, height: 40)
                    .overlay(Circle().stroke(Color.white.opacity(0.4), lineWidth: 2))

                Text("No \(colorF.label.lowercased()) assets")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MagpieTheme.ink.opacity(0.72))

                Button("Clear color filter") {
                    withAnimation(MagpieTheme.uiMotion) {
                        activeColorFilter = nil
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MagpieTheme.accent)
            } else if isTrashView {
                Image(systemName: "trash")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(MagpieTheme.mutedInk.opacity(0.42))

                Text("Trash is empty")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MagpieTheme.ink.opacity(0.72))
            } else {
                VStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white.opacity(0.34))
                            .frame(width: 82, height: 82)
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(MagpieTheme.hairline, lineWidth: 1)
                            )

                        Image(systemName: "square.grid.3x3")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(MagpieTheme.ink.opacity(0.45))
                    }
                    .scaleEffect(isDropTargeted ? 1.06 : 1.0)
                    .animation(MagpieTheme.pulse, value: isDropTargeted)

                    Text("Drop assets here")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(MagpieTheme.ink.opacity(0.76))

                    Text("or click + to add links, code, and files")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(MagpieTheme.mutedInk.opacity(0.72))
                }
                .padding(30)
                .frame(width: 330)
                .magpieGlass(cornerRadius: 18, material: .ultraThinMaterial, tint: Color.white.opacity(0.32))
                .elevation(.mid)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Import Handling

    private func handleFileImport(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                importFile(from: url)
            }
        case .failure(let error):
            print("File import error: \(error.localizedDescription)")
        }
    }

    private func handleDrop(providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(
                    forTypeIdentifier: UTType.fileURL.identifier,
                    options: nil
                ) { item, _ in
                    // macOS 13+ returns URL directly; older builds return Data
                    let resolved: URL?
                    if let url = item as? URL {
                        resolved = url
                    } else if let data = item as? Data {
                        resolved = URL(dataRepresentation: data, relativeTo: nil)
                    } else {
                        resolved = nil
                    }
                    guard let url = resolved else { return }
                    DispatchQueue.main.async {
                        importFile(from: url)
                    }
                }
            }
        }
    }

    private func importFile(from url: URL) {
        // Shared with drag & drop, ⌘V paste and the screenshot hotkey.
        AssetIngest.ingestFile(at: url, into: modelContext)
    }

    private func moveAssetToTrash(_ asset: AssetItem) {
        // Crumbles into dust if its card was captured by the right-click menu.
        DustEffect.shared.dissolve(assetID: asset.id)
        if selectedAsset?.id == asset.id {
            withAnimation(MagpieTheme.overlayMotion) {
                selectedAsset = nil
            }
        }
        Task { @MainActor in
            asset.isTrash = true
        }
    }

    // MARK: - Custom Context Menu

    /// Full-window layer for a right-click menu: an invisible backdrop that
    /// closes the menu on any click (no dimming — like a native menu), and the
    /// menu itself opening at the pointer.
    private func menuLayer<Menu: View>(
        at point: CGPoint,
        dismiss: @escaping () -> Void,
        @ViewBuilder menu: @escaping (_ submenuOnLeft: Bool) -> Menu
    ) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }
                    .onRightClick(in: .local) { _ in dismiss() }

                MenuAnchorLayout(point: point) {
                    // Room for the menu plus a fly-out (~2 × 220 pt) on the right?
                    menu(point.x + 440 > geo.size.width)
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .topLeading)))
                }
            }
            .onExitCommand { dismiss() }
        }
    }

    private func contextMenuOverlay(_ target: ContextTarget) -> some View {
        menuLayer(at: target.point, dismiss: { dismissContextMenu() }) { submenuOnLeft in
            AssetContextMenuView(
                asset: target.asset,
                isDarkMode: isDarkMode,
                collections: collectionNames,
                onCreateCollection: { createCollectionEntity($0) },
                isTrash: isTrashView,
                submenuOnLeft: submenuOnLeft,
                onOpen: { selectedAsset = target.asset },
                onCopyPrompt: { copyPrompt(target.asset) },
                onCopyImage: canCopyImage(target.asset) ? { copyImageToPasteboard(target.asset) } : nil,
                onRevealInFinder: target.asset.relativeFilePath.isEmpty ? nil : { revealInFinder(target.asset) },
                onDuplicate: { duplicateAsset(target.asset) },
                onExport: target.asset.relativeFilePath.isEmpty ? nil : { exportAsset(target.asset) },
                onTrash: {
                    // Close the menu at once: the card's dust plays right where
                    // it was, and must not tangle with a fading menu.
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    withTransaction(instant) { contextTarget = nil }
                    moveAssetToTrash(target.asset)
                },
                onRestore: { restoreAsset(target.asset) },
                onDeletePermanently: {
                    assetToDelete = target.asset
                    showDeleteConfirmation = true
                },
                onDismiss: { dismissContextMenu() }
            )
        }
    }

    private func canCopyImage(_ asset: AssetItem) -> Bool {
        !asset.relativeFilePath.isEmpty && (asset.assetType == .image || asset.assetType == .gif)
    }

    private func copyImageToPasteboard(_ asset: AssetItem) {
        let url = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
        guard let image = NSImage(contentsOf: url) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
    }

    private func revealInFinder(_ asset: AssetItem) {
        let url = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Collection / board card menus

    private func cardMenuOverlay(_ target: CardMenuTarget) -> some View {
        menuLayer(at: target.point, dismiss: { dismissCardMenu() }) { submenuOnLeft in
            MagpieMenu(
                entries: cardMenuEntries(target),
                submenuOnLeft: submenuOnLeft,
                onDismiss: { dismissCardMenu() }
            )
        }
    }

    private func dismissCardMenu() {
        withAnimation(MagpieTheme.menuMotion) { cardMenu = nil }
    }

    private func cardMenuEntries(_ target: CardMenuTarget) -> [MenuEntry] {
        switch target {
        case .collection(let name, _):
            let items = assets(inCollection: name)
            let exports: [MenuEntry] = ExportTarget.allCases.map { exportTarget in
                .action(exportTarget.shortLabel, detail: exportTarget.menuDetail) {
                    pendingExport = PendingExport(name: name, assets: items, target: exportTarget)
                }
            }
            return [
                .action("Open") {
                    withAnimation(MagpieTheme.uiMotion) { openCollection = name }
                },
                .action("Rename") { beginRename(.collection(name)) },
                .divider("1"),
                .submenu("Export for…", icon: "square.and.arrow.down", exports),
                .action("Design language…") { designLanguageTarget = DesignLanguageTarget(name: name) },
                .action("Duplicate") { duplicateCollection(name) },
                .divider("2"),
                .action("Delete collection", destructive: true) { deleteCollection(name) },
            ]
        case .board(let board, _):
            return [
                .action("Open") {
                    withAnimation(MagpieTheme.overlayMotion) { openBoard = board }
                },
                .action("Rename") { beginRename(.board(board)) },
                .action("Duplicate") { duplicateBoard(board) },
                .divider("1"),
                .action("Delete board", destructive: true) {
                    if openBoard?.id == board.id { openBoard = nil }
                    modelContext.delete(board)
                },
            ]
        }
    }

    // MARK: - Rename

    private var renameTitle: String {
        switch renameTarget {
        case .board: return "Rename board"
        default: return "Rename collection"
        }
    }

    private func beginRename(_ target: RenameTarget) {
        switch target {
        case .collection(let name): renameText = name
        case .board(let board): renameText = board.title
        }
        // Let the menu close before the alert comes up.
        DispatchQueue.main.async { renameTarget = target }
    }

    private func commitRename() {
        let newName = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { renameTarget = nil }
        guard !newName.isEmpty, let target = renameTarget else { return }
        switch target {
        case .board(let board):
            board.title = newName
            board.dateModified = Date()
        case .collection(let oldName):
            guard newName != oldName else { return }
            // Merge into an existing collection of that name instead of clashing.
            let clash = activeCollections.contains { $0.name.caseInsensitiveCompare(newName) == .orderedSame }
            for asset in assets where asset.inCollection(oldName) {
                asset.removeFromCollection(oldName)
                asset.addToCollection(newName)
            }
            for collection in activeCollections where collection.name == oldName {
                if clash { modelContext.delete(collection) } else { collection.name = newName }
            }
            if !clash && !activeCollections.contains(where: { $0.name == newName }) {
                createCollectionEntity(newName)
            }
            if activeCollectionFilter == oldName { activeCollectionFilter = newName }
            if openCollection == oldName { openCollection = newName }
        }
    }

    /// Copy a collection: a new "<name> copy" holding the same saves.
    private func duplicateCollection(_ name: String) {
        var copyName = name + " copy"
        var n = 2
        while collectionNames.contains(copyName) {
            copyName = "\(name) copy \(n)"
            n += 1
        }
        createCollectionEntity(copyName)
        // Carry the design language over to the copy.
        if let source = activeCollections.first(where: { $0.name == name }), source.designLanguage != nil {
            let copy = activeCollections.first { $0.name == copyName }
                ?? (try? modelContext.fetch(FetchDescriptor<AssetCollection>()))?.first { $0.name == copyName && $0.libraryID == source.libraryID }
            copy?.designLanguage = source.designLanguage
            copy?.designLanguageDate = source.designLanguageDate
        }
        for asset in assets(inCollection: name) {
            asset.addToCollection(copyName)
        }
    }

    private func dismissContextMenu() {
        withAnimation(MagpieTheme.menuMotion) {
            contextTarget = nil
        }
    }

    private func restoreAsset(_ asset: AssetItem) {
        if selectedAsset?.id == asset.id {
            selectedAsset = nil
        }
        asset.isTrash = false
    }

    private func copyPrompt(_ asset: AssetItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(asset.prompt, forType: .string)
    }

    private func duplicateAsset(_ asset: AssetItem) {
        var newPath = asset.relativeFilePath
        if !asset.relativeFilePath.isEmpty {
            let srcURL = FileManagerHelper.absolutePath(for: asset.relativeFilePath)
            let ext = srcURL.pathExtension
            let newFilename = "copy_\(UUID().uuidString).\(ext)"
            let destURL = FileManagerHelper.assetsDirectory.appendingPathComponent(newFilename)
            try? FileManager.default.copyItem(at: srcURL, to: destURL)
            newPath = newFilename
        }

        let copy = AssetItem(
            title: "\(asset.title) (Copy)",
            relativeFilePath: newPath,
            sourceURL: asset.sourceURL,
            prompt: asset.prompt,
            notes: asset.notes,
            imageWidth: asset.imageWidth,
            imageHeight: asset.imageHeight,
            typeRaw: asset.typeRaw,
            codeLanguage: asset.codeLanguage,
            codeContent: asset.codeContent,
            dominantColorsHex: asset.dominantColorsHex,
            collectionNames: asset.collectionNames,
            spaceName: asset.spaceName,
            tags: asset.tags
        )
        modelContext.insert(copy)
    }

    private func exportAsset(_ asset: AssetItem) {
        guard !asset.relativeFilePath.isEmpty else { return }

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
                try? FileManager.default.removeItem(at: destinationURL)
                try? FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            }
        }
    }

    private func deleteAssetPermanently(_ asset: AssetItem) {
        let filePath = asset.relativeFilePath
        let id = asset.id

        DustEffect.shared.dissolve(assetID: id)

        // Mark soft-deleted immediately so the card disappears while animation plays
        asset.isDeleted = true

        if selectedAsset?.id == id {
            withAnimation(MagpieTheme.overlayMotion) {
                selectedAsset = nil
            }
        }

        // Drop the in-memory caches on the main actor (where this runs — fast,
        // just removing dictionary entries)...
        if !filePath.isEmpty {
            ImageCache.shared.removeCachedImages(for: filePath)
        }

        // ...and delete the file from disk off the main thread (I/O).
        Task.detached {
            if !filePath.isEmpty {
                FileManagerHelper.deleteFile(relativePath: filePath)
            }
        }

        // Remove from SwiftData after a brief delay so any outgoing animations finish
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            modelContext.delete(asset)
        }
    }
}

// MARK: - Color Filter Swatch

/// The toolbar search field. Owns the text being typed, so a keystroke
/// re-renders only this field; the gallery sees the committed `query`, applied
/// ~150 ms after typing pauses (clearing applies immediately).
struct GallerySearchField: View {
    @Binding var query: String
    var isFocused: FocusState<Bool>.Binding

    @State private var text: String
    @State private var isHovered = false
    /// Watches clicks while the field is focused, to drop focus on a click
    /// anywhere else (SwiftUI on macOS keeps a text field focused otherwise).
    @State private var clickMonitor: Any?
    @Environment(\.colorScheme) private var colorScheme

    init(query: Binding<String>, isFocused: FocusState<Bool>.Binding) {
        _query = query
        self.isFocused = isFocused
        // Start from the committed query: when a narrow window hides the field
        // and it comes back, it shows the search that is still applied.
        _text = State(initialValue: query.wrappedValue)
    }

    var body: some View {
        let focused = isFocused.wrappedValue
        let dark = colorScheme == .dark
        let ink = dark ? Color.white.opacity(0.55) : Color(red: 110/255, green: 110/255, blue: 116/255)

        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(focused ? Color.primary.opacity(0.8) : ink)

            TextField("", text: $text, prompt: Text("Search").foregroundStyle(ink))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .focused(isFocused)
                .onKeyPress(.escape) {
                    text = ""
                    isFocused.wrappedValue = false
                    return .handled
                }

            // Right edge: clear button while there's text, else the ⌘F hint.
            ZStack {
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(ink)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .scale(scale: 0.7)))
                } else if !focused {
                    Text("⌘F")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(ink.opacity(0.8))
                        .padding(.horizontal, 5)
                        .frame(height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.primary.opacity(dark ? 0.10 : 0.06))
                        )
                        .transition(.opacity)
                }
            }
            .fixedSize()
            .frame(minWidth: 18, alignment: .trailing)
        }
        .padding(.leading, 12)
        .padding(.trailing, 7)
        // Grows a little while typing, like Finder's search.
        .frame(width: focused || !text.isEmpty ? 236 : 184, height: 32)
        .contentShape(Capsule())
        .onTapGesture { isFocused.wrappedValue = true }
        // Flat, quiet field (no pill shadow) — matches the borderless toolbar.
        .background(
            Capsule().fill(MagpieTheme.fg(focused ? 0.09 : (isHovered ? 0.08 : 0.06)))
        )
        .overlay(
            // Focus ring: a soft accent rim instead of the system blue box.
            Capsule()
                .strokeBorder(MagpieTheme.accent.opacity(focused ? (dark ? 0.7 : 0.55) : 0), lineWidth: 1.5)
                .padding(-1)
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(isHovered && !focused ? 0.08 : 0), lineWidth: 1)
        )
        .onHover { isHovered = $0 }
        .onChange(of: focused) { _, isNowFocused in
            if isNowFocused { startClickMonitor() } else { stopClickMonitor() }
        }
        .onDisappear { stopClickMonitor() }
        .animation(MagpieTheme.uiMotion, value: focused)
        .animation(MagpieTheme.microMotion, value: text.isEmpty)
        .animation(MagpieTheme.microMotion, value: isHovered)
        // Debounce: commit once typing pauses, clear instantly.
        .task(id: text) {
            if text.isEmpty {
                if !query.isEmpty { query = "" }
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, query != text else { return }
            query = text
        }
    }
}

extension GallerySearchField {
    /// A click that doesn't land in a text field ends the search editing.
    /// The click itself still goes through (cards, buttons… keep working).
    fileprivate func startClickMonitor() {
        guard clickMonitor == nil else { return }
        let focus = isFocused
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            guard let window = event.window, let content = window.contentView else { return event }
            let hit = content.hitTest(content.convert(event.locationInWindow, from: nil))
            let inTextField = hit is NSTextView || hit is NSTextField
                || hit?.superview is NSTextField || hit?.superview?.superview is NSTextField
            if !inTextField {
                focus.wrappedValue = false
                window.makeFirstResponder(nil)
            }
            return event
        }
    }

    fileprivate func stopClickMonitor() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }
}

// MARK: - View panel

/// Compact segmented control used in the "View" panel; the selected segment
/// slides between options.
struct ViewPanelSegments<Option: Hashable & Identifiable>: View {
    let options: [Option]
    let selection: Option
    let label: (Option) -> String
    let onSelect: (Option) -> Void

    @Namespace private var namespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option == selection
                Button { onSelect(option) } label: {
                    Text(label(option))
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.white)
                                    .elevation(.low)
                                    .matchedGeometryEffect(id: "segment", in: namespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06))
        )
        .animation(MagpieTheme.uiMotion, value: selection)
    }
}

struct ColorFilterSwatch: View {
    let base: BaseColor
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(base.swatch)
                .frame(width: 14, height: 14)
                .padding(3)
                .overlay(
                    // Selection ring with a small gap around the swatch.
                    Circle()
                        .strokeBorder(Color.primary.opacity(isActive ? 0.75 : 0), lineWidth: 1.5)
                )
                .scaleEffect(isHovered && !isActive ? 1.15 : 1.0)
                .animation(MagpieTheme.microMotion, value: isHovered)
                .animation(MagpieTheme.uiMotion, value: isActive)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -3)
        .onHover { isHovered = $0 }
        .help(base.label)
    }
}

/// Three-part toolbar row: leading group, centred middle, trailing group.
/// Its ideal width is what it needs to keep the middle exactly centred, so
/// `ViewThatFits` can fall back to a slimmer row instead of shifting it.
struct CenteredToolbarRow: Layout {
    var gap: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        guard sizes.count == 3 else { return .zero }
        let needed = 2 * (max(sizes[0].width, sizes[2].width) + gap) + sizes[1].width
        let height = sizes.map(\.height).max() ?? 0
        return CGSize(width: proposal.width.map { max($0, 0) } ?? needed, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(sizes[0]))
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(sizes[1]))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(sizes[2]))
    }
}


// MARK: - Scroll top fade

/// Fades content out over the top edge of a scroll view once it has been
/// scrolled, so cards dissolve into the toolbar instead of being cut off.
/// At rest (offset 0) nothing is faded. The gradient mask is composited on the
/// GPU, so it adds no per-card work.
struct ScrollTopFade: ViewModifier {
    var height: CGFloat = 72
    @State private var isScrolled = false

    /// smoothstep(t) = t²(3 − 2t), sampled at 9 points.
    private static let easedStops: [(location: CGFloat, alpha: Double)] = (0...8).map { i in
        let t = Double(i) / 8
        return (CGFloat(t), t * t * (3 - 2 * t))
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top > 2
            } action: { _, scrolled in
                withAnimation(.easeOut(duration: 0.2)) { isScrolled = scrolled }
            }
            .mask {
                VStack(spacing: 0) {
                    // Eased stops (smoothstep) instead of a linear ramp, so the
                    // fade has no visible start or end line.
                    LinearGradient(
                        stops: Self.easedStops.map {
                            .init(color: .black.opacity(isScrolled ? $0.alpha : 1), location: $0.location)
                        },
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: height)
                    Rectangle()
                }
            }
    }
}

extension View {
    func scrollTopFade(height: CGFloat = 72) -> some View {
        modifier(ScrollTopFade(height: height))
    }
}

#if DEBUG
/// Screenshot hook: `--args -debugScrollY 300` starts the library scrolled.
private struct DebugInitialScroll: ViewModifier {
    @State private var position = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .task {
                let y = UserDefaults.standard.double(forKey: "debugScrollY")
                guard y > 0 else { return }
                try? await Task.sleep(for: .milliseconds(600))
                position.scrollTo(y: y)
            }
    }
}

extension View {
    func debugInitialScroll() -> some View { modifier(DebugInitialScroll()) }
}
#endif
