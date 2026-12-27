import AppKit
import CoreGraphics
import Foundation

/// Code-rendered macOS app icons selectable under Settings → Appearance.
/// Renders crisp pixel-art and vector squircle icons via offscreen bitmap
/// contexts so preview thumbnails and Dock icon updates work identically
/// without shipping bundled raster assets for every variant.
enum AppIconRenderer {
    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var thumbnailCache: [AppIconStyle: NSImage] = [:]

    /// Applies the chosen icon style to the running macOS application Dock icon.
    /// Restores the bundle's default `AppIcon.icns` when `.classicFireplace` is chosen.
    @MainActor
    static func apply(_ style: AppIconStyle) {
        guard let app = NSApp else { return }
        if style == .classicFireplace {
            app.applicationIconImage = nil
        } else {
            app.applicationIconImage = image(for: style, size: 512)
        }
    }

    /// Cached 128 px preview thumbnail for the Settings icon picker.
    static func thumbnail(for style: AppIconStyle) -> NSImage {
        cacheLock.lock()
        if let existing = thumbnailCache[style] {
            cacheLock.unlock()
            return existing
        }
        cacheLock.unlock()

        let rendered = image(for: style, size: 256)
        cacheLock.lock()
        thumbnailCache[style] = rendered
        cacheLock.unlock()
        return rendered
    }

    /// Renders any `AppIconStyle` at the requested square pixel dimension.
    static func image(for style: AppIconStyle, size: CGFloat = 512) -> NSImage {
        switch style {
        case .classicFireplace: return renderClassicFireplace(size: size)
        case .sleepingCatPeach: return renderSleepingCatPeach(size: size)
        case .sleepingCatSageVinyl: return renderSleepingCatSageVinyl(size: size)
        case .sleepingCatLavender: return renderSleepingCatLavender(size: size)
        case .sleepingCatDusk: return renderSleepingCatDusk(size: size)
        case .pixelBookSound: return renderPixelBookSound(size: size)
        case .minimalSoundwaveBook: return renderMinimalSoundwaveBook(size: size)
        }
    }

    // MARK: - Pixel Canvas

    private final class PixelGrid {
        let w: Int
        let h: Int
        var px: [UInt32]

        init(_ w: Int, _ h: Int) {
            self.w = w
            self.h = h
            self.px = [UInt32](repeating: 0, count: w * h)
        }

        func rgb(_ hex: UInt32) -> (Double, Double, Double) {
            (
                Double((hex >> 16) & 0xFF) / 255.0,
                Double((hex >> 8) & 0xFF) / 255.0,
                Double(hex & 0xFF) / 255.0
            )
        }

        func set(_ x: Int, _ y: Int, _ hex: UInt32, a: Double = 1.0) {
            let c = rgb(hex)
            blend(x, y, c.0, c.1, c.2, a)
        }

        func setDirect(_ x: Int, _ y: Int, r: Double, g: Double, b: Double, a: Double = 1.0) {
            guard x >= 0, x < w, y >= 0, y < h else { return }
            let rr = UInt32(max(0, min(255, (r * 255).rounded())))
            let gg = UInt32(max(0, min(255, (g * 255).rounded())))
            let bb = UInt32(max(0, min(255, (b * 255).rounded())))
            let aa = UInt32(max(0, min(255, (a * 255).rounded())))
            px[y * w + x] = rr | (gg << 8) | (bb << 16) | (aa << 24)
        }

        func blend(_ x: Int, _ y: Int, _ r: Double, _ g: Double, _ b: Double, _ a: Double) {
            guard x >= 0, x < w, y >= 0, y < h, a > 0 else { return }
            let idx = y * w + x
            let cur = px[idx]
            let cr = Double(cur & 0xFF) / 255.0
            let cg = Double((cur >> 8) & 0xFF) / 255.0
            let cb = Double((cur >> 16) & 0xFF) / 255.0
            let ca = Double((cur >> 24) & 0xFF) / 255.0
            let oa = a + ca * (1.0 - a)
            guard oa > 0 else { return }
            let or_ = (r * a + cr * ca * (1.0 - a)) / oa
            let og = (g * a + cg * ca * (1.0 - a)) / oa
            let ob = (b * a + cb * ca * (1.0 - a)) / oa
            setDirect(x, y, r: or_, g: og, b: ob, a: oa)
        }

        func fillRect(x: Int, y: Int, w rectW: Int, h rectH: Int, r: Double, g: Double, b: Double, a: Double = 1.0) {
            guard rectW > 0, rectH > 0 else { return }
            let sx = max(0, x)
            let ex = min(w, x + rectW)
            let sy = max(0, y)
            let ey = min(h, y + rectH)
            guard sx < ex, sy < ey else { return }
            for py in sy..<ey {
                for px in sx..<ex {
                    blend(px, py, r, g, b, a)
                }
            }
        }

        func fill(_ hex: UInt32, vignette: Double = 0.08) {
            let c = rgb(hex)
            for y in 0..<h {
                for x in 0..<w {
                    let dx = Double(x) / Double(w) - 0.5
                    let dy = Double(y) / Double(h) - 0.5
                    let edge = min(1.0, (dx * dx + dy * dy) * 0.45)
                    let f = 1.0 - edge * vignette
                    blend(x, y, c.0 * f, c.1 * f, c.2 * f, 1.0)
                }
            }
        }

