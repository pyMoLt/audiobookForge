import XCTest
@testable import AudiobookForge
import PhononTTS

/// Phonon engine, per-engine parallelism, Hugging Face access mapping,
/// shared bridge speech plan. No network, no model, no bridge process.
final class V4EngineTests: XCTestCase {
    func testPhononVoiceIDSplitsLanguageAndName() {
        XCTAssertEqual(PhononEngine.split("de/Henrik").language, "de")
        XCTAssertEqual(PhononEngine.split("de/Henrik").name, "Henrik")
        XCTAssertEqual(PhononEngine.split("Henrik").language, "de")
    }

    func testPhononTempoMapsToClampedDurationDelta() {
        XCTAssertEqual(PhononEngine.durationDelta(forSpeed: 1.0), 0, accuracy: 1e-9)
        XCTAssertLessThan(PhononEngine.durationDelta(forSpeed: 1.25), 0)
        XCTAssertGreaterThan(PhononEngine.durationDelta(forSpeed: 0.85), 0)
        XCTAssertEqual(PhononEngine.durationDelta(forSpeed: 3.0), -0.6, accuracy: 1e-9)
        XCTAssertEqual(PhononEngine.durationDelta(forSpeed: 0.5), 0.3, accuracy: 1e-9)
    }

    func testPhononCatalogCoversFourLanguagesWithRanking() {
        let languages = Set(PhononVoice.catalog.map(\.language))
        XCTAssertEqual(languages, ["de", "en", "fr", "es"])
        XCTAssertEqual(PhononVoice.catalog.filter { $0.language == "de" }.count, 13)
        XCTAssertTrue(PhononVoice.catalog.contains { $0.id == "de/Henrik" })
        let featuredGerman = VoiceCatalog.allProfiles.filter { $0.id.engine == .phonon && $0.baseLanguage == "de" && $0.featured }
        XCTAssertEqual(featuredGerman.count, 4, "top two per gender")
    }

