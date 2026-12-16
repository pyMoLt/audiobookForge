import Foundation

extension PixelKit {

    /// Cozy room at night: stone fireplace, wingback chair, tea, bookshelf.
    struct FireScene: AmbientScene {
        let name = "fire"
        let events: [(name: String, duration: Double)] = [("log settles, sparks", 2.6), ("a mouse scurries by", 5.0)]

        static let paper = ramp(0x140a0a, 0x1e0f0e, 0x2a1512, 0x381c16, 0x48241b)
        static let wood = ramp(0x150b06, 0x22120a, 0x33200f, 0x472d16, 0x5e3d1f, 0x7a512a, 0x966838)
        static let stone = ramp(0x1e1a18, 0x2e2824, 0x423934, 0x584c44, 0x6e6054, 0x887766, 0xa08e7a)
        static let leather = ramp(0x1c0806, 0x30100c, 0x4a1a12, 0x66261a, 0x843424, 0x9e4630, 0xb85c40)
        static let rug = ramp(0x2a0c0e, 0x441418, 0x5e1e22, 0x7a2a2a, 0x963c34)
        static let fire = ramp(0x5a1006, 0x9a2208, 0xd44814, 0xf27c22, 0xfbb040, 0xfee08a, 0xfffbe6)
        static let warm = C(0xff9a48)

        func background() -> Layer {
            let l = Layer(SW, SH)
            // wallpaper with stripes and a small diamond motif
            rect(l, 0, 0, SW - 1, 50) { x, y in
                var v = 2.0
                if x % 8 == 0 { v = 1.0 } else if x % 8 == 4, (y + 2) % 8 < 1 { v = 3.4 }
                return band(Self.paper, v)
            }
            // wainscot
            rect(l, 0, 51, SW - 1, 59) { x, y in
                var v = 2.6
                if y == 51 { v = 4.8 } else if y == 52 { v = 1.2 } else if x % 20 == 0 { v = 1.0 } else if x % 20 == 1 { v = 3.6 }
                return band(Self.wood, v)
            }
            // floor planks (staggered seams)
            rect(l, 0, 60, SW - 1, SH - 1) { x, y in
                let row = (y - 60) / 4
                let seam = (x + row * 13) % 26 == 0 || (y - 60) % 4 == 0
                let grain = (noise2(Double(x) * 0.15, Double(row) * 3.1, 5) - 0.5) * 1.2
                return band(Self.wood, seam ? 1.2 : 3.0 + grain + Double(y - 60) * 0.04)
            }
            // rug
            shape(l, 34, 70, 128, 88, superellipse(81, 79, 46, 8.5, 3), outline: C(0x1a0608)) { x, y in
                let bx = abs(x - 81), by = abs(y - 79)
                if bx > 40 || by > 6 { return band(Self.rug, 4) }                  // border
                if bx > 37 || by > 4 { return (x + y) % 3 == 0 ? C(0xc89a4a) : band(Self.rug, 1.2) } // gold band
                return (abs(bx - by * 3) % 9 == 0) ? band(Self.rug, 3.4) : band(Self.rug, 2) // diamonds
            }
            fireplace(l)
            bookshelf(l)
            wallClock(l)
            snowWindow(l)
            Self.dog(l, t: 0) // asleep in the still too; `animate` only adds breath and tail
            chair(l)
            sideTable(l)
            // firelight: warm rings around the opening, dark corners
            // darker room (v5.2): the light stays near the fire
            wash(l, C(0x080302), 0.28)
            glow(l, cx: 80, cy: 52, rx: 84, ry: 56, Self.warm, 0.2, steps: 4)
            glow(l, cx: 80, cy: 60, rx: 40, ry: 22, C(0xffb860), 0.16, steps: 3)
            for y in 0..<SH { for x in 0..<SW {
                let d = hypot((Double(x) - 80) / 110, (Double(y) - 50) / 70)
                // stepped (not dithered) darkening towards the corners
                let level = (min(1, max(0, (d - 0.5) * 1.6)) * 3).rounded(.down) / 3
                if level > 0, let c = l[x, y] { l[x, y] = c.mix(C(0x050202), 0.42 * level) }
            } }
            return l
        }

