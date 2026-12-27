import Foundation

/// Decides when a document benefits from top-level parent chapters (`groupTitle`)
/// versus a clean flat chapter list.
///
/// Short/medium works and standard scientific papers (e.g. Abstract, Introduction,
/// Methods, Results, Discussion — typically 5–18 sections) are clearer without
/// parent groups. Large textbooks or deep multi-part books with dozens of
/// subchapters keep or infer parent chapters so navigation remains scannable.
enum ChapterHierarchyPolicy {
    /// Documents up to this chapter count stay flat unless they carry a deep
    /// multi-part textbook structure.
    static let flatChapterThreshold = 20

    static func apply(to chapters: [Chapter], documentType: DocumentType) -> [Chapter] {
        guard !chapters.isEmpty else { return chapters }

        // Papers stay flat unless unusually large (e.g. a monograph / thesis).
        if documentType == .paper && chapters.count <= 24 {
            return strippedGroups(chapters)
        }

        let existingGroups = Set(chapters.compactMap(\.groupTitle).filter { !$0.isEmpty })
        let hasMeaningfulExistingGroups = existingGroups.count >= 2 && chapters.count > flatChapterThreshold

        if hasMeaningfulExistingGroups {
            return chapters
        }

        // For larger numbered textbooks without outline groups, infer parent
        // chapters automatically ("1 Grundlagen" for "1.1", "1.2", ...).
        if chapters.count > flatChapterThreshold {
            let inferred = SmartChapterSplitter.inferGroupsFromNumbering(chapters: chapters)
            let inferredGroups = Set(inferred.compactMap(\.groupTitle).filter { !$0.isEmpty })
            if inferredGroups.count >= 2 {
                return inferred
            }
            return chapters
        }

        // Small/medium works with redundant or sparse groups are cleaner flat.
        let deepOutlineInMediumBook = existingGroups.count >= 3 && chapters.count >= 12
        return deepOutlineInMediumBook ? chapters : strippedGroups(chapters)
    }

    private static func strippedGroups(_ chapters: [Chapter]) -> [Chapter] {
        chapters.map { ch in
            var copy = ch
            copy.groupTitle = nil
            return copy
        }
    }
}
