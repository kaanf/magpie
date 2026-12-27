//
//  PlaceCards.swift
//  Magpie
//
//  The Collections and Boards pages: one grid, one card (a picture, the name
//  and a count under it), and what fills the picture. (Design: Cape →
//  "Redesign flow" → 5.1)
//

import SwiftUI

// MARK: - Page

/// The scrolling grid of the Collections and Boards pages.
struct PlaceGrid<Cards: View>: View {
    let scroll: PageScrollState
    @ViewBuilder let cards: () -> Cards

    private static var gap: CGFloat { 24 }

    @State private var width: CGFloat = 1200

    var body: some View {
        // Three columns like the design; two when the window is narrow.
        let columns = Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: width < 900 ? 2 : 3)
        ScrollView {
            LazyVGrid(columns: columns, spacing: Self.gap) { cards() }
                .padding(.horizontal, PageMetrics.side)
                .padding(.top, PageMetrics.top)
                .padding(.bottom, PageMetrics.bottom)
        }
        .pageScroll(scroll)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

// MARK: - Card

/// Opens on a click, its menu on a right-click.
struct PlaceCard<Preview: View>: View {
    let title: String
    var emoji: String?
    let detail: String
    /// Its right-click menu is open.
    var isMenuTarget = false
    let onOpen: () -> Void
    var onMenu: ((CGPoint) -> Void)?
    @ViewBuilder let preview: () -> Preview

    private static var previewHeight: CGFloat { 300 }

    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 10) {
                preview()
                    .frame(height: Self.previewHeight)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: CardStyle.radius, style: .continuous))
                    .overlay {
                        if isMenuTarget {
                            RoundedRectangle(cornerRadius: CardStyle.radius + CardStyle.frameWidth, style: .continuous)
                                .inset(by: -CardStyle.frameWidth)
                                .strokeBorder(MagpieTheme.selection, lineWidth: CardStyle.frameWidth)
                        }
                    }
                HStack(spacing: 8) {
                    if let emoji { Text(emoji).font(.system(size: 16)) }
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MagpieTheme.floatingInk)
                    Spacer(minLength: 8)
                    Text(detail)
                        .font(.system(size: 14))
                        .monospacedDigit()
                        .foregroundStyle(MagpieTheme.floatingMuted)
                }
                .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .linkPointer()
        .onRightClick(in: .named("gallerySpace")) { onMenu?($0) }
    }
}

// MARK: - Collection preview

/// The newest saves of a collection: one large, two stacked beside it. The
/// large one changes sides from card to card.
struct CollectionMosaic: View {
    let items: [AssetItem]
    /// Position of the card on the page.
    let index: Int

    private static let gap: CGFloat = 4

    var body: some View {
        let covers = Array(items.lazy.filter(\.hasPicture).prefix(3))
        GeometryReader { geometry in
            let largeWidth = (geometry.size.width - Self.gap) * Self.largeShare(index)
            HStack(spacing: Self.gap) {
                switch covers.count {
                case 0:
                    Text(items.isEmpty ? "Drag saves here" : "No pictures")
                        .font(.system(size: 14))
                        .foregroundStyle(MagpieTheme.floatingMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(MagpieTheme.floatingHighlight)
                case 1:
                    picture(covers[0])
                case 2:
                    picture(covers[0]).frame(width: largeWidth)
                    picture(covers[1])
                default:
                    let stack = VStack(spacing: Self.gap) {
                        picture(covers[1])
                        picture(covers[2])
                    }
                    if index % 3 == 2 {
                        stack
                        picture(covers[0]).frame(width: largeWidth)
                    } else {
                        picture(covers[0]).frame(width: largeWidth)
                        stack
                    }
                }
            }
        }
    }

    private static func largeShare(_ index: Int) -> CGFloat { [0.65, 0.53, 0.58][index % 3] }

    private func picture(_ item: AssetItem) -> some View {
        // The picture fills its cell and must not widen it.
        Color.clear
            .overlay {
                CachedImageView(relativePath: item.relativeFilePath, maxSize: 800, contentMode: .fill,
                                placeholderTint: MagpieTheme.floatingHighlight, usesLayer: true)
            }
            .clipped()
    }
}

extension AssetItem {
    /// There is a file to show as a thumbnail.
    var hasPicture: Bool { !relativeFilePath.isEmpty && !isTextAsset }
}
