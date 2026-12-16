import Foundation

/// The librarian cat's room (library banner), drawn from code.
extension PixelKit {

    // MARK: - Palette (warm library, afternoon light)

    enum P {
        static let wall = ramp(0x150c08, 0x1e120b, 0x28180e, 0x342013, 0x412917, 0x51331c)
        static let shelf = ramp(0x1f110a, 0x2e190e, 0x432515, 0x5b331d, 0x744428, 0x8d5733, 0xa86d42, 0xc28a58)
        static let desk = ramp(0x2e1a0e, 0x452915, 0x5e391d, 0x784a27, 0x915c32, 0xa86f3f, 0xbd844e, 0xd29c62, 0xe5b77e)
        static let books: [Ramp] = [
            ramp(0x2e0e0c, 0x561a16, 0x7e2a24, 0xa43f34, 0xc25a48), // red
            ramp(0x0e2114, 0x183a22, 0x255532, 0x387246, 0x51905c), // green
            ramp(0x0d1628, 0x182b48, 0x243f66, 0x355a85, 0x4f78a4), // blue
            ramp(0x30200a, 0x584012, 0x80601c, 0xa6812e, 0xc8a24a), // ochre
            ramp(0x22140b, 0x3e2615, 0x5c3a20, 0x7a5030, 0x986a44), // brown
            ramp(0x0c2222, 0x16393a, 0x225452, 0x34706b, 0x4c8e86), // teal
            ramp(0x3a3020, 0x6a5c40, 0x9a8a64, 0xc2b28a, 0xdcceaa), // cream
            ramp(0x220e1c, 0x3b1932, 0x56274a, 0x723a62, 0x8e5280), // plum
        ]
        static let gold = ramp(0x5a3e12, 0x8a6420, 0xb88e34, 0xdcb556, 0xf4da8a)
        static let fur = ramp(0x40180a, 0x6c3014, 0x99481c, 0xbd6026, 0xd87b31, 0xe8963f, 0xf2b058, 0xf8c878, 0xfcdc9e)
        static let cream = ramp(0x7a5034, 0xa87a54, 0xcc9e74, 0xe2bc92, 0xf0d4b0, 0xf9e8d0, 0xfff6ea)
        static let pink = ramp(0x8a3a3c, 0xb85a5a, 0xdc8486, 0xeea6a4, 0xf8c6c0)
        static let iris = ramp(0x2c3010, 0x56601a, 0x86922a, 0xb2b83a, 0xd6d65e, 0xeeea9a)
        static let vest = ramp(0x2c0a0b, 0x4c1213, 0x701c1a, 0x942a24, 0xb43a30, 0xcc5040, 0xe06a52)
        static let cushion = ramp(0x240a0c, 0x3c1214, 0x581c1c, 0x742826, 0x8e3632, 0xa8483e, 0xc0604e)
        static let shade = ramp(0x0a1e10, 0x12321a, 0x1c4a26, 0x286434, 0x388044, 0x52a058, 0x7cc274, 0xb2e29e)
        static let brass = ramp(0x3a260c, 0x62441a, 0x8c6628, 0xb68a3a, 0xd8ae56, 0xf0d184, 0xfcecbc)
        static let ink = ramp(0x07080c, 0x10131c, 0x1b2132, 0x2b3550, 0x46557c, 0x7486b4)
        static let paper = ramp(0x8c7c60, 0xb4a484, 0xd6c8a8, 0xeae0c6, 0xf8f2e2)
        static let sky = ramp(0xd8c48e, 0xe8d6a2, 0xf2e4b8, 0xf8eecc, 0xfdf6e2, 0xfffcf2)
        static let leaves = ramp(0x4e5e30, 0x687a3c, 0x86984c, 0xa4b462, 0xc4ce86)
        static let card = ramp(0x3e2a16, 0x5e4224, 0x7e5a34, 0x9c7446, 0xb68e5c, 0xccaa7a)
        static let outline = C(0x2a1208)
        static let sun = C(0xfff0c8)
        static let lampLight = C(0xffe2a0)
    }