        func radialGlow(_ cx: Double, _ cy: Double, _ radius: Double, _ hex: UInt32, peak: Double) {
            let c = rgb(hex)
            let y0 = max(0, Int(floor(cy - radius)))
            let y1 = min(h - 1, Int(ceil(cy + radius)))
            let x0 = max(0, Int(floor(cx - radius)))
            let x1 = min(w - 1, Int(ceil(cx + radius)))
            guard y0 <= y1, x0 <= x1 else { return }
            for py in y0...y1 {
                for px in x0...x1 {
                    let dx = Double(px) + 0.5 - cx
                    let dy = Double(py) + 0.5 - cy
                    let d = sqrt(dx * dx + dy * dy)
                    if d < radius {
                        let t = 1.0 - d / radius
                        blend(px, py, c.0, c.1, c.2, t * t * peak)
                    }
                }
            }
        }

        func drawRing(_ cx: Double, _ cy: Double, _ radius: Double, _ hex: UInt32, a: Double, thickness: Double = 0.9) {
            let c = rgb(hex)
            for py in 0..<h {
                for px in 0..<w {
                    let dx = Double(px) + 0.5 - cx
                    let dy = Double(py) + 0.5 - cy
                    let d = sqrt(dx * dx + dy * dy)
                    if abs(d - radius) <= thickness * 0.5 {
                        blend(px, py, c.0, c.1, c.2, a)
                    }
                }
            }
        }

        func stamp(_ rows: [String], at ox: Int, _ oy: Int, palette: [Character: UInt32], alphaMap: [Character: Double] = [:]) {
            for (ry, row) in rows.enumerated() {
                for (rx, ch) in row.enumerated() {
                    if let col = palette[ch] {
                        set(ox + rx, oy + ry, col, a: alphaMap[ch] ?? 1.0)
                    }
                }
            }
        }

        func makeCGImage() -> CGImage? {
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            var bytes = px
            let data = Data(bytes: &bytes, count: w * h * 4)
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGImage(
                width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: w * 4, space: cs,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            )
        }
    }

