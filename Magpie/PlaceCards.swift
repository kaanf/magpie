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
    /// The id of a card to bring into view, e.g. a new one.
    var focus: String?
    var onScrollView: ((NSScrollView) -> Void)?
    @ViewBuilder let cards: () -> Cards

    private static var gap: CGFloat { PlaceGridSpace.gap }

    @State private var width: CGFloat = 1200

    var body: some View {
        // Three columns like the design; two when the window is narrow.
        let columns = Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: width < 900 ? 2 : 3)
        ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: columns, spacing: Self.gap) { cards() }
                    .padding(.horizontal, PageMetrics.side)
                    .padding(.top, PageMetrics.top)
                    .padding(.bottom, PageMetrics.bottom)
                    .coordinateSpace(name: PlaceGridSpace.name)
                    .background {
                        if let onScrollView { ScrollViewFinder(onFind: onScrollView) }
                    }
            }
            .onChange(of: focus, initial: true) {
                guard let focus else { return }
                // Its card joins the grid with the next update.
                DispatchQueue.main.async { reader.scrollTo(focus, anchor: .center) }
            }
        }
        .pageScroll(scroll)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

enum PlaceGridSpace {
    /// The coordinates of the grid's whole content, scrolled or not.
    static let name = "placeGridSpace"
    /// Between its cards, both ways.
    static let gap: CGFloat = 24
}

// MARK: - Card

/// Opens on a click, its menu on a right-click.
struct PlaceCard<Preview: View>: View {
    let title: String
    var emoji: String?
    let detail: String
    /// Its right-click menu is open.
    var isMenuTarget = false
    /// Just created and not to be seen yet (BirthEffect).
    var isHidden = false
    /// Told where the card lies on the page, for the effects: not again while the page only scrolls.
    var onPlace: ((CGRect) -> Void)?
    let onOpen: () -> Void
    var onMenu: ((CGPoint) -> Void)?
    @ViewBuilder let preview: () -> Preview

    static var previewHeight: CGFloat { 300 }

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
                                .strokeBorder(MagpieTheme.selectionFrame, lineWidth: CardStyle.frameWidth)
                        }
                    }
                HStack(spacing: 8) {
                    if let emoji { Text(emoji).font(.system(size: 16)) }
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(MagpieTheme.floatingInk)
                    Spacer(minLength: 8)
                    Text(detail)
                        .font(.system(size: 14))
                        .monospacedDigit()
                        .foregroundStyle(MagpieTheme.floatingMuted)
                }
                .lineLimit(1)
            }
            // A count that changes while the card slides stays with it.
            .geometryGroup()
            .opacity(isHidden ? 0 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) {
            onPlace == nil ? .zero : $0.frame(in: .named(PlaceGridSpace.name))
        } action: {
            if !$0.isEmpty { onPlace?($0) }
        }
        .focusable(false)
        .linkPointer()
        .onRightClick(in: .named("gallerySpace")) { onMenu?($0) }
    }
}

// MARK: - Collection preview

/// The newest saves of a collection: one large, two stacked beside it. The
/// large one changes sides from collection to collection.
struct CollectionMosaic: View {
    let items: [AssetItem]
    /// Decides the arrangement. Not the card's position: a new collection moves
    /// the cards after it, and their pictures would all rearrange.
    let name: String

    private static let gap: CGFloat = 4
    /// The large picture's part of the width, by style.
    private static let largeShare: [CGFloat] = [0.65, 0.53, 0.58]

    private static func style(of name: String) -> Int { name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 3 } }

    /// The same arrangement as `body`, for the effects: where the first pictures go.
    static func slots(count: Int, name: String, in size: CGSize) -> [CGRect] {
        guard count > 1 else { return [CGRect(origin: .zero, size: size)] }
        let style = style(of: name)
        let large = (size.width - gap) * largeShare[style], small = size.width - gap - large
        guard count > 2 else {
            return [CGRect(x: 0, y: 0, width: large, height: size.height), CGRect(x: large + gap, y: 0, width: small, height: size.height)]
        }
        let half = (size.height - gap) / 2
        let largeX = style == 2 ? small + gap : 0, smallX = style == 2 ? 0 : large + gap
        return [CGRect(x: largeX, y: 0, width: large, height: size.height),
                CGRect(x: smallX, y: 0, width: small, height: half),
                CGRect(x: smallX, y: half + gap, width: small, height: half)]
    }

    var body: some View {
        let style = Self.style(of: name)
        let covers = Array(items.lazy.filter(\.hasPicture).prefix(3))
        GeometryReader { geometry in
            let largeWidth = (geometry.size.width - Self.gap) * Self.largeShare[style]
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
                    if style == 2 {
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
