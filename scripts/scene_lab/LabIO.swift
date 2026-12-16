import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension PixelKit {
    static func savePNG(_ l: Layer, scale: Int, to url: URL) {
        let w = l.w * scale, h = l.h * scale
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            if let c = l.px[(y / scale) * l.w + x / scale] {
                bytes[i] = UInt8(max(0, min(255, c.r * 255))); bytes[i + 1] = UInt8(max(0, min(255, c.g * 255)))
                bytes[i + 2] = UInt8(max(0, min(255, c.b * 255))); bytes[i + 3] = 255
            }
        } }
        let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    static func saveGIF(_ frames: [Layer], scale: Int, delay: Double, to url: URL) {
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in frames {
            CGImageDestinationAddImage(dest, cgImage(frame, scale: scale),
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
        CGImageDestinationFinalize(dest)
    }


}
