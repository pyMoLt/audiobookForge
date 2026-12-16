import Foundation


extension PixelKit {
    /// Sleeping-car compartment at sunset, drawn at 320×180 (v5.3): the land
    /// slides past the window, the carriage knocks over the points.
    struct TrainScene: AmbientScene {
        let name = "train"
        let nativeScale = 2
        let events: [(name: String, duration: Double)] = [("through a tunnel", 6), ("a train passes the other way", 3), ("over a steel bridge", 4)]

        static let wood = ramp(0x1c0b06, 0x2c120a, 0x401c10, 0x562818, 0x6e3620, 0x88462a, 0xa25a36)
        static let brass = ramp(0x4a3412, 0x7a5a22, 0xa88032, 0xd0a84a, 0xf0d488, 0xfff0c0)
        static let velvet = ramp(0x0b1c1a, 0x112a26, 0x183a34, 0x214c44, 0x2c6056)
        static let curtain = ramp(0x2a080e, 0x420e18, 0x5e1622, 0x7a222e, 0x96303a)
        static let sky = ramp(0x2c1e4c, 0x44285e, 0x643466, 0x8e4666, 0xbc5e5c, 0xe48850, 0xf6b45a, 0xfcd88a)
        static let mountain = ramp(0x2a2446, 0x342c54, 0x40365e, 0x4c426a)
        static let hill = ramp(0x1a2032, 0x202a3c, 0x283446, 0x30404e)
        static let near = ramp(0x0a1012, 0x10181a, 0x162022)
        let win = (x0: 76, y0: 30, x1: 244, y1: 118)

        func inWindow(_ x: Double, _ y: Double) -> Bool {
            let r = 9.0
            let cx = min(max(x, Double(win.x0) + r), Double(win.x1) - r), cy = min(max(y, Double(win.y0) + r), Double(win.y1) - r)
            return x >= Double(win.x0) && x <= Double(win.x1) && y >= Double(win.y0) && y <= Double(win.y1) && hypot(x - cx, y - cy) <= r
        }

        func background() -> Layer {
            let l = Layer(W, H)
            // mahogany panelling with inlaid frames
            rect(l, 0, 0, W - 1, H - 1) { x, y in
                var v = 2.8 + (noise2(Double(x) * 0.06, Double(y) * 0.7, 401) - 0.5) * 0.8
                let px = x % 54, py = (y + 6) % 64
                if px == 4 || px == 50 || py == 4 || py == 60 { v = 4.8 }          // light inlay
                if px == 5 || px == 51 || py == 5 || py == 61 { v = 1.4 }
                return band(Self.wood, v)
            }
            // curved ceiling and the brass luggage rack with suitcases and a net
            rect(l, 0, 0, W - 1, 6) { _, y in band(Self.wood, 1 + Double(y) * 0.3) }
            rect(l, 0, 14, W - 1, 15) { _, y in band(Self.brass, y == 14 ? 4.4 : 2.4) }
            for x in stride(from: 0, to: W, by: 4) { l[x, 16] = Self.brass[1]; l[x + 2, 17] = Self.brass[1] }
            for (x0, w, h, col) in [(18, 30, 10, C(0x7a3a1e)), (52, 22, 8, C(0x3a4a5e)), (250, 34, 11, C(0x6a3418)), (288, 16, 9, C(0xb89a6a))] {
                rect(l, x0, 14 - h, x0 + w, 13) { x, y in
                    if x == x0 || x == x0 + w || y == 14 - h { return col.mix(C(0x000000), 0.5) }
                    if (x - x0) % 9 == 4 { return C(0x2a1a10) }                       // straps
                    return y == 15 - h ? col.mix(C(0xffffff), 0.2) : col
                }
            }
            window(l)
            sconces(l)
            curtains(l)
            seats(l)
            // patterned carpet strip
            rect(l, 0, 166, W - 1, H - 1) { x, y in ((x / 4 + y / 3) % 3 == 0) ? C(0x5a1c1e) : (y == 166 ? C(0x2a0c0c) : C(0x7a2a26)) }
            frontProps(l)
            // warm interior light
            glow(l, cx: 56, cy: 66, rx: 60, ry: 50, C(0xffd090), 0.16, steps: 3)
            glow(l, cx: 264, cy: 66, rx: 60, ry: 50, C(0xffd090), 0.16, steps: 3)
            glow(l, cx: 160, cy: 118, rx: 60, ry: 22, C(0xffc878), 0.14, steps: 3)
            return l
        }

