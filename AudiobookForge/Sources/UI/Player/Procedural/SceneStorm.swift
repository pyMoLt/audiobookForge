import Foundation

extension PixelKit {

    /// Stormy night on a farm: rolling clouds, a red barn, wind in the grass.
    struct StormScene: AmbientScene {
        let name = "storm"
        let events: [(name: String, duration: Double)] = [("lightning strikes", 2.2), ("light in the barn", 8), ("a gust of leaves", 3.5)]

        static let sky = ramp(0x0c101c, 0x131828, 0x1a2134, 0x222a40, 0x2c364e)
        static let cloud = ramp(0x1c2232, 0x262d3e, 0x313a4c, 0x3e485c, 0x4e5a6e, 0x626e82, 0x7e8a9c)
        static let hill = ramp(0x0e1214, 0x141a1c, 0x1b2326, 0x232d30, 0x2c383a, 0x364446, 0x42524e)
        static let barn = ramp(0x1e0a0a, 0x2e100e, 0x401614, 0x521e1a)
        static let roof = ramp(0x0e0e12, 0x16161c, 0x202028, 0x2a2a34)

        func background() -> Layer {
            let l = Layer(SW, SH)
            vgrad(l, 0, 60, Self.sky, 0.6, 4.0)
            glow(l, cx: 150, cy: 54, rx: 70, ry: 16, C(0x6a6a7a), 0.18, steps: 3) // a distant town behind the hills
            // far and near hills
            fill(l, { x, y in y > 52 - sin(x * 0.04 + 1) * 4 - fbm(x * 0.05, 0, 61, 3) * 5 }) { x, y in band(Self.hill, 3.4) }
            fill(l, { x, y in y > 58 - max(0, 60 - abs(x - 116)) * 0.12 - fbm(x * 0.08, 1, 62, 2) * 3 }) { x, y in
                band(Self.hill, 2.2 + (noise2(Double(x) * 0.3, Double(y) * 0.3, 63) - 0.5) * 0.8)
            }
            barnAndSilo(l)
            // fence along the field
            for (i, x) in stride(from: 34, to: 104, by: 9).enumerated() {
                let y = 66 + i / 3
                rect(l, x, y - 6, x + 1, y) { px, _ in band(Self.roof, px == x ? 2.6 : 1.4) }
                if x + 9 < 104 { line(l, x + 1, y - 5, x + 9, y - 5 + (i % 3 == 2 ? 1 : 0)) { _, _ in Self.roof[2] }
                                 line(l, x + 1, y - 2, x + 9, y - 2 + (i % 3 == 2 ? 1 : 0)) { _, _ in Self.roof[1] } }
            }
            // the field in front
            fill(l, { _, y in y > 70 }) { x, y in band(Self.hill, 1.6 - Double(y - 70) * 0.05 + (noise2(Double(x) * 0.4, Double(y), 64) - 0.5) * 0.6) }
            return l
        }

        private func barnAndSilo(_ l: Layer) {
            // silo
            rect(l, 125, 38, 131, 57) { x, y in band(Self.roof, x == 125 ? 3.2 : (x == 131 ? 1.0 : 2.0) + (y % 4 == 0 ? -0.6 : 0)) }
            shape(l, 124, 33, 132, 39, ellipse(128, 38.5, 4, 4)) { x, _ in band(Self.roof, x < 128 ? 3.4 : 1.8) }
            // barn walls with boards, white trim
            rect(l, 104, 44, 123, 58) { x, y in band(Self.barn, (x - 104) % 3 == 0 ? 1.0 : 2.4 + (x < 108 ? 0.8 : 0)) }
            // gable roof
            fill(l, polygon([(102, 45), (113.5, 34), (125, 45)])) { x, y in band(Self.roof, Double(y) < 38 ? 3.0 : 2.0) }
            line(l, 102, 45, 113, 34) { _, _ in Self.roof[3] }
            // hayloft and door with an X brace
            rect(l, 111, 40, 115, 43) { _, _ in C(0x0a0606) }
            rect(l, 110, 49, 117, 58) { x, y in
                let u = x - 110, v = y - 49
                if u == 0 || u == 7 || v == 0 || u == v || u == 9 - v { return C(0x8a7a6a) }
                return band(Self.barn, 1.4)
            }
        }

        /// Clouds drift; `flash` lights their bellies.
        private func clouds(_ l: Layer, t: Double, flash: Double) {
            let isSky = l.px.map { $0.map { Self.sky.contains($0) } ?? false }
            for (layer, (speed, top, bottom, seed)) in [(1.2, 2.0, 30.0, 70), (2.6, 12.0, 44.0, 71)].enumerated() {
                for y in Int(top)..<Int(bottom) { for x in 0..<SW {
                    guard isSky[y * SW + x] else { continue } // only over open sky
                    let fx = Double(x) * 0.035 + t * speed * 0.02
                    let d = fbm(fx, Double(y) * 0.07 + Double(layer) * 5, seed, 4)
                    let edge = (Double(y) - top) / (bottom - top)
                    let density = d - 0.38 - abs(edge - 0.55) * 0.5
                    guard density > 0 else { continue }
                    // lit from below (the town glow), brighter with lightning
                    var v = 1.2 + density * 6 + edge * 1.2 + Double(layer) * 0.6
                    v += flash * 3
                    l[x, y] = band(Self.cloud, v)
                } }
            }
        }

