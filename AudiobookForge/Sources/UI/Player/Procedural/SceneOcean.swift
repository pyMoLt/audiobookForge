import Foundation

extension PixelKit {

    /// Moonlit sea: a lighthouse on the headland, surf on the rocks.
    struct OceanScene: AmbientScene {
        let name = "ocean"
        let events: [(name: String, duration: Double)] = [("a ship passes on the horizon", 12), ("a whale surfaces", 6), ("a shooting star", 1.4)]

        static let sky = ramp(0x060914, 0x0a1020, 0x10182c, 0x172238, 0x1f2c46, 0x2a3a56)
        static let cloud = ramp(0x141c2e, 0x1c263a, 0x263248, 0x323f58, 0x44526a)
        static let sea = ramp(0x050910, 0x08101c, 0x0c1828, 0x122236, 0x1a2e46, 0x263c58)
        static let cliff = ramp(0x04060a, 0x090c12, 0x0f141c, 0x161d28, 0x1f2834)
        static let moon = C(0xeef0f2)
        let horizon = 42
        let lamp = (x: 133.0, y: 15.0)

        func background() -> Layer {
            let l = Layer(SW, SH)
            vgrad(l, 0, horizon - 1, Self.sky, 0.4, 4.6)
            // moon with a soft halo
            glow(l, cx: 50, cy: 14, rx: 22, ry: 22, C(0x8a9ab8), 0.22, steps: 3)
            shape(l, 42, 6, 58, 22, ellipse(50, 14, 6, 6)) { x, y in
                (hypot(Double(x) - 52, Double(y) - 12) < 1.6 || hypot(Double(x) - 48, Double(y) - 17) < 1.2) ? C(0xcfd4dc) : Self.moon
            }
            // sea, darker far away, with long swells
            rect(l, 0, horizon, SW - 1, SH - 1) { x, y in
                let d = Double(y - horizon) / Double(SH - horizon)
                let swell = (y + Int(noise2(Double(x) * 0.05, Double(y) * 0.3, 111) * 4)) % 4 == 0 ? 0.8 : 0
                return band(Self.sea, 3.6 - d * 2.4 + swell)
            }
            // moon path on the water
            rect(l, 0, horizon, SW - 1, SH - 1) { x, y in
                let d = Double(y - horizon) / Double(SH - horizon)
                let half = 3 + d * 14
                let inPath = abs(Double(x) - 50) < half && noise2(Double(x) * 0.5, Double(y) * 1.3, 112) > 0.45 + d * 0.15
                return inPath ? band(Self.sea, 5.0 - d * 1.4) : l[x, y]!
            }
            // far island
            fill(l, { x, y in y < Double(horizon) && y > Double(horizon) - 4 + pow((x - 26) / 12, 2) * 4 && abs(x - 26) < 12 }) { _, _ in Self.cliff[2] }
            // headland on the right with the lighthouse
            // a cape: steep face on the sea side, its foot meets the water just below the horizon
            fill(l, { x, y in
                let top = 34 - (x - 118) * 0.08 + max(0, 120 - x) * 1.1 + fbm(x * 0.2, 0, 113, 2) * 3
                let foot = 47 + (x - 110) * 0.12
                return x > 106 && y > top && y < foot
            }) { x, y in
                band(Self.cliff, 2.4 - Double(y - 34) * 0.03 + (Double(x) < 124 ? 0.8 : 0) + (noise2(Double(x) * 0.4, Double(y) * 0.4, 114) - 0.5))
            }
            rect(l, 129, 18, 137, 35) { x, y in
                let stripe = (y - 18) / 4 % 2 == 1
                let base = stripe ? ramp(0x4a1414, 0x6a1c1a, 0x8a2a24) : ramp(0x7a7c84, 0x9a9ca4, 0xc0c2c8)
                return band(base, x < 132 ? 2 : (x > 135 ? 0 : 1))
            }
            rect(l, 128, 17, 138, 17) { _, _ in Self.cliff[3] }        // gallery
            rect(l, 130, 12, 136, 16) { x, _ in x == 130 || x == 136 ? Self.cliff[3] : C(0xffe8a0) } // lantern
            fill(l, polygon([(129.5, 12.5), (133.5, 8.5), (137.5, 12.5)])) { _, _ in C(0x3a1414) }
            rect(l, 140, 30, 146, 35) { x, _ in x == 140 ? C(0x9a9ca4) : C(0x7a7c84) }    // keeper's cottage
            fill(l, polygon([(139, 30.5), (143, 27), (147, 30.5)])) { _, _ in C(0x4a1a18) }
            l[143, 32] = C(0xffd070)
            // rocks in front on the left
            fill(l, { x, y in y > 72 + (x - 0) * 0.25 - fbm(x * 0.1, 0, 115, 3) * 14 && x < 70 }) { x, y in
                band(Self.cliff, 2.0 + (noise2(Double(x) * 0.3, Double(y) * 0.3, 116) - 0.5) * 1.6 - Double(y - 72) * 0.04)
            }
            return l
        }

