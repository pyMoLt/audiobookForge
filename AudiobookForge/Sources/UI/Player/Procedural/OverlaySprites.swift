import CoreGraphics
import Foundation

extension PixelKit {
    /// Tiny sprites for the glow overlay above the UI (drops on the glass,
    /// fireflies), drawn here instead of shipped as images.
    enum OverlaySprite { case drop, firefly }

    static func overlaySprite(_ sprite: OverlaySprite) -> CGImage? {
        switch sprite {
        case .drop:
            // a raindrop on glass: faint rim, bright lower edge, one glint
            let rows = [".aa.", "abba", "abdb", "abbc", ".cc."]
            let colours: [Character: (Double, Double, Double, Double)] = [
                "a": (0.80, 0.86, 0.94, 0.16), "b": (0.70, 0.78, 0.88, 0.10),
                "c": (0.90, 0.94, 1.00, 0.42), "d": (1, 1, 1, 0.75),
            ]
            return rgba(rows, colours)
        case .firefly:
            let rows = [".g.", "gwg", ".g."]
            return rgba(rows, ["g": (0.85, 1.0, 0.45, 0.55), "w": (1, 1, 0.9, 1)])
        }
    }

    /// Text rows → premultiplied RGBA image; '.' is transparent.
    static func rgba(_ rows: [String], _ colours: [Character: (Double, Double, Double, Double)]) -> CGImage? {
        let w = rows.map(\.count).max() ?? 0, h = rows.count
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                guard let c = colours[ch] else { continue }
                let i = (y * w + x) * 4
                bytes[i] = UInt8(c.0 * c.3 * 255); bytes[i + 1] = UInt8(c.1 * c.3 * 255)
                bytes[i + 2] = UInt8(c.2 * c.3 * 255); bytes[i + 3] = UInt8(c.3 * 255)
            }
        }
        return bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }
}
