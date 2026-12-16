import Foundation

/// Second `TTSEngine` implementation, proving the engine seam from
/// `TTSEngine.swift` is real: nothing outside this file (and
/// `PiperEnvironmentManager`) knows Piper exists. Piper is a native CLI
/// (via the `piper-tts` pip package) with pre-trained voices such as the
/// German "Thorsten" voices, downloaded on demand.
///
/// v5: speaks a whole chapter through `piper_bridge.py` (voice loaded once,
/// segments and pauses from the app's PausePlanner), with real per-segment
/// timing for the sentence-accurate playback position. Raw 16-bit PCM
/// streams straight from the bridge through ffmpeg's stdin — no WAV on disk.
struct PiperEngine: TTSEngine {
    let id: TTSEngineID = .piper

    private let settings: AppSettings
    private let environment: PiperEnvironmentManager

    init(settings: AppSettings, environment: PiperEnvironmentManager) {
        self.settings = settings
        self.environment = environment
    }

    func availableVoices() -> [TTSVoiceOption] {
        PiperVoiceCatalog.allVoices.map { TTSVoiceOption(id: $0.id, displayName: $0.displayName) }
    }

    func isReady() async -> Bool {
        environment.isEnvironmentReady() && environment.isVoiceDownloaded(settings.piperVoice)
    }

    func isReady(voice: String) async -> Bool {
        environment.isEnvironmentReady() && environment.isVoiceDownloaded(voice)
    }

    func synthesize(
        text: String,
        voice: String,
        speed: Double,
        outputURL: URL,
        onProgress: @escaping @Sendable (TTSProgressEvent) -> Void
    ) async throws -> TTSSynthesisResult {
        guard environment.isEnvironmentReady() else {
            throw TTSEngineError.notReady(L("Piper-Umgebung ist nicht eingerichtet. Bitte unter Einstellungen → Engines & Downloads einrichten."))
        }
        guard environment.isVoiceDownloaded(voice) else {
            throw TTSEngineError.notReady("Piper-Stimme '\(voice)' wurde noch nicht heruntergeladen.")
        }

        // v5: one bridge process per chapter loads the voice once and speaks
        // every planned segment (the app's PausePlanner decides segments and
        // pauses, like Phonon/Pocket). Before, one `piper` process per
        // sentence reloaded the ONNX voice each time: 38x in the app vs 74x
        // for the bridge with a single process (M5 Pro, 15.12.2026).
        let plan = BridgeSpeechPlan(text: text, determinismKey: outputURL.path, settings: settings)
        guard !plan.segments.isEmpty else {
            throw TTSEngineError.processFailed("Kein Text zum Vorlesen gefunden.")
        }
        let planURL = try plan.write()
        defer { try? FileManager.default.removeItem(at: planURL) }
        let segmentsURL = outputURL.deletingPathExtension().appendingPathExtension("segments.json")
        defer { try? FileManager.default.removeItem(at: segmentsURL) }

        let lengthScale = 1.0 / max(0.25, speed)
        var arguments = [
            "-I", try environment.bridgeScriptURL().path,
            "--plan", planURL.path,
            "--model", environment.onnxURL(for: voice).path,
            "--config", environment.onnxConfigURL(for: voice).path,
            "--length-scale", String(lengthScale),
            // "Lebendigkeit" (plan 8.5): prosodic variance / pronunciation
            // noise, editable in Erweitert.
            "--noise-scale", String(settings.piperNoiseScale),
            "--noise-w", String(settings.piperNoiseW),
            "--segments-json", segmentsURL.path,
        ]
        if let speaker = environment.speakerID(for: voice) { arguments += ["--speaker", String(speaker)] }
        arguments += ["--threads", String(CPUShare.threadsPerWorker(workers: PowerProfile.current.ttsWorkers(userSetting: settings.ttsWorkers(for: .piper))))]
        var processEnvironment = ProcessInfo.processInfo.environment
        processEnvironment["PYTHONWARNINGS"] = "ignore::DeprecationWarning"
        return try await PCMBridgeRunner.run(
            executable: environment.pythonExecutableURL,
            arguments: arguments,
            environment: NetworkPolicy.offline(processEnvironment),
            segmentsURL: segmentsURL,
            outputURL: outputURL,
            settings: settings,
            onProgress: onProgress
        )
    }

}