        private func window(_ l: Layer) {
            for y in (win.y0 - 5)...(win.y1 + 6) { for x in (win.x0 - 5)...(win.x1 + 5) {
                let fx = Double(x) + 0.5, fy = Double(y) + 0.5
                guard !inWindow(fx, fy) else { continue }
                let d = (1...5).first { inWindow(fx + Double($0), fy) || inWindow(fx - Double($0), fy) || inWindow(fx, fy + Double($0)) || inWindow(fx, fy - Double($0)) }
                guard let d else { continue }
                l[x, y] = d == 1 ? band(Self.brass, y < win.y0 + 20 ? 4.2 : 2.6) : band(Self.wood, 5.4 - Double(d) * 0.6)
            } }
            rect(l, win.x0 - 8, win.y1 + 6, win.x1 + 8, win.y1 + 8) { _, y in band(Self.wood, [6, 4.6, 2.6][y - win.y1 - 6]) } // sill
        }

        private func sconces(_ l: Layer) {
            for cx in [56, 264] {
                rect(l, cx - 1, 66, cx + 1, 76) { x, _ in band(Self.brass, x == cx - 1 ? 4 : 2) }
                rect(l, cx - 4, 76, cx + 4, 77) { _, _ in Self.brass[3] }
                shape(l, cx - 7, 52, cx + 7, 66, { x, y in y > 53 && y < 66 && abs(x - Double(cx) - 0.5) < 3 + (y - 53) * 0.32 }, outline: Self.brass[2]) { x, y in
                    y < 58 ? C(0xfff4d8) : C(0xffe0a8)
                }
            }
        }

        private func curtains(_ l: Layer) {
            for (x0, flip) in [(62, false), (244, true)] {
                fill(l, { x, y in
                    let waist = 1 - exp(-pow((y - 84) / 12, 2)) * 0.5
                    let w = 16 * waist
                    return y > 22 && y < 150 && (flip ? x >= Double(x0) && x < Double(x0) + w : x < Double(x0) + 16 && x >= Double(x0) + 16 - w)
                }) { x, y in band(Self.curtain, 2 + ((x / 3) % 2 == 0 ? 1.2 : 0) + (flip ? -0.2 : 0.3) - Double(y - 22) * 0.004) }
                let tx = x0 + (flip ? 2 : 10)
                rect(l, tx, 82, tx + 4, 85) { _, _ in Self.brass[3] }
            }
            rect(l, 56, 20, 266, 22) { _, y in band(Self.brass, y == 20 ? 4.6 : 2.2) } // rail
        }

        private func seats(_ l: Layer) {
            // high-backed seats in profile, facing each other, button tufted
            for (x0, x1, facingRight) in [(-6, 66, true), (254, 326, false)] {
                let backX0 = facingRight ? x0 : x1 - 22, backX1 = facingRight ? x0 + 22 : x1
                shape(l, backX0, 60, backX1, 170, superellipse(Double(backX0 + backX1) / 2, 112, 11, 54, 4), outline: C(0x050c0a)) { x, y in
                    let tuft = (x + (y / 9) * 4) % 8 == 0 && y % 9 == 0
                    return tuft ? Self.velvet[0] : band(Self.velvet, 2.6 + (y % 9 < 2 ? 0.6 : 0))
                }
                rect(l, backX0 + 4, 64, backX1 - 4, 78) { x, y in (x + y) % 2 == 0 ? C(0xf0ead8) : C(0xdcd2bc) } // headrest cover
                shape(l, x0, 124, x1, 170, { x, y in x > Double(x0) && x < Double(x1) && y > 126 && y < 168 }, outline: C(0x050c0a)) { x, y in
                    band(Self.velvet, y < 134 ? 3.6 : 2.2)
                }
            }
        }

