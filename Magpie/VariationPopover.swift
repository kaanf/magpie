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

    private static let controlWidth: CGFloat = 192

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
            .font(.system(size: 13, weight: .medium))
            .padding(.bottom, 8)
        TextField("Anything, or leave it to the model", text: $change, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(3, reservesSpace: true)
            .focused($isFocused)
            .onSubmit(generate)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .fieldSurface(focused: isFocused)
            .onAppear { isFocused = true }

        row("Change") {
            Segments(options: VariationRequest.Strength.allCases.map { ($0.title, $0) }, selection: $strength)
        }
        row("Images") {
            Segments(options: VariationRequest.counts.map { ($0.description, $0) }, selection: $count)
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
            .font(.system(size: 13, weight: .medium))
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
            control().frame(width: Self.controlWidth, alignment: .leading)
        }
        .padding(.top, 10)
    }

    private var providerPicker: some View {
        PopUpMenu(title: provider?.displayName ?? "") {
            Picker("Model", selection: Binding(get: { provider?.id ?? "" }, set: { providerID = $0 })) {
                ForEach(providers) { Text($0.displayName).tag($0.id) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private func generate() {
        guard let provider else { return }
        onEnd(VariationRequest(change: change.trimmingCharacters(in: .whitespacesAndNewlines),
                               strength: strength, count: count, provider: provider))
    }
}
