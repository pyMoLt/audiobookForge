import Foundation
import SwiftUI

/// Centralized, safe book deletion used by Sidebar, LibraryHome and Bookshelf.
/// Supports removing only the library entry (keeping finished audiobook files)
/// or wiping every generated file belonging to the book from disk — while
/// strictly guaranteeing that the user's original source PDF/EPUB and shared
/// parent folders are never touched.
enum BookDeletionService {
    enum Scope: Sendable, Equatable {
        /// Deletes internal app project data, chapter audio cache, logs and
        /// UserDefaults state, but leaves exported audiobook files untouched.
        case libraryOnly
        /// Deletes everything in `.libraryOnly` PLUS the book's exported
        /// audiobook output folder / packaged file (never the original PDF/EPUB).
        case includeAudiobookFiles
    }

    struct Inspection: Sendable, Equatable {
        let outputDirectory: URL?
        let packagedFile: URL?
        let outputSizeBytes: Int64

        var hasAudiobookFiles: Bool {
            outputSizeBytes > 0 || outputDirectory != nil || packagedFile != nil
        }

        var formattedSize: String {
            ByteCountFormatter.string(fromByteCount: outputSizeBytes, countStyle: .file)
        }

        var displayLocation: String? {
            if let dir = outputDirectory {
                return (dir.path as NSString).abbreviatingWithTildeInPath
            }
            if let file = packagedFile {
                return (file.path as NSString).abbreviatingWithTildeInPath
            }
            return nil
        }
    }

    /// Resolves any exported audiobook directory / packaged file for `book`.
    static func inspect(
        book: BookProject,
        allBooks: [BookProject],
        outputBaseFolderPath: String
    ) -> Inspection {
        let fm = FileManager.default
        let resolvedPackaged = resolvePackagedURL(for: book)
        let candidateDir: URL? = {
            if let dir = book.outputDirectoryURL, fm.fileExists(atPath: dir.path),
               isSafeOutputTarget(dir, book: book, allBooks: allBooks, outputBaseFolderPath: outputBaseFolderPath) {
                return dir
            }
            return nil
        }()
        let candidateFile: URL? = {
            guard let file = resolvedPackaged, fm.fileExists(atPath: file.path) else { return nil }
            if let dir = candidateDir, isInside(file, directory: dir) {
                return nil
            }
            guard isSafeOutputTarget(file, book: book, allBooks: allBooks, outputBaseFolderPath: outputBaseFolderPath) else {
                return nil
            }
            return file
        }()
        var totalBytes: Int64 = 0
        if let dir = candidateDir {
            totalBytes += StorageReportService.directorySize(at: dir)
        }
        if let file = candidateFile,
           let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? NSNumber {
            totalBytes += size.int64Value
        }
        return Inspection(outputDirectory: candidateDir, packagedFile: candidateFile, outputSizeBytes: totalBytes)
    }

    /// Strict safety guard preventing deletion of original source documents,
    /// parent library roots, home directories, or folders shared with other books.
    static func isSafeOutputTarget(
        _ target: URL,
        book: BookProject,
        allBooks: [BookProject],
        outputBaseFolderPath: String
    ) -> Bool {
        let targetPath = canonicalPath(target)
        guard !targetPath.isEmpty, targetPath != "/" else { return false }

        let home = canonicalPath(FileManager.default.homeDirectoryForCurrentUser)
        let basePath = canonicalPath(URL(fileURLWithPath: outputBaseFolderPath))
        var forbiddenExact: Set<String> = [
            "/",
            home,
            home + "/Documents",
            home + "/Desktop",
            home + "/Downloads",
            home + "/Library",
        ]
        if !basePath.isEmpty { forbiddenExact.insert(basePath) }
        forbiddenExact.remove("")
        if forbiddenExact.contains(targetPath) { return false }

        // Never delete an ancestor of outputBaseFolderPath or home.
        if !basePath.isEmpty, isAncestor(targetPath, of: basePath) { return false }
        if isAncestor(targetPath, of: home) { return false }

        // Never delete the user's original source PDF/EPUB or any directory containing it.
        let sourcePath = canonicalPath(book.sourceURL)
        if !sourcePath.isEmpty {
            if targetPath == sourcePath || isAncestor(targetPath, of: sourcePath) {
                return false
            }
        }

        // Never delete a directory that another book in the library points into.
        var isDir: ObjCBool = false
        let targetIsDir = FileManager.default.fileExists(atPath: targetPath, isDirectory: &isDir) && isDir.boolValue
        if targetIsDir {
            for other in allBooks where other.id != book.id {
                if let otherDir = other.outputDirectoryURL {
                    let otherPath = canonicalPath(otherDir)
                    if otherPath == targetPath || isAncestor(targetPath, of: otherPath) {
                        return false
                    }
                }
                if let otherFile = other.packagedAudio?.url {
                    let otherFilePath = canonicalPath(otherFile)
                    if otherFilePath == targetPath || isAncestor(targetPath, of: otherFilePath) {
                        return false
                    }
                }
            }
        }
        return true
    }

