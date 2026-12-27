//
//  PagePicture.swift
//  Magpie
//
//  A picture of a scrolling page, for the effects drawn from it (BirthEffect,
//  LightWave).
//

import MetalKit
import SwiftUI

/// The scrolling page as it is now, on the page's colour.
struct PagePicture {
    let image: CGImage
    let pageColor: MTLClearColor
    /// How far down the page it was taken, in points.
    let scrolled: CGFloat

    init?(of page: NSScrollView?) {
        guard let page, page.window != nil,
              let rep = page.bitmapImageRepForCachingDisplay(in: page.bounds)
        else { return nil }
        page.cacheDisplay(in: page.bounds, to: rep)
        guard let image = rep.cgImage, let space = image.colorSpace,
              let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var color = CGColor(gray: 0, alpha: 1)
        page.effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor(MagpieTheme.page).cgColor }
        color = color.converted(to: space, intent: .defaultIntent, options: nil) ?? color
        context.setFillColor(color)
        context.fill(bounds)
        context.draw(image, in: bounds)
        guard let picture = context.makeImage(), let parts = color.components, parts.count >= 3 else { return nil }
        self.image = picture
        pageColor = MTLClearColor(red: parts[0], green: parts[1], blue: parts[2], alpha: 1)
        scrolled = page.documentVisibleRect.minY
    }
}

/// In a scrolling page's content: hands over the scroll view around it.
struct ScrollViewFinder: NSViewRepresentable {
    let onFind: (NSScrollView) -> Void

    func makeNSView(context: Context) -> Finder { Finder(onFind: onFind) }
    func updateNSView(_ view: Finder, context: Context) {}

    final class Finder: NSView {
        private let onFind: (NSScrollView) -> Void

        init(onFind: @escaping (NSScrollView) -> Void) {
            self.onFind = onFind
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, let enclosingScrollView { onFind(enclosingScrollView) }
        }
    }
}