    static let W = 320, H = 180
    static let deskBack = 112, deskFront = 148

    // MARK: - Room

    static func wall(_ l: Layer) {
        rect(l, 0, 0, W - 1, deskBack) { x, y in
            let plank = x % 16 == 0 ? -1.2 : (x % 16 == 1 ? 0.5 : 0)
            let grain = (noise1(Double(y) * 0.35 + Double(x / 16) * 7, 3) - 0.5) * 0.8
            return band(P.wall, 2.2 + plank + grain)
        }
    }

    /// One book standing on a shelf; `lean` tilts it (pixels at the top).
    static func book(_ l: Layer, x: Int, w: Int, top: Int, bottom: Int, family: Ramp, style: Int, lean: Int = 0) {
        let pts: [(Double, Double)] = [(Double(x), Double(bottom + 1)), (Double(x + w), Double(bottom + 1)),
                                       (Double(x + w + lean), Double(top)), (Double(x + lean), Double(top))]
        let m = Mask(x - 2, top, x + w + abs(lean) + 2, bottom, polygon(pts))
        let h = bottom - top
        paint(l, m) { px, py in
            // position across the spine (0 left … 1 right), following the lean
            let shift = Double(lean) * Double(bottom - py) / Double(max(1, h))
            let u = (Double(px) + 0.5 - Double(x) - shift) / Double(w)
            var v = 2.4 + (u < 0.3 ? 1.1 : 0) - (u > 0.75 ? 1.0 : 0)
            if m.edge(px, py) && !m.has(px + 1, py) { v = 0.6 }
            if !m.has(px, py - 1) { v += 0.6 } // top edge catches the light
            let ry = py - top
            switch style {
            case 0: // two gold bands
                if ry == 2 || ry == 3 || ry == h - 4 || ry == h - 3 { return pick(P.gold, 2.3 + (u < 0.4 ? 1 : 0), px, py) }
            case 1: // label
                let lt = h / 3 / 2 * 2
                if ry >= lt, ry <= lt + 3, u > 0.2, u < 0.85 { return pick(P.books[6], 3.2, px, py) }
            case 2: // dark bands
                if ry == 2 || ry == 3 || ry == h - 4 || ry == h - 3 { return family[0] }
            default: break
            }
            return pick(family, v, px, py)
        }
    }

    /// A run of books between two boards, sometimes a gap, a lying stack or a
    /// leaning book.
    static func books(_ l: Layer, from x0: Int, to x1: Int, floor: Int, room: Int, seed: UInt64, sparse: Bool = false) {
        var rng = RNG(seed)
        var x = x0
        while x < x1 - 2 {
            if sparse && rng.chance(0.08) { x += rng.int(6, 14); continue }
            if rng.chance(0.07) && x1 - x > 14 { // lying stack
                let count = rng.int(2, 3)
                var y = floor
                for _ in 0..<count {
                    let len = rng.int(5, 6) * 2, th = rng.int(1, 2) * 2
                    let fam = P.books[rng.int(0, P.books.count - 1)]
                    rect(l, x, y - th + 1, x + len - 1, y) { px, py in
                        let top = py == y - th + 1
                        return pick(fam, top ? 3.4 : (py == y ? 1.2 : 2.4), px, py)
                    }
                    rect(l, x + len - 1, y - th + 1, x + len - 1, y) { _, _ in P.books[6][3] } // pages
                    y -= th
                }
                x += 15
                continue
            }
            // sizes on the coarse grid: even widths, even heights
            let w = rng.int(2, 3) * 2
            let h = Int(Double(room) * (0.62 + rng.next() * 0.34)) / 2 * 2
            let fam = P.books[rng.int(0, P.books.count - 1)]
            let lean = (rng.chance(0.06) && x + w + 4 < x1) ? rng.int(1, 2) * 2 : 0
            book(l, x: x, w: w, top: floor - h + 1, bottom: floor, family: fam, style: rng.int(0, 4), lean: lean)
            x += w + (lean > 0 ? lean + 2 : 0) + (rng.chance(0.12) ? 2 : 0)
        }
    }

