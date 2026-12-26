//
//  AssetCardView.swift
//  Magpie
//
//  Created by Максим on 6/5/26.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct AssetCardView: View {
    let asset: AssetItem
    let isSelected: Bool
    let isTrashView: Bool
    var maxImageSize: CGFloat = 500
    /// Fixed card height from the virtual grid (`VirtualMasonryGrid`), which
    /// places cards before they're built. Content is top-aligned in it and the
    /// card background fills it. nil = size to content (the column grid).
    var slotHeight: CGFloat? = nil
    /// Only the card's content, for a bitmap the grid's layer canvas shows
    /// (`CardLayerCanvas`): no thumbnails (the canvas draws those), no
    /// background, border, hover or tap — the layer draws those itself.
    var rasterOnly: Bool = false
    let onSelect: () -> Void
    /// Reports pointer enter/exit. The gallery keeps the hovered card so one
    /// shared right-click catcher knows which asset a right-click targets —
    /// a per-card AppKit catcher made every scroll event slower (see
    /// `GalleryGridView.masonryGrid`).
    let onHoverChange: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var isDarkMode: Bool { colorScheme == .dark }
    @State private var isHovered = false

    private var isPending: Bool {
        Date().timeIntervalSince(asset.dateAdded) < 30.0
    }

    var body: some View {
        if asset.isDeleted {
            Color.clear
        } else if rasterOnly {
            imageContent
                .fixedSize(horizontal: false, vertical: slotHeight != nil && asset.isTextAsset)
                .frame(maxWidth: .infinity)
                .frame(height: slotHeight, alignment: .top)
        } else {
            mainCardView
        }
    }

    private var mainCardView: some View {
        let cardBackground = isDarkMode ? Color.white.opacity(0.04) : Color.white.opacity(0.4)
        
        return imageContent
            // In a fixed slot, text cards keep their natural height (the slot
            // is a measured estimate; a few points short must not squeeze a
            // two-line title into one). Any overflow is clipped by the shape.
            .fixedSize(horizontal: false, vertical: slotHeight != nil && asset.isTextAsset)
            .frame(maxWidth: .infinity)
            .frame(height: slotHeight, alignment: .top)
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(cardBorder)
            .overlay(hoverOverlay)
            .scaleEffect(isHovered ? 1.02 : 1.0)
            // No card shadow: a blurred shadow per card is re-rendered every
            // frame while the grid zooms or re-arranges (~35 ms a frame with a
            // dense grid on screen). The hairline border separates cards.
            .animation(MagpieTheme.microMotion, value: isHovered)
            .animation(MagpieTheme.uiMotion, value: isSelected)
            // Window frame of the hovered card only, for the dust effect on
            // delete (DustEffect.swift). One reader at a time, not per card.
            .background {
                if isHovered { CardFrameProbe(id: asset.id) }
            }
            .onHover { hovering in
                isHovered = hovering
                onHoverChange(hovering)
            }
            .onTapGesture {
                onSelect()
            }
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(
                isSelected ? MagpieTheme.accent : (isDarkMode ? Color.white.opacity(0.08) : Color.black.opacity(0.08)),
                lineWidth: isSelected ? 2 : 0.8
            )
    }

    private var hoverOverlay: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(isDarkMode ? Color.white.opacity(isHovered && !isSelected ? 0.04 : 0) : Color.black.opacity(isHovered && !isSelected ? 0.02 : 0))
    }


    // MARK: - Image Content

    private var imageContent: some View {
        Group {
            switch asset.assetType {
            case .image:
                thumbnail
                
            case .gif:
                ZStack(alignment: .topLeading) {
                    thumbnail
                    
                    // GIF Badge
                    Text("GIF")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.black.opacity(0.65))
                        )
                        .padding(8)
                }
                
            case .video:
                ZStack(alignment: .bottomTrailing) {
                    thumbnail
                    
                    // Video Play Icon overlay
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.3), radius: 3, x: 0, y: 1)
                        .padding(8)
                }
                
            case .webLink:
                webLinkCard

            case .codeSnippet:
                codeSnippetCard

            case .mcpServer:
                mcpServerCard

            case .skill:
                skillCard
            }
        }
        .modifier(MediaSlot(ratio: mediaAspectRatio))
    }

    /// The media thumbnail (clear in raster mode: the layer canvas draws it).
    @ViewBuilder
    private var thumbnail: some View {
        if rasterOnly {
            Color.clear
        } else {
            CachedImageView(relativePath: asset.relativeFilePath, maxSize: maxImageSize, placeholderTint: placeholderTint)
        }
    }

    /// The image's dominant color (from import / color backfill), shown while
    /// the thumbnail loads. nil when not indexed yet → the usual spinner.
    private var placeholderTint: Color? {
        guard let hex = asset.dominantColorsHex?.first,
              let rgb = ColorIndex.parseHex(hex) else { return nil }
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b).opacity(0.85)
    }

    /// Stored width ÷ height for media cards, nil when unknown or not media.
    /// Reserving this shape up front gives the card its final height before
    /// the thumbnail loads. Without it the loading placeholder is only a few
    /// points tall, so cards recreated above the viewport (LazyVStack) grow
    /// after appearing and the grid jumps while scrolling up.
    private var mediaAspectRatio: CGFloat? {
        switch asset.assetType {
        case .image, .gif, .video:
            guard asset.imageWidth > 0, asset.imageHeight > 0 else { return nil }
            return asset.aspectRatio
        default:
            return nil
        }
    }

    // MARK: - MCP Server / Skill cards (TextAssetCards.swift)

    private var mcpServerCard: some View {
        MCPCardContent(asset: asset, isDarkMode: isDarkMode)
    }

    private var skillCard: some View {
        SkillCardContent(asset: asset, isDarkMode: isDarkMode)
    }

    // MARK: - Specialized Bookmark Card

    private var webLinkCard: some View {
        ZStack(alignment: .bottomLeading) {
            // Full-bleed screenshot or placeholder
            if !asset.relativeFilePath.isEmpty {
                Group {
                    if rasterOnly {
                        Color.clear
                    } else {
                        CachedImageView(
                            relativePath: asset.relativeFilePath,
                            maxSize: maxImageSize,
                            contentMode: .fill,
                            placeholderTint: placeholderTint
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                webLinkPlaceholder
            }

            // Gradient so text is always readable against any screenshot
            LinearGradient(
                colors: [.clear, .black.opacity(0.72)],
                startPoint: UnitPoint(x: 0.5, y: 0.25),
                endPoint: .bottom
            )

            // Domain + title overlay
            VStack(alignment: .leading, spacing: 3) {
                if let host = URL(string: asset.sourceURL)?.host, !host.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "globe")
                            .font(.system(size: 9))
                        Text(host)
                            .font(.system(size: 9, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(0.65))
                }
                Text(asset.title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1.6, contentMode: .fit)
        .clipped()
    }

    private var webLinkPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [
                    MagpieTheme.adaptive(light: Color(white: 0.95), dark: Color(red: 0.10, green: 0.18, blue: 0.20)),
                    MagpieTheme.adaptive(light: Color(white: 0.90), dark: Color(red: 0.06, green: 0.09, blue: 0.10))
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if isPending {
                VStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(MagpieTheme.fg(0.55))
                    Text("Generating preview…")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(MagpieTheme.fg(0.45))
                }
            } else {
                Image(systemName: "globe")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(MagpieTheme.accent.opacity(0.65))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Specialized Code Snippet Card

    private var codeSnippetCard: some View {
        SnippetCardContent(asset: asset, isDarkMode: isDarkMode)
    }
}

/// Locks a media card to its known aspect ratio (no-op when unknown).
private struct MediaSlot: ViewModifier {
    let ratio: CGFloat?

    func body(content: Content) -> some View {
        if let ratio {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(ratio, contentMode: .fit)
                .clipped()
        } else {
            content
        }
    }
}

// The closures make the card look "always changed" to SwiftUI (closures can't
// be compared), so every gallery re-render — a menu opening, a drop hover, a
// selection — re-ran the body of every card on screen. Comparing the real
// inputs lets SwiftUI skip unchanged cards. The closures are safe to ignore:
// they only write to state that is the same for the card's whole life.
// The card still re-renders on its own when its asset changes (it reads the
// asset's properties in `body`), and on its own hover state.
extension AssetCardView: Equatable {
    static func == (lhs: AssetCardView, rhs: AssetCardView) -> Bool {
        lhs.asset === rhs.asset
            && lhs.isSelected == rhs.isSelected
            && lhs.isTrashView == rhs.isTrashView
            && lhs.maxImageSize == rhs.maxImageSize
            && lhs.slotHeight == rhs.slotHeight
            && lhs.rasterOnly == rhs.rasterOnly
    }
}
