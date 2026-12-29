//
//  StatusPills.swift
//  Magpie
//
//  What stands right above the bottom menu: the notice with Undo, the active
//  filter, and the collections a search has found.
//

import SwiftUI

/// A short line of help right above the bottom menu.
struct HintPill: View {
    let text: String

    static let height: CGFloat = 34

    var body: some View {
        Text(text)
            .font(.system(size: FloatingMetrics.panelText))
            .foregroundStyle(MagpieTheme.onInverted)
            .fixedSize()
            .padding(.horizontal, 16)
            .frame(height: Self.height)
            .invertedSurface(Capsule())
    }
}

/// "Moved to Trash · Show ⌘3 · Undo ⌘Z", for a few seconds. Show is where people learn
/// that the trash exists and which key opens it.
struct LibraryNotice: View {
    let undo: LibraryUndo
    /// ⌘3 works only while the library is not covered: over the viewer it is not named.
    var showsTrashKey = true
    /// Opens the trash; nil when it is already open.
    let onShowTrash: (() -> Void)?

    var body: some View {
        ZStack {
            if let notice = undo.notice {
                let showTrash = notice.isTrashing ? onShowTrash : nil
                HStack(spacing: 14) {
                    Text(notice.text)
                        .foregroundStyle(MagpieTheme.onInverted)
                    if notice.canUndo || showTrash != nil {
                        HStack(spacing: 6) {
                            if let showTrash {
                                button("Show", key: showsTrashKey ? "⌘3" : nil, isMain: false, action: showTrash)
                                    .accessibilityLabel("Show the trash")
                            }
                            if notice.canUndo {
                                button("Undo", key: "⌘Z", isMain: true) { undo.undoLast() }
                            }
                        }
                    }
                }
                .font(.system(size: 14))
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, 18)
                .padding(.trailing, notice.canUndo || showTrash != nil ? 6 : 18)
                .frame(height: FloatingMetrics.height)
                .invertedSurface(Capsule())
                .id(notice.id)
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
    }

    private func button(_ title: String, key: String?, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).fontWeight(.medium)
                if let key { Text(key).opacity(0.55) }
            }
            .foregroundStyle(isMain ? MagpieTheme.inverted : MagpieTheme.onInverted)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(MagpieTheme.onInverted.opacity(isMain ? 1 : 0.14)))
            .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
    }
}

/// Names the active filter and clears it: without it a filtered library looks
/// like one with saves missing.
struct FilterPill: View {
    let title: String
    let count: Int
    /// In the trash: takes everything shown back out.
    var onRestoreAll: (() -> Void)?
    /// In the trash: deletes all of it, after a question.
    var onEmpty: (() -> Void)?
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .fontWeight(.medium)
                .foregroundStyle(MagpieTheme.floatingInk)
            Text(savesLabel(count))
                .monospacedDigit()
                .foregroundStyle(MagpieTheme.floatingMuted)
            if let onRestoreAll {
                SmallPill(title: "Restore all", action: onRestoreAll)
                    .padding(.leading, 4)
            }
            if let onEmpty { SmallPill(title: "Empty trash", action: onEmpty) }
            Button(action: onClear) {
                MenuGlyph(icon: .close, size: 13)
                    .foregroundStyle(MagpieTheme.floatingIdle)
                    .frame(width: 32, height: FloatingMetrics.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.microAnimated)
            .focusable(false)
            .help("Show everything")
            .accessibilityLabel("Show everything")
        }
        .font(.system(size: 14))
        .lineLimit(1)
        .fixedSize()
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .floatingSurface(Capsule())
    }
}

/// A collection whose name matches the search.
struct PlacePill: View {
    let title: String
    let detail: String
    let cover: CollectionCover?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                PlaceThumb(cover: cover)
                Text(title)
                    .fontWeight(.medium)
                    .foregroundStyle(MagpieTheme.floatingInk)
                Text(detail).foregroundStyle(MagpieTheme.floatingMuted)
            }
            .font(.system(size: 14))
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 7)
            .padding(.trailing, 18)
            .frame(height: FloatingMetrics.height)
            .floatingSurface(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.microAnimated)
        .focusable(false)
    }
}

/// The circle standing for a collection: its emoji, or else its newest picture.
struct PlaceThumb: View {
    let cover: CollectionCover?
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            MagpieTheme.floatingHighlight
            if let emoji = cover?.emoji {
                Text(emoji).font(.system(size: size * 0.56))
            } else if let path = cover?.coverPath {
                CachedImageView(relativePath: path, maxSize: 200, contentMode: .fill)
            } else {
                MenuGlyph(icon: .collections, size: size / 2)
                    .foregroundStyle(MagpieTheme.floatingMuted)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
