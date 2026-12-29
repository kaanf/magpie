//
//  PageMessage.swift
//  Magpie
//
//  What a page says when it has nothing to show: one line, a hint, and what
//  can be done about it.
//

import SwiftUI

/// The still life over the words: blank chrome plates where saves would be, or
/// an open box or folder that holds nothing. Rendered by design/empty-states/source.
enum PageArt: String {
    case plates = "EmptyPlates"
    case box = "EmptyBox"
    case folder = "EmptyFolder"
}

struct PageMessage<Action: View>: View {
    var art: PageArt = .plates
    let title: String
    let detail: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: 8) {
            Image(art.rawValue)
                .resizable()
                .scaledToFit()
                // Gives way first when the window is low.
                .frame(maxWidth: 260, maxHeight: 148)
                .padding(.bottom, 12)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(MagpieTheme.floatingInk)
            Text(detail)
                .font(.system(size: 16))
                .foregroundStyle(MagpieTheme.floatingMuted)
            action()
                .padding(.top, 16)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, PageMetrics.side)
        .padding(.bottom, PageMetrics.bottom / 2)
    }
}

extension PageMessage where Action == EmptyView {
    init(title: String, detail: String) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}
