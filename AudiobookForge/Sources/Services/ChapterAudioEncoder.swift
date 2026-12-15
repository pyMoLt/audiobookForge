import Accelerate
import Foundation
import AVFoundation

/// Streams raw 16-bit PCM through ffmpeg — optional clean-up and loudness
/// normalization plus the final codec encode — so chapter audio never
/// exists as a large uncompressed WAV on disk. PCM is fed straight into
/// ffmpeg's stdin.
///
/// v4.4: calm normalization needs the chapter's loudness before it can set
/// one fixed gain, so the stream first lands in a small lossless FLAC next
/// to the chapter (~2.8 MB per minute, deleted right after), is measured,
/// and then encoded once. Dynamic normalization and no normalization stay
/// a single pass.
///
/// Two feeding modes:
/// - Swift forwards PCM chunks itself (`write(_:)`, used by PiperEngine).
/// - A producer subprocess writes PCM directly: its `standardOutput` is set
///   to `pcmPipe`, so the bytes flow kernel-side without Swift in the loop
///   (used by the Python bridges via KokoroEngine/SupertonicEngine).
///
/// Declared `@unchecked Sendable`: all mutable state sits behind `LockedBox`,
/// and the wrapped `Process`/`Pipe` are only driven from the owning
/// engine's cancellation/termination flow.
final class ChapterAudioEncoder: @unchecked Sendable {
    enum EncoderError: LocalizedError {
        case unsupportedOutput(String)
        case ffmpegFailed(String)
        case noAudio

        var errorDescription: String? {
            switch self {
            case .unsupportedOutput(let ext): return "Nicht unterstütztes Kapitel-Audioformat: .\(ext)"
            case .ffmpegFailed(let message): return "ffmpeg-Kodierung fehlgeschlagen: \(message)"
            case .noAudio: return "Es wurden keine PCM-Daten an den Kodierer übergeben."
            }
        }
    }

    /// File extension of the per-chapter audio file for a book's output
    /// format. M4B/M4A books keep AAC chapters (.m4a), MP3 books keep MP3
    /// chapters (.mp3) — so packaging is a pure remux with no re-encode.
    static func fileExtension(for format: OutputFormat) -> String {
        switch format {
        case .m4b, .m4a: return "m4a"
        case .mp3Chapters: return "mp3"
        }
    }

    /// Builds the ffmpeg argument list for one streaming encode pass.
    /// `sampleRate` is the producer's rate (e.g. 24000 for Kokoro, 22050
    /// for Piper); the encode keeps it as-is, mono.
    static func arguments(
        sampleRate: Int,
        outputURL: URL,
        settings: AppSettings,
        inputSpecifier: String = "pipe:0",
        aacEncoder: String = "aac_at"
    ) throws -> [String] {
        let calm = AudioPolish.usesCalmPass(settings)
        var arguments = [
            // info level only in calm mode: ebur128 prints its summary there.
            "-y", "-hide_banner", "-nostats", "-loglevel", calm ? "info" : "error",
            "-f", "s16le", "-ar", String(max(1, sampleRate)), "-ac", "1",
            "-i", inputSpecifier,
        ]
        var filters = AudioPolish.streamingFilters(settings)
        if calm { filters.append(AudioPolish.streamingLoudnessFilter) }
        if !filters.isEmpty {
            arguments += ["-af", filters.joined(separator: ",")]
        }
        if AudioPolish.usesCalmPass(settings) {
            // Validate the extension now, not after the whole chapter streamed.
            _ = try AudioPolish.codecArguments(for: outputURL, settings: settings, aacEncoder: aacEncoder)
            arguments += ["-c:a", "flac", stageURL(for: outputURL).path]
        } else {
            arguments += try AudioPolish.codecArguments(for: outputURL, settings: settings, aacEncoder: aacEncoder)
        }
        return arguments
    }

    /// The lossless stage file of the calm pass, next to the chapter.
    static func stageURL(for outputURL: URL) -> URL {
        outputURL.deletingPathExtension().appendingPathExtension("stage.flac")
    }

