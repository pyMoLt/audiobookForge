import Foundation
import PDFKit

/// Extracts text from a single PDF page in visual reading order, handling:
/// - Full-width spanning headers, titles, abstracts, figures, and footers
///   positioned above, between, or below multi-column regions;
/// - Two-column academic papers (emitting the left column in full before the
///   right column instead of interleaving lines by height);
/// - Two-column tabular/glossary blocks where short paired left/right cells
///   share the same baseline (emitted row-by-row as "Left — Right" rather than
///   splitting every key away from its explanation).
enum PDFColumnTextExtractor {
    struct Line: Sendable {
        let text: String
        let bounds: CGRect
        /// True when this line is the last line of a paragraph (as opposed
        /// to a mid-paragraph line-wrap). Used to join lines with a real
        /// paragraph break ("\n\n") instead of a bare newline, which matters
        /// downstream for clean chapter and summarization boundaries.
        var endsParagraph: Bool = false
    }

    static func extractText(from page: PDFPage) -> String {
        joinedText(orderedLines(on: page))
    }

    static func joinedText(_ lines: [Line]) -> String {
        var result = ""
        for (index, line) in lines.enumerated() {
            let isLast = index == lines.count - 1
            if !isLast, let joined = dehyphenatedJoin(line.text, next: lines[index + 1].text) {
                result += joined
                continue
            }
            result += line.text
            if !isLast {
                result += line.endsParagraph ? "\n\n" : "\n"
            }
        }
        return result
    }

    private static let keepHyphenBefore: Set<String> = ["und", "oder", "bzw", "sowie", "bis", "and", "or", "to"]

    /// Line-end hyphenation: "Dif-" + "ferenzierung" → "Differenzierung",
    /// "DNA-" + "Fehler" → "DNA-Fehler" (capitalized continuation = real
    /// compound hyphen), "Ein-" + "und Ausgang" stays "Ein- und".
    static func dehyphenatedJoin(_ text: String, next: String) -> String? {
        var line = text
        if line.hasSuffix("\u{00AD}") { return String(line.dropLast()) }
        guard line.count >= 3, line.hasSuffix("-") || line.hasSuffix("‐") else { return nil }
        let beforeHyphen = line.dropLast().last
        guard let beforeHyphen, beforeHyphen.isLetter else { return nil }
        let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
        guard let nextFirst = nextTrimmed.first, nextFirst.isLetter else { return nil }
        let nextWord = nextTrimmed.split(separator: " ").first.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""
        if keepHyphenBefore.contains(nextWord) { return line + " " }
        if nextFirst.isUppercase { return line }
        line.removeLast()
        return line
    }

    /// Same reading-order logic as `extractText`, exposing individual lines
    /// with bounds so outline destinations on the same page can be resolved.
    static func orderedLines(on page: PDFPage) -> [Line] {
        let lines = lineSelections(on: page)
        guard !lines.isEmpty else {
            guard let fallback = page.string, !fallback.isEmpty else { return [] }
            return fallback.components(separatedBy: "\n").map { Line(text: $0, bounds: .zero, endsParagraph: true) }
        }
        return orderLines(lines, pageBounds: page.bounds(for: .mediaBox))
    }

    /// Pure geometry-based reading-order pass (directly unit-testable without PDFPage).
    /// Isolates full-width spanning bands (titles, abstracts, wide captions/tables)
    /// before checking each vertical region between them for a two-column split or
    /// a paired two-column table/glossary layout.
    static func orderLines(_ lines: [Line], pageBounds: CGRect) -> [Line] {
        guard !lines.isEmpty else { return [] }
        guard pageBounds.width > 0 else { return markParagraphEnds(sortedTopToBottom(lines)) }

        // Separate lines that span across both margins (e.g. Page 1 title,
        // authors, full-width abstract, wide figure caption or footer). Leaving
        // them mixed into column clustering drags leftMax/rightMin toward pageMid
        // and collapses the gutter gap to zero. Right-column cells in asymmetric
        // tables (starting near the middle of the page) stay non-spanning.
        let spanThreshold = pageBounds.width * 0.56
        let leftMarginZone = pageBounds.minX + pageBounds.width * 0.28
        let rightMarginZone = pageBounds.maxX - pageBounds.width * 0.28
        let sortedAll = sortedTopToBottom(lines)

        func isSpanning(_ line: Line) -> Bool {
            line.bounds.width >= spanThreshold
                || (line.bounds.minX < leftMarginZone && line.bounds.maxX > rightMarginZone)
        }

        let narrowLines = sortedAll.filter { !isSpanning($0) }
        let spanningLines = sortedAll.filter(isSpanning)

        // Check for either symmetric two-column prose or an asymmetric paired
        // two-column glossary/key-value table across the narrow lines.
        let hasTwoColumns = twoColumnSplit(lines: narrowLines, pageBounds: pageBounds) != nil
        let hasPairedTable = pairedTabularRegion(narrowLines, pageBounds: pageBounds) != nil
        guard hasTwoColumns || hasPairedTable else {
            return markParagraphEnds(sortedAll)
        }

        // No spanning bands at all: order the full page directly.
        if spanningLines.isEmpty {
            return orderNarrowRegion(narrowLines, pageBounds: pageBounds)
        }

        // Partition the page vertically at spanning bands so an abstract above
        // two columns reads first, then left column, then right column, then
        // any full-width figure caption or footer below.
        var ordered: [Line] = []
        var pendingNarrow: [Line] = []

        func flushNarrow() {
            guard !pendingNarrow.isEmpty else { return }
            ordered.append(contentsOf: orderNarrowRegion(pendingNarrow, pageBounds: pageBounds))
            pendingNarrow.removeAll()
        }

        for line in sortedAll {
            if isSpanning(line) {
                flushNarrow()
                var spanLine = line
                spanLine.endsParagraph = true
                ordered.append(spanLine)
            } else {
                pendingNarrow.append(line)
            }
        }
        flushNarrow()

        return ordered
    }

