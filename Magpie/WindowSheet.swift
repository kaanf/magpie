//
//  WindowSheet.swift
//  Magpie
//
//  Dialogs: a glass card in the middle of the window, the page a little paler, Esc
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
    let onDismiss: () -> Void
    @ViewBuilder let sheet: () -> Sheet

    @State private var escMonitor: Any?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .overlay {
                ZStack {
                    if isPresented {
                        // Light: a faded page leaves the glass nothing to blur.
                        MagpieTheme.scrim.opacity(0.3)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: onDismiss)
                            .transition(.opacity)
                        sheet()
                            .environment(\.sheetDismiss, SheetDismissAction(action: onDismiss))
                            // Keeps off the window's buttons, its edges and the bottom menu.
                            .padding(.horizontal, 24)
                            .padding(.top, 44)
                            .padding(.bottom, FloatingMetrics.bottomMargin + FloatingMetrics.height + FloatingMetrics.gap)
                            // No scale: the blur scales in jerks.
                            .transition(.opacity)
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
            onDismiss: { isPresented.wrappedValue = false },
            sheet: content
        ))
    }

    /// Item-driven variant of `windowSheet(isPresented:)`.
    func windowSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        modifier(WindowSheetPresenter(
            isPresented: item.wrappedValue != nil,
            onDismiss: { item.wrappedValue = nil },
            sheet: {
                if let value = item.wrappedValue { content(value) }
            }
        ))
    }
}
