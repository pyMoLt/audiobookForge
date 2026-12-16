import CoreGraphics
import Foundation

/// Pixel-art toolkit for the code-drawn scenes (v5.2): colour ramps,
/// ordered dithering, masks and shapes, light, noise. Everything the app
/// shows in its ambient scenes and the library banner is drawn with this —
/// no image assets.
enum PixelKit {
    // Scene lab (prototype, not part of the app yet): the librarian-cat desk
    // scene drawn entirely from code — no image assets. 320×180 pixel art,
    // palette ramps + ordered dithering + selective outlines, the cat on her
    // own layer with pose parameters so she can be animated later.
    //
    //   swiftc -O scripts/scene_lab/*.swift -o /tmp/scene_lab && /tmp/scene_lab <out-dir>


    // MARK: - Colour, ramps, dithering

    struct C: Equatable {
        var r: Double, g: Double, b: Double
        init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
        init(_ hex: UInt32) {
            r = Double((hex >> 16) & 0xFF) / 255; g = Double((hex >> 8) & 0xFF) / 255; b = Double(hex & 0xFF) / 255
        }
        func mix(_ o: C, _ t: Double) -> C { C(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
        func times(_ f: Double) -> C { C(min(1, r * f), min(1, g * f), min(1, b * f)) }
    }

    typealias Ramp = [C]
    static func ramp(_ hexes: UInt32...) -> Ramp { hexes.map { C($0) } }

    static let bayer: [[Double]] = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]].map { $0.map { ($0 + 0.5) / 16 } }
    @inline(__always) static func dith(_ x: Int, _ y: Int) -> Double { bayer[y & 3][x & 3] }

    /// Continuous ramp index → colour, dithered between neighbours.
    static func pick(_ r: Ramp, _ v: Double, _ x: Int, _ y: Int) -> C {
        let v = max(0, min(Double(r.count - 1), v))
        let i = Int(v)
        if i >= r.count - 1 { return r[r.count - 1] }
        // Clean areas; a checker only in a narrow seam between two shades.
        let f = v - Double(i)
        if f < 0.4 { return r[i] }
        if f > 0.6 { return r[i + 1] }
        return (x + y) & 1 == 0 ? r[i + 1] : r[i]
    }

    /// Ramp lookup without dithering: coherent streaks (wood grain, bands).
    static func band(_ r: Ramp, _ v: Double) -> C { r[max(0, min(r.count - 1, Int(v.rounded())))] }

    struct RNG {
        var s: UInt64
        init(_ seed: UInt64) { s = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func next() -> Double {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            return Double(s % 1_000_003) / 1_000_003
        }
        mutating func int(_ a: Int, _ b: Int) -> Int { a + Int(next() * Double(b - a + 1)) }
        mutating func chance(_ p: Double) -> Bool { next() < p }
    }

    static func hash(_ x: Int, _ y: Int, _ seed: Int = 0) -> Double {
        var h = UInt64(bitPattern: Int64(x &* 374_761_393 &+ y &* 668_265_263 &+ seed &* 2_147_483_647))
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Double((h ^ (h >> 16)) & 0xFFFF) / 65535
    }

    static func noise1(_ x: Double, _ seed: Int) -> Double {
        let i = Int(floor(x)), f = x - floor(x)
        let a = hash(i, 0, seed), b = hash(i + 1, 0, seed)
        let t = f * f * (3 - 2 * f)
        return a + (b - a) * t
    }

    // MARK: - Layers

    final class Layer {
        let w: Int, h: Int
        var px: [C?]
        init(_ w: Int, _ h: Int) { self.w = w; self.h = h; px = Array(repeating: nil, count: w * h) }
        func inside(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h }
        subscript(x: Int, y: Int) -> C? {
            get { inside(x, y) ? px[y * w + x] : nil }
            set { if inside(x, y) { px[y * w + x] = newValue } }
        }
        func blend(_ x: Int, _ y: Int, _ c: C, _ a: Double) {
            guard inside(x, y), let base = px[y * w + x] else { return }
            px[y * w + x] = base.mix(c, a)
        }
        func copy() -> Layer { let c = Layer(w, h); c.px = px; return c }
        func over(_ top: Layer, dx: Int = 0, dy: Int = 0) {
            for y in 0..<top.h { for x in 0..<top.w { if let c = top.px[y * top.w + x] { self[x + dx, y + dy] = c } } }
        }
    }

    /// Pixels of a shape, sampled at pixel centres.
    struct Mask {
        var points: [(Int, Int)] = []
        var set: Set<Int> = []
        init(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ test: (Double, Double) -> Bool) {
            for y in y0...y1 { for x in x0...x1 where test(Double(x) + 0.5, Double(y) + 0.5) {
                points.append((x, y)); set.insert(y * 4096 + x)
            } }
        }
        func has(_ x: Int, _ y: Int) -> Bool { set.contains(y * 4096 + x) }
        func edge(_ x: Int, _ y: Int) -> Bool { !has(x - 1, y) || !has(x + 1, y) || !has(x, y - 1) || !has(x, y + 1) }
        /// Edge facing down or right (shadow side).
        func shadowEdge(_ x: Int, _ y: Int) -> Bool { !has(x + 1, y) || !has(x, y + 1) }
    }