    private static func orderNarrowRegion(_ lines: [Line], pageBounds: CGRect) -> [Line] {
        if let tabular = pairedTabularRegion(lines, pageBounds: pageBounds) {
            return tabular
        }
        if let split = twoColumnSplit(lines: lines, pageBounds: pageBounds, minLineCount: 4) {
            return markParagraphEnds(sortedTopToBottom(split.left))
                + markParagraphEnds(sortedTopToBottom(split.right))
        }
        return markParagraphEnds(sortedTopToBottom(lines))
    }

    /// Detects two-column glossary / key-value tables (both symmetric and
    /// asymmetric, e.g. narrow abbreviation column on the left and explanation
    /// column on the right) where pairs share a baseline separated by a clear
    /// horizontal gap, while strictly rejecting regular two-column prose.
    static func pairedTabularRegion(_ lines: [Line], pageBounds: CGRect) -> [Line]? {
        guard lines.count >= 6, pageBounds.width > 0 else { return nil }

        let heights = lines.map(\.bounds.height).filter { $0 > 0 }.sorted()
        let lineHeight = heights.isEmpty ? 12.0 : heights[heights.count / 2]
        let yTolerance = max(lineHeight * 0.65, 5.0)
        let minHorizontalGap = pageBounds.width * 0.04

        // Group lines sharing the same baseline into visual rows.
        let sorted = sortedTopToBottom(lines)
        var rows: [[Line]] = []
        for line in sorted {
            if let lastRow = rows.last,
               let anchorY = lastRow.first?.bounds.midY,
               abs(line.bounds.midY - anchorY) <= yTolerance {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }

        var leftCells: [Line] = []
        var rightCells: [Line] = []
        var combinedRows: [(midY: CGFloat, line: Line)] = []

        for row in rows {
            let xSorted = row.sorted { $0.bounds.minX < $1.bounds.minX }
            if xSorted.count == 2 {
                let l = xSorted[0]
                let r = xSorted[1]
                if r.bounds.minX - l.bounds.maxX >= minHorizontalGap {
                    leftCells.append(l)
                    rightCells.append(r)
                    let sep = l.text.hasSuffix(":") ? " " : " — "
                    let merged = Line(text: "\(l.text)\(sep)\(r.text)", bounds: l.bounds.union(r.bounds), endsParagraph: true)
                    combinedRows.append((l.bounds.midY, merged))
                    continue
                }
            }
            for item in xSorted {
                var solo = item
                solo.endsParagraph = true
                combinedRows.append((solo.bounds.midY, solo))
            }
        }

        guard leftCells.count >= 3 else { return nil }
        let pairedLineFraction = Double(leftCells.count * 2) / Double(lines.count)
        guard pairedLineFraction >= 0.72 else { return nil }

        // Tabular keys on the left are compact labels/abbreviations/terms, NOT
        // prose sentences. Reject two-column body text that happens to sit on
        // the same baseline grid.
        let avgLeftChars = Double(leftCells.reduce(0) { $0 + $1.text.count }) / Double(leftCells.count)
        let avgLeftWords = Double(leftCells.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }) / Double(leftCells.count)
        let avgRightChars = Double(rightCells.reduce(0) { $0 + $1.text.count }) / Double(rightCells.count)
        let avgLeftWidth = leftCells.reduce(CGFloat(0)) { $0 + $1.bounds.width } / CGFloat(leftCells.count)

        let leftSentenceEndings = leftCells.filter { line in
            let t = line.text.trimmingCharacters(in: .whitespaces)
            return t.hasSuffix(".") || t.hasSuffix("!") || t.hasSuffix("?")
        }.count
        let rightSentenceEndings = rightCells.filter { line in
            let t = line.text.trimmingCharacters(in: .whitespaces)
            return t.hasSuffix(".") || t.hasSuffix("!") || t.hasSuffix("?")
        }.count

        guard avgLeftChars <= 22,
              avgLeftWords <= 3.0,
              avgRightChars <= 58,
              avgLeftWidth < pageBounds.width * 0.32,
              Double(leftSentenceEndings) / Double(leftCells.count) < 0.25,
              Double(rightSentenceEndings) / Double(rightCells.count) < 0.35 else {
            return nil
        }

        return combinedRows.sorted { $0.midY > $1.midY }.map(\.line)
    }

