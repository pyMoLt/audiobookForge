import Foundation

extension PixelKit {

    /// Rainy park at dusk: pond, bench, a street lamp glowing in the rain.
    struct RainScene: AmbientScene {
        let name = "rain"
        let events: [(name: String, duration: Double)] = [("a duck family crosses the pond", 8), ("someone with a red umbrella", 7)]

        static let sky = ramp(0x4a5868, 0x56667a, 0x627286, 0x6e7e90, 0x7c8a9a, 0x8a96a4)
        static let fog = ramp(0x34444e, 0x3e4e58, 0x485862, 0x52626c, 0x5c6c76, 0x687882)
        static let grass = ramp(0x172219, 0x1f2d22, 0x28392b, 0x314634, 0x3b533d, 0x466147)
        static let water = ramp(0x243240, 0x2e3e4c, 0x3a4a58, 0x465866, 0x546674, 0x647482)
        static let bark = ramp(0x141010, 0x201a18, 0x2e2622, 0x3c322c, 0x4a3e36)
        static let leaves = ramp(0x101c14, 0x16261a, 0x1e3222, 0x263e2a, 0x304a32, 0x3a5a3c)
        static let lampLight = C(0xffd890)

        let pond = (cx: 94.0, cy: 71.0, rx: 40.0, ry: 8.0)

        func background() -> Layer {
            let l = Layer(SW, SH)
            vgrad(l, 0, 44, Self.sky, 1.0, 5.0)
            // two misty tree lines
            for (i, (base, amp, tone)) in [(30.0, 9.0, 4.2), (38.0, 8.0, 2.8)].enumerated() {
                fill(l, { x, y in y > base - fbm(x * 0.06, Double(i) * 3, 40 + i, 3) * amp * 1.8 && y < 48 }) { x, y in
                    band(Self.fog, tone + (noise2(Double(x) * 0.3, Double(y) * 0.3, 41 + i) - 0.5) * 0.8)
                }
            }
            // grass, darker towards us, with tufts
            rect(l, 0, 44, SW - 1, SH - 1) { x, y in
                let v = 4.4 - Double(y - 44) * 0.06 + (noise2(Double(x) * 0.4, Double(y) * 0.9, 42) - 0.5) * 1.0
                return band(Self.grass, (x * 7 + y * 3) % 11 == 0 ? v + 1 : v)
            }
            // path curving in from the bottom left
            fill(l, { x, y in
                guard y > 44 else { return false }
                let cx = 8 + (90 - y) * 1.05 + sin(y * 0.12) * 4, w = 2 + (y - 44) * 0.22
                return abs(x - cx) < w
            }) { x, y in band(ramp(0x2e3234, 0x3a3e40, 0x464a4c, 0x52585a), 1.6 + Double((x + y) % 5 == 0 ? 1 : 0)) }
            // pond reflecting the sky
            shape(l, 50, 60, 140, 82, ellipse(pond.cx, pond.cy, pond.rx, pond.ry), outline: C(0x121a16)) { x, y in
                let rel = (Double(y) - (pond.cy - pond.ry)) / (2 * pond.ry)
                var v = 4.4 - rel * 3.2
                if Int(Double(y) - pond.cy + 8) % 3 == 0 { v -= 0.4 }
                return band(Self.water, v)
            }
            // tree reflection in the water
            fill(l, { x, y in ellipse(pond.cx, pond.cy, pond.rx - 1, pond.ry - 1)(x, y) && x > 118 && x < 140 && y > 64 }) { x, y in band(Self.water, 1.2) }
            // lily pads and reeds
            for (px, py) in [(74, 72), (79, 75), (108, 74)] {
                shape(l, px - 3, py - 1, px + 3, py + 1, ellipse(Double(px), Double(py), 2.6, 1.1)) { x, _ in x < px ? C(0x3e6a3e) : C(0x2e5230) }
            }
            var rng = RNG(9)
            for _ in 0..<26 {
                let side = rng.chance(0.5)
                let x = side ? 54 + rng.int(0, 10) : 124 + rng.int(0, 12), h = rng.int(4, 9)
                let base = 72 + rng.int(-2, 3)
                for k in 0..<h { l[x, base - k] = k > h - 3 && h > 6 ? C(0x5a3a22) : band(Self.grass, 2.4 + Double(k) * 0.3) } // reeds, some with cattails
            }
            // a trimmed hedge along the far edge of the meadow
            fill(l, { x, y in y > 41 - (noise2(x * 0.3, 0, 55) - 0.5) * 1.5 && y < 46 && (x < 96 || x > 110) }) { x, y in
                band(Self.leaves, y < 43 ? 3.4 : 2.2 + noise2(Double(x) * 0.8, Double(y), 56))
            }
            // flowerbed with tulips in front of the bench
            shape(l, 36, 66, 70, 76, ellipse(53, 71, 15, 3.6), outline: C(0x1a120c)) { x, y in band(ramp(0x2a1c12, 0x3a2818, 0x4a3420), 1.4 + ((x + y) % 3 == 0 ? 0.8 : 0)) }
            var bed = RNG(57)
            for _ in 0..<16 {
                let x = bed.int(40, 66), y = bed.int(68, 73)
                l[x, y] = band(Self.grass, 4); l[x, y - 1] = band(Self.grass, 4.5)
                l[x, y - 2] = [C(0xd04050), C(0xf0c040), C(0xe878a8), C(0xf4f0e8)][bed.int(0, 3)]
            }
            // puddle on the path catching the lamp
            shape(l, 10, 76, 30, 82, ellipse(20, 79, 7, 1.8)) { x, y in band(Self.water, 4.6) }
            rect(l, 19, 78, 20, 80) { _, _ in C(0xd8c890) }
            // a bin beside the bench
            rect(l, 66, 54, 69, 62) { x, y in y == 54 ? C(0x3a4a3e) : (x == 66 ? C(0x2a3a2e) : C(0x1a241c)) }
            bench(l)
            tree(l)
            lampPost(l)
            // foreground bushes in the corners
            for (cx, cy, rx, ry) in [(6.0, 88.0, 22.0, 12.0), (154.0, 90.0, 20.0, 13.0)] {
                fill(l, { x, y in pow((x - cx) / rx, 2) + pow((y - cy) / ry, 2) <= 1 + (noise2(x * 0.5, y * 0.5, 43) - 0.5) * 0.6 }) { x, y in
                    band(Self.leaves, 1.4 + (Double(cy) - Double(y)) / ry * 1.2 + (noise2(Double(x) * 0.6, Double(y) * 0.6, 44) - 0.5))
                }
            }
            // the lamp's light pool
            glow(l, cx: 26, cy: 66, rx: 24, ry: 8, Self.lampLight, 0.18, steps: 3)
            glow(l, cx: 26, cy: 26, rx: 16, ry: 16, Self.lampLight, 0.22, steps: 3)
            return l
        }

