import Foundation

extension PixelKit {
    /// A 5-pixel-high capital font (3 wide, M and W 5 wide): readable pixel
    /// lettering on spines, notes and signs. Lower case is set in capitals,
    /// accents are dropped (Ä → A), "&" becomes "+".
    static let font: [Character: [String]] = [
        "A": [".X.", "X.X", "XXX", "X.X", "X.X"], "B": ["XX.", "X.X", "XX.", "X.X", "XX."],
        "C": [".XX", "X..", "X..", "X..", ".XX"], "D": ["XX.", "X.X", "X.X", "X.X", "XX."],
        "E": ["XXX", "X..", "XX.", "X..", "XXX"], "F": ["XXX", "X..", "XX.", "X..", "X.."],
        "G": [".XX", "X..", "X.X", "X.X", ".XX"], "H": ["X.X", "X.X", "XXX", "X.X", "X.X"],
        "I": ["XXX", ".X.", ".X.", ".X.", "XXX"], "J": ["..X", "..X", "..X", "X.X", ".X."],
        "K": ["X.X", "X.X", "XX.", "X.X", "X.X"], "L": ["X..", "X..", "X..", "X..", "XXX"],
        "M": ["X...X", "XX.XX", "X.X.X", "X...X", "X...X"], "N": ["XX.", "X.X", "X.X", "X.X", "X.X"],
        "O": [".X.", "X.X", "X.X", "X.X", ".X."], "P": ["XX.", "X.X", "XX.", "X..", "X.."],
        "Q": [".X.", "X.X", "X.X", "XX.", ".XX"], "R": ["XX.", "X.X", "XX.", "X.X", "X.X"],
        "S": [".XX", "X..", ".X.", "..X", "XX."], "T": ["XXX", ".X.", ".X.", ".X.", ".X."],
        "U": ["X.X", "X.X", "X.X", "X.X", "XXX"], "V": ["X.X", "X.X", "X.X", "X.X", ".X."],
        "W": ["X...X", "X...X", "X.X.X", "XX.XX", "X...X"], "X": ["X.X", "X.X", ".X.", "X.X", "X.X"],
        "Y": ["X.X", "X.X", ".X.", ".X.", ".X."], "Z": ["XXX", "..X", ".X.", "X..", "XXX"],
        "0": ["XXX", "X.X", "X.X", "X.X", "XXX"], "1": [".X.", "XX.", ".X.", ".X.", "XXX"],
        "2": ["XX.", "..X", ".X.", "X..", "XXX"], "3": ["XX.", "..X", ".X.", "..X", "XX."],
        "4": ["X.X", "X.X", "XXX", "..X", "..X"], "5": ["XXX", "X..", "XX.", "..X", "XX."],
        "6": [".XX", "X..", "XXX", "X.X", "XXX"], "7": ["XXX", "..X", ".X.", ".X.", ".X."],
        "8": ["XXX", "X.X", "XXX", "X.X", "XXX"], "9": ["XXX", "X.X", "XXX", "..X", "XX."],
        "&": [".X.", "X.X", ".X.", "X.X", ".XX"], ".": ["...", "...", "...", "...", ".X."],
        ",": ["...", "...", "...", ".X.", "X.."], "-": ["...", "...", "XXX", "...", "..."],
        "+": ["...", ".X.", "XXX", ".X.", "..."], "'": [".X.", ".X.", "...", "...", "..."],
        ":": ["...", ".X.", "...", ".X.", "..."], "?": ["XX.", "..X", ".X.", "...", ".X."],
        "!": [".X.", ".X.", ".X.", "...", ".X."], "/": ["..X", "..X", ".X.", "X..", "X.."],
        "(": [".X.", "X..", "X..", "X..", ".X."], ")": [".X.", "..X", "..X", "..X", ".X."],
        " ": ["...", "...", "...", "...", "..."],
    ]

    /// Text as the font can set it: capitals, no accents, unknown signs dropped.
    static func pixelString(_ text: String) -> String {
        let folded = text.replacingOccurrences(of: "ß", with: "ss").replacingOccurrences(of: "…", with: "..").replacingOccurrences(of: "&", with: "+")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).uppercased()
        return String(folded.filter { font[$0] != nil })
    }

    static func advance(_ ch: Character) -> Int { (font[ch]?.first?.count ?? 3) + 1 }

    /// Width in pixels (glyphs plus one-pixel gaps).
    static func textWidth(_ text: String) -> Int { max(0, pixelString(text).reduce(0) { $0 + advance($1) } - 1) }

    /// `text` cut to at most `maxWidth` pixels, ending in ".." when cut.
    static func fit(_ text: String, maxWidth: Int) -> String {
        let s = pixelString(text).trimmingCharacters(in: .whitespaces)
        guard textWidth(s) > maxWidth else { return s }
        var kept = ""
        for ch in s {
            guard textWidth(kept + String(ch) + "..") <= maxWidth else { break }
            kept.append(ch)
        }
        return kept.trimmingCharacters(in: .whitespaces) + ".."
    }

    static func drawText(_ l: Layer, _ text: String, x: Int, y: Int, _ c: C) {
        var cx = x
        for ch in pixelString(text) {
            if let g = font[ch] {
                for (row, line) in g.enumerated() { for (col, p) in line.enumerated() where p == "X" { l[cx + col, y + row] = c } }
            }
            cx += advance(ch)
        }
    }
}
