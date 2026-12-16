import Foundation

extension PixelKit {

    /// A sunny river valley: hills, a cottage, the river winding towards us.
    struct WaterScene: AmbientScene {
        let name = "water"
        let events: [(name: String, duration: Double)] = [("a hot-air balloon drifts over", 12), ("a fish leaps", 2.5), ("a flock of birds", 5)]

        static let sky = ramp(0x6aa4d0, 0x7cb0d8, 0x90bee0, 0xa6cce8, 0xbcdaee, 0xd4e8f4)
        static let cloud = ramp(0xa8bccc, 0xc8d6e2, 0xe4ecf4, 0xfcfdff)
        static let haze = ramp(0x6a8c9e, 0x7c9cac, 0x8eacb8, 0xa2bcc6)
        static let hill = ramp(0x3e6436, 0x4c743c, 0x5c8444, 0x6c944c, 0x80a656)
        static let grass = ramp(0x2c4a1c, 0x3a5c22, 0x4a6e28, 0x5a8030, 0x6c9238, 0x82a644, 0x9aba52)
        static let rock = ramp(0x3c3832, 0x524c44, 0x6a6256, 0x827868, 0x9c907e)
        static let water = ramp(0x24506e, 0x2e5e80, 0x3a6e90, 0x4a80a2, 0x6094b4, 0x80aec8, 0xaccade)

        func river(_ y: Double) -> (cx: Double, w: Double) {
            let d = max(0, y - 44) / 46
            return (86 - sin(d * 3.6) * 18 * d - d * 6, 0.8 + d * d * 26 + d * 2)
        }

        func background() -> Layer {
            let l = Layer(SW, SH)
            vgrad(l, 0, 46, Self.sky, 0.6, 5.2)
            // hazy far hills, green rolling hills
            fill(l, { x, y in y > 36 - fbm(x * 0.03, 0, 101, 3) * 10 }) { x, y in band(Self.haze, 2.6 - Double(y - 30) * 0.06) }
            // rolling hills cut into fields by hedgerows
            fill(l, { x, y in y > 44 - sin(x * 0.045 + 0.6) * 4 - fbm(x * 0.06, 1, 102, 3) * 6 }) { x, y in
                let fx = Double(x) * 0.07 + Double(y) * 0.28 + fbm(Double(x) * 0.05, Double(y) * 0.1, 103, 2) * 1.5
                let fy = Double(x) * 0.05 - Double(y) * 0.32
                let hedge = fx - floor(fx) < 0.09 || fy - floor(fy) < 0.07
                if hedge { return band(Self.hill, 0.4) }
                let field = hash(Int(floor(fx)), Int(floor(fy)), 104)
                let tone = field < 0.2 ? band(ramp(0x9a9a4a, 0xb4ae5a), 0.6) : band(Self.hill, 1.8 + field * 2.4)
                return tone
            }
            // meadow in front, brighter in the light
            fill(l, { x, y in y > 50 + sin(x * 0.05) * 2 }) { x, y in
                let d = (Double(y) - 50) / 40
                return band(Self.grass, 4.6 - d * 2.2 + (noise2(Double(x) * 0.35, Double(y) * 0.6, 104) - 0.5) * 1.2)
            }
            // river
            fill(l, { x, y in let r = river(y); return y > 43 && abs(x - r.cx) < r.w }) { x, y in
                let r = river(Double(y)), d = (Double(y) - 44) / 46
                return band(Self.water, 5.4 - d * 2.8 - abs(Double(x) - r.cx) / r.w * 0.8)
            }
            // rocky, earthy banks near us
            for y in 56..<SH {
                let r = river(Double(y)), d = (Double(y) - 56) / 34
                let depth = Int(1 + d * 5)
                for k in 0..<depth {
                    for (x, side) in [(Int(r.cx - r.w) - 1 - k, 0), (Int(r.cx + r.w) + k, 1)] {
                        let stone = noise2(Double(x) * 0.6, Double(y) * 0.6, 105 + side)
                        l[x, y] = stone > 0.55 ? band(Self.rock, 2.6 + (stone - 0.55) * 6 - Double(k) * 0.3) : band(ramp(0x3a2c1e, 0x4c3a28, 0x5e4a34), 1.4)
                    }
                }
            }
            // boulders in the water near us
            for (cx, cy, rx, ry) in [(58.0, 82.0, 5.0, 3.0), (96.0, 86.0, 4.0, 2.4), (73.0, 72.0, 3.0, 1.6)] {
                shape(l, Int(cx - rx - 1), Int(cy - ry - 1), Int(cx + rx + 1), Int(cy + ry + 1), ellipse(cx, cy, rx, ry), outline: Self.rock[0]) { x, y in
                    band(Self.rock, Double(y) < cy - 0.5 ? 4 : (Double(x) < cx ? 2.8 : 1.8))
                }
            }
            // cottage on the left hill, trees dotted around
            rect(l, 26, 38, 33, 43) { x, _ in x == 26 ? C(0xe8dcc4) : C(0xcabca0) }
            fill(l, polygon([(24.5, 38.5), (29.5, 33.5), (35.5, 38.5)])) { x, y in Double(y) < 36 ? C(0xc04a36) : C(0x983828) }
            l[29, 40] = C(0x3a3028); l[29, 41] = C(0x3a3028); l[32, 40] = C(0x6a90b0)
            rect(l, 32, 33, 32, 35) { _, _ in C(0x5a4a40) }
            for (tx, ty, r) in [(14.0, 40.0, 4.0), (40.0, 41.0, 3.0), (128.0, 42.0, 4.5), (140.0, 44.0, 3.5), (118.0, 46.0, 6.0)] {
                rect(l, Int(tx), Int(ty), Int(tx), Int(ty + r)) { _, _ in C(0x3a2a1a) }
                fill(l, { x, y in hypot(x - tx, (y - ty) * 1.2) < r + (noise2(x, y, 106) - 0.5) }) { x, y in band(Self.hill, Double(x) < tx ? 3.6 : 1.6) }
            }
            // flowers in the meadow
            var rng = RNG(107)
            for _ in 0..<60 {
                let x = rng.int(0, SW - 1), y = rng.int(60, SH - 1)
                let r = river(Double(y))
                guard abs(Double(x) - r.cx) > r.w + 6 else { continue }
                l[x, y] = [C(0xf4e46a), C(0xf8f8f0), C(0xe878a0), C(0xa890e8)][rng.int(0, 3)]
            }
            return l
        }