    /// A bookcase: back boards, posts, shelf boards; books are added per shelf.
    static func bookcase(_ l: Layer, x0: Int, x1: Int, boards: [Int], seed: UInt64, fill: [Bool]) {
        // back
        rect(l, x0, 0, x1, deskBack) { x, y in
            let seam = (x - x0) % 11 == 0 ? -0.8 : 0
            return band(P.shelf, 1.2 + seam + (noise1(Double(y) * 0.3 + Double(x / 11) * 5, 7) - 0.5) * 0.9)
        }
        var previous = -4
        for (index, board) in boards.enumerated() {
            // soft shadow under the previous board
            for y in (previous + 4)...(previous + 6) where y >= 0 {
                for x in x0...x1 { l.blend(x, y, C(0x0a0503), 0.45 - Double(y - previous - 4) * 0.13) }
            }
            if index < fill.count, fill[index] {
                books(l, from: x0 + 4, to: x1 - 4, floor: board - 1, room: board - previous - 6, seed: seed &+ UInt64(index * 77))
            }
            rect(l, x0, board, x1, board + 3) { x, y in
                let v = [6.3, 5.0, 3.6, 1.6][y - board]
                return pick(P.shelf, v + (noise1(Double(x) * 0.3, index + 11) - 0.5) * 0.7, x, y)
            }
            previous = board
        }
        // posts
        for px in [x0, x1 - 4] {
            rect(l, px, 0, px + 3, deskBack) { x, y in
                let v = [5.6, 4.6, 3.6, 2.0][x - px]
                return pick(P.shelf, v + (noise1(Double(y) * 0.4, px) - 0.5) * 0.5, x, y)
            }
        }
    }

    static func middleShelves(_ l: Layer) {
        let x0 = 70, x1 = 152
        bookcase(l, x0: x0, x1: x1, boards: [26, 56, 86], seed: 91, fill: [false, false, false])
        // two archive boxes on the middle board
        for bx in [104, 125] {
            let top = 45, bottom = 55
            rect(l, bx, top, bx + 18, bottom) { x, y in
                var v = 3.0 + (x < bx + 2 ? 1.0 : 0) - (x > bx + 16 ? 1.2 : 0)
                if y == top { v = 4.6 } else if y == top + 1 { v = 2.0 } // lid edge
                return pick(P.card, v, x, y)
            }
            rect(l, bx + 7, top + 5, bx + 11, top + 6) { _, _ in P.card[0] } // handle slot
        }
        // a few books on the top board, a plant, an hourglass on the bottom one
        books(l, from: x0 + 4, to: x0 + 30, floor: 25, room: 24, seed: 404, sparse: true)
        // little plant
        let pot = Mask(x0 + 58, 78, x0 + 66, 85, polygon([(Double(x0 + 58), 78), (Double(x0 + 67), 78), (Double(x0 + 65), 86), (Double(x0 + 60), 86)]))
        paint(l, pot, outline: { _, _ in C(0x4a1e10) }) { x, y in pick(ramp(0x6a2a16, 0x8e3c20, 0xb0552e, 0xc86e40), 2.2 + (x < x0 + 61 ? 1 : 0), x, y) }
        var rng = RNG(5)
        for i in 0..<7 {
            let ang = -2.6 + Double(i) * 0.36
            let len = 6.0 + rng.next() * 4
            let lx = Double(x0 + 62) + cos(ang) * len, ly = 78 + sin(ang) * len
            line(l, x0 + 62, 78, Int(lx), Int(ly)) { x, y in pick(P.books[1], 3.2 + Double((x + y) & 1), x, y) }
        }
        // hourglass
        let hx = x0 + 44
        rect(l, hx, 74, hx + 6, 75) { x, y in pick(P.shelf, 5, x, y) }
        rect(l, hx, 84, hx + 6, 85) { x, y in pick(P.shelf, 4, x, y) }
        for y in 76...83 {
            let half = abs(Double(y) - 79.5)
            let w = Int(half * 0.7) + 1
            rect(l, hx + 3 - w, y, hx + 3 + w, y) { x, yy in
                let sand = (yy >= 81 && yy <= 83) || (yy == 76 || yy == 77)
                return sand ? pick(P.gold, 3, x, yy) : pick(P.sky, 2, x, yy)
            }
        }
    }