        private func bench(_ l: Layer) {
            let wood = ramp(0x2a1c14, 0x3c2a1c, 0x503826, 0x644832)
            let iron = C(0x101414)
            for (y, v) in [(51, 3.0), (53, 2.6), (55, 2.4)] { rect(l, 40, y, 62, y) { _, _ in band(wood, v) } }        // back slats
            rect(l, 39, 58, 63, 59) { x, y in band(wood, y == 58 ? 3.4 : 1.6) }                                 // seat
            for x in [41, 61] { rect(l, x, 50, x, 63) { _, _ in iron } }                                       // legs and arms
            for x in [40, 62] { l[x, 57] = iron }
            rect(l, 39, 64, 63, 64) { x, _ in x % 3 == 0 ? C(0x0c120e) : C(0x1a2a1e) }                          // shadow
        }

        private func tree(_ l: Layer) {
            // trunk with flaring roots
            fill(l, { x, y in
                guard y > 24, y < 68 else { return false }
                let w = 3.2 + max(0, y - 58) * 0.6 + sin(y * 0.3) * 0.4
                return abs(x - 132 - sin(y * 0.08) * 2) < w
            }) { x, y in band(Self.bark, 2.2 + (Double(x) < 131 ? 1.2 : 0) + (noise2(Double(x), Double(y) * 0.4, 45) - 0.5)) }
            for (x0, y0, x1, y1) in [(132, 36, 116, 24), (133, 32, 150, 20), (132, 42, 146, 36)] {
                line(l, x0, y0, x1, y1) { _, _ in Self.bark[1] }; line(l, x0, y0 + 1, x1, y1 + 1) { _, _ in Self.bark[2] }
            }
            // canopy: overlapping leaf clumps, lit from the upper left
            let clumps: [(Double, Double, Double)] = [(118, 18, 13), (134, 10, 16), (150, 18, 13), (126, 28, 11), (144, 30, 11), (158, 8, 12), (110, 8, 9)]
            for (cx, cy, r) in clumps {
                fill(l, { x, y in hypot(x - cx, (y - cy) * 1.15) < r + (noise2(x * 0.45, y * 0.45, 46) - 0.5) * 4 }) { x, y in
                    let nx = (Double(x) - cx) / r, ny = (Double(y) - cy) / r
                    let v = 2.4 - nx * 0.8 - ny * 1.2 + (noise2(Double(x) * 0.7, Double(y) * 0.7, 47) - 0.5) * 1.2
                    return band(Self.leaves, v)
                }
            }
        }

