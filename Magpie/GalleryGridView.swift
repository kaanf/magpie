//
//  GalleryGridView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import SwiftData
import Quartz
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
    /// ⌘F: put the cursor in the search field.
    static let magpieFocusSearch = Notification.Name("magpieFocusSearch")
}

/// The asset whose custom context menu is open, plus where the pointer was
/// (in the gallery coordinate space) — the menu opens there.
/// Holds the card under the pointer for the shared right-click catcher.
final class HoveredCard {
    var asset: AssetItem?
}

/// The grid's column count (stored under `GridDensity.key`, like Settings →
/// density). Observed, not `@AppStorage` on the gallery: only views that
/// read `count` (the grid's layout, the View panel stepper) re-render when
/// it changes. As `@AppStorage`, every pinch re-ran the whole gallery body —
/// filtering and hashing every asset (~13 ms at 2,000 assets) in the very
/// frame the cards should start moving.
@Observable
final class GridColumns {
    static let shared = GridColumns()

    var count: Double {
        didSet {
            guard count != oldValue else { return }
            UserDefaults.standard.set(count, forKey: GridDensity.key)
        }
    }

    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        let stored = UserDefaults.standard.double(forKey: GridDensity.key)
        count = stored > 0 ? stored : 4
        // Settings writes the same key through @AppStorage.
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                let stored = UserDefaults.standard.double(forKey: GridDensity.key)
                if let self, stored > 0, stored != self.count { self.count = stored }
            }
        }
    }
}

struct ContextTarget {
    let asset: AssetItem
    let point: CGPoint
}

/// The menu of several selected cards: a right-click on one of them, or the
/// bottom bar's "Add to Collection" (`collectionsOnly`).
struct SelectionMenuTarget {
    let point: CGPoint
    let collectionsOnly: Bool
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
    private let columns = GridColumns.shared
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
    @State private var sortOrder: SortOrder = .mostRecent
    /// Waiting for the "delete permanently?" confirmation.
    @State private var assetsToDelete: [AssetItem] = []
    @State private var showDeleteConfirmation = false

    @State private var contextTarget: ContextTarget?
    /// Card under the pointer, read only on right-click. A plain reference
    /// (not observed), so hovering never re-renders the gallery.
    @State private var hoveredCard = HoveredCard()
    /// Selected cards of the grid (LibrarySelection.swift). Never read `ids` in
    /// this view's body: only the grid's canvas and the bottom bar follow it.
    @State private var selection = LibrarySelection()
    @State private var selectionMenu: SelectionMenuTarget?
    @State private var undo = LibraryUndo()
    /// Cards being dragged out of the grid.
    @State private var drag = LibraryDrag()
    /// Dropped on "New Collection": they join it once it has a name.
    @State private var assetsForNewCollection: [AssetItem] = []
    /// ⌘K: the list of keys and gestures.
    @State private var showShortcuts = false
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
    /// The window's one inspector (macOS's toolbar mode) — whether it is open
    /// for the viewer / for a board's Library panel. Kept here, at the root,
    /// so it follows the screen on top at once (a closing screen fades out
    /// for ~0.4 s and no longer updates).
    @State private var detailInspectorOpen = false
    /// Full window width, and whether the library is held at it (HeroTransition).
    @State private var windowWidth: CGFloat = 0
    @State private var libraryPinned = false
    @State private var boardLibraryOpen = false
    /// The board's Library panel is built on its first opening, not with the board.
    @State private var boardPanelLoaded = false
    @State private var boardStage: BoardStage = .closed
    @State private var boardPanelBridge = BoardPanelBridge()
    /// The screen whose inspector content is shown; kept while it collapses.
    @State private var inspectorContentOwner: ToolbarOwner = .library

    /// The screen on top: it owns the window's toolbar (and inspector).
    private var toolbarOwner: ToolbarOwner {
        if boardStage >= .toolbar { return .board }
        if selectedAsset != nil { return .detail }
        return .library
    }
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

    /// The library's width while the viewer's inspector takes part of the window.
    private var libraryPinnedWidth: CGFloat? {
        guard NativeToolbarExperiment.isOn, windowWidth > 0,
              selectedAsset != nil || libraryPinned else { return nil }
        return windowWidth
    }

    /// The viewer's width once the inspector has finished sliding, so the image
    /// can fly straight to its final spot.
    private var viewerSettledWidth: CGFloat? {
        guard NativeToolbarExperiment.isOn, windowWidth > 0 else { return nil }
        return windowWidth - (detailInspectorOpen ? InspectorView.width : 0)
    }

    private var libraryHideAnimation: Animation? {
        guard selectedAsset != nil else { return nil }
        guard HeroMotion.allowed else { return .easeOut(duration: 0.15) }
        return .linear(duration: 0.05 * HeroMotion.slow).delay(HeroMotion.fadeOut * HeroMotion.slow)
    }

