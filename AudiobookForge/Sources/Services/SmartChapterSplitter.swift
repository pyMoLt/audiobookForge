import Foundation

/// Pure, testable logic for detecting subheadings inside a chapter, splitting
/// chapters cleanly along semantic boundaries (2/3/N parts or all subheadings),
/// inferring Oberkapitel groups from chapter numbering, and editing chapter
/// boundaries/merges/reorders inside the graphical chapter editor.
enum SmartChapterSplitter {
    struct DetectedSubheading: Equatable, Sendable {
        let paragraphIndex: Int
        let title: String
        let score: Int
    }

    struct EditableChapter: Identifiable, Equatable, Sendable {
        var id: UUID = UUID()
        var title: String
        var groupTitle: String?
        var paragraphs: [String]
        var colorIndex: Int
        var includeInNarration: Bool? = nil
        var matterKind: ChapterMatterKind? = nil

        var joinedText: String {
            paragraphs.joined(separator: "\n\n")
        }

        var characterCount: Int {
            paragraphs.reduce(0) { $0 + $1.count }
        }
    }

    /// Splits chapter text into clean non-empty paragraphs.
    static func paragraphs(of text: String) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var blocks = normalized
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if blocks.count <= 1, normalized.contains("\n") {
            let lines = normalized
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if lines.count > 1 { blocks = lines }
        }
        return blocks
    }

    /// Detects likely subheadings inside `paragraphs` (skipping index 0, which
    /// already starts the chapter). Returns candidates ordered by paragraphIndex.
    static func detectSubheadings(in paragraphs: [String]) -> [DetectedSubheading] {
        guard paragraphs.count >= 2 else { return [] }
        var results: [DetectedSubheading] = []
        var seenIndices: Set<Int> = []

        let markdownRegex = try? NSRegularExpression(pattern: #"^#{1,4}\s+(.+)$"#)
        let numberedRegex = try? NSRegularExpression(pattern: #"^(?:\d+(?:\.\d+)+|[IVXLCDM]+\.|[A-Z]\.)\s+\S.+$"#)
        let keywordRegex = try? NSRegularExpression(
            pattern: #"^(?:Kapitel|Abschnitt|Teil|Exkurs|Zusammenfassung|Fazit|Therapie|Diagnostik|Ätiologie|Pathogenese|Klinik|Prognose|Definition|Grundlagen|Einleitung|Überblick|Chapter|Section|Part|Summary|Discussion|Results|Methods|Introduction|Background|Conclusion)\b"#,
            options: [.caseInsensitive]
        )
        let dividerRegex = try? NSRegularExpression(pattern: #"^[-–—*•=]{3,}$"#)

        for idx in 1..<paragraphs.count {
            let p = paragraphs[idx]
            let firstLine = p.components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces) ?? p
            let range = NSRange(p.startIndex..., in: p)

            // Explicit visual divider line -> marks the following paragraph as a new section.
            if dividerRegex?.firstMatch(in: p, range: range) != nil,
               idx + 1 < paragraphs.count,
               !seenIndices.contains(idx + 1) {
                let nextTitle = ChapterHeadingHeuristic.titleFromFirstWords(paragraphs[idx + 1])
                seenIndices.insert(idx + 1)
                results.append(DetectedSubheading(paragraphIndex: idx + 1, title: nextTitle, score: 72))
                continue
            }

            if seenIndices.contains(idx) { continue }

            // 1. Markdown heading (`## Heading`)
            if let match = markdownRegex?.firstMatch(in: firstLine, range: NSRange(firstLine.startIndex..., in: firstLine)),
               let titleRange = Range(match.range(at: 1), in: firstLine) {
                let title = String(firstLine[titleRange]).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty {
                    seenIndices.insert(idx)
                    results.append(DetectedSubheading(paragraphIndex: idx, title: title, score: 100))
                    continue
                }
            }

            // Skip multi-line body paragraphs for plain heading heuristics
            let isSingleLine = !p.contains("\n")
            guard isSingleLine, p.count >= 4, p.count <= 110 else { continue }

            // 2. Numbered subheading (`1.2.3 Therapie`, `A. Grundlagen`, `II. Verlauf`)
            if numberedRegex?.firstMatch(in: p, range: range) != nil,
               !endsWithSentencePunctuation(p) {
                seenIndices.insert(idx)
                results.append(DetectedSubheading(paragraphIndex: idx, title: p, score: 90))
                continue
            }

            // 3. Domain/structure keyword heading
            if keywordRegex?.firstMatch(in: p, range: range) != nil,
               p.count <= 95,
               !endsWithSentencePunctuation(p) {
                seenIndices.insert(idx)
                results.append(DetectedSubheading(paragraphIndex: idx, title: p, score: 85))
                continue
            }

            // 4. Short standalone heading followed by longer prose
            let words = p.split(whereSeparator: \.isWhitespace)
            let nextIsProse = idx + 1 < paragraphs.count && paragraphs[idx + 1].count >= 90
            let startsAppropriately = p.first.map { $0.isUppercase || $0.isNumber } ?? false
            if p.count <= 80, words.count <= 10, startsAppropriately, nextIsProse, !endsWithSentencePunctuation(p) {
                seenIndices.insert(idx)
                results.append(DetectedSubheading(paragraphIndex: idx, title: p, score: 65))
            }
        }

        return results.sorted { $0.paragraphIndex < $1.paragraphIndex }
    }

    private static func endsWithSentencePunctuation(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return false }
        return [".", "!", "?", ",", ";", "–", "—", "-"].contains(last)
    }

    /// Splits `chapter` into `parts` clean chapters, preferring detected
    /// subheadings inside ±25 % of each ideal cut point and falling back to
    /// the nearest paragraph boundary.
    static func split(chapter: Chapter, into parts: Int) -> [Chapter] {
        let blocks = paragraphs(of: chapter.cleanedText)
        let targetParts = min(max(parts, 1), blocks.count)
        guard targetParts >= 2 else { return [chapter] }

        let subheadings = detectSubheadings(in: blocks)
        let subheadingByIndex = Dictionary(uniqueKeysWithValues: subheadings.map { ($0.paragraphIndex, $0) })

        // Cumulative character count BEFORE each paragraph index.
        var prefixChars: [Int] = Array(repeating: 0, count: blocks.count + 1)
        for i in 0..<blocks.count {
            prefixChars[i + 1] = prefixChars[i] + blocks[i].count
        }
        let totalChars = max(prefixChars[blocks.count], 1)
        let idealSegmentChars = Double(totalChars) / Double(targetParts)
        let windowRadius = idealSegmentChars * 0.25

        var splitStarts: [Int] = [0]
        var lastSplit = 0

        for cut in 1..<targetParts {
            let idealChar = Int((idealSegmentChars * Double(cut)).rounded())
            let minIdx = lastSplit + 1
            let maxIdx = blocks.count - (targetParts - cut)
            guard minIdx <= maxIdx else { break }

            // 1. Prefer highest-scored detected subheading within ±25 % window.
            let windowCandidates = subheadings.filter { candidate in
                candidate.paragraphIndex >= minIdx &&
                candidate.paragraphIndex <= maxIdx &&
                Double(abs(prefixChars[candidate.paragraphIndex] - idealChar)) <= windowRadius
            }
            let chosen: Int
            if let bestHeading = windowCandidates.max(by: { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score < rhs.score }
                return abs(prefixChars[lhs.paragraphIndex] - idealChar) > abs(prefixChars[rhs.paragraphIndex] - idealChar)
            }) {
                chosen = bestHeading.paragraphIndex
            } else {
                // 2. Fallback: paragraph boundary closest to ideal character offset.
                chosen = (minIdx...maxIdx).min(by: {
                    abs(prefixChars[$0] - idealChar) < abs(prefixChars[$1] - idealChar)
                }) ?? minIdx
            }

            splitStarts.append(chosen)
            lastSplit = chosen
        }

        let cleanBaseTitle = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [Chapter] = []
        for (partIdx, start) in splitStarts.enumerated() {
            let end = partIdx + 1 < splitStarts.count ? splitStarts[partIdx + 1] : blocks.count
            guard start < end else { continue }
            let slice = Array(blocks[start..<end])
            let text = slice.joined(separator: "\n\n")
            let title: String
            if partIdx == 0 {
                title = cleanBaseTitle
            } else if let detected = subheadingByIndex[start] {
                title = cleanTitle(detected.title)
            } else {
                title = String(format: L("%@ (Teil %d/%d)"), cleanBaseTitle, partIdx + 1, splitStarts.count)
            }
            var newChapter = Chapter(
                title: title,
                groupTitle: chapter.groupTitle,
                rawText: text,
                cleanedText: text,
                order: chapter.order + partIdx
            )
            newChapter.includeInNarration = chapter.includeInNarration
            newChapter.matterKind = chapter.matterKind
            result.append(newChapter)
        }
        return result.isEmpty ? [chapter] : result
    }

    /// Splits a chapter at all detected subheadings while ensuring each
    /// resulting piece has at least `minimumPartCharacters` characters.
    static func splitAtDetectedSubheadings(chapter: Chapter, minimumPartCharacters: Int = 400) -> [Chapter] {
        let blocks = paragraphs(of: chapter.cleanedText)
        let subheadings = detectSubheadings(in: blocks)
        guard !subheadings.isEmpty else { return [chapter] }

        var prefixChars: [Int] = Array(repeating: 0, count: blocks.count + 1)
        for i in 0..<blocks.count {
            prefixChars[i + 1] = prefixChars[i] + blocks[i].count
        }
        let totalChars = prefixChars[blocks.count]

        var splitStarts: [Int] = [0]
        var headingByStart: [Int: String] = [:]
        var lastStart = 0

        for sub in subheadings {
            let beforeChars = prefixChars[sub.paragraphIndex] - prefixChars[lastStart]
            let remainingChars = totalChars - prefixChars[sub.paragraphIndex]
            if beforeChars >= minimumPartCharacters && remainingChars >= minimumPartCharacters {
                splitStarts.append(sub.paragraphIndex)
                headingByStart[sub.paragraphIndex] = cleanTitle(sub.title)
                lastStart = sub.paragraphIndex
            }
        }

        guard splitStarts.count >= 2 else { return [chapter] }
        return splitStarts.enumerated().compactMap { partIdx, start in
            let end = partIdx + 1 < splitStarts.count ? splitStarts[partIdx + 1] : blocks.count
            guard start < end else { return nil }
            let text = blocks[start..<end].joined(separator: "\n\n")
            let title = partIdx == 0 ? chapter.title : (headingByStart[start] ?? ChapterHeadingHeuristic.titleFromFirstWords(blocks[start]))
            var ch = Chapter(
                title: title,
                groupTitle: chapter.groupTitle,
                rawText: text,
                cleanedText: text,
                order: chapter.order + partIdx
            )
            ch.includeInNarration = chapter.includeInNarration
            ch.matterKind = chapter.matterKind
            return ch
        }
    }

    /// Infers Oberkapitel (`groupTitle`) from numbered chapter titles such as
    /// `"1 Grundlagen"`, `"1.1 Aufbau"`, `"1.2 Funktion"`, `"2 Klinik"`, `"2.1 Verlauf"`.
    static func inferGroupsFromNumbering(chapters: [Chapter]) -> [Chapter] {
        guard !chapters.isEmpty else { return chapters }
        var majorNames: [Int: String] = [:]
        var majorCounts: [Int: Int] = [:]

        for chapter in chapters {
            guard let num = ChapterRebundler.parseNumber(from: chapter.title), let major = num.major else { continue }
            majorCounts[major, default: 0] += 1
            if num.parts.count == 1, majorNames[major] == nil {
                majorNames[major] = chapter.title
            }
        }

        return chapters.map { chapter in
            var copy = chapter
            if let num = ChapterRebundler.parseNumber(from: chapter.title),
               let major = num.major,
               (majorCounts[major] ?? 0) >= 2 {
                copy.groupTitle = majorNames[major] ?? String(format: L("Kapitel %d"), major)
            }
            return copy
        }
    }

    // MARK: - Graphical Editor Pure Operations

    static func splitEditable(_ chapters: [EditableChapter], chapterID: UUID, atParagraph index: Int, title: String? = nil) -> [EditableChapter] {
        guard let chIdx = chapters.firstIndex(where: { $0.id == chapterID }) else { return chapters }
        let target = chapters[chIdx]
        guard index > 0, index < target.paragraphs.count else { return chapters }

        let leftParagraphs = Array(target.paragraphs[..<index])
        let rightParagraphs = Array(target.paragraphs[index...])
        let newTitle = title.map(cleanTitle) ?? ChapterHeadingHeuristic.titleFromFirstWords(rightParagraphs[0])

        var updated = chapters
        updated[chIdx].paragraphs = leftParagraphs
        let newChapter = EditableChapter(
            title: newTitle,
            groupTitle: target.groupTitle,
            paragraphs: rightParagraphs,
            colorIndex: (target.colorIndex + 1) % 10,
            includeInNarration: target.includeInNarration,
            matterKind: target.matterKind
        )
        updated.insert(newChapter, at: chIdx + 1)
        return updated
    }

    /// Merges all chapters whose IDs are in `selectedIDs` (preserving book order)
    /// into the first selected chapter.
    static func mergeEditable(_ chapters: [EditableChapter], ids selectedIDs: Set<UUID>) -> (chapters: [EditableChapter], mergedID: UUID?) {
        let indices = chapters.indices.filter { selectedIDs.contains(chapters[$0].id) }
        guard indices.count >= 2, let firstIdx = indices.first else {
            return (chapters, indices.first.map { chapters[$0].id })
        }
        var merged = chapters[firstIdx]
        for idx in indices.dropFirst() {
            merged.paragraphs.append(contentsOf: chapters[idx].paragraphs)
        }
        let idsToRemove = Set(indices.dropFirst().map { chapters[$0].id })
        var updated = chapters
        updated[firstIdx] = merged
        updated.removeAll { idsToRemove.contains($0.id) }
        return (updated, merged.id)
    }

    /// Drag-and-drop merge: appends `sourceID`'s paragraphs into `targetID` and removes `sourceID`.
    static func mergeEditable(_ chapters: [EditableChapter], sourceID: UUID, into targetID: UUID) -> [EditableChapter] {
        guard sourceID != targetID,
              let srcIdx = chapters.firstIndex(where: { $0.id == sourceID }),
              let dstIdx = chapters.firstIndex(where: { $0.id == targetID }) else { return chapters }
        var updated = chapters
        if srcIdx < dstIdx {
            // Keep natural text flow: earlier chapter comes first.
            updated[dstIdx].paragraphs.insert(contentsOf: updated[srcIdx].paragraphs, at: 0)
        } else {
            updated[dstIdx].paragraphs.append(contentsOf: updated[srcIdx].paragraphs)
        }
        updated.remove(at: srcIdx)
        return updated
    }

    /// Reorders `sourceID` to sit before `destinationIndex` (clamped).
    static func moveEditable(_ chapters: [EditableChapter], sourceID: UUID, toIndex destinationIndex: Int) -> [EditableChapter] {
        guard let srcIdx = chapters.firstIndex(where: { $0.id == sourceID }) else { return chapters }
        var updated = chapters
        let item = updated.remove(at: srcIdx)
        let adjusted = destinationIndex > srcIdx ? destinationIndex - 1 : destinationIndex
        let clamped = min(max(adjusted, 0), updated.count)
        updated.insert(item, at: clamped)
        return updated
    }

    /// Shifts the boundary between `chapters[boundaryIndex - 1]` and `chapters[boundaryIndex]`
    /// by `delta` paragraphs (`-1` moves the boundary UP so the upper chapter gives its last
    /// paragraph to the lower chapter; `+1` moves the boundary DOWN so the lower chapter gives
    /// its first paragraph to the upper chapter). Never empties either chapter.
    static func shiftBoundary(_ chapters: [EditableChapter], boundaryIndex: Int, delta: Int) -> [EditableChapter] {
        guard boundaryIndex > 0, boundaryIndex < chapters.count, delta != 0 else { return chapters }
        var updated = chapters
        if delta < 0 {
            let steps = min(-delta, updated[boundaryIndex - 1].paragraphs.count - 1)
            guard steps > 0 else { return chapters }
            let moved = Array(updated[boundaryIndex - 1].paragraphs.suffix(steps))
            updated[boundaryIndex - 1].paragraphs.removeLast(steps)
            updated[boundaryIndex].paragraphs.insert(contentsOf: moved, at: 0)
        } else {
            let steps = min(delta, updated[boundaryIndex].paragraphs.count - 1)
            guard steps > 0 else { return chapters }
            let moved = Array(updated[boundaryIndex].paragraphs.prefix(steps))
            updated[boundaryIndex].paragraphs.removeFirst(steps)
            updated[boundaryIndex - 1].paragraphs.append(contentsOf: moved)
        }
        return updated
    }

    private static func cleanTitle(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: #"^#{1,4}\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
