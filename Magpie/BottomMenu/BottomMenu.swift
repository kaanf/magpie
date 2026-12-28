//
//  BottomMenu.swift
//  Magpie
//
//  The window's one menu, always in the same place: the five places, or the
//  search field, or what can be done with the open asset or the selected cards,
//  or the collections a dragged card can be dropped on. One surface that stretches
//  while its content cross-fades, or opens into a field (MenuWave).
//
//  A view of its own because it follows the selection and the drag, which the
//  gallery's body must not read.
//

import SwiftUI

struct BottomMenu<Places: View, Viewer: View, Actions: View, DropSpots: View, Create: View>: View {
    let isViewing: Bool
    let creating: CreateKind?
    /// What Add would ask for here.
    let nextCreate: CreateKind
    let newEmoji: String?
    /// Everything the icons of the places depend on.
    let placesLook: String
    /// A panel stands above the menu, where the tooltips would.
    let hasPanel: Bool
    let selection: LibrarySelection
    let drag: LibraryDrag
    let undo: LibraryUndo
    let search: LibrarySearch
    @ViewBuilder let places: () -> Places
    @ViewBuilder let viewer: () -> Viewer
    @ViewBuilder let actions: (_ count: Int) -> Actions
    @ViewBuilder let dropSpots: () -> DropSpots
    /// `isBlank`: only for a picture, taken before the field is opened.
    @ViewBuilder let create: (_ kind: CreateKind, _ isBlank: Bool) -> Create

    @State private var change = MenuChange()
    /// The wave whose new content is in place, and the last ones that are over:
    /// of the text, and of everything.
    @State private var mountedRun = 0
    @State private var textRun = 0
    @State private var doneRun = 0
    @Environment(\.searchResultCount) private var resultCount

    private var content: MenuContent {
        if isViewing { return .viewer }
        if drag.isActive { return .dropSpots }
        if creating != nil { return .create }
        if !selection.isEmpty { return .actions }
        return search.isOpen ? .search : .places
    }

    @ViewBuilder
    private func view(of content: MenuContent) -> some View {
        switch content {
        case .places: places().transition(.opacity)
        case .search: SearchField(search: search).transition(.opacity)
        case .viewer: viewer().transition(.opacity)
        case .actions: actions(selection.ids.count).transition(.opacity)
        case .dropSpots: dropSpots().transition(.opacity)
        case .create: if let creating { create(creating, false).transition(.opacity) }
        }
    }

    private func state(_ content: MenuContent, _ view: some View, look: String, text: String = "") -> MenuChange.State {
        .init(content: content, view: AnyView(view.environment(\.searchResultCount, resultCount)), look: look, text: text)
    }

    private func createLook(_ kind: CreateKind, emoji: String?) -> String { "create \(kind) \(emoji ?? "")" }

    private func state(of content: MenuContent) -> MenuChange.State {
        switch content {
        case .places:
            return state(content, view(of: content), look: placesLook)
        case .search:
            return state(content, view(of: content),
                         look: search.trimmedQuery.isEmpty ? "search" : "search \(resultCount) \(search.query)", text: search.query)
        case .create:
            return state(content, view(of: content), look: creating.map { createLook($0, emoji: newEmoji) } ?? "create")
        case .viewer, .actions, .dropSpots:
            // Never pictured ahead.
            return state(content, view(of: content), look: "")
        }
    }

    /// The states a wave can lead to from this one.
    private func upcoming(from content: MenuContent) -> [MenuChange.State] {
        let field = state(.create, create(nextCreate, true), look: createLook(nextCreate, emoji: nil))
        switch content {
        case .places: return [state(of: .search), field]
        case .search, .create: return [state(of: .places)]
        case .actions: return [field]
        case .viewer, .dropSpots: return []
        }
    }

    var body: some View {
        let content = content
        let _ = change.update(to: state(of: content)) { upcoming(from: content) }
        let isPlaying = change.isWave && doneRun != change.run
        // First the movement, then the content: building a field takes 30 ms,
        // and once the system plays the wave nobody sees them.
        let shown = isPlaying && mountedRun != change.run ? change.before?.content ?? content : content
        ZStack {
            view(of: shown)
            // A closed field is gone at once; the menu keeps its height without it.
            Color.clear.frame(width: 1, height: FloatingMetrics.height)
        }
            .environment(\.menuChange, change)
            .environment(\.hidesMenuPieces, isPlaying)
            .environment(\.hidesMenuText, isPlaying && textRun != change.run)
            // No hairline: blur and shadow are enough (owner's call).
            .background {
                MenuStage(change: change, textRun: textRun, doneRun: doneRun,
                          onStart: { mountedRun = $0 }, onText: { textRun = $0 }, onDone: { doneRun = $0 })
            }
            // A wave is played by the stage: the content changes at once.
            .animation(change.isWave ? nil : MagpieTheme.stretchMotion, value: shown)
            .environment(\.hidesMenuTooltips, undo.notice != nil || hasPanel || isPlaying)
    }
}

/// Library · Collections · Boards · Search · Add, and the way out of an open
/// collection.
struct PlacesMenu: View {
    let tab: MainTab
    /// Set inside a collection.
    let onBack: (() -> Void)?
    let isAddMenuOpen: Bool
    let addTitle: String
    let onTab: (MainTab) -> Void
    let onSearch: () -> Void
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if let onBack {
                BottomMenuButton(icon: .back, title: "Back", key: "⌘←", isOn: true, action: onBack)
            }
            ForEach(MainTab.allCases) { place in
                // On the library its icon opens the view panel.
                let opensPanel = place == .library && tab == .library
                BottomMenuButton(icon: place.icon,
                                 title: opensPanel ? "View options" : place.rawValue,
                                 key: opensPanel ? nil : place.key,
                                 isOn: place == tab, isFilled: place == tab) { onTab(place) }
            }
            BottomMenuButton(icon: .search, title: "Search", key: "⌘F", action: onSearch)
            BottomMenuButton(icon: .add, title: addTitle, key: "⌘N", isOn: isAddMenuOpen,
                             rotation: .degrees(isAddMenuOpen ? 45 : 0), action: onAdd)
                .animation(MagpieTheme.menuMotion, value: isAddMenuOpen)
        }
        .padding(.horizontal, 6)
        .fixedSize()
    }
}