        func animate(_ l: Layer, t: Double, event: (index: Int, p: Double)?) {
            // drifting clouds (only in the sky)
            for y in 2..<30 { for x in 0..<SW {
                guard let c = l[x, y], Self.sky.contains(c) else { continue }
                let d = fbm(Double(x) * 0.04 - t * 0.04, Double(y) * 0.12, 108, 4) - (Double(y) / 30) * 0.25
                if d > 0.5 { l[x, y] = band(Self.cloud, 1 + (d - 0.5) * 12 - Double(y) * 0.03) }
            } }
            // the river: dashes of light ride the current, glints sparkle
            var rng = RNG(109)
            for _ in 0..<34 {
                let lane = rng.next() * 1.6 - 0.8, ph = rng.next(), speed = 0.06 + rng.next() * 0.05
                let p = (ph + t * speed).truncatingRemainder(dividingBy: 1)
                let y = 45 + p * p * 45, r = river(y)
                let x = r.cx + lane * r.w * 0.85
                for k in 0..<(1 + Int(p * 4)) { l.blend(Int(x) + k, Int(y), Self.water[6], 0.65) }
            }
            for i in 0..<6 where Int(t * 3 + Double(i) * 1.7) % 4 == 0 {
                let y = 60.0 + Double(i * 5), r = river(y)
                l[Int(r.cx + sin(Double(i) * 2.1) * r.w * 0.6), Int(y)] = C(0xffffff)
            }
            // chimney smoke
            for k in 0..<7 {
                let p = (t * 0.25 + Double(k) / 7).truncatingRemainder(dividingBy: 1)
                l.blend(Int(32 + p * 6 + sin(p * 6 + t) * 1.2), Int(32 - p * 14), C(0xe8eef4), 0.55 * (1 - p))
            }
            // two birds circling far away
            for i in 0..<2 {
                let a = t * 0.6 + Double(i) * 3
                let x = 104 + cos(a) * 12, y = 16 + sin(a) * 4
                sprite(l, Int(t * 4 + Double(i)) % 2 == 0 ? ["k...k", ".k.k.", "..k.."] : [".....", "kkkkk", "..k.."], ["k": C(0x2a3440)], x: Int(x), y: Int(y))
            }
            // grass at the bottom edge, swaying
            var r2 = RNG(110)
            for _ in 0..<70 {
                let x = r2.next() * Double(SW), h = 3 + r2.next() * 6
                let rv = river(89)
                guard abs(x - rv.cx) > rv.w + 3 else { continue }
                let sway = sin(t * 1.8 + x * 0.15) * 1.2
                for k in 0..<Int(h) { let f = Double(k) / h; l[Int(x + sway * f * f), SH - 1 - k] = band(Self.grass, 2 + f * 3) }
            }
            // balloon
            if event?.index == 0, let p = event?.p {
                let x = Int(lerp(-14, 168, p)), y = Int(lerp(26, 14, p) + sin(p * 9) * 1.2)
                let pal: [Character: C] = ["r": C(0xd84838), "y": C(0xf0c840), "R": C(0xa83028), "Y": C(0xc8a030), "k": C(0x4a3020), "b": C(0x8a6438)]
                sprite(l, ["..rryy..", ".rryyrr.", "rryyrryy", "RRYYRRYY", ".RYYRRY.", "..YRRY..", "...kk...", "...k.k..", "...bb..."], pal, x: x, y: y)
            }
            // fish leaps from the river with a splash
            if event?.index == 1, let p = event?.p {
                let r = river(72)
                let x = r.cx - 6 + p * 12, y = 72 - sin(p * .pi) * 9
                if p < 0.85 { sprite(l, p < 0.5 ? ["..sss..", "s.sssSs", "sssssss", "s..s..."] : ["..sss..", "sSsss.s", "sssssss", "...s..s"], ["s": C(0xb8c4cc), "S": C(0x22323a)], x: Int(x) - 3, y: Int(y) - 2) }
                for (px, start) in [(r.cx - 6, 0.0), (r.cx + 6, 0.82)] where p > start {
                    let q = min(1, (p - start) * 3)
                    for a in stride(from: 0.0, to: 2 * .pi, by: 0.5) { l.blend(Int(px + cos(a) * q * 4), Int(72 + sin(a) * q * 1.4), C(0xffffff), 0.7 * (1 - q)) }
                }
            }
            // a V of birds crossing
            if event?.index == 2, let p = event?.p {
                let lx = lerp(170, -30, p), ly = 12.0
                for i in 0..<7 {
                    let side = i % 2 == 0 ? 1.0 : -1.0, rank = Double((i + 1) / 2)
                    let x = lx + rank * 5, y = ly + side * rank * 3
                    sprite(l, Int(t * 5 + Double(i)) % 2 == 0 ? ["k...k", ".k.k.", "..k.."] : [".....", "kkkkk", "..k.."], ["k": C(0x2a3440)], x: Int(x), y: Int(y))
                }
            }
        }
    }
}
