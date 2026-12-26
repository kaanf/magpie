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
            // The on-disk database couldn't be opened — usually because the data
            // model changed since it was last written, or the store got corrupted.
            // Instead of crashing on every launch (which would lock the user out
            // of the app entirely), move the old store aside and start fresh.
            print("ModelContainer failed to open (\(error)). Resetting local store.")
            MagpieApp.resetStore(for: modelConfiguration)

            do {
                return try makeContainer()
            } catch {
                // Last resort: keep the app usable this session with an in-memory store.
                print("Reset did not help (\(error)). Falling back to in-memory store.")
                let memoryConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                return try! ModelContainer(for: schema, configurations: [memoryConfig])
            }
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

    /// Deletes the SwiftData store files so a fresh, compatible store can be created.
    private static func resetStore(for configuration: ModelConfiguration) {
        let storeURL = configuration.url
        let fileManager = FileManager.default
        // SwiftData/SQLite keeps companion files alongside the main store.
        for suffix in ["", "-shm", "-wal"] {
            let url = URL(fileURLWithPath: storeURL.path + suffix)
            try? fileManager.removeItem(at: url)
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
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(after: .sidebar) {
                Button("Zoom In") {
                    uiZoom = min(uiZoom + 0.1, 1.6)
                }
                .keyboardShortcut("+", modifiers: .command)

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