        private func fireplace(_ l: Layer) {
            // stone surround, irregular blocks with dark mortar
            let opening: (Double, Double) -> Bool = { x, y in
                (y >= 40 && x >= 66 && x < 94 && y < 58) || (y < 40 && pow((x - 80) / 14, 2) + pow((y - 40) / 9, 2) <= 1)
            }
            rect(l, 54, 15, 105, 58) { x, y in
                let row = (y - 15) / 5
                let offset = row % 2 == 0 ? 0 : 4
                let col = (x - 54 + offset) / 8
                if (y - 15) % 5 == 0 || (x - 54 + offset) % 8 == 0 { return band(Self.stone, 0.6) }
                let tone = 2.6 + (hash(col, row, 9) - 0.5) * 1.6 + ((y - 15) % 5 == 1 ? 0.8 : 0)
                return band(Self.stone, tone)
            }
            // arch stones around the opening
            for y in 28..<58 { for x in 62..<98 {
                let inside = opening(Double(x) + 0.5, Double(y) + 0.5)
                let near = opening(Double(x) + 2.5, Double(y) + 0.5) || opening(Double(x) - 1.5, Double(y) + 0.5) || opening(Double(x) + 0.5, Double(y) + 2.5)
                if !inside && near { l[x, y] = band(Self.stone, 4.2) }
            } }
            // firebox: dark bricks, deepest at the top
            fill(l, opening) { x, y in
                if (y % 3 == 0) || ((x + (y / 3) * 2) % 6 == 0) { return C(0x120604) }
                return pick(ramp(0x1a0806, 0x2a0e0a, 0x3e160e), Double(y - 30) / 12, x, y)
            }
            // grate and logs
            rect(l, 67, 56, 93, 57) { x, _ in x % 3 == 0 ? C(0x2a2626) : C(0x141010) }
            shape(l, 68, 50, 92, 57, superellipse(80, 54, 11, 2.6, 2.2), outline: C(0x140a06)) { x, y in band(Self.wood, y < 54 ? 4.6 : 2.4) }
            shape(l, 70, 48, 90, 55, { x, y in abs((y - 51.5) - (x - 80) * 0.18) < 1.9 && abs(x - 80) < 9 }, outline: C(0x140a06)) { x, y in band(Self.wood, 3.6) }
            for (ex, ey) in [(69, 54), (91, 54)] { l[ex, ey] = C(0xa47040); l[ex, ey - 1] = C(0x7a5030) } // cut ends
            // hearth and mantel
            rect(l, 50, 58, 109, 62) { x, y in band(Self.stone, y == 58 ? 5.6 : (y == 62 ? 1.4 : 3.4 + (x % 12 == 0 ? -1.5 : 0))) }
            rect(l, 50, 12, 109, 15) { x, y in band(Self.wood, [6.0, 4.6, 3.0, 1.2][y - 12]) }
            // mantel things: candles, a frame, the clock, a vase
            for cx in [57, 102] {
                rect(l, cx, 7, cx + 1, 11) { x, _ in x == cx ? C(0xf2e8d0) : C(0xc8b896) }
                rect(l, cx - 1, 11, cx + 2, 11) { _, _ in C(0xa88a4a) }
            }
            rect(l, 64, 4, 71, 11) { x, y in (x == 64 || x == 71 || y == 4 || y == 11) ? C(0x9a7a3a) : (y > 8 ? C(0x3a5a3a) : C(0x6a8aa0)) }
            shape(l, 75, 2, 85, 12, ellipse(80, 7.5, 4.6, 4.6), outline: C(0x4a3014)) { x, y in C(0xf0e6cc) }
            l[80, 7] = C(0x2a1a10); l[80, 6] = C(0x2a1a10); l[80, 5] = C(0x2a1a10); l[81, 7] = C(0x2a1a10); l[82, 7] = C(0x2a1a10)
            rect(l, 77, 11, 83, 11) { _, _ in C(0x6a4820) }
            shape(l, 90, 4, 98, 12, superellipse(94, 8.5, 3, 3.5, 2.4), outline: C(0x1a2a3a)) { x, _ in x < 94 ? C(0x5a8ab0) : C(0x3a6488) }
        }

