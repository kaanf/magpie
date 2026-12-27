//
//  GlobalHotKey.swift
//  Magpie
//
//  A system-wide hotkey (works even when magpie is in the background) plus the
//  interactive screenshot capture it triggers. Uses Carbon's RegisterEventHotKey
//  — unlike a global NSEvent monitor, it does not need Accessibility permission.
//

import SwiftUI
import AppKit
import Carbon.HIToolbox
import SwiftData

// MARK: - Modifier helpers

enum HotKeyModifiers {
    /// NSEvent modifier flags → Carbon modifier mask (for RegisterEventHotKey).
    static func carbon(from flags: NSEvent.ModifierFlags) -> Int {
        var mask = 0
        if flags.contains(.command) { mask |= cmdKey }
        if flags.contains(.shift)   { mask |= shiftKey }
        if flags.contains(.option)  { mask |= optionKey }
        if flags.contains(.control) { mask |= controlKey }
        return mask
    }

    /// A readable label like "⌘⇧7" for the given Carbon modifiers + key.
    static func displayString(carbonModifiers: Int, keyLabel: String) -> String {
        var s = ""
        if carbonModifiers & controlKey != 0 { s += "⌃" }
        if carbonModifiers & optionKey  != 0 { s += "⌥" }
        if carbonModifiers & shiftKey   != 0 { s += "⇧" }
        if carbonModifiers & cmdKey     != 0 { s += "⌘" }
        return s + keyLabel.uppercased()
    }
}

// MARK: - Hotkey manager

final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    /// Called on the main thread whenever the registered hotkey is pressed.
    var onTrigger: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    private init() {}

    /// (Re)register the hotkey. Pass `enabled: false` or an empty keyCode to clear it.
    func update(keyCode: Int, carbonModifiers: Int, enabled: Bool) {
        unregister()
        guard enabled, keyCode > 0, carbonModifiers != 0 else { return }

        installHandlerIfNeeded()

        let hotKeyID = EventHotKeyID(signature: fourCharCode("MNTH"), id: 1)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode),
            UInt32(carbonModifiers),
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
        } else {
            print("RegisterEventHotKey failed: \(status)")
        }
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: OSType(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { manager.onTrigger?() }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
    }

    private func fourCharCode(_ string: String) -> FourCharCode {
        var result: FourCharCode = 0
        for scalar in string.unicodeScalars.prefix(4) {
            result = (result << 8) + FourCharCode(scalar.value & 0xFF)
        }
        return result
    }
}

// MARK: - Screenshot capture

@MainActor
enum ScreenshotCapture {
    /// Launches the native interactive screenshot UI (crosshair / window picker).
    /// When the user finishes a selection, the captured image is added to the
    /// library. Cancelling produces no file and adds nothing.
    static func captureInteractive(into context: ModelContext) {
        // Capture the container (Sendable), not the context (non-Sendable): the
        // Process termination handler is an @Sendable closure that runs off the
        // main thread, so it can't carry a ModelContext across the boundary.
        let container = context.container
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("magpie-shot-\(UUID().uuidString).png")

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -i interactive selection, -o no shadow on window captures.
        task.arguments = ["-i", "-o", tmpURL.path]
        task.terminationHandler = { _ in
            defer { try? FileManager.default.removeItem(at: tmpURL) }
            guard FileManager.default.fileExists(atPath: tmpURL.path),
                  let data = try? Data(contentsOf: tmpURL) else {
                return // user cancelled the selection
            }
            // Save the PNG screencapture produced byte-for-byte — no re-encode,
            // so full resolution and colour profile are preserved.
            Task { @MainActor in
                let stamp = Self.timestamp()
                AssetIngest.ingestImageData(data, ext: "png", title: "Screenshot \(stamp)", into: container.mainContext)
            }
        }

        do {
            try task.run()
        } catch {
            print("screencapture failed to launch: \(error)")
        }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, HH.mm.ss"
        return formatter.string(from: Date())
    }
}