    static func window(_ l: Layer) {
        let x0 = 152, x1 = 208, top = 0, sill = 92
        // outside: bright sky in bands, a far tree line, a near tree, a branch
        rect(l, x0, top, x1, sill) { x, y in
            let fx = Double(x), fy = Double(y)
            let far = Double(sill) - 44 - noise1(fx * 0.22, 21) * 14
            let near = Double(sill) - 8 - noise1(fx * 0.12, 26) * 18 - max(0, 18 - abs(fx - 166) * 1.2)
            if fy > near { // near foliage, darker
                let leaf = noise1(fx * 0.9 + fy * 0.37, 23)
                return band(P.leaves, 1.4 + leaf * 1.4 - (fy - near) * 0.04 + (x < 170 ? 0.4 : 0))
            }
            if fy > far { return band(P.leaves, 3.0 + noise1(fx * 0.6 + fy * 0.5, 27) * 0.9) }
            let branch = 16 + noise1(fx * 0.25, 24) * 9
            if x > 190, fy < branch - (fx - 190) * 0.35 { return band(P.leaves, 2.2 + noise1(fx * 0.8 + fy, 25) * 1.2) }
            return band(P.sky, 4.4 - (fy / Double(sill)) * 2.8 + (fx - Double(x0)) / 56 * 0.6)
        }
        // frame and mullions
        let frame = { (x: Int, y: Int, v: Double) -> C in pick(P.shelf, v, x, y) }
        rect(l, x0, top, x0 + 3, sill) { x, y in frame(x, y, [5.5, 4.5, 3.5, 2.0][x - x0]) }
        rect(l, x1 - 3, top, x1, sill) { x, y in frame(x, y, [4.5, 3.8, 3.0, 1.6][x - x1 + 3]) }
        let mid = (x0 + x1) / 2
        rect(l, mid - 1, top, mid + 1, sill) { x, y in frame(x, y, [5.6, 4.6, 2.8][x - mid + 1]) }
        for bar in [30, 61] {
            rect(l, x0, bar - 1, x1, bar + 1) { x, y in frame(x, y, [5.8, 4.8, 2.6][y - bar + 1]) }
        }
        // sill
        rect(l, x0 - 4, sill, x1 + 4, sill + 4) { x, y in frame(x, y, [7.0, 6.0, 4.5, 3.0, 1.5][y - sill]) }
        // cabinet under the window
        rect(l, x0 - 2, sill + 5, x1 + 2, deskBack) { x, y in
            var v = 2.6
            if x == x0 - 2 || x == mid || x == x1 + 2 { v = 1.0 }
            if x == x0 - 1 || x == mid + 1 { v = 3.6 }
            if y == sill + 5 { v = 4.2 }
            return pick(P.shelf, v, x, y)
        }
        for kx in [mid - 4, mid + 4] { l[kx, sill + 11] = P.brass[4]; l[kx, sill + 12] = P.brass[2] }
    }

