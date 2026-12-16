import Foundation

extension PixelKit {

    /// Deep forest by day: misty depth, shafts of light, a winding stream.
    struct ForestScene: AmbientScene {
        let name = "forest"
        let events: [(name: String, duration: Double)] = [("a deer comes to drink", 11), ("a squirrel dashes up a tree", 3.5)]

        static let mist = ramp(0x2c3e2c, 0x3c5238, 0x506846, 0x668058, 0x7e966a, 0x9aae80, 0xb6c69a)
        static let far = ramp(0x34483a, 0x405644, 0x4c644e)
        static let mid = ramp(0x18221a, 0x223024, 0x2e3e2e, 0x3a4c38)
        static let near = ramp(0x0a0d09, 0x11150e, 0x191e14, 0x22281b, 0x2c3322, 0x384028)
        static let moss = ramp(0x172510, 0x203316, 0x2c451c, 0x3a5a24, 0x4c702c, 0x608838)
        static let water = ramp(0x142a2c, 0x1c3838, 0x264846, 0x325a54, 0x447064, 0x5e8a78, 0x88ae96)
        static let rock = ramp(0x161a18, 0x222622, 0x2e322c, 0x3c4038, 0x4c5046)

        /// Stream centre and half-width for a row (0 where it starts).
        func stream(_ y: Double) -> (cx: Double, w: Double) {
            let d = max(0, y - 47) / 43
            return (80 + sin(d * 4.2) * 16 * d + d * 6, 0.8 + d * d * 13 + d * 3)
        }

        func background() -> Layer {
            let l = Layer(SW, SH)
            // misty depth, brightest at the vanishing point
            for y in 0..<SH { for x in 0..<SW {
                let d = hypot((Double(x) - 82) / 70, (Double(y) - 40) / 46)
                l[x, y] = pick(Self.mist, 6.2 - d * 6, x, y)
            } }
            // forest floor
            fill(l, { x, y in y > 47 + sin(x * 0.07) * 1.5 }) { x, y in
                let d = (Double(y) - 47) / 43
                return band(Self.moss, 3.6 - d * 2.4 + (noise2(Double(x) * 0.25, Double(y) * 0.5, 91) - 0.5) * 1.4)
            }
            // far, pale trunks — many, for depth
            var rng = RNG(92)
            for _ in 0..<26 {
                let x = rng.int(24, 136), w = rng.int(1, 2), tone = rng.next()
                rect(l, x, 0, x + w - 1, 49) { px, py in band(Self.far, (px == x ? 2 : 1) - tone * 0.8) }
            }
            // undergrowth along the far floor
            fill(l, { x, y in y > 44 - fbm(x * 0.2, 2, 99, 2) * 6 && y < 52 }) { x, y in band(Self.moss, 1.8 + noise2(Double(x) * 0.6, Double(y) * 0.6, 100) * 1.6) }
            // mid trunks
            for x in [8, 22, 34, 44, 58, 98, 108, 120, 130, 140] {
                let w = 3 + x % 3
                fill(l, { px, py in py < 60 && abs(px - Double(x) - (py - 30) * 0.03) < Double(w) / 2 + max(0, py - 53) * 0.45 }) { px, py in
                    band(Self.mid, Double(px) < Double(x) ? 2.6 : 1.4)
                }
            }
            // canopy: dense leaves, a few soft openings of light
            fill(l, { x, y in y < 10 + fbm(x * 0.06, 0, 93, 3) * 12 + pow(fbm(x * 0.25, 1, 103, 2), 3) * 22 }) { x, y in // ragged, hanging edge
                let open = fbm(Double(x) * 0.09, Double(y) * 0.14, 94, 2)
                if open > 0.66 && y > 1 { return band(Self.mist, 4.2 + (open - 0.66) * 6) }
                let leaf = noise2(Double(x) * 0.7, Double(y) * 0.9, 95)
                return band(Self.near, 1.4 + leaf * 2.4 + (open > 0.6 ? 1 : 0))
            }
            // the stream
            fill(l, { x, y in let s = stream(y); return y > 46 && abs(x - s.cx) < s.w }) { x, y in
                let s = stream(Double(y))
                let edge = abs(Double(x) - s.cx) / s.w
                let d = (Double(y) - 47) / 43
                return band(Self.water, 5.4 - d * 2.6 - edge * 1.4)
            }
            // wet bank lines
            for y in 47..<SH {
                let s = stream(Double(y))
                l[Int(s.cx - s.w) - 1, y] = band(Self.near, 2); l[Int(s.cx + s.w), y] = band(Self.near, 2.4)
            }
            // stones in and beside the water
            for (cx, cy, rx, ry) in [(70.0, 76.0, 4.0, 2.4), (92.0, 70.0, 3.0, 2.0), (60.0, 86.0, 6.0, 3.2), (104.0, 84.0, 5.0, 3.0), (84.0, 60.0, 2.0, 1.2)] {
                shape(l, Int(cx - rx - 1), Int(cy - ry - 1), Int(cx + rx + 1), Int(cy + ry + 1), ellipse(cx, cy, rx, ry), outline: Self.rock[0]) { x, y in
                    Double(y) < cy - ry * 0.3 ? band(Self.moss, 3.6) : band(Self.rock, Double(x) < cx ? 3.6 : 2.4)
                }
            }
            // big near trunks with roots and moss
            for (x0, x1, lit) in [(0.0, 18.0, true), (142.0, 160.0, false)] {
                fill(l, { x, y in
                    let root = max(0, y - 66) * 0.9
                    return x > x0 - root * (lit ? 0 : 1) && x < x1 + root * (lit ? 1 : 0)
                }) { x, y in
                    let u = (Double(x) - x0) / (x1 - x0)
                    // vertical bark ridges, moss creeping up from the roots on the shady side
                    let ridge = noise2(Double(x) * 0.9, Double(y) * 0.06, 96) > 0.62 ? -1.0 : 0
                    let shady = lit ? u < 0.35 : u > 0.65
                    let mossy = shady && Double(y) > 50 + noise2(Double(x) * 0.4, 0, 97) * 30
                    if mossy { return band(Self.moss, 2.2 + noise2(Double(x) * 0.5, Double(y) * 0.5, 98)) }
                    return band(Self.near, 1.8 + (lit ? u * 2 : (1 - u) * 1.2) + ridge)
                }
            }
            // ferns along both banks
            for (bx, by, flip) in [(30.0, 86.0, false), (40.0, 80.0, false), (124.0, 84.0, true), (134.0, 88.0, true), (22.0, 74.0, false)] {
                fern(l, x: bx, y: by, size: 10, flip: flip)
            }
            // still shafts of light
            for (x0, w) in [(48.0, 6.0), (70.0, 4.0), (100.0, 7.0)] {
                fill(l, { x, y in let off = x - x0 - y * 0.45; return off > 0 && off < w && y < 80 }) { x, y in
                    let c = l[x, y] ?? C(0); return Self.near.contains(c) ? c : c.mix(C(0xf0f4c8), 0.12) } // not on the canopy
            }
            return l
        }

