import Foundation

extension PixelKit {

    /// Neon city at night in drizzle: three depths of towers, a highway, signs.
    struct CityScene: AmbientScene {
        let name = "cyberpunk"
        let events: [(name: String, duration: Double)] = [("an airship with a giant screen", 14), ("a flying car swoops past", 2.4), ("a power flicker in one block", 3.5)]

        static let sky = ramp(0x0a0714, 0x110a1e, 0x180e28, 0x221234, 0x2e1842, 0x3c1e52, 0x4e2462)
        static let far = ramp(0x281a44, 0x30204e, 0x3a2658)
        static let mid = ramp(0x0c0918, 0x120d20, 0x18122a, 0x201834)
        static let near = ramp(0x050309, 0x090611, 0x0e0a18, 0x150f22)
        static let neon: [C] = [C(0xff4aa8), C(0x3ae8ff), C(0xa070ff), C(0xffd040)]

        struct Tower { var x: Int, w: Int, top: Int, depth: Int, sign: Int?, seed: Int }

        /// Same towers every time (the seed fixes the skyline).
        var towers: [Tower] {
            var rng = RNG(121)
            var list: [Tower] = []
            for depth in 0..<2 {
                var x = -4
                while x < SW {
                    let w = depth == 0 ? rng.int(6, 12) : rng.int(8, 15)
                    let top = depth == 0 ? rng.int(10, 34) : rng.int(22, 46)
                    let sign = depth == 1 && rng.chance(0.45) ? rng.int(0, 3) : nil
                    list.append(Tower(x: x, w: w, top: top, depth: depth, sign: sign, seed: rng.int(0, 9999)))
                    x += w + (depth == 0 ? rng.int(0, 2) : rng.int(4, 12))
                }
            }
            return list
        }

        func windowLit(_ tw: Tower, _ x: Int, _ y: Int, _ t: Double) -> C? {
            guard (x - tw.x) % 2 == 1, (y - tw.top) % 3 == 2 else { return nil }
            let h = hash(x, y, tw.seed + Int(t / 6 + hash(x, y, 7) * 3))  // a few switch every few seconds
            guard h > (tw.depth == 0 ? 0.7 : 0.55) else { return nil }
            return [C(0xffcf70), C(0x8ad8ff), C(0xff8ad0)][Int(hash(x, y, tw.seed) * 3) % 3].mix(Self.sky[0], tw.depth == 0 ? 0.5 : 0.15)
        }

        func background() -> Layer {
            let l = Layer(SW, SH)
            vgrad(l, 0, SH - 1, Self.sky, 0.4, 6.4)
            for tw in towers {
                let r = tw.depth == 0 ? Self.far : Self.mid
                let rim = tw.depth == 1 ? Self.neon[tw.seed % 2].mix(Self.mid[1], 0.55) : nil
                rect(l, tw.x, tw.top, tw.x + tw.w - 1, SH - 1) { x, y in
                    if x == tw.x + tw.w - 1, let rim { return rim }              // neon catching the edge
                    return band(r, x == tw.x ? 2.2 : 1.4)
                }
                if tw.depth == 1, tw.seed % 4 == 1 {                          // horizontal sign band
                    let c = Self.neon[(tw.seed / 4) % 4]
                    rect(l, tw.x + 1, tw.top + 3, tw.x + tw.w - 3, tw.top + 5) { x, y in (y == tw.top + 4 && x % 2 == 0) ? C(0x08050e) : c }
                }
                if tw.depth == 0, tw.w > 8 { rect(l, tw.x + tw.w / 2, tw.top - 5, tw.x + tw.w / 2, tw.top - 1) { _, _ in r[1] } } // antenna
                if tw.depth == 1, tw.seed % 3 == 0 { rect(l, tw.x + 1, tw.top - 2, tw.x + tw.w - 2, tw.top - 1) { _, _ in r[2] } } // roof box
            }
            street(l)
            highway(l)
            nearBuildings(l)
            return l
        }

        private func highway(_ l: Layer) {
            rect(l, 0, 58, SW - 1, 61) { _, y in band(Self.mid, [3.0, 2.0, 1.0, 0.4][y - 58]) }
            for x in stride(from: 8, to: SW, by: 26) { rect(l, x, 62, x + 2, SH - 1) { px, _ in band(Self.mid, px == x ? 2 : 0.8) } }
            rect(l, 0, 57, SW - 1, 57) { x, _ in x % 4 == 0 ? Self.mid[3] : Self.mid[1] } // railing
        }

