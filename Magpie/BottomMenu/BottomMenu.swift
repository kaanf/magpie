//
//  BottomMenu.swift
//  Magpie
//
//  The window's one menu, always in the same place: the five places, or the
//  search field, or what can be done with the open asset or the selected cards,
//  or the collections a dragged card can be dropped on. One surface that stretches
//  while its content cross-fades.
//
//  A view of its own because it follows the selection and the drag, which the
//  gallery's body must not read.
//

import SwiftUI

struct BottomMenu<Places: View, Viewer: View, Actions: View, DropSpots: View, Create: View>: View {
    let isViewing: Bool
    let isCreating: Bool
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
    @ViewBuilder let create: () -> Create

    private enum Content { case places, search, viewer, actions, dropSpots, create }

    private var content: Content {
        if isViewing { return .viewer }
        if drag.isActive { return .dropSpots }
        if isCreating { return .create }
        if !selection.isEmpty { return .actions }
        return search.isOpen ? .search : .places
    }

    var body: some View {
        let content = content
        ZStack {
            switch content {
            case .places: places().transition(.opacity)
            case .search: SearchField(search: search).transition(.opacity)
            case .viewer: viewer().transition(.opacity)
            case .actions: actions(selection.ids.count).transition(.opacity)
            case .dropSpots: dropSpots().transition(.opacity)
            case .create: create().transition(.opacity)
            }
        }
        // No hairline: blur and shadow are enough (owner's call).
        .floatingSurface(Capsule(), hasBorder: false)
        .animation(MagpieTheme.stretchMotion, value: content)
        .environment(\.hidesMenuTooltips, undo.notice != nil || hasPanel)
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