    /// Second half of the calm pass: measure the stage, encode it once with
    /// a fixed gain and the peak limiter, delete the stage.
    static func encodeCalm(stage: URL, outputURL: URL, settings: AppSettings, measured: AudioPolish.Loudness? = nil) async throws {
        guard let ffmpeg = await FFmpegLocator.resolveAsync(settings: settings) else { throw PackagerError.ffmpegNotFound }
        defer { try? FileManager.default.removeItem(at: stage) }
        // Measured while streaming (v5); a separate pass only as fallback.
        let loudness: AudioPolish.Loudness
        if let measured, measured.integratedLUFS != nil {
            loudness = measured
        } else {
            loudness = try await AudioPolish.measureLoudness(of: stage, ffmpeg: ffmpeg)
        }
        let gain = AudioPolish.calmGain(measuredLUFS: loudness.integratedLUFS, targetLUFS: settings.loudnessTargetLUFS)
        let aacEncoder = AudioPolish.preferredAACEncoder(ffmpeg: ffmpeg)
        let arguments = ["-y", "-hide_banner", "-loglevel", "error", "-i", stage.path,
                         "-af", AudioPolish.calmFilter(gainDB: gain, truePeakDB: settings.loudnessTruePeakDB)]
            + (try AudioPolish.codecArguments(for: outputURL, settings: settings, aacEncoder: aacEncoder))
        try await FFmpegRunner.run(executable: ffmpeg, arguments: arguments)
    }

    private let process: Process
    private let stdinPipe: Pipe
    private let outputURL: URL
    private let settings: AppSettings
    private let state = LockedBox<EncoderState>(EncoderState())

    private struct EncoderState {
        var continuation: CheckedContinuation<Void, Error>?
        var errorLines: [String] = []
        /// ebur128 summary lines ("I: …", "Peak: …") of the streaming pass.
        var loudnessLines: [String] = []
        var terminated = false
        var exitStatus: Int32?
    }

    /// The pipe ffmpeg reads PCM from. Producers that stream themselves
    /// (Python bridges) set their `standardOutput` to this.
    var pcmPipe: Pipe { stdinPipe }

    /// Write end for engines whose PCM Swift forwards.
    var pcmWriter: FileHandle { stdinPipe.fileHandleForWriting }

    /// Starts ffmpeg for one streaming encode. `stdinPipe` is the pipe
    /// ffmpeg reads PCM from — callers create it up front so a producer
    /// subprocess (Python bridge) can be wired to it before the sample
    /// rate is even known; ffmpeg only starts once the rate arrived.
    static func start(sampleRate: Int, outputURL: URL, settings: AppSettings, stdinPipe: Pipe) throws -> ChapterAudioEncoder {
        try ChapterAudioEncoder(sampleRate: sampleRate, outputURL: outputURL, settings: settings, stdinPipe: stdinPipe)
    }

    private init(sampleRate: Int, outputURL: URL, settings: AppSettings, stdinPipe: Pipe) throws {
        guard let ffmpeg = FFmpegLocator.resolve(settings: settings) else {
            throw PackagerError.ffmpegNotFound
        }
        self.outputURL = outputURL
        self.settings = settings
        self.process = Process()
        self.process.executableURL = ffmpeg
        let aacEncoder = AudioPolish.preferredAACEncoder(ffmpeg: ffmpeg)
        self.process.arguments = try Self.arguments(sampleRate: sampleRate, outputURL: outputURL, settings: settings, aacEncoder: aacEncoder)
        self.stdinPipe = stdinPipe
        self.process.standardInput = stdinPipe
        self.process.standardOutput = Pipe()

        let errorPipe = Pipe()
        self.process.standardError = errorPipe
        errorPipe.fileHandleForReading.readabilityHandler = { [state] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            state.withLock { current in
                let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
                for line in lines {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("I:") || trimmed.hasPrefix("Peak:") { current.loudnessLines.append(trimmed) }
                }
                current.errorLines.append(contentsOf: lines)
                if current.errorLines.count > 20 { current.errorLines.removeFirst(current.errorLines.count - 20) }
            }
        }

        process.terminationHandler = { [state] proc in
            errorPipe.fileHandleForReading.readabilityHandler = nil
            state.withLock { current in
                current.terminated = true
                current.exitStatus = proc.terminationStatus
                current.continuation?.resume(returning: ())
                current.continuation = nil
            }
        }

        try process.run()
    }

    /// Forwards PCM produced by a subprocess Swift controls (Piper). Safe
    /// to call from a pipe's readability handler (blocks with backpressure
    /// if ffmpeg is slower than the producer).
    func write(_ data: Data) throws {
        try Task.checkCancellation()
        guard !data.isEmpty else { return }
        // Throwing Swift API: the ObjC `write(_:)` raises an ObjC
        // exception on a broken pipe (dead ffmpeg child), which nothing
        // catches and which killed the whole process.
        try stdinPipe.fileHandleForWriting.write(contentsOf: data)
    }

