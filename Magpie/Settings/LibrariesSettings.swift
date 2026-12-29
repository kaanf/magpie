//
//  LibrariesSettings.swift
//  Magpie
//
//  Settings → Libraries: open, rename, export and delete libraries, what they
//  take on disk, and the trash. Changes the active library through the shared
//  AppStorage key. (18.3, 18.7)
//

import SwiftUI
import AppKit
import SwiftData
import UniformTypeIdentifiers

struct LibrariesSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(SettingsOverlays.self) private var overlays
    @Query(sort: \Library.dateCreated) private var libraries: [Library]
    @AppStorage(LibraryManager.activeKey) private var activeLibraryIDString = ""
    @AppStorage(TrashCleaner.daysKey) private var trashDays = 0

    @State private var summaries: [UUID: LibrarySummary] = [:]
    @State private var renamingID: UUID?

    private static let trashOptions = [("Never", 0), ("After 7 days", 7), ("After 30 days", 30), ("After 90 days", 90)]

    private var activeID: UUID? { UUID(uuidString: activeLibraryIDString) }
    private var activeLibrary: Library? { libraries.first { $0.id == activeID } ?? libraries.first }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            VStack(alignment: .leading, spacing: SettingsMetrics.groupSpacing) {
                SettingsGroup {
                    ForEach(Array(libraries.enumerated()), id: \.element.id) { index, library in
                        if index > 0 { SettingsDivider() }
                        if renamingID == library.id {
                            RenameRow(name: library.name, onCancel: stopRenaming) { rename(library, to: $0) }
                        } else {
                            LibraryRow(library: library, summary: summaries[library.id] ?? LibrarySummary(),
                                       isActive: library.id == activeLibrary?.id,
                                       onOpen: { open(library) }, menu: { menu(for: library) })
                        }
                    }
                }
                HStack(spacing: 8) {
                    PillButton(title: "New library", action: createLibrary)
                    PillButton(title: "Import .zip", role: .quiet, action: importLibrary)
                }
            }

            VStack(alignment: .leading, spacing: SettingsMetrics.groupSpacing) {
                StorageSection(library: activeLibrary)
                SettingsGroup {
                    SettingsRow(title: "Empty trash automatically", subtitle: "In every library, checked when Offprint opens") {
                        PopUpMenu(title: Self.trashOptions.first { $0.1 == trashDays }?.0 ?? "Never", width: 148) {
                            ForEach(Self.trashOptions, id: \.1) { label, days in
                                Button { trashDays = days } label: {
                                    if days == trashDays { Label(label, systemImage: "checkmark") } else { Text(label) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .task(id: libraries.map(\.id)) { summaries = LibrarySummary.all(libraries, context: modelContext) }
        .onDisappear(perform: stopRenaming)
    }

    private func menu(for library: Library) -> [MenuEntry] {
        var entries: [MenuEntry] = []
        if library.id != activeLibrary?.id { entries.append(.action("Open") { open(library) }) }
        entries.append(.action("Rename") { startRenaming(library) })
        entries.append(.action("Export as .zip") { export(library) })
        // The last library can't be deleted.
        if libraries.count > 1 {
            entries.append(.divider("delete"))
            entries.append(.action("Delete", destructive: true) { askToDelete(library) })
        }
        return entries
    }

    // MARK: Actions

    private func open(_ library: Library) {
        guard library.id != activeID else { return }
        activeLibraryIDString = library.id.uuidString
    }

    private func createLibrary() {
        let library = Library(name: LibraryManager.uniqueName("New Library", context: modelContext))
        modelContext.insert(library)
        activeLibraryIDString = library.id.uuidString
        startRenaming(library)
    }

    private func startRenaming(_ library: Library) {
        renamingID = library.id
        overlays.onEscape = stopRenaming
    }

    private func stopRenaming() {
        guard renamingID != nil else { return }
        renamingID = nil
        overlays.onEscape = nil
    }

    private func rename(_ library: Library, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let isTaken = libraries.contains {
                $0.id != library.id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
            }
            library.name = isTaken ? LibraryManager.uniqueName(trimmed, context: modelContext) : trimmed
        }
        stopRenaming()
    }

    private func askToDelete(_ library: Library) {
        let summary = summaries[library.id] ?? LibrarySummary()
        overlays.question = Question(
            title: "Delete \(library.name)?",
            message: "Its \(summary.savesText) and \(summary.collectionsText) are removed for good. This can't be undone.",
            pictures: LibraryPictures.latest(4, in: library.id, context: modelContext),
            confirm: "Delete"
        ) { delete(library) }
    }

    private func delete(_ library: Library) {
        guard libraries.count > 1 else { return }
        let assets = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
        for asset in assets where asset.libraryID == library.id {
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

    private func export(_ library: Library) {
        let assets = ((try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? [])
            .filter { $0.libraryID == library.id && !$0.isDeleted && !$0.isTrash }
        let collections = ((try? modelContext.fetch(FetchDescriptor<AssetCollection>())) ?? [])
            .filter { $0.libraryID == library.id }
        LibraryArchive.export(libraryName: library.name, assets: assets, collections: collections)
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

// MARK: - One library

private struct LibrarySummary {
    var saves = 0
    var collections = 0
    /// Its newest pictures, up to four.
    var pictures: [String] = []

    var savesText: String { "\(saves) \(saves == 1 ? "save" : "saves")" }
    var collectionsText: String { "\(collections) \(collections == 1 ? "collection" : "collections")" }

    static func all(_ libraries: [Library], context: ModelContext) -> [UUID: LibrarySummary] {
        var result: [UUID: LibrarySummary] = [:]
        for library in libraries {
            result[library.id] = LibrarySummary(pictures: LibraryPictures.latest(4, in: library.id, context: context))
        }
        for asset in (try? context.fetch(FetchDescriptor<AssetItem>())) ?? [] where !asset.isDeleted && !asset.isTrash && asset.isShownInApp {
            if let id = asset.libraryID { result[id]?.saves += 1 }
        }
        for collection in (try? context.fetch(FetchDescriptor<AssetCollection>())) ?? [] where !collection.isDeleted {
            if let id = collection.libraryID { result[id]?.collections += 1 }
        }
        return result
    }
}

private struct LibraryRow: View {
    let library: Library
    let summary: LibrarySummary
    let isActive: Bool
    let onOpen: () -> Void
    let menu: () -> [MenuEntry]

    @Environment(SettingsOverlays.self) private var overlays
    @State private var menuButton: CGRect = .zero

    var body: some View {
        HStack(spacing: 12) {
            LibraryCover(pictures: summary.pictures)
            VStack(alignment: .leading, spacing: 1) {
                Text(library.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ControlColor.ink)
                Text("\(summary.savesText) in \(summary.collectionsText)")
                    .font(.system(size: 12))
                    .foregroundStyle(MagpieTheme.floatingMuted)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            if isActive {
                StatusText(text: "Current")
            } else {
                SmallPill(title: "Open", action: onOpen)
            }

            Button {
                overlays.menu = .init(entries: menu(), anchor: menuButton)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MagpieTheme.floatingMuted)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SettingsOverlays.space)) } action: { menuButton = $0 }
            .padding(.trailing, -8)
            .accessibilityLabel("More for \(library.name)")
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .frame(height: SettingsMetrics.row)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onOpen)
    }
}

/// Four of the library's pictures in a rounded square.
private struct LibraryCover: View {
    let pictures: [String]

    var body: some View {
        Grid(horizontalSpacing: 1.5, verticalSpacing: 1.5) {
            GridRow { picture(0); picture(1) }
            GridRow { picture(2); picture(3) }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func picture(_ index: Int) -> some View {
        if pictures.indices.contains(index) {
            Color.clear
                .overlay { CachedImageView(relativePath: pictures[index], maxSize: 200, contentMode: .fill, placeholderTint: ControlColor.fill) }
                .clipped()
        } else {
            ControlColor.fill
        }
    }
}

private struct RenameRow: View {
    @State private var name: String
    let onCancel: () -> Void
    let onRename: (String) -> Void
    @FocusState private var isFocused: Bool

    init(name: String, onCancel: @escaping () -> Void, onRename: @escaping (String) -> Void) {
        _name = State(initialValue: name)
        self.onCancel = onCancel
        self.onRename = onRename
    }

    var body: some View {
        HStack(spacing: 8) {
            TextField("Library name", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(ControlColor.ink)
                .focused($isFocused)
                .onSubmit { onRename(name) }
                .padding(.horizontal, 12)
                .fieldBox(focused: isFocused)
                .padding(.trailing, 4)
            SmallPill(title: "Cancel", action: onCancel)
            SmallPill(title: "Rename", role: .primary) { onRename(name) }
                .disabled(name.allSatisfy(\.isWhitespace))
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .frame(height: SettingsMetrics.row)
        .onAppear { DispatchQueue.main.async { isFocused = true } }
    }
}

// MARK: - Storage

private struct StorageSection: View {
    let library: Library?

    @Environment(\.modelContext) private var modelContext
    @State private var storage: LibraryStorage?
    @State private var isClearing = false
    @State private var wasCleared = false

    private var isCacheEmpty: Bool { wasCleared || storage?.cache == 0 }

    var body: some View {
        SettingsSection("Storage, \(library?.name ?? "this library")") {
            usage
            SettingsDivider()
            SettingsRow(title: cacheTitle, subtitle: isCacheEmpty ? "It fills again as you browse" : "Thumbnails and web pages. Your files stay.") {
                SmallPill(title: isClearing ? "Clearing…" : "Clear cache", action: clearCache)
                    .disabled(isClearing || isCacheEmpty || storage == nil)
            }
        }
        .task(id: library?.id) { await measure() }
    }

    private var usage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(storage.map { Self.text($0.total) } ?? "…")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(ControlColor.ink)
                Spacer()
                SmallPill(title: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([FileManagerHelper.assetsDirectory])
                }
            }
            bar
                .frame(height: 12)
                .clipShape(Capsule())
                .padding(.top, 12)
                .padding(.bottom, 10)
            FlowLayout(spacing: 20) {
                ForEach(parts, id: \.name) { part in
                    HStack(spacing: 6) {
                        Circle().fill(part.color).frame(width: 8, height: 8)
                        Text("\(part.name) \(Self.text(part.bytes))")
                            .font(.system(size: 13))
                            .foregroundStyle(MagpieTheme.floatingMuted)
                    }
                }
            }
            .frame(minHeight: 18)
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.top, 14)
        .padding(.bottom, 16)
    }

    private var bar: some View {
        GeometryReader { geometry in
            let gap: CGFloat = 2, least: CGFloat = 3
            let free = geometry.size.width - gap * CGFloat(max(parts.count - 1, 0)) - least * CGFloat(parts.count)
            let total = max(parts.reduce(0) { $0 + Double($1.bytes) }, 1)
            HStack(spacing: gap) {
                ForEach(parts, id: \.name) { part in
                    Rectangle().fill(part.color).frame(width: least + max(0, free) * Double(part.bytes) / total)
                }
            }
        }
        .background(ControlColor.fill)
        .accessibilityHidden(true)
    }

    private var parts: [(name: String, bytes: Int64, color: Color)] {
        guard let storage else { return [] }
        return [
            ("Images", storage.images, Color(red: 59/255, green: 130/255, blue: 246/255)),
            ("Videos", storage.videos, Color(red: 142/255, green: 78/255, blue: 198/255)),
            ("Thumbnails", storage.thumbnails, Color(red: 245/255, green: 184/255, blue: 61/255)),
            ("Web cache", storage.webCache, Color(red: 152/255, green: 152/255, blue: 157/255)),
        ].filter { $0.1 > 0 }
    }

    private var cacheTitle: String {
        if isCacheEmpty { return "Cache, empty" }
        return storage.map { "Cache, \(Self.text($0.cache))" } ?? "Cache"
    }

    private static func text(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func clearCache() {
        guard !isClearing else { return }
        isClearing = true
        Task {
            await AppCache.clear()
            await measure()   // show the freed space
            isClearing = false
            wasCleared = true
        }
    }

    private func measure() async {
        let assets = (try? modelContext.fetch(FetchDescriptor<AssetItem>())) ?? []
        // Path and "is a video" of the library's files.
        let files: [(String, Bool)] = assets
            .filter { $0.libraryID == library?.id && !$0.isDeleted && !$0.relativeFilePath.isEmpty }
            .map { ($0.relativeFilePath, $0.assetType == .video) }
        let webCache = WebCache.directory
        let result = await Task.detached(priority: .utility) { LibraryStorage.measure(files, webCache: webCache) }.value
        withAnimation(MagpieTheme.uiMotion) { storage = result }
    }
}

private struct LibraryStorage {
    var images: Int64 = 0
    var videos: Int64 = 0
    var thumbnails: Int64 = 0
    var webCache: Int64 = 0

    var total: Int64 { images + videos + thumbnails + webCache }
    /// Everything "Clear cache" frees.
    var cache: Int64 { thumbnails + webCache }

    nonisolated static func measure(_ files: [(String, Bool)], webCache: URL) -> LibraryStorage {
        func size(_ url: URL) -> Int64 {
            (try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize).map { Int64($0) } ?? 0
        }
        func folderSize(_ folder: URL) -> Int64 {
            var total: Int64 = 0
            if let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) {
                for case let url as URL in files { total += size(url) }
            }
            return total
        }
        var result = LibraryStorage(thumbnails: folderSize(ThumbnailPipeline.directory), webCache: folderSize(webCache))
        for (path, isVideo) in files {
            let bytes = size(FileManagerHelper.absolutePath(for: path))
            if isVideo { result.videos += bytes } else { result.images += bytes }
        }
        return result
    }
}