    /// Marks lines noticeably shorter than the typical column width as ending a
    /// paragraph so downstream splitters find true paragraph boundaries.
    private static func markParagraphEnds(_ lines: [Line], typicalWidthOverride: CGFloat? = nil) -> [Line] {
        guard !lines.isEmpty else { return [] }
        let widths = lines.map { $0.bounds.width }.sorted()
        let typicalWidth = typicalWidthOverride ?? widths[Int(Double(widths.count - 1) * 0.85)]
        guard typicalWidth > 0 else { return lines }

        return lines.enumerated().map { index, line in
            var line = line
            let isLast = index == lines.count - 1
            line.endsParagraph = isLast || line.bounds.width < typicalWidth * 0.82
            return line
        }
    }

    private static func lineSelections(on page: PDFPage) -> [Line] {
        guard let pageSelection = page.selection(for: page.bounds(for: .mediaBox)) else { return [] }
        let lineSelections = pageSelection.selectionsByLine()
        return lineSelections.compactMap { selection -> Line? in
            guard let raw = selection.string?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
            let text = PDFTextbookCleaner.normalizeLineText(raw)
            let bounds = selection.bounds(for: page)
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            return Line(text: text, bounds: bounds)
        }
    }

    private static func sortedTopToBottom(_ lines: [Line]) -> [Line] {
        lines.sorted { $0.bounds.midY > $1.bounds.midY }
    }

    private struct ColumnSplit {
        let left: [Line]
        let right: [Line]
    }

    /// 1D two-cluster split on horizontal edges / midpoints. Checks actual
    /// horizontal gutter clearance between left-column maxX and right-column minX
    /// (falling back to midpoint separation) so narrow academic gutters (≥ 3.5 %
    /// of page width) are recognized cleanly without false positives on single-column pages.
    private static func twoColumnSplit(lines: [Line], pageBounds: CGRect, minLineCount: Int = 8) -> ColumnSplit? {
        guard lines.count >= minLineCount, pageBounds.width > 0 else { return nil }

        let pageMid = pageBounds.midX
        let left = lines.filter { $0.bounds.midX < pageMid }
        let right = lines.filter { $0.bounds.midX >= pageMid }

        let minClusterFraction = 0.22
        guard Double(left.count) >= Double(lines.count) * minClusterFraction,
              Double(right.count) >= Double(lines.count) * minClusterFraction else {
            return nil
        }

        // Verify left and right lines don't heavily overlap across the gutter.
        let leftRightEdges = left.map(\.bounds.maxX).sorted()
        let rightLeftEdges = right.map(\.bounds.minX).sorted()
        let leftP90 = leftRightEdges[Int(Double(leftRightEdges.count - 1) * 0.90)]
        let rightP10 = rightLeftEdges[Int(Double(rightLeftEdges.count - 1) * 0.10)]
        let gutterGap = rightP10 - leftP90

        let leftMidMax = left.map(\.bounds.midX).max() ?? 0
        let rightMidMin = right.map(\.bounds.midX).min() ?? 0
        let midpointGap = rightMidMin - leftMidMax

        // Either a clean physical gutter between columns, or well-separated midpoints
        // (matching narrow academic layouts).
        let hasCleanGutter = gutterGap >= pageBounds.width * 0.012
        let hasWideMidpointGap = midpointGap >= pageBounds.width * 0.04 && gutterGap >= -pageBounds.width * 0.02
        guard hasCleanGutter || hasWideMidpointGap else { return nil }

        return ColumnSplit(left: left, right: right)
    }
}
