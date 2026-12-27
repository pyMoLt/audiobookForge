import Foundation

struct SupertonicEngine: TTSEngine {
    let id: TTSEngineID = .supertonic3
    let settings: AppSettings
    let environment: SupertonicEnvironmentManager

    /// Named built-in speakers of Supertonic 3 (M1–M5, F1–F5).
    static let speakerNames: [(id: String, name: String, female: Bool, featured: Bool)] = [
        ("M1", "Henrik", false, true),
        ("M2", "Jakob", false, false),
        ("M3", "Simon", false, false),
        ("M4", "Niklas", false, false),
        ("M5", "David", false, false),
        ("F1", "Clara", true, true),
        ("F2", "Hannah", true, false),
        ("F3", "Maren", true, false),
        ("F4", "Sofie", true, false),
        ("F5", "Elena", true, false),
    ]

    /// Parses either bare `"M1"` (German / auto-detected) or language-prefixed `"en/M1"`.
    static func parseVoice(_ voice: String) -> (language: String?, styleID: String) {
        if let slash = voice.firstIndex(of: "/") {
            let lang = String(voice[..<slash])
            let style = String(voice[voice.index(after: slash)...])
            return (lang.isEmpty ? nil : lang, style)
        }
        return (nil, voice)
    }

    func availableVoices() -> [TTSVoiceOption] {
        Self.speakerNames.map {
            TTSVoiceOption(id: $0.id, displayName: "\($0.name) (\($0.id), \($0.female ? "weiblich" : "männlich"))")
        }
    }

    /// CoreML / Neural Engine (FluidAudio) when installed — 116x+ and the
    /// most battery-friendly path; otherwise the MLX bridge as before.
    var coreML: SupertonicCoreMLRuntime = .shared
    var usesCoreML: Bool { coreML.isInstalled }

    func isReady() async -> Bool { usesCoreML || environment.isReady() }

    func isReady(voice: String) async -> Bool {
        let styleID = Self.parseVoice(voice).styleID
        guard Self.speakerNames.contains(where: { $0.id == styleID }) else { return false }
        if usesCoreML { return true }
        return environment.isReady()
            && FileManager.default.fileExists(atPath: environment.modelDirectory.appendingPathComponent("voice_styles/\(styleID).json").path)
    }

    func synthesize(
        text: String,
        voice: String,
        speed: Double,
        outputURL: URL,
        onProgress: @escaping @Sendable (TTSProgressEvent) -> Void
    ) async throws -> TTSSynthesisResult {
        guard await isReady(voice: voice) else {
            throw TTSEngineError.notReady("Supertonic 3 MLX oder Stimme \(voice) fehlt. Bitte in den Einstellungen einrichten.")
        }
        try Task.checkCancellation()
        if usesCoreML {
            return try await synthesizeCoreML(text: text, voice: voice, speed: speed, outputURL: outputURL, onProgress: onProgress)
        }
        let bridge = BridgeEnvironmentManager.shared
        guard let script = Bundle.main.url(forResource: "supertonic_bridge", withExtension: "py", subdirectory: "Bridge")
            ?? Bundle.main.url(forResource: "supertonic_bridge", withExtension: "py") else {
            throw BridgeEnvironmentError.resourcesMissing
        }

        let textURL = FileManager.default.temporaryDirectory.appendingPathComponent("AudiobookForge-supertonic-\(UUID().uuidString).txt")
        try text.write(to: textURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: textURL) }
        let segmentsURL = outputURL.deletingPathExtension().appendingPathExtension("segments.json")
        defer { try? FileManager.default.removeItem(at: segmentsURL) }

        let parsed = Self.parseVoice(voice)
        let process = Process()
        process.executableURL = bridge.pythonExecutableURL
        process.environment = NetworkPolicy.offline()
        process.arguments = [
            script.path,
            "--text-file", textURL.path,
            "--model", environment.modelDirectory.path,
            "--runtime", environment.runtimeDirectory.path,
            "--voice", parsed.styleID,
            "--speed", String(speed),
            "--steps", String(settings.supertonicSteps),
            "--chunk-characters", String(settings.supertonicChunkCharacters),
            "--pause-seconds", String(settings.supertonicPauseSeconds),
            "--segments-json", segmentsURL.path,
        ]

