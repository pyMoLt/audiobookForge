import Foundation

/// The mlx-audio models — ZONOS3-Mini, Ming-3.0-tts, VoxCPM2 and
/// Reverb-TTS — through one shared bridge (`mlxaudio_bridge.py`) on the MLX
/// venv. Voice ids: "<lang>/<name>" (built-in voice) or "clone:<uuid>"
/// (a recorded, imported or designed voice from the VoiceCloneStore).
struct MLXAudioEngine: TTSEngine {
    let id: TTSEngineID
    let spec: MLXAudioSpec
    let settings: AppSettings
    var store: MLXModelStore = .shared
    var clones: VoiceCloneStore = .shared

    init(id: TTSEngineID, settings: AppSettings, store: MLXModelStore = .shared, clones: VoiceCloneStore = .shared) {
        self.id = id
        self.spec = MLXAudioModels.spec(for: id) ?? MLXAudioModels.zonos3
        self.settings = settings
        self.store = store
        self.clones = clones
    }

    func availableVoices() -> [TTSVoiceOption] {
        spec.voices.flatMap { voice in
            voice.languages.map { language in
                TTSVoiceOption(id: MLXAudioSpec.voiceID(language: language, name: voice.name),
                               displayName: "\(voice.displayName) (\(language), \(voice.gender == .female ? "weiblich" : "männlich"))")
            }
        }
    }

    func isReady() async -> Bool { store.isReady(spec) }

    func isReady(voice: String) async -> Bool {
        guard store.isReady(spec) else { return false }
        if voice.hasPrefix("clone:") {
            guard spec.supportsCloning, let clone = clones.clone(forVoice: voice), clones.audioURL(for: clone) != nil else { return false }
            return !spec.cloneNeedsTranscript || !clone.refText.isEmpty
        }
        let (language, name) = spec.split(voice)
        return spec.voices.contains { $0.name == name && $0.languages.contains(language) }
    }

    /// Bridge arguments that select the voice (built-in or cloned) and its language.
    func voiceArguments(for voice: String) throws -> (language: String, arguments: [String]) {
        if voice.hasPrefix("clone:") {
            guard spec.supportsCloning else { throw TTSEngineError.notReady("\(id.shortName) kann keine Stimmen klonen.") }
            guard let clone = clones.clone(forVoice: voice), let audio = clones.audioURL(for: clone) else {
                throw TTSEngineError.notReady("Eigene Stimme nicht gefunden: \(voice)")
            }
            if spec.cloneNeedsTranscript && clone.refText.isEmpty {
                throw TTSEngineError.notReady("\(id.shortName) braucht den Wortlaut der Aufnahme. Bitte bei der eigenen Stimme eintragen.")
            }
            var arguments = ["--ref-audio", audio.path]
            if !clone.refText.isEmpty { arguments += ["--ref-text", clone.refText] }
            if spec.cloneUsesContinuation && !clone.refText.isEmpty { arguments.append("--continuation") }
            let language = String(clone.languageCode.prefix(2))
            return (spec.languages.contains(language) ? language : (spec.languages.first ?? "de"), arguments)
        }
        let (language, name) = spec.split(voice)
        return (language, ["--voice", name])
    }

