import Foundation

/// Ambient scenes drawn from code (v5.2): each scene paints a still
/// background once and its moving parts per frame; rare events play now
/// and then with a progress 0…1.
extension PixelKit {

    // MARK: - Scene framework (ambient scenes, 160×90 coarse pixels)

    static let SW = 160, SH = 90

    /// A scene draws its still picture once; every frame copies it and paints
    /// what moves. Rare events (in the app: every 5–10 min, random) get a
    /// progress 0…1 while they play.
    protocol AmbientScene: Sendable {
        var name: String { get }
        /// 1: drawn at 160×90 (coarse), 2: drawn at 320×180 (fine).
        var nativeScale: Int { get }
        var events: [(name: String, duration: Double)] { get }
        func background() -> Layer
        func animate(_ l: Layer, t: Double, event: (index: Int, p: Double)?)
    }

    // MARK: - Noise

    static func noise2(_ x: Double, _ y: Double, _ seed: Int) -> Double {
        let xi = Int(floor(x)), yi = Int(floor(y))
        let fx = x - floor(x), fy = y - floor(y)
        let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
        let a = hash(xi, yi, seed), b = hash(xi + 1, yi, seed), c = hash(xi, yi + 1, seed), d = hash(xi + 1, yi + 1, seed)
        return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy
    }

    static func fbm(_ x: Double, _ y: Double, _ seed: Int, _ octaves: Int = 4) -> Double {
        var v = 0.0, amp = 0.5, f = 1.0, norm = 0.0
        for o in 0..<octaves { v += noise2(x * f, y * f, seed + o * 17) * amp; norm += amp; amp *= 0.5; f *= 2 }
        return v / norm
    }

    // MARK: - Drawing helpers

    static func fill(_ l: Layer, _ test: (Double, Double) -> Bool, _ color: (Int, Int) -> C) {
        for y in 0..<l.h { for x in 0..<l.w where test(Double(x) + 0.5, Double(y) + 0.5) { l[x, y] = color(x, y) } }
    }

    /// Fill with an outline colour on the shape's edge.
    static func shape(_ l: Layer, _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ test: @escaping (Double, Double) -> Bool,
               outline: C? = nil, _ color: (Int, Int) -> C) {
        let m = Mask(max(0, x0), max(0, y0), min(l.w - 1, x1), min(l.h - 1, y1), test)
        for (x, y) in m.points { l[x, y] = (outline != nil && m.edge(x, y)) ? outline! : color(x, y) }
    }

    /// Banded vertical gradient through a ramp.
    static func vgrad(_ l: Layer, _ y0: Int, _ y1: Int, _ r: Ramp, _ v0: Double, _ v1: Double, dither: Bool = true) {
        for y in y0...y1 {
            let t = Double(y - y0) / Double(max(1, y1 - y0))
            for x in 0..<l.w { l[x, y] = dither ? pick(r, v0 + (v1 - v0) * t, x, y) : band(r, v0 + (v1 - v0) * t) }
        }
    }

    /// A sprite from text rows; '.' is transparent.
    static func sprite(_ l: Layer, _ rows: [String], _ pal: [Character: C], x: Int, y: Int, flip: Bool = false) {
        for (ry, row) in rows.enumerated() {
            let chars = Array(row)
            for (rx, ch) in chars.enumerated() {
                guard let c = pal[ch] else { continue }
                l[flip ? x + chars.count - 1 - rx : x + rx, y + ry] = c
            }
        }
    }

    /// Smooth 0→1→0 envelope for event progress.
    static func envelope(_ p: Double, fade: Double = 0.15) -> Double {
        min(1, min(p / fade, (1 - p) / fade))
    }

    static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    /// Brighten/tint around a point with posterised rings (light sources).
    static func glow(_ l: Layer, cx: Double, cy: Double, rx: Double, ry: Double, _ tint: C, _ amount: Double, steps: Double = 3) {
        guard lighting else { return }
        let x0 = max(0, Int(cx - rx)), x1 = min(l.w - 1, Int(cx + rx)), y0 = max(0, Int(cy - ry)), y1 = min(l.h - 1, Int(cy + ry))
        guard x0 <= x1, y0 <= y1 else { return }
        for y in y0...y1 { for x in x0...x1 {
            let d = hypot((Double(x) + 0.5 - cx) / rx, (Double(y) + 0.5 - cy) / ry)
            guard d < 1, let c = l[x, y] else { continue }
            let level = ((1 - d) * steps).rounded(.up) / steps
            l[x, y] = c.mix(tint, amount * level)
        } }
    }

