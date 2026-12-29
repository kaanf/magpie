//
//  AssetCardView.swift
//  Magpie
//
//  Content of the cards that are not a thumbnail: text assets, and a link whose
//  screenshot isn't there yet. `CardLayerCanvas` renders it once into a bitmap
//  and draws everything else (background, outline, hover) itself.
//

import SwiftUI

struct AssetCardView: View {
    let asset: AssetItem

    @Environment(\.colorScheme) private var colorScheme
    private var isDarkMode: Bool { colorScheme == .dark }

    var body: some View {
        switch asset.assetType {
        case .image, .gif, .video: EmptyView()
        case .webLink: webLink
        // The slot's height is a measured estimate; a few points short must not
        // squeeze a two-line title into one. The card clips any overflow.
        case .codeSnippet: SnippetCardContent(asset: asset, isDarkMode: isDarkMode).fixedSize(horizontal: false, vertical: true)
        case .mcpServer: MCPCardContent(asset: asset, isDarkMode: isDarkMode).fixedSize(horizontal: false, vertical: true)
        case .skill: SkillCardContent(asset: asset, isDarkMode: isDarkMode).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Link without a screenshot

    /// The site, and what comes next. Above it the card draws a spinner while
    /// the picture is on its way (CardLayer).
    private var webLink: some View {
        let host = URL(string: asset.sourceURL)?.host() ?? asset.title
        let isCapturing = WebsiteScreenshotManager.shared.capturing.contains(asset.id)
        return VStack(alignment: .leading, spacing: 2) {
            Text(host)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MagpieTheme.floatingInk)
                .lineLimit(1)
            Group {
                if isCapturing {
                    Text("Taking a screenshot")
                } else {
                    if asset.title != host { Text(asset.title).lineLimit(2) }
                    if !asset.isTrash { Text("No screenshot. Right-click to try again") }
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(MagpieTheme.floatingMuted)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(MagpieTheme.fg(0.06))
    }
}