    static func ladder(_ l: Layer) {
        // leaning against the right case; rails 4 px, rungs 2 px — whole coarse pixels
        for (index, x0) in [236, 250].enumerated() {
            for y in stride(from: 0, to: 112, by: 2) {
                let x = (x0 + y * 14 / 110) / 2 * 2
                for dy in 0..<2 { for (k, v) in [6.2, 5.0, 3.6, 2.0].enumerated() { l[x + k, y + dy] = band(P.shelf, v - Double(index) * 0.6) } }
            }
        }
        for ry in stride(from: 8, to: 108, by: 12) {
            let shift = (ry * 14 / 110) / 2 * 2
            rect(l, 240 + shift, ry, 250 + shift, ry + 1) { x, y in band(P.shelf, y == ry ? 6.0 : 3.0) }
        }
    }

    static func desk(_ l: Layer) {
        // top surface
        rect(l, 0, deskBack, W - 1, deskFront - 1) { x, y in
            let depth = Double(y - deskBack) / Double(deskFront - deskBack)
            // long streaks: grain changes slowly along x, plank seams every 9 rows
            let grain = sin(Double(y) * 1.3 + noise1(Double(x) * 0.03 + Double(y) * 0.2, 31) * 5) * 0.55
                + (noise1(Double(x) * 0.09 + Double(y) * 17, 32) - 0.5) * 0.8
            let plank = (y - deskBack) % 9 == 0 && y > deskBack ? -1.2 : 0
            let knot = hypot(Double(x - 52) / 5, Double(y - 131) / 2) < 1 || hypot(Double(x - 84) / 4, Double(y - 121) / 1.6) < 1 ? -1.5 : 0
            return band(P.desk, 4.0 + depth * 1.5 + grain + plank + knot)
        }
        // back edge shadow against the wall/shelves
        for x in 0..<W { l.blend(x, deskBack, C(0x0a0503), 0.55); l.blend(x, deskBack + 1, C(0x0a0503), 0.25) }
        // front edge (rounded)
        rect(l, 0, deskFront, W - 1, deskFront + 4) { x, y in pick(P.desk, [8.0, 7.0, 5.6, 4.0, 2.4][y - deskFront], x, y) }
        // front panelling
        rect(l, 0, deskFront + 5, W - 1, H - 1) { x, y in
            let col = x % 106
            var v = 2.6 + (noise1(Double(y) * 0.5 + Double(x / 106) * 4, 33) - 0.5) * 0.4
            if col < 10 { v = [3.4, 4.6, 4.2, 3.8, 3.4, 3.4, 3.0, 2.6, 2.0, 1.2][col] } // pilaster
            else if y == deskFront + 9 || col == 16 { v = 1.0 }          // recess shadow
            else if y == H - 3 || col == 100 { v = 4.2 }                  // recess light
            else if y > deskFront + 9, y < H - 3, col > 16, col < 100 { v = 2.0 + (noise1(Double(x) * 0.2, 34) - 0.5) * 0.5 }
            if y == deskFront + 5 { v = 1.0 }
            return pick(P.desk, v, x, y)
        }
    }

    static func cushion(_ l: Layer) {
        let cx = 196.0, cy = 133.0
        // shadow on the desk
        let shadow = Mask(140, 134, 260, 148, ellipse(cx + 4, 142, 42, 5.5))
        for (x, y) in shadow.points { l.blend(x, y, C(0x140804), 0.55) }
        let m = Mask(140, 116, 258, 148, superellipse(cx, cy, 39, 11.5, 2.6))
        paint(l, m, outline: { x, y in pick(P.cushion, 0.4, x, y) }) { x, y in
            let dy = (Double(y) + 0.5 - cy) / 11.5, dx = (Double(x) + 0.5 - cx) / 39
            var v = 3.6 - dy * 2.2 - dx * 0.6
            if abs(dy + 0.15) < 0.09 { v += 1.3 } // piping catching the light
            v += (noise1(Double(x) * 0.4 + Double(y) * 3, 41) - 0.5) * 0.6
            return pick(P.cushion, v, x, y)
        }
        // tassels on the corners
        for (tx, ty) in [(159, 128), (233, 128)] {
            l[tx, ty] = P.gold[4]; l[tx, ty + 1] = P.gold[3]
            for i in 0..<4 { l[tx - 1 + (i % 3), ty + 2 + i / 2] = P.gold[i % 2 == 0 ? 2 : 3] }
        }
    }

