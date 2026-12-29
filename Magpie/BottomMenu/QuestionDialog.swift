//
//  QuestionDialog.swift
//  Magpie
//
//  A `Question` on the bottom menu: what goes in the panel, the answers in the
//  menu. (C3.1)
//

import SwiftUI

struct QuestionPanel: View {
    let question: Question

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !question.pictures.isEmpty {
                HStack(spacing: 5) {
                    ForEach(Array(question.pictures.prefix(4).enumerated()), id: \.offset) { _, path in
                        Color.clear
                            .overlay { CachedImageView(relativePath: path, maxSize: 200, contentMode: .fill, placeholderTint: ControlColor.fill) }
                            .frame(width: 71, height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: CardStyle.viewerRadius, style: .continuous))
                    }
                }
                .padding(.bottom, 14)
                .accessibilityHidden(true)
            }
            Text(question.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(MagpieTheme.floatingInk)
                .lineLimit(3)
                .accessibilityAddTraits(.isHeader)
            if !question.message.isEmpty {
                Text(question.message)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .foregroundStyle(MagpieTheme.floatingMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }
        }
        .dialogPanel(width: DialogMetrics.question)
    }
}

struct QuestionMenu: View {
    let question: Question
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            PillButton(title: "Cancel", role: .quiet, fills: true, action: onClose)
            PillButton(title: question.confirm, role: .destructive, fills: true) {
                onClose()
                question.onConfirm()
            }
        }
        .dialogMenu(width: DialogMetrics.question)
    }
}
