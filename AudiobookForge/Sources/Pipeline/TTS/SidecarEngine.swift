import Foundation

/// v5 engines on their own Python venv (see `SidecarEnvironment`):
/// Kitten TTS 2 nano (ONNX, CPU) and kikiri-de (PyTorch, Metal/MPS).
/// Voice ids: Kitten "<lang>/<Name>" (the voice decides the language),
/// kikiri "Heinrich" / "Anna".
struct SidecarEngine: TTSEngine {
    let id: TTSEngineID
    let settings: AppSettings
    let environment: SidecarEnvironment

    init(id: TTSEngineID, settings: AppSettings, environment: SidecarEnvironment? = nil) {
        self.id = id
        self.settings = settings
        self.environment = environment ?? (id == .kikiri ? .kikiri : .kitten)
    }

    /// Kitten TTS 2 nano voices per language (model card, 2026-11-18).
    static let kittenVoices: [(language: String, name: String, female: Bool)] = [
        ("de", "Paul", false), ("de", "Lukas", false), ("de", "Anna", true), ("de", "Mia", true),
        ("en", "Otis", false), ("en", "Vincent", false), ("en", "Max", false), ("en", "Danny", false),
        ("en", "Eleanor", true), ("en", "Martha", true), ("en", "Serena", true), ("en", "Iris", true), ("en", "Grace", true), ("en", "Edith", true),
        ("fr", "Gabriel", false), ("fr", "Nicolas", false), ("fr", "Juliette", true),
        ("es", "Pablo", false), ("es", "Mateo", false), ("es", "Sofia", true), ("es", "Elena", true),
        ("it", "Alessandro", false), ("it", "Giorgio", false), ("it", "Davide", false), ("it", "Francesca", true),
    ]

    static let kikiriVoices: [(name: String, female: Bool)] = [("Heinrich", false), ("Anna", true)]

    func availableVoices() -> [TTSVoiceOption] {
        if id == .kikiri {
            return Self.kikiriVoices.map { TTSVoiceOption(id: $0.name, displayName: "\($0.name) (DE, \($0.female ? "weiblich" : "männlich"))") }
        }
        return Self.kittenVoices.map { voice in
            TTSVoiceOption(id: "\(voice.language)/\(voice.name)", displayName: "\(voice.name) (\(voice.language), \(voice.female ? "weiblich" : "männlich"))")
        }
    }

    /// Language and engine-side voice name of a voice id.
    func resolve(_ voice: String) -> (language: String, name: String) {
        if id == .kikiri { return ("de", voice) }
        return PhononEngine.split(voice)
    }

    func isReady() async -> Bool { environment.isEnvironmentReady() && !environment.installedLanguages.isEmpty }

    func isReady(voice: String) async -> Bool {
        let (language, name) = resolve(voice)
        guard availableVoices().contains(where: { $0.id == voice }) || (id == .kikiri && Self.kikiriVoices.contains { $0.name == name }) else { return false }
        return environment.isReady(language: language)
    }

    func synthesize(
        text: String,
        voice: String,
        speed: Double,
        outputURL: URL,
        onProgress: @escaping @Sendable (TTSProgressEvent) -> Void
    ) async throws -> TTSSynthesisResult {
        guard await isReady(voice: voice) else {
            throw TTSEngineError.notReady(String(format: L("%@ ist nicht eingerichtet. Bitte unter Einstellungen → Engines & Downloads laden."), id.shortName) + " (\(voice))")
        }
        let (_, name) = resolve(voice)
        let script = try environment.bridgeScriptURL()
        let plan = BridgeSpeechPlan(text: text, determinismKey: outputURL.path, settings: settings)
        guard !plan.segments.isEmpty else { throw TTSEngineError.processFailed("Kein Text zum Vorlesen gefunden.") }
        let planURL = try plan.write()
        defer { try? FileManager.default.removeItem(at: planURL) }
        let segmentsURL = outputURL.deletingPathExtension().appendingPathExtension("segments.json")
        defer { try? FileManager.default.removeItem(at: segmentsURL) }

        var arguments = ["-I", script.path, "--plan", planURL.path, "--segments-json", segmentsURL.path, "--voice", name]
        if abs(speed - 1.0) > 0.01 { arguments += ["--speed", String(format: "%.2f", speed)] }
        if id == .kikiri { arguments += ["--threads", "1"] }
        if id == .kitten {
            arguments += ["--threads", String(CPUShare.threadsPerWorker(workers: PowerProfile.current.ttsWorkers(userSetting: settings.ttsWorkers(for: .kitten))))]
        }
        return try await PCMBridgeRunner.run(
            executable: environment.pythonExecutableURL,
            arguments: arguments,
            environment: environment.processEnvironment(),
            segmentsURL: segmentsURL,
            outputURL: outputURL,
            settings: settings,
            onProgress: onProgress
        )
    }

    /// Gallery entries.
    static var profiles: [VoiceProfile] {
        let kitten = kittenVoices.map { voice in
            VoiceProfile(id: VoiceID(engine: .kitten, voice: "\(voice.language)/\(voice.name)"), displayName: voice.name, languageCode: voice.language,
                         gender: voice.female ? .female : .male, tags: [], quality: .good, sampleText: VoiceCatalog.sample(for: voice.language),
                         featured: voice.language == "de" || ["Otis", "Eleanor"].contains(voice.name))
        }
        let kikiri = kikiriVoices.map { voice in
            VoiceProfile(id: VoiceID(engine: .kikiri, voice: voice.name), displayName: voice.name, languageCode: "de",
                         gender: voice.female ? .female : .male, tags: [], quality: .good, sampleText: VoiceCatalog.germanSampleText, featured: true)
        }
        return kitten + kikiri
    }
}
