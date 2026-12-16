import Foundation

// "High" pixel detail (v5.3): a finer version of a scene — Scale2x for
// smooth diagonals and curves, then a detail pass per material that adds
// texture with the neighbouring shades of the same colour ramp. The light
// is separated (`PixelKit.lighting`) and added back softly.

extension PixelKit {
    enum Texture { case grainH, grainV, speckle, leaf, blades, water, fabric, soft, leather }

    /// Scale2x: doubles the size, rounding off stair steps on edges.
    static func scale2x(_ l: Layer) -> Layer {
        let out = Layer(l.w * 2, l.h * 2)
        for y in 0..<l.h { for x in 0..<l.w {
            guard let p = l[x, y] else { continue }
            let a = l[x, y - 1] ?? p, b = l[x + 1, y] ?? p, c = l[x - 1, y] ?? p, d = l[x, y + 1] ?? p
            out[2 * x, 2 * y] = (c == a && c != d && a != b) ? a : p
            out[2 * x + 1, 2 * y] = (a == b && a != c && b != d) ? b : p
            out[2 * x, 2 * y + 1] = (d == c && d != b && c != a) ? c : p
            out[2 * x + 1, 2 * y + 1] = (b == d && b != a && d != c) ? d : p
        } }
        return out
    }

    /// Finer version: Scale2x, then each material gets its texture.
    static func refine(_ coarse: Layer, _ materials: [(Ramp, Texture)], seed: Int = 0) -> Layer {
        let l = scale2x(coarse)
        var lookup: [String: (Ramp, Int, Texture)] = [:]
        func key(_ c: C) -> String { "\(Int(c.r * 255)),\(Int(c.g * 255)),\(Int(c.b * 255))" }
        for (r, t) in materials { for (i, c) in r.enumerated() { lookup[key(c)] = (r, i, t) } }
        let source = l.px
        for y in 0..<l.h { for x in 0..<l.w {
            guard let c = source[y * l.w + x], let (r, i, t) = lookup[key(c)] else { continue }
            let fx = Double(x), fy = Double(y)
            var d = 0
            switch t {
            case .grainH:
                // continuous grain lines along the board, knots now and then
                let line = noise1(fx * 0.09 + fy * 13.7, seed + 1)
                d = (y % 2 == 0 && line > 0.58) ? -1 : (y % 3 == 1 && noise1(fx * 0.2 + fy * 7, seed + 9) > 0.8 ? 1 : 0)
            case .grainV:
                let line = noise1(fy * 0.09 + fx * 13.7, seed + 2)
                d = (x % 2 == 0 && line > 0.58) ? -1 : (x % 3 == 1 && noise1(fy * 0.2 + fx * 7, seed + 10) > 0.8 ? 1 : 0)
            case .speckle:
                let n = noise2(fx * 0.6, fy * 0.6, seed + 3) * 0.7 + hash(x, y, seed + 3) * 0.3
                d = n > 0.66 ? 1 : (n < 0.3 ? -1 : 0)
            case .leaf:
                let n = noise2(fx * 0.38, fy * 0.38, seed + 4) * 0.75 + hash(x, y, seed + 5) * 0.25
                d = n > 0.6 ? 1 : (n < 0.36 ? -1 : 0)
            case .blades:
                // blades: a light tip over a dark root, in most columns
                let col = hash(x, y / 4, seed + 6)
                d = col > 0.78 ? (y % 4 == 0 ? 1 : (y % 4 == 3 ? -1 : 0)) : 0
            case .water:
                let n = noise2(fx * 0.14, fy * 1.2, seed + 7)
                d = n > 0.7 ? 1 : (n < 0.22 ? -1 : 0)
            case .fabric:
                d = (x + y) % 3 == 0 ? -1 : ((x - y + 300) % 6 == 0 ? 1 : 0)
            case .leather:
                // smooth hide: broad soft sheen, a few creases
                let n = noise2(fx * 0.1, fy * 0.16, seed + 11)
                d = n > 0.72 ? 1 : (noise1(fx * 0.3 + fy * 5.3, seed + 12) > 0.9 && y % 5 == 0 ? -1 : 0)
            case .soft:
                let n = noise2(fx * 0.12, fy * 0.2, seed + 8)
                d = n > 0.78 ? 1 : (n < 0.18 ? -1 : 0)
            }
            if d != 0 { l[x, y] = r[max(0, min(r.count - 1, i + d))] }
        } }
        return l
    }