    static func lamp(_ l: Layer) {
        // base
        let base = Mask(270, 135, 304, 146, ellipse(287, 142, 15, 4))
        paint(l, base, outline: { _, _ in P.brass[0] }) { x, y in pick(P.brass, 3.2 - Double(y - 142) * 0.9 + (x < 283 ? 1.5 : 0), x, y) }
        let dome = Mask(276, 132, 298, 141, ellipse(287, 140, 9, 5))
        paint(l, dome, outline: { _, _ in P.brass[1] }) { x, y in pick(P.brass, 3.4 + (x < 284 ? 1.8 : 0) - Double(y - 136) * 0.3, x, y) }
        // stem
        rect(l, 286, 88, 288, 136) { x, y in pick(P.brass, [5.2, 3.6, 1.8][x - 286], x, y) }
        for ky in [100, 118] { rect(l, 285, ky, 289, ky + 1) { x, y in pick(P.brass, x < 287 ? 5 : 2.6, x, y) } }
        // shade: green half-cylinder
        let sm = Mask(258, 66, 316, 90, { x, y in y <= 88 && ellipse(287, 88, 28, 19)(x, y) })
        paint(l, sm, outline: { x, y in pick(P.shade, 0.3, x, y) }) { x, y in
            let u = (Double(x) + 0.5 - 287) / 28, t = (88 - Double(y) - 0.5) / 19
            var v = 3.4 + t * 1.6 - u * 1.4
            if abs(u + 0.35 - t * 0.2) < 0.08 { v += 2.0 } // glossy stripe
            return pick(P.shade, v, x, y)
        }
        // brass rim and the glowing bulb underneath
        rect(l, 259, 88, 315, 89) { x, y in pick(P.brass, y == 88 ? 4.8 : 2.4, x, y) }
        rect(l, 266, 90, 308, 90) { x, y in pick(ramp(0xffd078, 0xffe8a8, 0xfff8e0), 1.2 + (x > 278 && x < 296 ? 1 : 0), x, y) }
        // pull chain
        for y in 90...97 { l[310, y] = P.brass[(y % 2 == 0) ? 4 : 2] }
        l[310, 98] = P.brass[5]; l[309, 98] = P.brass[3]; l[310, 99] = P.brass[2]
    }

    static func inkwell(_ l: Layer) {
        let m = Mask(290, 130, 312, 147, superellipse(301, 141, 8, 5.5, 2.4))
        for (x, y) in Mask(288, 144, 316, 149, ellipse(302, 147, 11, 2)).points { l.blend(x, y, C(0x100604), 0.5) }
        paint(l, m, outline: { _, _ in P.ink[0] }) { x, y in pick(P.ink, 2.0 - Double(y - 141) * 0.25 + (x < 298 ? 1.6 : 0), x, y) }
        rect(l, 298, 133, 304, 136) { x, y in pick(P.ink, y == 133 ? 3.6 : 2.0 + (x == 298 ? 1.5 : 0), x, y) }
        l[296, 139] = P.ink[5]; l[296, 140] = P.ink[4]; l[297, 138] = P.ink[5] // glint
        // quill: a filled feather (survives the coarse grid), shaft into the ink
        line(l, 301, 134, 306, 122) { _, _ in C(0xcfc6b4) }
        let feather = polygon([(305, 124), (309, 112), (315, 100), (319, 94), (318, 104), (313, 116), (307, 126)])
        let fm = Mask(300, 90, 320, 130, feather)
        paint(l, fm, outline: { _, _ in C(0x9c96a0) }) { x, y in
            let u = Double(x) - (305 + (124 - Double(y)) * 0.47) // distance from the shaft line
            return band(ramp(0xb4aeb4, 0xd8d4d6, 0xf2f0ec, 0xffffff), 2.6 - abs(u) * 0.35 + (u < 0 ? 0.6 : 0))
        }
    }