    private let writeQueue = DispatchQueue(label: "AudiobookForge.ChapterAudioEncoder.write", qos: .userInitiated)
    private let pendingWrite = LockedBox<Task<Void, Error>?>(nil)

    /// Write-behind for in-process producers (Supertonic CoreML): waits only
    /// for the PREVIOUS chunk to reach ffmpeg, then hands this one to a
    /// background queue and returns. The caller synthesizes the next
    /// sentence while ffmpeg filters this one, instead of the two taking
    /// turns (measured: the coupled loop ran a 90x engine at 29x, because
    /// the clean-up filter chain alone runs ~64x at 44.1 kHz). At most one
    /// chunk is in flight, so memory stays bounded. One producer per encoder.
    func enqueueWrite(_ data: Data) async throws {
        try await drainWrites()
        try Task.checkCancellation()
        guard !data.isEmpty else { return }
        let handle = stdinPipe.fileHandleForWriting
        let queue = writeQueue
        let task = Task<Void, Error> {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async {
                    do {
                        try handle.write(contentsOf: data)
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
        pendingWrite.withLock { $0 = task }
    }

    /// Waits until the chunk handed to `enqueueWrite` reached ffmpeg.
    func drainWrites() async throws {
        let pending = pendingWrite.withLock { current -> Task<Void, Error>? in
            defer { current = nil }
            return current
        }
        try await pending?.value
    }

    /// Float samples (-1…1) → 16-bit little-endian PCM, clipped, vectorized
    /// (the per-sample Data.append loop cost noticeable time per sentence).
    static func pcm16(_ samples: [Float], appendingSilenceSamples silence: Int = 0) -> Data {
        let count = samples.count
        var data = Data(count: (count + max(0, silence)) * 2)
        guard count > 0 else { return data }
        var scaled = [Float](repeating: 0, count: count)
        var low: Float = -1, high: Float = 1, scale: Float = 32767
        vDSP_vclip(samples, 1, &low, &high, &scaled, 1, vDSP_Length(count))
        vDSP_vsmul(scaled, 1, &scale, &scaled, 1, vDSP_Length(count))
        data.withUnsafeMutableBytes { raw in
            let ints = raw.bindMemory(to: Int16.self)
            vDSP_vfix16(scaled, 1, ints.baseAddress!, 1, vDSP_Length(count))
        }
        return data
    }

    /// Closes the PCM input and waits for ffmpeg to finalize the file.
    /// Returns the encoded duration in seconds. Throws if ffmpeg failed or
    /// no PCM was ever written.
    func finish() async throws -> Double {
        try await drainWrites()
        stdinPipe.fileHandleForWriting.closeFile()
        try Task.checkCancellation()

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let alreadyTerminated = state.withLock { current -> Bool in
                    if current.terminated { return true }
                    current.continuation = continuation
                    return false
                }
                if alreadyTerminated { continuation.resume() }
            }
        } onCancel: {
            abort()
        }

        let (status, lines, loudnessLines) = state.withLock { ($0.exitStatus, $0.errorLines, $0.loudnessLines) }
        let stage = Self.stageURL(for: outputURL)
        guard status == 0 else {
            try? FileManager.default.removeItem(at: outputURL)
            try? FileManager.default.removeItem(at: stage)
            throw EncoderError.ffmpegFailed(lines.joined(separator: "\n"))
        }
        if AudioPolish.usesCalmPass(settings) {
            guard let size = try? FileManager.default.attributesOfItem(atPath: stage.path)[.size] as? Int, size > 1000 else {
                try? FileManager.default.removeItem(at: stage)
                throw EncoderError.noAudio
            }
            do {
                try await Self.encodeCalm(stage: stage, outputURL: outputURL, settings: settings,
                                          measured: AudioPolish.parseLoudness(loudnessLines))
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
                throw error
            }
        }
        guard let size = try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int, size > 2000 else {
            try? FileManager.default.removeItem(at: outputURL)
            throw EncoderError.noAudio
        }
        let duration = try await WaveFileInspector.durationSeconds(url: outputURL)
        guard duration > 0.10 else {
            try? FileManager.default.removeItem(at: outputURL)
            throw EncoderError.noAudio
        }
        return duration
    }

    /// Kills ffmpeg and removes the partial output file (cancellation or
    /// producer failure). No-op if the encode already finished cleanly.
    func abort() {
        let alreadyTerminated = state.withLock { $0.terminated }
        if !alreadyTerminated, process.isRunning {
            process.terminate()
        }
        try? FileManager.default.removeItem(at: outputURL)
        try? FileManager.default.removeItem(at: Self.stageURL(for: outputURL))
    }
}
