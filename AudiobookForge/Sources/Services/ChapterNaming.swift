import Foundation

/// Builds the chapter names written into the packaged audiobook (M4B chapter
/// marks, MP3 file/tag titles) from `Chapter.title` + `Chapter.groupTitle`.
///Separate from `Chapter.displayTitle` (UI) so packaging can
/// never depend on view code.
///
/// - Base name: "Gruppe — Titel"; without a group just the title.
/// - From 70 characters on, the name is shortened to "N · Titel" where N is
///   the position of the parent chapter (group) within the book — players
///   truncate long marks visually, and the group number keeps navigation
///   possible even when the group name is gone.
/// - Duplicate final names get " (2)", " (3)" … so every mark is unique.
///   Display-only — `Chapter.title` is never modified.
enum ChapterNaming {
    static let shorteningThreshold = 70

    /// Chapter mark names for the given chapters, in order.
    static func markTitles(for chapters: [Chapter]) -> [String] {
        // Ordinal of each group (by first appearance), 1-based; chapters
        // without a group count as their own single-chapter group, numbered
        // by their own position.
        var groupOrdinals: [String: Int] = [:]
        var nextOrdinal = 1
        // Duplicate TITLES: the same AI heading can appear under
        // several parent chapters — every occurrence after the first gets
        // " (2)", " (3)" … so the marks stay distinguishable.
        var titleCounts: [String: Int] = [:]
        for chapter in chapters { titleCounts[chapter.title, default: 0] += 1 }
        var titleSeen: [String: Int] = [:]
        var finalSeen: Set<String> = []

        return chapters.enumerated().map { position, chapter in
            let groupKey = chapter.groupTitle ?? ""
            let ordinal: Int
            if let existing = groupOrdinals[groupKey] {
                ordinal = existing
            } else if groupKey.isEmpty {
                // Without a group the chapter is its own group — numbered by
                // its position in the book.
                ordinal = position + 1
            } else {
                ordinal = nextOrdinal
                groupOrdinals[groupKey] = ordinal
                nextOrdinal += 1
            }

            var name = chapter.displayTitle
            if name.count >= shorteningThreshold {
                name = "\(ordinal) · \(chapter.title)"
            }
            if titleCounts[chapter.title]! > 1 {
                let occurrence = (titleSeen[chapter.title] ?? 0) + 1
                titleSeen[chapter.title] = occurrence
                if occurrence > 1 {
                    name += " (\(occurrence))"
                }
            }
            return uniquified(name, seen: &finalSeen)
        }
    }

    struct ChapterMark: Identifiable, Equatable, Sendable {
        let id: Int
        let title: String
        let startMs: Int
        let endMs: Int
        let chapterCount: Int
    }

    /// Builds timestamped chapter marks for M4B/M4A packaging or export.
    /// When `bundleByGroup` is true and chapters carry `groupTitle`s, contiguous
    /// chapters sharing the same non-empty `groupTitle` are collapsed into one
    /// Oberkapitel mark spanning the full duration of its subchapters.
    static func marks(for chapters: [Chapter], durationsMs: [Int], bundleByGroup: Bool) -> [ChapterMark] {
        guard !chapters.isEmpty else { return [] }
        let hasGroups = chapters.contains { ($0.groupTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
        let titles = markTitles(for: chapters)

        if !bundleByGroup || !hasGroups {
            var marks: [ChapterMark] = []
            var cursor = 0
            for idx in chapters.indices {
                let dur = max(0, idx < durationsMs.count ? durationsMs[idx] : 0)
                marks.append(ChapterMark(id: idx, title: titles[idx], startMs: cursor, endMs: cursor + dur, chapterCount: 1))
                cursor += dur
            }
            return marks
        }

        var result: [ChapterMark] = []
        var seenTitles: Set<String> = []
        var cursor = 0
        var idx = 0
        while idx < chapters.count {
            let rawGroup = (chapters[idx].groupTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if rawGroup.isEmpty {
                let dur = max(0, idx < durationsMs.count ? durationsMs[idx] : 0)
                let name = uniquified(titles[idx], seen: &seenTitles)
                result.append(ChapterMark(id: result.count, title: name, startMs: cursor, endMs: cursor + dur, chapterCount: 1))
                cursor += dur
                idx += 1
            } else {
                let startMs = cursor
                var count = 0
                while idx < chapters.count,
                      (chapters[idx].groupTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == rawGroup {
                    let dur = max(0, idx < durationsMs.count ? durationsMs[idx] : 0)
                    cursor += dur
                    count += 1
                    idx += 1
                }
                let name = uniquified(rawGroup, seen: &seenTitles)
                result.append(ChapterMark(id: result.count, title: name, startMs: startMs, endMs: cursor, chapterCount: count))
            }
        }
        return result
    }

    /// Generates an `FFMETADATA1` document containing book metadata and chapter marks.
    static func ffmetadata(
        title: String,
        author: String,
        narratorLabel: String,
        sourceNote: String,
        marks: [ChapterMark]
    ) -> String {
        var lines = [";FFMETADATA1"]
        lines.append("title=\(escapeFFMetadata(title))")
        if !author.isEmpty { lines.append("artist=\(escapeFFMetadata(author))") }
        lines.append("album=\(escapeFFMetadata(title))")
        if !narratorLabel.isEmpty { lines.append("composer=\(escapeFFMetadata(narratorLabel))") }
        if !sourceNote.isEmpty { lines.append("comment=\(escapeFFMetadata(sourceNote))") }

        for mark in marks {
            lines.append("")
            lines.append("[CHAPTER]")
            lines.append("TIMEBASE=1/1000")
            lines.append("START=\(mark.startMs)")
            lines.append("END=\(mark.endMs)")
            lines.append("title=\(escapeFFMetadata(mark.title))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func escapeFFMetadata(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "=", with: "\\=")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: "#", with: "\\#")
            .replacingOccurrences(of: "\n", with: "\\\n")
    }

    private static func uniquified(_ name: String, seen: inout Set<String>) -> String {
        var candidate = name
        var counter = 2
        while seen.contains(candidate) {
            candidate = "\(name) (\(counter))"
            counter += 1
        }
        seen.insert(candidate)
        return candidate
    }
}
