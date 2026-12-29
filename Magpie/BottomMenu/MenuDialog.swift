//
//  MenuDialog.swift
//  Magpie
//
//  Dialogs that belong to the bottom menu: what they show stands in a frosted
//  panel on the menu, and the menu itself holds their buttons. The page behind
//  stays bright; Esc or a click beside them closes. Panel and menu are two views
//  far apart, so what is typed and chosen lives in objects both can read.
//  (Design: Cape → "Settings and dialogs, Golden Gate" → C1–C3)
//

import SwiftUI
import AppKit

/// The open ones. Questions asked in the settings are in `SettingsOverlays`.
@Observable
final class MenuDialogs {
    var question: Question?
    var export: ExportSession?
    var design: DesignLanguageSession?
}

enum MenuDialog {
    case settings
    case question(Question)
    case export(ExportSession)
    case design(DesignLanguageSession)

    /// The menu cross-fades and stretches whenever this changes.
    var id: String {
        switch self {
        case .settings: return "settings"
        case .question(let question): return "question \(question.id)"
        case .export(let session): return session.result == nil ? "export" : "exported"
        case .design(let session): return session.isRunning ? "reading" : "design"
        }
    }
}

enum DialogMetrics {
    static let radius: CGFloat = 22
    static let inset: CGFloat = 20
    static let question: CGFloat = 340
    static let design: CGFloat = 440
    static let export: CGFloat = 760
    static let exported: CGFloat = 460
}

extension View {
    /// The panel of a dialog: as tall as its content, which scrolls when the
    /// window is too low for it.
    func dialogPanel(width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: DialogMetrics.radius, style: .continuous)
        let content = self
            .padding(.horizontal, DialogMetrics.inset)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        return ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.never)
        }
        .frame(maxWidth: width)
        .clipShape(shape)
        .contentShape(shape)
        // A click between the controls is not one beside the panel.
        .onTapGesture {}
        .floatingSurface(shape, tint: FloatingMetrics.panelTint)
    }

    /// The menu's content while a dialog stands on it.
    func dialogMenu(width: CGFloat) -> some View {
        padding(.horizontal, 6)
            .frame(maxWidth: width)
            .frame(height: FloatingMetrics.height)
    }

    /// Esc, whichever control has the focus. False: not used.
    func onEscapeKey(_ action: @escaping () -> Bool) -> some View { modifier(EscapeKey(action: action)) }
}

private struct EscapeKey: ViewModifier {
    let action: () -> Bool
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    // 53 = Esc. A folder chooser takes its own.
                    guard event.keyCode == 53, !(event.window is NSPanel) else { return event }
                    return action() ? nil : event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}
