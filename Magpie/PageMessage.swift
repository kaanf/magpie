//
//  PageMessage.swift
//  Magpie
//
//  What a page says when it has nothing to show: one line, a hint, and what
//  can be done about it.
//

import SwiftUI

struct PageMessage<Action: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: 8) {
            Image("Mascot")
                .resizable()
                .scaledToFit()
                .frame(height: 176)
                .padding(.bottom, 18)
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
