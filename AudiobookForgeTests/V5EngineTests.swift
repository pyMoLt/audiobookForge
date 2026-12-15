import XCTest
@testable import AudiobookForge

/// v5 engines (user decision 2026-12-15): ZONOS3-Mini, Ming-3.0-tts, VoxCPM2,
/// Reverb-TTS on one mlx-audio bridge; Kokoro Kerstin/Anna; licence and
/// backend metadata; runtime update detection. Runs offline (temp dirs).
final class V5EngineTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("v5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testNewEngineIDsRoundTripAndMetadata() throws {
        for engine in [TTSEngineID.zonos3, .ming3, .voxCPM2, .reverb] {
            XCTAssertEqual(try JSONDecoder().decode(TTSEngineID.self, from: JSONEncoder().encode(engine)), engine)
            XCTAssertNotNil(MLXAudioModels.spec(for: engine), "\(engine) hat eine Modellbeschreibung")
            XCTAssertTrue(engine.supportsCloning, "\(engine) klont")
            XCTAssertFalse(engine.portrait.isEmpty)
            XCTAssertTrue(engine.backendSummary.contains("MLX"))
            XCTAssertTrue(engine.recommendedWorkers >= 1 && engine.recommendedWorkers <= engine.maxWorkers)
            XCTAssertFalse(engine.isPreV4)
        }
        XCTAssertTrue(TTSEngineID.voxCPM2.supportsVoiceDesign)
        XCTAssertTrue(TTSEngineID.ming3.supportsVoiceDesign)
        XCTAssertFalse(TTSEngineID.zonos3.supportsVoiceDesign)
        XCTAssertFalse(TTSEngineID.voxCPM2.hasBuiltInVoices, "VoxCPM2 nur Klon/Entwurf")
        XCTAssertTrue(TTSEngineID.reverb.hasBuiltInVoices)
    }

    func testLicenseUseMarksNonCommercialEngines() {
        XCTAssertEqual(TTSEngineID.reverb.licenseUse, .nonCommercial)
        XCTAssertEqual(TTSEngineID.phonon.licenseUse, .nonCommercial)
        XCTAssertEqual(TTSEngineID.omniVoice.licenseUse, .nonCommercial, "OmniVoice-Gewichte sind CC BY-NC")
        XCTAssertEqual(TTSEngineID.zonos3.licenseUse, .commercial)
        XCTAssertEqual(TTSEngineID.ming3.licenseUse, .commercial)
        XCTAssertEqual(TTSEngineID.voxCPM2.licenseUse, .commercial)
        XCTAssertTrue(TTSEngineID.pocketTTS.licenseUse.allowsCommercialUse)
        XCTAssertFalse(TTSEngineID.reverb.licenseUse.allowsCommercialUse)
        for engine in TTSEngineID.allCases { XCTAssertFalse(engine.backendSummary.isEmpty, "\(engine) nennt sein Backend") }
    }

    func testCloneEnginesDefaultIsReverbAndLabelsMarkNonCommercial() throws {
        XCTAssertEqual(AppSettings().preferredCloneEngine, .reverb)
        XCTAssertEqual(TTSEngineID.cloneEngines.first, .reverb)
        XCTAssertTrue(TTSEngineID.cloneEngines.contains(.zonos3))
        XCTAssertTrue(TTSEngineID.cloneEngines.allSatisfy(\.supportsCloning))
        XCTAssertTrue(TTSEngineID.reverb.cloneLabel.contains("CC BY-NC"))
        XCTAssertTrue(TTSEngineID.zonos3.cloneLabel.contains("Apache 2.0"))
        XCTAssertTrue(TTSEngineID.pocketTTS.cloneMenuLabel.contains("CC BY 4.0"))
        // A stored choice survives decoding.
        let stored = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"preferredCloneEngine":"pocketTTS"}"#.utf8))
        XCTAssertEqual(stored.preferredCloneEngine, .pocketTTS)
    }

    func testVoiceIDsAndCatalogProfiles() {
        XCTAssertEqual(MLXAudioSpec.voiceID(language: "de", name: "wolfgang"), "de/wolfgang")
        XCTAssertEqual(MLXAudioModels.zonos3.split("de/wolfgang").name, "wolfgang")
        XCTAssertEqual(MLXAudioModels.zonos3.split("de/wolfgang").language, "de")
        XCTAssertEqual(MLXAudioModels.ming3.split("UK_George").language, "de", "Ohne Sprache gilt die erste Sprache")
        let profiles = VoiceCatalog.allProfiles
        XCTAssertNotNil(profiles.first { $0.id == VoiceID(engine: .zonos3, voice: "de/liesel") })
        XCTAssertNotNil(profiles.first { $0.id == VoiceID(engine: .ming3, voice: "en/US_Emma") })
        XCTAssertNotNil(profiles.first { $0.id == VoiceID(engine: .reverb, voice: "de/standard_male") })
        XCTAssertFalse(profiles.contains { $0.id.engine == .voxCPM2 }, "VoxCPM2 hat keine eingebauten Stimmen")
        // Every engine voice exists in its engine's voice list.
        for engine in [TTSEngineID.zonos3, .ming3, .reverb] {
            let ids = Set(TTSEngineFactory.availableVoices(for: engine).map(\.id))
            for profile in profiles where profile.id.engine == engine {
                XCTAssertTrue(ids.contains(profile.id.voice), "\(profile.id) fehlt in availableVoices")
            }
        }
    }

    func testDefaultVoicesAndStoredChoice() {
        var settings = AppSettings()
        XCTAssertEqual(settings.defaultVoice(for: .zonos3), "de/wolfgang")
        XCTAssertEqual(settings.defaultVoice(for: .reverb), "de/standard_male")
        XCTAssertEqual(settings.defaultVoice(for: .voxCPM2), "", "Klon-Engine ohne eingebaute Standardstimme")
        settings.setFallbackVoice(VoiceID(engine: .zonos3, voice: "de/liesel"))
        XCTAssertEqual(settings.ttsEngine, .zonos3)
        XCTAssertEqual(settings.defaultVoice(for: .zonos3), "de/liesel")
        let decoded = try? JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded?.defaultVoice(for: .zonos3), "de/liesel")
    }

    func testCloneArgumentsUseTranscriptAndContinuation() throws {
        let clones = VoiceCloneStore(root: tempRoot.appendingPathComponent("clones"))
        let audio = tempRoot.appendingPathComponent("ref.wav")
        try Data(repeating: 0, count: 64).write(to: audio)
        let clone = try clones.add(name: "Test", refText: "Guten Tag.", languageCode: "de-DE", audioURL: audio)
        let voice = "clone:\(clone.id.uuidString)"

        let vox = MLXAudioEngine(id: .voxCPM2, settings: AppSettings(), store: MLXModelStore(root: tempRoot), clones: clones)
        let (language, arguments) = try vox.voiceArguments(for: voice)
        XCTAssertEqual(language, "de")
        XCTAssertTrue(arguments.contains("--ref-audio"))
        XCTAssertEqual(arguments[arguments.firstIndex(of: "--ref-text")! + 1], "Guten Tag.")
        XCTAssertTrue(arguments.contains("--continuation"), "VoxCPM2 hält die Stimme mit Fortsetzungs-Prompt konstant")

        let zonos = MLXAudioEngine(id: .zonos3, settings: AppSettings(), store: MLXModelStore(root: tempRoot), clones: clones)
        XCTAssertFalse(try zonos.voiceArguments(for: voice).arguments.contains("--continuation"))
        XCTAssertEqual(try zonos.voiceArguments(for: "de/liesel").arguments, ["--voice", "liesel"])

        // Reverb needs the transcript.
        let silent = try clones.add(name: "Ohne Text", refText: "", languageCode: "de", audioURL: audio)
        let reverb = MLXAudioEngine(id: .reverb, settings: AppSettings(), store: MLXModelStore(root: tempRoot), clones: clones)
        XCTAssertThrowsError(try reverb.voiceArguments(for: "clone:\(silent.id.uuidString)"))
    }

    func testDesignedCloneKeepsDescriptionAndOldRecordsStillDecode() throws {
        let clones = VoiceCloneStore(root: tempRoot.appendingPathComponent("clones"))
        let audio = tempRoot.appendingPathComponent("cand.wav")
        try Data(repeating: 0, count: 64).write(to: audio)
        let designed = try clones.add(name: "Erzähler", refText: "Guten Tag.", languageCode: "de", audioURL: audio,
                                      voiceDescription: "ruhiger Erzähler, Mitte 40", designedWith: .voxCPM2)
        XCTAssertTrue(designed.isDesigned)
        XCTAssertEqual(VoiceCloneStore(root: tempRoot.appendingPathComponent("clones")).clone(id: designed.id)?.designedWith, .voxCPM2)
        // A clones.json from v4 (no design fields) still decodes.
        let legacy = #"[{"id":"\#(UUID().uuidString)","name":"Alt","languageCode":"de","refText":"","audioFileName":"x.wav","createdAt":0}]"#
        let decoded = try JSONDecoder().decode([VoiceClone].self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.first?.voiceDescription)
        XCTAssertFalse(decoded.first!.isDesigned)
    }

    func testRequiredComponentsAndModelStoreDetectsSnapshot() throws {
        let ids = EngineInventory.requiredComponentIDs(for: VoiceID(engine: .ming3, voice: "de/UK_George"), settings: AppSettings())
        XCTAssertEqual(ids, ["mlx.runtime", "ming3.model"])
        let store = MLXModelStore(root: tempRoot)
        let spec = MLXAudioModels.reverb
        XCTAssertFalse(store.isInstalled(spec))
        let snapshot = HFCacheJanitor.repoDirectory(spec.repo, hubRoot: store.hubCache)
            .appendingPathComponent("snapshots/\(spec.revision!)", isDirectory: true)
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: snapshot.appendingPathComponent("config.json"))
        XCTAssertFalse(store.isInstalled(spec), "Ohne Gewichte nicht installiert")
        try Data([0]).write(to: snapshot.appendingPathComponent("model.safetensors"))
        XCTAssertTrue(store.isInstalled(spec))
        XCTAssertEqual(store.processEnvironment()["HF_HUB_CACHE"], store.hubCache.path)
        XCTAssertEqual(store.processEnvironment()["HF_HUB_OFFLINE"], "1")
    }

    func testRuntimeVersionComparison() {
        XCTAssertEqual(EngineInventory.compareVersions("0.5.9", "0.6.11"), -1)
        XCTAssertEqual(EngineInventory.compareVersions("0.6.11", "0.6.11"), 0)
        XCTAssertEqual(EngineInventory.compareVersions("1.9.1", "1.8.0"), 1)
        XCTAssertEqual(EngineInventory.compareVersions("0.9.0rc1", "0.9.0"), 0)
        XCTAssertEqual(EngineInventory.compareVersions("4.0", "4.0.1"), -1)
        // isOutdated reads the dist-info folder of a venv.
        let venv = tempRoot.appendingPathComponent("venv")
        let site = venv.appendingPathComponent(".venv/lib/python3.12/site-packages")
        try? FileManager.default.createDirectory(at: site.appendingPathComponent("mlx_audio-0.5.9.dist-info"), withIntermediateDirectories: true)
        XCTAssertTrue(EngineInventory.isOutdated("mlx_audio", venv: venv))
        try? FileManager.default.removeItem(at: site.appendingPathComponent("mlx_audio-0.5.9.dist-info"))
        try? FileManager.default.createDirectory(at: site.appendingPathComponent("mlx_audio-0.6.11.dist-info"), withIntermediateDirectories: true)
        XCTAssertFalse(EngineInventory.isOutdated("mlx_audio", venv: venv))
    }

    func testGermanKokoroOffersKerstinAndAnna() {
        XCTAssertTrue(GermanKokoroEnvironmentManager.supportedVoices.contains("kerstin"))
        XCTAssertTrue(GermanKokoroEnvironmentManager.supportedVoices.contains("anna"))
        let voices = Set(TTSEngineFactory.availableVoices(for: .kokoroGerman).map(\.id))
        XCTAssertTrue(voices.isSuperset(of: ["martin", "victoria", "kerstin", "anna"]))
        XCTAssertNotNil(VoiceCatalog.profile(for: VoiceID(engine: .kokoroGerman, voice: "kerstin")))
        let ids = EngineInventory.requiredComponentIDs(for: VoiceID(engine: .kokoroGerman, voice: "anna"), settings: AppSettings())
        XCTAssertEqual(ids, ["mlx.runtime", "kokoroGerman.anna"])
    }

    func testNewBridgeScriptsAreValidPython() throws {
        for name in ["mlxaudio_bridge", "setup_hf_snapshot", "setup_german_kokoro"] {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("AudiobookForge/Resources/Bridge/\(name).py")
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), name)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-c", "import ast, sys; ast.parse(open(sys.argv[1]).read())", url.path]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, "\(name).py ist valides Python")
        }
    }

    // MARK: - Phase C/D

    func testSidecarEnginesMetadataVoicesAndComponents() {
        for engine in [TTSEngineID.kitten, .kikiri] {
            XCTAssertEqual(engine.licenseUse, .commercial)
            XCTAssertFalse(engine.supportsCloning)
            XCTAssertTrue(engine.recommendedWorkers <= engine.maxWorkers)
        }
        XCTAssertTrue(TTSEngineID.kitten.backendSummary.contains("ONNX"))
        XCTAssertTrue(TTSEngineID.kikiri.backendSummary.contains("PyTorch"))
        let kitten = Set(TTSEngineFactory.availableVoices(for: .kitten).map(\.id))
        XCTAssertTrue(kitten.isSuperset(of: ["de/Paul", "de/Anna", "en/Otis", "fr/Juliette", "es/Pablo", "it/Francesca"]))
        XCTAssertEqual(Set(TTSEngineFactory.availableVoices(for: .kikiri).map(\.id)), ["Heinrich", "Anna"])
        for profile in VoiceCatalog.allProfiles where [.kitten, .kikiri].contains(profile.id.engine) {
            let ids = Set(TTSEngineFactory.availableVoices(for: profile.id.engine).map(\.id))
            XCTAssertTrue(ids.contains(profile.id.voice), "\(profile.id)")
        }
        XCTAssertEqual(EngineInventory.requiredComponentIDs(for: VoiceID(engine: .kitten, voice: "fr/Gabriel"), settings: AppSettings()),
                       ["kitten.runtime", "kitten.model.fr"])
        XCTAssertEqual(EngineInventory.requiredComponentIDs(for: VoiceID(engine: .kikiri, voice: "Heinrich"), settings: AppSettings()),
                       ["kikiri.runtime", "kikiri.model.de"])
        XCTAssertEqual(AppSettings().defaultVoice(for: .kitten), "de/Paul")
        XCTAssertEqual(AppSettings().defaultVoice(for: .kikiri), "Heinrich")
    }

    func testSidecarEnvironmentTracksInstalledLanguages() throws {
        let env = SidecarEnvironment(profile: .kitten, root: tempRoot)
        XCTAssertEqual(env.installedLanguages, [])
        XCTAssertFalse(env.isEnvironmentReady())
        XCTAssertTrue(env.directory.path.hasSuffix("bridge_kitten"))
        try FileManager.default.createDirectory(at: env.modelsDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(["de", "en"]).write(to: env.modelsDirectory.appendingPathComponent("installed.json"))
        XCTAssertTrue(env.isModelReady("de"))
        XCTAssertFalse(env.isModelReady("fr"))
        try env.removeModel("en")
        XCTAssertEqual(env.installedLanguages, ["de"])
        try env.removeModel("de")
        XCTAssertFalse(FileManager.default.fileExists(atPath: env.modelsDirectory.path), "Letzte Sprache entfernt die Modelldateien")
        let kikiri = SidecarEnvironment(profile: .kikiri, root: tempRoot)
        XCTAssertEqual(kikiri.processEnvironment()["AUDIOSEAL_CACHE_DIR"], kikiri.modelsDirectory.appendingPathComponent("audioseal").path)
        XCTAssertEqual(kikiri.processEnvironment()["HF_HUB_OFFLINE"], "1")
    }

    func testSupertonicPrefersCoreMLComponent() {
        XCTAssertEqual(EngineInventory.requiredComponentIDs(for: VoiceID(engine: .supertonic3, voice: "M1"), settings: AppSettings()),
                       ["supertonic.coreml"])
        XCTAssertTrue(TTSEngineID.supertonic3.backendSummary.contains("CoreML"))
        let runtime = SupertonicCoreMLRuntime(root: tempRoot)
        XCTAssertFalse(runtime.isInstalled)
        XCTAssertTrue(runtime.directory.path.hasSuffix("models/supertonic-coreml"))
    }

    func testSupertonicTrimSilenceDropsPadding() {
        let rate = 1000 // 1 ms per sample
        let padded = Array(repeating: Float(0), count: 500)
            + Array(repeating: Float(0.25), count: 200)
            + Array(repeating: Float(0), count: 1000)
        let trimmed = SupertonicCoreMLRuntime.trimSilence(padded, sampleRate: rate, thresholdDB: -45, keepSeconds: 0.06)
        // 60 ms front + 200 ms speech + 60 ms tail ≈ 320 ms (window alignment 20 ms)
        XCTAssertLessThanOrEqual(trimmed.count, 360)
        XCTAssertGreaterThanOrEqual(trimmed.count, 300)
        // All-silence passes through unchanged.
        let silent = Array(repeating: Float(0), count: 400)
        XCTAssertEqual(SupertonicCoreMLRuntime.trimSilence(silent, sampleRate: rate).count, 400)
    }

    func testSidecarBridgesAreValidPython() throws {
        for name in ["kitten_bridge", "kikiri_bridge"] {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("AudiobookForge/Resources/Bridge/\(name).py")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-c", "import ast, sys; ast.parse(open(sys.argv[1]).read())", url.path]
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, name)
        }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AudiobookForge/Resources/Bridge/setup_sidecar_env.sh")
        let bash = Process()
        bash.executableURL = URL(fileURLWithPath: "/bin/bash")
        bash.arguments = ["-n", script.path]
        try bash.run()
        bash.waitUntilExit()
        XCTAssertEqual(bash.terminationStatus, 0, "setup_sidecar_env.sh Syntax")
    }

    // MARK: - Phase E (UI & LLM v5)

    func testCustomLLMEndpointAndQwen4ReasoningEffort() throws {
        CustomEndpointKeychain.keyOverride = .some("sk-test-secret")
        defer { CustomEndpointKeychain.keyOverride = nil }

        var settings = AppSettings()
        settings.llmProvider = .custom
        settings.customLLMBaseURL = "https://example.invalid/v1"
        settings.customLLMModel = "Qwen4-35B-A3B"
        settings.customLLMParallelRequests = 4
        XCTAssertEqual(settings.activeLLMBaseURL, "https://example.invalid/v1")
        XCTAssertEqual(settings.activeLLMAPIKey, "sk-test-secret")
        XCTAssertEqual(settings.activeLLMModel, "Qwen4-35B-A3B")
        XCTAssertEqual(settings.activeParallelRequests, 4)

        // Per-model override takes precedence over provider default and round-trips through JSON.
        var modelOpts = LLMGenerationOptions()
        modelOpts.thinkingMode = .on
        modelOpts.reasoningEffort = "xhigh"
        modelOpts.temperature = 1.0
        modelOpts.topP = 0.95
        modelOpts.presencePenalty = 0.0
        let key = try XCTUnwrap(settings.activePerModelGenerationKey)
        settings.llmPerModelGeneration[key] = modelOpts
        XCTAssertTrue(settings.hasActivePerModelGeneration)
        XCTAssertEqual(settings.activeGenerationOptions.reasoningEffort, "xhigh")

        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(roundTripped.llmProvider, .custom)
        XCTAssertEqual(roundTripped.customLLMBaseURL, "https://example.invalid/v1")
        XCTAssertEqual(roundTripped.customLLMModel, "Qwen4-35B-A3B")
        XCTAssertEqual(roundTripped.activeGenerationOptions.reasoningEffort, "xhigh")

        // Qwen 4 request body sends enable_thinking in chat_template_kwargs and xhigh in reasoning_effort.
        let client = LLMClient(settings: roundTripped, serverPreset: nil)
        let body = client.requestBody(messages: [["role": "user", "content": "Hi"]],
                                      model: "Qwen4-35B-A3B", purpose: .summary, inputCharacters: 100, contextWindow: 32768)
        XCTAssertEqual(body["reasoning_effort"] as? String, "xhigh")
        let kwargs = try XCTUnwrap(body["chat_template_kwargs"] as? [String: Bool])
        XCTAssertEqual(kwargs["enable_thinking"], true)
    }

    func testPerVoiceClonePreferredEngineAndOrigin() throws {
        let store = VoiceCloneStore(root: tempRoot.appendingPathComponent("clones-v5"))
        let wav = tempRoot.appendingPathComponent("sample.wav")
        try Data([0, 1, 2, 3]).write(to: wav)
        let clone = try store.add(name: "Erzähler", refText: "Hallo.", languageCode: "de", audioURL: wav,
                                  voiceDescription: "warm", designedWith: .voxCPM2, preferredEngine: .zonos3, origin: .designed)
        XCTAssertEqual(clone.resolvedOrigin, .designed)
        XCTAssertEqual(clone.effectiveEngine(fallback: .reverb), .zonos3)
        store.setPreferredEngine(id: clone.id, engine: nil)
        let reloaded = try XCTUnwrap(VoiceCloneStore(root: tempRoot.appendingPathComponent("clones-v5")).clone(id: clone.id))
        XCTAssertNil(reloaded.preferredEngine)
        XCTAssertEqual(reloaded.effectiveEngine(fallback: .reverb), .reverb)
    }

    func testSupertonicCoreMLReadyWithoutMLXAndLicenseLabels() {
        let coremlOnly = EngineStatus(engine: .supertonic3, version: "CoreML (FluidAudio 0.18.7)", components: [
            EngineComponent(id: "supertonic.coreml", kind: .model, title: "CoreML", installed: true, sizeBytes: 100),
            EngineComponent(id: "mlx.runtime", kind: .runtime, title: "MLX", installed: false, sizeBytes: 100),
            EngineComponent(id: "supertonic.model", kind: .model, title: "MLX-Modell", installed: false, sizeBytes: 100),
        ])
        XCTAssertTrue(coremlOnly.isReady, "Supertonic CoreML braucht keine MLX-Python-Laufzeit")
        for engine in TTSEngineID.allCases {
            XCTAssertFalse(engine.shortLicense.isEmpty, engine.rawValue)
        }
    }

    func testModelSchemaProfilesAndPreserveThinking() throws {
        // Schema inference across common model families
        XCTAssertEqual(LLMModelProfile.inferredSchema(from: "mlx-community/Qwen4-35B-A3B-UD-MLX-4bit"), "qwen4")
        XCTAssertEqual(LLMModelProfile.inferredSchema(from: "Qwen3.6-35B-A3B-UD-MLX-4bit"), "qwen3")
        XCTAssertEqual(LLMModelProfile.inferredSchema(from: "MiniMax-M2-4bit"), "minimax")
        XCTAssertEqual(LLMModelProfile.inferredSchema(from: "DeepSeek-R1-Distill-32B"), "deepseek")

        // Recommended template matches Qwen 4
        let qwen4 = try XCTUnwrap(LLMModelProfile.recommendedTemplate(for: "Qwen4-35B-A3B-UD-MLX-4bit"))
        XCTAssertEqual(qwen4.schemaPattern, "qwen4")
        XCTAssertEqual(qwen4.options.thinkingMode, .off)
        XCTAssertEqual(qwen4.options.preserveThinking, false)
        XCTAssertEqual(qwen4.options.presencePenalty, 1.5)

        // Profile overrides global settings; opt-out restores global settings
        var settings = AppSettings()
        settings.llmProvider = .omlx
        settings.omlxModel = "Qwen4-35B-A3B-UD-MLX-4bit"
        settings.omlxGeneration.temperature = 0.4
        settings.llmModelProfiles = [qwen4]

        XCTAssertEqual(settings.activeModelProfile?.id, qwen4.id)
        XCTAssertEqual(settings.activeGenerationOptions.temperature, 0.7)
        XCTAssertEqual(settings.activeGenerationOptions.presencePenalty, 1.5)

        let body = LLMClient(settings: settings, serverPreset: nil).requestBody(
            messages: [["role": "user", "content": "Test"]],
            model: settings.omlxModel, purpose: .summary, inputCharacters: 500, contextWindow: 32768
        )
        let kwargs = try XCTUnwrap(body["chat_template_kwargs"] as? [String: Bool])
        XCTAssertEqual(kwargs["enable_thinking"], false)
        XCTAssertEqual(kwargs["preserve_thinking"], false)

        // Opt-out falls back to global provider defaults
        let key = try XCTUnwrap(settings.activePerModelGenerationKey)
        settings.llmSchemaOptOutModels.append(key)
        XCTAssertNil(settings.activeModelProfile)
        XCTAssertEqual(settings.activeGenerationOptions.temperature, 0.4)
    }
}
