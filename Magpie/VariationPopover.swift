//
//  VariationPopover.swift
//  Magpie
//
//  "What should change?": asked before a variation is made.
//  (Design: Cape → "Redesign flow" → 11.2)
//

import SwiftUI

struct VariationPopover: View {
    let providers: [AIProvider]
    /// nil: cancelled.
    let onEnd: (VariationRequest?) -> Void

    @State private var change = ""
    @FocusState private var isFocused: Bool
    // The last choices are offered again.
    @AppStorage("variation.strength") private var strength = VariationRequest.Strength.medium
    @AppStorage("variation.count") private var count = 2
    @AppStorage("variation.provider") private var providerID = ""

    private static let controlWidth: CGFloat = 184

    private var provider: AIProvider? {
        providers.first { $0.id == providerID } ?? providers.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if provider == nil { connect } else { form }
        }
        .font(.system(size: 12))
        .foregroundStyle(MagpieTheme.floatingInk)
        .padding(14)
        .frame(width: 300)
        // Also behind the popover's arrow.
        .background { MagpieTheme.floating.padding(-40) }
    }

    @ViewBuilder
    private var form: some View {
        Text("What should change?")
            .font(.system(size: 13, weight: .semibold))
            .padding(.bottom, 8)
        TextField("Anything, or leave it to the model", text: $change, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(3, reservesSpace: true)
            .focused($isFocused)
            .onSubmit(generate)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background {
                let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                shape.fill(MagpieTheme.fg(isFocused ? 0 : 0.04))
                shape.strokeBorder(isFocused ? MagpieTheme.selection : MagpieTheme.fg(0.12), lineWidth: 1)
                if isFocused { shape.inset(by: -1.5).stroke(MagpieTheme.selection.opacity(0.4), lineWidth: 3) }
            }
            .onAppear { isFocused = true }

        row("Change") {
            Segments(options: VariationRequest.Strength.allCases, selection: $strength, title: \.title)
        }
        row("Images") {
            Segments(options: VariationRequest.counts, selection: $count, title: \.description)
        }
        row("Model") { providerPicker }

        HStack(spacing: 8) {
            Spacer()
            SmallPill(title: "Cancel", role: .quiet) { onEnd(nil) }
                .keyboardShortcut(.cancelAction)
            SmallPill(title: "Generate", role: .primary, action: generate)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.top, 16)
    }

    /// The connected provider only writes text.
    @ViewBuilder
    private var connect: some View {
        Text("No image model connected")
            .font(.system(size: 13, weight: .semibold))
            .padding(.bottom, 4)
        Text("Variations need OpenAI, Google Gemini or xAI. Add a key for one of them.")
            .foregroundStyle(MagpieTheme.floatingMuted)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
            Spacer()
            SmallPill(title: "Cancel", role: .quiet) { onEnd(nil) }
                .keyboardShortcut(.cancelAction)
            SmallPill(title: "Open AI settings", role: .primary) {
                onEnd(nil)
                InspectorModel.openAISettings()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.top, 16)
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            control().frame(width: Self.controlWidth, height: 24)
        }
        .padding(.top, 12)
    }

    private var providerPicker: some View {
        Menu {
            Picker("Model", selection: Binding(get: { provider?.id ?? "" }, set: { providerID = $0 })) {
                ForEach(providers) { Text($0.displayName).tag($0.id) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack {
                Text(provider?.displayName ?? "")
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(MagpieTheme.floatingMuted)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(MagpieTheme.fg(0.06)) }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    private func generate() {
        guard let provider else { return }
        onEnd(VariationRequest(change: change.trimmingCharacters(in: .whitespacesAndNewlines),
                               strength: strength, count: count, provider: provider))
    }
}

/// Equal choices in one track, the chosen one raised.
private struct Segments<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: KeyPath<Option, String>

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button { selection = option } label: {
                    Text(option[keyPath: title])
                        .fontWeight(isSelected ? .semibold : .regular)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(MagpieTheme.raised)
                                    .elevation(.low)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(MagpieTheme.fg(0.06)) }
    }
}