        /// The table is in front of the window, so it is painted after the view.
        private func frontProps(_ l: Layer) {
            rect(l, 92, 124, 228, 128) { _, y in band(Self.wood, [6.4, 5.4, 4.0, 2.8, 1.6][y - 124]) }
            rect(l, 100, 129, 220, 131) { _, _ in band(Self.wood, 1.6) }
            rect(l, 156, 132, 163, 166) { x, _ in band(Self.wood, x < 159 ? 4 : 2) }
            // table lamp with a pleated shade
            rect(l, 106, 112, 108, 123) { x, _ in band(Self.brass, x == 106 ? 4 : 2) }
            rect(l, 102, 123, 112, 123) { _, _ in Self.brass[3] }
            fill(l, polygon([(98, 112.5), (116.5, 112.5), (112, 102), (102.5, 102)])) { x, _ in x % 2 == 0 ? C(0xf0c890) : C(0xdcae70) }
            // tea, saucer and spoon; a folded map
            rect(l, 186, 117, 193, 123) { x, _ in x == 186 ? C(0xfaf6ee) : C(0xdcd4c4) }
            l[194, 119] = C(0xdcd4c4); l[194, 120] = C(0xdcd4c4)
            rect(l, 183, 123, 197, 123) { _, _ in C(0xeee8da) }
            line(l, 196, 122, 200, 119) { _, _ in C(0xc8c8cc) }
            fill(l, polygon([(128, 123.5), (152, 121.5), (154, 123.5), (130, 124.5)])) { x, _ in (x / 4) % 2 == 0 ? C(0xe8dcb4) : C(0xd0c49a) }
        }