        private func lampPost(_ l: Layer) {
            let iron = ramp(0x0a0c0e, 0x161a1e, 0x22282e, 0x30383e)
            rect(l, 25, 30, 26, 69) { x, _ in band(iron, x == 25 ? 2.4 : 1.2) }
            rect(l, 23, 68, 28, 70) { _, _ in band(iron, 1.4) }
            rect(l, 23, 21, 28, 21) { _, _ in band(iron, 2.2) }       // cap
            rect(l, 24, 20, 27, 20) { _, _ in band(iron, 2.6) }
            rect(l, 23, 22, 28, 28) { x, y in (x == 23 || x == 28) ? band(iron, 1.6) : (y == 25 ? C(0xffe8b0) : Self.lampLight) }
            rect(l, 23, 29, 28, 29) { _, _ in band(iron, 1.8) }
        }

        func animate(_ l: Layer, t: Double, event: (index: Int, p: Double)?) {
            // drifting fog bands
            for y in 26..<60 { for x in 0..<SW {
                let f = noise2(Double(x) * 0.05 + t * 0.15, Double(y) * 0.12, 48)
                if f > 0.62, let c = l[x, y] { l[x, y] = c.mix(C(0x9aa4ae), (f - 0.62) * 0.9) }
            } }
            // lamp flicker
            if noise2(t * 4, 3, 49) > 0.78 { glow(l, cx: 26, cy: 26, rx: 10, ry: 10, C(0x101418), 0.25, steps: 2) }
            // ripples: rings that grow and fade at random spots on the pond
            var rng = RNG(51)
            for _ in 0..<9 {
                let px = pond.cx + (rng.next() - 0.5) * pond.rx * 1.6, py = pond.cy + (rng.next() - 0.5) * pond.ry * 1.2
                let phase = rng.next(), life = 1.2 + rng.next()
                let p = ((t / life + phase).truncatingRemainder(dividingBy: 1))
                let r = 0.6 + p * 3.5
                for a in stride(from: 0.0, to: 2 * .pi, by: 0.4) {
                    let x = Int(px + cos(a) * r), y = Int(py + sin(a) * r * 0.4)
                    if ellipse(pond.cx, pond.cy, pond.rx - 1, pond.ry - 1)(Double(x) + 0.5, Double(y) + 0.5) { l.blend(x, y, C(0xa8b4c0), 0.6 * (1 - p)) }
                }
            }
            // the duck family
            if event?.index == 0, let p = event?.p {
                let pal: [Character: C] = ["w": C(0xe8e4d8), "g": C(0x2e6a4a), "b": C(0x6a5040), "o": C(0xe8a030), "k": C(0x101010), "y": C(0xe8d070), "Y": C(0xb89a40)]
                let mother = ["....gg..", "....gkgo", "b...wg..", "bbbbbbb.", ".bbbbbb."]
                let x0 = lerp(46, 140, p)
                let bob = Int(t * 3) % 2
                for (i, dx) in [0.0, -8, -14].enumerated() {
                    let x = Int(x0 + dx), y = Int(pond.cy) - 4 + (i == 0 ? 0 : 2) + (i == 1 ? bob : 1 - bob)
                    guard ellipse(pond.cx, pond.cy, pond.rx - 3, pond.ry)(Double(x) + 3, Double(y) + 4) else { continue }
                    if i == 0 { sprite(l, mother, pal, x: x, y: y) }
                    else { sprite(l, ["..y.", ".yyo", "YYY."], pal, x: x + 2, y: y + 1) }
                    // wake
                    for k in 1...3 { l.blend(x - k, y + (i == 0 ? 5 : 4), C(0xa8b4c0), 0.55 - Double(k) * 0.12) }
                }
            }
            // someone with a red umbrella along the far edge of the meadow
            if event?.index == 1, let p = event?.p {
                let x = Int(lerp(170, -10, p)), y = 41
                let step = Int(t * 6) % 2
                let pal: [Character: C] = ["r": C(0xd8443a), "R": C(0x9a2a24), "k": C(0x14181c), "s": C(0x3a3e4c), "h": C(0xd8b8a0)]
                sprite(l, ["...rrr...", ".rrrrrrr.", "rRrRrRrRr", "....k....", "...hk....", "..ssks...", "..sss....", "..sss....",
                           step == 0 ? "..k.k...." : "...kk...."], pal, x: x - 4, y: y - 9)
            }
            // rain: far and near
            rain(l, t: t, count: 90, speed: 70, lean: 0.12, length: 2, color: C(0xa8b8c8), alpha: 0.35, seed: 52)
            rain(l, t: t, count: 40, speed: 120, lean: 0.12, length: 4, color: C(0xc8d4e0), alpha: 0.5, seed: 53)
            // drops caught in the lamp light
            var r2 = RNG(54)
            for _ in 0..<10 {
                let x = 18 + r2.next() * 16, ph = r2.next()
                let y = ((ph + t * 1.6).truncatingRemainder(dividingBy: 1)) * 44 + 22
                l.blend(Int(x), Int(y), C(0xffe8b0), 0.8)
            }
        }
    }
}