        private func bookshelf(_ l: Layer) {
            let x0 = 118, x1 = 151
            rect(l, x0, 6, x1, 58) { x, y in band(Self.wood, (x == x0 || x == x1) ? 1.0 : 1.6) }
            var rng = RNG(31)
            for (i, board) in [17, 29, 41, 53].enumerated() {
                var x = x0 + 2
                while x < x1 - 2 {
                    let w = rng.int(1, 2), h = rng.int(7, 10)
                    let fam = P.books[rng.int(0, P.books.count - 1)]
                    if rng.chance(0.08) { x += 2; continue }
                    rect(l, x, board - h, min(x1 - 2, x + w - 1), board - 1) { px, py in
                        py == board - h + 2 && i % 2 == 0 ? P.gold[2] : band(fam, px == x ? 3.2 : 2.0)
                    }
                    x += w
                }
                rect(l, x0, board, x1, board + 1) { x, y in band(Self.wood, y == board ? 5.2 : 2.4) }
            }
            rect(l, x0 - 1, 4, x1 + 1, 6) { x, y in band(Self.wood, y == 4 ? 5.6 : 3.0) }
            // posts
            rect(l, x0, 6, x0 + 1, 58) { x, _ in band(Self.wood, x == x0 ? 4.6 : 3.0) }
            rect(l, x1 - 1, 6, x1, 58) { x, _ in band(Self.wood, x == x1 ? 1.6 : 3.4) }
        }

        private func wallClock(_ l: Layer) {
            rect(l, 14, 4, 26, 33) { x, y in
                if x == 14 || x == 26 || y == 4 || y == 33 { return band(Self.wood, 1.0) }
                if x == 15 || y == 5 { return band(Self.wood, 5.4) }
                return band(Self.wood, 3.6)
            }
            shape(l, 15, 6, 26, 16, ellipse(20.5, 11, 4.5, 4.5), outline: C(0x7a5a28)) { _, _ in C(0xeadcb8) }
            l[20, 9] = C(0x2a1a10); l[20, 10] = C(0x2a1a10); l[20, 11] = C(0x2a1a10); l[21, 11] = C(0x2a1a10)
            rect(l, 16, 17, 24, 31) { _, _ in C(0x160c08) } // pendulum window (pendulum is animated)
        }

        /// A small window: a snowy night outside (the flakes fall in `animate`).
        static let window = (x0: 31, y0: 7, x1: 46, y1: 27)
        private func snowWindow(_ l: Layer) {
            let w = Self.window
            rect(l, w.x0, w.y0, w.x1, w.y1) { x, y in
                if y >= w.y1 - 3 { return (x + y) % 3 == 0 ? C(0xc8d4e6) : C(0xe4ecf6) }                      // snow on the ground
                let fir = Double(w.y1 - 3) - 8 + abs(Double((x - w.x0 + 1) % 5) - 2) * 2.6
                if Double(y) > fir { return Double(y) < fir + 1 ? C(0xdce6f2) : ((x + y) % 4 == 0 ? C(0x2c5040) : C(0x1e3a2e)) } // snowy firs
                return band(ramp(0x0a1020, 0x111a30, 0x1a2642), Double(y - w.y0) / 8)                           // night sky
            }
            rect(l, w.x0 - 1, w.y0 - 1, w.x1 + 1, w.y0 - 1) { _, _ in band(Self.wood, 4.6) }
            rect(l, w.x0 - 1, w.y0, w.x0 - 1, w.y1) { _, _ in band(Self.wood, 4.0) }
            rect(l, w.x1 + 1, w.y0, w.x1 + 1, w.y1) { _, _ in band(Self.wood, 2.2) }
            rect(l, (w.x0 + w.x1) / 2, w.y0, (w.x0 + w.x1) / 2, w.y1) { _, _ in band(Self.wood, 3.6) }
            rect(l, w.x0, (w.y0 + w.y1) / 2 - 1, w.x1, (w.y0 + w.y1) / 2 - 1) { _, _ in band(Self.wood, 3.6) }
            rect(l, w.x0 - 2, w.y1 + 1, w.x1 + 2, w.y1 + 2) { _, y in band(Self.wood, y == w.y1 + 1 ? 5.6 : 2.6) }  // sill
        }