    func synthesize(
        text: String,
        voice: String,
        speed: Double,
        outputURL: URL,
        onProgress: @escaping @Sendable (TTSProgressEvent) -> Void
    ) async throws -> TTSSynthesisResult {
        guard await isReady(voice: voice), let model = store.modelDirectory(spec) else {
            throw TTSEngineError.notReady(String(format: L("%@ ist nicht eingerichtet. Bitte unter Einstellungen → Engines & Downloads laden."), id.shortName) + " (\(voice))")
        }
        let (language, voiceArguments) = try voiceArguments(for: voice)
        let script = try store.bridgeScriptURL()
        let plan = BridgeSpeechPlan(text: text, determinismKey: outputURL.path, settings: settings)
        guard !plan.segments.isEmpty else { throw TTSEngineError.processFailed("Kein Text zum Vorlesen gefunden.") }
        let planURL = try plan.write()
        defer { try? FileManager.default.removeItem(at: planURL) }
        let segmentsURL = outputURL.deletingPathExtension().appendingPathExtension("segments.json")
        defer { try? FileManager.default.removeItem(at: segmentsURL) }

        var arguments = ["-I", script.path, "--model", model.path, "--lang", language, "--plan", planURL.path,
                         "--segments-json", segmentsURL.path, "--seed", "7"] + voiceArguments
        if abs(speed - 1.0) > 0.01 { arguments += ["--speed", String(format: "%.2f", speed)] }
        if id == .reverb {
            if settings.reverbDiffusionSteps > 0 {
                arguments += ["--steps", String(settings.reverbDiffusionSteps)]
            }
            if settings.reverbMaxSegmentCharacters > 0 {
                arguments += ["--max-segment-chars", String(settings.reverbMaxSegmentCharacters)]
            }
        } else if spec.diffusionSteps > 0 {
            arguments += ["--steps", String(spec.diffusionSteps)]
        }
        return try await PCMBridgeRunner.run(
            executable: BridgeEnvironmentManager.shared.pythonExecutableURL,
            arguments: arguments,
            environment: store.processEnvironment(),
            segmentsURL: segmentsURL,
            outputURL: outputURL,
            settings: settings,
            onProgress: onProgress
        )
    }

    // MARK: - Voice design

    /// Sentence the design candidates speak; becomes the clone's transcript.
    static func designSentence(language: String) -> String {
        switch language {
        case "en": return "Hello, it's nice to have you here. Today I'll read you a short story, so make yourself comfortable."
        case "fr": return "Bonjour, je suis ravi de vous accueillir. Aujourd'hui, je vais vous lire une courte histoire."
        case "es": return "Hola, me alegra que esté aquí. Hoy le voy a leer una historia corta, así que póngase cómodo."
        case "it": return "Buongiorno, sono felice di averla qui. Oggi le leggerò una breve storia, si metta comodo."
        default: return "Guten Tag, schön, dass Sie da sind. Ich lese Ihnen heute eine kurze Geschichte vor, machen Sie es sich bequem."
        }
    }

    /// Renders `count` candidate recordings of a voice described in words.
    ///The chosen candidate is saved as a cloned voice — designing once
    /// and then cloning keeps the speaker constant across all sentences.
    func designCandidates(description: String, language: String, count: Int = 3, into directory: URL,
                          onOutput: @escaping @Sendable (String) -> Void = { _ in }) async throws -> [URL] {
        guard spec.supportsVoiceDesign else { throw TTSEngineError.notReady("\(id.shortName) kann keine Stimmen aus einer Beschreibung entwerfen.") }
        guard store.isReady(spec), let model = store.modelDirectory(spec) else {
            throw TTSEngineError.notReady(String(format: L("%@ ist nicht eingerichtet. Bitte unter Einstellungen → Engines & Downloads laden."), id.shortName))
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = try store.bridgeScriptURL()
        let candidates = LockedBox<[URL]>([])
        let lastError = LockedBox<String?>(nil)
        let status = try await ScriptRunner.run(
            executable: BridgeEnvironmentManager.shared.pythonExecutableURL,
            arguments: ["-I", script.path, "--model", model.path, "--lang", language, "--instruct", description,
                        "--design-dir", directory.path, "--design-count", String(count),
                        "--design-text", Self.designSentence(language: language), "--seed", "7"],
            environment: store.processEnvironment()
        ) { line in
            if line.hasPrefix("CANDIDATE ") {
                let parts = line.split(separator: " ", maxSplits: 2)
                if parts.count == 3 { candidates.withLock { $0.append(URL(fileURLWithPath: String(parts[2]))) } }
            }
            if line.hasPrefix("ERROR ") { lastError.withLock { $0 = String(line.dropFirst(6)) } }
            onOutput(line)
        }
        let result = candidates.withLock { $0 }
        guard status == 0, !result.isEmpty else {
            throw TTSEngineError.processFailed(lastError.withLock { $0 } ?? "Stimmentwurf fehlgeschlagen (Code \(status)).")
        }
        return result
    }
}