    static func papers(_ l: Layer) {
        let sheets: [[(Double, Double)]] = [
            [(95, 136), (114, 133), (117, 142), (98, 145)],
            [(101, 139), (121, 137), (122, 146), (103, 147)],
        ]
        for (i, s) in sheets.enumerated() {
            for (x, y) in Mask(90, 132, 128, 150, polygon(s.map { ($0.0 + 1.5, $0.1 + 1.5) })).points { l.blend(x, y, C(0x140804), 0.35) }
            let m = Mask(90, 130, 128, 149, polygon(s))
            paint(l, m, outline: { x, y in m.shadowEdge(x, y) ? P.paper[0] : P.paper[2] }) { x, y in
                // a title line, then text lines (2 px apart), slightly slanted
                let row = y - 134 - (x - 95) / 7
                let text = row % 2 == 0 && row > 2 && (x * 7 + row * 3) % 11 > 2
                if row == 1, x < 108 + i * 4 { return P.ink[3] }
                return text && !m.edge(x, y) ? P.paper[1] : band(P.paper, 3.4 - (i == 0 ? 0.6 : 0))
            }
        }
        // library date stamp: wooden handle on a red rubber foot
        rect(l, 85, 140, 91, 141) { x, y in pick(P.ink, 1.4, x, y) }
        rect(l, 86, 139, 90, 139) { _, _ in C(0x8a2026) }
        rect(l, 87, 133, 89, 138) { x, y in band(P.shelf, x == 87 ? 6 : 4) }
        rect(l, 86, 131, 90, 132) { x, y in band(P.shelf, y == 131 ? 7 : 5) }
    }

    /// The reception bell — ring it and the cat looks up (mini game hook).
    static func bell(_ l: Layer) {
        let cx = 252.0, ix = Int(cx)
        for (x, y) in Mask(ix - 14, 141, ix + 14, 148, ellipse(cx + 1, 146, 11, 2.2)).points { l.blend(x, y, C(0x100604), 0.5) }
        let base = Mask(ix - 12, 141, ix + 12, 146, superellipse(cx, 144, 9, 2, 3))
        paint(l, base, outline: { _, _ in C(0x161012) }) { x, y in pick(P.ink, 2.4 + (y == 143 ? 1.2 : 0), x, y) }
        let dome = Mask(ix - 10, 133, ix + 10, 143, { x, y in y <= 143 && ellipse(cx, 143, 7.5, 7)(x, y) })
        paint(l, dome, outline: { _, _ in P.brass[1] }) { x, y in
            let u = (Double(x) + 0.5 - cx) / 7.5, t = (143 - Double(y) - 0.5) / 7
            var v = 3.4 - u * 1.6 + t * 0.6
            if abs(u + 0.4) < 0.15 && t > 0.3 { v = 6.2 }
            return pick(P.brass, v, x, y)
        }
        l[ix, 135] = P.brass[5]; l[ix, 134] = P.brass[4]; l[ix - 1, 134] = P.brass[2]
    }

    /// Brass nameplate on the desk front.
    static func nameplate(_ l: Layer, x0: Int = 178, y0: Int = 158) {
        let w = 41, h = 8
        rect(l, x0, y0, x0 + w, y0 + h) { x, y in
            var v = 3.4 - Double(y - y0) * 0.15
            if y == y0 || x == x0 { v = 5.6 } else if y == y0 + h || x == x0 + w { v = 1.2 }
            return pick(P.brass, v, x, y)
        }
        drawText(l, "LIBRARIAN", x: x0 + 3, y: y0 + 2, P.brass[0])
    }

