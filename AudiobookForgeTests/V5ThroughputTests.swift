import XCTest
import PhononTTS
@testable import AudiobookForge

/// Opt-in throughput matrix through the real pipeline (PipelineController →
/// engine → streaming encode → mastering → M4B), with book-sized chapters and
/// varied text (no repeated paragraphs). Separates synthesis time from
/// packaging time. Reads models from Application Support, writes only to
/// TEST_RUNNER_ABF_V5_OUT.
///
///   TEST_RUNNER_ABF_V5_OUT=<dir> TEST_RUNNER_ABF_V5_MATRIX=1 \
///   [TEST_RUNNER_ABF_V5_ENGINES="supertonic3:M1:6000,kokoroGerman:martin:6000"] \
///   [TEST_RUNNER_ABF_V5_MODES=saver,maximum] [TEST_RUNNER_ABF_V5_CHAPTERS=6] \
///   xcodebuild test … -only-testing:AudiobookForgeTests/V5ThroughputTests
final class V5ThroughputTests: XCTestCase {
    private static let sentences: [String] = [
        "Am frühen Morgen lag noch leiser Nebel über dem weiten Tal.",
        "Der kleine Zug rollte ruhig aus dem Bahnhof, und niemand sah ihm nach.",
        "Die ersten Sonnenstrahlen streiften die Spitzen der Tannen und tauchten das Wasser des Sees in warmes Licht.",
        "Auf dem schmalen Pfad zwischen den Wiesen blieb es still.",
        "Wer genau hinhörte, konnte den Wind in den Zweigen und das Rauschen des Baches vernehmen.",
        "Margarete hatte das Haus ihrer Großmutter seit fast zwanzig Jahren nicht mehr betreten.",
        "Im Flur roch es nach Bohnerwachs, nach alten Büchern und ein wenig nach Lavendel.",
        "Sie stellte den Koffer ab und lauschte, als erwarte sie eine Stimme aus der Küche.",
        "Doch das Haus schwieg, und nur die Standuhr im Wohnzimmer zählte unbeirrt die Sekunden.",
        "Auf dem Tisch lag ein Brief, sorgfältig gefaltet und an sie adressiert.",
        "Die Handschrift war zittrig, aber unverkennbar.",
        "Liebe Margarete, begann der Brief, wenn du diese Zeilen liest, bin ich nicht mehr hier.",
        "Sie setzte sich auf den knarrenden Stuhl am Fenster und las weiter, Wort für Wort.",
        "Draußen fuhr ein Traktor vorbei, und für einen Moment zitterten die Scheiben.",
        "Im Jahr 1962 hatte ihre Großmutter den Hof von einem entfernten Onkel geerbt.",
        "Niemand im Dorf hatte damals geglaubt, dass eine junge Frau allein ihn halten könnte.",
        "Sie hatte es trotzdem getan, mit zwei Kühen, einem alten Pferd und unendlicher Geduld.",
        "Jeden Morgen um fünf Uhr stand sie auf, melkte, fütterte und fegte den Hof.",
        "Abends saß sie bei einer Petroleumlampe und schrieb in ein dickes, ledergebundenes Heft.",
        "Dieses Heft, so stand es im Brief, liege in der Truhe unter dem Dach.",
        "Margarete stieg die schmale Treppe hinauf, deren Stufen bei jedem Schritt ächzten.",
        "Der Dachboden war staubig und voller Erinnerungen, die nicht ihre eigenen waren.",
        "Eine Schneiderpuppe, ein Schaukelpferd mit abgeblätterter Farbe, Kisten voller Einmachgläser.",
        "Die Truhe stand unter dem kleinen Giebelfenster, genau dort, wo das Licht hinfiel.",
        "Sie war schwerer, als Margarete erwartet hatte, und das Schloss klemmte.",
        "Mit einem Ruck sprang der Deckel auf, und eine Wolke aus Staub stieg empor.",
        "Darunter lagen sieben Hefte, nummeriert und mit einem roten Band zusammengebunden.",
        "Das erste trug die Aufschrift: Für die, die nach mir kommt.",
        "Margarete musste lächeln, obwohl ihr gleichzeitig Tränen in die Augen stiegen.",
        "Sie nahm die Hefte mit nach unten und kochte sich einen Tee in der alten Emaillekanne.",
        "Dann begann sie zu lesen, und die Stunden vergingen, ohne dass sie es merkte.",
        "Ihre Großmutter schrieb über Ernten und Unwetter, über Hochzeiten und Beerdigungen im Dorf.",
        "Sie schrieb über den strengen Winter 1979, als der Schnee bis an die Fensterbänke reichte.",
        "Und sie schrieb über einen Mann namens Friedrich, der eines Tages am Hoftor stand.",
        "Er war Uhrmacher, kam aus der Stadt und suchte eigentlich nur nach dem Weg.",
        "Geblieben ist er dreiundvierzig Jahre, stand in der letzten Zeile dieser Seite.",
        "Margarete legte das Heft beiseite und sah hinaus in den Garten, wo die Dämmerung begann.",
        "Zum ersten Mal verstand sie, warum ihre Großmutter niemals hatte wegziehen wollen.",
        "Morgen, beschloss sie, würde sie den Gemüsegarten vom Unkraut befreien.",
        "Und vielleicht, ganz vielleicht, würde sie bleiben.",
    ]