        /// The dog asleep on the rug in front of the fire: breathes, wags its
        /// tail in short bursts, an ear twitches in a dream.
        static let dogRows = [
            "......kkkk..kkkkkkkkkk....",
            "....kkhhhhkkhhhhhhhhhhkk..",
            "...kkeehhhhbhhhhhhhhhhhbk.",
            "..kbeeeebbbbbbbbbbbbbbbbbk",
            ".kbbeeeebbbbbbbbbbbbbbbbbk",
            "kbcceeebbbbbbbbbbbbbbbbbsk",
            "nbbbeebbbbbsbbbbbbbbbbbssk",
            "kkbbbbbbbssbbbbbbbbbbsssk.",
            ".kpppppkpppkssssssssssskk.",
            "..kkkkkkkkkkkkkkkkkkkkkk..",
        ]
        static func dog(_ l: Layer, t: Double) {
            let x = 72, y = 70
            let pal: [Character: C] = [
                "k": C(0x2e1608), "b": C(0xb8742e), "h": C(0xd8984a), "s": C(0x8a5420),
                "e": C(0x7a4416), "c": C(0x3a1e0c), "n": C(0x120806), "p": C(0xe8b872),
            ]
            // breathing: the back rises by a pixel
            var rows = Self.dogRows
            if sin(t * 1.5) > 0.2 { rows[0] = "......kkkk..kkkkkkkkkk...." ; rows.insert(".............kkkkkkkk.....", at: 0) }
            else { rows.insert("", at: 0) }
            // an ear twitch now and then
            if sin(t * 0.31 + 1) > 0.93 { rows[3] = rows[3].replacingOccurrences(of: "kkee", with: "kkhe") }
            sprite(l, rows, pal, x: x, y: y - 1)
            // tail along the rug, wagging in bursts
            let wagging = sin(t * 0.45) > 0.5
            let lift = wagging ? (Int(t * 9) % 2 == 0 ? -2 : 0) : 0
            let tail = [(26, 7, 0), (27, 7, 0), (28, 7, 1), (29, 6, 1), (30, 6, 2), (31, 5, 2)]
            for (dx, dy, k) in tail {
                let yy = y + dy - (k * lift) / 2
                l[x + dx, yy] = k == 2 ? pal["h"]! : pal["b"]!
                l[x + dx, yy + 1] = pal["k"]!
                if k == 2 { l[x + dx, yy - 1] = pal["k"]! }
            }
        }