        /// Shops along the street under the highway.
        private func street(_ l: Layer) {
            var rng = RNG(126)
            var x = 34
            while x < 126 {
                let w = rng.int(8, 14)
                let sign = Self.neon[rng.int(0, 3)]
                rect(l, x, 63, x + w - 1, 76) { px, py in band(Self.mid, px == x ? 2.4 : 1.2) }
                rect(l, x + 1, 70, x + w - 2, 76) { px, py in py == 70 ? C(0x08050e) : C(0xffcf70).mix(sign, 0.25).mix(Self.mid[0], py > 74 ? 0.4 : 0) } // shop window
                rect(l, x + 2, 66, x + w - 3, 67) { px, _ in px % 2 == 0 ? sign : sign.mix(C(0x000000), 0.3) }                // shop sign
                x += w + 1
            }
            rect(l, 0, 77, SW - 1, 81) { _, y in band(Self.mid, 1.6 - Double(y - 77) * 0.3) } // wet street
        }

        private func nearBuildings(_ l: Layer) {
            // left: a block with balconies, pipes and AC units
            rect(l, 0, 22, 32, SH - 1) { x, y in band(Self.near, x > 29 ? 0.4 : 1.4 + ((y - 22) % 9 == 0 ? 1.2 : 0)) }
            for y in stride(from: 30, to: 84, by: 9) {
                rect(l, 2, y, 30, y) { x, _ in x % 3 == 0 ? Self.near[3] : Self.near[2] }
                rect(l, 6 + (y % 7), y - 4, 10 + (y % 7), y - 1) { x, yy in band(Self.near, yy == y - 4 ? 3 : 2) } // AC unit
            }
            rect(l, 31, 22, 32, SH - 1) { x, _ in Self.near[x == 31 ? 2 : 0] }
            // right: tall block with a billboard frame
            rect(l, 128, 10, SW - 1, SH - 1) { x, y in band(Self.near, x == 128 ? 2.6 : 1.4 + ((x - 128) % 8 == 0 ? 0.6 : 0)) }
            rect(l, 132, 18, 155, 36) { x, y in (x == 132 || x == 155 || y == 18 || y == 36) ? Self.near[3] : C(0x06040a) }
            // rooftop in front with a water tank and a vent
            rect(l, 0, 82, SW - 1, SH - 1) { x, y in band(Self.near, y == 82 ? 3.4 : 1.0) }
            for x in stride(from: 0, to: SW, by: 4) { rect(l, x, 77, x, 81) { _, _ in Self.near[2] } }
            rect(l, 0, 77, SW - 1, 77) { _, _ in Self.near[3] }
            rect(l, 100, 64, 116, 81) { x, y in band(Self.near, x < 104 ? 3 : 1.6 + ((y - 64) % 4 == 0 ? 0.8 : 0)) }
            fill(l, polygon([(99, 64.5), (108, 59), (117, 64.5)])) { x, _ in band(Self.near, x < 108 ? 3.2 : 2) }
            for lx in [102, 113] { rect(l, lx, 82, lx, 84) { _, _ in Self.near[3] } }
            rect(l, 58, 74, 66, 81) { x, y in band(Self.near, y == 74 ? 3.4 : 2) } // vent
        }

        /// Vertical sign: a column of abstract glyphs.
        private func sign(_ l: Layer, x: Int, y: Int, color: C, on: Bool) {
            let c = on ? color : color.mix(C(0x000000), 0.7)
            rect(l, x - 1, y - 1, x + 3, y + 16) { _, _ in C(0x08050e) }
            for g in 0..<4 {
                for k in 0..<3 where hash(x + k, y + g, 123) > 0.35 { l[x + k, y + g * 4 + (k == 1 ? 1 : 0)] = c; l[x + k, y + g * 4 + 2] = c }
            }
            if on { glow(l, cx: Double(x) + 1.5, cy: Double(y) + 8, rx: 7, ry: 11, color, 0.12, steps: 2) }
        }

