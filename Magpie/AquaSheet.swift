//
//  AquaSheet.swift
//  Magpie
//
//  Aqua-style window sheets (design: Cape → "Golden Gate × Aqua" → 04): the
//  dialog drops down from the toolbar's lower edge with square top corners,
//  the window content below dims, Esc cancels. Replaces SwiftUI's `.sheet`,
//  which on Golden Gate floats a card in the middle of the window.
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
    /// Closes the Aqua sheet this view is presented in.
    var sheetDismiss: SheetDismissAction {
        get { self[SheetDismissKey.self] }
        set { self[SheetDismissKey.self] = newValue }
    }
}

// MARK: - Presentation

private struct AquaSheetPresenter<Sheet: View>: ViewModifier {
    let isPresented: Bool
    let onDismiss: () -> Void
    @ViewBuilder let sheet: () -> Sheet

    @State private var escMonitor: Any?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    // Modal, like a real sheet: the window below dims and
                    // ignores clicks. The dim layer always fills the window
                    // and only fades; it never resizes with the sheet.
                    Color.black
                        .opacity(isPresented ? 0.22 : 0)
                        .contentShape(Rectangle())
                        .onTapGesture {}
                        .allowsHitTesting(isPresented)

                    if isPresented {
                        sheet()
                            .environment(\.sheetDismiss, SheetDismissAction(action: onDismiss))
                            .transition(.move(edge: .top))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // Clip first, then push down: the clip edge is the toolbar's
                // lower edge, so the sheet slides out from under the toolbar
                // and never shows above it.
                .clipped()
                .padding(.top, WindowChrome.shared.toolbarHeight)
                .ignoresSafeArea()
                .animation(MagpieTheme.overlayMotion, value: isPresented)
            }
            .onChange(of: isPresented) { _, shown in
                shown ? startEscMonitor() : stopEscMonitor()
            }
            .onDisappear { stopEscMonitor() }
    }

    private func startEscMonitor() {
        stopEscMonitor()
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { onDismiss(); return nil }   // 53 = Esc
            return event
        }
    }

    private func stopEscMonitor() {
        if let escMonitor { NSEvent.removeMonitor(escMonitor) }
        escMonitor = nil
    }
}

extension View {
    /// Presents `content` as an Aqua sheet dropping from the toolbar.
    func aquaSheet<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        modifier(AquaSheetPresenter(
            isPresented: isPresented.wrappedValue,
            onDismiss: { isPresented.wrappedValue = false },
            sheet: content
        ))
    }

    /// Item-driven variant of `aquaSheet(isPresented:)`.
    func aquaSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        modifier(AquaSheetPresenter(
            isPresented: item.wrappedValue != nil,
            onDismiss: { item.wrappedValue = nil },
            sheet: {
                if let value = item.wrappedValue { content(value) }
            }
        ))
    }
}