        func animate(_ l: Layer, t: Double, event: (index: Int, p: Double)?) {
            let tunnel = event?.index == 0 ? event!.p : -1
            let dark = tunnel >= 0 ? min(1, min(tunnel / 0.08, (1 - tunnel) / 0.08)) : 0
            let passing = event?.index == 1 ? event!.p : -1
            let bridge = event?.index == 2 ? event!.p : -1
            // the land outside: sky with the sun, mountains, lake and village, trees, poles
            for y in win.y0...win.y1 { for x in win.x0...win.x1 where inWindow(Double(x) + 0.5, Double(y) + 0.5) {
                let fx = Double(x), fy = Double(y)
                var c = band(Self.sky, 7.2 - (fy - Double(win.y0)) / 56 * 5)
                if hypot(fx - 196, fy - 58) < 8 { c = C(0xfff0b8) } else if hypot(fx - 196, fy - 58) < 12 { c = c.mix(C(0xfff0b8), 0.35) }                                    // the sun
                if fy < 60, fbm(fx * 0.03 + t * 0.006, fy * 0.18, 402, 3) > 0.58 { c = band(Self.sky, 3.4 + (fy - 30) * 0.06) }
                let mx = fx + t * 3
                let ridge = 84 - fbm(mx * 0.025, 0, 403, 3) * 22
                if fy > ridge { c = fy < ridge + 3 ? C(0xe8e0f0) : band(Self.mountain, 1.6 + (noise2(mx * 0.1, fy * 0.1, 404) > 0.6 ? 0.8 : 0)) }
                let hx = fx + t * 12
                let hillTop = 96 - fbm(hx * 0.04, 1, 405, 3) * 8
                if fy > hillTop {
                    c = band(Self.hill, 1.4 + noise2(hx * 0.2, fy * 0.2, 406) * 0.8)
                    if hash(Int(hx / 3), Int(fy), 407) > 0.97 && fy < hillTop + 6 { c = C(0xffd070) }         // village lights
                }
                if fy > 102 && fy < 108 { c = band(Self.sky, 5.6 - (fy - 102) * 0.4).mix(Self.hill[1], 0.35) } // the lake
                let nx = fx + t * 60
                let treeTop = 117 - abs((nx.truncatingRemainder(dividingBy: 10)) - 5) * 1.4 - hash(Int(floor(nx / 10)), 0, 408) * 7
                if fy > treeTop { c = band(Self.near, 1.4) }
                l[x, y] = c
            } }
            // poles with sagging wires (fastest)
            let gap = 90.0, poleX = Double(win.x1) - (t * 110).truncatingRemainder(dividingBy: gap)
            for k in 0..<3 {
                let px = poleX - Double(k) * gap + gap
                if px > Double(win.x0) && px < Double(win.x1) {
                    for y in (win.y0 + 6)...win.y1 where inWindow(px, Double(y)) { l[Int(px), y] = C(0x08080c); l[Int(px) + 1, y] = C(0x14141c) }
                    for x in (Int(px) - 4)...(Int(px) + 5) where inWindow(Double(x), Double(win.y0 + 10)) { l[x, win.y0 + 10] = C(0x08080c) }
                }
            }
            for x in win.x0...win.x1 {
                let local = (Double(x) - poleX).truncatingRemainder(dividingBy: gap)
                let u = (local < 0 ? local + gap : local) / gap
                let y = Double(win.y0) + 11 + sin(u * .pi) * 5
                if inWindow(Double(x), y) { l[x, Int(y)] = C(0x14141c) }
            }
            // a steel bridge: girders flash past, the river far below
            if bridge >= 0, envelope(bridge, fade: 0.08) > 0.3 {
                for y in win.y0...win.y1 { for x in win.x0...win.x1 where inWindow(Double(x) + 0.5, Double(y) + 0.5) {
                    if y > 96 { l[x, y] = band(Self.sky, 4.6 - Double(y - 96) * 0.1).mix(C(0x2a4a6a), 0.5) }             // river
                    let u = (Double(x) + t * 200).truncatingRemainder(dividingBy: 36)
                    if u < 3 || abs(u - (Double(y - win.y0) * 0.4).truncatingRemainder(dividingBy: 36)) < 1.5 || y == win.y0 + 14 || y == win.y1 - 6 {
                        l[x, y] = C(0x1c1e24)
                    }
                } }
            }
            // the oncoming train
            if passing >= 0, envelope(passing, fade: 0.1) > 0.2 {
                for y in 50...win.y1 { for x in win.x0...win.x1 where inWindow(Double(x) + 0.5, Double(y) + 0.5) {
                    let u = Int(Double(x) - t * 260) % 26
                    let lit = y > 62 && y < 78 && (u < 0 ? u + 26 : u) < 14
                    l[x, y] = lit ? C(0xf8d890) : (y < 56 || y > 104 ? C(0x1a1e28) : C(0x3a4a5e))
                } }
            }
            // tunnel: dark walls, lamps rushing past, the compartment mirrored
            if dark > 0 {
                for y in win.y0...win.y1 { for x in win.x0...win.x1 where inWindow(Double(x) + 0.5, Double(y) + 0.5) {
                    var c = l[x, y]!.mix(C(0x07060a), dark)
                    if dark > 0.9 {
                        let u = (Double(x) + t * 160).truncatingRemainder(dividingBy: 50)
                        if y == win.y0 + 16, u < 4 { c = C(0xffa040) }
                        if hypot(Double(x) - 107, Double(y) - 108) < 14 { c = c.mix(C(0x6a4020), 0.35) } // the lamp's reflection
                    }
                    l[x, y] = c
                } }
                glow(l, cx: 107, cy: 106, rx: 30, ry: 18, C(0xffc878), dark * 0.18, steps: 2)
            }
            frontProps(l)
            // lamps: a soft flicker; tea trembles; tassels swing
            if noise2(t * 3, 0, 409) > 0.78 { glow(l, cx: 107, cy: 108, rx: 12, ry: 8, C(0xffe0a0), 0.2, steps: 1) }
            let clack = t.truncatingRemainder(dividingBy: 2.4)
            let bump = (clack < 0.1) || (clack > 0.22 && clack < 0.38)                  // the double knock over the points
            l[189, 117] = bump ? C(0xb87038) : C(0x8a4a20); l[190, 117] = bump ? C(0x8a4a20) : C(0xb87038)
            let swing = sin(t * 2.1) * 1.4
            for (x, y) in [(73, 86), (247, 86)] { l[x + Int(swing), y + 1] = Self.brass[3]; l[x + Int(swing), y + 2] = Self.brass[2] }
            // over the points the whole compartment jumps a pixel; the view outside does not
            if bump {
                let snapshot = l.px
                for y in 0..<(H - 1) { for x in 0..<W where !inWindow(Double(x) + 0.5, Double(y) + 0.5) {
                    l[x, y] = snapshot[(y + 1) * W + x]
                } }
            }
        }
    }
}
