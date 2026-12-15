#if DEBUG
import Foundation

/// DEBUG-only (v4/v5): renders the bundled voice samples with the real
/// engines — `abfcmd buildSamples=<dir>`; `scripts/build_voice_samples.sh`
/// copies the result into Resources/VoiceSamples. Single-pass Apple `aac_at`
/// (CVBR 64 kbit/s) at native sample rate with calm loudness normalization
/// (-18 LUFS, -1.5 dBTP true-peak limiter) and sibilance-taming polish so
/// every voice in the gallery plays at one consistent, clean level.
enum VoiceSampleBuilder {
    static func build(into directory: URL, settings base: AppSettings, only engines: Set<TTSEngineID>? = nil, forceRebuild: Bool = false) async {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let logURL = directory.appendingPathComponent("build.log")
        let stateLock = LockedBox<[String: VoiceSampleLibrary.Entry]>(
            (try? JSONDecoder().decode([String: VoiceSampleLibrary.Entry].self, from: Data(contentsOf: directory.appendingPathComponent("voice_samples.json")))) ?? [:]
        )
        let logLock = LockedBox<Int>(0)
        let log: @Sendable (String) -> Void = { line in
            logLock.withLock { _ in
                let entry = "\(Date()) \(line)\n"
                if let handle = try? FileHandle(forWritingTo: logURL) {
                    handle.seekToEndOfFile(); handle.write(Data(entry.utf8)); try? handle.close()
                } else {
                    try? entry.write(to: logURL, atomically: true, encoding: .utf8)
                }
            }
        }
        var mutableSettings = base
        mutableSettings.chapterLeadInMs = 150
        mutableSettings.chapterTailMs = 250
        mutableSettings.loudnessNormalizationEnabled = true
        mutableSettings.loudnessMode = .calm
        mutableSettings.loudnessTargetLUFS = -18.0
        mutableSettings.loudnessTruePeakDB = -1.5
        mutableSettings.audioEnhancementEnabled = true
        mutableSettings.aacBitrateKbps = 64
        let settings = mutableSettings
        guard let ffmpeg = await FFmpegLocator.resolveAsync(settings: settings) else { log("ERROR kein ffmpeg"); return }

        let indexURL = directory.appendingPathComponent("voice_samples.json")
        let profiles = VoiceCatalog.allProfiles.filter {
            $0.id.engine != .appleSystem && !$0.id.voice.hasPrefix("clone:") && (engines?.contains($0.id.engine) ?? true)
        }
        log("START \(profiles.count) Stimmen (force=\(forceRebuild), aac=\(AudioPolish.preferredAACEncoder(ffmpeg: ffmpeg)))")

        let renderList: @Sendable ([VoiceProfile]) async -> Void = { list in
            let localFM = FileManager.default
            for profile in list {
                let key = VoiceSampleLibrary.key(profile.id)
                let file = VoiceSampleLibrary.fileName(profile.id)
                let target = directory.appendingPathComponent(file)
                let alreadyCurrent = stateLock.withLock { $0[key]?.text == profile.sampleText }
                if !forceRebuild, alreadyCurrent, localFM.fileExists(atPath: target.path) { continue }
                let engine = TTSEngineFactory.engine(for: profile.id.engine, settings: settings)
                var temporaryPiperVoice = false
                if profile.id.engine == .piper, PiperEnvironmentManager.shared.isEnvironmentReady(),
                   !PiperEnvironmentManager.shared.isVoiceDownloaded(profile.id.voice),
                   let voice = PiperVoiceCatalog.voice(id: profile.id.voice) {
                    temporaryPiperVoice = (try? await PiperEnvironmentManager.shared.downloadVoice(voice) { _ in }) != nil
                }
                defer {
                    if temporaryPiperVoice {
                        try? localFM.removeItem(at: PiperEnvironmentManager.shared.onnxURL(for: profile.id.voice))
                        try? localFM.removeItem(at: PiperEnvironmentManager.shared.onnxConfigURL(for: profile.id.voice))
                    }
                }
                guard await engine.isReady(voice: profile.id.voice) else { log("SKIP \(key) (nicht eingerichtet)"); continue }
                let temp = localFM.temporaryDirectory.appendingPathComponent("abf-sample-\(UUID().uuidString).m4a")
                defer { try? localFM.removeItem(at: temp) }
                do {
                    _ = try await engine.synthesize(text: profile.sampleText, voice: profile.id.voice,
                                                    speed: settings.defaultSpeed(for: profile.id.engine), outputURL: temp, onProgress: { _ in })
                    try? localFM.removeItem(at: target)
                    // Lossless remux only (strip metadata) — single-pass calm-normalized Apple aac_at 64 kbit/s.
                    try await FFmpegRunner.run(executable: ffmpeg, arguments: [
                        "-y", "-loglevel", "error", "-i", temp.path,
                        "-c:a", "copy", "-map_metadata", "-1", target.path,
                    ])
                    let snapshot = stateLock.withLock { idx -> [String: VoiceSampleLibrary.Entry] in
                        idx[key] = VoiceSampleLibrary.Entry(file: file, text: profile.sampleText)
                        return idx
                    }
                    if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: indexURL, options: .atomic) }
                    log("OK \(key)")
                } catch {
                    log("FAIL \(key): \(error.localizedDescription)")
                }
            }
        }

        // Run CPU-only Pocket TTS in parallel with GPU/ANE engines (zero contention, ~2× faster).
        let pocketProfiles = profiles.filter { $0.id.engine == .pocketTTS }
        let otherProfiles = profiles.filter { $0.id.engine != .pocketTTS }
        await withTaskGroup(of: Void.self) { group in
            if !pocketProfiles.isEmpty { group.addTask { await renderList(pocketProfiles) } }
            if !otherProfiles.isEmpty { group.addTask { await renderList(otherProfiles) } }
        }

        let totalCount = stateLock.withLock { $0.count }
        log("DONE \(totalCount) Hörproben")
    }
}
#endif