        private func chair(_ l: Layer) {
            let lit: (Int, Int, Double, Double) -> C = { x, y, cx, rx in
                band(Self.leather, 2.6 + (Double(x) - cx) / rx * 1.6) // light comes from the fire on the right
            }
            // back and wings
            shape(l, 6, 30, 40, 64, superellipse(22, 46, 13, 16, 2.6), outline: C(0x140604)) { x, y in
                if (y - 34) % 6 == 0, abs(x - 22) < 9 { return band(Self.leather, 1.6) } // tufting rows
                return lit(x, y, 22, 13)
            }
            // seat, skirt, arms
            shape(l, 6, 56, 46, 74, { x, y in x >= 9 && x < 43 && y >= 57 && y < 73 }, outline: C(0x140604)) { x, y in
                y < 62 ? band(Self.leather, 3.4 + (Double(x) - 26) / 17) : lit(x, y, 26, 17)
            }
            shape(l, 34, 48, 48, 74, { x, y in pow((x - 41) / 6, 2) + pow((y - 55) / 6, 2) <= 1 || (x >= 35 && x < 47 && y >= 55 && y < 73) },
                  outline: C(0x140604)) { x, y in y < 52 ? band(Self.leather, 5.4) : lit(x, y, 41, 6) }
            shape(l, 2, 48, 16, 74, { x, y in pow((x - 9) / 6, 2) + pow((y - 55) / 6, 2) <= 1 || (x >= 3 && x < 15 && y >= 55 && y < 73) },
                  outline: C(0x140604)) { x, y in y < 52 ? band(Self.leather, 3.6) : lit(x, y, 9, 6) }
            for lx in [5, 13, 37, 45] { rect(l, lx, 73, lx + 1, 77) { _, _ in C(0x1a0c06) } }
            // a folded blanket over the arm
            rect(l, 36, 56, 46, 62) { x, y in (x + y) % 4 == 0 ? C(0x2e4a3a) : C(0x4a6e52) }
        }

        private func sideTable(_ l: Layer) {
            rect(l, 48, 58, 56, 59) { x, y in band(Self.wood, y == 58 ? 5.6 : 2.6) }
            rect(l, 51, 60, 53, 74) { x, _ in band(Self.wood, x == 51 ? 4 : 2.2) }
            rect(l, 49, 75, 55, 76) { _, _ in band(Self.wood, 2.0) }
            // teacup
            rect(l, 50, 55, 53, 57) { x, _ in x == 50 ? C(0xfaf4e8) : C(0xd8d0c0) }
            l[54, 56] = C(0xd8d0c0); rect(l, 49, 58, 54, 58) { _, _ in C(0xe8e0d0) }
            l[51, 55] = C(0x8a4a20); l[52, 55] = C(0x8a4a20)
        }