    /// Darken or tint the whole picture (flashes, night, outages).
    static func wash(_ l: Layer, _ tint: C, _ amount: Double) {
        guard lighting else { return }
        guard amount > 0.001 else { return }
        for i in 0..<l.px.count { if let c = l.px[i] { l.px[i] = c.mix(tint, amount) } }
    }

    /// Rain: slanted streaks on a moving pattern; `layer` 0 far, 1 near.
    static func rain(_ l: Layer, t: Double, count: Int, speed: Double, lean: Double, length: Int, color: C, alpha: Double, seed: UInt64) {
        var rng = RNG(seed)
        for _ in 0..<count {
            let x0 = rng.next() * Double(l.w + 40) - 20, phase = rng.next()
            let y = ((phase + t * speed / Double(l.h)).truncatingRemainder(dividingBy: 1)) * Double(l.h + length) - Double(length)
            for k in 0..<length {
                let yy = y + Double(k), xx = x0 + (yy) * lean
                l.blend(Int(xx), Int(yy), color, alpha * (0.5 + 0.5 * Double(k) / Double(length)))
            }
        }
    }

    /// Every ambient scene, by `name` (= `AmbientSound.rawValue`).
    static let allScenes: [any AmbientScene] = [
        FireScene(), RainScene(), StormScene(), ForestScene(), WaterScene(), OceanScene(), CityScene(), TrainScene(),
    ]

    static func scene(named name: String) -> (any AmbientScene)? { allScenes.first { $0.name == name } }
}

extension PixelKit.AmbientScene {
    var nativeScale: Int { 1 }
}

extension PixelKit {
    /// Draws a scene at the chosen pixel detail, frame by frame.
    final class SceneRenderer {
        private enum Mode { case coarse, refined, native, coarsened }
        let scene: any AmbientScene
        let detail: PixelDetail
        private let mode: Mode
        /// The still picture at output resolution.
        let still: Layer
        private var lit: Layer?       // refined: the coarse lit background
        private var fine: Layer?      // coarsened: the fine background

        init(scene: any AmbientScene, detail: PixelDetail) {
            self.scene = scene
            self.detail = detail
            if scene.nativeScale == 1 {
                if detail == .low {
                    mode = .coarse
                    still = scene.background()
                } else {
                    mode = .refined
                    lighting = false
                    let unlit = scene.background()
                    lighting = true
                    let lit = scene.background()
                    self.lit = lit
                    still = refineLit(unlit: unlit, lit: lit, frame: nil, materials(for: scene.name), seed: 7)
                }
            } else {
                let bg = scene.background()
                if detail == .high { mode = .native; still = bg }
                else { mode = .coarsened; fine = bg; still = coarsen(bg, 2) }
            }
        }

        var width: Int { still.w }
        var height: Int { still.h }

        func frame(t: Double, event: (index: Int, p: Double)?) -> Layer {
            switch mode {
            case .coarse, .native:
                let f = still.copy()
                scene.animate(f, t: t, event: event)
                return f
            case .refined:
                guard let lit else { return still }
                let c = lit.copy()
                scene.animate(c, t: t, event: event)
                return composeFine(fineBackground: still, lit: lit, frame: c)
            case .coarsened:
                guard let fine else { return still }
                let f = fine.copy()
                scene.animate(f, t: t, event: event)
                return coarsen(f, 2, unchangedFrom: (fine, still))
            }
        }
    }

    /// Fine frame = fine background + what moved in the coarse frame (the
    /// difference to the coarse background, each pixel as a 2×2 block): a
    /// flicker or flash brightens the fine texture instead of hiding it.
    static func composeFine(fineBackground: Layer, lit: Layer, frame: Layer) -> Layer {
        let out = fineBackground.copy()
        for y in 0..<frame.h { for x in 0..<frame.w {
            guard let c = frame.px[y * frame.w + x], let b = lit.px[y * lit.w + x], c != b else { continue }
            let dr = c.r - b.r, dg = c.g - b.g, db = c.b - b.b
            // a solid thing in front (dog, bird, rain) replaces; a soft change of light adds
            let solid = max(abs(dr), abs(dg), abs(db)) > 0.12 || abs(dr) + abs(dg) + abs(db) > 0.24
            for dy in 0..<2 { for dx in 0..<2 {
                let i = (2 * y + dy) * out.w + 2 * x + dx
                guard i < out.px.count else { continue }
                guard !solid, let f = out.px[i] else { out.px[i] = c; continue }
                out.px[i] = C(min(1, max(0, f.r + dr)), min(1, max(0, f.g + dg)), min(1, max(0, f.b + db)))
            } }
        } }
        return out
    }
}