        // The bridge streams raw s16le PCM on stdout; ffmpeg (started once
        // SAMPLE_RATE arrives on stderr) consumes it kernel-side and writes
        // only the small compressed chapter file.
        let pcmPipe = Pipe()
        process.standardOutput = pcmPipe

        struct BridgeState {
            var duration = 0.0
            var count = 0
            var errorMessage: String?
            var encoder: ChapterAudioEncoder?
            var lineBuffer = ""
            var tail = ProcessTail()
        }
        let state = LockedBox(BridgeState())
        let cancelled = LockedBox(false)
        let processBox = LockedBox(process)

        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            let completeLines: [String] = state.withLock { current in
                current.lineBuffer += text
                var lines: [String] = []
                while let newlineRange = current.lineBuffer.range(of: "\n") {
                    let line = String(current.lineBuffer[current.lineBuffer.startIndex..<newlineRange.lowerBound])
                    current.lineBuffer.removeSubrange(current.lineBuffer.startIndex..<newlineRange.upperBound)
                    lines.append(line)
                }
                return lines
            }

            for line in completeLines {
                if line == "MODEL_LOADED" {
                    onProgress(.modelLoaded)
                } else if line.hasPrefix("SAMPLE_RATE ") {
                    if let rate = Int(line.dropFirst("SAMPLE_RATE ".count)) {
                        do {
                            let encoder = try ChapterAudioEncoder.start(sampleRate: rate, outputURL: outputURL, settings: settings, stdinPipe: pcmPipe)
                            state.withLock { $0.encoder = encoder }
                        } catch {
                            // Without ffmpeg the pipe has no reader — kill
                            // the bridge now instead of letting it block on
                            // a full pipe buffer forever.
                            state.withLock { $0.errorMessage = "ffmpeg konnte nicht gestartet werden: \(error.localizedDescription)" }
                            processBox.withLock { if $0.isRunning { $0.terminate() } }
                        }
                    }
                } else if line.hasPrefix("SEGMENTS_TOTAL "), let total = Int(line.dropFirst("SEGMENTS_TOTAL ".count)) {
                    onProgress(.plannedSegments(total))
                } else if line.hasPrefix("SEGMENT_DONE ") {
                    let fields = line.split(separator: " ")
                    if fields.count == 3, let index = Int(fields[1]), let duration = Double(fields[2]) {
                        state.withLock { $0.count = max($0.count, index + 1) }
                        onProgress(.segmentDone(index: index, durationSeconds: duration))
                    }
                } else if line.hasPrefix("DONE ") {
                    let fields = line.split(separator: " ")
                    if fields.count == 3, let duration = Double(fields[1]), let count = Int(fields[2]) {
                        state.withLock {
                            $0.duration = duration
                            $0.count = count
                        }
                    }
                } else if line.hasPrefix("ERROR ") {
                    let message = String(line.dropFirst("ERROR ".count))
                    state.withLock { $0.errorMessage = message }
                } else {
                    state.withLock { $0.tail.note(line) }
                }
            }
        }

        try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { proc in
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                let errorMessage = state.withLock { $0.errorMessage }
                if cancelled.withLock({ $0 }) {
                    state.withLock { $0.encoder?.abort() }
                    continuation.resume(throwing: CancellationError())
                } else if proc.terminationStatus == 0, errorMessage == nil {
                    continuation.resume()
                } else {
                    // Producer died mid-stream: ffmpeg must not keep a
                    // partial chapter file around.
                    state.withLock { $0.encoder?.abort() }
                    continuation.resume(throwing: TTSEngineError.processFailed(errorMessage ?? state.withLock { $0.tail.message(exitCode: proc.terminationStatus) }))
                }
            }

            do {
                process.applyPowerProfile()
                try process.run()
                if cancelled.withLock({ $0 }) { process.terminate() }
            } catch {
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
          }
        } onCancel: {
            cancelled.withLock { $0 = true }
            processBox.withLock { if $0.isRunning { $0.terminate() } }
            state.withLock { $0.encoder?.abort() }
        }

        let encoder = state.withLock { $0.encoder }
        guard let encoder else {
            let message = state.withLock { $0.errorMessage }
            throw TTSEngineError.processFailed(message ?? "Die Bridge hat keine SAMPLE_RATE-Zeile gesendet — keine PCM-Daten kodiert.")
        }
        let duration = try await encoder.finish()

        struct SegmentFile: Decodable { let segments: [TTSSegment] }
        let segments = (try? Data(contentsOf: segmentsURL)).flatMap { try? JSONDecoder().decode(SegmentFile.self, from: $0).segments }
        let finalCount = state.withLock { $0.count }
        return TTSSynthesisResult(audioFileURL: outputURL, durationSeconds: duration,
                                  segmentCount: segments?.count ?? finalCount, segments: segments)
    }

    // MARK: - CoreML

    /// Same pause plan and read-along segments as the other in-process engines;
    /// each segment is synthesized on the Neural Engine and streamed into the
    /// chapter encoder.
    private func synthesizeCoreML(
        text: String, voice: String, speed: Double, outputURL: URL,
        onProgress: @escaping @Sendable (TTSProgressEvent) -> Void
    ) async throws -> TTSSynthesisResult {
        let planned = PausePlanner.plan(text)
        let sentences = planned.map(\.text)
        guard !sentences.isEmpty else { throw TTSEngineError.processFailed("Kein Text zum Vorlesen gefunden.") }
        let pausePlan = PausePlanner.pausePlan(for: planned, determinismKey: outputURL.path, settings: settings)
        let parsed = Self.parseVoice(voice)
        let language = parsed.language ?? String((LanguageDetector.detectLanguageCode(sampleText: text) ?? "de").prefix(2))
        let rate = SupertonicCoreMLRuntime.sampleRate

        onProgress(.modelLoaded)
        onProgress(.plannedSegments(sentences.count))
        let encoder = try ChapterAudioEncoder.start(sampleRate: rate, outputURL: outputURL, settings: settings, stdinPipe: Pipe())
        func silence(_ milliseconds: Int) -> Data { Data(count: rate * milliseconds / 1000 * 2) }
        do {
            var segments: [TTSSegment] = []
            var cumulative = 0.0
            if pausePlan.leadInMs > 0 {
                try await encoder.enqueueWrite(silence(pausePlan.leadInMs))
                cumulative += Double(pausePlan.leadInMs) / 1000
            }
            for (index, sentence) in sentences.enumerated() {
                try Task.checkCancellation()
                let segStart = Date()
                let samples = try await coreML.synthesize(sentence, voice: parsed.styleID, language: language,
                                                          steps: settings.supertonicSteps, speed: speed)
                let pauseMs = index < pausePlan.pauseAfterMs.count ? pausePlan.pauseAfterMs[index] : 0
                let pauseSamples = max(0, rate * pauseMs / 1000)
                // Sentence + following pause in one chunk, written behind
                // while the next sentence is synthesized.
                try await encoder.enqueueWrite(ChapterAudioEncoder.pcm16(samples, appendingSilenceSamples: pauseSamples))
                let duration = Double(samples.count + pauseSamples) / Double(rate)
                segments.append(TTSSegment(index: index, startSeconds: cumulative, durationSeconds: duration, text: sentence))
                cumulative += duration
                onProgress(.segmentDone(index: index, durationSeconds: duration))
                if PowerProfile.current == .saver {
                    let duty = PowerProfile.currentSaverBudget.dutyCyclePercent
                    if duty >= 10 && duty < 100 {
                        let segDt = Date().timeIntervalSince(segStart)
                        let cooldown = min(1.5, segDt * Double(100 - duty) / Double(duty))
                        if cooldown > 0.005 {
                            try? await Task.sleep(for: .seconds(cooldown))
                        }
                    }
                }
            }
            if pausePlan.tailMs > 0 { try await encoder.enqueueWrite(silence(pausePlan.tailMs)) }
            let total = try await encoder.finish()
            return TTSSynthesisResult(audioFileURL: outputURL, durationSeconds: total, segmentCount: sentences.count, segments: segments)
        } catch {
            encoder.abort()
            throw error
        }
    }
}