        func animate(_ l: Layer, t: Double, event: (index: Int, p: Double)?) {
            // stars, twinkling
            var rng = RNG(117)
            for _ in 0..<46 {
                let x = rng.int(0, SW - 1), y = rng.int(0, horizon - 6), ph = rng.next() * 6
                guard let c = l[x, y], Self.sky.contains(c), hypot(Double(x) - 50, Double(y) - 14) > 10 else { continue }
                let tw = sin(t * (1.5 + ph) + ph)
                l[x, y] = tw > 0.3 ? C(0xe8ecf8) : (tw > -0.5 ? C(0x8a96b0) : c)
            }
            // thin clouds drifting past the moon
            for y in 4..<30 { for x in 0..<SW {
                guard let c = l[x, y], x < 104 || y < 8 else { continue }
                let d = fbm(Double(x) * 0.03 - t * 0.05, Double(y) * 0.25, 118, 3) - 0.52 - abs(Double(y) - 16) * 0.012
                if d > 0 {
                    let lit = max(0, 1 - hypot(Double(x) - 50, Double(y) - 14) / 26)
                    l[x, y] = c.mix(band(Self.cloud, 1.4 + lit * 3.5), min(1, d * 6))
                }
            } }
            // waves: crests slide slowly, moon glitter sparkles
            for y in horizon..<SH { for x in 0..<SW {
                guard let c0 = l[x, y], Self.sea.contains(c0) else { continue } // water only
                let d = Double(y - horizon) / Double(SH - horizon)
                let crest = sin(Double(x) * (0.18 - d * 0.08) + t * (0.6 + d) + Double(y) * 1.7) > 0.93 - d * 0.04
                if crest, let c = l[x, y] { l[x, y] = c.mix(C(0x5a6e8c), 0.35 + d * 0.2) }
                if abs(Double(x) - 50) < 3 + d * 14, hash(x, y + Int(t * 6), 119) > 0.95 { l[x, y] = C(0xdfe6f2) }
            } }
            // surf breaking on the front rocks
            for x in 0..<70 {
                var top = SH
                for y in 60..<SH { if let c = l[x, y], Self.cliff.contains(c) { top = y; break } }
                guard top < SH else { continue }
                let surge = sin(t * 1.3 + Double(x) * 0.15)
                if surge > 0.2 { for k in 0..<Int(1 + surge * 2) { l.blend(x, top - k, C(0xd8e2ee), 0.55 - Double(k) * 0.15) } }
            }
            // the lighthouse beam sweeping round (8 s)
            let a = t * .pi / 4
            let facing = cos(a) // >0 towards the sea side (left), flash when facing us
            let dir = -sin(a) // horizontal reach
            if abs(dir) > 0.05 {
                let len = 160.0 * abs(dir)
                let ex = lamp.x - len * (dir > 0 ? 1 : -1)
                fill(l, polygon([(lamp.x, lamp.y - 1), (lamp.x, lamp.y + 1), (ex, lamp.y + 6), (ex, lamp.y - 4)])) { x, y in
                    (l[x, y] ?? C(0)).mix(C(0xfff0c0), 0.16 * abs(dir))
                }
            }
            if facing > 0.9 { glow(l, cx: lamp.x, cy: lamp.y, rx: 14, ry: 10, C(0xfff4d0), 0.5, steps: 3) }
            glow(l, cx: lamp.x, cy: lamp.y, rx: 4, ry: 3, C(0xfff8e0), 0.5, steps: 1)

            // a ship on the horizon, lights in its windows
            if event?.index == 0, let p = event?.p {
                let x = Int(lerp(104, -24, p)), y = horizon - 4
                sprite(l, ["....k.....", "...kkk....", "kkkkkkkkkk", ".kykkykyk."], ["k": C(0x05070c), "y": C(0xffd070)], x: x, y: y)
                if Int(t * 2) % 2 == 0 { l[x + 4, y - 1] = C(0xff4040) }
            }
            // a whale: back, spout, flukes, splash
            if event?.index == 1, let p = event?.p {
                let wx = 80, wy = 64
                let pal: [Character: C] = ["k": C(0x0a121c), "g": C(0x2a3c56)]
                if p < 0.45 {
                    let rise = sin(p / 0.45 * .pi)
                    sprite(l, [".....gggg.....", "...gkkkkkkkg..", ".gkkkkkkkkkkkg", "kkkkkkkkkkkkkk"], pal, x: wx, y: wy - Int(rise * 3))
                    if p > 0.1 && p < 0.35 {
                        for k in 0..<7 { l.blend(wx + 5 + (k % 3) - 1, wy - 4 - k, C(0xd8e4f0), 0.85 - Double(k) * 0.1) }
                        l.blend(wx + 3, wy - 10, C(0xd8e4f0), 0.5); l.blend(wx + 8, wy - 10, C(0xd8e4f0), 0.5)
                    }
                } else if p < 0.8 {
                    let q = (p - 0.45) / 0.35
                    let h = Int(sin(q * .pi) * 9)
                    let tail = ["kk........kk", "gkk......kkg", ".gkk....kkg.", "..gkkkkkkg..", "....kkkk....", ".....kk.....", ".....kk.....", ".....kk.....", ".....kk....."]
                    sprite(l, Array(tail.prefix(max(1, h))), pal, x: wx + 1, y: wy - h + 2)
                    for k in 0..<3 where h > 5 { l.blend(wx + 2 + k * 4, wy - h + 3 + k, C(0xc8d6e8), 0.6) } // water running off
                } else {
                    let q = (p - 0.8) / 0.2
                    for ang in stride(from: 0.0, to: 2 * .pi, by: 0.3) { l.blend(wx + 7 + Int(cos(ang) * q * 10), wy + Int(sin(ang) * q * 3), C(0xc8d6e8), 0.75 * (1 - q)) }
                }
            }
            // shooting star
            if event?.index == 2, let p = event?.p {
                let x = lerp(20, 96, p), y = lerp(4, 22, p)
                for k in 0..<8 { l.blend(Int(x - Double(k) * 1.9), Int(y - Double(k) * 0.45), C(0xf4f8ff), (1 - Double(k) / 8) * envelope(p, fade: 0.2)) }
            }
        }
    }
}
