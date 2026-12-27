//
//  PageScroll.swift
//  Magpie
//
//  What every page of the window (library, a collection, collections, boards)
//  shares: its margins, and what happens at the top edge while it scrolls.
//  There is no toolbar: cards run to the top of the window, and the window
//  buttons get a small pill of their own to stay readable over them.
//

import SwiftUI

enum PageMetrics {
    /// Room for the window buttons above the first row.
    static let top: CGFloat = 56
    static let side: CGFloat = 24
    /// Lets the last row scroll clear of the bottom menu.
    static let bottom: CGFloat = 112
}

/// Whether the page on screen has left its top. An object of its own, so
/// scrolling re-renders only the window buttons' pill.
@Observable
final class PageScrollState {
    var isScrolled = false
}

extension View {
    /// Apply to each page's `ScrollView`.
    func pageScroll(_ state: PageScrollState) -> some View {
        modifier(PageScroll(state: state))
    }
}

private struct PageScroll: ViewModifier {
    let state: PageScrollState

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.never)
            .modifier(PlainTopEdge())
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 12
            } action: { _, scrolled in
                state.isScrolled = scrolled
            }
            .onDisappear { state.isScrolled = false }
    }
}

/// macOS 26+ blurs what scrolls under the title bar; the design keeps it sharp.
private struct PlainTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

/// The pill behind the window buttons while a page is scrolled, with the name
/// of the open collection (its header has scrolled away by then).
struct WindowButtonsPill: View {
    let state: PageScrollState
    var title: String?
    var emoji: String?

    @AppStorage("uiZoom") private var uiZoom: Double = 1

    private static let height: CGFloat = 36
    private static let sideMargin: CGFloat = 12

    var body: some View {
        let buttons = WindowChrome.shared.buttonsFrame
        let isShown = state.isScrolled && !WindowChrome.shared.isFullScreen && !buttons.isEmpty
        HStack(spacing: 14) {
            Color.clear.frame(width: buttons.width)
            if let title {
                HStack(spacing: 8) {
                    if let emoji { Text(emoji) }
                    Text(title)
                        .lineLimit(1)
                        .frame(maxWidth: 260)
                        .fixedSize()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MagpieTheme.floatingInk)
                .padding(.trailing, 4)
            }
        }
        .padding(.horizontal, Self.sideMargin)
        .frame(height: Self.height)
        .floatingSurface(Capsule())
        .offset(x: buttons.minX - Self.sideMargin, y: buttons.midY - Self.height / 2)
        // The window buttons don't follow the interface size (⌘+ / ⌘−).
        .scaleEffect(1 / uiZoom, anchor: .topLeading)
        .opacity(isShown ? 1 : 0)
        .animation(.easeOut(duration: 0.14), value: isShown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