    @MainActor
    static func delete(
        book: BookProject,
        scope: Scope,
        libraryStore: LibraryStore,
        pipelineController: PipelineController,
        playback: PlaybackSession,
        settings: AppSettings,
        defaults: UserDefaults = .standard
    ) {
        pipelineController.cancelProcessing(bookID: book.id)
        if playback.bookID == book.id { playback.close() }

        let allBooks = libraryStore.books
        let fm = FileManager.default

        if scope == .includeAudiobookFiles {
            let inspection = inspect(
                book: book,
                allBooks: allBooks,
                outputBaseFolderPath: settings.outputBaseFolderPath
            )
            if let dir = inspection.outputDirectory {
                try? fm.removeItem(at: dir)
                removeEmptyParentFolderIfSafe(
                    parentOf: dir,
                    outputBaseFolderPath: settings.outputBaseFolderPath,
                    book: book,
                    allBooks: allBooks
                )
            } else if let dir = book.outputDirectoryURL, fm.fileExists(atPath: dir.path) {
                // Shared output folder: only delete this book's own packaged file if safe.
                if let packaged = resolvePackagedURL(for: book),
                   fm.fileExists(atPath: packaged.path),
                   isSafeOutputTarget(packaged, book: book, allBooks: allBooks, outputBaseFolderPath: settings.outputBaseFolderPath) {
                    try? fm.removeItem(at: packaged)
                }
            }
            if let file = inspection.packagedFile {
                try? fm.removeItem(at: file)
            }
        }

        // Remove explicit logFileURL (in addition to UUID-matched logs in LibraryStore.remove).
        if let logURL = book.logFileURL, fm.fileExists(atPath: logURL.path) {
            try? fm.removeItem(at: logURL)
        }

        libraryStore.remove(book)
        libraryStore.flush()

        // Clean up UserDefaults bookkeeping for this book.
        PlaybackProgressStore.remove(bookID: book.id, defaults: defaults)
        removeFromContinueListeningHiddenMap(bookID: book.id, defaults: defaults)
        ShelfDeskStore.shared.forget(book.id)
    }

    // MARK: - Helpers

    private static func resolvePackagedURL(for book: BookProject) -> URL? {
        guard let info = book.packagedAudio else { return nil }
        if !info.bookmarkData.isEmpty {
            var stale = false
            if let resolved = try? URL(resolvingBookmarkData: info.bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                return resolved
            }
        }
        return info.url
    }

    /// If `OutputFolderTemplate.authorThenTitle` leaves behind an empty `Author`
    /// folder strictly inside `outputBaseFolderPath`, remove that empty folder too.
    private static func removeEmptyParentFolderIfSafe(
        parentOf removedDir: URL,
        outputBaseFolderPath: String,
        book: BookProject,
        allBooks: [BookProject]
    ) {
        let fm = FileManager.default
        let parent = removedDir.deletingLastPathComponent()
        let parentPath = canonicalPath(parent)
        let basePath = canonicalPath(URL(fileURLWithPath: outputBaseFolderPath))
        guard !basePath.isEmpty, isAncestor(basePath, of: parentPath),
              isSafeOutputTarget(parent, book: book, allBooks: allBooks, outputBaseFolderPath: outputBaseFolderPath) else {
            return
        }
        guard let entries = try? fm.contentsOfDirectory(atPath: parent.path) else { return }
        let meaningful = entries.filter { $0 != ".DS_Store" }
        if meaningful.isEmpty {
            try? fm.removeItem(at: parent)
        }
    }

