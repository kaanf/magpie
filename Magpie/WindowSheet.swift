//
//  WindowSheet.swift
//  Magpie
//
//  Dialogs: a card in the middle of the window, the page faded behind it, Esc
//  or a click beside it closes. Replaces SwiftUI's `.sheet`, whose card and
//  dimming macOS draws its own way.
//
//  Sheets close themselves through `@Environment(\.sheetDismiss)` (the system
//  `dismiss` action only works for system presentations).
//

import SwiftUI
import AppKit

// MARK: - Dismiss action

struct SheetDismissAction {
    let action: () -> Void
    func callAsFunction() { action() }
}

private struct SheetDismissKey: EnvironmentKey {
    static let defaultValue = SheetDismissAction {}
}

extension EnvironmentValues {
    /// Closes the sheet this view is presented in.
    var sheetDismiss: SheetDismissAction {
        get { self[SheetDismissKey.self] }
        set { self[SheetDismissKey.self] = newValue }
    }
}

// MARK: - Presentation

private struct WindowSheetPresenter<Sheet: View>: ViewModifier {
    let isPresented: Bool
    let scrim: Double
    let onDismiss: () -> Void
    @ViewBuilder let sheet: () -> Sheet

    @State private var escMonitor: Any?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .overlay {
                ZStack {
                    if isPresented {
                        MagpieTheme.scrim.opacity(scrim)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: onDismiss)
                            .transition(.opacity)
                        sheet()
                            .environment(\.sheetDismiss, SheetDismissAction(action: onDismiss))
                            // Keeps off the edges of a small window.
                            .padding(24)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .animation(MagpieTheme.menuMotion, value: isPresented)
            }
            .onChange(of: isPresented) { _, shown in
                shown ? startEscMonitor() : stopEscMonitor()
            }
            .onDisappear { stopEscMonitor() }
    }

    private func startEscMonitor() {
        stopEscMonitor()
        WindowSheetStack.open.append(id)
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // 53 = Esc. A question can lie over a dialog: only the one on top closes.
            if event.keyCode == 53, WindowSheetStack.open.last == id { onDismiss(); return nil }
            return event
        }
    }

    private func stopEscMonitor() {
        if let escMonitor { NSEvent.removeMonitor(escMonitor) }
        escMonitor = nil
        WindowSheetStack.open.removeAll { $0 == id }
    }
}

/// The dialogs on screen, the last one on top.
private enum WindowSheetStack {
    static var open: [UUID] = []
}

extension View {
    /// Presents `content` as a dialog in the middle of the window.
    func windowSheet<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        modifier(WindowSheetPresenter(
            isPresented: isPresented.wrappedValue,
            scrim: 1,
            onDismiss: { isPresented.wrappedValue = false },
            sheet: content
        ))
    }

    /// Item-driven variant of `windowSheet(isPresented:)`. A dialog with the
    /// menus' blur needs a light `scrim`: a faded page leaves nothing to blur.
    func windowSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        scrim: Double = 1,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        modifier(WindowSheetPresenter(
            isPresented: item.wrappedValue != nil,
            scrim: scrim,
            onDismiss: { item.wrappedValue = nil },
            sheet: {
                if let value = item.wrappedValue { content(value) }
            }
        ))
    }
}
