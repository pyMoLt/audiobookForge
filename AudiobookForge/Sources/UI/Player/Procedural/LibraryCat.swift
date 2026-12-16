import Foundation

/// The librarian cat (library banner), a hand-set pixel grid in code.
extension PixelKit {

    /// Everything that can move. Frames of an animation are just poses.
    struct CatPose {
        var eyes = 1.0          // 1 open, ~0.5 half, 0 closed
        var look = 0            // −1 shine left (looks at the books), 0, 1
        var earTwitch = 0.0     // > 0.5: left ear folds
        var tail = 0.0          // −1 … 1: tail tip leans
        var breath = 0.0        // > 0.5: head sinks one screen pixel
        var headTilt = 0        // unused in this style
    }

    /// The librarian cat as a hand-set 26×29 pixel grid, shown at 3×: flat
    /// colours, dark outline, block eyes with a shine, round gold glasses,
    /// red collar with a gold tag, striped tail with a light tip.
    enum Kitty {
        static let scale = 3
        // K outline · O fur · D stripe · S fur shade · W white · G white shade
        // P pink · N nose · M mouth · E eye · H shine · Y glasses (y glint, l lens) · R collar · T tag
        static let grid: [String] = [
            "...K............K.........",
            "..KOK..........KOK........",
            "..KPOK........KOPK........",
            "..KPPOK......KOPPK........",
            "..KPPOOKKKKKKOOPPK........",
            "..KOOODOODDOODOOOK........",
            ".KOOYYYOOOOOOYYYOSK.......",
            ".KOYyllYOOOOYyllYSK.......",
            ".KYlEEHlYYYYlEEHlYK.......",
            ".KYlEEElYOOYlEEElYK.......",
            ".KYlEEElYOOYlEEElYK.......",
            ".KOYlllYWWWWYlllYSK.......",
            ".KOOYYYWWNNWWYYYOSK.......",
            ".KDPOWWWWMMWWWWOPDK.......",
            "..KOOWWWMWWMWWWOSK........",
            "...KKOWWWWWWWWOKK...KKK...",
            "....KRRRRTTRRRRK...KWWGK..",
            "...KODOWWWWWWODOK..KWGOK..",
            "...KOOOWWWWWWOOOK...KOOSK.",
            "..KDDDOWWWWWWODDSK..KDDSK.",
            "..KOOOOWWWWWWOOOSK..KOOSK.",
            ".KOOOOKOWWWWOKOOOSK.KDDSK.",
            ".KDDDOKOOWWOOKDDDSK.KOOSK.",
            ".KOOOOKDDSDDSKOOOSKKOOSK..",
            ".KOOOOKOOSOOSKOOOSKKDDSK..",
            ".KDDDOKDDSDDSKDDDSKKOOK...",
            ".KOOOOKWKWWKWKOOOSKKSK....",
            ".KKKKKKWWWWWWKKKKKKKK.....",
            ".......KKKKKK.............",
        ]

        static let colors: [Character: C] = [
            "K": C(0x24160e), "O": C(0xec9238), "D": C(0xb5561a), "S": C(0xcf7428),
            "W": C(0xfdf8f0), "G": C(0xd2ccc4), "P": C(0xf3a3b0), "N": C(0xe2707c),
            "E": C(0x24160e), "H": C(0xffffff), "Y": C(0x6a4020), "y": C(0xfff2d0), "l": C(0xf6b468), "M": C(0x6a3826), "R": C(0xc8403a), "T": C(0xf4d470),
        ]
    }

    private static func drawCatGrid(_ pose: CatPose, detail: PixelDetail = .low) -> Layer {
        var g = Kitty.grid.map { Array($0) }
        func set(_ x: Int, _ y: Int, _ ch: Character) { if y >= 0, y < g.count, x >= 0, x < g[y].count { g[y][x] = ch } }

        // eyes: open, half (upper lid), closed (a dark line)
        for ex in [4, 13] {
            if pose.eyes <= 0.7 {
                for x in ex...(ex + 2) { set(x, 8, "l") }
                if pose.eyes <= 0.2 {
                    for x in ex...(ex + 2) { set(x, 9, "l"); set(x, 10, "E") }
                } else {
                    set(ex + 2, 9, "H")
                }
            } else if pose.look < 0 {
                set(ex + 2, 8, "E"); set(ex, 8, "H") // shine moves: she looks left, at the books
            }
        }
        // ear flick: the left tip folds down
        if pose.earTwitch > 0.5 {
            set(3, 0, "."); set(2, 1, "."); set(3, 1, "K"); set(4, 1, "K")
        }
        // tail tip leans left or right by a pixel
        if pose.tail > 0.4 {
            for y in 15...17 { g[y].removeLast(); g[y].insert(".", at: 18) }
        } else if pose.tail < -0.4 {
            for y in 15...17 { g[y].remove(at: 18); g[y].append(".") }
        }

        return detail == .low ? paintGrid(g, breath: pose.breath) : paintGridFine(g, breath: pose.breath)
    }

    /// The cat alone, `Kitty.scale` screen pixels per grid cell, origin top
    /// left (one spare row below for the breathing head).
    static func catSprite(_ pose: CatPose, detail: PixelDetail = .low) -> Layer {
        drawCatGrid(pose, detail: detail)
    }

    /// High detail: the grid doubled with Scale2x (rounded ears, cheeks and
    /// glasses), the image twice the size of the low sprite.
    private static func paintGridFine(_ g: [[Character]], breath: Double) -> Layer {
        let base = Layer(26, 29)
        for (y, row) in g.enumerated() { for (x, ch) in row.enumerated() { base[x, y] = Kitty.colors[ch] } }
        let fine = scale2x(base)
        let s = Kitty.scale
        let l = Layer(52 * s, 2 * (29 * s + 1))
        let sink = breath > 0.5 ? 2 : 0
        for y in 0..<fine.h { for x in 0..<fine.w {
            guard let col = fine[x, y] else { continue }
            let dy = y <= 33 && x < 36 ? sink : 0
            for py in 0..<s { for px in 0..<s { l[x * s + px, y * s + py + dy] = col } }
        } }
        return l
    }

    private static func paintGrid(_ g: [[Character]], breath: Double) -> Layer {
        let s = Kitty.scale
        let l = Layer(26 * s, 29 * s + 1)
        let sink = breath > 0.5 ? 1 : 0 // head and collar sink one screen pixel
        for (y, row) in g.enumerated() {
            for (x, ch) in row.enumerated() {
                guard let col = Kitty.colors[ch] else { continue }
                let dy = y <= 16 && x < 18 ? sink : 0
                for py in 0..<s { for px in 0..<s { l[x * s + px, y * s + py + dy] = col } }
            }
        }
        return l
    }

    /// The cat sitting on the cushion of the 320×180 library room.
    static func drawCat(_ pose: CatPose) -> Layer {
        let l = Layer(W, H)
        l.over(catSprite(pose), dx: catOrigin.x, dy: catOrigin.y)
        return l
    }

    /// Where the sprite's top left sits in the room.
    static let catOrigin = (x: 196 - 10 * Kitty.scale, y: 131 - 28 * Kitty.scale)
}
