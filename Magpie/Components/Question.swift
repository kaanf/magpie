//
//  Question.swift
//  Magpie
//
//  The app's one way to ask before something happens: Cancel and one answer. It
//  stands on the bottom menu (QuestionDialog.swift); the card here is for the
//  few asked over a dialog in the middle of the window.
//

import SwiftUI

struct Question: Identifiable {
    let id = UUID()
    let title: String
    var message = ""
    let confirm: String
    /// Some of what is about to go (relative paths).
    var pictures: [String] = []
    /// The collection it is about, which stays marked on its page.
    var collection: String?
    let onConfirm: () -> Void

    /// "Delete …?"
    init(title: String, message: String, pictures: [String] = [], confirm: String, collection: String? = nil,
         onConfirm: @escaping () -> Void) {
        self.title = title
        self.pictures = pictures
        self.message = message
        self.confirm = confirm
        self.collection = collection
        self.onConfirm = onConfirm
    }
}

struct QuestionCard: View {
    let question: Question
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(MagpieTheme.floatingInk)
                .lineLimit(3)
            if !question.message.isEmpty {
                Text(question.message)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .foregroundStyle(MagpieTheme.floatingMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                PillButton(title: "Cancel", role: .quiet, fills: true, action: onClose)
                PillButton(title: question.confirm, role: .destructive, fills: true) {
                    onClose()
                    question.onConfirm()
                }
            }
            .padding(.top, 10)
        }
        .sheetCard(width: 324, padding: 20)
    }
}
