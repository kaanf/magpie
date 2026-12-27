//
//  EmojiPicker.swift
//  Magpie
//
//  Opens the Mac's own emoji window ("Redesign flow" → 10.1, 10.3). macOS puts
//  the chosen emoji into the focused text view, so an invisible one stands
//  where the window should point and hands the emoji over.
//

import AppKit
import SwiftUI

struct EmojiPicker: NSViewRepresentable {
    /// Set to true to open the window; false again once it is over.
    @Binding var isPresented: Bool
    let onPick: (String) -> Void

    func makeNSView(context: Context) -> EmojiInputView { EmojiInputView(frame: .zero) }

    func updateNSView(_ view: EmojiInputView, context: Context) {
        view.onFinish = { emoji in
            isPresented = false
            if let emoji { onPick(emoji) }
        }
        if isPresented { view.open() }
    }

    static func dismantleNSView(_ view: EmojiInputView, coordinator: ()) { view.stopWaiting() }
}

final class EmojiInputView: NSTextView {
    /// The emoji, or nil when something else was typed or clicked.
    var onFinish: ((String?) -> Void)?

    private var isWaiting = false
    private var clickMonitor: Any?

    func open() {
        guard !isWaiting else { return }
        isWaiting = true
        drawsBackground = false
        insertionPointColor = .clear
        // Next turn: on the first update the view is not in the window yet.
        DispatchQueue.main.async { [weak self] in
            guard let self, isWaiting else { return }
            guard let window else { return finish(nil) }
            window.makeFirstResponder(self)
            NSApp.orderFrontCharacterPalette(nil)
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                if let self, event.window === self.window { finish(nil) }
                return event
            }
        }
    }

    func stopWaiting() {
        isWaiting = false
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    private func finish(_ emoji: String?) {
        guard isWaiting else { return }
        stopWaiting()
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
        onFinish?(emoji)
    }

    // Everything typed ends here; the view itself never holds text.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        finish(text.first.flatMap { $0.isEmoji ? String($0) : nil })
    }

    override func doCommand(by selector: Selector) { finish(nil) }

    /// Where the emoji window points.
    override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        window?.convertToScreen(convert(bounds, to: nil)) ?? .zero
    }

    // Lets clicks through to what it lies on.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private extension Character {
    /// Digits and # count as emoji to Unicode unless a second scalar follows.
    var isEmoji: Bool {
        guard let first = unicodeScalars.first, first.properties.isEmoji else { return false }
        return first.value > 0x238C || unicodeScalars.count > 1
    }
}