    func testPerEngineWorkersFallBackToLegacySettingForOldEngines() {
        var settings = AppSettings()
        settings.ttsParallelWorkers = 1
        XCTAssertEqual(settings.ttsWorkers(for: .kokoro), 1)
        // A fresh install (empty map, default global value) gets the measured
        // optimum right away — the same value a save + reload would seed.
        let fresh = AppSettings()
        let reloaded = try? JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(fresh))
        for engine in TTSEngineID.allCases {
            XCTAssertEqual(fresh.ttsWorkers(for: engine), reloaded?.ttsWorkers(for: engine), "\(engine.rawValue): frisch = neu geladen")
        }
        XCTAssertEqual(fresh.ttsWorkers(for: .supertonic3), fresh.recommendedWorkers(for: .supertonic3))
        XCTAssertEqual(fresh.ttsWorkers(for: .kokoroGerman), fresh.recommendedWorkers(for: .kokoroGerman))
        XCTAssertEqual(settings.ttsWorkers(for: .phonon), settings.recommendedWorkers(for: .phonon))
        settings.ttsWorkersByEngine["phonon"] = 6
        XCTAssertEqual(settings.ttsWorkers(for: .phonon), min(6, settings.maxSafeWorkers(for: .phonon)))
        settings.ttsWorkersByEngine["phonon"] = 99
        XCTAssertEqual(settings.ttsWorkers(for: .phonon), settings.maxSafeWorkers(for: .phonon))
    }

    func testSupertonicStepsDefaultAndMigration() throws {
        XCTAssertEqual(AppSettings().supertonicSteps, 8)
        // Revision 1 had forced 5 steps: back to 8.
        let forced = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"supertonicSteps": 5, "v5SpeedDefaultsRevision": 1}"#.utf8))
        XCTAssertEqual(forced.supertonicSteps, 8)
        // A choice made after revision 2 stays.
        let chosen = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"supertonicSteps": 5, "v5SpeedDefaultsRevision": 2}"#.utf8))
        XCTAssertEqual(chosen.supertonicSteps, 5)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"supertonicSteps": 12}"#.utf8))
        XCTAssertEqual(old.supertonicSteps, 12)
    }

    func testPerEngineWorkersSurviveEncoding() throws {
        var settings = AppSettings()
        settings.ttsWorkersByEngine = ["phonon": 5]
        settings.phononVoice = "fr/Noémie"
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.ttsWorkersByEngine, ["phonon": 5])
        XCTAssertEqual(decoded.phononVoice, "fr/Noémie")
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"ttsParallelWorkers": 3}"#.utf8))
        // Upgrade seeds max(old global value, measured optimum); later raised
        // the optimum for Piper/Kokoro/Supertonic to 4 (M5-Pro measurements).
        XCTAssertEqual(old.ttsWorkers(for: .piper), max(3, TTSEngineID.piper.recommendedWorkers))
        let lowOld = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"ttsParallelWorkers": 1}"#.utf8))
        XCTAssertEqual(lowOld.ttsWorkers(for: .kokoro), max(2, TTSEngineID.kokoro.recommendedWorkers), "v3-Maximal lief mit mind. 2 Workern — Upgrade behält das")
        XCTAssertEqual(lowOld.ttsWorkers(for: .omniVoice), 1)
        XCTAssertEqual(lowOld.ttsWorkers(for: .phonon), TTSEngineID.phonon.recommendedWorkers)
    }

    func testEnergyModesCapWorkers() {
        XCTAssertEqual(PowerMode.maximum.ttsWorkers(userSetting: 6), 6)
        XCTAssertEqual(PowerMode.balanced.ttsWorkers(userSetting: 6), 3)
        XCTAssertEqual(PowerMode.balanced.ttsWorkers(userSetting: 4), 2)
        XCTAssertEqual(PowerMode.balanced.ttsWorkers(userSetting: 1), 1)
        XCTAssertEqual(PowerMode.saver.ttsWorkers(userSetting: 6), 1)
    }

    func testHuggingFaceStatusMapping() {
        XCTAssertEqual(HuggingFaceAccount.accessState(statusCode: 200, hasToken: true), .granted)
        XCTAssertEqual(HuggingFaceAccount.accessState(statusCode: 302, hasToken: true), .granted)
        XCTAssertEqual(HuggingFaceAccount.accessState(statusCode: 403, hasToken: true), .termsRequired)
        XCTAssertEqual(HuggingFaceAccount.accessState(statusCode: 401, hasToken: false), .signedOut)
        XCTAssertEqual(HuggingFaceAccount.accessState(statusCode: 401, hasToken: true), .termsRequired)
        XCTAssertEqual(HuggingFaceAccount.accessState(statusCode: 500, hasToken: true), .unreachable)
    }

    func testDownloadEnvironmentCarriesTokenOnlyAsHFToken() {
        HuggingFaceAccount.tokenOverride = .some("hf_test")
        defer { HuggingFaceAccount.tokenOverride = nil }
        let env = HuggingFaceAccount.processEnvironment(base: ["PATH": "/usr/bin"])
        XCTAssertEqual(env["HF_TOKEN"], "hf_test")
        XCTAssertEqual(env["PATH"], "/usr/bin")
    }

    func testBridgeSpeechPlanMatchesPausePlanner() {
        let text = "Erster Satz. Zweiter Satz!\n\nNeuer Absatz mit einer Frage?"
        let plan = BridgeSpeechPlan(text: text, determinismKey: "k", settings: AppSettings())
        XCTAssertEqual(plan.segments, PausePlanner.plan(text).map(\.text))
        XCTAssertEqual(plan.pauses_ms.count, plan.segments.count)
    }

    func testPhononEnvironmentPathsAndReadiness() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("abf-phonon-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let env = PhononEnvironmentManager(root: root)
        XCTAssertFalse(env.isModelReady("de"))
        let dir = env.modelDirectory(for: "de")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["config.json", "tokenizer.json", "model.q8.gguf"] {
            try Data("x".utf8).write(to: dir.appendingPathComponent(name))
        }
        XCTAssertTrue(env.isModelReady("de"))
        XCTAssertEqual(env.installedLanguages, ["de"])
        try env.removeModel("de")
        XCTAssertFalse(env.isModelReady("de"))
    }

    func testRerunWritesIntoTheBooksOwnOutputFolder() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("abf-out-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        var settings = AppSettings()
        settings.outputBaseFolderPath = base.path
        var book = BookProject(title: "Titel", author: "A", sourceType: .epub, sourceURL: URL(fileURLWithPath: "/dev/null"),
                               chapters: [], outputFormat: .mp3Chapters, voice: "x", speechSpeed: 1)
        let first = OutputPathResolver.resolveOutputDirectory(book: book, settings: settings)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        // Another book with the same title gets its own folder …
        XCTAssertNotEqual(OutputPathResolver.resolveOutputDirectory(book: book, settings: settings), first)
        // … but re-voicing this book reuses its folder.
        book.outputDirectoryURL = first
        XCTAssertEqual(OutputPathResolver.resolveOutputDirectory(book: book, settings: settings), first)
    }
}

final class VoiceCurationTests: XCTestCase {
    func testEveryGalleryLanguageHasCuratedVoices() {
        for language in VoiceCatalog.galleryLanguages {
            XCTAssertFalse(VoiceCatalog.curated(.quality, language: language).isEmpty, language)
            XCTAssertFalse(VoiceCatalog.curated(.speed, language: language).isEmpty, language)
        }
    }

    func testCurationIsShortAndMixesEngines() {
        let list = VoiceCatalog.curated(.quality, language: "de")
        XCTAssertLessThanOrEqual(list.count, 6)
        XCTAssertLessThanOrEqual(Dictionary(grouping: list, by: \.id.engine).values.map(\.count).max() ?? 0, 3)
        let fast = VoiceCatalog.curated(.speed, language: "de")
        XCTAssertEqual(fast.first?.id.engine, .phonon, "Phonon ist die schnellste Engine")
    }

