//
//  SoftShadow.swift
//  Magpie
//
//  Shadows for Core Animation content without a live blur. The shadow of a
//  rounded rectangle is drawn once into a small image and stretched to any
//  size as a nine-part image (`contentsCenter`: the corners keep their size).
//  Used by the viewer's image and its flying copy: a CALayer/SwiftUI shadow
//  would be blurred again on every frame of the flight. Grid cards have no
//  shadow (owner's call).
//
//  The image is empty where the content covers it, so nothing shows through
//  see-through images.
//

import AppKit
import QuartzCore

struct SoftShadow {
    let image: CGImage
    let scale: CGFloat
    /// How far the shadow layer reaches past the content on every side.
    let margin: CGFloat

    /// The viewer's image and its flying copy: the same shadow, so the
    /// hand-over between the two can't be seen.
    static func viewer(dark: Bool) -> SoftShadow? { dark ? viewerDark : viewerLight }

    // `Elevation.high`.
    private static let viewerLight = SoftShadow(corner: 10, blur: 20, y: 8, alpha: 0.10, scale: 1)
    private static let viewerDark = SoftShadow(corner: 10, blur: 28, y: 14, alpha: 0.40, scale: 1)

    /// `blur` is like CALayer's `shadowRadius`.
    private init?(corner: CGFloat, blur: CGFloat, y: CGFloat, alpha: CGFloat, scale: CGFloat) {
        let reach = (blur * 2.6).rounded(.up)
        margin = reach + y
        self.scale = scale
        let cap = margin + corner + reach
        let side = cap * 2 + 2
        let pixels = Int(side * scale)
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let shape = CGRect(x: margin, y: margin, width: side - margin * 2, height: side - margin * 2)
        // The shape itself is drawn outside the image; only its shadow lands
        // inside. (Shadow offset and blur are in pixels, y up.)
        context.saveGState()
        context.setShadow(offset: CGSize(width: side * 2 * scale, height: -y * scale), blur: blur * 2 * scale,
                          color: CGColor(gray: 0, alpha: alpha))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.addPath(CGPath(roundedRect: shape.offsetBy(dx: -side * 2, dy: 0),
                               cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.fillPath()
        context.restoreGState()
        // Empty under the content (1 pt in, so no light line at its edge).
        context.setBlendMode(.clear)
        context.addPath(CGPath(roundedRect: shape.insetBy(dx: 1, dy: 1),
                               cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.fillPath()
        guard let image = context.makeImage() else { return nil }
        self.image = image
    }

    /// Puts this shadow on `layer`. Give the layer `frame(around:)`.
    func apply(to layer: CALayer) {
        layer.contents = image
        layer.contentsScale = scale
        layer.contentsGravity = .resize
        let side = CGFloat(image.width) / scale
        let middle = 2 / side
        layer.contentsCenter = CGRect(x: 0.5 - middle / 2, y: 0.5 - middle / 2, width: middle, height: middle)
    }

    func frame(around rect: CGRect) -> CGRect { rect.insetBy(dx: -margin, dy: -margin) }
}
