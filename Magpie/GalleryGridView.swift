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

/// Posted by the app menu ("Settings…", "About Magpie"); `object` is the
/// `SettingsTab` to open on.
extension Notification.Name {
    static let magpieOpenSettings = Notification.Name("magpieOpenSettings")
}

/// Holds the card under the pointer for the shared right-click catcher.
final class HoveredCard {
    var asset: AssetItem?
}

/// The asset whose right-click menu is open, plus where the pointer was
/// (in the gallery coordinate space) — the menu opens there.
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

/// A collection card whose right-click menu is open.
enum CardMenuTarget {
    case collection(name: String, point: CGPoint)
    /// Under the export button of an open collection; the point is its corner.
    case export(name: String, point: CGPoint)
    /// The collections of the asset in the viewer.
    case membership(AssetItem, point: CGPoint)

    var point: CGPoint {
        switch self {
        case .collection(_, let point), .export(_, let point), .membership(_, let point): return point
        }
    }
}

/// The collection waiting for an emoji, and where its menu was open.
struct EmojiTarget {
    let name: String
    let point: CGPoint
}

/// The panel standing above the bottom menu.
private enum BottomPanel {
    case view, add
    /// While a new collection is being named.
    case emoji
}

/// An object, so that only the views that read it follow it.
@Observable
private final class BottomPanelState {
    var open: BottomPanel?
}

/// Content that follows what it reads by itself, without its parent.
private struct Observing<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// Dropped on "New": goes in once the collection has a name.
private struct NewCollectionContents {
    var assets: [AssetItem] = []
    var files: [URL] = []
}

/// Not observed: only read when the collection is deleted.
private final class CardPlace {
    var frame: CGRect?
}