        func animate(_ l: Layer, t: Double, event: (index: Int, p: Double)?) {
            let burst = event?.index == 0 ? event!.p : -1
            let boost = burst >= 0 ? max(0, 1 - burst * 1.6) : 0
            // flicker of the whole room's light
            let flick = (noise2(t * 3, 1, 3) - 0.5) * 0.12 + boost * 0.18
            if flick > 0 { glow(l, cx: 80, cy: 54, rx: 80, ry: 46, Self.warm, flick, steps: 3) }
            else { wash(l, C(0x050202), -flick * 0.6) }

            // flames: tongues of varying height over the logs
            for x in 67..<93 {
                let centre = 1 - abs(Double(x) - 80) / 13
                let tongue = noise2(Double(x) * 0.45, t * 5, 7) * 0.7 + noise2(Double(x) * 0.15, t * 2, 8) * 0.5
                let h = (5 + centre * 13 * tongue + boost * 6) * (0.85 + 0.15 * sin(t * 9 + Double(x)))
                let base = 54
                for k in 0..<Int(h) {
                    let y = base - k
                    guard y > 32 else { break }
                    let rel = Double(k) / h
                    // hot core low in the middle, red tips
                    let v = 6.2 - rel * 5.2 - (1 - centre) * 1.2 + noise2(Double(x), Double(y) * 0.5 + t * 8, 9) * 0.8
                    l[x, y] = band(Self.fire, v)
                }
            }
            // embers drifting up into the chimney
            var rng = RNG(77)
            for _ in 0..<9 {
                let x0 = 72 + rng.next() * 16, speed = 6 + rng.next() * 6, phase = rng.next()
                let p = (phase + t * speed / 24).truncatingRemainder(dividingBy: 1)
                let y = 52 - p * 22, x = x0 + sin(t * 3 + phase * 9) * 2
                if y > 33 { l[Int(x), Int(y)] = p < 0.6 ? Self.fire[5] : Self.fire[3] }
            }
            // spark burst when a log settles
            if burst >= 0 {
                var r = RNG(5)
                for _ in 0..<26 {
                    let vx = (r.next() - 0.5) * 30, vy = -(12 + r.next() * 22)
                    let tt = burst * 2.2
                    let x = 80 + vx * tt, y = 53 + vy * tt + 18 * tt * tt
                    guard y < 60, y > 31 || (x < 66 || x > 94) else { continue }
                    if burst < 0.8 { l[Int(x), Int(y)] = burst < 0.4 ? Self.fire[6] : Self.fire[4] }
                }
            }
            // candle flames
            for cx in [57, 102] {
                let tall = noise2(t * 6, Double(cx), 4) > 0.5
                l[cx, 6] = C(0xffd070); l[cx + (tall ? 0 : 1), 5] = C(0xfff2c0)
                if tall { l[cx, 4] = C(0xffb050) }
                glow(l, cx: Double(cx) + 0.5, cy: 6, rx: 6, ry: 5, C(0xffd080), 0.25, steps: 2)
            }
            // pendulum (2 s period)
            let a = sin(t * .pi) * 0.32
            for k in 0..<11 {
                let x = 20.5 + sin(a) * Double(k), y = 17 + cos(a) * Double(k)
                l[Int(x), Int(y)] = k < 9 ? C(0xb08a3a) : C(0xe8c060)
            }
            l[Int(20.5 + sin(a) * 10) + 1, Int(17 + cos(a) * 10)] = C(0xe8c060)
            // steam from the tea
            for k in 0..<6 {
                let p = ((t * 0.5 + Double(k) / 6).truncatingRemainder(dividingBy: 1))
                let y = 54 - p * 12, x = 51.5 + sin(p * 7 + t) * 1.5
                l.blend(Int(x), Int(y), C(0xe8e0d8), 0.5 * (1 - p))
            }
            // snow falling in the little window
            let w = Self.window
            for k in 0..<10 {
                let ph = hash(k, 3, 99), p = (ph + t * (0.08 + ph * 0.05)).truncatingRemainder(dividingBy: 1)
                let x = w.x0 + Int(ph * Double(w.x1 - w.x0) + sin(t + Double(k)) * 1.2), y = w.y0 + Int(p * Double(w.y1 - w.y0 - 3))
                if x != (w.x0 + w.x1) / 2, y != (w.y0 + w.y1) / 2 - 1 { l[x, y] = C(0xf4f8ff) }
            }
            Self.dog(l, t: t)
            // the mouse: in from the right along the skirting, a pause to sniff, off under the chair
            if event?.index == 1, let p = event?.p {
                let x: Double
                if p < 0.4 { x = lerp(162, 96, p / 0.4) } else if p < 0.6 { x = 96 } else { x = lerp(96, 20, (p - 0.6) / 0.4) }
                let sniff = p >= 0.4 && p < 0.6
                let step = Int(t * 12) % 2 == 0
                let legs = sniff ? ".g...g.." : (step ? "g...g..." : "..g...g.")
                let rows = ["....pp..", ".gggggg.", sniff ? "gggggge." : "ggggggen", legs]
                // tail
                for k in 1...5 { l[Int(x) + 8 + k, 68 + (k > 3 ? 1 : 0)] = C(0xc89090) }
                sprite(l, rows, ["g": C(0x8a8494), "p": C(0xe8a0a8), "e": C(0x1a1010), "n": C(0xe87a8a)], x: Int(x), y: 65, flip: true)
            }
        }
    }
}