    func testDefaultVoicesForNewLanguages() {
        var settings = AppSettings()
        XCTAssertEqual(settings.defaultVoiceID(forLanguage: "it").engine, .pocketTTS)
        XCTAssertEqual(settings.defaultVoiceID(forLanguage: "fr").engine, .phonon)
        settings.defaultVoicesByLanguage["fr"] = VoiceID(engine: .pocketTTS, voice: "fr/estelle")
        XCTAssertEqual(settings.defaultVoiceID(forLanguage: "fr-FR").voice, "fr/estelle")
    }
}

/// bundled samples stay small and cover the catalog.
final class VoiceSampleBudgetTests: XCTestCase {
    func testSamplesStayWithinBudgetAndResolve() throws {
        let index = VoiceSampleLibrary.index
        XCTAssertGreaterThan(index.count, 150, "Hörproben für (fast) alle Stimmen")
        var total = 0
        for (key, entry) in index {
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            let id = VoiceID(engine: TTSEngineID(rawValue: parts[0]) ?? .kokoro, voice: parts[1])
            let url = try XCTUnwrap(VoiceSampleLibrary.url(for: id), key)
            total += (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            XCTAssertFalse(entry.text.isEmpty)
        }
        XCTAssertLessThanOrEqual(total, 18 * 1024 * 1024, "Alle Hörproben zusammen höchstens 18 MB")
    }

    func testCatalogSampleTextMatchesBundledSample() {
        guard let profile = VoiceCatalog.allProfiles.first(where: { $0.id.engine == .phonon && $0.baseLanguage == "de" }) else {
            return XCTFail("Phonon-Profil fehlt")
        }
        XCTAssertNotNil(VoiceSampleLibrary.url(for: profile.id, text: profile.sampleText))
        XCTAssertNil(VoiceSampleLibrary.url(for: profile.id, text: "Ein anderer Text."))
    }
}

/// app languages beyond German/English.
final class AppLanguageTests: XCTestCase {
    func testSystemLanguageResolvesToASupportedLanguage() {
        XCTAssertEqual(AppLanguage.resolvedSystemLanguage(["fr-FR", "en-US"]), "fr")
        XCTAssertEqual(AppLanguage.resolvedSystemLanguage(["it-IT"]), "it")
        XCTAssertEqual(AppLanguage.resolvedSystemLanguage(["ja-JP", "es-ES"]), "es")
        XCTAssertEqual(AppLanguage.resolvedSystemLanguage(["ja-JP"]), "en")
    }

    func testOverrideWritesAppleLanguages() {
        let suite = "abf-lang-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        // Only the suite's own value counts (reads fall back to the
        // global domain, i.e. the Mac's languages).
        AppLanguage.it.apply(defaults: defaults)
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?["AppleLanguages"] as? [String], ["it"])
        AppLanguage.system.apply(defaults: defaults)
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
    }

    func testEveryCatalogEntryHasAllFiveLanguages() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Localizable", withExtension: "xcstrings")
            ?? Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: "fr"))
        XCTAssertNotNil(url)
        for language in ["en", "fr", "es", "it"] {
            XCTAssertNotNil(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language), language)
        }
        let bundle = try XCTUnwrap(Bundle.main.path(forResource: "fr", ofType: "lproj").flatMap(Bundle.init(path:)))
        XCTAssertEqual(bundle.localizedString(forKey: "Leistung", value: nil, table: nil), "Performances")
    }
}

/// Phonon on the Neural Engine only in the power-saving profile.
final class PhononNeuralSwitchTests: XCTestCase {
    func testNeuralEngineOnlyWhenSavingAtNormalTempoAndPrepared() {
        XCTAssertTrue(PhononEngine.usesNeuralEngine(profile: .saver, speed: 1.0, neuralReady: true))
        XCTAssertFalse(PhononEngine.usesNeuralEngine(profile: .maximum, speed: 1.0, neuralReady: true), "Netzteil: CPU ist schneller")
        XCTAssertFalse(PhononEngine.usesNeuralEngine(profile: .balanced, speed: 1.0, neuralReady: true))
        XCTAssertFalse(PhononEngine.usesNeuralEngine(profile: .saver, speed: 1.2, neuralReady: true), "Tempo ist im Core-ML-Export fest")
        XCTAssertFalse(PhononEngine.usesNeuralEngine(profile: .saver, speed: 1.0, neuralReady: false))
    }

    func testNeuralBundleLivesBesideTheLanguageModel() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("abf-neural-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let env = PhononEnvironmentManager(root: root)
        XCTAssertFalse(env.isNeuralReady("de"))
        let dir = env.neuralDirectory(for: "de")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: dir.appendingPathComponent("bundle.json"))
        XCTAssertTrue(env.isNeuralReady("de"))
        try env.removeModel("de")
        XCTAssertFalse(env.isNeuralReady("de"), "Modell entfernen entfernt auch das Core-ML-Bündel")
    }

    func testPhononLanguageMapping() {
        XCTAssertEqual(PhononNeuralEngine.phononLanguage("de"), .german)
        XCTAssertEqual(PhononNeuralEngine.phononLanguage("fr"), .french)
        XCTAssertEqual(PhononNeuralEngine.phononLanguage("xx"), .english)
    }
}
