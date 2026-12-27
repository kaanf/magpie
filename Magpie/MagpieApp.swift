//
//  MagpieApp.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import SwiftData

@main
struct MagpieApp: App {
    /// Window size on first launch — matches Manather.
    static let defaultWindowSize = CGSize(width: 1100, height: 700)

    // Shared with ContentView via the same AppStorage key.
    @AppStorage("uiZoom") private var uiZoom: Double = 1.0

    init() {
        // Launched while another app is in use, macOS may not activate Magpie,
        // and then no window is created at all. Ask for it the way a click on
        // the Dock icon does.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard !NSApp.windows.contains(where: { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) else { return }
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
    }

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            AssetItem.self,
            AssetCollection.self,
            Board.self,
            BoardItem.self,
            Library.self,
        ])
        // Own store file. The app isn't sandboxed, so the default location
        // (~/Library/Application Support/default.store) is shared by every
        // unsandboxed SwiftData app — including Manather, which Magpie forked from.
        let modelConfiguration = ModelConfiguration(
            schema: schema,
            url: MagpieApp.storeURL
        )

        func makeContainer() throws -> ModelContainer {
            try ModelContainer(for: schema, configurations: [modelConfiguration])
        }

        do {
            return try makeContainer()
        } catch {
            // The on-disk database couldn't be opened: an older app version, a
            // failed migration, a full disk, a damaged file. Never delete it.
            // Move it to a dated backup, start fresh so the app still opens, and
            // tell the user where the backup is (`presentStoreIssue`).
            print("ModelContainer failed to open (\(error)).")
            if let backup = MagpieApp.backUpStore(at: modelConfiguration.url) {
                MagpieApp.storeIssue = .movedToBackup(backup)
                if let container = try? makeContainer() { return container }
            }
            // The store couldn't be moved, or a new one can't be written either:
            // leave the files alone and run from memory for this session.
            MagpieApp.storeIssue = .inMemory(backup: MagpieApp.storeIssue?.backup)
            let memoryConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try! ModelContainer(for: schema, configurations: [memoryConfig])
        }
    }()

    /// ~/Library/Application Support/Magpie/Magpie.store
    static let storeURL: URL = {
        var dir = URL.applicationSupportDirectory.appendingPathComponent("Magpie", isDirectory: true)
        #if DEBUG || SCROLLBENCH
        // Test store for large-library measurements (DebugSeed.swift).
        if let testDir = DebugSeed.storeDirectory { dir = testDir }
        #endif
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("Magpie.store")
    }()

    // MARK: Database that won't open

    private enum StoreIssue {
        case movedToBackup(URL)
        /// Nothing is saved this session. `backup` is set if the old store was moved.
        case inMemory(backup: URL?)

        var backup: URL? {
            switch self {
            case .movedToBackup(let url): return url
            case .inMemory(let url): return url
            }
        }
    }

    private static var storeIssue: StoreIssue?

    /// Moves the store and its SQLite companions (recent changes can live only in
    /// `-wal`) to `Backups/<date>/` beside it. All or nothing: on any failure the
    /// files go back where they were. Returns the backup folder.
    private static func backUpStore(at storeURL: URL) -> URL? {
        let fileManager = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folder = storeURL.deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
            .appendingPathComponent(formatter.string(from: Date()), isDirectory: true)

        var moved: [(from: URL, to: URL)] = []
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            for suffix in ["", "-wal", "-shm"] {
                let source = URL(fileURLWithPath: storeURL.path + suffix)
                guard fileManager.fileExists(atPath: source.path) else { continue }
                let target = folder.appendingPathComponent(source.lastPathComponent)
                try fileManager.moveItem(at: source, to: target)
                moved.append((source, target))
            }
            return moved.isEmpty ? nil : folder
        } catch {
            print("Couldn't back up the store (\(error)).")
            for (source, target) in moved.reversed() { try? fileManager.moveItem(at: target, to: source) }
            return nil
        }
    }

    /// Tells the user, once, that their library didn't open and where it is.
    static func presentStoreIssue() {
        guard let issue = storeIssue else { return }
        storeIssue = nil
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Magpie couldn't open your library"
        switch issue {
        case .movedToBackup:
            alert.informativeText = "Nothing was deleted. Your library's database was moved to a backup folder, and Magpie started with an empty library. Your images and videos are still on this Mac."
        case .inMemory:
            alert.informativeText = "Nothing was deleted, but Magpie can't write its database right now. Anything you add will be lost when you quit. Check that your disk has free space, then reopen Magpie."
        }
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: issue.backup == nil ? "Show Database" : "Show Backup")
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([issue.backup ?? storeURL])
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                // Narrowest window where the centred tabs keep their labels
                // and the filter row still fits.
                .frame(minWidth: 720, minHeight: 480)
                // No scroll bars anywhere in the app (owner's call). Set once
                // here: every scroll view and sheet below inherits it.
                .scrollIndicators(.never)
        }
        .windowStyle(.hiddenTitleBar)
        // Always start with the window: macOS otherwise restores "no window"
        // after a session that ended with it closed. (Its size is kept anyway.)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.presented)
        .windowResizability(.contentMinSize)
        .modelContainer(sharedModelContainer)
        .defaultSize(Self.defaultWindowSize)
        .commands {
            // The app draws its own settings/about window (an in-window
            // overlay), so there is no `Settings` scene — and without one macOS
            // leaves "Settings…" out of the Magpie menu. Add both items back
            // and route them to the in-app window.
            CommandGroup(replacing: .appInfo) {
                Button("About Magpie") {
                    NotificationCenter.default.post(name: .magpieOpenSettings, object: SettingsTab.about)
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    NotificationCenter.default.post(name: .magpieOpenSettings, object: SettingsTab.general)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            MagpieCommands()
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(after: .sidebar) {
                Button("Zoom In") {
                    uiZoom = min(uiZoom + 0.1, 1.6)
                }
                .keyboardShortcut(ZoomInKey.shortcut)

                Button("Zoom Out") {
                    uiZoom = max(uiZoom - 0.1, 0.7)
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Actual Size") {
                    uiZoom = 1.0
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()
            }
        }
    }
}