        func animate(_ l: Layer, t: Double, event: (index: Int, p: Double)?) {
            // searchlights sweeping the clouds
            for (i, base) in [(0, 70.0), (1, 112.0)] {
                let a = sin(t * 0.35 + Double(i) * 2) * 0.6
                fill(l, { x, y in
                    guard y < 50 else { return false }
                    let along = (50 - y), off = x - base - along * tan(a)
                    return abs(off) < 1 + along * 0.06
                }) { x, y in let c = l[x, y] ?? C(0); return Self.sky.contains(c) ? c.mix(C(0xc8b8ff), 0.1) : c }
            }
            // windows of the towers; a power flicker darkens one block
            let outage = event?.index == 2 ? event!.p : -1
            for tw in towers {
                let dark = outage >= 0 && tw.depth == 1 && tw.x > 40 && tw.x < 110 && (outage < 0.25 || (outage < 0.8 && hash(tw.seed, Int(outage * 20), 3) > 0.5))
                let own = tw.depth == 0 ? Self.far : Self.mid
                for y in tw.top..<57 { for x in tw.x..<(tw.x + tw.w - 1) where !dark {
                    guard let c0 = l[x, y], own.contains(c0) else { continue } // hidden behind something nearer
                    if let c = windowLit(tw, x, y, t) { l[x, y] = c }
                } }
                if let s = tw.sign, !dark, let c0 = l[tw.x + tw.w / 2, tw.top + 6], Self.mid.contains(c0) {
                    let buzz = hash(tw.seed, Int(t * 8), 4) > 0.06
                    sign(l, x: tw.x + tw.w / 2 - 1, y: tw.top + 6, color: Self.neon[s], on: buzz)
                }
                if tw.depth == 0, tw.w > 8, Int(t + Double(tw.seed % 7) * 0.3) % 2 == 0 { l[tw.x + tw.w / 2, tw.top - 5] = C(0xff3030) }
            }
            // traffic on the highway: headlights left, taillights right
            var rng = RNG(124)
            for i in 0..<10 {
                let speed = 18 + rng.next() * 14, ph = rng.next() * 200
                let toLeft = i % 2 == 0
                let x = toLeft ? 180 - (t * speed + ph).truncatingRemainder(dividingBy: 200) : (t * speed + ph).truncatingRemainder(dividingBy: 200) - 20
                let y = toLeft ? 59 : 60
                for k in 0..<4 { l.blend(Int(x) + (toLeft ? k : -k), y, toLeft ? C(0xfff4d8) : C(0xff3a3a), 0.9 - Double(k) * 0.2) }
            }
            // billboard: a slowly cycling animation
            let phase = t * 0.5
            for y in 19..<36 { for x in 133..<155 {
                let v = sin(Double(x) * 0.4 + phase * 3) + sin(Double(y) * 0.5 - phase * 2)
                l[x, y] = v > 0.8 ? C(0xff4aa8) : (v > -0.2 ? C(0x7a2a9a) : C(0x2a0e4a))
            } }
            sprite(l, [".KK.KK.", "KKKKKKK", "KKKKKKK", ".KKKKK.", "..KKK..", "...K..."], ["K": C(0xffe8f4)], x: 141, y: 24) // a heart on the screen
            glow(l, cx: 144, cy: 27, rx: 22, ry: 18, C(0xff4aa8), 0.08, steps: 2)
            // steam from the vent
            for k in 0..<6 {
                let p = (t * 0.4 + Double(k) / 6).truncatingRemainder(dividingBy: 1)
                l.blend(Int(62 + sin(p * 5 + t) * 2), Int(73 - p * 14), C(0x8a7aa8), 0.5 * (1 - p))
            }
            // airship with a screen
            if event?.index == 0, let p = event?.p {
                let x = Int(lerp(-34, 170, p)), y = 8
                fill(l, { px, py in pow((px - Double(x) - 15) / 15, 2) + pow((py - Double(y) - 4) / 4.5, 2) <= 1 }) { px, py in band(Self.far, py < y + 3 ? 2.4 : 1.2) }
                rect(l, x + 7, y + 2, x + 22, y + 6) { px, py in Int(Double(px) * 0.5 + t * 6) % 6 < 3 ? C(0x3ae8ff) : C(0xff4aa8) }
                rect(l, x + 12, y + 9, x + 17, y + 10) { _, _ in Self.mid[2] }
                if Int(t * 2) % 2 == 0 { l[x, y + 4] = C(0xff3030); l[x + 30, y + 4] = C(0x30ff60) }
            }
            // flying car swooping past, close
            if event?.index == 1, let p = event?.p {
                let x = lerp(170, -30, p), y = 44 + sin(p * .pi) * -10
                for k in 0..<18 { l.blend(Int(x) + 6 + k, Int(y) + 2, C(0x3ae8ff), 0.5 * (1 - Double(k) / 18)) }
                sprite(l, ["..kkkk..", ".kcckkkk", "kkkkkkkk", ".y....r."], ["k": C(0x1a1426), "c": C(0x8ad8ff), "y": C(0xfff0c0), "r": C(0xff3a3a)], x: Int(x), y: Int(y))
            }
            // neon reflections shimmering on the wet street behind the railing
            for x in 34..<126 where hash(x, Int(t * 4), 127) > 0.5 {
                if let c = l[x, 72] { l.blend(x, 78 + Int(hash(x, Int(t * 3), 128) * 3), c, 0.35) }
            }
            // drizzle with a purple cast
            rain(l, t: t, count: 70, speed: 90, lean: 0.18, length: 3, color: C(0xb8a8e8), alpha: 0.3, seed: 125)
        }
    }
}
