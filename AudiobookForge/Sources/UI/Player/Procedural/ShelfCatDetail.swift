import CoreGraphics
import Foundation
import ImageIO

// "High" pixel detail for the shelf cat (v5.3): shelf_cat.png (15 frames of
// 20×16) kept exactly in design and poses, redrawn at 2× with more detail.

extension PixelKit {
    static func loadLayer(_ url: URL) -> Layer? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return layer(from: img)
    }

    /// A picture as a layer (alpha ≤ 50 % → transparent).
    static func layer(from img: CGImage) -> Layer? {
        let w = img.width, h = img.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let l = Layer(w, h)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            guard bytes[i + 3] > 128 else { continue }
            l[x, y] = C(Double(bytes[i]) / 255, Double(bytes[i + 1]) / 255, Double(bytes[i + 2]) / 255)
        } }
        return l
    }

    static func detailedShelfCat(_ sheet: Layer) -> Layer {
        func near(_ c: C?, _ hex: UInt32) -> Bool {
            guard let c else { return false }
            let t = C(hex); return abs(c.r - t.r) + abs(c.g - t.g) + abs(c.b - t.b) < 0.04
        }
        let orange: UInt32 = 0xeb994d, stripe: UInt32 = 0xbd6b2e, cream: UInt32 = 0xffdbad
        let outlines: [UInt32] = [0x764523, 0x5f3015]
        let eyes: [UInt32] = [0x38241a, 0x1c100c]
        let l = scale2x(sheet)
        let src = l.px
        func at(_ x: Int, _ y: Int) -> C? { (x >= 0 && y >= 0 && x < l.w && y < l.h) ? src[y * l.w + x] : nil }
        for y in 0..<l.h { for x in 0..<l.w {
            guard let c = at(x, y) else { continue }
            let up = at(x, y - 1), down = at(x, y + 1), left = at(x - 1, y), right = at(x + 1, y)
            let isOutline = outlines.contains { near(c, $0) }
            if isOutline {
                // thin the doubled outline: the inner half takes the fur's shade
                if up != nil && down != nil && left != nil && right != nil {
                    let inside = [up, down, left, right].compactMap { $0 }.first { n in near(n, orange) || near(n, cream) || near(n, stripe) }
                    if let inside { l[x, y] = near(inside, cream) ? C(0xe8bf8c) : C(0xc8702c) }
                }
                continue
            }
            if near(c, orange) || near(c, stripe) {
                let lit = (up == nil || outlines.contains { near(up, $0) }) || (at(x, y - 2) == nil)
                let dark = (down == nil || outlines.contains { near(down, $0) }) || (at(x, y + 2) == nil)
                if near(c, orange) {
                    if lit { l[x, y] = C(0xf7b768) } else if dark { l[x, y] = C(0xd27b36) }
                    else if hash(x, y, 3) > 0.92 { l[x, y] = C(0xd88a40) } // fur strokes
                } else if dark { l[x, y] = C(0xa55a24) }
            } else if near(c, cream) {
                let dark = (down == nil || outlines.contains { near(down, $0) })
                if dark { l[x, y] = C(0xf0c48e) } else if hash(x, y, 4) > 0.975 { l[x, y] = C(0xfff0dc) }
            } else if eyes.contains(where: { near(c, $0) }) {
                // a shine in the upper right of each eye block
                // (not on closed eyes: sleeping 6–7, stretching 11, yawning 14)
                let frame = x / 40
                if ![6, 7, 11, 14].contains(frame), !eyes.contains(where: { near(up, $0) }), eyes.contains(where: { near(left, $0) }) { l[x, y] = C(0xffffff) }
            }
        } }
        return l
    }
}
