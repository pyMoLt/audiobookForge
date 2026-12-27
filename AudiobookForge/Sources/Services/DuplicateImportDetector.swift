import Foundation

/// Checks whether a document being imported already exists in the library
/// so the user is prompted instead of silently creating duplicates.
enum DuplicateImportDetector {
    enum Reason: Equatable, Sendable {
        case sameFilePath
        case sameFileNameAndSize
        case sameTitleAndAuthor
    }

    struct Match: Identifiable, Equatable, Sendable {
        let id = UUID()
        let incomingURL: URL
        let existingBookID: UUID
        let existingTitle: String
        let existingStatus: BookProjectStatus
        let reason: Reason
    }

    /// Fast pre-extraction check against existing books: matches standardized
    /// path first, then same filename + byte size (catches copied/moved files).
    static func findFileMatch(for incomingURL: URL, in books: [BookProject]) -> Match? {
        let normalizedIncoming = incomingURL.standardizedFileURL
        for book in books {
            if book.sourceURL.standardizedFileURL.path == normalizedIncoming.path {
                return Match(
                    incomingURL: incomingURL,
                    existingBookID: book.id,
                    existingTitle: book.title,
                    existingStatus: book.status,
                    reason: .sameFilePath
                )
            }
        }
        let incomingName = normalizedIncoming.lastPathComponent.lowercased()
        let incomingSize = fileSize(of: normalizedIncoming)
        guard !incomingName.isEmpty, let incomingSize, incomingSize > 0 else { return nil }
        for book in books {
            let existingURL = book.sourceURL.standardizedFileURL
            if existingURL.lastPathComponent.lowercased() == incomingName,
               let existingSize = fileSize(of: existingURL),
               existingSize == incomingSize {
                return Match(
                    incomingURL: incomingURL,
                    existingBookID: book.id,
                    existingTitle: book.title,
                    existingStatus: book.status,
                    reason: .sameFileNameAndSize
                )
            }
        }
        return nil
    }

    /// Post-extraction fallback when a file was renamed or exported from another
    /// location: matches normalized title (and author when present) + sourceType.
    static func findContentMatch(for imported: BookProject, in books: [BookProject]) -> Match? {
        let targetTitle = normalize(imported.title)
        guard targetTitle.count >= 4 else { return nil }
        let targetAuthor = normalize(imported.author)
        for book in books where book.id != imported.id && book.sourceType == imported.sourceType {
            guard normalize(book.title) == targetTitle else { continue }
            let existingAuthor = normalize(book.author)
            let authorMatches = targetAuthor.isEmpty || existingAuthor.isEmpty || targetAuthor == existingAuthor
            if authorMatches {
                return Match(
                    incomingURL: imported.sourceURL,
                    existingBookID: book.id,
                    existingTitle: book.title,
                    existingStatus: book.status,
                    reason: .sameTitleAndAuthor
                )
            }
        }
        return nil
    }

    static func normalize(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func fileSize(of url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return nil }
        return size.int64Value
    }
}