    /// The static room, drawn once (in the app: once per launch, cached).
    static func room() -> Layer {
        let l = Layer(W, H)
        wall(l)
        bookcase(l, x0: -2, x1: 66, boards: [22, 50, 78, 106], seed: 7, fill: [true, true, true, true])
        middleShelves(l)
        window(l)
        bookcase(l, x0: 210, x1: 322, boards: [18, 46, 74, 102], seed: 19, fill: [true, true, true, true])
        ladder(l)
        desk(l)
        cushion(l)
        lamp(l)
        inkwell(l)
        bell(l)
        return l
    }

    /// Light on top of everything: window beams, lamp pool, vignette.
    static func light(_ l: Layer) {
        // glow around the window
        glaze(l, { x, y in
            guard y < Double(deskBack), !(x > 155 && x < 206 && y < 92) else { return 0 } // not on the glass, not on the desk
            let d = hypot((x - 180) / 70, (y - 50) / 60)
            return max(0, 0.9 - d) * 0.9
        }, P.sun, 0.22)
        // three sun beams falling to the right onto the desk
        let beams: [([(Double, Double)], Double)] = [
            ([(158, 4), (172, 4), (262, 146), (236, 146)], 0.75),
            ([(176, 2), (186, 2), (282, 140), (264, 140)], 0.6),
            ([(190, 10), (204, 10), (316, 128), (294, 128)], 0.45),
        ]
        for (shape, strength) in beams {
            let inside = polygon(shape)
            glaze(l, { x, y in inside(x, y) ? strength * (0.55 + 0.45 * (1 - y / 150)) : 0 }, P.sun, 0.3)
        }
        // lamp light pool on the desk and the glow under the shade
        glaze(l, { x, y in
            guard y > 89 else { return 0 }
            let d = hypot((x - 287) / 46, (y - 140) / 16)
            return max(0, 1 - d) * 0.9
        }, P.lampLight, 0.3)
        glaze(l, { x, y in
            let d = hypot((x - 287) / 34, (y - 92) / 14)
            return y > 89 ? max(0, 1 - d) * 0.8 : 0
        }, P.lampLight, 0.35)
        // vignette: dithered so it has no hard arcs
        for y in 0..<H { for x in 0..<W {
            let d = hypot((Double(x) - 175) / 200, (Double(y) - 95) / 120)
            let s = max(0, d - 0.72) * 1.6
            if s > dith(x, y) * 1.4, let c = l[x, y] { l[x, y] = c.mix(C(0x0a0503), 0.28) }
        } }
    }

    /// The finished room (no cat), drawn at 320×180 and lit.
    /// - low: reduced to 3×3 blocks, the cat's own grid, so it matches the
    ///   chunky cat; the nameplate is lettered at that size.
    /// - high: twice the resolution (640×360) with material detail.
    static func libraryRoom(detail: PixelDetail = .low) -> Layer {
        let fine = room()
        switch detail {
        case .low:
            light(fine)
            let coarse = coarsen(fine, 3)
            nameplate(coarse, x0: 46, y0: 53)
            return crop(enlarge(coarse, 3), W, H)
        case .high:
            let unlit = fine.copy()
            light(fine)
            nameplate(unlit, x0: 138, y0: 160)
            nameplate(fine, x0: 138, y0: 160)
            return refineLit(unlit: unlit, lit: fine, frame: nil, materials(for: "library"), seed: 3)
        }
    }

    /// The top-left `w`×`h` of a layer.
    static func crop(_ l: Layer, _ w: Int, _ h: Int) -> Layer {
        let out = Layer(w, h)
        for y in 0..<min(h, l.h) { for x in 0..<min(w, l.w) { out[x, y] = l[x, y] } }
        return out
    }
}