        private func fern(_ l: Layer, x: Double, y: Double, size: Double, flip: Bool) {
            for (i, angle) in [-2.4, -1.9, -1.4, -1.0, -0.6].enumerated() {
                let a = flip ? -.pi - angle : angle
                for k in 0..<Int(size) {
                    let t = Double(k) / size
                    let px = x + cos(a) * Double(k), py = y + sin(a) * Double(k) + t * t * 4
                    l[Int(px), Int(py)] = band(Self.moss, 4.4 - t * 1.4 - Double(i % 2) * 0.6)
                    if k % 2 == 0 { l[Int(px), Int(py) + 1] = band(Self.moss, 3.0) }
                }
            }
        }

        func animate(_ l: Layer, t: Double, event: (index: Int, p: Double)?) {
            // shimmer of the light shafts
            let shimmer = 0.06 + 0.05 * sin(t * 0.8)
            fill(l, { x, y in let off = x - 70 - y * 0.45; return off > -1 && off < 5 && y < 80 }) { x, y in
                let c = l[x, y] ?? C(0); return Self.near.contains(c) ? c : c.mix(C(0xfafcd8), shimmer) }
            // water flowing towards us: bright dashes riding the current
            var rng = RNG(97)
            for _ in 0..<26 {
                let lane = rng.next() * 1.6 - 0.8, phase = rng.next(), speed = 0.12 + rng.next() * 0.08
                let p = (phase + t * speed).truncatingRemainder(dividingBy: 1)
                let y = 48 + p * p * 42, s = stream(y)
                let x = s.cx + lane * s.w * 0.85
                let len = 1 + Int(p * 3)
                for k in 0..<len { l.blend(Int(x) + k, Int(y), Self.water[6], 0.7) }
            }
            // foam where the water meets stones
            for (fx, fy) in [(66, 77), (74, 77), (89, 71), (95, 71), (98, 85)] where Int(t * 5 + Double(fx)) % 3 != 0 {
                l[fx, fy] = C(0xd8e8dc); l[fx + 1, fy] = C(0xb8d0c4)
            }
            // pollen drifting in the light
            var r2 = RNG(98)
            for _ in 0..<14 {
                let x0 = 40 + r2.next() * 80, y0 = r2.next() * 70, ph = r2.next() * 6
                let x = x0 + sin(t * 0.5 + ph) * 4, y = y0 + cos(t * 0.4 + ph) * 3
                l.blend(Int(x), Int(y), C(0xfafae0), 0.55 + 0.3 * sin(t * 2 + ph))
            }
            // falling leaves, swaying
            var r3 = RNG(99)
            for _ in 0..<4 {
                let x0 = 20 + r3.next() * 120, ph = r3.next(), speed = 0.06 + r3.next() * 0.04
                let p = (ph + t * speed).truncatingRemainder(dividingBy: 1)
                let x = x0 + sin(p * 14) * 5, y = 10 + p * 76
                l[Int(x), Int(y)] = C(0xb8962e); if Int(p * 28) % 2 == 0 { l[Int(x) + 1, Int(y)] = C(0x8a6a20) }
            }
            // a butterfly over the ferns
            let bx = 36 + sin(t * 0.7) * 12 + sin(t * 2.3) * 3, by = 70 + sin(t * 1.1) * 5
            let wings = Int(t * 8) % 2 == 0
            sprite(l, wings ? ["y.y", ".k.", "y.y"] : [".y.", "yky", "..."], ["y": C(0xf0d040), "k": C(0x2a2010)], x: Int(bx), y: Int(by))

            // the deer: walks out of the trees on the right, drinks, walks back
            if event?.index == 0, let p = event?.p {
                let pal: [Character: C] = ["b": C(0x8a5a32), "d": C(0x5e3c20), "l": C(0xc8a070), "w": C(0xe8dcc0), "k": C(0x1a120a)]
                let walkA = ["...b.b...b.b.", "...b.b...b.b.", "...k.k...k.k."]
                let walkB = ["...b..b..b..b", "...b..b..b..b", "...k..k..k..k"]
                let stand = [".d.d.........", ".bbb.........", "kbkb.........", ".bbbb........", "..bbbbbbbbbb.", "..lbbbbbbbbbw", "...lllllbbbb."]
                let drink = [".............", ".............", "...bbbbbbbbb.", "..bbbbbbbbbbw", ".bblllllbbbb.", "dbb.b....b.b.", "kbb.b....b.b."]
                let x: Double, drinking: Bool, walking: Bool
                if p < 0.3 { x = lerp(166, 89, p / 0.3); drinking = false; walking = true }
                else if p < 0.72 { x = 89; drinking = p > 0.36 && p < 0.66 && Int(p * 40) % 6 != 0; walking = false }
                else { x = lerp(89, 166, (p - 0.72) / 0.28); drinking = false; walking = true }
                let legs = walking ? (Int(t * 6) % 2 == 0 ? walkA : walkB) : walkA
                let body = drinking ? drink : stand
                sprite(l, body + legs, pal, x: Int(x), y: 50, flip: p >= 0.72)
            }
            // the squirrel: across the floor and up the big left trunk
            if event?.index == 1, let p = event?.p {
                let pal: [Character: C] = ["r": C(0xb0622a), "R": C(0x7a4018), "k": C(0x140a06)]
                if p < 0.45 {
                    let x = lerp(70, 18, p / 0.45)
                    sprite(l, Int(t * 10) % 2 == 0 ? ["RR......", "RRR..rr.", ".RRrrrrk", "..rrrrr.", "..r...r."] : ["RR......", "RRR..rr.", ".RRrrrrk", "..rrrrr.", "...r.r.."], pal, x: Int(x), y: 80, flip: true)
                } else {
                    let y = lerp(80, 20, (p - 0.45) / 0.55)
                    sprite(l, [".k.", "rrr", "rrr", "rrr", "RRR", ".RR", "..R"], pal, x: 16, y: Int(y))
                }
            }
        }
    }
}
