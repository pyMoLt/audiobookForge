import Foundation

extension PixelKit {
    /// Height of a paper slip (note, "+N" counter).
    static let slipHeight = 9

    /// A book lying on the librarian's desk, spine towards us, title along
    /// the spine; the suggestion note is a paper slip tucked into its end,
    /// lying flat like the book. Size in art pixels.
    static func deskBook(title: String, rgb: (Double, Double, Double), note: String?, length: Int, thickness: Int) -> Layer {
        let noteText = note.map { fit($0, maxWidth: 62) }
        let noteWidth = noteText.map { textWidth($0) + 6 } ?? 0
        let tuck = 6
        let w = length + max(0, noteWidth - tuck)
        let l = Layer(w, thickness)
        let base = C(rgb.0, rgb.1, rgb.2)
        let dark = base.times(0.35), shade = base.times(0.72), light = base.mix(C(1, 1, 1), 0.25)
        let luminance = 0.3 * rgb.0 + 0.59 * rgb.1 + 0.11 * rgb.2
        let ink = luminance > 0.62 ? C(0x2a1a10) : C(0xf6ecd0)
        let gold = C(0xdcb456), goldDark = C(0x9a7a2e)
        // the spine
        rect(l, 0, 0, length - 1, thickness - 1) { x, y in
            if x == 0 || y == 0 || x == length - 1 || y == thickness - 1 { return dark }
            if y == 1 { return light }
            if y == thickness - 2 { return shade }
            if x == 1 { return shade }
            return base
        }
        // gold bands near both ends
        for bx in [4, length - 7] {
            rect(l, bx, 1, bx + 1, thickness - 2) { x, _ in x == bx ? gold : goldDark }
        }
        // the title, centred between the bands
        let titleArea = length - 18
        let shown = fit(title, maxWidth: titleArea)
        drawText(l, shown, x: 9 + max(0, (titleArea - textWidth(shown)) / 2), y: (thickness - 5) / 2, ink)
        // the note slip, tucked into the right end
        if let noteText {
            let x0 = length - tuck, y0 = max(1, (thickness - slipHeight) / 2)
            slip(l, noteText, x: x0, y: y0, width: noteWidth)
        }
        return l
    }

    /// A pale yellow paper slip with pixel text.
    static func slip(_ l: Layer, _ text: String, x: Int, y: Int, width: Int) {
        let paper = C(0xf6e27a), edge = C(0xb89a3a), ink = C(0x4a3010)
        rect(l, x, y, x + width - 1, y + slipHeight - 1) { px, py in
            (px == x || py == y || px == x + width - 1 || py == y + slipHeight - 1) ? edge : paper
        }
        drawText(l, text, x: x + 3, y: y + 2, ink)
    }

    /// A standalone slip, e.g. "+3 MORE".
    static func slipImage(_ text: String) -> Layer {
        let shown = fit(text, maxWidth: 60)
        let width = textWidth(shown) + 6
        let l = Layer(width, slipHeight)
        slip(l, shown, x: 0, y: 0, width: width)
        return l
    }
}
