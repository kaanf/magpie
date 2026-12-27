//
//  SelectionBar.swift
//  Magpie
//
//  The bottom bar while cards are selected. It takes the place of the
//  Library / Collections / Boards dock (one bar on screen, never two) and
//  lists what can be done with the selection, each with its key, so using it
//  teaches the shortcuts.
//

import SwiftUI

struct SelectionBar: View {
    let count: Int
    let isTrash: Bool
    let onClear: () -> Void
    let onPreview: () -> Void
    let onOpen: () -> Void
    let onCopy: () -> Void
    /// Reports the button's frame in the gallery space; the menu opens there.
    let onCollections: (CGRect) -> Void
    let onRestore: () -> Void
    let onTrash: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Narrow window: icons and keys only.
        ViewThatFits(in: .horizontal) {
            bar(titles: true)
            bar(titles: false)
        }
    }

    private func bar(titles: Bool) -> some View {
        HStack(spacing: 0) {
            SelectionBarButton(icon: "xmark", title: "\(count) selected", key: nil, showsTitle: true,
                               help: "Clear selection  Esc", action: onClear)
            divider
            SelectionBarButton(icon: "eye", title: "Preview", key: "Space", showsTitle: titles,
                               help: "Preview  Space", action: onPreview)
            divider
            if isTrash {
                SelectionBarButton(icon: "arrow.uturn.backward", title: "Restore", key: nil, showsTitle: titles,
                                   help: "Restore", action: onRestore)
                divider
                SelectionBarButton(icon: "trash", title: "Delete", key: "⌘⌫", showsTitle: titles,
                                   help: "Delete permanently  ⌘⌫", action: onTrash)
            } else {
                if count == 1 {
                    SelectionBarButton(icon: "arrow.up.left.and.arrow.down.right", title: "Open", key: "↩",
                                       showsTitle: titles, help: "Open  ↩", action: onOpen)
                    divider
                }
                SelectionBarButton(icon: "doc.on.doc", title: "Copy", key: "⌘C", showsTitle: titles,
                                   help: "Copy  ⌘C", action: onCopy)
                divider
                CollectionsButton(showsTitle: titles, onOpen: onCollections)
                divider
                SelectionBarButton(icon: "trash", title: "Trash", key: "⌘⌫", showsTitle: titles,
                                   help: "Move to Trash  ⌘⌫", action: onTrash)
            }
        }
        .fixedSize()
        .frame(height: LeopardCapsule.height)
        .modifier(LeopardCapsule())
    }

    private var divider: some View { LeopardDivider() }
}

private struct CollectionsButton: View {
    let showsTitle: Bool
    let onOpen: (CGRect) -> Void
    @State private var frame: CGRect = .zero

    var body: some View {
        SelectionBarButton(icon: "folder.badge.plus", title: "Add to Collection", key: nil,
                           showsTitle: showsTitle, help: "Add to Collection") { onOpen(frame) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("gallerySpace")) } action: { frame = $0 }
    }
}

/// One segment: icon, engraved title, faint key.
private struct SelectionBarButton: View {
    let icon: String
    let title: String
    let key: String?
    let showsTitle: Bool
    let help: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                if showsTitle {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                }
                if let key {
                    Text(key)
                        .font(.system(size: 11, weight: .medium))
                        .opacity(0.6)
                }
            }
            .foregroundStyle(dark ? Color.white.opacity(0.85) : Color(white: 0.2))
            // Engraved like the dock's labels.
            .shadow(color: dark ? .black.opacity(0.55) : .white.opacity(0.85), radius: 0, y: dark ? -1 : 1)
            .padding(.horizontal, 13)
            .frame(height: LeopardCapsule.height)
            .background {
                if isHovered { Rectangle().fill(Color.white.opacity(dark ? 0.05 : 0.22)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(LeopardPressStyle())
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(title)
    }
}

// MARK: - Notice

/// "Moved to Trash · Undo ⌘Z", just above the bottom bar for a few seconds.
struct LibraryNotice: View {
    let undo: LibraryUndo

    var body: some View {
        ZStack {
            if let notice = undo.notice {
                HStack(spacing: 10) {
                    Text(notice.text)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MagpieTheme.gray(238/255))
                    if notice.canUndo {
                        Button { undo.undoLast() } label: {
                            HStack(spacing: 5) {
                                Text("Undo").font(.system(size: 12.5, weight: .semibold))
                                Text("⌘Z").font(.system(size: 11, weight: .medium)).opacity(0.55)
                            }
                            .foregroundStyle(MagpieTheme.gray(238/255))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 14)
                .frame(height: 30)
                .menuPanelChrome()
                .id(notice.id)
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
    }
}