        func animate(_ l: Layer, t: Double, event: (index: Int, p: Double)?) {
            // distant sheet lightning every ~5 s, plus the big strike
            let cycle = t.truncatingRemainder(dividingBy: 5.3)
            var flash = cycle < 0.12 ? 0.6 : (cycle > 0.2 && cycle < 0.28 ? 0.35 : 0)
            let strike = event?.index == 0 ? event!.p : -1
            if strike >= 0 { flash = max(flash, strike < 0.08 ? 1.2 : (strike < 0.14 ? 0.2 : (strike < 0.2 ? 1.0 : max(0, 0.6 - strike)))) }
            clouds(l, t: t, flash: flash)
            if flash > 0.3 { wash(l, C(0xb8c8e8), min(0.5, flash * 0.18)) }
            if strike >= 0 && strike < 0.35 {
                // forked bolt down to the hills
                var rng = RNG(81)
                var x = 66.0, y = 18.0
                while y < 56 {
                    let nx = x + (rng.next() - 0.5) * 6, ny = y + 2 + rng.next() * 3
                    line(l, Int(x), Int(y), Int(nx), Int(ny)) { _, _ in C(0xf4f8ff) }
                    line(l, Int(x) + 1, Int(y), Int(nx) + 1, Int(ny)) { px, py in (l[px, py] ?? C(0)).mix(C(0xa0b8ff), 0.6) }
                    if rng.chance(0.2) { line(l, Int(nx), Int(ny), Int(nx + 6), Int(ny + 5)) { _, _ in C(0xc8d8ff) } }
                    x = nx; y = ny
                }
                glow(l, cx: x, cy: 56, rx: 12, ry: 5, C(0xe0e8ff), 0.6, steps: 2)
            }
            // weathervane on the barn: the rooster turns with the gusts
            let dir = Int((t * 0.7 + noise2(t * 0.3, 0, 82) * 2).rounded()) % 2
            l[113, 33] = Self.roof[3]; l[113, 32] = Self.roof[3]
            sprite(l, dir == 0 ? ["kkk.", ".kkk"] : [".kkk", "kkk."], ["k": C(0x2e2e38)], x: 112, y: 30)
            // barn light: the window glows, the door opens and light spills out
            if event?.index == 1, let p = event?.p {
                let on = envelope(p, fade: 0.08)
                let window = C(0xffc860)
                rect(l, 111, 40, 115, 43) { _, _ in C(0x0a0606).mix(window, on) }
                if p > 0.35 && p < 0.75 {
                    rect(l, 111, 50, 116, 58) { _, _ in C(0xffd27a) }
                    fill(l, polygon([(110, 59), (117, 59), (124, 66), (104, 66)])) { x, y in (l[x, y] ?? C(0)).mix(C(0xffc860), 0.35) }
                    if p > 0.45 && p < 0.65 { sprite(l, [".k.", "kkk", "kkk", "k.k"], ["k": C(0x1a1008)], x: 112, y: 54) } // someone in the door
                }
                glow(l, cx: 113, cy: 42, rx: 10, ry: 6, window, 0.2 * on, steps: 2)
            }
            // the bent tree, swaying with the wind
            let gust = 0.5 + 0.5 * sin(t * 0.9) + noise2(t * 1.3, 2, 83) * 0.6
            for y in 26..<72 {
                let h = Double(72 - y) / 46
                let x = 24 + h * h * 10 + sin(t * 2.6) * h * gust * 1.6
                let w = 1.6 + (1 - h) * 1.6
                for k in Int(x - w)...Int(x + w) { l[k, y] = band(Self.hill, Double(k) < x ? 2.0 : 0.8) }
            }
            for (i, (by, len)) in [(32, 14.0), (38, 12.0), (44, 10.0), (30, 8.0)].enumerated() {
                let h = Double(72 - by) / 46
                let bx = 24 + h * h * 10 + sin(t * 2.6) * h * gust * 1.6
                let bend = sin(t * 3.1 + Double(i)) * gust * 1.5
                let ex = bx + len, ey = Double(by) + (i == 3 ? -6 : 2) + bend
                line(l, Int(bx), by, Int(ex), Int(ey)) { _, _ in Self.hill[1] }
                for k in 0..<5 { l[Int(ex) - k, Int(ey) + (k % 2)] = band(Self.hill, 2.4) } // ragged leaves
            }
            // the gust of leaves
            if event?.index == 2, let p = event?.p {
                var rng = RNG(84)
                for _ in 0..<18 {
                    let delay = rng.next() * 0.4, yy = 30 + rng.next() * 40
                    let q = (p - delay) / 0.6
                    guard q > 0, q < 1 else { continue }
                    let x = lerp(-6, 166, q), y = yy + sin(q * 12 + yy) * 4
                    l[Int(x), Int(y)] = [C(0x8a5a2a), C(0x6a7a2a), C(0xa06a30)][Int(yy) % 3]
                    l[Int(x) + 1, Int(y)] = C(0x4a3a1a)
                }
            }
            // heavy slanted rain
            rain(l, t: t, count: 110, speed: 110, lean: 0.45, length: 3, color: C(0x8a98b0), alpha: 0.35, seed: 85)
            rain(l, t: t, count: 50, speed: 170, lean: 0.45, length: 5, color: C(0xb0bccc), alpha: 0.45, seed: 86)
            // tall grass in front, bending in waves of wind
            var rng = RNG(87)
            for _ in 0..<90 {
                let x = rng.next() * Double(SW), h = 6 + rng.next() * 9
                let wave = sin(t * 2.2 - x * 0.08) * (0.6 + gust * 0.4)
                for k in 0..<Int(h) {
                    let f = Double(k) / h
                    l[Int(x + wave * f * f * 4), SH - 1 - k] = band(Self.hill, 1.0 + f * 3.4) // tips catch the sky light
                }
            }
        }
    }
}