    /// Distinct text per chapter: a seeded shuffle of the sentence pool,
    /// grouped into paragraphs, until `characters` is reached.
    static func chapterText(index: Int, characters: Int) -> String {
        var rng = SplitMix(seed: UInt64(index + 1) &* 0x9E3779B97F4A7C15)
        var paragraphs: [String] = []
        var total = 0
        while total < characters {
            var pool = sentences
            pool.shuffle(using: &rng)
            var paragraph: [String] = []
            for sentence in pool {
                paragraph.append(sentence)
                total += sentence.count + 1
                if paragraph.count == 5 { paragraphs.append(paragraph.joined(separator: " ")); paragraph = [] }
                if total >= characters { break }
            }
            if !paragraph.isEmpty { paragraphs.append(paragraph.joined(separator: " ")) }
        }
        return paragraphs.joined(separator: "\n\n")
    }

    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private var outDir: URL!
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        guard env["ABF_V5_MATRIX"] == "1", let path = env["ABF_V5_OUT"] else {
            throw XCTSkip("Opt-in: TEST_RUNNER_ABF_V5_OUT + TEST_RUNNER_ABF_V5_MATRIX=1 setzen")
        }
        outDir = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("throughput", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    private static func treeRSSMB(root: Int32) -> Double {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "pid,ppid,rss"]
        let pipe = Pipe()
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return 0 }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var children: [Int32: [Int32]] = [:]
        var rss: [Int32: Double] = [:]
        for line in (String(data: data, encoding: .utf8) ?? "").split(separator: "\n").dropFirst() {
            let f = line.split(whereSeparator: \.isWhitespace)
            guard f.count >= 3, let pid = Int32(f[0]), let ppid = Int32(f[1]), let kb = Double(f[2]) else { continue }
            children[ppid, default: []].append(pid)
            rss[pid] = kb
        }
        var total = 0.0, queue = [root], seen = Set<Int32>()
        while let cur = queue.popLast() {
            guard seen.insert(cur).inserted else { continue }
            total += rss[cur] ?? 0
            queue.append(contentsOf: children[cur] ?? [])
        }
        return total / 1024
    }

    /// Raw CoreML Supertonic speed without the pipeline: sentence by sentence,
    /// one worker and four concurrent workers, 5 and 8 steps.
    func testSupertonicCoreMLRaw() async throws {
        let runtime = SupertonicCoreMLRuntime.shared
        guard runtime.isInstalled else { throw XCTSkip("Supertonic CoreML nicht installiert") }
        let text = Self.chapterText(index: 0, characters: 3000)
        let parts = text.components(separatedBy: CharacterSet(charactersIn: ".!?")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count > 3 }.map { $0 + "." }
        _ = try await runtime.synthesize("Aufwärmen.", voice: "M1", language: "de", steps: 8, speed: 1.0)
        var rows: [[String: Any]] = []
        for steps in [5, 8] {
            for workers in [1, 4] {
                let started = Date()
                let audio = try await withThrowingTaskGroup(of: Double.self) { group -> Double in
                    for w in 0..<workers {
                        group.addTask {
                            var seconds = 0.0
                            for part in parts {
                                let samples = try await runtime.synthesize(part, voice: w % 2 == 0 ? "M1" : "F1", language: "de", steps: steps, speed: 1.0)
                                seconds += Double(samples.count) / Double(SupertonicCoreMLRuntime.sampleRate)
                            }
                            return seconds
                        }
                    }
                    return try await group.reduce(0, +)
                }
                let wall = Date().timeIntervalSince(started)
                rows.append(["steps": steps, "workers": workers, "audio_s": audio.rounded(), "wall_s": (wall * 100).rounded() / 100,
                             "x_realtime": (audio / wall * 10).rounded() / 10, "sentences": parts.count * workers])
            }
        }
        try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
            .write(to: outDir.appendingPathComponent("supertonic-raw-\(Self.buildFlavor).json"))
    }

    /// Phonon in-process (ptts Swift package) on the Neural Engine and on
    /// the CPU, sentence by sentence — the existing Core ML bundle must load
    /// with the current package version.
    func testPhononInProcessRaw() async throws {
        let env = PhononEnvironmentManager.shared
        let dir = self.env["ABF_V5_PHONON_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? env.neuralDirectory(for: "de")
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("bundle.json").path) else { throw XCTSkip("Phonon-Core-ML (de) nicht exportiert") }
        let text = Self.chapterText(index: 1, characters: 3000)
        let parts = text.components(separatedBy: CharacterSet(charactersIn: ".!?")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count > 3 }.map { $0 + "." }
        var rows: [[String: Any]] = []
        for unit in [ComputeUnit.neuralEngine, .cpu] {
            let loadStart = Date()
            let phonon = try await Phonon.load(models: dir, language: .german, computeUnit: unit)
            let load = Date().timeIntervalSince(loadStart)
            _ = try await phonon.synthesize("Aufwärmen.")
            let started = Date()
            var audio = 0.0
            for part in parts { audio += Double(try await phonon.synthesize(part).count) / 24_000 }
            let wall = Date().timeIntervalSince(started)
            rows.append(["unit": unit == .neuralEngine ? "ane" : "cpu", "load_s": (load * 100).rounded() / 100,
                         "audio_s": audio.rounded(), "wall_s": (wall * 100).rounded() / 100, "x_realtime": (audio / wall * 10).rounded() / 10])
        }
        try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
            .write(to: outDir.appendingPathComponent("phonon-inprocess-\(dir.lastPathComponent)-\(Self.buildFlavor).json"))
    }

    func testDumpBridgePlan() throws {
        let key = env["ABF_V5_PLAN_KEY"] ?? "x"
        let plan = BridgeSpeechPlan(text: V5RealEngineTests.text, determinismKey: key, settings: AppSettings())
        try JSONEncoder().encode(plan).write(to: outDir.appendingPathComponent("plan-dump.json"))
    }

    static var buildFlavor: String {
        #if DEBUG
        return _isDebugAssertConfiguration() ? "debug" : "debug-optimized"
        #else
        return "release"
        #endif
    }

    @MainActor
    func testPipelineThroughputMatrix() async throws {
        let engineSpecs = (env["ABF_V5_ENGINES"] ?? "supertonic3:M1:6000,kokoroGerman:martin:6000")
            .split(separator: ",").map { $0.split(separator: ":").map(String.init) }
        let modes = (env["ABF_V5_MODES"] ?? "saver,maximum").split(separator: ",").compactMap { PowerMode(rawValue: String($0)) }
        let chapterCount = Int(env["ABF_V5_CHAPTERS"] ?? "") ?? 6
        let selfPID = ProcessInfo.processInfo.processIdentifier
        var rows: [[String: Any]] = []
        let reportURL = outDir.appendingPathComponent("matrix-\(Self.buildFlavor)-\(Int(Date().timeIntervalSince1970)).json")

        for spec in engineSpecs {
            guard spec.count >= 2, let engine = TTSEngineID(rawValue: spec[0]) else { continue }
            // voice ids may contain ":" (clone:<uuid>): the char count is the last field
            let chars = spec.count >= 3 ? (Int(spec[spec.count - 1]) ?? 6000) : 6000
            let voice = spec.count >= 3 ? spec[1..<(spec.count - 1)].joined(separator: ":") : spec[1]
            for mode in modes {
                let runDir = outDir.appendingPathComponent("\(engine.rawValue)-\(mode.rawValue)", isDirectory: true)
                try? FileManager.default.removeItem(at: runDir)
                let chapterRoot = runDir.appendingPathComponent("chapters", isDirectory: true)
                let logsDir = runDir.appendingPathComponent("logs", isDirectory: true)
                try FileManager.default.createDirectory(at: chapterRoot, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

                let store = LibraryStore(fileURL: runDir.appendingPathComponent("library.json"))
                let settingsStore = SettingsStore(fileURL: runDir.appendingPathComponent("settings.json"))
                var settings = AppSettings()
                settings.powerModeOnAdapter = mode
                settings.powerModeOnBattery = mode
                settings.describeImagesWithVisionModel = false
                settings.autoStartOMLX = false
                settings.autoUnloadOMLXAfterPass = false
                settings.outputBaseFolderPath = runDir.appendingPathComponent("output").path
                settings.keepChapterAudioAfterPackaging = false
                if env["ABF_V5_NO_ENHANCE"] == "1" { settings.audioEnhancementEnabled = false }
                if let steps = Int(env["ABF_V5_STEPS"] ?? "") { settings.supertonicSteps = steps }
                if let w = Int(env["ABF_V5_WORKERS"] ?? "") { settings.ttsWorkersByEngine[engine.rawValue] = w }
                settingsStore.settings = settings
                let workers = mode.ttsWorkers(userSetting: settings.ttsWorkers(for: engine))

                let chapters = (0..<chapterCount).map { i -> Chapter in
                    let text = Self.chapterText(index: i, characters: chars)
                    return Chapter(title: "Kapitel \(i + 1)", rawText: text, cleanedText: text, order: i)
                }
                var book = BookProject(title: "Durchsatz \(engine.rawValue) \(mode.rawValue)", author: "Bench",
                                       sourceType: .pdf, sourceURL: URL(fileURLWithPath: "/dev/null"),
                                       chapters: chapters, outputFormat: .m4b, voice: voice, speechSpeed: 1.0)
                book.engineID = engine
                store.upsert(book)

                let pipeline = PipelineController(libraryStore: store, settingsStore: settingsStore,
                                                  chapterAudioRoot: chapterRoot, logsDirectory: logsDir)
                let started = Date()
                var synthDone: Date?
                var peak = Self.treeRSSMB(root: selfPID)
                var lastSample = Date.distantPast
                pipeline.enqueue(bookID: book.id)
                while Date().timeIntervalSince(started) < 1800 {
                    if Date().timeIntervalSince(lastSample) > 0.5 {
                        peak = max(peak, Self.treeRSSMB(root: selfPID)); lastSample = Date()
                    }
                    if let cur = store.book(id: book.id) {
                        if synthDone == nil, cur.chapters.allSatisfy({ $0.audioDurationSeconds != nil }) { synthDone = Date() }
                        if cur.status == .completed || cur.status == .failed { break }
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
                let wall = Date().timeIntervalSince(started)
                let finished = try XCTUnwrap(store.book(id: book.id))
                XCTAssertEqual(finished.status, .completed, "\(engine.rawValue)/\(mode.rawValue): \(finished.lastErrorMessage ?? "")")
                let audio = finished.chapters.compactMap(\.audioDurationSeconds).reduce(0, +)
                let synth = synthDone.map { $0.timeIntervalSince(started) } ?? wall
                rows.append([
                    "engine": engine.rawValue, "voice": voice, "mode": mode.rawValue, "workers": workers,
                    "steps": engine == .supertonic3 ? settings.supertonicSteps : 0,
                    "chapters": chapterCount, "chars_per_chapter": chars,
                    "audio_min": (audio / 60 * 10).rounded() / 10,
                    "wall_s": (wall * 10).rounded() / 10,
                    "synth_phase_s": (synth * 10).rounded() / 10,
                    "packaging_s": ((wall - synth) * 10).rounded() / 10,
                    "x_realtime_total": (audio / wall * 10).rounded() / 10,
                    "x_realtime_synth_phase": (audio / synth * 10).rounded() / 10,
                    "peak_rss_mb": Int(peak),
                    "status": finished.status.rawValue,
                    "build": Self.buildFlavor,
                    "enhancement": settings.audioEnhancementEnabled,
                ])
                try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]).write(to: reportURL)
                try? FileManager.default.removeItem(at: chapterRoot)
            }
        }
    }

    /// Real oMLX run (user approved starting oMLX for this, 2026-12-15): the
    /// Time Machine EPUB summarized with the user's configured model, Saver
    /// (1 request at a time) vs Maximum (configured parallel requests).
    /// Opt-in: TEST_RUNNER_ABF_V5_LLM=1. Reads the user's settings read-only.
    @MainActor
    func testRealOMLXSummarizationSaverVsMaximum() async throws {
        guard env["ABF_V5_LLM"] == "1" else { throw XCTSkip("Opt-in: TEST_RUNNER_ABF_V5_LLM=1") }
        let epub = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("dev-docs/TestBooks/The_Time_Machine.epub")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: epub.path), "EPUB fehlt: \(epub.path)")
        let userURL = AppPaths.applicationSupportDirectory.appendingPathComponent("settings.json")
        let user = (try? JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: userURL))) ?? AppSettings()
        var settings = AppSettings()
        settings.llmProvider = .omlx
        settings.omlxBaseURL = user.omlxBaseURL
        settings.omlxAPIKey = user.omlxAPIKey
        settings.omlxModel = env["ABF_V5_LLM_MODEL"] ?? user.omlxModel
        settings.omlxParallelRequests = max(1, user.omlxParallelRequests)
        settings.omlxGeneration = user.omlxGeneration
        guard case .success = await SummarizerClient(settings: settings).testConnection() else {
            throw XCTSkip("oMLX nicht erreichbar unter \(settings.omlxBaseURL)")
        }
        let book = try await DocumentImportService.importDocument(at: epub, settings: settings)
        let chapters = book.chapters.map { ($0.title, $0.cleanedText.isEmpty ? $0.rawText : $0.cleanedText) }
        let inputChars = chapters.map(\.1.count).reduce(0, +)
        let budget = Int(env["ABF_V5_LLM_BUDGET"] ?? "") ?? 30000
        var rows: [[String: Any]] = []
        // Warm-up so the model is resident before timing.
        _ = try? await SummarizerClient(settings: settings).summarizeIntoChapters(
            bookTitle: "Warmup", chapters: [("Start", String(chapters.first?.1.prefix(1500) ?? "Hallo"))],
            documentType: .general, characterBudget: 4000, outputLanguage: "de")
        for mode in [PowerMode.saver, .maximum] {
            var s = settings
            s.powerModeOnAdapter = mode
            s.powerModeOnBattery = mode
            _ = PowerMonitor.shared.mode(for: s)
            let calls = LockedBox<Int>(0)
            let started = Date()
            let result = try await SummarizerClient(settings: s).summarizeIntoChapters(
                bookTitle: "The Time Machine", chapters: chapters, documentType: .general,
                characterBudget: budget, outputLanguage: "de",
                onProgress: { line in if line.hasPrefix("Fasse ") { calls.withLock { $0 += 1 } } })
            let wall = Date().timeIntervalSince(started)
            let outChars = result.map(\.summarizedText.count).reduce(0, +)
            rows.append(["mode": mode.rawValue, "model": s.omlxModel,
                         "parallel": PowerProfile.current.llmRequests(configured: s.activeParallelRequests),
                         "input_chars": inputChars, "budget": budget, "llm_calls": calls.withLock { $0 },
                         "output_chapters": result.count, "output_chars": outChars,
                         "wall_s": (wall * 10).rounded() / 10,
                         "output_chars_per_s": Int(Double(outChars) / max(wall, 0.1))])
            XCTAssertGreaterThan(outChars, 500, "\(mode.rawValue): Zusammenfassung zu kurz")
            try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
                .write(to: outDir.appendingPathComponent("omlx-summary-\(Int(started.timeIntervalSince1970)).json"))
        }
    }
}