struct GalleryGridView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.displayScale) private var displayScale
    let assets: [AssetItem]
    /// Open in the viewer. Paging must not re-filter the library in ContentView.
    @State private var selectedAsset: AssetItem?

    // State only this screen uses lives here, not in ContentView: a change to it
    // then re-renders the gallery alone instead of the whole window (which also
    // re-filters every asset of every library).
    @State private var options = LibraryViewOptions()
    @State private var search = LibrarySearch()
    /// Follows the scroll of the page on screen (never read here).
    @State private var pageScroll = PageScrollState()
    private let columns = GridColumns.shared
    @State private var isImporting = false

    @State private var selectedTab: MainTab = .library
    /// Its `tab` is read only by the bottom layer: `body` need not follow it.
    @State private var settings = SettingsState()
    private var showSettings: Bool { settings.isOpen }
    /// The view panel or the add menu, above the bottom menu.
    @State private var panelState = BottomPanelState()
    /// Do NOT read it in `body`, only in `bottomLayer` and in closures: every
    /// open and close would lay out the whole library again (a lost frame).
    private var openPanel: BottomPanel? {
        get { panelState.open }
        nonmutating set { panelState.open = newValue }
    }
    /// The bottom menu asks for an address or a name.
    @State private var creating: CreateKind?
    /// Of the collection being named.
    @State private var newEmoji: String?
    /// "Delete …?" or "Rename …", waiting for an answer.
    private var question: Question? {
        get { dialogs.question }
        nonmutating set { present { dialogs.question = newValue } }
    }
    /// What stands on the bottom menu, the settings apart.
    @State private var dialogs = MenuDialogs()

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
    @State private var contentsOfNewCollection = NewCollectionContents()
    /// ⌘K: the list of keys and gestures.
    @State private var showShortcuts = false
    /// Right-click menu of a collection card.
    @State private var cardMenu: CardMenuTarget?
    @State private var emojiTarget: EmojiTarget?

    @State private var isInspectorOpen = false
    /// Deleted in the viewer, while its dust is in the air.
    @State private var leavingSave: LeavingSave?
    @State private var variations = VariationMaker()
    @State private var cutout = CutoutSession()
    /// The viewer was opened from the one selected card.
    @State private var viewerFollowsSelection = false
    @Query(sort: \AssetCollection.dateAdded, order: .reverse) private var savedCollections: [AssetCollection]

    // Libraries the user can switch between (view panel, Settings). The active
    // one is mirrored in AppStorage so model code can read it too.
    @Query(sort: \Library.dateCreated) private var libraries: [Library]
    @AppStorage("activeLibraryID") private var activeLibraryIDString: String = ""
    /// When set, the Collections tab shows this collection's contents in-place
    /// (a dedicated browse screen) instead of the grid of collection folders.
    @State private var openCollection: String? = nil
    /// Type and color inside the open collection; the library's own are `options`.
    @State private var collectionOptions = LibraryViewOptions()
    /// Where the open search was started, to go back to when it closes.
    @State private var searchHome: SearchHome?
    /// The new collection coming into focus (BirthEffect).
    @State private var birth = CollectionBirth()
    /// The first launch (Welcome/). Here only `isOpen` may be read.
    @State private var welcome = Welcome()
    /// Where the card of the open collection menu lies on its page, for the dust.
    @State private var menuPlace = CardPlace()
    /// The collection being deleted.
    @State private var leaving: String?
    /// Saves going into a new collection while the library stays open.
    @State private var lens = GlassLens()
    // The light wave (WaveEffect/) is kept but not in use: the glass lens took its place.
    // To bring it back, swap the commented lines below for those of the lens.
    // @State private var wave = LightWave()

    // A collection export awaiting its dialog (set from the export menus).
    @State private var designLanguages = DesignLanguageMaker()

    /// Memoized filter/sort, masonry split and collection groups (see
    /// GalleryDerivedCache). Not observable: it never triggers an update.
    @State private var derived = GalleryDerivedCache()

    private var isTrashView: Bool { options.category == .trash }

    // MARK: - Active library

    private var activeLibraryID: UUID? { UUID(uuidString: activeLibraryIDString) }

    /// Collections belonging to the active library (before seeding, when no id is
    /// set, fall back to all so nothing disappears).
    private var activeCollections: [AssetCollection] {
        guard let id = activeLibraryID else { return savedCollections }
        return savedCollections.filter { $0.libraryID == id }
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

    /// Live assets belonging to `name`, newest first.
    private func assets(inCollection name: String) -> [AssetItem] {
        groups.items(in: name)
    }

    /// Assets of the collection currently open in the Collections tab that match
    /// the search and filters.
    private var openCollectionAssets: [AssetItem] {
        guard let name = openCollection else { return [] }
        let all = assets(inCollection: name)
        guard collectionOptions.isFiltered || collectionOptions.sort != .mostRecent || !search.trimmedQuery.isEmpty else { return all }
        return filter(all, with: collectionOptions, query: search.trimmedQuery, collection: name)
    }

    private var filteredAssets: [AssetItem] {
        // Inside a collection the search is the collection's.
        filter(assets, with: options, query: openCollection == nil ? search.trimmedQuery : "", collection: nil)
    }

    private func filter(_ list: [AssetItem], with options: LibraryViewOptions, query: String, collection: String?) -> [AssetItem] {
        // Fingerprint only what this filter + sort actually reads (see
        // GalleryDerivedCache.Fields for why that matters).
        var fields: GalleryDerivedCache.Fields = .base
        if !query.isEmpty { fields.formUnion([.title, .text]) }
        if options.sort == .nameAZ || options.sort == .nameZA { fields.insert(.title) }
        if options.color != nil { fields.insert(.colors) }

        let key = GalleryDerivedCache.FilterKey(
            signature: derived.signature(of: assets, fields: fields),
            options: options,
            query: query,
            collection: collection
        )
        return derived.filtered(key) { options.apply(to: list, matching: query) }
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
            ViewerStageBackdrop(path: selectedAsset?.relativeFilePath, isInspectorOpen: isInspectorOpen)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            pages(visibleAssets)
                .modifier(WelcomeLift(welcome: welcome))
                // Cards run to the top edge of the window.
                .ignoresSafeArea(.container, edges: .top)
                // The viewer is see-through (its background lies below): once
                // the cards have left, nothing of the library may show or take
                // clicks. Back at once on close, for the cards flying in.
                .animation(libraryHideAnimation) { $0.opacity(selectedAsset == nil ? 1 : 0) }
                .allowsHitTesting(selectedAsset == nil)

            // The viewer's open/close animation is scoped to this container:
            // a window-wide implicit animation (it used to sit on ContentView)
            // also animated whatever the library changed in that transaction,
            // and the window ran at 30 fps for the whole close (measured).
            ZStack {
                if selectedAsset != nil {
                    AssetDetailView(
                        pages: viewerPages(visibleAssets),
                        showInspector: isInspectorOpen,
                        takesKeys: cardMenu == nil && !showShortcuts && !showSettings && question == nil,
                        onOpen: { selectedAsset = $0 },
                        onInspector: { toggleInspector() },
                        variations: variations,
                        cutout: cutout,
                        onCutout: { startCutout() },
                        onCollections: { point in
                            guard let asset = selectedAsset else { return }
                            withAnimation(MagpieTheme.menuMotion) { cardMenu = .membership(asset, point: point) }
                        }
                    )
                    // Fade only: a SwiftUI scale transition re-rendered the whole
                    // viewer on every frame (~400 ms of dropped frames per open,
                    // measured). The image itself flies with Core Animation.
                    .transition(viewerTransition)
                }
            }
            .animation(MagpieTheme.overlayMotion, value: selectedAsset != nil)

            DustOverlay()
                .ignoresSafeArea()
                .allowsHitTesting(false)

            if welcome.isOpen {
                WelcomeView(welcome: welcome, assets: assets, onChoose: { isImporting = true },
                            onSamples: { importFiles($0, to: nil) }, onImportLibrary: { LibraryArchive.chooseAndImport(into: modelContext) })
                    .transition(.opacity)
            }

            // One menu for the pages and the viewer.
            Observing { bottomLayer(visibleAssets) }

            // Right-click menu of a card
            if let target = contextTarget {
                contextMenuOverlay(target)
                    // Without it the menu fades out behind the cards.
                    .zIndex(12)
            }

            // A collection gets another emoji, picked where its menu was.
            if let target = emojiTarget {
                menuLayer(at: target.point, dismiss: { closeEmojiPanel() }) { _ in
                    EmojiPanel(onPick: { setEmoji($0, of: target.name); closeEmojiPanel() }, onClose: { closeEmojiPanel() })
                }
                .zIndex(12)
            }

            // Right-click menu of a collection card.
            if let target = cardMenu {
                cardMenuOverlay(target)
                    .zIndex(12)
            }

            selectionLayer

        }
        .coordinateSpace(name: "gallerySpace")
        .emptyWindowToolbar()
        // Every opening starts with the inspector closed: reset on the way out,
        // so it never flashes open on the way in.
        .onChange(of: selectedAsset?.id) { _, id in
            if let leavingSave, leavingSave.asset.id != id { finishLeaving() }
        }
        .onChange(of: selectedAsset == nil) { _, isClosed in
            if isClosed { isInspectorOpen = false }
        }
        // The page of all collections has no cards to show: the library does.
        .onChange(of: search.trimmedQuery.isEmpty) { _, isEmpty in
            if !isEmpty, selectedTab != .library, openCollection == nil { searchEverywhere() }
        }
        .focusEffectDisabled()
        .onDrop(of: WindowDrop.types, delegate: WindowDrop(
            drag: drag, home: currentCollection.map { .collection($0) } ?? .library,
            onDrop: { dropped($0, on: $1) }))
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: AppFeatures.textAssets ? [.image, .movie, .text, .sourceCode, .json] : [.image, .movie],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result: result)
        }
        .windowSheet(isPresented: $showShortcuts) { ShortcutsSheet() }
        .windowSheet(item: openGuide) { (session: DesignLanguageSession) in
            DesignLanguageSheet(session: session)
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
            runDebugHook(visibleAssets)
            #endif
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { DustRenderer.warmUp() }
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
        .onChange(of: options.category) { _, _ in
            selectedAsset = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .magpieOpenSettings)) { note in
            openSettings(on: note.object as? SettingsTab ?? .general)
        }
    }

    // MARK: - Pages

    private func pages(_ visibleAssets: [AssetItem]) -> some View {
        ZStack {
            switch selectedTab {
            case .library:
                Group {
                    if visibleAssets.isEmpty {
                        libraryMessage
                    } else {
                        masonryGrid(visibleAssets) { EmptyView() }
                    }
                }
                .transition(Self.pageTransition)
            case .collections:
                Group {
                    if let name = openCollection {
                        collectionPage(name)
                    } else {
                        collectionsPage
                    }
                }
                .transition(Self.pageTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if selectedTab == .collections, openCollection == nil { BirthOverlay(birth: birth) }
            GlassLensOverlay(lens: lens)
            // LightWaveOverlay(wave: wave)
        }
        .overlay(alignment: .topLeading) {
            WindowButtonsPill(state: pageScroll, title: openCollection, emoji: openCollection.flatMap(emoji(of:)))
        }
    }

    #if DEBUG
    /// Kept out of `body`: with all of these in it the compiler gave up on it.
    private func runDebugHook(_ visibleAssets: [AssetItem]) {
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
        case "add": openPanel = .add
        case "shortcuts": showShortcuts = true
        case "emoji":
            for (name, emoji) in zip(collectionNames, ["🌱", "🌌", "✏️"]) { createCollectionEntity(name)?.emoji = emoji }
            selectedTab = .collections
        case "changeEmoji":
            selectedTab = .collections
            if let name = collectionNames.first { emojiTarget = EmojiTarget(name: name, point: CGPoint(x: 500, y: 300)) }
        case "saveLinkInCollection":
            show(.collections, collection: collectionNames.first)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { create(.webLink, "nodejs.org") }
        case "saveLinkUndo":
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { create(.webLink, "undo.invalid") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { run(.undo) }
        case "newCollection": selectedTab = .collections; startCreating(.collection)
        case "birth":
            // New collections one after another (BirthEffect), only in a test store.
            guard DebugSeed.storeDirectory != nil else { break }
            // Not at once: a fresh store's first library resets the tab.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { selectedTab = .collections }
            for (i, name) in ["Motion", "Icons"].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4 + Double(i) * 3) { create(.collection, name) }
            }
            // One made elsewhere: plays when the page is opened.
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                show(.library)
                addNewCollection("Zines")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 11) { show(.collections) }
        case "lens":
            // Saves into a new collection (GlassLens), only in a test store: as is, scrolled away, in Unsorted.
            guard DebugSeed.storeDirectory != nil else { break }
            for (i, name) in ["Motion", "Far", "Icons"].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4 + Double(i) * 4) {
                    if i == 2 { options.category = .unsorted }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        let ids = CardCanvasView.current?.debugVisibleIDs ?? []
                        let all = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
                        let picked: [AssetItem] = [1, 4, 6].compactMap { (n: Int) -> AssetItem? in
                            guard ids.indices.contains(n) else { return nil }
                            return all.first { $0.id == ids[n] }
                        }
                        if i == 1, let page = CardCanvasView.current?.enclosingScrollView {
                            page.contentView.scroll(to: CGPoint(x: 0, y: 900))
                            page.reflectScrolledClipView(page.contentView)
                        }
                        startCreating(.collection, contents: NewCollectionContents(assets: picked))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { create(.collection, name) }
                    }
                }
            }
        case "viewerDust":
            // Deleting in the viewer, twice, then the button in the selection's menu. Only in a test store.
            guard DebugSeed.storeDirectory != nil else { break }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { selectedAsset = visibleAssets[1] }
            for delay in [4.0, 7.0] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { run(.trash) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { selectedAsset = nil }
            DispatchQueue.main.asyncAfter(deadline: .now() + 11) { selection.select(visibleAssets[0].id) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { trashSelection() }
        case "dust":
            // A selection, then a collection deleted (DustEffect), only in a test store.
            guard DebugSeed.storeDirectory != nil else { break }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                selection.selectAll()
                // Not every card, so that some have to move.
                let ids = CardCanvasView.current?.debugVisibleIDs ?? []
                for n in [0, 5, 7] where n < ids.count { selection.click(ids[n], flags: .command) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { trashSelection() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { undo.undoLast(); show(.collections) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.5) {
                if let name = collectionNames.first { cardMenu = .collection(name: name, point: CGPoint(x: 330, y: 230)) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9.5) {
                guard case .collection(let name, _) = cardMenu else { return }
                dismissCardMenu()
                deleteCollection(name)
            }
            // Undo brings the collection back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 13) { undo.undoLast() }
        case "stretch":
            // The menu opening into its fields and closing again (MenuStretch).
            if UserDefaults.standard.bool(forKey: "debugOnCollections") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { show(.collections) }
            }
            for i in 0..<4 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(i) * 3) {
                    if i % 2 == 0 { openSearch() } else { startCreating(.collection) }
                    // The last two turn round halfway.
                    DispatchQueue.main.asyncAfter(deadline: .now() + (i < 2 ? 1.5 : 0.12)) { search.close(); stopCreating() }
                }
            }
        case "stretchWide":
            // The same for the settings and the selection, which SwiftUI stretches.
            for i in 0..<2 {
                let start = 3 + Double(i) * 6
                DispatchQueue.main.asyncAfter(deadline: .now() + start) { openSettings(on: .general) }
                DispatchQueue.main.asyncAfter(deadline: .now() + start + 1.5) { closeSettings() }
                DispatchQueue.main.asyncAfter(deadline: .now() + start + 3) { selection.selectAll() }
                DispatchQueue.main.asyncAfter(deadline: .now() + start + 4.5) { selection.clear() }
            }
        case "searchCheck":
            // Search scope, filters, paste and the collection's Delete, printed step by step; only in a test store.
            guard DebugSeed.storeDirectory != nil else { break }
            let name = "Typography"
            let board = NSPasteboard(name: .init("cumulus.searchCheck"))
            let steps: [(String, () -> Void)] = [
                ("collection open", { NSApp.activate(); show(.collections, collection: name) }),
                ("search in it", { openSearch(); search.query = "seed 1" }),
                ("with a type", { narrow { $0.type = .video } }),
                ("type off", { narrow { $0.type = nil } }),
                ("everything", { searchEverywhere(keepsFilters: true) }),
                ("closed: back in it", { search.close() }),
                ("two removed", { removeFromCollection(Array(openCollectionAssets.prefix(2))) }),
                ("undone", { undo.undoLast() }),
                ("from all collections", { show(.collections); openSearch(); search.query = "seed 2" }),
                ("closed: back there", { search.close() }),
                ("trash", { trash(Array(groups.live.prefix(3))); openLibrary(.trash) }),
                ("search in the trash", { openSearch(); search.query = "seed" }),
                ("closed: still the trash", { search.close() }),
                ("text pasted", { board.setText("two words"); paste(from: board) }),
                ("link pasted", { board.setText("https://www.example.invalid/some/page?utm=1"); paste(from: board) }),
                ("its site found", { openSearch(); search.query = "example.invalid/some" }),
                ("not by https", { search.query = "https" }),
                ("closed", { search.close() }),
                ("no picture", { importFiles([URL(fileURLWithPath: "/etc/hosts")], to: nil) }),
                ("collection renamed", { rename(name, to: "Type", emoji: nil) }),
                ("collection deleted", { deleteCollection("Type") }),
                ("undone twice", { undo.undoLast(); undo.undoLast() }),
                ("redone twice", { undo.redoLast(); undo.redoLast() }),
                ("undone twice again", { undo.undoLast(); undo.undoLast() }),
                ("unsorted", { openLibrary(.unsorted) }),
                ("menu bar listed", {
                    for menu in NSApp.mainMenu?.items ?? [] {
                        if let submenu = menu.submenu { submenu.delegate?.menuNeedsUpdate?(submenu) }
                        print("MENU \(menu.title): " + (menu.submenu?.items ?? [])
                            .map { "\($0.title)\($0.state == .on ? " ✓" : "")\($0.isEnabled ? "" : " (off)")" }.joined(separator: " | "))
                    }
                }),
                ("trash question", { run(.emptyTrash) }),
            ]
            for (i, step) in steps.enumerated() {
                let start = 3 + Double(i) * 1.6
                DispatchQueue.main.asyncAfter(deadline: .now() + start) { step.1() }
                DispatchQueue.main.asyncAfter(deadline: .now() + start + 1.3) {
                    let asked = question?.title ?? "-"
                    print("CHECK \(step.0): \(selectedTab.rawValue)/\(openCollection ?? "-") cards \(gridAssets.count)"
                        + " scope \(searchScope(withFilters: true) ?? "-") trash \(groups.trashed.count)"
                        + " collections \(storedCollections().map { "\($0.name) \(storedAssets(in: $0.name).count)" }.sorted())"
                        + " undo \(LibraryMenuState.shared.now.undoAction ?? "-") redo \(LibraryMenuState.shared.now.redoAction ?? "-")"
                        + " typing \(LibraryMenuState.shared.isEditingText)"
                        + " notice \(undo.notice?.text ?? "-") question \(asked)")
                }
            }
        case "escCheck":
            // Esc closes what is open on every page, with the cursor in no field; only in a test store.
            guard DebugSeed.storeDirectory != nil else { break }
            let point = CGPoint(x: 300, y: 200)
            let openers: [(String, () -> Void)] = [
                ("menu on Collections", { show(.collections); cardMenu = .collection(name: "Typography", point: point) }),
                ("emoji on Collections", { emojiTarget = EmojiTarget(name: "Typography", point: point) }),
                ("name field on Collections", { startCreating(.collection) }),
                ("search panel on Collections", { openSearch() }),
                ("no results in the library", { show(.library); openSearch(); search.query = "seed"; narrow { $0.type = .video } }),
                ("no results in a collection", { show(.collections, collection: "Typography"); openSearch(); search.query = "zzz" }),
                ("results in the library", { show(.library); openSearch(); search.query = "seed" }),
                ("add menu", { toggle(.add) }),
                ("card menu", { if let asset = groups.live.first { contextTarget = ContextTarget(asset: asset, point: point) } }),
                ("selection", { selection.selectAll() }),
            ]
            func open() -> Bool {
                openPanel != nil || cardMenu != nil || emojiTarget != nil || creating != nil || contextTarget != nil
                    || search.isOpen || !selection.isEmpty
            }
            for (i, opener) in openers.enumerated() {
                let start = 3 + Double(i) * 3
                DispatchQueue.main.asyncAfter(deadline: .now() + start) { opener.1() }
                DispatchQueue.main.asyncAfter(deadline: .now() + start + 1) {
                    let window = NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }
                    window?.makeFirstResponder(nil)
                    let was = open()
                    if let window, let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                              windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
                                                              charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53) {
                        NSApp.postEvent(esc, atStart: false)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        print("ESC \(opener.0): open \(was) → \(open()), \(selectedTab.rawValue)/\(openCollection ?? "-")")
                    }
                }
            }
        case "webLink": startCreating(.webLink)
        case "saveLink": DispatchQueue.main.asyncAfter(deadline: .now() + 2) { create(.webLink, UserDefaults.standard.string(forKey: "debugLink") ?? "example.com") }
        case "dropFiles": drag.beginFiles(count: 3, home: .library)
        case "trash": options.category = .trash
        case "collections": selectedTab = .collections
        case "inCollection": show(.collections, collection: collectionNames.first)
        case "search": openSearch()
        case "results": openSearch(); search.query = UserDefaults.standard.string(forKey: "debugQuery") ?? "a"
        case "filter": options.color = .blue
        case "selectOne": DispatchQueue.main.asyncAfter(deadline: .now() + 1) { selection.select(visibleAssets[1].id) }
        case "selectAll": DispatchQueue.main.asyncAfter(deadline: .now() + 1) { selection.selectAll() }
        case "notice": undo.note("Moved to Trash", isTrashing: true) {}
        case "settings": openSettings(on: .general)
        case "design": if let name = collectionNames.first { openDesignLanguage(of: name) }
        case "export":
            if let name = collectionNames.first {
                startExport(of: name, assets(inCollection: name), to: .claudeCode)
            }
        case "about": openSettings(on: .about)
        case "rename":
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if let name = collectionNames.first { askForName(ofCollection: name) }
            }
        case "askCollection":
            show(.collections)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if let name = collectionNames.first { confirmDelete(collection: name) }
            }
        case "askTrash": confirmDelete(Array(visibleAssets.prefix(4)))
        case "askSettings":
            openSettings(on: .libraries)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                settings.overlays.question = Question(title: "Delete Client work?", message: "A test: nothing is deleted.",
                                                      pictures: pictures(of: visibleAssets), confirm: "Delete") {}
            }
        case "columns":
            // Relayout test: 4 → 2 → 5 columns, one step every 1.5 s.
            for (i, n) in [2, 5, 3].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2 + Double(i) * 1.5) { setColumns(n) }
            }
        case "view": DispatchQueue.main.asyncAfter(deadline: .now() + 1) { openPanel = .view }
        case "detail": selectedAsset = visibleAssets.first { $0.assetType == .image } ?? visibleAssets.first
        case "inspector":
            selectedAsset = visibleAssets.first { $0.assetType == .image }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { isInspectorOpen = true }
        case "cutout":
            // Remove background, step by step, with real mouse events: sweep, color, a click on
            // the subject, brushing it back, save, edit. Only in a test store.
            guard DebugSeed.storeDirectory != nil else { break }
            selectedAsset = visibleAssets.first { $0.assetType == .image }
            let steps: [(Double, () -> Void)] = [
                (2, { startCutout() }), (5, { cutout.setBackground(.white) }), (7, { cutout.setBackground(.transparent); cutout.touchUp() }),
                (9, { cutout.stage?.debugDrag(from: CGPoint(x: 0.4, y: 0.2), to: CGPoint(x: 0.6, y: 0.8)) }),
                (12, { cutout.stage?.debugDrag(from: CGPoint(x: 0.45, y: 0.5), to: CGPoint(x: 0.45, y: 0.5)) }),
                (14, { cutout.setTool(.keep) }),
                (16, { cutout.stage?.debugDrag(from: CGPoint(x: 0.3, y: 0.5), to: CGPoint(x: 0.7, y: 0.5)) }),
                (18, { cutout.undoStroke(); cutout.undoStroke(); cutout.undoStroke() }), (20, { cutout.done() }),
                (22, { cutout.save() }), (26, { startCutout() }), (29, { cutout.setBackground(.black) }), (31, { cutout.save() }),
                (35, { undo.undoLast() }),
            ]
            for (delay, step) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: step) }
        case "videoHover":
            // The pointer resting on each video in turn, and leaving at the end (VideoPreview).
            let videos = visibleAssets.filter { $0.assetType == .video }.prefix(4).map(\.id)
            for (i, id) in (videos.map(Optional.some) + [nil]).enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(i) * 3) { CardCanvasView.current?.debugHover(id) }
            }
        case "hero":
            // Viewer transition (HeroTransition.swift): open and close a
            // few cards, 3 s apart. Add `-debugHeroSlow YES` to watch it.
            let images = visibleAssets.filter { [.image, .video].contains($0.assetType) }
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
        case "fullBench": Task { await runFullBench() }
        case "inspectorBench":
            let first = visibleAssets.first { $0.assetType == .image } ?? visibleAssets.first
            DetailBench.shared.runInspector(open: { selectedAsset = first }, close: { selectedAsset = nil })
        default: break
        }
    }
    #endif

    /// A fade only: with a 10 pt slide SwiftUI painted the arriving page again in
    /// every frame, and the change ran at ~20 fps (measured).
    private static let pageTransition = AnyTransition.opacity

    /// The one way to another page, so everything tied to the last one goes.
    private func show(_ tab: MainTab, collection: String? = nil) {
        withAnimation(MagpieTheme.uiMotion) {
            openPanel = nil
            creating = nil
            // Gone somewhere on purpose: closing the search doesn't lead back.
            searchHome = nil
            collectionOptions = .init()
            if tab != .library {
                search.close()
                // The trash is a place in the library, not a filter to come back to: left on,
                // a search started in a collection looked through the trash.
                if isTrashView { options.category = .all }
            }
            selectedTab = tab
            openCollection = collection
        }
    }

    // MARK: - Viewer

    private func viewerPages(_ visibleAssets: [AssetItem]) -> ViewerPages {
        ViewerPages(assets: openCollection != nil ? openCollectionAssets : visibleAssets, current: selectedAsset)
    }

    private func toggleInspector() {
        withAnimation(MagpieTheme.uiMotion) { isInspectorOpen.toggle() }
    }

    // MARK: - Library switcher

    private func switchLibrary(to library: Library) {
        guard library.id != activeLibraryID else { return }
        LibraryManager.setActive(library.id)
        // View-state reset is handled centrally by onChange(activeLibraryIDString)
        // so it runs no matter where the switch came from (the view panel or Settings).
    }

    /// Drop any view state tied to the library we're leaving.
    private func resetLibraryViewState() {
        options.clearFilters()
        search.close()
        selectedAsset = nil
        undo.reset()    // its changes belong to the library being left
        show(.library)
    }

    // MARK: - Bottom menu

    /// The menu, what stands above it (one panel, or a pill about what the page
    /// shows) and the notice with Undo.
    private func bottomLayer(_ visibleAssets: [AssetItem]) -> some View {
        let dialog = menuDialog
        let isWelcoming = welcome.isOpen && !welcome.isLeaving
        return ZStack(alignment: .bottom) {
            if !isWelcoming { FileDropScrim(drag: drag) }

            if let dialog {
                // The library stays bright: the sliders in the settings change it.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { close(dialog) }
                    .onRightClick(in: .local) { _ in close(dialog) }
                // The settings read Esc themselves: their pages use it too.
                if !showSettings {
                    Color.clear.frame(width: 0, height: 0).onEscapeKey {
                        guard !showShortcuts, !showSettings, let open = menuDialog else { return false }
                        close(open)
                        return true
                    }
                }
            } else if selectedAsset == nil, openPanel != nil || creating != nil || showsSearchPanel {
                // A click anywhere else closes the panel, and only that.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { closePanels() }
                    .onRightClick(in: .local) { _ in closePanels() }
            }

            VStack(spacing: FloatingMetrics.gap) {
                if let dialog {
                    dialogPanel(dialog)
                } else {
                    LibraryNotice(undo: undo, showsTrashKey: selectedAsset == nil,
                                  onShowTrash: showsTrash ? nil : { showTrashFromNotice() })
                    CutoutHint(session: cutout, undo: undo)
                }
                if dialog != nil {
                    // It stands where the panels do.
                } else if selectedAsset == nil, creating == nil || openPanel == .emoji { panel }
                BottomMenu(dialog: isWelcoming ? "welcome" : dialog?.id,
                           isViewing: selectedAsset != nil, creating: creating,
                           nextCreate: openPanel == .add ? .webLink : .collection,
                           newEmoji: newEmoji, placesLook: "places \(selectedTab) \(openCollection != nil) \(openPanel == .add)",
                           hasPanel: openPanel != nil || showsSearchPanel || dialog != nil, selection: selection, drag: drag, undo: undo, search: search) {
                    PlacesMenu(
                        tab: selectedTab,
                        onBack: openCollection == nil ? nil : { show(.collections) },
                        isAddMenuOpen: openPanel == .add,
                        addTitle: addTitle,
                        onTab: { tab in
                            if tab == .library, selectedTab == .library { toggle(.view) } else { show(tab) }
                        },
                        onSearch: { openSearch() },
                        onAdd: { runPrimaryAction() }
                    )
                } viewer: {
                    ViewerMenu(
                        pages: viewerPages(visibleAssets),
                        isInspectorOpen: isInspectorOpen,
                        cutout: cutout,
                        onCutout: { startCutout() },
                        onOpen: { selectedAsset = $0 },
                        onTrash: { run(.trash) },
                        onInspector: { toggleInspector() }
                    )
                } actions: { count in
                    SelectionActions(
                        count: count,
                        isTrash: showsTrash,
                        onClear: { selection.clear() },
                        onPreview: { toggleQuickLook() },
                        onOpen: { openFocused() },
                        onCollections: { frame in
                            withAnimation(MagpieTheme.menuMotion) {
                                selectionMenu = SelectionMenuTarget(
                                    point: CGPoint(x: frame.minX, y: frame.minY - FloatingMetrics.gap), collectionsOnly: true)
                            }
                        },
                        onRemove: currentCollection == nil ? nil : { removeFromCollection(selectedAssets) },
                        onCopy: { copySelection() },
                        onRestore: { restoreSelection() },
                        onTrash: { trashSelection() }
                    )
                } dropSpots: {
                    CollectionDropSpots(drag: drag, collections: dropCollections)
                } create: { kind, isBlank in
                    CreateField(kind: kind, takenNames: collectionNames.filter { $0 != kind.text }, emoji: isBlank ? .constant(nil) : $newEmoji,
                                isPickingEmoji: Binding { openPanel == .emoji } set: { openPanel = $0 ? .emoji : nil },
                                onCancel: { stopCreating() }, onCreate: { create(kind, $0, emoji: newEmoji) })
                } dialogMenu: {
                    if isWelcoming { WelcomeMenu(welcome: welcome) } else if let dialog { dialogMenu(dialog) }
                }
                .environment(\.searchResultCount, openCollection == nil ? visibleAssets.count : openCollectionAssets.count)
                // Nothing to choose while the name is being written.
                .opacity(isWelcoming && welcome.step == nil ? 0 : 1)
                .allowsHitTesting(!isWelcoming || welcome.step != nil)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, FloatingMetrics.bottomMargin)
            // Centred under the image, not under the inspector.
            .padding(.trailing, isInspectorOpen && dialog == nil ? InspectorView.columnWidth : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(MagpieTheme.uiMotion, value: showsSearchPanel)
    }

    /// Before anything is typed.
    private var showsSearchPanel: Bool { search.isOpen && search.trimmedQuery.isEmpty }

    @ViewBuilder
    private var panel: some View {
        if let openPanel {
            Group {
                switch openPanel {
                case .view:
                    ViewPanel(
                        options: $options,
                        onColumns: { setColumns($0) },
                        libraries: libraries,
                        activeLibraryID: activeLibraryID,
                        onLibrary: { switchLibrary(to: $0) },
                        onSettings: { openSettings(on: .general) }
                    )
                case .add:
                    AddMenuView(
                        // Comes after the row's action: `closePanels` would also
                        // close the address field that "Web link…" just opened.
                        onDismiss: { if openPanel == .add { toggle(.add) } },
                        onImport: { isImporting = true },
                        onWebLink: { startCreating(.webLink) },
                        onPaste: { run(.paste) }
                    )
                case .emoji:
                    EmojiPanel(onPick: { newEmoji = $0; toggle(.emoji) }, onClose: { toggle(.emoji) })
                }
            }
            .transition(Self.panelTransition)
        } else if showsSearchPanel {
            SearchPanel(
                search: search,
                assets: searchedAssets,
                scope: searchScope(withFilters: true),
                color: selectedTab == .library || openCollection != nil ? placeOptions.color : nil,
                onWiden: { searchEverywhere() },
                onType: { type in filter { $0.type = type } },
                onColor: { color in filter { $0.color = color } }
            )
            // Its numbers are counted once.
            .id(searchScope(withFilters: true) ?? "")
            .transition(Self.panelTransition)
        } else if search.isOpen {
            VStack(spacing: FloatingMetrics.gap) {
                let places = foundPlaces
                if !places.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(places) { place in
                            PlacePill(title: place.title, detail: place.detail, cover: place.cover, action: place.open)
                        }
                    }
                }
                SearchFilters(
                    scope: searchScope(withFilters: false),
                    options: placeOptions,
                    onWiden: { searchEverywhere(keepsFilters: true) },
                    onType: { type in narrow { $0.type = type } },
                    onColor: { color in narrow { $0.color = color } }
                )
            }
            .transition(Self.panelTransition)
        } else if selectedTab == .library, options.isFiltered, !isTrashView || !filteredAssets.isEmpty {
            FilterPill(title: options.filterTitle, count: filteredAssets.count,
                       onRestoreAll: isTrashView ? { restore(filteredAssets) } : nil,
                       // Only when all of the trash is in sight.
                       onEmpty: isTrashView && options.type == nil && options.color == nil ? { confirmEmptyTrash() } : nil) { clearFilters() }
            .transition(Self.panelTransition)
        } else if openCollection != nil, collectionOptions.isFiltered {
            FilterPill(title: collectionOptions.filterTitle, count: openCollectionAssets.count) { clearFilters() }
                .transition(Self.panelTransition)
        }
    }

    /// A fade only: the system's blur does not scale smoothly, it jumps between
    /// sizes, and the panel seemed to drop frames (measured on a recording).
    private static let panelTransition = AnyTransition.opacity

    private func toggle(_ panel: BottomPanel) {
        withAnimation(MagpieTheme.menuMotion) { openPanel = openPanel == panel ? nil : panel }
    }

    private func closePanels() {
        // Only the emoji panel: the name being typed stays.
        if openPanel == .emoji { return toggle(.emoji) }
        withAnimation(MagpieTheme.menuMotion) {
            openPanel = nil
            if showsSearchPanel { search.close() }
        }
        stopCreating()
    }

    private func openSearch() {
        selection.clear()
        withAnimation(MagpieTheme.menuMotion) { openPanel = nil }
        if !search.isOpen {
            searchHome = SearchHome(tab: selectedTab, collection: openCollection,
                                    options: options, collectionOptions: collectionOptions)
        }
        search.open()
    }

    private struct SearchHome {
        let tab: MainTab
        var collection: String?
        let options: LibraryViewOptions
        let collectionOptions: LibraryViewOptions
    }

    /// The search was closed: back to the page it was started on, as it was.
    private func leaveSearch() {
        guard let home = searchHome else { return }
        searchHome = nil
        let isSamePage = home.tab == selectedTab && home.collection == openCollection
        if !isSamePage { show(home.tab, collection: home.collection) }
        withAnimation(MagpieTheme.uiMotion) {
            // The order may have been changed in the menu bar meanwhile: that is no part of the search.
            let sort = options.sort
            let collectionSort = isSamePage ? collectionOptions.sort : home.collectionOptions.sort
            options = home.options
            options.sort = sort
            collectionOptions = home.collectionOptions
            collectionOptions.sort = collectionSort
        }
    }

    /// The filters of the page on screen.
    private var placeOptions: LibraryViewOptions { openCollection == nil ? options : collectionOptions }

    /// What the search is limited to: the open collection, the trash, unsorted
    /// saves, and with `withFilters` the type and color too.
    private func searchScope(withFilters: Bool) -> String? {
        // On the page of all collections the library's filters don't count.
        guard selectedTab == .library || openCollection != nil else { return nil }
        let category = placeOptions.category == .all ? nil : placeOptions.category.rawValue
        let parts = [openCollection, category,
                     withFilters ? placeOptions.type?.pluralName : nil,
                     withFilters ? placeOptions.color?.label : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Everything the search looks through, before a type and color.
    private var searchedAssets: [AssetItem] {
        if let openCollection { return assets(inCollection: openCollection) }
        guard selectedTab == .library else { return groups.live }
        switch options.category {
        case .all: return groups.live
        case .unsorted: return groups.unassigned
        case .trash: return groups.trashed
        }
    }

    /// Widens the search to the whole library. Closing it still leads back.
    private func searchEverywhere(keepsFilters: Bool = false) {
        let home = searchHome
        let old = placeOptions
        if selectedTab != .library { show(.library) }
        searchHome = home
        withAnimation(MagpieTheme.uiMotion) {
            options.clearFilters()
            if keepsFilters {
                options.type = old.type
                options.color = old.color
            }
        }
    }

    /// A type or color while searching: the search goes on within it.
    private func narrow(_ change: (inout LibraryViewOptions) -> Void) {
        withAnimation(MagpieTheme.uiMotion) {
            if openCollection == nil { change(&options) } else { change(&collectionOptions) }
        }
    }

    /// A type or color picked in the search panel, before anything is typed: the page shows only that.
    private func filter(_ change: (inout LibraryViewOptions) -> Void) {
        searchHome = nil
        search.close()
        if selectedTab != .library, openCollection == nil {
            options.clearFilters()
            show(.library)
        }
        narrow(change)
    }

    /// The library with one of its categories: the trash is one of them.
    private func openLibrary(_ category: SidebarCategory) {
        show(.library)
        search.close()
        withAnimation(MagpieTheme.uiMotion) {
            options.clearFilters()
            options.category = category
        }
    }

    /// "Show" in the notice after a save went to the trash, also over the open viewer.
    private func showTrashFromNotice() {
        finishLeaving()
        undo.hideNotice()
        if selectedAsset != nil { withAnimation(MagpieTheme.overlayMotion) { selectedAsset = nil } }
        openLibrary(.trash)
    }

    private struct FoundPlace: Identifiable {
        let id: String
        let title: String
        let detail: String
        let cover: CollectionCover?
        let open: () -> Void
    }

    /// Collections whose name matches the search.
    private var foundPlaces: [FoundPlace] {
        let query = search.trimmedQuery
        let collections = collectionNames
            .filter { $0 != openCollection && $0.localizedStandardContains(query) }
            .map { name in
                FoundPlace(id: "collection:" + name, title: name,
                           detail: "Collection, \(savesLabel(assets(inCollection: name).count))",
                           cover: cover(of: name)) { show(.collections, collection: name) }
            }
        return Array(collections.prefix(2))
    }

    private var addTitle: String {
        selectedTab == .collections && openCollection == nil ? "New collection" : "Add"
    }

    // MARK: Dialogs on the menu

    /// The settings may cover another one, which is still there afterwards.
    private var menuDialog: MenuDialog? {
        if settings.isOpen { return settings.overlays.question.map { .question($0) } ?? .settings }
        if let question = dialogs.question { return .question(question) }
        if let session = dialogs.export { return .export(session) }
        if let session = dialogs.design, !session.showsGuide { return .design(session) }
        return nil
    }

    private func present(_ change: () -> Void) {
        withAnimation(MagpieTheme.menuMotion) {
            if openPanel != nil { openPanel = nil }
            change()
        }
    }

    private func close(_ dialog: MenuDialog) {
        switch dialog {
        case .settings: closeSettings()
        case .question: if showSettings { settings.overlays.question = nil } else { question = nil }
        case .export(let session):
            session.stopImproving()
            present { dialogs.export = nil }
        case .design: closeDesignLanguage()
        }
    }

    private func startExport(of name: String, _ assets: [AssetItem], to target: ExportTarget) {
        let designLanguage = activeCollections.first { $0.name == name }?.designLanguage ?? ""
        present {
            dialogs.export = ExportSession(target: target, collectionName: name, assets: assets, designLanguage: designLanguage)
        }
    }

    private func openDesignLanguage(of name: String) {
        guard let collection = activeCollections.first(where: { $0.name == name }) else { return }
        present {
            dialogs.design = DesignLanguageSession(collection: collection, assets: assets(inCollection: name), maker: designLanguages) { failed in
                undo.note(failed ? "Couldn't write the design language of \(collection.name)"
                                 : "The design language of \(collection.name) is ready")
            }
        }
    }

    /// The finished design language, in the middle of the window.
    private var openGuide: Binding<DesignLanguageSession?> {
        Binding {
            guard let session = dialogs.design, session.showsGuide else { return nil }
            return session
        } set: { session in
            if session == nil { closeDesignLanguage() }
        }
    }

    private func closeDesignLanguage() {
        dialogs.design?.isOnScreen = false
        present { dialogs.design = nil }
    }

    private func dialogPanel(_ dialog: MenuDialog) -> some View {
        ZStack(alignment: .bottom) {
            if showSettings {
                // Stays while it asks something: the page is still there afterwards.
                let isAsking = settings.overlays.question != nil
                SettingsView(tab: Bindable(settings).tab, overlays: settings.overlays,
                             onLoadDemo: { loadDemoAssets() }, onDismiss: { closeSettings() })
                    .opacity(isAsking ? 0 : 1)
                    .allowsHitTesting(!isAsking)
                    .accessibilityHidden(isAsking)
            }
            switch dialog {
            case .settings: EmptyView()
            case .question(let question): QuestionPanel(question: question).id(question.id).transition(Self.panelTransition)
            case .export(let session): ExportPanel(session: session).transition(Self.panelTransition)
            case .design(let session): DesignLanguagePanel(session: session).transition(Self.panelTransition)
            }
        }
        // Clear of the window buttons in a small window.
        .padding(.top, 44)
        .transition(Self.panelTransition)
    }

    @ViewBuilder
    private func dialogMenu(_ dialog: MenuDialog) -> some View {
        switch dialog {
        case .settings: SettingsMenu(settings: settings, onBack: { closeSettings() })
        case .question(let question): QuestionMenu(question: question, onClose: { close(dialog) })
        case .export(let session): ExportMenu(session: session, onClose: { close(dialog) })
        case .design(let session): DesignLanguageMenu(session: session, onClose: { close(dialog) })
        }
    }

    private func closeSettings() {
        withAnimation(MagpieTheme.overlayMotion) { settings.isOpen = false }
        settings.overlays.menu = nil
        if settings.overlays.question != nil { settings.overlays.question = nil }
    }

    /// Opens the settings on `tab`, or goes there (view panel, app menu, ⌘,).
    private func openSettings(on tab: SettingsTab) {
        guard !welcome.isOpen else { return }
        guard !showSettings else {
            withAnimation(MagpieTheme.uiMotion) { settings.tab = tab }
            return
        }
        // Menus lie over the bottom layer, and would over the settings too.
        contextTarget = nil
        cardMenu = nil
        emojiTarget = nil
        selectionMenu = nil
        settings.tab = tab
        withAnimation(MagpieTheme.overlayMotion) {
            openPanel = nil
            stopCreating()
            settings.isOpen = true
        }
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

    // MARK: - Collections page

    private var collectionsPage: some View {
        // An asset can belong to several collections, so each one is built from
        // membership. Saves in none are not shown here: they are in the library, and
        // its Unsorted view lists them. As a card they looked put away somewhere.
        let groups = self.groups
        let names = collectionNames.filter { $0 != leaving } // real collections (incl. empty) + legacy names

        return Group {
            if names.isEmpty {
                PageMessage(art: .folder, title: "No collections yet", detail: "Collections keep saves for one project together.") {
                    HStack(spacing: 8) {
                        // Its card stands after the collections; without any it is reached here.
                        if !groups.trashed.isEmpty { PillButton(title: "Open Trash") { openLibrary(.trash) } }
                        PillButton(title: "New collection", role: .primary) { startCreating(.collection) }
                    }
                }
            } else {
                PlaceGrid(scroll: pageScroll, focus: birth.name, onScrollView: { birth.page = $0 }) {
                    ForEach(names, id: \.self) { name in
                        let items = groups.items(in: name)
                        PlaceCard(title: name, emoji: emoji(of: name), detail: "\(items.count)", isMenuTarget: isMenuTarget(collection: name),
                                  isHidden: birth.hides(name), onPlace: name != birth.name ? (isMenuTarget(collection: name) ? { menuPlace.frame = $0 } : nil) : { place in
                                      birth.arrive(at: place, index: names.firstIndex(of: name) ?? 0,
                                                   of: names.count + (groups.trashed.isEmpty ? 0 : 1))
                                  }) {
                            show(.collections, collection: name)
                        } onMenu: { point in
                            withAnimation(MagpieTheme.menuMotion) { cardMenu = .collection(name: name, point: point) }
                        } preview: {
                            CollectionMosaic(items: items, name: name)
                        }
                        // A deleted one is gone at once: its dust lies there.
                        .transition(.identity)
                    }

                    if !groups.trashed.isEmpty {
                        PlaceCard(title: "Trash", detail: "\(groups.trashed.count)") {
                            openLibrary(.trash)
                        } preview: {
                            CollectionMosaic(items: groups.trashed, name: "Trash")
                        }
                    }
                }
            }
        }
    }

    private func isMenuTarget(collection name: String) -> Bool {
        if case .collection(let target, _) = cardMenu { return target == name }
        // Still marked while its deletion is asked about.
        return dialogs.question?.collection == name
    }

    // MARK: - Collection detail (browse inside one collection)

    @ViewBuilder
    private func collectionPage(_ name: String) -> some View {
        let items = openCollectionAssets
        let all = assets(inCollection: name)
        if items.isEmpty, !all.isEmpty {
            if search.trimmedQuery.isEmpty { filterMessage(collectionOptions) } else { searchMessage }
        } else if items.isEmpty {
            PageMessage(title: "\(name) is empty", detail: "Drag saves from the library onto it, or right-click a save.") {
                PillButton(title: "Go to the library", role: .primary) { show(.library) }
            }
        } else {
            masonryGrid(items) { collectionHeader(name, items: all) }
        }
    }

    private func collectionHeader(_ name: String, items: [AssetItem]) -> some View {
        let markdown = activeCollections.first { $0.name == name }?.designLanguage ?? ""
        return CollectionHeader(
            title: [emoji(of: name), name].compactMap(\.self).joined(separator: " "),
            count: savesLabel(items.count),
            designColors: markdown.isEmpty ? nil : StyleGuide.liveliest(StyleGuide.hexCodes(in: markdown), count: 4),
            onDesignLanguage: { openDesignLanguage(of: name) },
            onExport: { startExport(of: name, items, to: $0) },
            onExportMenu: { corner in
                withAnimation(MagpieTheme.menuMotion) {
                    cardMenu = .export(name: name, point: CGPoint(x: corner.x, y: corner.y + 4))
                }
            }
        )
        // The grid below is indented already; this only sets the title apart.
        .padding(.top, 12)
        .padding(.bottom, 8)
        .onRightClick(in: .named("gallerySpace")) { point in
            withAnimation(MagpieTheme.menuMotion) { cardMenu = .collection(name: name, point: point) }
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

    private func emoji(of name: String) -> String? {
        activeCollections.first { $0.name == name }?.emoji
    }

    private func setEmoji(_ emoji: String?, of name: String) {
        createCollectionEntity(name)?.emoji = emoji
        try? modelContext.save()
    }

    /// The collection object for `name`, created if one doesn't already exist
    /// (case-insensitive). Used by the right-click "New collection…" flow.
    @discardableResult
    private func createCollectionEntity(_ name: String) -> AssetCollection? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Ask the context, not the query: the query doesn't list a collection
        // made a moment ago (New Collection sheet), and it was created twice.
        let saved = (try? modelContext.fetch(FetchDescriptor<AssetCollection>())) ?? savedCollections
        let existing = saved.first {
            (activeLibraryID == nil || $0.libraryID == activeLibraryID)
                && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if let existing { return existing }
        let collection = AssetCollection(name: trimmed)
        modelContext.insert(collection)
        return collection
    }

    /// `createCollectionEntity` for a collection the user asked for: its card
    /// makes an entrance, now or when the Collections page is next opened.
    @discardableResult
    private func addNewCollection(_ name: String) -> AssetCollection? {
        let known = Set(collectionNames.map { $0.lowercased() })
        let collection = createCollectionEntity(name)
        if let collection, !known.contains(collection.name.lowercased()) {
            birth.start(collection.name, isPageOpen: selectedTab == .collections && openCollection == nil)
        }
        return collection
    }

    /// Delete a collection. Assets in it aren't deleted — they just fall back to
    /// "Unsorted". Asked first (`confirmDelete(collection:)`), and Undo brings all of it back.
    private func deleteCollection(_ name: String) {
        // Its picture falls to dust; not its name, which the next card's takes the place of.
        // Deleted from inside, it has no card on screen.
        if openCollection == nil, let page = birth.page, let place = menuPlace.frame {
            let seen = CGRect(x: place.minX, y: place.minY - page.documentVisibleRect.minY,
                              width: place.width, height: PlaceCard<EmptyView>.previewHeight)
            DustEffect.shared.crumble(DustEffect.pictures(of: [seen], in: page, radius: CardStyle.radius))
        }
        menuPlace.frame = nil
        // The other cards move into its place as in the library. The page follows `leaving`: the saved
        // collections are queried, and what a query changes isn't animated.
        let members = assets.filter { $0.inCollection(name) }.map { ($0, $0.collectionNames) }
        let saved = activeCollections.filter { $0.name == name }.map(DeletedCollection.init)
        takeApart(name)
        undo.note("Deleted \(name)", action: "Delete Collection") {
            withAnimation(MotionPreference.isReduced ? nil : VirtualMasonryMotion.settle) {
                bringBack(name, saved: saved, members: members)
            }
        } redo: {
            takeApart(name)
        }
    }

    // Undo and Redo may run long after the view that noted them was drawn, so
    // they ask the context: that view's queries still hold the old lists.
    private func storedCollections() -> [AssetCollection] {
        let library = LibraryManager.activeLibraryID
        return ((try? modelContext.fetch(FetchDescriptor<AssetCollection>())) ?? [])
            .filter { library == nil || $0.libraryID == library }
    }

    private func storedAssets(in name: String) -> [AssetItem] {
        let library = LibraryManager.activeLibraryID
        return ((try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? [])
            .filter { (library == nil || $0.libraryID == library) && !$0.isDeleted && $0.inCollection(name) }
    }

    private func takeApart(_ name: String) {
        withAnimation(MotionPreference.isReduced ? nil : VirtualMasonryMotion.settle) {
            leaving = name
            storedAssets(in: name).forEach { $0.removeFromCollection(name) }
            for collection in storedCollections() where collection.name == name {
                modelContext.delete(collection)
            }
        }
        // Undo puts it back under the same id, so the deletion has to be written first.
        try? modelContext.save()
        if openCollection == name { show(.collections) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            if leaving == name { leaving = nil }
        }
    }

    /// Undo of `deleteCollection`: the collection as it was, holding the same saves.
    private func bringBack(_ name: String, saved: [DeletedCollection], members: [(AssetItem, [String])]) {
        if leaving == name { leaving = nil }
        var target = name
        if let taken = storedCollections().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            // Made again in the meantime: the saves go there, and it keeps what it has.
            target = taken.name
            if taken.emoji == nil { taken.emoji = saved.first?.emoji }
            if (taken.designLanguage ?? "").isEmpty {
                taken.designLanguage = saved.first?.designLanguage
                taken.designLanguageDate = saved.first?.designLanguageDate
            }
        } else if saved.isEmpty {
            createCollectionEntity(name)
        } else {
            saved.forEach { modelContext.insert($0.restored()) }
        }
        for (asset, before) in members where asset.modelContext != nil && !asset.isDeleted {
            // Its old place in the list, unless its collections changed since.
            if target == name, asset.collectionNames == before.filter({ $0 != name }) {
                asset.setCollections(before)
            } else {
                asset.addToCollection(target)
            }
        }
        try? modelContext.save()
    }

    private func setColumns(_ value: Int) {
        let limits = GridColumns.range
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
    private func masonryGrid(_ items: [AssetItem], @ViewBuilder header: @escaping () -> some View) -> some View {
        // `width` is the measured content width (without the side margins).
        VirtualMasonryGrid(makeLayout: { width in
            // Read here, inside the grid's body: only the grid follows it.
            let count = min(max(1, Int(columns.count)), VirtualMasonryLayout.maxColumns(width: width))
            return derived.virtualLayout(
                items, columns: count, width: width,
                spacing: VirtualMasonryLayout.spacing(forColumns: count)
            )
        }, columnRange: GridColumns.range, onPinchColumns: { columns.count = Double($0) },
           pinchEnabled: {
               !welcome.isOpen && selectedAsset == nil && !showSettings && contextTarget == nil
                   && cardMenu == nil && selectionMenu == nil && openPanel == nil && creating == nil
           },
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
           onHover: { hoveredCard.asset = $0 },
           header: header)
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
            withAnimation(MagpieTheme.menuMotion) {
                contextTarget = ContextTarget(asset: asset, point: point)
            }
        }
        .pageScroll(pageScroll)
    }

    // MARK: - Nothing to show

    @ViewBuilder
    private var libraryMessage: some View {
        if !search.trimmedQuery.isEmpty {
            searchMessage
        } else if isTrashView {
            PageMessage(art: .box, title: "Trash is empty", detail: "Deleted saves wait here until you remove them for good.") {
                PillButton(title: "Show all saves", role: .primary) { clearFilters() }
            }
        } else if options.isFiltered {
            filterMessage(options)
        } else {
            PageMessage(title: "Drop your first save here", detail: "Images, videos and GIFs, or paste a link with ⌘V.") {
                PillButton(title: "Import files", role: .primary) { isImporting = true }
            }
        }
    }

    @ViewBuilder
    private var searchMessage: some View {
        let title = "Nothing saved for “\(search.trimmedQuery)”"
        if let scope = searchScope(withFilters: true) {
            PageMessage(title: title, detail: "Only searched in \(scope).") {
                PillButton(title: "Search everything", role: .primary) { searchEverywhere() }
            }
        } else {
            PageMessage(title: title, detail: "Try a shorter word.")
        }
    }

    private func filterMessage(_ options: LibraryViewOptions) -> some View {
        PageMessage(title: "Nothing in \(options.filterTitle)", detail: "Your other saves are only hidden.") {
            PillButton(title: "Show all saves", role: .primary) { clearFilters() }
        }
    }

    private func clearFilters() { narrow { $0.clearFilters() } }

    // MARK: - Import Handling

    private func handleFileImport(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            importFiles(urls, to: currentCollection)
        case .failure(let error):
            print("File import error: \(error.localizedDescription)")
        }
    }

    /// Files dropped on the window.
    private func dropped(_ files: [URL], on target: LibraryDrag.Target) {
        guard !files.isEmpty else {
            undo.note("Couldn't read what was dropped")
            return
        }
        switch target {
        case .collection(let name): importFiles(files, to: name)
        case .newCollection: startCreating(.collection, contents: NewCollectionContents(files: files))
        case .library, .more: importFiles(files, to: nil)
        }
    }

    private func importFiles(_ urls: [URL], to collection: String?) {
        leaveTrash()
        let imports = urls.map { AssetIngest.ingestFile(at: $0, to: collection, into: modelContext) }
        Task {
            var added: [AssetItem] = []
            for file in imports {
                if let asset = await file.value { added.append(asset) }
            }
            let skipped = imports.count - added.count
            guard !added.isEmpty else {
                guard var name = urls.first?.lastPathComponent else { return }
                // The notice is one line and doesn't shrink.
                if name.count > 32 { name = "\(name.prefix(18))…\(name.suffix(12))" }
                undo.note(skipped == 1 ? "Can't save \(name): only images, videos and GIFs"
                                       : "Can't save these \(skipped) files: only images, videos and GIFs")
                return
            }
            let files = added.count == 1 ? "1 file" : "\(added.count) files"
            let text = collection.map { "\(files) added to \($0)" } ?? "\(files) added"
            noteAdded(added, skipped == 0 ? text : "\(text), \(skipped) not supported", action: added.count == 1 ? "Add File" : "Add Files")
        }
    }

    /// ⌘V: whatever is on the clipboard goes straight into the library.
    private func paste(from pasteboard: NSPasteboard = .general) {
        let collection = currentCollection
        guard let pasted = AssetIngest.ingestPasteboard(pasteboard, to: collection, into: modelContext) else {
            undo.note("Nothing to paste: copy an image, a video or a link")
            return
        }
        func note(_ asset: AssetItem, _ what: String) {
            noteAdded([asset], collection.map { "\(what) added to \($0)" } ?? "\(what) added", action: "Paste")
        }
        leaveTrash()
        switch pasted {
        case .files(let urls): importFiles(urls, to: collection)
        case .link(let asset): note(asset, "Link")
        case .text(let asset): note(asset, "Text")
        case .image(let saving):
            Task {
                if let asset = await saving.value { note(asset, "Image") } else { undo.note("Couldn't save the image") }
            }
        }
    }

    /// New saves don't show up in the trash. Under the viewer the page stays: changing it closes the viewer.
    private func leaveTrash() {
        if isTrashView, selectedAsset == nil { options.category = .all }
    }

    /// Undo puts new saves in the trash.
    private func noteAdded(_ assets: [AssetItem], _ text: String, action: String, onUndo: @escaping () -> Void = {}) {
        try? modelContext.save()    // autosave can take 10+ s
        undo.note(text, action: action) {
            setTrashed(true, assets)
            onUndo()
        } redo: {
            setTrashed(false, assets)
        }
    }

    /// For Undo and Redo: some of the saves may be gone for good by now.
    private func setTrashed(_ isTrash: Bool, _ assets: [AssetItem]) {
        for asset in assets where asset.modelContext != nil && !asset.isDeleted {
            asset.isTrash = isTrash
            if isTrash { TrashCleaner.noteTrashed(asset.id) } else { TrashCleaner.noteRestored(asset.id) }
        }
        try? modelContext.save()
    }

    private func noteVariations(_ made: [AssetItem], of original: AssetItem) {
        noteAdded(made, made.count == 1 ? "1 variation saved" : "\(made.count) variations saved", action: "Create Variations") {
            // The open one has just gone: back to what it was made from.
            guard let open = selectedAsset, made.contains(where: { $0 === open }) else { return }
            selectedAsset = original.modelContext == nil || original.isTrash ? nil : original
        }
    }

    // MARK: - Remove background

    private func startCutout() {
        guard let asset = selectedAsset, leavingSave == nil else { return }
        let source = asset.cutoutOf
        cutout.start(on: asset, original: assets.first { $0.id == source && !$0.isDeleted && !$0.relativeFilePath.isEmpty })
    }

    private func keep(_ saved: CutoutSession.Saved) {
        if let asset = saved.edited { replaceCutout(asset, with: saved) } else { addCutout(saved) }
    }

    /// A new save in the same collections, next to the original in its inspector.
    private func addCutout(_ saved: CutoutSession.Saved) {
        let source = saved.source
        let asset = AssetItem(
            title: source.title, relativeFilePath: saved.path, sourceURL: source.sourceURL, prompt: source.prompt,
            imageWidth: saved.size.width, imageHeight: saved.size.height, typeRaw: AssetType.image.rawValue,
            collectionNames: source.collectionNames, libraryID: source.libraryID, tags: source.tags)
        asset.variationOf = source.familyID
        asset.cutoutOf = source.id
        asset.cutoutBackground = saved.background.stored
        modelContext.insert(asset)
        ColorIndexer.shared.ensureColors(for: asset)
        if selectedAsset === source {
            selectedAsset = asset
            if !isInspectorOpen { toggleInspector() }
        }
        noteAdded([asset], "Saved as a copy", action: "Remove Background") {
            guard selectedAsset === asset else { return }
            selectedAsset = source.modelContext == nil || source.isTrash ? nil : source
        }
    }

    /// An edited cutout stays the same save. The file it had goes; Undo keeps
    /// its contents until then.
    private func replaceCutout(_ asset: AssetItem, with saved: CutoutSession.Saved) {
        guard asset.modelContext != nil, !asset.isDeleted else {
            FileManagerHelper.deleteFile(relativePath: saved.path)
            return
        }
        let baseName = (asset.relativeFilePath as NSString).deletingPathExtension
        typealias Contents = (picture: Data, mask: Data?, width: Double, height: Double, background: String?)
        func contents() -> Contents? {
            let path = asset.relativeFilePath
            guard let picture = try? Data(contentsOf: FileManagerHelper.absolutePath(for: path)) else { return nil }
            return (picture, try? Data(contentsOf: CutoutEngine.maskURL(for: path)), asset.imageWidth, asset.imageHeight, asset.cutoutBackground)
        }
        func show(_ path: String, width: Double, height: Double, background: String?) {
            let gone = asset.relativeFilePath
            asset.relativeFilePath = path
            asset.imageWidth = width
            asset.imageHeight = height
            asset.cutoutBackground = background
            asset.dominantColorsHex = nil
            ColorIndexer.shared.ensureColors(for: asset)
            try? modelContext.save()
            ImageCache.shared.removeCachedImages(for: gone)
            FileManagerHelper.deleteFile(relativePath: gone)
        }
        func put(_ new: Contents) {
            guard asset.modelContext != nil, !asset.isDeleted,
                  let path = FileManagerHelper.saveImageData(new.picture, baseName: baseName, ext: "png") else { return }
            try? new.mask?.write(to: CutoutEngine.maskURL(for: path))
            show(path, width: new.width, height: new.height, background: new.background)
        }
        let before = contents()
        var after: Contents?
        show(saved.path, width: saved.size.width, height: saved.size.height, background: saved.background.stored)
        guard let before else { undo.note("Cutout saved"); return }
        undo.note("Cutout saved", action: "Edit Cutout") {
            after = contents()
            put(before)
        } redo: {
            if let after { put(after) }
        }
    }

    // MARK: - Creating from the bottom menu

    /// The open collection: what is added there belongs to it.
    private var currentCollection: String? {
        selectedTab == .collections ? openCollection : nil
    }

    private func startCreating(_ kind: CreateKind, contents: NewCollectionContents = .init()) {
        contentsOfNewCollection = contents
        GlassLens.prepare(contents.assets, in: selection.layout)
        withAnimation(MagpieTheme.menuMotion) {
            openPanel = nil
            newEmoji = nil
            creating = kind
        }
    }

    private func stopCreating() {
        guard creating != nil else { return }
        contentsOfNewCollection = .init()
        if openPanel == .emoji { openPanel = nil }
        creating = nil
    }

    private func create(_ kind: CreateKind, _ text: String, emoji: String? = nil) {
        let contents = contentsOfNewCollection
        stopCreating()
        switch kind {
        case .webLink:
            guard let url = AssetIngest.webURL(from: text) else { return }
            if currentCollection == nil, selectedTab != .library { show(.library) }
            leaveTrash()
            noteAdded([AssetIngest.ingestWebLink(url, to: currentCollection, into: modelContext)], "Link saved", action: "Add Link")
        case .collection:
            addNewCollection(text)?.emoji = emoji
            fill(text, with: contents.assets)
            if !contents.files.isEmpty { importFiles(contents.files, to: text) }
        case .rename(let name):
            rename(name, to: text, emoji: emoji)
        }
        try? modelContext.save()
    }

    private func moveAssetToTrash(_ asset: AssetItem) {
        if selectedAsset === asset {
            leaveViewer(of: asset) { trash([asset]) }
        } else {
            crumble([asset])
            Task { @MainActor in
                trash([asset])
            }
        }
    }

    /// The open save falls to dust; when that has settled, `delete` takes it
    /// out of the library and the next one comes. Until then it stays in the
    /// list: the arrows and the menu work as before.
    private func leaveViewer(of asset: AssetItem, delete: @escaping () -> Void) {
        // Already falling: the next one must not be deleted unseen.
        guard leavingSave == nil else { return }
        let hasDust = crumble([asset])
        leavingSave = LeavingSave(asset: asset, delete: delete)
        guard hasDust else { return finishLeaving() }
        Task {
            try? await Task.sleep(for: DustEffect.settles)
            if leavingSave?.asset === asset { finishLeaving() }
        }
    }

    /// Also at once, when the viewer is closed or paged meanwhile.
    private func finishLeaving() {
        guard let save = leavingSave else { return }
        leavingSave = nil
        if selectedAsset === save.asset { openNext(after: save.asset) }
        save.delete()
    }

    /// The next save (after the last one: the one before); closes the viewer after the only one.
    /// Call while `asset` is still in the list.
    private func openNext(after asset: AssetItem) {
        let pages = viewerPages(filteredAssets)
        if let next = pages.next ?? pages.previous {
            selectedAsset = next
        } else {
            withAnimation(MagpieTheme.overlayMotion) { selectedAsset = nil }
        }
    }

    /// What is on screen falls to dust: the open save, or the cards. Call before they leave.
    /// False: there is nothing to see of it.
    @discardableResult
    private func crumble(_ assets: [AssetItem]) -> Bool {
        guard DustEffect.shared.isEnabled else { return false }
        if let selectedAsset {
            guard assets.contains(where: { $0 === selectedAsset }) else { return false }
            switch selectedAsset.assetType {
            case .image, .video:
                guard let viewer = HeroTransition.shared.viewer, viewer.heroAssetID == selectedAsset.id,
                      let card = viewer.crumble() else { return false }
                DustEffect.shared.crumble([card])
            case .gif:
                guard let view = AnimatedGifView.shown, view.window != nil else { return false }
                DustEffect.shared.crumble(DustEffect.pictures(of: [view.bounds], in: view, radius: 0))
                view.isHidden = true
            case .webLink, .codeSnippet, .mcpServer, .skill:
                return false
            }
            return true
        }
        guard showsGrid, let canvas = CardCanvasView.current else { return false }
        DustEffect.shared.crumble(canvas.dustCards(of: Set(assets.map(\.id))))
        return true
    }

    /// For a question about them.
    private func pictures(of assets: [AssetItem]) -> [String] {
        Array(assets.lazy.filter(\.hasPicture).map(\.relativeFilePath).prefix(4))
    }

    /// All of the library's trash, whatever page is open.
    private func confirmEmptyTrash() {
        let trashed = groups.trashed
        guard !trashed.isEmpty else { return }
        question = Question(
            title: "Empty the trash?",
            message: "\(savesLabel(trashed.count)) and \(trashed.count == 1 ? "its file is" : "their files are") removed from your Mac. This can't be undone.",
            pictures: pictures(of: trashed),
            confirm: "Empty trash"
        ) {
            if showsTrash { crumble(trashed) }
            trashed.forEach(deleteAssetPermanently)
            selection.clear()
        }
    }

    private func confirmDelete(collection name: String) {
        let items = assets(inCollection: name)
        question = Question(
            title: "Delete \(name)?",
            message: items.isEmpty ? "There is nothing in it."
                : "Only the collection goes. \(items.count == 1 ? "The save in it stays" : "The \(savesLabel(items.count)) in it stay") in your library.",
            pictures: pictures(of: items),
            confirm: "Delete",
            collection: name
        ) {
            deleteCollection(name)
        }
    }

    private func confirmDelete(_ assets: [AssetItem]) {
        guard let first = assets.first else { return }
        question = Question(
            title: assets.count > 1 ? "Delete \(assets.count) saves for good?" : "Delete \(first.title) for good?",
            message: "\(assets.count > 1 ? "The files are" : "The file is") removed from your Mac. This can't be undone.",
            pictures: pictures(of: assets),
            confirm: "Delete"
        ) {
            if let open = selectedAsset, assets.contains(where: { $0 === open }) {
                leaveViewer(of: open) { assets.forEach(deleteAssetPermanently) }
            } else {
                crumble(assets)
                assets.forEach(deleteAssetPermanently)
            }
        }
    }

    // MARK: - Custom Context Menu

    /// Full-window layer for a right-click menu: an invisible backdrop that
    /// closes the menu on any click, and the menu itself opening at the pointer.
    /// Everything but the card `spotlight` steps back.
    private func menuLayer<Menu: View>(
        at point: CGPoint,
        above: Bool = false,
        alignsRight: Bool = false,
        spotlight: UUID? = nil,
        dismiss: @escaping () -> Void,
        @ViewBuilder menu: @escaping (_ submenuOnLeft: Bool) -> Menu
    ) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let spotlight {
                    CardSpotlight(assetID: spotlight)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }
                    .onRightClick(in: .local) { _ in dismiss() }

                MenuAnchorLayout(point: point, above: above, alignsRight: alignsRight) {
                    // Room for the menu plus a fly-out on the right?
                    menu(point.x + 2 * MagpieMenu.width > geo.size.width)
                        .transition(.opacity)   // no scale: see `panelTransition`
                }
            }
            .onExitCommand { dismiss() }
        }
    }

    private func contextMenuOverlay(_ target: ContextTarget) -> some View {
        menuLayer(at: target.point, spotlight: target.asset.id, dismiss: { dismissContextMenu() }) { submenuOnLeft in
            AssetContextMenuView(
                asset: target.asset,
                collections: collectionCovers,
                onToggleCollection: { name in
                    // The menu would hide the card's flight; without one it stays open for more.
                    if !target.asset.inCollection(name), !MotionPreference.isReduced { dismissContextMenu() }
                    toggleCollection(name, of: [target.asset])
                },
                onRemoveFromAll: { removeFromAllCollections(target.asset) },
                // The menu then adds the save itself.
                onCreateCollection: { addNewCollection($0) },
                isTrash: showsTrash,
                submenuOnLeft: submenuOnLeft,
                onOpen: { selectedAsset = target.asset },
                onCopyPrompt: { copyPrompt(target.asset) },
                onCopyImage: canCopyImage(target.asset) ? { copyImageToPasteboard(target.asset) } : nil,
                onRevealInFinder: target.asset.relativeFilePath.isEmpty ? nil : { revealInFinder(target.asset) },
                onDuplicate: { duplicateAsset(target.asset) },
                onExport: target.asset.relativeFilePath.isEmpty ? nil : { exportAsset(target.asset) },
                onRemove: currentCollection == nil ? nil : { removeFromCollection([target.asset]) },
                onRetryScreenshot: WebsiteScreenshotManager.shared.isMissing(for: target.asset)
                    ? { WebsiteScreenshotManager.shared.generateScreenshot(for: target.asset, in: modelContext) } : nil,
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

    // MARK: - Collection card menus

    private func cardMenuOverlay(_ target: CardMenuTarget) -> some View {
        var isExport = false
        if case .export = target { isExport = true }
        return menuLayer(at: target.point, alignsRight: isExport, dismiss: { dismissCardMenu() }) { submenuOnLeft in
            MagpieMenu(
                entries: cardMenuEntries(target),
                submenuOnLeft: submenuOnLeft,
                onDismiss: { dismissCardMenu() }
            )
        }
    }

    private func closeEmojiPanel() {
        withAnimation(MagpieTheme.menuMotion) { emojiTarget = nil }
    }

    private func dismissCardMenu() {
        withAnimation(MagpieTheme.menuMotion) { cardMenu = nil }
    }

    private func cardMenuEntries(_ target: CardMenuTarget) -> [MenuEntry] {
        switch target {
        case .collection(let name, _):
            let _ = EmojiCatalog.shared.load()
            let items = assets(inCollection: name)
            return [
                .action("Open") {
                    show(.collections, collection: name)
                },
                .action("Rename") { askForName(ofCollection: name) },
            ] + emojiEntries(of: name, at: target.point) + [
                .divider("1"),
                .submenu("Export", MenuEntry.exports { startExport(of: name, items, to: $0) }),
                .action("Design language…") { openDesignLanguage(of: name) },
                .action("Duplicate") { duplicateCollection(name) },
                .divider("2"),
                .action("Delete collection", destructive: true) { confirmDelete(collection: name) },
            ]
        case .export(let name, _):
            let items = assets(inCollection: name)
            return MenuEntry.exports { startExport(of: name, items, to: $0) }
        case .membership(let asset, _):
            return MenuEntry.collections(of: asset, in: collectionCovers,
                                         onToggle: { toggleCollection($0, of: [asset]) },
                                         onRemoveFromAll: { removeFromAllCollections(asset) },
                                         onCreate: { addNewCollection($0) },
                                         onDismiss: { dismissCardMenu() })
        }
    }

    /// "Redesign flow" → 10.3.
    private func emojiEntries(of name: String, at point: CGPoint) -> [MenuEntry] {
        let emoji = emoji(of: name)
        let choose = MenuEntry.action(emoji == nil ? "Add emoji…" : "Change emoji…", detail: emoji) {
            withAnimation(MagpieTheme.menuMotion) { emojiTarget = EmojiTarget(name: name, point: point) }
        }
        guard emoji != nil else { return [choose] }
        return [choose, .action("Remove emoji") { setEmoji(nil, of: name) }]
    }

    // MARK: - Rename

    /// In the field that names a new one, with its emoji.
    private func askForName(ofCollection name: String) {
        startCreating(.rename(name))
        newEmoji = emoji(of: name)
    }

    /// Another collection has this name (capitals don't count, as when creating one).
    private func isNameTaken(_ name: String, besides current: String) -> Bool {
        collectionNames.contains { $0 != current && $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func rename(_ oldName: String, to newName: String, emoji newEmoji: String?) {
        let oldEmoji = emoji(of: oldName)
        // Never into another collection: that would merge the two and lose one's design language.
        guard newName != oldName || newEmoji != oldEmoji, !isNameTaken(newName, besides: oldName) else { return }
        func change(_ name: String, to other: String, _ emoji: String?) {
            if name != other { moveCollection(name, to: other) }
            setEmoji(emoji, of: other)
        }
        change(oldName, to: newName, newEmoji)
        undo.note(newName == oldName ? "Emoji changed" : "Renamed to \(newName)", action: "Rename Collection") {
            change(newName, to: oldName, oldEmoji)
        } redo: {
            change(oldName, to: newName, newEmoji)
        }
    }

    private func moveCollection(_ oldName: String, to newName: String) {
        let collections = storedCollections()
        guard !collections.contains(where: { $0.name != oldName && $0.name.caseInsensitiveCompare(newName) == .orderedSame }) else { return }
        for asset in storedAssets(in: oldName) {
            asset.setCollections(asset.collectionNames.map { $0 == oldName ? newName : $0 })
        }
        let moved = collections.filter { $0.name == oldName }
        moved.forEach { $0.name = newName }
        if moved.isEmpty { createCollectionEntity(newName) }
        try? modelContext.save()
        if openCollection == oldName { openCollection = newName }
        if searchHome?.collection == oldName { searchHome?.collection = newName }
    }

    /// Copy a collection: a new "<name> copy" holding the same saves.
    private func duplicateCollection(_ name: String) {
        var copyName = name + " copy"
        var n = 2
        while collectionNames.contains(copyName) {
            copyName = "\(name) copy \(n)"
            n += 1
        }
        let copy = addNewCollection(copyName)
        // Carry the emoji and the design language over to the copy.
        if let source = activeCollections.first(where: { $0.name == name }) {
            copy?.emoji = source.emoji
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
        NSPasteboard.general.setText(asset.prompt)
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
                let title = asset.title
                Task {
                    do {
                        try await FileManagerHelper.copyReplacingAsync(sourceURL, to: destinationURL)
                    } catch {
                        undo.note("Couldn't export \(title)")
                    }
                }
            }
        }
    }

    private func deleteAssetPermanently(_ asset: AssetItem) {
        let filePath = asset.relativeFilePath
        let id = asset.id

        if selectedAsset === asset { openNext(after: asset) }
        // Mark soft-deleted immediately so the card disappears while animation plays
        asset.isDeleted = true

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
        welcome.isOpen || selectedAsset != nil || showSettings || openPanel != nil || creating != nil
            || contextTarget != nil || cardMenu != nil || emojiTarget != nil
            || selectionMenu != nil || question != nil || showShortcuts
            || dialogs.design != nil || dialogs.export != nil
    }

    /// The selection's menu, its keyboard, and what ends a selection. Kept off
    /// the root's modifier chain (the compiler gives up on a longer one).
    @ViewBuilder
    private var selectionLayer: some View {
        let _ = (drag.onDrop = { dropped($0, on: $1) })
        let _ = (variations.onSaved = { noteVariations($1, of: $0) })
        let _ = (cutout.onSaved = { keep($0) })
        let _ = (cutout.onFailed = { undo.note($0) })
        if let target = selectionMenu {
            menuLayer(at: target.point, above: target.collectionsOnly, dismiss: { dismissSelectionMenu() }) { submenuOnLeft in
                SelectionMenuView(
                    assets: selectedAssets,
                    collections: collectionCovers,
                    isTrash: showsTrash,
                    collectionsOnly: target.collectionsOnly,
                    submenuOnLeft: submenuOnLeft,
                    onCopy: { copySelection() },
                    onToggleCollection: { toggleCollection($0, of: selectedAssets) },
                    onNewCollection: { name in
                        addNewCollection(name)
                        fill(name, with: selectedAssets)
                    },
                    onRemove: currentCollection == nil ? nil : { removeFromCollection(selectedAssets) },
                    onTrash: { trashSelection() },
                    onRestore: { restoreSelection() },
                    onDismiss: { dismissSelectionMenu() }
                )
            }
            .zIndex(12)
        }

        LibraryMenuSync(
            selection: selection,
            newTitle: selectedTab == .collections && openCollection == nil ? "New Collection…" : "Add to Library…",
            isFree: { !gridIsCovered },
            viewerOpen: selectedAsset != nil && !showShortcuts,
            canGoBack: selectedTab == .collections && openCollection != nil,
            isInCollection: currentCollection != nil,
            hasTrash: !groups.trashed.isEmpty,
            category: selectedTab == .library ? options.category : nil,
            options: showsGrid ? placeOptions : nil,
            undo: undo,
            cutout: cutout,
            takesUndo: { welcome.isOpen || !gridIsCovered || (selectedAsset != nil && !showSettings && question == nil) }
        )

        LibraryKeys { handleLibraryKey($0) }
            .onReceive(NotificationCenter.default.publisher(for: .magpieCommand)) { note in
                if let command = note.object as? LibraryCommand { run(command) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .magpieOpenWelcome)) { _ in openWelcome() }
            .onChange(of: selectedTab) { _, _ in selection.clear() }
            .onChange(of: openCollection) { _, _ in selection.clear() }
            .onChange(of: options) { _, _ in selection.clear() }
            .onChange(of: collectionOptions) { _, _ in selection.clear() }
            .onChange(of: search.isOpen) { _, isOpen in if !isOpen { leaveSearch() } }
            // The last card left: the empty state replaces the grid.
            .onChange(of: gridAssets.isEmpty) { _, empty in if empty { selection.clear() } }
            .onChange(of: selectedAsset?.id) { old, new in
                if old == nil, let new { viewerFollowsSelection = selection.ids == [new] }
                // The selected card was opened, then ←/→: go on from the last
                // card seen. Opening another card leaves the selection alone.
                if new == nil, let old, viewerFollowsSelection, selection.ids.count == 1,
                   selection.layout.indexByID[old] != nil {
                    selection.select(old)
                }
            }
    }

    /// Help → Welcome to Cumulus: it ends in the library, so that is where it starts.
    private func openWelcome() {
        guard selectedAsset == nil, !cutout.isActive, menuDialog == nil else { return }
        selection.clear()
        search.close()
        show(.library)
        welcome.open()
    }

    private func dismissSelectionMenu() {
        withAnimation(MagpieTheme.menuMotion) { selectionMenu = nil }
    }

    /// A menu command (MagpieCommands.swift).
    private func run(_ command: LibraryCommand) {
        if welcome.isOpen {
            switch command {
            case .paste: paste()
            case .undo: undo.undoLast()
            case .redo: undo.redoLast()
            default: break
            }
            return
        }
        if command == .shortcuts {
            openPanel = nil
            LibraryQuickLook.shared.close()
            showShortcuts.toggle()
            return
        }
        // The menu bar stays off a picture that is being cut.
        if cutout.isActive {
            if command == .undo { cutout.undoStroke() }
            return
        }
        if command == .trash, let asset = selectedAsset {
            if showsTrash { confirmDelete([asset]) } else { moveAssetToTrash(asset) }
            return
        }
        if command == .paste {
            paste()
            return
        }
        // Its notice also stands over the open viewer.
        if command == .undo || command == .redo, selectedAsset != nil, !showSettings, question == nil {
            finishLeaving()
            if command == .undo { undo.undoLast() } else { undo.redoLast() }
            return
        }
        guard !gridIsCovered else { return }
        switch command {
        case .newItem: runPrimaryAction()
        case .importFiles: isImporting = true
        case .webLink: startCreating(.webLink)
        case .open: openFocused()
        case .preview: toggleQuickLook()
        case .trash: trashSelection()
        case .removeFromCollection: removeFromCollection(selectedAssets)
        case .emptyTrash: confirmEmptyTrash()
        case .viewOptions:
            if selectedTab != .library { show(.library) }
            toggle(.view)
        case .category(let category): openLibrary(category)
        case .sort(let order): narrow { $0.sort = order }
        case .type(let type): narrow { $0.type = type }
        case .color(let color): narrow { $0.color = color }
        case .moreColumns: setColumns(Int(columns.count) + 1)
        case .fewerColumns: setColumns(Int(columns.count) - 1)
        case .undo: undo.undoLast()
        case .redo: undo.redoLast()
        case .copy: copySelection()
        case .selectAll: if showsGrid { selection.selectAll() }
        case .find: openSearch()
        case .library: show(.library)
        case .collections: show(.collections)
        case .back: show(.collections)
        case .paste, .shortcuts: break
        }
    }

    /// The menu's +, also ⌘N: creates what the page holds.
    private func runPrimaryAction() {
        if selectedTab == .collections && openCollection == nil {
            startCreating(.collection)
        } else {
            leaveTrash()
            toggle(.add)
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
            guard !showsTrash else { return false }
            dismissContextMenu()
            selectedAsset = asset
        case (51, .command), (117, .command):
            if showsTrash {
                dismissContextMenu()
                confirmDelete([asset])
            } else {
                trashFromMenu(asset)
            }
        case (51, []) where currentCollection != nil, (117, []) where currentCollection != nil:
            dismissContextMenu()
            removeFromCollection([asset])
        case (_, .command) where letter == "c" && canCopyImage(asset) && !showsTrash:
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
        // Typing (search, a name field) keeps its keys.
        if !inPreview, window.firstResponder is NSText { return false }

        if welcome.isOpen { return welcome.handleKey(event) }
        if let target = contextTarget { return handleMenuKey(event, on: target.asset) }
        if event.keyCode == 53, openPanel != nil || cardMenu != nil {
            closePanels()
            if cardMenu != nil { dismissCardMenu() }
            return true
        }
        // Their fields take Esc themselves, until a click elsewhere takes the cursor out.
        if event.keyCode == 53, emojiTarget != nil { closeEmojiPanel(); return true }
        if event.keyCode == 53, creating != nil {
            withAnimation(MagpieTheme.menuMotion) { stopCreating() }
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

        // On every page, also one without cards: first the selection, then the search it was made in.
        if event.keyCode == 53, mods.isEmpty {
            guard !inPreview, !selection.isEmpty || search.isOpen else { return false }
            if selection.isEmpty { search.close() } else { selection.clear() }
            return true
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
        case 51, 117: // Delete: out of the collection, as in Photos. ⌘ with it moves to the trash.
            guard !inPreview, currentCollection != nil, !selection.isEmpty else { return false }
            if !event.isARepeat { removeFromCollection(selectedAssets) }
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
        undo.note(assets.count == 1 ? "Copied" : "Copied \(savesLabel(assets.count))")
    }

    private func trashSelection() {
        let assets = selectedAssets
        guard !assets.isEmpty else { return }
        if showsTrash {
            LibraryQuickLook.shared.close()
            confirmDelete(assets)
            return
        }
        // Nothing stays selected. Only Quick Look goes on to the next one, as it has to show something.
        let next = LibraryQuickLook.shared.isOpen && assets.count == 1 ? selection.successor(of: assets[0].id) : nil
        crumble(assets)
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
        undo.note(assets.count == 1 ? "Moved to Trash" : "\(savesLabel(assets.count)) moved to Trash", action: "Move to Trash", isTrashing: true) {
            setTrashed(false, assets)
        } redo: {
            if let open = selectedAsset, assets.contains(where: { $0 === open }) { selectedAsset = nil }
            setTrashed(true, assets)
        }
    }

    private func restoreSelection() { restore(selectedAssets) }

    /// Out of the trash, with ⌘Z.
    private func restore(_ assets: [AssetItem]) {
        guard !assets.isEmpty else { return }
        assets.forEach(restoreAsset)
        selection.clear()
        undo.note(assets.count == 1 ? "Restored" : "\(savesLabel(assets.count)) restored", action: "Restore") {
            setTrashed(true, assets)
        } redo: {
            setTrashed(false, assets)
        }
    }

    private func toggleCollection(_ name: String, of assets: [AssetItem]) {
        guard !assets.isEmpty else { return }
        if assets.allSatisfy({ $0.inCollection(name) }) {
            changeCollections(of: assets, notice: "Removed from \(name)", action: "Remove from Collection") { $0.removeFromCollection(name) }
        } else {
            fill(name, with: assets)
        }
    }

    private func removeFromAllCollections(_ asset: AssetItem) {
        changeCollections(of: [asset], notice: "Removed from all collections", action: "Remove from Collections") {
            $0.setCollections([])
        }
    }

    /// Takes saves out of the open collection; they stay in the library.
    private func removeFromCollection(_ assets: [AssetItem]) {
        guard let name = currentCollection, !assets.isEmpty else { return }
        changeCollections(of: assets, notice: assets.count == 1 ? "Removed from \(name)" : "\(savesLabel(assets.count)) removed from \(name)",
                          action: "Remove from Collection") {
            $0.removeFromCollection(name)
        }
        selection.clear()
    }

    private func cover(of name: String) -> CollectionCover {
        CollectionCover(name: name, emoji: emoji(of: name), coverPath: assets(inCollection: name).first(where: \.hasPicture)?.relativeFilePath)
    }

    private var collectionCovers: [CollectionCover] { collectionNames.map(cover(of:)) }

    /// Collections offered while cards are dragged: the newest first.
    private var dropCollections: [CollectionCover] {
        let saved = activeCollections.map(\.name)
        let known = Set(saved)
        return (saved + collectionNames.filter { !known.contains($0) })
            .filter { $0 != openCollection }
            .map(cover(of:))
    }

    private func dropped(_ assets: [AssetItem], on target: LibraryDrag.Target) {
        switch target {
        case .collection(let name):
            fill(name, with: assets)
        case .newCollection:
            startCreating(.collection, contents: NewCollectionContents(assets: assets))
        case .library, .more:
            break
        }
    }

    /// In Unsorted a save leaves the page as soon as it has a collection.
    private var leavesGrid: Bool { selectedTab == .library && options.category == .unsorted }

    /// Puts saves into a collection, the cards that weren't in it yet fly there (GlassLens).
    private func fill(_ name: String, with assets: [AssetItem]) {
        let new = assets.filter { !$0.inCollection(name) }
        guard !new.isEmpty else { return add(assets, to: name) }
        let showsGrid = selectedAsset == nil && (selectedTab == .library || openCollection != nil)
        guard showsGrid, playLens(name, over: new), leavesGrid else { return add(assets, to: name) }
        // guard showsGrid, wave.play(over: assets, cardsLeave: leavesGrid), leavesGrid else { return add(assets, to: name) }
        // The cards stay until their copies are in the glass and the page is sharp again.
        // DispatchQueue.main.asyncAfter(deadline: .now() + LightWave.cardsLeaveAt) {
        DispatchQueue.main.asyncAfter(deadline: .now() + GlassLens.cardsLeaveAt) {
            add(assets.filter { $0.modelContext != nil && !$0.isDeleted }, to: name)
        }
    }

    @discardableResult
    private func playLens(_ name: String, over assets: [AssetItem]) -> Bool {
        lens.play(name: name, emoji: emoji(of: name), assets: assets,
                  count: self.assets(inCollection: name).count + assets.count, layout: selection.layout,
                  // The Collections icon: one to the left of the middle, less with ‹ before the places.
                  targetX: !selection.isEmpty ? 0 : (openCollection == nil ? -1 : -0.5) * FloatingMetrics.height,
                  isRaised: search.isOpen || (selectedTab == .library || openCollection != nil) && placeOptions.isFiltered)
    }

    private func add(_ assets: [AssetItem], to name: String) {
        guard !assets.isEmpty else { return }
        if assets.allSatisfy({ $0.inCollection(name) }) {
            undo.note("Already in \(name)")
            return
        }
        createCollectionEntity(name)
        changeCollections(of: assets, notice: "Added to \(name)", action: "Add to Collection") { $0.addToCollection(name) }
    }

    private func changeCollections(of assets: [AssetItem], notice: String, action: String, _ change: (AssetItem) -> Void) {
        let before = assets.map { ($0, $0.collectionNames) }
        assets.forEach(change)
        try? modelContext.save()    // autosave can take 10+ s
        let after = assets.map { ($0, $0.collectionNames) }
        func put(_ membership: [(AssetItem, [String])]) {
            for (asset, names) in membership where asset.modelContext != nil && !asset.isDeleted {
                asset.setCollections(names)
            }
            try? modelContext.save()
        }
        undo.note(notice, action: action) { put(before) } redo: { put(after) }
    }
}

#if DEBUG
extension GalleryGridView {
    /// `-debugOpenMenu fullBench`: every scenario of the library and the viewer
    /// once, late frames counted for each (DetailBench). Only for a test store:
    /// it trashes, sorts and filters.
    fileprivate func runFullBench() async {
        guard DebugSeed.storeDirectory != nil else { print("FULL BENCH needs MAGPIE_STORE_DIR"); return }
        let bench = DetailBench.shared
        await bench.beginRun()
        guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
        // This value of the view was made before the store was filled: its own
        // lists are empty, the grid's layout is live.
        var cards: [AssetItem] { selection.layout.items }
        func viewer(_ what: String) { NotificationCenter.default.post(name: .magpieDetailBench, object: what) }
        func hover() async {
            guard let canvas = selection.canvas else { return }
            let area = canvas.convert(canvas.visibleRect, to: nil)
            for i in 0..<90 {
                let t = Double(i) / 90
                let point = NSPoint(x: area.minX + area.width * t, y: area.midY + sin(t * 12) * area.height * 0.35)
                if let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: 0, pressure: 0) {
                    canvas.mouseMoved(with: event)
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }

        // `-debugBench library|panel|pages|emoji|viewer|inspector`: only that part.
        let only = UserDefaults.standard.string(forKey: "debugBench")
        if only == "panel" {
            for i in 1...6 {
                await bench.step("view panel open \(i)") { toggle(.view) }
                await bench.step("view panel close \(i)") { toggle(.view) }
            }
        }
        if only == nil || only == "library" {
        // Library
        await bench.step("idle", 1.5) {}
        await bench.step("scroll cold", 0.4) { await ScrollBench.shared.flicks(4, in: window) }
        await bench.step("scroll warm", 0.4) { await ScrollBench.shared.flicks(4, in: window) }
        await bench.step("hover", 0.2) { await hover() }
        for n in [6, 2, 4] { await bench.step("columns \(n)") { setColumns(n) } }
        await bench.step("view panel open") { toggle(.view) }
        await bench.step("view panel close") { closePanels() }
        await bench.step("add menu open") { toggle(.add) }
        await bench.step("add menu close") { closePanels() }
        await bench.step("web link field") { startCreating(.webLink) }
        await bench.step("web link cancel") { stopCreating() }
        await bench.step("search open") { openSearch() }
        for q in ["s", "se", "seed 1", "seed 12", ""] { await bench.step("search '\(q)'", 0.6) { search.query = q } }
        await bench.step("search close") { search.close() }
        await bench.step("filter color") { withAnimation(MagpieTheme.uiMotion) { options.color = .blue } }
        await bench.step("filter clear") { clearFilters() }
        await bench.step("sort A-Z") { options.sort = .nameAZ }
        await bench.step("sort newest") { options.sort = .mostRecent }
        await bench.step("category trash") { options.category = .trash }
        await bench.step("category all") { options.category = .all }

        // Selection, menus, changes
        await bench.step("select one") { selection.selectAll(); selection.clear(); selection.move(.right, extend: false) }
        await bench.step("select extend", 0.3) {
            for _ in 0..<8 { selection.move(.right, extend: true); try? await Task.sleep(for: .milliseconds(80)) }
        }
        await bench.step("select all") { selection.selectAll() }
        await bench.step("select clear") { selection.clear() }
        await bench.step("card menu open") {
            withAnimation(MagpieTheme.menuMotion) { contextTarget = ContextTarget(asset: cards[3], point: CGPoint(x: 420, y: 380)) }
        }
        await bench.step("card menu close") { dismissContextMenu() }
        let total = cards.count
        await bench.step("trash card", 1.2) { trash([cards[1]]) }
        let afterTrash = cards.count
        await bench.step("undo trash", 1.2) { undo.undoLast() }
        print("CHECK trash \(total) -> \(afterTrash) -> undo \(cards.count)")
        await bench.step("dust", 2.5) { DustEffect.shared.debugDissolve(rect: CGRect(x: 28, y: 120, width: 320, height: 360)) }
        await bench.step("drag files in") { drag.beginFiles(count: 3, home: .library) }
        await bench.step("drag files out") { drag.endFiles() }

        }
        if only == nil || only == "pages" {
        // Pages and windows
        for round in 1...2 {
            await bench.step("page collections \(round)") { show(.collections) }
            await bench.step("collection open \(round)") { show(.collections, collection: "Portfolio refs") }
            await bench.step("collection back \(round)") { show(.collections) }
            await bench.step("page library \(round)") { show(.library) }
        }
        await bench.step("settings open") { openSettings(on: .general) }
        await bench.step("settings close") { closeSettings() }
        await bench.step("shortcuts open") { showShortcuts = true }
        await bench.step("shortcuts close") { showShortcuts = false }
        await bench.step("theme 1") { ThemeStore.shared.toggle() }
        await bench.step("theme 2") { ThemeStore.shared.toggle() }

        }
        if only == nil || only == "emoji" {
        // Naming a collection and its emoji, with real key presses.
        func type(_ characters: String, _ code: UInt16 = 0) async {
            for kind in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(
                    with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
                NSApp.sendEvent(event)
            }
            try? await Task.sleep(for: .milliseconds(80))
        }
        func scrolled(at point: NSPoint) -> [Int] {
            func all(_ view: NSView) -> [NSScrollView] { view.subviews.flatMap { ($0 as? NSScrollView).map { [$0] } ?? all($0) } }
            return all(window.contentView!).filter { $0.convert($0.bounds, to: nil).contains(point) }.map { Int($0.documentVisibleRect.minY) }
        }
        show(.collections)
        try? await Task.sleep(for: .seconds(1))
        await bench.step("collection field") { startCreating(.collection) }
        await bench.step("type name") { for letter in "Gu" { await type(String(letter)) } }
        for round in 1...3 {
            await bench.step("emoji open \(round)") { toggle(.emoji) }
            if round == 1 { try? await Task.sleep(for: .seconds(1)) }    // time for a screenshot
            let grid = NSPoint(x: window.frame.width / 2, y: 260)
            await bench.step("emoji scroll \(round)", 0.4) {
                await ScrollBench.shared.flicks(3, in: window, at: grid)
                await ScrollBench.shared.flicks(3, in: window, at: grid, back: false)
            }
            print("CHECK scrolled: \(scrolled(at: grid))")
            await bench.step("emoji search \(round)") { for letter in "guit" { await type(String(letter)) } }
            if round == 1 { try? await Task.sleep(for: .seconds(1)) }
            await bench.step("emoji pick \(round)") { await type("\r", 36) }
            print("CHECK picked \(newEmoji ?? "none"), panel open: \(openPanel == .emoji)")
        }
        await bench.step("type more") { await type("x") }
        print("CHECK name: \((window.firstResponder as? NSTextView)?.string ?? "no field")")
        await bench.step("emoji open, Esc") { toggle(.emoji); try? await Task.sleep(for: .milliseconds(500)); await type("\u{1B}", 53) }
        print("CHECK after Esc, panel open: \(openPanel == .emoji), naming: \(creating != nil)")
        func click(_ point: NSPoint) async {
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                NSApp.sendEvent(event)
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        let middle = window.frame.width / 2
        await bench.step("emoji open, click") { toggle(.emoji) }
        await bench.step("emoji group") { await click(NSPoint(x: middle + 100, y: 98)) }
        print("CHECK group clicked, scrolled: \(scrolled(at: NSPoint(x: middle, y: 260)))")
        try? await Task.sleep(for: .seconds(1))
        await bench.step("emoji click") { await click(NSPoint(x: middle, y: 260)) }
        print("CHECK clicked \(newEmoji ?? "none"), panel open: \(openPanel == .emoji)")
        toggle(.emoji)
        try? await Task.sleep(for: .milliseconds(500))
        await click(NSPoint(x: 40, y: 300))
        try? await Task.sleep(for: .milliseconds(500))
        print("CHECK after click outside, panel open: \(openPanel == .emoji), naming: \(creating != nil)")
        await bench.step("collection made") { await type("\r", 36) }
        print("CHECK made: \(savedCollections.map { "\($0.emoji ?? "-") \($0.name)" }.sorted())")
        await bench.step("change emoji open") { withAnimation(MagpieTheme.menuMotion) { emojiTarget = EmojiTarget(name: "Gux", point: CGPoint(x: 500, y: 300)) } }
        try? await Task.sleep(for: .seconds(1))
        await bench.step("change emoji close") { closeEmojiPanel() }

        }
        if only == nil || only == "viewer" {
        // Viewer
        let images = cards.filter { $0.assetType == .image }
        for round in 1...2 {
            await bench.step("open \(round)", 1.2) { selectedAsset = images[round * 3] }
            for i in 1...3 { await bench.step("next \(round).\(i)", 0.7) { viewer("next") } }
            await bench.step("prev \(round)", 0.7) { viewer("prev") }
            await bench.step("zoom in \(round)") { viewer("zoom") }
            await bench.step("zoom out \(round)") { viewer("zoom") }
            await bench.step("inspector show \(round)") { viewer("inspector") }
            await bench.step("next + insp \(round)", 0.7) { viewer("next") }
            await bench.step("key repeat \(round)", 0.5) {
                for _ in 0..<15 { viewer("next"); try? await Task.sleep(for: .milliseconds(70)) }
            }
            await bench.step("collections menu \(round)") {
                if let asset = selectedAsset {
                    withAnimation(MagpieTheme.menuMotion) { cardMenu = .membership(asset, point: CGPoint(x: 700, y: 400)) }
                }
            }
            await bench.step("collections menu x \(round)") { dismissCardMenu() }
            await bench.step("inspector hide \(round)") { viewer("inspector") }
            await bench.step("close \(round)", 1.2) { selectedAsset = nil }
        }
        }
        if only == nil || only == "inspector" {
            // The inspector with a long prompt, in a window too low for it.
            var frame = window.frame
            frame.size.height = 560
            window.setFrame(frame, display: true)
            let picture = cards.first { $0.assetType == .image }
            picture?.prompt = String(repeating: "Angled close-up product mockup of a black smartphone on a plain light grey background. ", count: 6)
            picture?.tags = ["mobile app", "onboarding ui", "dark mode", "bright blue", "phone mockup", "modern minimal"]
            selectedAsset = picture
            try? await Task.sleep(for: .seconds(1))
            viewer("inspector")
            try? await Task.sleep(for: .seconds(1))
            for round in 1...3 {
                await bench.step("inspector scroll \(round)", 0.3) {
                    await ScrollBench.shared.flicks(2, in: window, at: NSPoint(x: window.frame.width - 150, y: 200))
                }
            }
        }
        bench.finish()
        exit(0)
    }
}
#endif

/// A save that is being deleted in the viewer.
private struct LeavingSave {
    let asset: AssetItem
    let delete: () -> Void
}

// MARK: - Undo of a deleted collection

/// What a deleted collection was, kept for Undo: the object itself can't come back.
private struct DeletedCollection {
    let id: UUID
    let name: String
    let dateAdded: Date
    let libraryID: UUID?
    let emoji: String?
    let designLanguage: String?
    let designLanguageDate: Date?

    init(_ collection: AssetCollection) {
        id = collection.id
        name = collection.name
        dateAdded = collection.dateAdded
        libraryID = collection.libraryID
        emoji = collection.emoji
        designLanguage = collection.designLanguage
        designLanguageDate = collection.designLanguageDate
    }

    /// The same id: "New saves" in Settings points at it.
    func restored() -> AssetCollection {
        let collection = AssetCollection(name: name, libraryID: libraryID)
        collection.id = id
        collection.dateAdded = dateAdded
        collection.emoji = emoji
        collection.designLanguage = designLanguage
        collection.designLanguageDate = designLanguageDate
        return collection
    }
}