    /// Which ramps of a scene are which material.
    static func materials(for name: String) -> [(Ramp, Texture)] {
        switch name {
        case "fire":
            return [(FireScene.wood, .grainH), (FireScene.stone, .speckle), (FireScene.leather, .leather), (FireScene.rug, .fabric), (FireScene.paper, .soft)]
        case "rain":
            return [(RainScene.grass, .blades), (RainScene.leaves, .leaf), (RainScene.bark, .grainV), (RainScene.water, .water), (RainScene.fog, .soft)]
        case "storm":
            return [(StormScene.hill, .blades), (StormScene.cloud, .soft), (StormScene.barn, .grainV), (StormScene.roof, .grainH)]
        case "forest":
            // no texture on the trunks: smooth bark reads better
            return [(ForestScene.moss, .leaf), (ForestScene.water, .water), (ForestScene.rock, .speckle)]
        case "water":
            return [(WaterScene.grass, .blades), (WaterScene.hill, .leaf), (WaterScene.rock, .speckle), (WaterScene.water, .water),
                    (WaterScene.cloud, .soft), (WaterScene.haze, .soft)]
        case "ocean":
            return [(OceanScene.sea, .water), (OceanScene.cliff, .speckle), (OceanScene.cloud, .soft)]
        case "cyberpunk":
            return [(CityScene.near, .speckle), (CityScene.mid, .speckle), (CityScene.far, .soft)]
        case "library":
            return [(P.shelf, .grainH), (P.desk, .grainH), (P.wall, .grainV), (P.vest, .fabric), (P.cushion, .fabric),
                    (P.card, .soft)]
        default:
            return []
        }
    }

    /// Finer scene: refine the unlit picture, add the light back as a smooth
    /// difference (bilinear at the fine grid), then the moving parts on top.
    static func refineLit(unlit: Layer, lit: Layer, frame: Layer?, _ materials: [(Ramp, Texture)], seed: Int) -> Layer {
        let fine = refine(unlit, materials, seed: seed)
        func diff(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let xx = max(0, min(lit.w - 1, x)), yy = max(0, min(lit.h - 1, y))
            guard let a = lit[xx, yy], let b = unlit[xx, yy] else { return (0, 0, 0) }
            return (a.r - b.r, a.g - b.g, a.b - b.b)
        }
        for y in 0..<fine.h { for x in 0..<fine.w {
            guard let c = fine[x, y] else { continue }
            // sample the coarse difference between pixel centres
            let gx = (Double(x) + 0.5) / 2 - 0.5, gy = (Double(y) + 0.5) / 2 - 0.5
            let x0 = Int(floor(gx)), y0 = Int(floor(gy)), tx = gx - floor(gx), ty = gy - floor(gy)
            let d00 = diff(x0, y0), d10 = diff(x0 + 1, y0), d01 = diff(x0, y0 + 1), d11 = diff(x0 + 1, y0 + 1)
            func mixd(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double { (a * (1 - tx) + b * tx) * (1 - ty) + (c * (1 - tx) + d * tx) * ty }
            let r = mixd(d00.0, d10.0, d01.0, d11.0), g = mixd(d00.1, d10.1, d01.1, d11.1), b = mixd(d00.2, d10.2, d01.2, d11.2)
            fine[x, y] = C(min(1, max(0, c.r + r)), min(1, max(0, c.g + g)), min(1, max(0, c.b + b)))
        } }
        // moving parts (flames, rain, stars …) on top, as 2×2 blocks
        guard let frame else { return fine }
        for y in 0..<frame.h { for x in 0..<frame.w {
            guard let c = frame[x, y], c != lit[x, y] else { continue }
            for dy in 0..<2 { for dx in 0..<2 { fine[2 * x + dx, 2 * y + dy] = c } }
        } }
        return fine
    }
}