    private static func nsColor(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        NSColor(
            calibratedRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    /// Renders a macOS squircle icon into a deterministic offscreen bitmap so it works
    /// identically at any scale and in headless test environments.
    private static func makeSquircle(size: CGFloat, rimDark: Bool, draw: (CGContext, CGRect) -> Void) -> NSImage {
        let px = max(32, Int(size.rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let graphicsContext = NSGraphicsContext(bitmapImageRep: rep) else {
            return NSImage(size: NSSize(width: size, height: size))
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        let ctx = graphicsContext.cgContext
        let canvas = CGFloat(px)
        let pad = canvas * 0.095
        let rect = CGRect(x: pad, y: pad, width: canvas - pad * 2, height: canvas - pad * 2)
        let r = rect.width * 0.225

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -canvas * 0.02),
            blur: canvas * 0.032,
            color: NSColor.black.withAlphaComponent(0.28).cgColor
        )
        NSColor.black.setFill()
        NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
        ctx.restoreGState()

        ctx.saveGState()
        NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).addClip()
        draw(ctx, rect)
        ctx.interpolationQuality = .high
        let rim = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: r - 1, yRadius: r - 1)
        rim.lineWidth = max(1.0, canvas * 0.0035)
        (rimDark ? NSColor.black.withAlphaComponent(0.08) : NSColor.white.withAlphaComponent(0.30)).setStroke()
        rim.stroke()
        ctx.restoreGState()

        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(rep)
        return image
    }

    // MARK: - Sleeping Cat Sprites

    private static let catOnStackedBooks: [String] = [
        "............................................",
        ".......K.........K..........................",
        "......KFK.......KFK.........................",
        "......KPFK.....KFPK.........................",
        ".....KFPPFK...KFPPFK........................",
        ".....KFPPFFKKKFFPPFK......KKKKKKKKK.........",
        ".....KFFFFDDFDDFFFFK...KKKLLLLLLLLLKK.......",
        "....KLLLFFFFFFFFFLLLK.KFFFFDDFFFFDDFFKK.....",
        "....KFFFFFFFFFFFFFFFFKKFFFFDDFFFFDDFFFFK....",
        "....KFFFFFFFFFFFFFFFFFKFFFFFFFFFFFFFFFFFK...",
        "..wwKFFeFeFFFFFFeFeFFFKFFFFDDFFFFDDFFFFFFK..",
        "....KFFFeeFFFFFFeeeFFFKFFFFDDFFFFDDFFFFFFK..",
        "..wwKFFFFFWWNNWWFFFFFFKFFFFFFFFFFFFFFFDDFK..",
        ".....KFFFWWWWWWWWFFFFKFFFFFFFFFFFFFFFFDDFK..",
        "......KKFWWWKWWKWWFKKFFFFFFFFKKKKKKKFFFFFK..",
        "......KWWWWWKGGKWWWWWKKKKKKKKWWWWWWWKKFFFK..",
        "......KGGGGGKGGKGGGGGKKKKKKKKGGGGGGGKKDDFK..",
        "...KKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKK...",
        "..K12222222222222222222222222222222222222K..",
        "..K12pppppppppppppppppppppppppppppppppppK...",
        "..K12qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqK...",
        "..K12pppppppppppppppppppppppppppppppppppK...",
        "..K12qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqK...",
        "..K12pppppppppppppppppppppppppppppppppppK...",
        "..K12222222222222222222222222222222222222K..",
        ".KKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKK..",
        ".K455555555555555555555555555555555555554K..",
        "..Kppppppppppppppppppppppppppppppppppp554K..",
        "..Kqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq664K..",
        "..Kppppppppppppppppppppppppppppppppppp554K..",
        "..Kqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq554K..",
        ".K455555555555555555555555555555555555554K..",
        ".KKKKKKKKKKKKKKKKKKKKRrKKKKKKKKKKKKKKKKKKK..",
        "..SSSSSSSSSSSSSSSSSSKRrKSSSSSSSSSSSSSSSSS...",
        "....................KRRK....................",
    ]

    private static let catWithWaveformSpine: [String] = {
        var rows = catOnStackedBooks
        rows[26] = ".K444444444444444444444444444444444444444K.."
        rows[27] = ".K455gg555555555555g555g555555555555gg554K.."
        rows[28] = ".K466gg6666666666g6g6g6g6g6666666666gg664K.."
        rows[29] = ".K455gg555555555555g555g555555555555gg554K.."
        rows[30] = ".K455gg55555555555555555555555555555gg554K.."
        rows[31] = ".K444444444444444444444444444444444444444K.."
        return rows
    }()

    private static let catOnOpenBook: [String] = [
        "............................................",
        ".......K.........K..........................",
        "......KFK.......KFK.........................",
        "......KPFK.....KFPK.........................",
        ".....KFPPFK...KFPPFK........................",
        ".....KFPPFFKKKFFPPFK......KKKKKKKKK.........",
        ".....KFFFFDDFDDFFFFK...KKKLLLLLLLLLKK.......",
        "....KLLLFFFFFFFFFLLLK.KFFFFDDFFFFDDFFKK.....",
        "....KFFFFFFFFFFFFFFFFKKFFFFDDFFFFDDFFFFK....",
        "....KFFFFFFFFFFFFFFFFFKFFFFFFFFFFFFFFFFFK...",
        "..wwKFFeFeFFFFFFeFeFFFKFFFFDDFFFFDDFFFFFFK..",
        "....KFFFeeFFFFFFeeeFFFKFFFFDDFFFFDDFFFFFFK..",
        "..wwKFFFFFWWNNWWFFFFFFKFFFFFFFFFFFFFFFDDFK..",
        ".....KFFFWWWWWWWWFFFFKFFFFFFFFFFFFFFFFDDFK..",
        "......KKFWWWKWWKWWFKKFFFFFFFFKKKKKKKFFFFFK..",
        "......KWWWWWKGGKWWWWWKKKKKKKKWWWWWWWKKFFFK..",
        "......KGGGGGKGGKGGGGGKKKKKKKKGGGGGGGKKDDFK..",
        "...KKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKKK...",
        "..KpppppppppppppppppKKpppppppppppppppppppK..",
        ".K1ppqqqqqqqqqqqqqppKKppqqqqqqqqqqqqqqqpp1K.",
        ".K12ppppppppppppppppKKpppppppppppppppppp21K.",
        ".K12ppqqqqqqqqqqqqppKKppqqqqqqqqqqqqqqpp21K.",
        ".K12ppppppppppppppppKKpppppppppppppppppp21K.",
        ".K12ppqqqqqqqqqqqqppKKppqqqqqqqqqqqqqqpp21K.",
        ".K12ppppppppppppppppKKpppppppppppppppppp21K.",
        ".K122222222222222222KK22222222222222222221K.",
        ".K111111111111111111RR11111111111111111111K.",
        "..KKKKKKKKKKKKKKKKKKRrKKKKKKKKKKKKKKKKKKKK..",
        "...SSSSSSSSSSSSSSSSKRrKSSSSSSSSSSSSSSSSSS...",
        "...................KRRK.....................",
    ]

    // MARK: - Individual Icon Renderers

    private static func renderSleepingCatPeach(size: CGFloat) -> NSImage {
        let g = PixelGrid(48, 48)
        g.fill(0xF5E1CA, vignette: 0.09)
        g.radialGlow(24, 24, 23, 0xFFF9F0, peak: 0.45)

        let waves = [
            "......aa......",
            "...aa.aa.aa...",
            "aa.aa.aa.aa.aa",
            "aa.aa.aa.aa.aa",
            "...aa.aa.aa...",
            "......aa......",
        ]
        g.stamp(waves, at: 28, 4, palette: ["a": 0xD48436], alphaMap: ["a": 0.68])

        let pal: [Character: UInt32] = [
            "K": 0x2B1B13, "e": 0x2B1B13, "w": 0x6B4A38,
            "F": 0xEE8F3A, "L": 0xFBB972, "D": 0xBC5D1E,
            "W": 0xFFF9F0, "G": 0xE3D6C4, "P": 0xF4A2B0, "N": 0xE57689,
            "1": 0x7A2A38, "2": 0xA83D50, "p": 0xFFFBF2, "q": 0xDFD2BC,
            "4": 0x23484E, "5": 0x32666E, "6": 0x4A858E, "g": 0xEEC45A,
            "R": 0xD63F39, "r": 0x9C2622, "S": 0x2B1B13,
        ]
        g.stamp(catOnStackedBooks, at: 2, 10, palette: pal, alphaMap: ["S": 0.16, "w": 0.60])
        return makeSquircle(size: size, rimDark: true) { ctx, rect in
            guard let cg = g.makeCGImage() else { return }
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: rect)
        }
    }