    private static func removeFromContinueListeningHiddenMap(bookID: UUID, defaults: UserDefaults) {
        let key = "continueListening.hiddenMap"
        guard let raw = defaults.string(forKey: key),
              let data = raw.data(using: .utf8),
              var dict = try? JSONDecoder().decode([String: Double].self, from: data),
              dict.removeValue(forKey: bookID.uuidString) != nil,
              let encoded = try? JSONEncoder().encode(dict),
              let str = String(data: encoded, encoding: .utf8) else { return }
        defaults.set(str, forKey: key)
    }

    private static func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func isInside(_ url: URL, directory: URL) -> Bool {
        isAncestor(canonicalPath(directory), of: canonicalPath(url))
    }

    private static func isAncestor(_ ancestor: String, of descendant: String) -> Bool {
        let prefix = ancestor.hasSuffix("/") ? ancestor : ancestor + "/"
        return descendant.hasPrefix(prefix)
    }
}

/// Shared confirmation dialog used across Sidebar, LibraryHome and Bookshelf so
/// book deletion always offers both "Vollständig löschen (inkl. Hörbuch-Dateien)"
/// and "Nur aus Bibliothek entfernen" when exported files exist.
struct BookDeletionAlertModifier: ViewModifier {
    @Binding var bookToDelete: BookProject?
    var onDeleted: ((UUID) -> Void)? = nil

    @Environment(LibraryStore.self) private var libraryStore
    @Environment(PipelineController.self) private var pipelineController
    @Environment(PlaybackSession.self) private var playback
    @Environment(SettingsStore.self) private var settingsStore

    func body(content: Content) -> some View {
        let inspection = bookToDelete.map {
            BookDeletionService.inspect(
                book: $0,
                allBooks: libraryStore.books,
                outputBaseFolderPath: settingsStore.settings.outputBaseFolderPath
            )
        }
        content.alert(
            String(format: L("„%@“ entfernen?"), bookToDelete?.title ?? ""),
            isPresented: Binding(
                get: { bookToDelete != nil },
                set: { if !$0 { bookToDelete = nil } }
            ),
            presenting: bookToDelete
        ) { book in
            if inspection?.hasAudiobookFiles == true {
                Button(L("Vollständig löschen (inkl. Hörbuch-Dateien)"), role: .destructive) {
                    performDelete(book, scope: .includeAudiobookFiles)
                }
                Button(L("Nur aus Bibliothek entfernen")) {
                    performDelete(book, scope: .libraryOnly)
                }
            } else {
                Button(L("Löschen"), role: .destructive) {
                    performDelete(book, scope: .libraryOnly)
                }
            }
            Button(L("Abbrechen"), role: .cancel) {
                bookToDelete = nil
            }
        } message: { _ in
            if let inspection, inspection.hasAudiobookFiles {
                if let location = inspection.displayLocation, inspection.outputSizeBytes > 0 {
                    Text(String(format: L("Projektdaten, Texte und Zwischen-Audios werden entfernt. Optional werden auch die erzeugten Hörbuch-Dateien (%@) in „%@“ unwiderruflich gelöscht. Deine Originaldatei (PDF/EPUB) bleibt unberührt."), inspection.formattedSize, location))
                } else {
                    Text(L("Projektdaten, Texte und Zwischen-Audios werden entfernt. Optional werden auch die erzeugten Hörbuch-Dateien unwiderruflich gelöscht. Deine Originaldatei (PDF/EPUB) bleibt unberührt."))
                }
            } else {
                Text(L("Alle Projektdaten, Texte und Zwischen-Audiodateien werden unwiderruflich von der Festplatte gelöscht. Deine Originaldatei (PDF/EPUB) bleibt unberührt."))
            }
        }
    }

    private func performDelete(_ book: BookProject, scope: BookDeletionService.Scope) {
        let id = book.id
        BookDeletionService.delete(
            book: book,
            scope: scope,
            libraryStore: libraryStore,
            pipelineController: pipelineController,
            playback: playback,
            settings: settingsStore.settings
        )
        bookToDelete = nil
        onDeleted?(id)
    }
}

extension View {
    func bookDeletionAlert(book: Binding<BookProject?>, onDeleted: ((UUID) -> Void)? = nil) -> some View {
        modifier(BookDeletionAlertModifier(bookToDelete: book, onDeleted: onDeleted))
    }
}
