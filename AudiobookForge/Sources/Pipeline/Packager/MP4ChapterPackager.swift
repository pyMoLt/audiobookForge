import Foundation
import AVFoundation

struct MP4ChapterPackager: ChapterPackager {
    let settings: AppSettings
    let format: OutputFormat // .m4b or .m4a

    func package(
        book: BookProject,
        chapterAudioFiles: [ChapterAudioFile],
        outputDirectory: URL,
        onProgress: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        guard !chapterAudioFiles.isEmpty else { throw PackagerError.noChapterAudio }
        guard let ffmpeg = await FFmpegLocator.resolveAsync(settings: settings) else { throw PackagerError.ffmpegNotFound }

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let ordered = chapterAudioFiles.sorted { $0.chapter.order < $1.chapter.order }
        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("AudiobookForge-mux-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        onProgress(L("Ermittle Kapitellängen …"))
        var durationsMs: [Int] = []
        for item in ordered {
            // The chapter's known duration wins over re-measuring the file:
            // after a restore-cut from the packaged M4B, AVAsset bookkeeping
            // differs from the original file by a couple of AAC priming
            // frames, which would shift every later chapter mark.
            let durationSeconds: Double
            if let known = item.chapter.audioDurationSeconds {
                durationSeconds = known
            } else {
                durationSeconds = try await audioDurationSeconds(url: item.url)
            }
            durationsMs.append(Int((durationSeconds * 1000).rounded()))
        }
        let chapterMarks = ChapterNaming.marks(
            for: ordered.map(\.chapter),
            durationsMs: durationsMs,
            bundleByGroup: settings.bundleM4BChaptersByGroup
        )

        let concatListURL = workDir.appendingPathComponent("concat.txt")
        let concatContent = ordered.map { "file '\($0.url.path.replacingOccurrences(of: "'", with: "'\\''"))'" }.joined(separator: "\n")
        try concatContent.write(to: concatListURL, atomically: true, encoding: .utf8)

        let metadataURL = workDir.appendingPathComponent("ffmetadata.txt")
        try ChapterNaming.ffmetadata(
            title: book.title,
            author: book.author,
            narratorLabel: book.narratorLabel,
            sourceNote: book.sourceNote,
            marks: chapterMarks
        ).write(to: metadataURL, atomically: true, encoding: .utf8)

        let outputURL = outputDirectory.appendingPathComponent("\(sanitize(book.title)).\(format.fileExtension)")
        // mux into a staging file beside the target and swap it in only
        // once ffmpeg succeeded — the previous file stays intact on failure
        // (re-voicing, cancelled runs) and may itself be a mux source
        // (chapters restore-cut from the packaged book).
        let stagingURL = outputDirectory.appendingPathComponent(".abf-staging-\(UUID().uuidString).\(format.fileExtension)")
        defer { try? FileManager.default.removeItem(at: stagingURL) }

        onProgress(String(format: L("Muxe finale %@-Datei …"), format.fileExtension.uppercased()))

        // Chapters now arrive pre-encoded as AAC (.m4a) matching the book's
        // settings, so the mux is a pure stream copy — no full re-read and
        // re-encode of the book's audio. Only legacy/foreign inputs (e.g.
        // MP3 chapters after a format switch) still get transcoded.
        let isPureCopy = ordered.first?.url.pathExtension.lowercased() == "m4a"
        let chapterCodec = isPureCopy ? "copy" : AudioPolish.preferredAACEncoder(ffmpeg: ffmpeg)

        var arguments = [
            "-y",
            "-f", "concat", "-safe", "0", "-i", concatListURL.path,
            "-i", metadataURL.path,
        ]

        var coverImageURL: URL?
        if let coverData = book.coverImageData {
            let coverURL = workDir.appendingPathComponent("cover.jpg")
            try coverData.write(to: coverURL)
            coverImageURL = coverURL
            arguments += ["-i", coverURL.path]
        }

        arguments += ["-map_metadata", "1", "-map_chapters", "1", "-map", "0:a"]
        if coverImageURL != nil {
            arguments += ["-map", "2:v", "-c:v", "mjpeg", "-disposition:v", "attached_pic"]
        }
        arguments += ["-c:a", chapterCodec]
        if !isPureCopy {
            arguments += ["-b:a", "\(settings.aacBitrateKbps)k"]
        }
        arguments += ["-f", "ipod", stagingURL.path]

        try await FFmpegRunner.run(executable: ffmpeg, arguments: arguments)
        if FileManager.default.fileExists(atPath: outputURL.path) {
            _ = try FileManager.default.replaceItemAt(outputURL, withItemAt: stagingURL)
        } else {
            try FileManager.default.moveItem(at: stagingURL, to: outputURL)
        }

        return outputURL
    }

    private func audioDurationSeconds(url: URL) async throws -> Double {
        try await WaveFileInspector.durationSeconds(url: url)
    }

    private func sanitize(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
        return cleaned.isEmpty ? "Audiobook" : cleaned
    }
}