    private var viewerTransition: AnyTransition {
        guard HeroMotion.allowed else { return .opacity }
        return .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.15 * HeroMotion.slow)),
            removal: .opacity.animation(.easeOut(duration: HeroMotion.viewerOut * HeroMotion.slow))
        )
    }

    var body: some View {
        // Compute the filtered + sorted list once per render and reuse it for the
        // empty check, the grid layout and the detail view. Previously each of
        // those re-ran the whole filter+sort, and the grid did it again on every
        // layout pass (e.g. while resizing the window) — the main source of lag.
        let visibleAssets = filteredAssets
        return ZStack(alignment: .bottomTrailing) {
            // The viewer's blurred background, under the library's cards.
            ViewerStageBackdrop(path: selectedAsset?.relativeFilePath)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                // The window's toolbar (MagpieToolbar: our band, or macOS's own
                // toolbar with `-nativeToolbar YES`).
                topBar
                    // Above the content: cards melt into its lower edge.
                    .zIndex(1)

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
                // The viewer is see-through (its background lies below): once
                // the cards have left, nothing of the library may show or take
                // clicks. Back at once on close, for the cards flying in.
                .animation(libraryHideAnimation) { $0.opacity(selectedAsset == nil ? 1 : 0) }
            }
            .allowsHitTesting(selectedAsset == nil)
            .overlay(alignment: .bottom) {
                navigationDock
                    .allowsHitTesting(selectedAsset == nil)
                    .opacity(selectedAsset == nil ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: selectedAsset == nil)
            }
            // The library keeps the window's full width while the viewer's
            // inspector slides over its right side. Narrowed with the column it
            // laid all cards out again in the middle of the open/close motion.
            .frame(width: libraryPinnedWidth)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            // The viewer's open/close animation is scoped to this container:
            // a window-wide implicit animation (it used to sit on ContentView)
            // also animated whatever the library changed in that transaction,
            // and the window ran at 30 fps for the whole close (measured).
            ZStack {
                if selectedAsset != nil {
                    AssetDetailView(
                        selectedAsset: $selectedAsset,
                        showInspector: $detailInspectorOpen,
                        assets: openCollection != nil ? openCollectionAssets : visibleAssets,
                        contextTitle: openCollection,
                        settledWidth: viewerSettledWidth
                    )
                    // Fade only: a SwiftUI scale transition re-rendered the whole
                    // viewer on every frame (~400 ms of dropped frames per open,
                    // measured). The image itself flies with Core Animation.
                    .transition(viewerTransition)
                }
            }
            .animation(MagpieTheme.overlayMotion, value: selectedAsset != nil)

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

            selectionLayer

            boardLayer
            // Drives the opening steps. Kept off the root's modifier chain: with
            // them there the compiler gives up on this body.
            Color.clear
                .frame(width: 0, height: 0)
                .task(id: openBoard?.id) { await stageBoard() }
                .onChange(of: boardLibraryOpen) { _, open in
                    if open { boardPanelLoaded = true }
                }
        }
        .coordinateSpace(name: "gallerySpace")
        // macOS's toolbar mode: the window's one toolbar and one inspector,
        // both following the screen on top (see MagpieToolbar.swift).
        .magpieWindowToolbar(owner: toolbarOwner)
        .modifier(WindowInspector(
            isPresented: windowInspectorBinding,
            owner: inspectorContentOwner,
            detail: { detailInspectorContent },
            board: { boardInspectorContent }
        ))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .task(id: selectedAsset != nil) {
            // Released only after the inspector column has finished collapsing.
            if selectedAsset != nil {
                libraryPinned = true
            } else if libraryPinned {
                try? await Task.sleep(for: .seconds(0.7 * HeroMotion.slow))
                if !Task.isCancelled { libraryPinned = false }
            }
        }
        .onChange(of: toolbarOwner) { _, owner in
            if owner != .library { inspectorContentOwner = owner }
            // Every opening starts with the inspector closed: reset on the way
            // out, so it never flashes open on the way in.
            if owner != .detail { detailInspectorOpen = false }
        }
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
                .opacity(isDropTargeted && !drag.isActive ? 1 : 0)
                .scaleEffect(isDropTargeted ? 1.01 : 1.0)
                .animation(MagpieTheme.uiMotion, value: isDropTargeted)
        )
        .onDrop(of: [.image, .movie, .fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
            return true
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: AppFeatures.textAssets ? [.image, .movie, .text, .sourceCode, .json] : [.image, .movie],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result: result)
        }
        .aquaSheet(isPresented: $showWebLinkSheet) {
            AddWebLinkSheet()
        }
        .aquaSheet(isPresented: $showCodeSnippetSheet) {
            AddCodeSnippetSheet()
        }
        .aquaSheet(isPresented: $showMCPServerSheet) {
            AddMCPServerSheet()
        }
        .aquaSheet(isPresented: $showSkillSheet) {
            AddSkillSheet()
        }
        .aquaSheet(isPresented: $showNewBoardSheet) {
            NewBoardSheet(projectName: "") { newBoard in
                withAnimation(MagpieTheme.overlayMotion) { openBoard = newBoard }
            }
        }
        .aquaSheet(isPresented: $showShortcuts) { ShortcutsSheet() }
        .aquaSheet(isPresented: $showNewCollectionSheet) {
            NewCollectionSheet(existingNames: collectionNames) { name in
                add(assetsForNewCollection, to: name)
            }
            .onDisappear { assetsForNewCollection = [] }
        }
        .aquaSheet(item: $designLanguageTarget) { target in
            if let collection = activeCollections.first(where: { $0.name == target.name }) {
                DesignLanguageSheet(collection: collection, assets: assets(inCollection: target.name))
            }
        }
        .aquaSheet(item: $pendingExport) { pending in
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
            case "newCollection": selectedTab = .collections; showNewCollectionSheet = true
            case "library": showLibraryMenu = true
            case "trash": selectedCategory = .trash
            case "collections": selectedTab = .collections
            case "boards": selectedTab = .spaces
            case "board":
                openBoard = allBoards.first
                    ?? DebugSeed.demoBoard(context: modelContext, images: visibleAssets.filter { $0.assetType == .image })
            case "settings": showSettings = true
            case "about": settingsTab = .about; showSettings = true
            case "columns":
                // Relayout test: 4 → 2 → 5 columns, one step every 1.5 s.
                for (i, n) in [2, 5, 3].enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2 + Double(i) * 1.5) { setColumns(n) }
                }
            case "view": DispatchQueue.main.asyncAfter(deadline: .now() + 1) { showViewPanel = true }
            case "detail": selectedAsset = visibleAssets.first { $0.assetType == .image } ?? visibleAssets.first
            case "hero":
                // Viewer transition (HeroTransition.swift): open and close a
                // few cards, 3 s apart. Add `-debugHeroSlow YES` to watch it.
                let images = visibleAssets.filter { $0.assetType == .image }
                for (i, index) in [0, 6, 3].enumerated() where index < images.count {
                    let start = 2 + Double(i) * 3 * HeroMotion.slow
                    DispatchQueue.main.asyncAfter(deadline: .now() + start) { selectedAsset = images[index] }
                    if i == 2 {
                        // Last round: close from another image with the inspector open.
                        DispatchQueue.main.asyncAfter(deadline: .now() + start + 0.6 * HeroMotion.slow) {
                            NotificationCenter.default.post(name: .magpieDetailBench, object: "inspector")
                            NotificationCenter.default.post(name: .magpieDetailBench, object: "next")
                        }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + start + 1.5 * HeroMotion.slow) { selectedAsset = nil }
                }
            case "detailBench":
                let first = visibleAssets.first { $0.assetType == .image } ?? visibleAssets.first
                DetailBench.shared.run(
                    // Like a card click / Esc: no explicit animation.
                    open: { selectedAsset = first },
                    close: { selectedAsset = nil }
                )
            case "inspectorBench":
                let first = visibleAssets.first { $0.assetType == .image } ?? visibleAssets.first
                DetailBench.shared.runInspector(open: { selectedAsset = first }, close: { selectedAsset = nil })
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
            deleteQuestion,
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                for asset in assetsToDelete { deleteAssetPermanently(asset) }
                assetsToDelete = []
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This action cannot be undone and \(assetsToDelete.count > 1 ? "the files" : "the file") will be deleted from your disk.")
        }
    }

    // MARK: - Top Bar

    /// Library switcher on the left, search in the exact centre (dropped when
    /// the window is too narrow), app actions on the right. The Library /
    /// Collections / Boards tabs live in the floating dock (`navigationDock`).
    /// Inactive while the viewer or a board is open: they own the toolbar then.
    private var topBar: some View {
        MagpieToolbar(owner: .library) {
            brandMark
        } center: {
            searchControl
        } trailing: {
            appActions
        }
    }

    // MARK: - Window inspector (macOS toolbar mode)

    private var windowInspectorBinding: Binding<Bool> {
        Binding(
            get: {
                switch toolbarOwner {
                case .detail: return detailInspectorOpen
                case .board: return boardLibraryOpen
                case .library: return false
                }
            },
            set: { open in
                switch toolbarOwner {
                case .detail: detailInspectorOpen = open
                case .board: boardLibraryOpen = open
                case .library: break
                }
            }
        )
    }

    private var detailInspectorContent: some View {
        InspectorView(asset: $selectedAsset)
            .inspectorColumnWidth(InspectorView.width)
            .windowInspectorToggle(visible: toolbarOwner == .detail) {
                ToolbarIconButton(
                    icon: "sidebar.right",
                    help: detailInspectorOpen ? "Hide inspector" : "Show inspector",
                    pressed: detailInspectorOpen
                ) {
                    withAnimation(MagpieTheme.uiMotion) { detailInspectorOpen.toggle() }
                }
            }
    }

    /// A board opened from the Boards tab. Mounted in steps (`BoardStage`):
    /// an empty canvas at once, then the board, its toolbar, its content.
    @ViewBuilder
    private var boardLayer: some View {
        if openBoard != nil {
            // Not over the toolbar band: every screen paints the same one, so
            // it must stand still while the screens below it fade.
            BoardBackdrop()
                .transition(.opacity)
                .zIndex(10.9)
        }
        if let board = openBoard, boardStage >= .canvas {
            BoardView(
                board: board,
                showsContent: boardStage >= .content,
                libraryOpen: $boardLibraryOpen,
                panelBridge: boardPanelBridge
            ) {
                withAnimation(MagpieTheme.overlayMotion) {
                    openBoard = nil
                }
            }
            // Fades as one picture: layer by layer, the dark canvas showed
            // through the toolbar band and dimmed it.
            .compositingGroup()
            // Fade only: a scale transition doubled the work of opening.
            .transition(.opacity)
            .zIndex(11)
        }
    }

    /// Opens a board over several frames. Building the board, swapping the
    /// window toolbar and drawing the items in one go froze the window for
    /// ~70 ms right on the click (measured); now the empty canvas answers the
    /// click and the rest follows within ~0.25 s.
    private func stageBoard() async {
        guard openBoard != nil else {
            // Closing: the toolbar changes just after the fade has started.
            if boardStage != .closed { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled else { return }
            boardStage = .closed
            boardLibraryOpen = false
            return
        }
        // Reopened before the last close finished: everything is still there.
        guard boardStage == .closed else { boardStage = .content; return }

        boardPanelLoaded = false
        try? await Task.sleep(for: .milliseconds(130)) // the empty canvas fades in
        guard !Task.isCancelled else { return }
        boardStage = .canvas
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled else { return }
        boardStage = .toolbar
        try? await Task.sleep(for: .milliseconds(50))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.15)) { boardStage = .content }
    }

    private var boardInspectorContent: some View {
        ZStack {
            if boardLibraryOpen || boardPanelLoaded {
                BoardLibraryPanel(
                    assets: assets.filter { !$0.isTrash && !$0.isDeleted && ($0.assetType == .image || $0.assetType == .gif) },
                    onAdd: { boardPanelBridge.add($0) },
                    onClose: { boardLibraryOpen = false },
                    embedded: true
                )
            } else {
                Color.clear
            }
        }
        .inspectorColumnWidth(BoardLibraryPanel.width)
        .windowInspectorToggle(visible: toolbarOwner == .board) {
            ToolbarIconButton(icon: "books.vertical", help: "Add images from your library", pressed: boardLibraryOpen) {
                boardLibraryOpen.toggle()
            }
        }
    }

    // MARK: - Search (Manather's field, always open)

    private var searchControl: some View {
        GallerySearchField(query: $debouncedSearch)
    }

    private func expandSearch() {
        NotificationCenter.default.post(name: .magpieFocusSearch, object: nil)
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
            // Aqua pop-up button: lens capsule + etched double-arrow cap.
            AquaPopUpLabel(title: currentLibraryName, height: ToolbarMetrics.control)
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
            // Left edge under the library button's.
            .padding(.leading, NativeToolbarExperiment.isOn ? 97 : WindowChrome.shared.lightsInset)
            .padding(.top, toolbarMenuTop)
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
        undo.reset()    // its changes belong to the library being left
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

    // MARK: - Navigation dock (bottom)

    /// Room the scrolling content leaves under its last row so it can be
    /// scrolled clear of the floating dock.
    static let dockClearance: CGFloat = 112

    /// Floating dock at the bottom centre: Library / Collections / Boards,
    /// drawn as a Leopard-style textured segmented control (`LeopardSegmented`).
    /// Graphite, not blue: the Aqua blue gel stays reserved for "+ Add".
    /// While cards are selected the selection's actions take its place.
    private var navigationDock: some View {
        VStack(spacing: 10) {
            LibraryNotice(undo: undo)
            BottomBar(selection: selection, drag: drag) {
                LeopardSegmented(
                    tabs: MainTab.allCases,
                    selection: selectedTab
                ) { tab in
                    withAnimation(MagpieTheme.uiMotion) { selectedTab = tab }
                }
            } dropBar: {
                CollectionDropBar(drag: drag, collections: dropCollections)
            } actions: { count in
                SelectionBar(
                    count: count,
                    isTrash: showsTrash,
                    onClear: { selection.clear() },
                    onPreview: { toggleQuickLook() },
                    onOpen: { openFocused() },
                    onCopy: { copySelection() },
                    onCollections: { frame in
                        withAnimation(MagpieTheme.menuMotion) {
                            selectionMenu = SelectionMenuTarget(point: CGPoint(x: frame.minX, y: frame.minY - 6), collectionsOnly: true)
                        }
                    },
                    onRestore: { restoreSelection() },
                    onTrash: { trashSelection() }
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 22)
    }

    /// [View] [+ primary] [theme | settings]. The right end never moves between
    /// tabs: View, which only the library has, sits on the outer left.
    private var appActions: some View {
        HStack(spacing: ToolbarMetrics.groupSpacing) {
            if selectedTab == .library {
                viewControls
            }
            primaryAction
            ToolbarSegments {
                ToolbarSegment(icon: isDarkMode ? "sun.max" : "moon", width: 36, help: "Toggle Dark Mode") {
                    ThemeStore.shared.toggle()
                }
                ToolbarDivider.segment
                ToolbarSegment(icon: "gearshape", width: 36, help: "Settings") {
                    openSettings(on: .general)
                }
            }
        }
        // The tab and Trash switches are animated, the toolbar is not: its
        // buttons change at once (the buttons' own hover/press motion stays).
        .transaction(value: selectedTab) { $0.animation = nil }
        .transaction(value: isTrashView) { $0.animation = nil }
        .transaction(value: openCollection) { $0.animation = nil }
        // Same distance to the window edge as the traffic lights.
        .padding(.trailing, NativeToolbarExperiment.isOn ? ToolbarMetrics.edgeMargin - 22.5 : 0)
    }

    /// The one blue button: creates what the open tab holds. The pages
    /// themselves carry no second "New …" button. One view with one width for
    /// every tab, so switching tabs only swaps its label — nothing grows,
    /// moves or fades (owner's decision).
    @ViewBuilder
    private var primaryAction: some View {
        let onCollections = selectedTab == .collections && openCollection == nil
        let onBoards = selectedTab == .spaces
        if onCollections || onBoards || !isTrashView {
            ToolbarPrimaryButton(
                title: onCollections ? "New Collection" : onBoards ? "New Board" : "Add",
                icon: "plus",
                help: onCollections ? "Create a collection" : onBoards ? "Create a board" : "Add to the library",
                iconRotation: showAddMenu ? 45 : 0,
                width: 144
            ) {
                runPrimaryAction()
            }
            .transaction { $0.animation = nil }
        }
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
            .padding(24)   // keeps the card inside small windows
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

    /// The Aqua gel "+ Add" (the Library's primary action); opens the add menu.
    /// The "+" turns into "×" while the menu is open.
    /// Top inset of a menu hanging from a toolbar button. macOS's toolbar is
    /// already in the safe area; our own band is not.
    private var toolbarMenuTop: CGFloat {
        NativeToolbarExperiment.isOn ? 4 : WindowChrome.shared.toolbarRowTop + 40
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
            // Right edge under the Add button's: past [theme | settings].
            .padding(.trailing, ToolbarMetrics.edgeMargin + 73 + ToolbarMetrics.groupSpacing)
            .padding(.top, toolbarMenuTop)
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
        let columns = [GridItem(.adaptive(minimum: 230), spacing: 24)]

        return VStack(spacing: 0) {
            PageHeader(
                title: "Collections",
                subtitle: "\(allNames.count) \(allNames.count == 1 ? "collection" : "collections") · \(saves) \(saves == 1 ? "save" : "saves")",
                isDarkMode: isDarkMode
            )
            .padding(.horizontal, 32)
            .padding(.top, 22)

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
                        }
                        .buttonStyle(.plain)
                    }

                    // Create a new (possibly empty) collection — always last.
                    Button {
                        showNewCollectionSheet = true
                    } label: {
                        NewCollectionCard(isDarkMode: isDarkMode)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 32)
                .padding(.top, ScrollEdgeFade.topHeight)
                .padding(.bottom, Self.dockClearance)
            }
            .scrollEdgeFade()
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
            .padding(.top, 24)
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
                isDarkMode: isDarkMode
            )
            .padding(.horizontal, 32)
            .padding(.top, 22)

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
                    .padding(.top, ScrollEdgeFade.topHeight)
                    .padding(.bottom, Self.dockClearance)
                }
                .scrollEdgeFade()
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
        // Ask the context, not the query: the query doesn't list a collection
        // made a moment ago (New Collection sheet), and it was created twice.
        let saved = (try? modelContext.fetch(FetchDescriptor<AssetCollection>())) ?? savedCollections
        let exists = saved.contains {
            (activeLibraryID == nil || $0.libraryID == activeLibraryID)
                && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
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

    /// Number of view settings that differ from the default (shown as a badge).
    private var activeViewSettings: Int {
        (selectedCategory != .all ? 1 : 0)
            + (activeColorFilter != nil ? 1 : 0)
            + (sortOrder != .mostRecent ? 1 : 0)
    }

    /// One "View" button: category · color · columns · sort live together in
    /// a single panel instead of four toolbar icons.
    private var viewControls: some View {
        ToolbarIconButton(
            icon: "slider.horizontal.3",
            help: "View options",
            // Open panel = the button stays pressed in (grey, not blue).
            pressed: showViewPanel,
            badge: activeViewSettings
        ) {
            showViewPanel.toggle()
        }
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
                Button {
                    withAnimation(MagpieTheme.uiMotion) { activeColorFilter = nil }
                } label: {
                    Text("Clear")
                        .font(.system(size: 11, weight: .semibold))
                        .aquaSecondaryInk()
                        .padding(.horizontal, 9)
                        .frame(height: 18)
                        .background(AquaSecondary(shape: Capsule()))
                }
                .buttonStyle(.microAnimated)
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

    /// Aqua number well + stepper.
    private var columnStepper: some View {
        let columns = Int(self.columns.count)
        return HStack(spacing: 5) {
            Text("\(columns)")
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .frame(width: 40, height: 24)
                .aquaField()
            AquaStepper(
                canIncrement: columns < columnLimits.upperBound,
                canDecrement: columns > columnLimits.lowerBound,
                height: 24,
                onIncrement: { setColumns(columns + 1) },
                onDecrement: { setColumns(columns - 1) }
            )
            .help("Columns")
        }
    }

    /// Column counts the user can pick (gaps tighten with density).
    private var columnLimits: ClosedRange<Int> { 2...12 }

    private func setColumns(_ value: Int) {
        let limits = columnLimits
        withAnimation(VirtualMasonryMotion.settle) {
            columns.count = Double(min(limits.upperBound, max(limits.lowerBound, value)))
        }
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

    /// Library / collection grid: one virtualized canvas (VirtualMasonryGrid).
    /// Pinch is handled inside the grid (live scale + anchored relayout).
    private func masonryGrid(_ items: [AssetItem], showsCollectionRow: Bool = true) -> some View {
        // `width` is the measured content width (without the 28 pt margins).
        VirtualMasonryGrid(makeLayout: { width in
            // Read here, inside the grid's body: only the grid follows it.
            let count = min(max(1, Int(columns.count)), VirtualMasonryLayout.maxColumns(width: width))
            return derived.virtualLayout(
                items, columns: count, width: width,
                spacing: VirtualMasonryLayout.spacing(forColumns: count)
            )
        }, columnRange: columnLimits, onPinchColumns: { columns.count = Double($0) },
           pinchEnabled: selectedAsset == nil && !showSettings && contextTarget == nil
               && cardMenu == nil && selectionMenu == nil && !showViewPanel && !showAddMenu,
           selectedID: selectedAsset?.id,
           thumbnailSize: { asset, size in
               thumbnailMaxSize(colWidth: size.width, aspectRatio: asset.aspectRatio)
           },
           selection: selection,
           drag: drag,
           dragItems: { asset in
               // Things in the trash stay there; a selected card takes the
               // whole selection along.
               guard !showsTrash else { return [] }
               return selection.ids.contains(asset.id) ? selectedAssets : [asset]
           },
           onSelect: { asset, flags in
               // A plain click opens the card, ⌘ / ⇧ select it.
               if flags.contains(.command) || flags.contains(.shift) {
                   selection.click(asset.id, flags: flags)
               } else {
                   selectedAsset = asset
               }
           },
           onHover: { hoveredCard.asset = $0 }) {
            if AppFeatures.libraryCollectionRow && showsCollectionRow && selectedCategory == .all && activeCollectionFilter == nil
                && debouncedSearch.isEmpty {
                collectionStackRow
            }
        }
        // One right-click catcher for the whole grid instead of one per card:
        // each per-card catcher was an embedded AppKit view the window
        // re-measured on every scroll frame. The hovered card is the target.
        .onRightClick(in: .named("gallerySpace")) { point in
            guard let asset = hoveredCard.asset, items.contains(where: { $0 === asset }) else { return }
            // On one of several selected cards the menu acts on all of them.
            if selection.ids.count > 1, selection.ids.contains(asset.id) {
                withAnimation(MagpieTheme.menuMotion) {
                    selectionMenu = SelectionMenuTarget(point: point, collectionsOnly: false)
                }
                return
            }
            // Snapshot the card before the menu covers it (dust on delete).
            DustEffect.shared.capture(assetID: asset.id)
            withAnimation(MagpieTheme.menuMotion) {
                contextTarget = ContextTarget(asset: asset, point: point)
            }
        }
        .scrollEdgeFade()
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
        guard !drag.isActive else { return }    // our own cards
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
            trash([asset])
        }
    }

    private func confirmDelete(_ assets: [AssetItem]) {
        assetsToDelete = assets
        showDeleteConfirmation = true
    }

    private var deleteQuestion: String {
        assetsToDelete.count > 1
            ? "Are you sure you want to permanently delete \(assetsToDelete.count) items?"
            : "Are you sure you want to permanently delete \"\(assetsToDelete.first?.title ?? "")\"?"
    }

    // MARK: - Custom Context Menu

    /// Full-window layer for a right-click menu: an invisible backdrop that
    /// closes the menu on any click (no dimming — like a native menu), and the
    /// menu itself opening at the pointer.
    private func menuLayer<Menu: View>(
        at point: CGPoint,
        above: Bool = false,
        dismiss: @escaping () -> Void,
        @ViewBuilder menu: @escaping (_ submenuOnLeft: Bool) -> Menu
    ) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }
                    .onRightClick(in: .local) { _ in dismiss() }

                MenuAnchorLayout(point: point, above: above) {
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
                onTrash: { trashFromMenu(target.asset) },
                onRestore: { restoreAsset(target.asset) },
                onDeletePermanently: {
                    confirmDelete([target.asset])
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
        TrashCleaner.noteRestored(asset.id)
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

// MARK: - Selection and keyboard (LibrarySelection.swift)

extension GalleryGridView {
    /// A card grid is on screen (the library, or an open collection).
    private var showsGrid: Bool {
        selectedTab == .library || (selectedTab == .collections && openCollection != nil)
    }

    /// The grid on screen shows the trash.
    private var showsTrash: Bool { isTrashView && selectedTab == .library }

    /// The cards of the grid on screen, in its order.
    private var gridAssets: [AssetItem] {
        guard showsGrid else { return [] }
        return selectedTab == .library ? filteredAssets : openCollectionAssets
    }

    private var selectedAssets: [AssetItem] {
        let ids = selection.ids
        return gridAssets.filter { ids.contains($0.id) }
    }

    /// Something covers the grid: its keys belong to that.
    private var gridIsCovered: Bool {
        selectedAsset != nil || openBoard != nil || showSettings || showViewPanel
            || showAddMenu || showLibraryMenu || contextTarget != nil || cardMenu != nil
            || selectionMenu != nil || renameTarget != nil || showDeleteConfirmation
            || showWebLinkSheet || showCodeSnippetSheet || showMCPServerSheet || showSkillSheet
            || showNewBoardSheet || showNewCollectionSheet || showShortcuts
            || designLanguageTarget != nil || pendingExport != nil
    }

    /// The selection's menu, its keyboard, and what ends a selection. Kept off
    /// the root's modifier chain (the compiler gives up on a longer one).
    @ViewBuilder
    private var selectionLayer: some View {
        let _ = (drag.onDrop = { dropped($0, on: $1) })
        if let target = selectionMenu {
            menuLayer(at: target.point, above: target.collectionsOnly, dismiss: { dismissSelectionMenu() }) { submenuOnLeft in
                SelectionMenuView(
                    assets: selectedAssets,
                    collections: collectionNames,
                    isTrash: showsTrash,
                    collectionsOnly: target.collectionsOnly,
                    submenuOnLeft: submenuOnLeft,
                    onCopy: { copySelection() },
                    onToggleCollection: { toggleCollection($0) },
                    onNewCollection: { addSelection(to: $0) },
                    onTrash: { trashSelection() },
                    onRestore: { restoreSelection() },
                    onDismiss: { dismissSelectionMenu() }
                )
            }
            .zIndex(12)
        }

        LibraryMenuSync(
            selection: selection,
            newTitle: selectedTab == .spaces ? "New Board…"
                : selectedTab == .collections && openCollection == nil ? "New Collection…" : "Add to Library…",
            isFree: !gridIsCovered,
            viewerOpen: selectedAsset != nil && !showShortcuts,
            canGoBack: selectedTab == .collections && openCollection != nil
        )

        LibraryKeys { handleLibraryKey($0) }
            .onReceive(NotificationCenter.default.publisher(for: .magpieCommand)) { note in
                if let command = note.object as? LibraryCommand { run(command) }
            }
            .onChange(of: selectedTab) { _, _ in selection.clear() }
            .onChange(of: openCollection) { _, _ in selection.clear() }
            .onChange(of: selectedCategory) { _, _ in selection.clear() }
            // The last card left: the empty state replaces the grid.
            .onChange(of: gridAssets.isEmpty) { _, empty in if empty { selection.clear() } }
            .onChange(of: selectedAsset?.id) { old, new in
                // Closed after ←/→ in the viewer: go on from the last card seen.
                if new == nil, let old, selection.ids.count == 1, selection.layout.indexByID[old] != nil {
                    selection.select(old)
                }
            }
    }

    private func dismissSelectionMenu() {
        withAnimation(MagpieTheme.menuMotion) { selectionMenu = nil }
    }

    /// A menu command (MagpieCommands.swift).
    private func run(_ command: LibraryCommand) {
        if command == .shortcuts {
            showViewPanel = false
            LibraryQuickLook.shared.close()
            showShortcuts.toggle()
            return
        }
        if command == .trash, let asset = selectedAsset {
            // Removed from the open viewer, not the grid: no dust.
            DustEffect.shared.discard()
            if isTrashView { confirmDelete([asset]) } else { moveAssetToTrash(asset) }
            return
        }
        if command == .paste {
            // Smart-paste whatever is on the clipboard straight into the library.
            AssetIngest.ingestPasteboard(.general, into: modelContext)
            return
        }
        guard !gridIsCovered else { return }
        switch command {
        case .newItem: runPrimaryAction()
        case .importFiles: isImporting = true
        case .webLink: showWebLinkSheet = true
        case .open: openFocused()
        case .preview: toggleQuickLook()
        case .trash: trashSelection()
        case .undo: undo.undoLast()
        case .copy: copySelection()
        case .selectAll: if showsGrid { selection.selectAll() }
        case .find: expandSearch()
        case .library: withAnimation(MagpieTheme.uiMotion) { selectedTab = .library }
        case .collections: withAnimation(MagpieTheme.uiMotion) { selectedTab = .collections }
        case .boards: withAnimation(MagpieTheme.uiMotion) { selectedTab = .spaces }
        case .back: withAnimation(MagpieTheme.uiMotion) { openCollection = nil }
        case .redo, .paste, .shortcuts: break
        }
    }

    /// The blue toolbar button, also ⌘N.
    private func runPrimaryAction() {
        if selectedTab == .collections && openCollection == nil {
            showNewCollectionSheet = true
        } else if selectedTab == .spaces {
            showNewBoardSheet = true
        } else if !isTrashView {
            withAnimation(MagpieTheme.menuMotion) { showAddMenu.toggle() }
        }
    }

    /// The keys shown in the right-click menu work while it is open.
    private func handleMenuKey(_ event: NSEvent, on asset: AssetItem) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let letter = event.characters(byApplyingModifiers: .command)?.lowercased()
        switch (event.keyCode, mods) {
        case (53, []):
            dismissContextMenu()
        case (36, []), (76, []):
            guard !isTrashView else { return false }
            dismissContextMenu()
            selectedAsset = asset
        case (51, .command), (117, .command):
            if isTrashView {
                dismissContextMenu()
                confirmDelete([asset])
            } else {
                trashFromMenu(asset)
            }
        case (_, .command) where letter == "c" && canCopyImage(asset) && !isTrashView:
            dismissContextMenu()
            copyImageToPasteboard(asset)
        default:
            return false
        }
        return true
    }

    /// Closes the menu at once: the card's dust plays right where it was, and
    /// must not tangle with a fading menu.
    private func trashFromMenu(_ asset: AssetItem) {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { contextTarget = nil }
        moveAssetToTrash(asset)
    }

    /// One key press in the library window or its Quick Look panel. Returns
    /// true when the key was used.
    private func handleLibraryKey(_ event: NSEvent) -> Bool {
        guard let window = event.window else { return false }
        let inPreview = window is QLPreviewPanel
        guard inPreview || window === selection.canvas?.window else { return false }
        // Typing (search, a name field) keeps its keys.
        if !inPreview, window.firstResponder is NSText { return false }

        if let target = contextTarget { return handleMenuKey(event, on: target.asset) }
        if event.keyCode == 53, showAddMenu || showLibraryMenu || cardMenu != nil {
            if showAddMenu { closeAddMenu() }
            if showLibraryMenu { closeLibraryMenu() }
            if cardMenu != nil { dismissCardMenu() }
            return true
        }

        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if selectionMenu != nil {
            // Esc closes the selection's menu; its other keys also act.
            if event.keyCode == 53, mods.isEmpty { dismissSelectionMenu(); return true }
            guard mods == .command else { return false }
            selectionMenu = nil
        }
        guard !gridIsCovered else { return false }

        if mods == .command {
            // The Latin letter of the key, whatever the keyboard layout.
            switch event.characters(byApplyingModifiers: .command)?.lowercased() {
            case "z" where undo.canUndo:
                undo.undoLast()
                return true
            case "a" where showsGrid && !inPreview:
                selection.selectAll()
                return true
            case "c" where showsGrid && !selection.isEmpty:
                copySelection()
                return true
            default: break
            }
            if event.keyCode == 51 || event.keyCode == 117, showsGrid, !selection.isEmpty {
                if !event.isARepeat { trashSelection() }
                return true
            }
            return false
        }

        guard showsGrid else { return false }
        if let direction = arrow(event.keyCode), mods.isEmpty || mods == .shift {
            // Quick Look pages through several previewed cards itself.
            if inPreview, selection.ids.count > 1 { return false }
            selection.move(direction, extend: mods == .shift && !inPreview)
            LibraryQuickLook.shared.show(selectedAssets)
            return true
        }
        guard mods.isEmpty else { return false }
        switch event.keyCode {
        case 49: // Space
            if !event.isARepeat { toggleQuickLook() }
            return true
        case 36, 76: // Return, Enter
            guard !inPreview, !selection.isEmpty else { return false }
            openFocused()
            return true
        case 53: // Esc
            guard !inPreview, !selection.isEmpty else { return false }
            selection.clear()
            return true
        default:
            return false
        }
    }

    private func arrow(_ keyCode: UInt16) -> LibrarySelection.Direction? {
        switch keyCode {
        case 123: return .left
        case 124: return .right
        case 125: return .down
        case 126: return .up
        default: return nil
        }
    }

    private func toggleQuickLook() {
        let preview = LibraryQuickLook.shared
        if preview.isOpen { preview.close(); return }
        // Nothing selected: the card under the pointer.
        if selection.isEmpty {
            guard let hovered = hoveredCard.asset, gridAssets.contains(where: { $0 === hovered }) else { return }
            selection.select(hovered.id)
        }
        preview.open(selectedAssets, from: selection.canvas)
    }

    private func openFocused() {
        let assets = selectedAssets
        guard let asset = assets.first(where: { $0.id == selection.focus }) ?? assets.first else { return }
        LibraryQuickLook.shared.close()
        selectedAsset = asset
    }

    private func copySelection() {
        let assets = selectedAssets
        guard let first = assets.first else { return }
        if assets.count == 1, canCopyImage(first) {
            copyImageToPasteboard(first)
        } else {
            // Files for media, the address for links.
            let objects: [NSPasteboardWriting] = assets.compactMap { asset in
                if asset.assetType == .webLink { return asset.sourceURL as NSString }
                guard !asset.relativeFilePath.isEmpty else { return asset.codeContent as NSString? }
                return FileManagerHelper.absolutePath(for: asset.relativeFilePath) as NSURL
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(objects)
        }
        undo.note(assets.count == 1 ? "Copied" : "Copied \(assets.count) items")
    }

    private func trashSelection() {
        let assets = selectedAssets
        guard !assets.isEmpty else { return }
        if showsTrash {
            LibraryQuickLook.shared.close()
            confirmDelete(assets)
            return
        }
        // One card: go on to the next, so several can be sorted out in a row.
        let next = assets.count == 1 ? selection.successor(of: assets[0].id) : nil
        trash(assets)
        if let next { selection.select(next) } else { selection.clear() }
        LibraryQuickLook.shared.show(selectedAssets)
    }

    /// Moves to the trash and offers ⌘Z.
    private func trash(_ assets: [AssetItem]) {
        for asset in assets {
            asset.isTrash = true
            TrashCleaner.noteTrashed(asset.id)
        }
        undo.note(assets.count == 1 ? "Moved to Trash" : "\(assets.count) items moved to Trash") {
            for asset in assets where asset.modelContext != nil && !asset.isDeleted {
                asset.isTrash = false
                TrashCleaner.noteRestored(asset.id)
            }
        }
    }

    private func restoreSelection() {
        let assets = selectedAssets
        guard !assets.isEmpty else { return }
        assets.forEach(restoreAsset)
        selection.clear()
        undo.note(assets.count == 1 ? "Restored" : "\(assets.count) items restored") {
            for asset in assets where asset.modelContext != nil && !asset.isDeleted {
                asset.isTrash = true
                TrashCleaner.noteTrashed(asset.id)
            }
        }
    }

    private func toggleCollection(_ name: String) {
        let assets = selectedAssets
        guard !assets.isEmpty else { return }
        if assets.allSatisfy({ $0.inCollection(name) }) {
            changeCollections(of: assets, notice: "Removed from \(name)") { $0.removeFromCollection(name) }
        } else {
            addSelection(to: name)
        }
    }

    private func addSelection(to name: String) {
        add(selectedAssets, to: name)
    }

    /// Collections offered while cards are dragged: the newest first.
    private var dropCollections: [String] {
        let saved = activeCollections.map(\.name)
        let known = Set(saved)
        return (saved + collectionNames.filter { !known.contains($0) }).filter { $0 != openCollection }
    }

    private func dropped(_ assets: [AssetItem], on target: LibraryDrag.Target) {
        switch target {
        case .collection(let name):
            add(assets, to: name)
        case .newCollection:
            assetsForNewCollection = assets
            showNewCollectionSheet = true
        case .more:
            break
        }
    }

    private func add(_ assets: [AssetItem], to name: String) {
        guard !assets.isEmpty else { return }
        if assets.allSatisfy({ $0.inCollection(name) }) {
            undo.note("Already in \(name)")
            return
        }
        createCollectionEntity(name)
        changeCollections(of: assets, notice: "Added to \(name)") { $0.addToCollection(name) }
    }

    private func changeCollections(of assets: [AssetItem], notice: String, _ change: (AssetItem) -> Void) {
        let before = assets.map { ($0, $0.collectionNames) }
        assets.forEach(change)
        try? modelContext.save()    // autosave can take 10+ s
        undo.note(notice) {
            for (asset, names) in before where asset.modelContext != nil && !asset.isDeleted {
                asset.setCollections(names)
            }
            try? modelContext.save()
        }
    }
}

/// The one bar at the bottom: the dock, the selection's actions, or during a
/// drag the collections to drop on. A view of its own so only it re-renders
/// when the selection changes.
private struct BottomBar<Dock: View, DropBar: View, Actions: View>: View {
    let selection: LibrarySelection
    let drag: LibraryDrag
    @ViewBuilder let dock: () -> Dock
    @ViewBuilder let dropBar: () -> DropBar
    @ViewBuilder let actions: (Int) -> Actions

    var body: some View {
        let count = selection.ids.count
        ZStack {
            if drag.isActive {
                dropBar().transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if count == 0 {
                dock().transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else {
                actions(count).transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(MagpieTheme.uiMotion, value: count == 0)
        .animation(MagpieTheme.uiMotion, value: drag.isActive)
    }
}

// MARK: - Color Filter Swatch

/// The toolbar search field. Owns the text being typed, so a keystroke
/// re-renders only this field; the gallery sees the committed `query`, applied
/// ~150 ms after typing pauses (clearing applies immediately).
struct GallerySearchField: View {
    @Binding var query: String
    /// Its own focus state: the field lives in macOS's toolbar, and a focus
    /// binding from the gallery does not reach in there (⌘F did nothing).
    @FocusState private var isFocused: Bool

    @State private var text: String
    @State private var isHovered = false
    /// Watches clicks while the field is focused, to drop focus on a click
    /// anywhere else (SwiftUI on macOS keeps a text field focused otherwise).
    @State private var clickMonitor: Any?
    @Environment(\.colorScheme) private var colorScheme

    init(query: Binding<String>) {
        _query = query
        // Start from the committed query: when a narrow window hides the field
        // and it comes back, it shows the search that is still applied.
        _text = State(initialValue: query.wrappedValue)
    }

    var body: some View {
        let focused = isFocused
        let dark = colorScheme == .dark
        let ink = dark ? Color.white.opacity(0.55) : Color(red: 110/255, green: 110/255, blue: 116/255)

        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(focused ? Color.primary.opacity(0.8) : ink)

            TextField("", text: $text, prompt: Text("Search").foregroundStyle(ink))
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .focused($isFocused)
                .onKeyPress(.escape) {
                    text = ""
                    leaveField()
                    return .handled
                }
                // Return: keep the search, the arrow keys go to the results.
                .onKeyPress(.return) {
                    leaveField()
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
        .frame(width: focused || !text.isEmpty ? 236 : 184, height: 28)
        .contentShape(Capsule())
        .onTapGesture { isFocused = true }
        // Aqua search well: inset white capsule, blue glow while focused.
        .aquaSearchField(focused: focused)
        .onHover { isHovered = $0 }
        .onChange(of: focused) { _, isNowFocused in
            if isNowFocused { startClickMonitor() } else { stopClickMonitor() }
        }
        .onDisappear { stopClickMonitor() }
        .onReceive(NotificationCenter.default.publisher(for: .magpieFocusSearch)) { _ in
            // Setting the focus state is ignored inside macOS's toolbar.
            if !focusFieldInToolbar() { isFocused = true }
        }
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
    /// Gives the keyboard back to the grid (the focus state alone does not,
    /// inside the toolbar).
    fileprivate func leaveField() {
        isFocused = false
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// Gives the keyboard to the text field in the window's toolbar.
    fileprivate func focusFieldInToolbar() -> Bool {
        func field(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let found = field(in: sub) { return found } }
            return nil
        }
        guard let window = NSApp.keyWindow, let items = window.toolbar?.items else { return false }
        for item in items {
            if let view = item.view, let field = field(in: view) { return window.makeFirstResponder(field) }
        }
        return false
    }

    /// A click that doesn't land in a text field ends the search editing.
    /// The click itself still goes through (cards, buttons… keep working).
    fileprivate func startClickMonitor() {
        guard clickMonitor == nil else { return }
        let focus = $isFocused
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

    var body: some View {
        AquaSegmented(
            labels: options.map(label),
            selectedIndex: options.firstIndex(of: selection),
            height: 26,
            fill: true,
            fontSize: 11.5
        ) { onSelect(options[$0]) }
    }
}

struct ColorFilterSwatch: View {
    let base: BaseColor
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            AquaBead(color: base.swatch, size: 18)
                .padding(3)
                .overlay(
                    // Selection ring with a small gap around the bead (neutral).
                    Circle()
                        .strokeBorder(Color.primary.opacity(isActive ? 0.6 : 0), lineWidth: 1.5)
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

// MARK: - Scroll edge fades

/// Fixed fades on a scroll view's top and bottom edges. The top one sits
/// right under the toolbar and is always on (not switched on by scrolling):
/// at rest the content's top padding fills it, so nothing looks faded; while
/// scrolling, cards dissolve into the toolbar instead of being cut off. The
/// bottom one lets cards dissolve behind the floating navigation dock. The
/// gradient mask is composited on the GPU, so it adds no per-card work.
struct ScrollEdgeFade: ViewModifier {
    /// Content inside a faded scroll view starts this far down.
    static let topHeight: CGFloat = 28
    static let bottomHeight: CGFloat = 96

    /// smoothstep(t) = t²(3 − 2t), sampled at 9 points, so the fade has no
    /// visible start or end line.
    private static let easedStops: [Gradient.Stop] = (0...8).map { i in
        let t = Double(i) / 8
        return .init(color: .black.opacity(t * t * (3 - 2 * t)), location: CGFloat(t))
    }

    func body(content: Content) -> some View {
        // Turned off for now (owner's decision). To bring the fades back,
        // uncomment the block and delete the `content.clipped()` line. The
        // clip stays: without it cards show through the transparent toolbar.
        content.clipped()
        // content.mask {
        //     VStack(spacing: 0) {
        //         LinearGradient(stops: Self.easedStops, startPoint: .top, endPoint: .bottom)
        //             .frame(height: Self.topHeight)
        //         Rectangle()
        //         LinearGradient(stops: Self.easedStops, startPoint: .bottom, endPoint: .top)
        //             .frame(height: Self.bottomHeight)
        //     }
        // }
    }
}

extension View {
    func scrollEdgeFade() -> some View {
        modifier(ScrollEdgeFade())
    }
}

// MARK: - Leopard segmented control (dock)

/// The navigation dock as a Mac OS X Leopard textured segmented control:
/// one glossy capsule split into equal segments by etched dividers; the
/// selected segment is pressed in (`LeopardPressedFill`) and slides between
/// segments. Labels are engraved: a 1 px light
/// line under dark text, a 1 px dark line over light text.
/// Light theme = silver track, dark theme = graphite track.
private struct LeopardSegmented: View {
    let tabs: [MainTab]
    let selection: MainTab
    let onSelect: (MainTab) -> Void

    @Environment(\.colorScheme) private var colorScheme

    static let segmentWidth: CGFloat = 132
    static let dividerWidth: CGFloat = 2
    static let height = LeopardCapsule.height

    var body: some View {
        let dark = colorScheme == .dark
        let selected = tabs.firstIndex(of: selection) ?? 0
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                if index > 0 {
                    // Dividers touching the pressed segment are hidden: its own
                    // dark edges take their place.
                    LeopardDivider()
                        .opacity(index == selected || index - 1 == selected ? 0 : 1)
                }
                LeopardSegment(
                    tab: tab,
                    shortcut: index + 1,
                    isSelected: tab == selection
                ) { onSelect(tab) }
            }
        }
        .frame(height: Self.height)
        .background(alignment: .leading) {
            // One pressed fill for the whole control, slid by offset: it
            // covers its segment plus the 2 pt dividers on either side (the
            // capsule clips the overhang at the ends).
            LeopardPressedFill(dark: dark)
                .frame(width: Self.segmentWidth + 2 * Self.dividerWidth)
                .offset(x: CGFloat(selected) * (Self.segmentWidth + Self.dividerWidth) - Self.dividerWidth)
        }
        // The pressed segment is a plain rectangle; the track's capsule
        // rounds it at the ends.
        .modifier(LeopardCapsule())
    }
}

/// The glossy capsule of the dock (and of the selection bar that replaces it).
struct LeopardCapsule: ViewModifier {
    static let height: CGFloat = 34
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        content
        .background { track(dark) }
        .clipShape(Capsule(style: .continuous))
        .overlay(
            // Glossy top edge.
            Capsule(style: .continuous)
                .inset(by: 1)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(dark ? 0.14 : 0.9), Color.white.opacity(0)],
                        startPoint: .top, endPoint: .center
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.black.opacity(dark ? 0.65 : 0.32), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .elevation(.mid)
    }

    /// Silver (light) / graphite (dark) gloss with a soft split at the middle.
    private func track(_ dark: Bool) -> some View {
        let w: [Double] = dark ? [0.30, 0.245, 0.205, 0.17] : [0.99, 0.94, 0.885, 0.84]
        return LinearGradient(
            stops: [
                .init(color: Color(white: w[0]), location: 0),
                .init(color: Color(white: w[1]), location: 0.48),
                .init(color: Color(white: w[2]), location: 0.52),
                .init(color: Color(white: w[3]), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
    }

}

/// Etched divider: a dark line with a light one beside it.
struct LeopardDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        HStack(spacing: 0) {
            Rectangle().fill(Color.black.opacity(dark ? 0.55 : 0.22))
            Rectangle().fill(Color.white.opacity(dark ? 0.06 : 0.55))
        }
        .frame(width: LeopardSegmented.dividerWidth)
        .padding(.vertical, 1)
    }
}

private struct LeopardSegment: View {
    let tab: MainTab
    let shortcut: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var icon: String {
        switch tab {
        case .library: return "books.vertical"
        case .collections: return "folder"
        case .spaces: return "rectangle.3.group"
        }
    }

    var body: some View {
        let dark = colorScheme == .dark
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: isSelected ? icon + ".fill" : icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(tab.rawValue)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(labelColor(dark))
            // Engraved label (1 px highlight, part of the Aqua control look).
            .shadow(color: engraveColor(dark), radius: 0, y: engraveOffset(dark))
            .frame(width: LeopardSegmented.segmentWidth, height: LeopardSegmented.height)
            .background {
                if !isSelected && isHovered {
                    Rectangle().fill(Color.white.opacity(dark ? 0.05 : 0.22))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(LeopardPressStyle())
        .onHover { isHovered = $0 }
        .animation(MagpieTheme.microMotion, value: isHovered)
        .help("\(tab.rawValue)  ⌘\(shortcut)")
    }

    private func labelColor(_ dark: Bool) -> Color {
        if isSelected { return Color.white.opacity(0.96) }
        return dark ? Color.white.opacity(0.78) : Color(white: 0.2)
    }

    /// Light text gets a dark line above it; dark text a light line below.
    private func engraveColor(_ dark: Bool) -> Color {
        if isSelected || dark { return Color.black.opacity(0.55) }
        return Color.white.opacity(0.85)
    }

    private func engraveOffset(_ dark: Bool) -> CGFloat {
        isSelected || dark ? -1 : 1
    }
}

/// The pressed-in segment: dark graphite, darker at the top, with an inner
/// top shadow and hard dark edges where it meets the track.
struct LeopardPressedFill: View {
    let dark: Bool

    var body: some View {
        Rectangle()
            .fill(LinearGradient(
                colors: [Color(white: dark ? 0.06 : 0.34), Color(white: dark ? 0.13 : 0.50)],
                startPoint: .top, endPoint: .bottom
            ))
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [Color.black.opacity(dark ? 0.5 : 0.35), Color.black.opacity(0)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 6)
            }
            .overlay {
                HStack {
                    Rectangle().frame(width: 1)
                    Spacer(minLength: 0)
                    Rectangle().frame(width: 1)
                }
                .foregroundStyle(Color.black.opacity(dark ? 0.6 : 0.3))
            }
    }
}

/// Darkens a segment while the mouse is held down, like a real Aqua control.
struct LeopardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(Rectangle().fill(Color.black.opacity(configuration.isPressed ? 0.12 : 0)))
    }
}

/// How far an opening board has got (see `GalleryGridView.stageBoard`).
private enum BoardStage: Int, Comparable {
    case closed, canvas, toolbar, content

    static func < (a: BoardStage, b: BoardStage) -> Bool { a.rawValue < b.rawValue }
}

/// The empty canvas below the toolbar band. A view of its own, so a change of
/// the toolbar's height re-renders only this and not the whole gallery.
private struct BoardBackdrop: View {
    var body: some View {
        MagpieTheme.viewerBackground
            .padding(.top, WindowChrome.shared.toolbarHeight)
            .ignoresSafeArea()
    }
}
