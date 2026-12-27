import Foundation

/// Prepares a finished audiobook for sharing (AirDrop, Mail, Messages) or saving
/// a tailored copy — supporting lossless `ffmpeg -c copy` M4B/M4A chapter-mark
/// bundling (e.g. collapsing 900+ subchapters into 20–30 Oberkapitel for external
/// players), metadata/cover tweaks, and automatic MP3-ZIP archiving.
enum BookExportService {
    enum FormatOption: String, CaseIterable, Identifiable, Sendable {
        case original
        case mp3Zip

        var id: String { rawValue }
        var label: String {
            switch self {
            case .original: return L("Original (M4B/M4A · verlustfrei)")
            case .mp3Zip: return L("MP3-Kapitel (ZIP)")
            }
        }
    }

    struct Options: Equatable, Sendable {
        var bundleByGroup: Bool
        var format: FormatOption
        var title: String
        var author: String
        var includeCover: Bool
    }

    struct SourceInspection: Equatable, Sendable {
        let primaryURL: URL?
        let isSingleContainerFile: Bool
        let sizeBytes: Int64
        let originalExtension: String

        var formattedSize: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }
    }

    enum ExportError: LocalizedError {
        case sourceMissing
        case ffmpegNotFound
        case zipFailed

        var errorDescription: String? {
            switch self {
            case .sourceMissing:
                return L("Die fertige Hörbuch-Datei wurde am Ausgabeort nicht gefunden.")
            case .ffmpegNotFound:
                return L("FFmpeg wurde nicht gefunden. Bitte unter Einstellungen → Diagnose prüfen.")
            case .zipFailed:
                return L("Das ZIP-Archiv für den Export konnte nicht erstellt werden.")
            }
        }
    }

    /// Inspects the existing exported audiobook file or MP3 folder for `book`.
    static func inspectSource(for book: BookProject) -> SourceInspection {
        let fm = FileManager.default
        if let packaged = resolvePackagedURL(for: book), fm.fileExists(atPath: packaged.path) {
            let size = ((try? fm.attributesOfItem(atPath: packaged.path))?[.size] as? NSNumber)?.int64Value ?? 0
            return SourceInspection(
                primaryURL: packaged,
                isSingleContainerFile: true,
                sizeBytes: size,
                originalExtension: packaged.pathExtension.lowercased()
            )
        }
        if let dir = book.outputDirectoryURL, fm.fileExists(atPath: dir.path) {
            // Check if a single M4B/M4A lives directly inside outputDirectoryURL.
            if let contents = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) {
                if let single = contents.first(where: { ["m4b", "m4a"].contains($0.pathExtension.lowercased()) }) {
                    let size = ((try? fm.attributesOfItem(atPath: single.path))?[.size] as? NSNumber)?.int64Value ?? 0
                    return SourceInspection(
                        primaryURL: single,
                        isSingleContainerFile: true,
                        sizeBytes: size,
                        originalExtension: single.pathExtension.lowercased()
                    )
                }
            }
            let size = StorageReportService.directorySize(at: dir)
            return SourceInspection(
                primaryURL: dir,
                isSingleContainerFile: false,
                sizeBytes: size,
                originalExtension: "mp3"
            )
        }
        return SourceInspection(primaryURL: nil, isSingleContainerFile: false, sizeBytes: 0, originalExtension: book.outputFormat.fileExtension)
    }

    /// Returns whether the book's narrated chapters have any Oberkapitel (`groupTitle`).
    static func hasGroups(in book: BookProject) -> Bool {
        narratedChapters(of: book).contains {
            !($0.groupTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Chapters that exist in the finished audiobook (ordered).
    static func narratedChapters(of book: BookProject) -> [Chapter] {
        let sorted = book.sortedChapters
        let ready = sorted.filter { $0.audioStatus == .ready || ($0.audioDurationSeconds ?? 0) > 0 }
        return ready.isEmpty ? sorted : ready
    }

    /// Computes chapter marks for preview and remuxing without touching disk.
    static func previewMarks(for book: BookProject, bundleByGroup: Bool) -> [ChapterNaming.ChapterMark] {
        let chapters = narratedChapters(of: book)
        let durationsMs: [Int] = chapters.map { ch in
            if let dur = ch.audioDurationSeconds, dur > 0 {
                return Int((dur * 1000).rounded())
            }
            // Fallback estimate (~1000 chars/min = 60ms/char) if durations were not recorded.
            return max(1000, ch.textForNarration.count * 60)
        }
        return ChapterNaming.marks(for: chapters, durationsMs: durationsMs, bundleByGroup: bundleByGroup)
    }

    /// Creates a ready-to-share/save file in a temporary staging directory.
    /// For M4B/M4A with custom marks/metadata/cover, performs a lossless
    /// `ffmpeg -c:a copy` remux (typically < 1 second, zero quality loss).
    static func prepareExportFile(
        book: BookProject,
        options: Options,
        settings: AppSettings
    ) async throws -> URL {
        let source = inspectSource(for: book)
        guard let sourceURL = source.primaryURL else { throw ExportError.sourceMissing }

        let stagingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudiobookForge-Export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        let safeBase = sanitizeFilename(options.title.isEmpty ? book.title : options.title)
        let marks = previewMarks(for: book, bundleByGroup: options.bundleByGroup)

        // Case 1: Original M4B/M4A container (lossless stream-copy remux with chosen marks & metadata).
        if options.format == .original, source.isSingleContainerFile {
            guard let ffmpeg = await FFmpegLocator.resolveAsync(settings: settings) else {
                throw ExportError.ffmpegNotFound
            }
            let ext = source.originalExtension.isEmpty ? "m4b" : source.originalExtension
            let outputURL = stagingRoot.appendingPathComponent("\(safeBase).\(ext)")
            try await remuxContainerLossless(
                sourceURL: sourceURL,
                destinationURL: outputURL,
                marks: marks,
                title: options.title,
                author: options.author,
                narratorLabel: book.narratorLabel,
                sourceNote: book.sourceNote,
                coverData: options.includeCover ? book.coverImageData : nil,
                ffmpeg: ffmpeg,
                workDir: stagingRoot
            )
            return outputURL
        }

        // Case 2: Source is already an MP3 chapter folder -> zip cleanly for AirDrop / single-file export.
        if !source.isSingleContainerFile {
            let zipURL = stagingRoot.appendingPathComponent("\(safeBase).zip")
            try await zipDirectory(sourceURL, to: zipURL)
            return zipURL
        }

        // Case 3: Export M4B/M4A as MP3 chapters inside a ZIP archive (split by chosen marks).
        guard let ffmpeg = await FFmpegLocator.resolveAsync(settings: settings) else {
            throw ExportError.ffmpegNotFound
        }
        let mp3Folder = stagingRoot.appendingPathComponent(safeBase, isDirectory: true)
        try FileManager.default.createDirectory(at: mp3Folder, withIntermediateDirectories: true)

        let totalCount = max(marks.count, 1)
        let artist = options.author.isEmpty ? "Unbekannt" : options.author
        for (idx, mark) in marks.enumerated() {
            let startSec = Double(mark.startMs) / 1000.0
            let durSec = max(0.2, Double(mark.endMs - mark.startMs) / 1000.0)
            let fileName = String(format: "%02d - %@.mp3", idx + 1, sanitizeFilename(mark.title))
            let dest = mp3Folder.appendingPathComponent(fileName)
            var args = [
                "-y",
                "-ss", String(format: "%.3f", startSec),
                "-t", String(format: "%.3f", durSec),
                "-i", sourceURL.path,
                "-vn",
                "-codec:a", "libmp3lame", "-qscale:a", String(settings.mp3Quality),
                "-metadata", "title=\(mark.title)",
                "-metadata", "album=\(options.title)",
                "-metadata", "artist=\(artist)",
                "-metadata", "track=\(idx + 1)/\(totalCount)",
            ]
            args.append(dest.path)
            try await FFmpegRunner.run(executable: ffmpeg, arguments: args)
        }

        let zipURL = stagingRoot.appendingPathComponent("\(safeBase) (MP3).zip")
        try await zipDirectory(mp3Folder, to: zipURL)
        return zipURL
    }

    /// Lossless `ffmpeg -c:a copy` remux updating only container metadata, chapter marks, and optional cover.
    static func remuxContainerLossless(
        sourceURL: URL,
        destinationURL: URL,
        marks: [ChapterNaming.ChapterMark],
        title: String,
        author: String,
        narratorLabel: String,
        sourceNote: String,
        coverData: Data?,
        ffmpeg: URL,
        workDir: URL
    ) async throws {
        let metadataURL = workDir.appendingPathComponent("ffmetadata-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: metadataURL) }

        let ffmeta = ChapterNaming.ffmetadata(
            title: title,
            author: author,
            narratorLabel: narratorLabel,
            sourceNote: sourceNote,
            marks: marks
        )
        try ffmeta.write(to: metadataURL, atomically: true, encoding: .utf8)

        var args = [
            "-y",
            "-i", sourceURL.path,
            "-i", metadataURL.path,
        ]
        var coverURL: URL?
        if let coverData {
            let url = workDir.appendingPathComponent("cover-\(UUID().uuidString).jpg")
            try coverData.write(to: url)
            coverURL = url
            args += ["-i", url.path]
        }
        defer { if let coverURL { try? FileManager.default.removeItem(at: coverURL) } }

        args += ["-map_metadata", "1", "-map_chapters", "1", "-map", "0:a"]
        if coverURL != nil {
            args += ["-map", "2:v", "-c:v", "mjpeg", "-disposition:v", "attached_pic"]
        }
        args += ["-c:a", "copy", "-f", "ipod", destinationURL.path]

        try await FFmpegRunner.run(executable: ffmpeg, arguments: args)
    }

    private static func zipDirectory(_ directory: URL, to destinationZip: URL) async throws {
        let result = try await ProcessRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/ditto"),
            arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", directory.path, destinationZip.path]
        )
        guard result.terminationStatus == 0, FileManager.default.fileExists(atPath: destinationZip.path) else {
            throw ExportError.zipFailed
        }
    }

    private static func resolvePackagedURL(for book: BookProject) -> URL? {
        guard let info = book.packagedAudio else { return nil }
        if !info.bookmarkData.isEmpty {
            var stale = false
            if let resolved = try? URL(
                resolvingBookmarkData: info.bookmarkData,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                return resolved
            }
        }
        return info.url
    }

    private static func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?*\"<>|")
        let cleaned = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: invalid)
            .joined(separator: "-")
        return cleaned.isEmpty ? "Audiobook" : cleaned
    }
}
