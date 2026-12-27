//
//  Question.swift
//  Magpie
//
//  The app's one way to ask before something happens: a small card with Cancel
//  and one answer, or with a name to type. Replaces macOS's own alerts.
//

import SwiftUI

struct Question: Identifiable {
    let id = UUID()
    let title: String
    var message = ""
    /// Asks for a name, starting with this one.
    var name: String?
    let confirm: String
    /// Gets the typed name, or "" without a field.
    let onConfirm: (String) -> Void

    /// "Delete …?"
    init(title: String, message: String, confirm: String, onConfirm: @escaping () -> Void) {
        self.title = title
        self.message = message
        self.confirm = confirm
        self.onConfirm = { _ in onConfirm() }
    }

    /// "Rename …"
    init(title: String, name: String, confirm: String, onConfirm: @escaping (String) -> Void) {
        self.title = title
        self.name = name
        self.confirm = confirm
        self.onConfirm = onConfirm
    }
}

struct QuestionCard: View {
    let question: Question
    let onClose: () -> Void

    @State private var name = ""
    @FocusState private var isFocused: Bool

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(MagpieTheme.floatingInk)
                .lineLimit(3)
            if !question.message.isEmpty {
                Text(question.message)
                    .font(.system(size: 13))
                    .foregroundStyle(MagpieTheme.floatingMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if question.name != nil {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(ControlColor.ink)
                    .focused($isFocused)
                    .onSubmit(answer)
                    .padding(.horizontal, 10)
                    .fieldBox(focused: isFocused)
                    .padding(.top, 6)
            }
            HStack(spacing: 8) {
                Spacer()
                PillButton(title: "Cancel", role: .quiet, action: onClose)
                PillButton(title: question.confirm, role: question.name == nil ? .destructive : .primary, action: answer)
                    .disabled(question.name != nil && trimmedName.isEmpty)
            }
            .padding(.top, 10)
        }
        .padding(20)
        .frame(maxWidth: 380)
        .floatingSurface(RoundedRectangle(cornerRadius: 16, style: .continuous), isSolid: true)
        .onAppear {
            guard let current = question.name else { return }
            name = current
            isFocused = true
        }
    }

    private func answer() {
        guard question.name == nil || !trimmedName.isEmpty else { return }
        onClose()
        question.onConfirm(trimmedName)
    }
}
