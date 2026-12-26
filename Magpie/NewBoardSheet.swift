//
//  NewBoardSheet.swift
//  Magpie
//
//  Sheet for creating a new board (title + description). Used by the Boards
//  tab in GalleryGridView.
//

import SwiftUI
import SwiftData

// MARK: - New board sheet

struct NewBoardSheet: View {
    let projectName: String
    let onCreate: (Board) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.sheetDismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    private var isDarkMode: Bool { colorScheme == .dark }

    @State private var title = ""
    @State private var details = ""
    @FocusState private var isFocused: Bool
    @FocusState private var isDetailsFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(title: "New Board", subtitle: "A canvas for arranging references, notes and shapes.")

            fieldLabel("Name")
            TextField("e.g. Landing, Logo, Color mood", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(MagpieTheme.ink)
                .focused($isFocused)
                .onSubmit { create() }
                .padding(8)
                .background(fieldBackground(focused: isFocused))

            fieldLabel("Description (optional)")
            TextEditor(text: $details)
                .font(.system(size: 13))
                .foregroundStyle(MagpieTheme.ink)
                .scrollContentBackground(.hidden)
                .focused($isDetailsFocused)
                .padding(8)
                .frame(height: 90)
                .background(fieldBackground(focused: isDetailsFocused))

            HStack(spacing: 12) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.microAnimated)
                    .font(.system(size: 12, weight: .medium))
                    .aquaSecondaryInk()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(AquaSecondary(shape: RoundedRectangle(cornerRadius: 7, style: .continuous)))

                Button { create() } label: {
                    Text("Create Board")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .sheetPrimaryFace(enabled: true)
                }
                .buttonStyle(.microAnimated)
            }
            .padding(.top, 4)
        }
        .sheetCard(width: 440)
        .onAppear { isFocused = true }
    }

    private func fieldBackground(focused: Bool) -> some View {
        SheetFieldBackground(focused: focused)
    }

    private func fieldLabel(_ text: String) -> some View {
        SheetFieldLabel(text)
    }

    private func create() {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        let board = Board(
            title: trimmed.isEmpty ? "Untitled board" : trimmed,
            details: details.trimmingCharacters(in: .whitespacesAndNewlines),
            projectName: projectName
        )
        modelContext.insert(board)
        dismiss()
        onCreate(board)
    }
}