    static func paint(_ l: Layer, _ m: Mask, outline: ((Int, Int) -> C)? = nil, _ color: (Int, Int) -> C) {
        for (x, y) in m.points {
            if let outline, m.edge(x, y) { l[x, y] = outline(x, y) } else { l[x, y] = color(x, y) }
        }
    }

    static func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> (Double, Double) -> Bool {
        { x, y in let dx = (x - cx) / rx, dy = (y - cy) / ry; return dx * dx + dy * dy <= 1 }
    }

    static func superellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ p: Double) -> (Double, Double) -> Bool {
        { x, y in pow(abs((x - cx) / rx), p) + pow(abs((y - cy) / ry), p) <= 1 }
    }

    static func polygon(_ pts: [(Double, Double)]) -> (Double, Double) -> Bool {
        { x, y in
            var inside = false
            var j = pts.count - 1
            for i in 0..<pts.count {
                let (xi, yi) = pts[i], (xj, yj) = pts[j]
                if (yi > y) != (yj > y), x < (xj - xi) * (y - yi) / (yj - yi) + xi { inside.toggle() }
                j = i
            }
            return inside
        }
    }

    static func line(_ l: Layer, _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ c: (Int, Int) -> C) {
        var x = x0, y = y0
        let dx = abs(x1 - x0), dy = -abs(y1 - y0), sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1
        var err = dx + dy
        while true {
            l[x, y] = c(x, y)
            if x == x1 && y == y1 { break }
            let e2 = 2 * err
            if e2 >= dy { err += dy; x += sx }
            if e2 <= dx { err += dx; y += sy }
        }
    }

    static func rect(_ l: Layer, _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ c: (Int, Int) -> C) {
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 { for x in x0...x1 { l[x, y] = c(x, y) } }
    }

    /// Dithered brighten/darken towards `tint` with strength 0…1.
    /// Lab only: draw without light (glow, wash, glaze) to separate
    /// materials from lighting. Always on in the app.
    nonisolated(unsafe) static var lighting = true

    static func glaze(_ l: Layer, _ test: (Double, Double) -> Double, _ tint: C, _ amount: Double) {
        guard lighting else { return }
        for y in 0..<l.h { for x in 0..<l.w {
            let s = test(Double(x) + 0.5, Double(y) + 0.5)
            guard s > 0, let c = l[x, y] else { continue }
            // Posterised bands (no per-pixel dither): reads as pixel-art light.
            let level = (min(1, s) * 3).rounded(.down) / 3
            if level > 0 { l[x, y] = c.mix(tint, amount * level) }
        } }
    }

    /// Coarser pixels: each `f`×`f` block becomes one pixel — the colour most
    /// blocks share, or (all different) the one nearest the block's mean.
    static func coarsen(_ l: Layer, _ f: Int, unchangedFrom base: (fine: Layer, coarse: Layer)? = nil) -> Layer {
        let out = Layer((l.w + f - 1) / f, (l.h + f - 1) / f) // a partial block at the edge counts too
        var cs: [C] = []
        cs.reserveCapacity(f * f)
        for y in 0..<out.h { for x in 0..<out.w {
            cs.removeAll(keepingCapacity: true)
            var same = base != nil
            for dy in 0..<f { for dx in 0..<f {
                let px = l[x * f + dx, y * f + dy]
                if same, px != base!.fine[x * f + dx, y * f + dy] { same = false }
                if let c = px { cs.append(c) }
            } }
            // a block that did not move keeps the still's pixel
            if same, let base { out[x, y] = base.coarse[x, y]; continue }
            guard !cs.isEmpty else { continue }
            var best = cs[0], bestCount = 0
            for i in cs.indices {
                var n = 0
                for j in cs.indices where cs[j] == cs[i] { n += 1 }
                if n > bestCount { best = cs[i]; bestCount = n }
            }
            if bestCount == 1 {
                var r = 0.0, g = 0.0, b = 0.0
                for c in cs { r += c.r; g += c.g; b += c.b }
                let n = Double(cs.count), m = C(r / n, g / n, b / n)
                var bestD = Double.infinity
                for c in cs {
                    let d = abs(c.r - m.r) + abs(c.g - m.g) + abs(c.b - m.b)
                    if d < bestD { bestD = d; best = c }
                }
            }
            out[x, y] = best
        } }
        return out
    }

    /// Back to scene size, each pixel as an `f`×`f` block.
    static func enlarge(_ l: Layer, _ f: Int) -> Layer {
        let out = Layer(l.w * f, l.h * f)
        for y in 0..<out.h { for x in 0..<out.w { out[x, y] = l[x / f, y / f] } }
        return out
    }

    static func cgImage(_ l: Layer, scale: Int) -> CGImage {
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
        return ctx.makeImage()!
    }
}