    private static func renderSleepingCatSageVinyl(size: CGFloat) -> NSImage {
        let g = PixelGrid(48, 48)
        g.fill(0xD1E2D6, vignette: 0.09)
        g.radialGlow(24, 24, 23, 0xF4FBF6, peak: 0.45)

        let vcx = 29.0, vcy = 24.0
        for py in 0..<48 {
            for px in 0..<48 {
                let dx = Double(px) + 0.5 - vcx
                let dy = Double(py) + 0.5 - vcy
                let d = sqrt(dx * dx + dy * dy)
                if d <= 16.5 && py <= 31 {
                    if d >= 15.3 { g.set(px, py, 0x232A26, a: 0.85) }
                    else if d <= 5.5 { g.set(px, py, 0xD96B52, a: 0.92) }
                    else if abs(d - 9.0) < 0.6 || abs(d - 12.2) < 0.6 { g.set(px, py, 0x4C5954, a: 0.90) }
                    else { g.set(px, py, 0x313B37, a: 0.92) }
                }
            }
        }

        let pal: [Character: UInt32] = [
            "K": 0x232A26, "e": 0x232A26, "w": 0x525D58,
            "F": 0x9099A4, "L": 0xB6BFC9, "D": 0x5E6772,
            "W": 0xFBF8F3, "G": 0xDFD9D0, "P": 0xF0B0B8, "N": 0xE28694,
            "1": 0x623D2B, "2": 0x8B583E, "p": 0xFFFBF2, "q": 0xE0D4C0,
            "4": 0x2A435E, "5": 0x3D5E82, "6": 0x567CA3, "g": 0xEDC55E,
            "R": 0xCC4538, "r": 0x942A20, "S": 0x232A26,
        ]
        g.stamp(catOnStackedBooks, at: 2, 10, palette: pal, alphaMap: ["S": 0.16, "w": 0.60])
        return makeSquircle(size: size, rimDark: true) { ctx, rect in
            guard let cg = g.makeCGImage() else { return }
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: rect)
        }
    }

    private static func renderSleepingCatLavender(size: CGFloat) -> NSImage {
        let g = PixelGrid(48, 48)
        g.fill(0xDFD5EE, vignette: 0.08)
        g.radialGlow(24, 22, 22, 0xF9F5FF, peak: 0.50)
        g.drawRing(24, 23, 14.5, 0x8E6FC0, a: 0.24, thickness: 1.0)
        g.drawRing(24, 23, 18.5, 0x8E6FC0, a: 0.18, thickness: 1.0)
        g.drawRing(24, 23, 22.5, 0x8E6FC0, a: 0.12, thickness: 1.0)

        let pal: [Character: UInt32] = [
            "K": 0x2B203B, "e": 0x2B203B, "w": 0x685280,
            "F": 0xEF9648, "L": 0xFBC080, "D": 0xC26224,
            "W": 0xFFF9F2, "G": 0xE5DACE, "P": 0xF4A6B6, "N": 0xE67B8E,
            "1": 0x3D2E68, "2": 0x5C4892, "p": 0xFFFBF2, "q": 0xE6DCC9,
            "R": 0xDF484D, "r": 0xA82D32, "S": 0x2B203B,
        ]
        g.stamp(catOnOpenBook, at: 2, 12, palette: pal, alphaMap: ["S": 0.16, "w": 0.60])
        return makeSquircle(size: size, rimDark: true) { ctx, rect in
            guard let cg = g.makeCGImage() else { return }
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: rect)
        }
    }

    private static func renderSleepingCatDusk(size: CGFloat) -> NSImage {
        let g = PixelGrid(48, 48)
        g.fill(0x2D233D, vignette: 0.14)
        g.radialGlow(24, 23, 22, 0xFFAE52, peak: 0.28)
        g.drawRing(24, 22, 16.5, 0xFDE68A, a: 0.16, thickness: 1.0)
        g.drawRing(24, 22, 20.5, 0xFDE68A, a: 0.10, thickness: 1.0)

        let pal: [Character: UInt32] = [
            "K": 0x16101E, "e": 0x16101E, "w": 0x9C7860,
            "F": 0xF29744, "L": 0xFCC37C, "D": 0xC26222,
            "W": 0xFFF8EC, "G": 0xDFD2C0, "P": 0xF4A2B2, "N": 0xE87A8E,
            "1": 0x7A2738, "2": 0xA6384E, "p": 0xFFF9EC, "q": 0xD6C6AC,
            "4": 0x20454C, "5": 0x2F626A, "6": 0x457F88, "g": 0xF7D06A,
            "R": 0xE0443E, "r": 0xA62925, "S": 0x0D0912,
        ]
        g.stamp(catWithWaveformSpine, at: 2, 10, palette: pal, alphaMap: ["S": 0.45, "w": 0.68])
        return makeSquircle(size: size, rimDark: false) { ctx, rect in
            guard let cg = g.makeCGImage() else { return }
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: rect)
        }
    }

    private static func renderPixelBookSound(size: CGFloat) -> NSImage {
        let g = PixelGrid(46, 46)
        g.fill(0xF3DFC7, vignette: 0.09)
        g.radialGlow(23, 23, 21, 0xFFF8EE, peak: 0.48)

        let miniWave = [
            "....a....",
            "..a.a.a..",
            "a.a.a.a.a",
            "..a.a.a..",
            "....a....",
        ]
        g.stamp(miniWave, at: 33, 5, palette: ["a": 0xD48436], alphaMap: ["a": 0.72])

        let emblem = [
            "............KKKKKKKKKKKK............",
            "..........KKbbbbbbbbbbbbKK..........",
            "........KKbBKKKKKKKKKKKKBbKK........",
            ".......KbK................KbK.......",
            "......KbK..................KbK......",
            ".....KbK....................KbK.....",
            "....KbK..KKKKKKKKKKKKKKKKKK..KbK....",
            "....KbK.K111111111111111111K.KbK....",
            "...KbK.K12222222222222222221K.KbK...",
            "...KbK.K12333333333333333321K.KbK...",
            "..KHHK.K12222222222222222221K.KHHK..",
            "..KHhK.K12222gggggggggg22221K.KhHK..",
            "..KHhK.K12222g22222222g22221K.KhHK..",
            "..KHhK.K12222g22gggg22g22221K.KhHK..",
            "..KHhK.K12222g22222222g22221K.KhHK..",
            "..KHhK.K12222gggggggggg22221K.KhHK..",
            "..KHhK.K12222222222222222221K.KhHK..",
            "..KHhK.K12222222222222222221K.KhHK..",
            "..KHHK.K12222222222222222221K.KHHK..",
            "...KK..K12222222222222222221K..KK...",
            ".......K12222222222222222221K.......",
            ".......K11111111111111111111K.......",
            ".......K1pppppppppppppppppppK.......",
            ".......K1qqqqqqqqqqqqqqqqqqqK.......",
            ".......K1pppppppppppppppppppK.......",
            ".......K1qqqqqqqqqqqqqqqqqqqK.......",
            ".......K11111111111111111111K.......",
            "........KKKKKKKKKKRrKKKKKKKK........",
            ".........SSSSSSSSKRrKSSSSSS.........",
            ".................KRRK...............",
            "..................KK................",
        ]
        let pal: [Character: UInt32] = [
            "K": 0x2B1D16, "B": 0x3A5A54, "b": 0x5B857D,
            "H": 0x3A5A54, "h": 0xECC058,
            "1": 0x7A2738, "2": 0xA8384E, "3": 0xC9566C,
            "g": 0xF5CE6C, "p": 0xFFFBF2, "q": 0xDFD2BC,
            "R": 0xDB473B, "r": 0xA32B22, "S": 0x2B1D16,
        ]
        g.stamp(emblem, at: 5, 8, palette: pal, alphaMap: ["S": 0.16])

        return makeSquircle(size: size, rimDark: true) { ctx, rect in
            guard let cg = g.makeCGImage() else { return }
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: rect)
        }
    }

    private static func renderMinimalSoundwaveBook(size: CGFloat) -> NSImage {
        makeSquircle(size: size, rimDark: false) { ctx, rect in
            let s = rect.width / 414.72
            let cs = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(
                colorsSpace: cs,
                colors: [nsColor(0x553882).cgColor, nsColor(0x37215B).cgColor, nsColor(0x201338).cgColor] as CFArray,
                locations: [0, 0.55, 1]
            ) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: rect.minX, y: rect.maxY),
                    end: CGPoint(x: rect.maxX, y: rect.minY),
                    options: []
                )
            }
            if let glow = CGGradient(
                colorsSpace: cs,
                colors: [nsColor(0xF6C177, alpha: 0.36).cgColor, nsColor(0xF6C177, alpha: 0).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                let center = CGPoint(x: rect.midX, y: rect.midY + 12 * s)
                ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: rect.width * 0.46, options: [])
            }

            let cx = rect.midX
            let by = rect.minY + 96 * s
            let bars: [(CGFloat, CGFloat, CGFloat)] = [
                (-92, 62, 0.68), (-46, 114, 0.86), (0, 148, 1.0), (46, 114, 0.86), (92, 62, 0.68),
            ]
            for (dx, h, alpha) in bars {
                nsColor(0xFDE68A, alpha: alpha).setFill()
                NSBezierPath(
                    roundedRect: CGRect(
                        x: cx + (dx - 11) * s,
                        y: by + (116 + (148 - h) * 0.32) * s,
                        width: 22 * s,
                        height: h * s
                    ),
                    xRadius: 11 * s,
                    yRadius: 11 * s
                ).fill()
            }

            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -8 * s),
                blur: 16 * s,
                color: NSColor.black.withAlphaComponent(0.32).cgColor
            )
            let leftPage = NSBezierPath()
            leftPage.move(to: CGPoint(x: cx - 4 * s, y: by + 6 * s))
            leftPage.curve(
                to: CGPoint(x: cx - 136 * s, y: by + 26 * s),
                controlPoint1: CGPoint(x: cx - 48 * s, y: by + 28 * s),
                controlPoint2: CGPoint(x: cx - 96 * s, y: by + 32 * s)
            )
            leftPage.line(to: CGPoint(x: cx - 124 * s, y: by + 100 * s))
            leftPage.curve(
                to: CGPoint(x: cx - 4 * s, y: by + 74 * s),
                controlPoint1: CGPoint(x: cx - 84 * s, y: by + 106 * s),
                controlPoint2: CGPoint(x: cx - 38 * s, y: by + 96 * s)
            )
            leftPage.close()
            nsColor(0xFFF9EE).setFill()
            leftPage.fill()

            let rightPage = NSBezierPath()
            rightPage.move(to: CGPoint(x: cx + 4 * s, y: by + 6 * s))
            rightPage.curve(
                to: CGPoint(x: cx + 136 * s, y: by + 26 * s),
                controlPoint1: CGPoint(x: cx + 48 * s, y: by + 28 * s),
                controlPoint2: CGPoint(x: cx + 96 * s, y: by + 32 * s)
            )
            rightPage.line(to: CGPoint(x: cx + 124 * s, y: by + 100 * s))
            rightPage.curve(
                to: CGPoint(x: cx + 4 * s, y: by + 74 * s),
                controlPoint1: CGPoint(x: cx + 84 * s, y: by + 106 * s),
                controlPoint2: CGPoint(x: cx + 38 * s, y: by + 96 * s)
            )
            rightPage.close()
            nsColor(0xF3E6D0).setFill()
            rightPage.fill()
            ctx.restoreGState()

            let ribbon = NSBezierPath()
            ribbon.move(to: CGPoint(x: cx - 8 * s, y: by + 10 * s))
            ribbon.line(to: CGPoint(x: cx + 8 * s, y: by + 10 * s))
            ribbon.line(to: CGPoint(x: cx + 8 * s, y: by - 26 * s))
            ribbon.line(to: CGPoint(x: cx, y: by - 16 * s))
            ribbon.line(to: CGPoint(x: cx - 8 * s, y: by - 26 * s))
            ribbon.close()
            nsColor(0xE86A58).setFill()
            ribbon.fill()
        }
    }

    /// Classic pixel-art fireplace and open book icon matching the bundled `AppIcon.icns`.
    private static func renderClassicFireplace(size: CGFloat) -> NSImage {
        let gw = 128
        let gh = 128
        let grid = PixelGrid(gw, gh)

        let wallDark = (0.11, 0.08, 0.12)
        let wallMid = (0.18, 0.12, 0.16)
        let brickDark = (0.24, 0.14, 0.13)
        let brickMid = (0.34, 0.18, 0.16)
        let brickLight = (0.44, 0.23, 0.19)
        let mortar = (0.16, 0.10, 0.11)
        let woodDark = (0.22, 0.12, 0.07)
        let woodLight = (0.52, 0.28, 0.14)
        let woodHighlight = (0.65, 0.36, 0.18)
        let hearthBack = (0.07, 0.04, 0.05)
        let emberDark = (0.60, 0.10, 0.04)
        let fireRed = (0.88, 0.22, 0.08)
        let fireOrange = (0.98, 0.52, 0.12)
        let fireYellow = (1.00, 0.85, 0.28)
        let fireCore = (1.00, 0.98, 0.72)
        let coverBlue = (0.12, 0.22, 0.38)
        let coverGold = (0.85, 0.68, 0.28)
        let pageParchment = (0.95, 0.90, 0.78)
        let pageShadow = (0.80, 0.72, 0.58)
        let textInk = (0.30, 0.24, 0.20)

        for y in 0..<gh {
            let dy = Double(y) / Double(gh)
            let r = wallDark.0 + (wallMid.0 - wallDark.0) * dy
            let g = wallDark.1 + (wallMid.1 - wallDark.1) * dy
            let b = wallDark.2 + (wallMid.2 - wallDark.2) * dy
            for x in 0..<gw { grid.setDirect(x, y, r: r, g: g, b: b, a: 1.0) }
        }

        for row in 0..<18 {
            let by = row * 4 + 2
            let offset = (row % 2 == 0) ? 0 : 5
            grid.fillRect(x: 0, y: by, w: gw, h: 1, r: mortar.0, g: mortar.1, b: mortar.2, a: 0.6)
            for col in 0..<14 {
                let bx = col * 10 + offset
                if bx >= 0 && bx < gw {
                    grid.fillRect(x: bx, y: by + 1, w: 1, h: 3, r: mortar.0, g: mortar.1, b: mortar.2, a: 0.6)
                }
                let bVar = Double((col * 7 + row * 13) % 5) * 0.02
                grid.fillRect(x: bx + 1, y: by + 1, w: 9, h: 3, r: brickDark.0 + bVar, g: brickDark.1 + bVar, b: brickDark.2, a: 0.35)
            }
        }

        let fpLeft = 24, fpRight = 104, fpTop = 32, fpBottom = 96
        grid.fillRect(x: fpLeft, y: fpTop, w: fpRight - fpLeft, h: fpBottom - fpTop, r: brickMid.0, g: brickMid.1, b: brickMid.2)
        for r in 0..<16 {
            let by = fpTop + r * 4
            guard by < fpBottom else { break }
            let offset = (r % 2 == 0) ? fpLeft : fpLeft + 4
            grid.fillRect(x: fpLeft, y: by, w: fpRight - fpLeft, h: 1, r: mortar.0, g: mortar.1, b: mortar.2, a: 0.8)
            var bx = offset
            while bx < fpRight {
                grid.fillRect(x: bx, y: by + 1, w: 1, h: 3, r: mortar.0, g: mortar.1, b: mortar.2, a: 0.8)
                let bVar = Double((bx * 3 + r * 5) % 4) * 0.03
                grid.fillRect(x: bx + 1, y: by + 1, w: 7, h: 3, r: brickLight.0 + bVar, g: brickLight.1 + bVar, b: brickLight.2, a: 0.4)
                bx += 8
            }
        }

        grid.fillRect(x: fpLeft - 6, y: fpTop - 6, w: (fpRight - fpLeft) + 12, h: 3, r: woodLight.0, g: woodLight.1, b: woodLight.2)
        grid.fillRect(x: fpLeft - 6, y: fpTop - 6, w: (fpRight - fpLeft) + 12, h: 1, r: woodHighlight.0, g: woodHighlight.1, b: woodHighlight.2)
        grid.fillRect(x: fpLeft - 4, y: fpTop - 3, w: (fpRight - fpLeft) + 8, h: 3, r: woodDark.0, g: woodDark.1, b: woodDark.2)

        grid.fillRect(x: fpLeft - 1, y: fpTop - 11, w: 10, h: 2, r: 0.65, g: 0.20, b: 0.20)
        grid.fillRect(x: fpLeft, y: fpTop - 9, w: 9, h: 2, r: 0.20, g: 0.45, b: 0.35)
        grid.fillRect(x: fpLeft - 2, y: fpTop - 7, w: 11, h: 2, r: 0.22, g: 0.32, b: 0.55)
        grid.fillRect(x: fpRight - 10, y: fpTop - 8, w: 6, h: 1, r: 0.85, g: 0.70, b: 0.25)
        grid.fillRect(x: fpRight - 8, y: fpTop - 14, w: 2, h: 6, r: 0.92, g: 0.90, b: 0.82)
        grid.fillRect(x: fpRight - 8, y: fpTop - 16, w: 2, h: 2, r: 1.0, g: 0.8, b: 0.2)
        grid.blend(fpRight - 7, fpTop - 17, 1.0, 0.95, 0.6, 0.8)

        let hearthLeft = 40, hearthRight = 88, hearthTop = 46, hearthBottom = 94
        for y in hearthTop..<hearthBottom {
            for x in hearthLeft..<hearthRight {
                if y < hearthTop + 6 {
                    let arch = Double(abs(x - 64)) / 24.0
                    if (arch > 0.95 && y < hearthTop + 3) || (arch > 0.80 && y < hearthTop + 2) || (arch > 0.60 && y < hearthTop + 1) {
                        continue
                    }
                }
                grid.setDirect(x, y, r: hearthBack.0, g: hearthBack.1, b: hearthBack.2)
            }
        }
        for x in (hearthLeft - 2)...(hearthRight + 1) { grid.setDirect(x, hearthTop - 1, r: 0.15, g: 0.12, b: 0.14) }
        for y in hearthTop..<hearthBottom {
            grid.fillRect(x: hearthLeft - 2, y: y, w: 2, h: 1, r: 0.15, g: 0.12, b: 0.14)
            grid.fillRect(x: hearthRight, y: y, w: 2, h: 1, r: 0.15, g: 0.12, b: 0.14)
        }

        grid.fillRect(x: 46, y: 88, w: 36, h: 2, r: 0.12, g: 0.10, b: 0.11)
        for gx in stride(from: 48, through: 80, by: 6) {
            grid.fillRect(x: gx, y: 86, w: 2, h: 5, r: 0.15, g: 0.13, b: 0.14)
        }
        grid.fillRect(x: 48, y: 83, w: 32, h: 4, r: 0.28, g: 0.15, b: 0.08)
        grid.fillRect(x: 52, y: 81, w: 24, h: 3, r: 0.35, g: 0.18, b: 0.10)
        grid.fillRect(x: 54, y: 84, w: 20, h: 1, r: emberDark.0, g: emberDark.1, b: emberDark.2, a: 0.8)

        for ex in stride(from: 50, through: 78, by: 2) {
            grid.blend(ex, 85, 1.0, 0.3, 0.05, 0.9)
            grid.blend(ex, 86, 1.0, 0.7, 0.1, 0.9)
        }

        for (fx, fy, fw, fh) in [(56, 70, 16, 12), (52, 73, 24, 9), (60, 64, 8, 8), (58, 60, 6, 6), (62, 57, 4, 5), (54, 68, 7, 7), (67, 67, 8, 8), (51, 75, 6, 6), (71, 74, 6, 6)] {
            grid.fillRect(x: fx, y: fy, w: fw, h: fh, r: fireRed.0, g: fireRed.1, b: fireRed.2, a: 0.95)
        }
        for (fx, fy, fw, fh) in [(55, 73, 18, 9), (58, 66, 12, 8), (60, 61, 7, 6), (61, 58, 4, 4), (56, 70, 6, 5), (65, 69, 7, 5)] {
            grid.fillRect(x: fx, y: fy, w: fw, h: fh, r: fireOrange.0, g: fireOrange.1, b: fireOrange.2, a: 0.98)
        }
        for (fx, fy, fw, fh) in [(58, 75, 12, 7), (61, 68, 7, 7), (62, 63, 4, 6), (60, 77, 8, 4)] {
            grid.fillRect(x: fx, y: fy, w: fw, h: fh, r: fireYellow.0, g: fireYellow.1, b: fireYellow.2)
        }
        grid.fillRect(x: 62, y: 72, w: 4, h: 6, r: fireCore.0, g: fireCore.1, b: fireCore.2)
        grid.fillRect(x: 63, y: 66, w: 3, h: 4, r: fireCore.0, g: fireCore.1, b: fireCore.2)
        for (sx, sy) in [(61, 52), (64, 49), (58, 54), (66, 44), (60, 42), (63, 38)] {
            grid.setDirect(sx, sy, r: 1.0, g: 0.85, b: 0.3, a: 0.9)
        }

        for y in (hearthTop - 6)...min(gh - 1, hearthBottom + 12) {
            for x in (hearthLeft - 10)...(hearthRight + 10) {
                let dist = sqrt(Double((x - 64) * (x - 64) + (y - 74) * (y - 74)))
                if dist < 42 {
                    grid.blend(x, y, fireOrange.0, fireOrange.1 * 0.7, 0.05, (1.0 - dist / 42.0) * 0.35)
                }
            }
        }

        grid.fillRect(x: 0, y: fpBottom, w: gw, h: gh - fpBottom, r: woodDark.0, g: woodDark.1, b: woodDark.2)
        for py in fpBottom..<gh where py % 7 == 0 {
            grid.fillRect(x: 0, y: py, w: gw, h: 1, r: 0.12, g: 0.06, b: 0.03, a: 0.8)
        }
        grid.fillRect(x: 28, y: fpBottom - 2, w: 72, h: 6, r: 0.28, g: 0.20, b: 0.18)
        grid.fillRect(x: 28, y: fpBottom - 2, w: 72, h: 1, r: 0.45, g: 0.32, b: 0.28)

        let bookX = 36, bookW = 56, bookY = 96, bookH = 22
        for sy in (bookY + bookH - 2)...(bookY + bookH + 4) {
            for sx in (bookX - 4)...(bookX + bookW + 4) { grid.blend(sx, sy, 0.02, 0.01, 0.02, 0.6) }
        }
        grid.fillRect(x: bookX - 2, y: bookY + 2, w: bookW + 4, h: bookH - 1, r: coverBlue.0, g: coverBlue.1, b: coverBlue.2)
        grid.fillRect(x: bookX - 2, y: bookY + bookH - 2, w: 4, h: 3, r: coverGold.0, g: coverGold.1, b: coverGold.2)
        grid.fillRect(x: bookX + bookW - 2, y: bookY + bookH - 2, w: 4, h: 3, r: coverGold.0, g: coverGold.1, b: coverGold.2)

        for px in bookX...(bookX + bookW) {
            let isSpine = px == 63 || px == 64 || px == 65
            let curveY = Int((sin((abs(Double(px - 64)) / 28.0) * .pi * 0.5) * 3.5).rounded())
            let topY = bookY + 5 - curveY
            let botY = bookY + bookH - 3
            if isSpine {
                grid.fillRect(x: px, y: topY + 2, w: 1, h: botY - topY - 1, r: pageShadow.0 * 0.7, g: pageShadow.1 * 0.7, b: pageShadow.2 * 0.7)
            } else {
                for py in topY...botY {
                    let warm = max(0.0, 1.0 - Double(py - topY) / 12.0) * 0.2
                    grid.setDirect(px, py, r: min(1.0, pageParchment.0 + warm), g: min(1.0, pageParchment.1 + warm * 0.7), b: pageParchment.2)
                }
                grid.blend(px, topY, 1.0, 0.92, 0.65, 0.95)
                grid.fillRect(x: px, y: botY, w: 1, h: 2, r: pageShadow.0, g: pageShadow.1, b: pageShadow.2)
            }
        }
        for line in 0..<5 {
            let ly = bookY + 8 + line * 2
            for tx in 41...60 where (tx + line * 3) % 5 != 0 { grid.blend(tx, ly, textInk.0, textInk.1, textInk.2, 0.65) }
            for tx in 68...87 where (tx + line * 7) % 6 != 0 { grid.blend(tx, ly, textInk.0, textInk.1, textInk.2, 0.65) }
        }
        grid.fillRect(x: 63, y: bookY + 12, w: 2, h: 9, r: 0.85, g: 0.15, b: 0.18)
        grid.fillRect(x: 64, y: bookY + 21, w: 2, h: 3, r: 0.85, g: 0.15, b: 0.18)
        grid.fillRect(x: 64, y: bookY + 23, w: 2, h: 1, r: coverGold.0, g: coverGold.1, b: coverGold.2)

        return makeSquircle(size: size, rimDark: false) { ctx, rect in
            guard let cg = grid.makeCGImage() else { return }
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: rect)
            let glowGradient = NSGradient(
                colors: [
                    NSColor(calibratedRed: 1.0, green: 0.5, blue: 0.1, alpha: 0.08),
                    NSColor.clear,
                    NSColor.black.withAlphaComponent(0.35),
                ],
                atLocations: [0.0, 0.65, 1.0],
                colorSpace: .sRGB
            )
            glowGradient?.draw(in: rect, relativeCenterPosition: NSPoint(x: 0, y: -0.1))
        }
    }
}
