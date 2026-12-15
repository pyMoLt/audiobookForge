import XCTest
@testable import AudiobookForge

/// Opt-in real synthesis through the app's own engine code (v5): every engine
/// speaks a German text with the models installed in Application Support
/// (read only), plus cloning and voice design. Writes the chapter files and
/// a report to TEST_RUNNER_ABF_V5_OUT. Skipped without that variable.
///
///   TEST_RUNNER_ABF_V5_OUT=/path/to/out [TEST_RUNNER_ABF_V5_REF=/path/ref.wav] xcodebuild test … -only-testing:AudiobookForgeTests/V5RealEngineTests
final class V5RealEngineTests: XCTestCase {
    static let text = """
    Willkommen bei Ihrem Hörbuch. Der Zug hielt mit einem langen Seufzer am verlassenen Bahnhof. \
    Niemand stieg aus, außer einer älteren Dame mit einem roten Koffer. Sie blickte sich um, als suche sie \
    jemanden, der längst nicht mehr wartete. Um 18 Uhr begann es leicht zu regnen.
    """
    static let refText = "Willkommen bei unserem Kundenservice. Ihr Anruf ist uns wichtig."

    private var outDir: URL!
    private var report: [[String: Any]] = []

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["ABF_V5_OUT"] else {
            throw XCTSkip("Opt-in: TEST_RUNNER_ABF_V5_OUT setzen")
        }
        outDir = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        guard let outDir, !report.isEmpty else { return }
        let url = outDir.appendingPathComponent("report-\(name.filter(\.isLetter)).json")
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }

    private func speak(_ engine: TTSEngine, voice: String, label: String, file: StaticString = #filePath, line: UInt = #line) async {
        let ready = await engine.isReady(voice: voice)
        guard ready else {
            report.append(["engine": engine.id.rawValue, "voice": voice, "label": label, "status": "nicht installiert"])
            return
        }
        let out = outDir.appendingPathComponent("\(label).m4a")
        try? FileManager.default.removeItem(at: out)
        let start = Date()
        do {
            let result = try await engine.synthesize(text: Self.text, voice: voice, speed: 1.0, outputURL: out) { _ in }
            let seconds = Date().timeIntervalSince(start)
            XCTAssertGreaterThan(result.durationSeconds, 5, "\(label): Audio zu kurz", file: file, line: line)
            XCTAssertTrue(FileManager.default.fileExists(atPath: out.path), file: file, line: line)
            report.append(["engine": engine.id.rawValue, "voice": voice, "label": label, "status": "ok",
                           "audio_s": result.durationSeconds, "wall_s": seconds,
                           "x_realtime": result.durationSeconds / seconds, "segments": result.segmentCount])
        } catch {
            XCTFail("\(label): \(error.localizedDescription)", file: file, line: line)
            report.append(["engine": engine.id.rawValue, "voice": voice, "label": label, "status": "Fehler: \(error.localizedDescription)"])
        }
    }

    func testBuiltInVoices() async throws {
        let settings = AppSettings()
        let cases: [(TTSEngineID, String, String)] = [
            (.supertonic3, "M1", "Supertonic3_M1_CoreML"),
            (.kokoroGerman, "martin", "Kokoro_Martin"),
            (.kokoroGerman, "kerstin", "Kokoro_Kerstin"),
            (.kokoroGerman, "anna", "Kokoro_Anna"),
            (.kitten, "de/Paul", "Kitten_Paul"),
            (.kitten, "de/Anna", "Kitten_Anna"),
            (.kikiri, "Heinrich", "kikiri_Heinrich"),
            (.kikiri, "Anna", "kikiri_Anna"),
            (.zonos3, "de/wolfgang", "ZONOS3_Wolfgang"),
            (.zonos3, "de/liesel", "ZONOS3_Liesel"),
            (.ming3, "de/UK_George", "Ming3_George"),
            (.ming3, "de/US_Emma", "Ming3_Emma"),
            (.reverb, "de/standard_male", "Reverb_Standard_NC"),
            (.pocketTTS, "de/juergen", "Pocket_Juergen"),
            (.phonon, "de/Anton", "Phonon_Anton_NC"),
            (.piper, "de_DE-thorsten-medium", "Piper_Thorsten"),
        ]
        let only = ProcessInfo.processInfo.environment["ABF_V5_ONLY"]
        for (engine, voice, label) in cases where only == nil || label.contains(only!) {
            await speak(TTSEngineFactory.engine(for: engine, settings: settings), voice: voice, label: label)
        }
        if only != nil { return }
        // Phonon on the Neural Engine (energy profile "Stromsparend"), with
        // the Core ML bundle of the installed exporter.
        let previous = PowerProfile.current
        PowerProfile.current = .saver
        defer { PowerProfile.current = previous }
        await speak(TTSEngineFactory.engine(for: .phonon, settings: settings), voice: "de/Anton", label: "Phonon_Anton_NeuralEngine_NC")
        await speak(TTSEngineFactory.engine(for: .piper, settings: settings), voice: "de_DE-thorsten-medium", label: "Piper_Thorsten_Stromsparend")
    }

    func testCloningAndVoiceDesign() async throws {
        guard let ref = ProcessInfo.processInfo.environment["ABF_V5_REF"] else { throw XCTSkip("TEST_RUNNER_ABF_V5_REF fehlt") }
        let clones = VoiceCloneStore(root: outDir.appendingPathComponent("clones"))
        let clone = try clones.add(name: "Referenz", refText: Self.refText, languageCode: "de", audioURL: URL(fileURLWithPath: ref))
        let voice = "clone:\(clone.id.uuidString)"
        for engine in [TTSEngineID.reverb, .zonos3, .voxCPM2, .ming3] {
            await speak(MLXAudioEngine(id: engine, settings: AppSettings(), clones: clones), voice: voice, label: "Klon_\(engine.rawValue)")
        }

        // Voice design: describe → candidates → save the first as a clone → speak with it.
        let vox = MLXAudioEngine(id: .voxCPM2, settings: AppSettings(), clones: clones)
        guard await vox.isReady() else { return }
        let candidates = try await vox.designCandidates(description: "Ein ruhiger, warmer Erzähler mittleren Alters mit klarer Aussprache.",
                                                        language: "de", count: 2, into: outDir.appendingPathComponent("design"))
        XCTAssertEqual(candidates.count, 2)
        let designed = try clones.add(name: "Erzähler (entworfen)", refText: MLXAudioEngine.designSentence(language: "de"), languageCode: "de",
                                      audioURL: candidates[0], voiceDescription: "ruhiger Erzähler", designedWith: .voxCPM2)
        await speak(vox, voice: "clone:\(designed.id.uuidString)", label: "Entwurf_VoxCPM2")
    }

    /// Opt-in: builds bundled gallery samples into TEST_RUNNER_ABF_V5_SAMPLES_DIR.
    /// Set TEST_RUNNER_ABF_V5_SAMPLES_FORCE=1 to re-render all installed engines at 64 kbit/s.
    func testBuildV5GallerySamples() async throws {
        guard let path = ProcessInfo.processInfo.environment["ABF_V5_SAMPLES_DIR"] else {
            throw XCTSkip("Opt-in: TEST_RUNNER_ABF_V5_SAMPLES_DIR setzen")
        }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        let force = ProcessInfo.processInfo.environment["ABF_V5_SAMPLES_FORCE"] == "1"
        let only: Set<TTSEngineID>? = ProcessInfo.processInfo.environment["ABF_V5_SAMPLES_ENGINES"].map { raw in
            Set(raw.split(separator: ",").compactMap { TTSEngineID(rawValue: String($0)) })
        }
        await VoiceSampleBuilder.build(into: dir, settings: AppSettings(), only: only, forceRebuild: force)
    }

    /// Opt-in: runs a real 3-chapter German mini-audiobook through PipelineController
    /// (Supertonic 3 CoreML) in an isolated temp folder and verifies:
    /// - zero uncompressed WAV files on disk (low SSD wear),
    /// - compact AAC/M4B output with all 3 chapter marks verified via ffprobe,
    /// - automatic deletion of intermediate chapter_audio after packaging.
    @MainActor
    func testMiniAudiobookEndToEndAndSSDWear() async throws {
        guard ProcessInfo.processInfo.environment["ABF_V5_E2E"] == "1" else {
            throw XCTSkip("Opt-in: TEST_RUNNER_ABF_V5_E2E=1 setzen")
        }
        guard let ffmpeg = FFmpegLocator.resolve(settings: AppSettings()) else { throw XCTSkip("ffmpeg fehlt") }
        let work = outDir.appendingPathComponent("e2e-mini-book", isDirectory: true)
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let chapterAudioRoot = work.appendingPathComponent("chapter_audio", isDirectory: true)
        let logsDir = work.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: chapterAudioRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let store = LibraryStore(fileURL: work.appendingPathComponent("library.json"))
        let settingsStore = SettingsStore(fileURL: work.appendingPathComponent("settings.json"))
        var settings = settingsStore.settings
        settings.describeImagesWithVisionModel = false
        settings.autoStartOMLX = false
        settings.autoUnloadOMLXAfterPass = false
        settings.outputBaseFolderPath = work.appendingPathComponent("output").path
        settings.keepChapterAudioAfterPackaging = false
        settings.aacBitrateKbps = 96
        settingsStore.settings = settings

        let chapters = [
            Chapter(title: "Erster Aufbruch", rawText: "Am frühen Morgen lag noch Nebel über dem Tal. Die kleine Bahn rollte langsam aus dem Bahnhof.", cleanedText: "Am frühen Morgen lag noch Nebel über dem Tal. Die kleine Bahn rollte langsam aus dem Bahnhof.", order: 0),
            Chapter(title: "Im Wald", rawText: "Zwischen den hohen Tannen war es still. Nur der Wind bewegte leise die Zweige über dem schmalen Pfad.", cleanedText: "Zwischen den hohen Tannen war es still. Nur der Wind bewegte leise die Zweige über dem schmalen Pfad.", order: 1),
            Chapter(title: "Ankunft am See", rawText: "Als die Sonne durchbrach, glitzerte das Wasser klar und ruhig. Die Reise hatte sich gelohnt.", cleanedText: "Als die Sonne durchbrach, glitzerte das Wasser klar und ruhig. Die Reise hatte sich gelohnt.", order: 2),
        ]
        var book = BookProject(
            title: "Test-Hörbuch v5", author: "AudiobookForge",
            sourceType: .pdf, sourceURL: URL(fileURLWithPath: "/dev/null"),
            chapters: chapters, outputFormat: .m4b, voice: "M1", speechSpeed: 1.0
        )
        book.engineID = .supertonic3
        store.upsert(book)

        let pipeline = PipelineController(libraryStore: store, settingsStore: settingsStore,
                                          chapterAudioRoot: chapterAudioRoot, logsDirectory: logsDir)
        let started = Date()
        pipeline.enqueue(bookID: book.id)

        var done = false
        while Date().timeIntervalSince(started) < 60 {
            if let current = store.book(id: book.id), current.status == .completed || current.status == .failed {
                done = true
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertTrue(done, "Mini-Hörbuch sollte in <60s fertig werden")

        let finished = try XCTUnwrap(store.book(id: book.id))
        XCTAssertEqual(finished.status, .completed, finished.lastErrorMessage ?? "unbekannter Fehler")
        let packaged = try XCTUnwrap(finished.packagedAudio, "packagedAudio muss verifiziert gesetzt sein")
        XCTAssertTrue(FileManager.default.fileExists(atPath: packaged.url.path))

        // Verify zero WAV leftovers anywhere in work dir and chapter_audio cleaned up
        let allFiles = (FileManager.default.enumerator(at: work, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL]) ?? []
        let wavFiles = allFiles.filter { $0.pathExtension.lowercased() == "wav" }
        XCTAssertTrue(wavFiles.isEmpty, "Keine unkomprimierten WAV-Dateien auf Disk (SSD-Wear-Schutz)")
        let remainingChapterAudio = (try? FileManager.default.contentsOfDirectory(at: chapterAudioRoot.appendingPathComponent(book.id.uuidString), includingPropertiesForKeys: nil)) ?? []
        XCTAssertTrue(remainingChapterAudio.isEmpty, "Zwischen-Kapitel-Audio muss nach Verpackung gelöscht sein")

        let probe = try await FFProbeRunner.probe(file: packaged.url, ffmpeg: ffmpeg)
        XCTAssertEqual(probe.chapters.count, 3)
        XCTAssertGreaterThan(probe.durationSeconds, 12)
        // Compactness check: 96 kbps AAC → < 25 KB/s (uncompressed 44.1kHz WAV would be 88 KB/s)
        let bytesPerSecond = Double(packaged.sizeBytes) / max(probe.durationSeconds, 1)
        XCTAssertLessThan(bytesPerSecond, 25_000, "M4B sollte kompakt komprimiert sein (< 25 KB/s, war \(Int(bytesPerSecond)) B/s)")

        let summary: [String: Any] = [
            "m4b_path": packaged.url.path,
            "m4b_bytes": packaged.sizeBytes,
            "duration_s": probe.durationSeconds,
            "bytes_per_sec": Int(bytesPerSecond),
            "chapters": probe.chapters.count,
            "wall_s": elapsed,
            "wav_files_found": wavFiles.count,
            "chapter_audio_remaining": remainingChapterAudio.count,
        ]
        try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
            .write(to: outDir.appendingPathComponent("e2e-mini-book-report.json"))
    }

    /// Opt-in (`TEST_RUNNER_ABF_V5_PERF=1`): end-to-end app performance benchmark
    /// measuring TTS throughput across energy modes (saver / balanced / maximum),
    /// peak RAM (app + worker subprocesses), and real SummarizerClient LLM batching
    /// & parallel speedup via an isolated local mock OpenAI server.
    @MainActor
    func testAppPerformanceAndBatchingBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["ABF_V5_PERF"] == "1" else {
            throw XCTSkip("Opt-in: TEST_RUNNER_ABF_V5_PERF=1 setzen")
        }
        let work = outDir.appendingPathComponent("perf-bench", isDirectory: true)
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        func processTreeRSSMB(rootPID: Int32) -> Double {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-axo", "pid,ppid,rss"]
            let pipe = Pipe()
            p.standardOutput = pipe
            guard (try? p.run()) != nil else { return 0 }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return 0 }
            var children: [Int32: [Int32]] = [:]
            var rssKB: [Int32: Double] = [:]
            for line in text.split(separator: "\n").dropFirst() {
                let parts = line.split(whereSeparator: \.isWhitespace)
                guard parts.count >= 3, let pid = Int32(parts[0]), let ppid = Int32(parts[1]), let kb = Double(parts[2]) else { continue }
                children[ppid, default: []].append(pid)
                rssKB[pid] = kb
            }
            var totalKB = 0.0
            var queue: [Int32] = [rootPID]
            var seen = Set<Int32>()
            while !queue.isEmpty {
                let cur = queue.removeFirst()
                guard seen.insert(cur).inserted else { continue }
                totalKB += rssKB[cur] ?? 0
                queue.append(contentsOf: children[cur] ?? [])
            }
            return totalKB / 1024.0
        }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        let baseRSSMB = processTreeRSSMB(rootPID: selfPID)

        let para = "Am frühen Morgen lag noch leiser Nebel über dem weiten Tal, während der kleine Zug ruhig aus dem Bahnhof rollte. Die ersten Sonnenstrahlen streiften die Spitzen der Tannen und tauchten das Wasser des Sees in warmes Licht. Auf dem schmalen Pfad zwischen den Wiesen blieb es still, und jeder Schritt klang klar und deutlich. Wer genau hinhörte, konnte den Wind in den Zweigen und das leise Rauschen des Baches vernehmen."
        func makeChapters(_ count: Int, repeats: Int = 1) -> [Chapter] {
            let text = Array(repeating: para, count: repeats).joined(separator: "\n\n")
            return (0..<count).map { i in
                Chapter(title: "Kapitel \(i + 1)", rawText: text, cleanedText: text, order: i)
            }
        }

        // --- 1. TTS throughput & peak RAM across PowerModes ---
        var ttsResults: [[String: Any]] = []
        let ttsCases: [(TTSEngineID, String, Int, [PowerMode])] = [
            (.supertonic3, "M1", 4, [.saver, .balanced, .maximum]),
            (.kokoroGerman, "martin", 2, [.saver, .maximum]),
            (.pocketTTS, "de/juergen", 4, [.saver, .balanced, .maximum]),
        ]

        for (engine, voice, maxWorkers, modes) in ttsCases {
            for mode in modes {
                let runDir = work.appendingPathComponent("tts-\(engine.rawValue)-\(mode.rawValue)", isDirectory: true)
                let chapterRoot = runDir.appendingPathComponent("chapters", isDirectory: true)
                let logsDir = runDir.appendingPathComponent("logs", isDirectory: true)
                try FileManager.default.createDirectory(at: chapterRoot, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

                let store = LibraryStore(fileURL: runDir.appendingPathComponent("library.json"))
                let settingsStore = SettingsStore(fileURL: runDir.appendingPathComponent("settings.json"))
                var settings = settingsStore.settings
                settings.powerModeOnAdapter = mode
                settings.powerModeOnBattery = mode
                settings.ttsWorkersByEngine[engine.rawValue] = maxWorkers
                settings.describeImagesWithVisionModel = false
                settings.autoStartOMLX = false
                settings.autoUnloadOMLXAfterPass = false
                settings.outputBaseFolderPath = runDir.appendingPathComponent("output").path
                settings.keepChapterAudioAfterPackaging = false
                settingsStore.settings = settings

                var book = BookProject(
                    title: "Perf \(engine.rawValue) \(mode.rawValue)",
                    author: "Bench",
                    sourceType: .pdf,
                    sourceURL: URL(fileURLWithPath: "/dev/null"),
                    chapters: makeChapters(4, repeats: 2),
                    outputFormat: .m4b,
                    voice: voice,
                    speechSpeed: 1.0
                )
                book.engineID = engine
                store.upsert(book)

                let pipeline = PipelineController(libraryStore: store, settingsStore: settingsStore,
                                                  chapterAudioRoot: chapterRoot, logsDirectory: logsDir)
                let started = Date()
                var peakMB = baseRSSMB
                pipeline.enqueue(bookID: book.id)
                while Date().timeIntervalSince(started) < 180 {
                    peakMB = max(peakMB, processTreeRSSMB(rootPID: selfPID))
                    if let cur = store.book(id: book.id), cur.status == .completed || cur.status == .failed {
                        break
                    }
                    try await Task.sleep(for: .milliseconds(120))
                }
                let wall = Date().timeIntervalSince(started)
                let finished = try XCTUnwrap(store.book(id: book.id))
                XCTAssertEqual(finished.status, .completed, "\(engine.rawValue)/\(mode.rawValue): \(finished.lastErrorMessage ?? "")")
                let audioSeconds = finished.chapters.compactMap(\.audioDurationSeconds).reduce(0, +)
                let xRT = audioSeconds / max(wall, 0.01)
                ttsResults.append([
                    "engine": engine.rawValue,
                    "mode": mode.rawValue,
                    "effective_workers": mode.ttsWorkers(userSetting: maxWorkers),
                    "wall_s": (wall * 100).rounded() / 100,
                    "audio_s": (audioSeconds * 100).rounded() / 100,
                    "x_realtime": (xRT * 10).rounded() / 10,
                    "peak_tree_rss_mb": Int(peakMB.rounded()),
                ])
            }
        }

        // --- 2. LLM Batching & Maximum Speed Mode impact via real SummarizerClient ---
        let mockScript = work.appendingPathComponent("mock_llm.py")
        let portFile = work.appendingPathComponent("mock_port.txt")
        let pySrc = """
import json, sys, time, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

lock = threading.Lock()
state = {"in_flight": 0, "max_in_flight": 0, "total": 0}

class H(BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        if self.path == "/stats":
            body = json.dumps(state).encode()
        elif self.path == "/reset":
            with lock:
                state["in_flight"] = 0; state["max_in_flight"] = 0; state["total"] = 0
            body = b"{}"
        elif self.path.endswith("/models"):
            body = json.dumps({"data": [{"id": "mock-qwen4", "max_context_length": 65536}]}).encode()
        else:
            body = b"{}"
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(body)
    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        _ = self.rfile.read(length)
        with lock:
            state["in_flight"] += 1
            state["total"] += 1
            if state["in_flight"] > state["max_in_flight"]:
                state["max_in_flight"] = state["in_flight"]
        time.sleep(0.35)
        with lock:
            state["in_flight"] -= 1
        resp = {
            "id": "chatcmpl-mock",
            "choices": [{"index": 0, "finish_reason": "stop", "message": {"role": "assistant", "content": "## Zusammenfassung\\n\\nEine klare und kompakte Zusammenfassung dieses Abschnitts."}}],
            "usage": {"prompt_tokens": 120, "completion_tokens": 20, "total_tokens": 140}
        }
        body = json.dumps(resp).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(body)

srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
with open(sys.argv[1], "w") as f:
    f.write(str(srv.server_address[1]))
srv.serve_forever()
"""
        try pySrc.write(to: mockScript, atomically: true, encoding: .utf8)
        let mockProc = Process()
        mockProc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        mockProc.arguments = [mockScript.path, portFile.path]
        try mockProc.run()
        defer { if mockProc.isRunning { mockProc.terminate() } }

        var portStr = ""
        for _ in 0..<50 {
            if let s = try? String(contentsOf: portFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                portStr = s; break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let port = try XCTUnwrap(Int(portStr), "Mock LLM Server startete nicht")
        let baseURL = "http://127.0.0.1:\(port)/v1"

        // 8 chapters of ~1,800 chars each with budget 3,200 → buildBatches packs into 4–5 batches!
        let llmChapters = makeChapters(8, repeats: 4).map { ($0.title, $0.cleanedText) }
        var llmResults: [[String: Any]] = []
        for mode in [PowerMode.saver, .balanced, .maximum] {
            _ = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/reset")!)
            var settings = AppSettings()
            settings.llmProvider = .custom
            settings.customLLMBaseURL = baseURL
            settings.customLLMModel = "mock-qwen4"
            settings.customLLMParallelRequests = 4
            settings.summarizationChunkCharacterBudget = 4000
            settings.powerModeOnAdapter = mode
            settings.powerModeOnBattery = mode
            _ = PowerMonitor.shared.mode(for: settings)

            let summarizer = SummarizerClient(settings: settings)
            let started = Date()
            let output = try await summarizer.summarizeIntoChapters(
                bookTitle: "Batch Bench",
                chapters: llmChapters,
                documentType: .general,
                characterBudget: 4000,
                outputLanguage: "de"
            )
            let wall = Date().timeIntervalSince(started)
            XCTAssertFalse(output.isEmpty)
            let (statsData, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/stats")!)
            let stats = (try JSONSerialization.jsonObject(with: statsData) as? [String: Int]) ?? [:]
            llmResults.append([
                "mode": mode.rawValue,
                "configured_parallel": 4,
                "expected_parallel": mode.llmRequests(configured: 4),
                "input_chapters": llmChapters.count,
                "batched_requests": stats["total"] ?? 0,
                "max_concurrent_in_flight": stats["max_in_flight"] ?? 0,
                "wall_s": (wall * 100).rounded() / 100,
            ])
        }

        // Verify real batching (< 8 requests for 8 chapters) AND real parallelism (maximum > saver)
        let saverMax = (llmResults.first { ($0["mode"] as? String) == "saver" }?["max_concurrent_in_flight"] as? Int) ?? 0
        let balancedMax = (llmResults.first { ($0["mode"] as? String) == "balanced" }?["max_concurrent_in_flight"] as? Int) ?? 0
        let maximumMax = (llmResults.first { ($0["mode"] as? String) == "maximum" }?["max_concurrent_in_flight"] as? Int) ?? 0
        let batchedCalls = (llmResults.first?["batched_requests"] as? Int) ?? 8
        XCTAssertLessThan(batchedCalls, llmChapters.count, "Batching muss mehrere Kapitel bündeln")
        XCTAssertEqual(saverMax, 1, "Stromsparend darf höchstens 1 LLM-Anfrage parallel senden")
        XCTAssertEqual(balancedMax, 2, "Ausgewogen sollte 2 LLM-Anfragen parallel senden")
        XCTAssertGreaterThanOrEqual(maximumMax, 4, "Maximal muss volle Parallelität (4) nutzen")

        let report: [String: Any] = [
            "baseline_test_host_rss_mb": Int(baseRSSMB.rounded()),
            "tts_benchmarks": ttsResults,
            "llm_batching_benchmarks": llmResults,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: outDir.appendingPathComponent("app-perf-report.json"))
    }

    /// Opt-in (`TEST_RUNNER_ABF_V5_REAL_BENCH=1`): real end-to-end throughput test
    /// on a longer 8-chapter book (~7 min audio) with unlocked v5 defaults
    /// (Supertonic 5 steps / 4 workers, Kokoro 4 workers, Pocket 6 workers) PLUS
    /// real oMLX LLM batching & Saver-vs-Maximum speedup on the user's real model.
    @MainActor
    func testRealOMLXAndMaxTTSBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["ABF_V5_REAL_BENCH"] == "1" else {
            throw XCTSkip("Opt-in: TEST_RUNNER_ABF_V5_REAL_BENCH=1 setzen")
        }
        let work = outDir.appendingPathComponent("real-bench", isDirectory: true)
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        func processTreeRSSMB(rootPID: Int32) -> Double {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-axo", "pid,ppid,rss"]
            let pipe = Pipe()
            p.standardOutput = pipe
            guard (try? p.run()) != nil else { return 0 }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return 0 }
            var children: [Int32: [Int32]] = [:]
            var rssKB: [Int32: Double] = [:]
            for line in text.split(separator: "\n").dropFirst() {
                let parts = line.split(whereSeparator: \.isWhitespace)
                guard parts.count >= 3, let pid = Int32(parts[0]), let ppid = Int32(parts[1]), let kb = Double(parts[2]) else { continue }
                children[ppid, default: []].append(pid)
                rssKB[pid] = kb
            }
            var totalKB = 0.0
            var queue: [Int32] = [rootPID]
            var seen = Set<Int32>()
            while !queue.isEmpty {
                let cur = queue.removeFirst()
                guard seen.insert(cur).inserted else { continue }
                totalKB += rssKB[cur] ?? 0
                queue.append(contentsOf: children[cur] ?? [])
            }
            return totalKB / 1024.0
        }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        let para = "Am frühen Morgen lag noch leiser Nebel über dem weiten Tal, während der kleine Zug ruhig aus dem Bahnhof rollte. Die ersten Sonnenstrahlen streiften die Spitzen der Tannen und tauchten das Wasser des Sees in warmes Licht. Auf dem schmalen Pfad zwischen den Wiesen blieb es still, und jeder Schritt klang klar und deutlich. Wer genau hinhörte, konnte den Wind in den Zweigen und das leise Rauschen des Baches vernehmen."
        func makeChapters(_ count: Int, repeats: Int) -> [Chapter] {
            let text = Array(repeating: para, count: repeats).joined(separator: "\n\n")
            return (0..<count).map { Chapter(title: "Kapitel \($0 + 1)", rawText: text, cleanedText: text, order: $0) }
        }

        // --- 1. Long 8-chapter TTS throughput with unlocked v5 defaults ---
        // Warm up Supertonic CoreML once so cold model compile doesn't skew steady-state throughput.
        _ = try? await SupertonicCoreMLRuntime.shared.synthesize("Warmup.", voice: "M1", language: "de", steps: 5, speed: 1.0)

        var ttsResults: [[String: Any]] = []
        let ttsCases: [(TTSEngineID, String, [PowerMode])] = [
            (.supertonic3, "M1", [.saver, .maximum]),
            (.kokoroGerman, "martin", [.saver, .maximum]),
            (.pocketTTS, "de/juergen", [.saver, .maximum]),
        ]
        for (engine, voice, modes) in ttsCases {
            for mode in modes {
                let runDir = work.appendingPathComponent("tts-\(engine.rawValue)-\(mode.rawValue)", isDirectory: true)
                let chapterRoot = runDir.appendingPathComponent("chapters", isDirectory: true)
                let logsDir = runDir.appendingPathComponent("logs", isDirectory: true)
                try FileManager.default.createDirectory(at: chapterRoot, withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

                let store = LibraryStore(fileURL: runDir.appendingPathComponent("library.json"))
                let settingsStore = SettingsStore(fileURL: runDir.appendingPathComponent("settings.json"))
                var settings = AppSettings() // fresh unlocked v5 defaults!
                settings.powerModeOnAdapter = mode
                settings.powerModeOnBattery = mode
                settings.describeImagesWithVisionModel = false
                settings.autoStartOMLX = false
                settings.autoUnloadOMLXAfterPass = false
                settings.outputBaseFolderPath = runDir.appendingPathComponent("output").path
                settings.keepChapterAudioAfterPackaging = false
                settingsStore.settings = settings

                var book = BookProject(
                    title: "LongBench \(engine.rawValue) \(mode.rawValue)",
                    author: "Bench",
                    sourceType: .pdf,
                    sourceURL: URL(fileURLWithPath: "/dev/null"),
                    chapters: makeChapters(8, repeats: 2), // ~430s audio (~7 min)
                    outputFormat: .m4b,
                    voice: voice,
                    speechSpeed: 1.0
                )
                book.engineID = engine
                store.upsert(book)

                let pipeline = PipelineController(libraryStore: store, settingsStore: settingsStore,
                                                  chapterAudioRoot: chapterRoot, logsDirectory: logsDir)
                let started = Date()
                var peakMB = processTreeRSSMB(rootPID: selfPID)
                pipeline.enqueue(bookID: book.id)
                while Date().timeIntervalSince(started) < 240 {
                    peakMB = max(peakMB, processTreeRSSMB(rootPID: selfPID))
                    if let cur = store.book(id: book.id), cur.status == .completed || cur.status == .failed { break }
                    try await Task.sleep(for: .milliseconds(120))
                }
                let wall = Date().timeIntervalSince(started)
                let finished = try XCTUnwrap(store.book(id: book.id))
                XCTAssertEqual(finished.status, .completed, "\(engine.rawValue)/\(mode.rawValue): \(finished.lastErrorMessage ?? "")")
                let audioSeconds = finished.chapters.compactMap(\.audioDurationSeconds).reduce(0, +)
                let effWorkers = mode.ttsWorkers(userSetting: settings.ttsWorkers(for: engine))
                ttsResults.append([
                    "engine": engine.rawValue,
                    "mode": mode.rawValue,
                    "steps": engine == .supertonic3 ? settings.supertonicSteps : 0,
                    "effective_workers": effWorkers,
                    "chapters": 8,
                    "wall_s": (wall * 100).rounded() / 100,
                    "audio_s": (audioSeconds * 100).rounded() / 100,
                    "x_realtime_e2e": ((audioSeconds / max(wall, 0.01)) * 10).rounded() / 10,
                    "peak_tree_rss_mb": Int(peakMB.rounded()),
                ])
            }
        }

        // --- 2. Real oMLX Server + Real SummarizerClient Batching & Saver vs Maximum ---
        // Read user's real oMLX settings read-only (never mutate user's file).
        let userSettingsURL = AppPaths.applicationSupportDirectory.appendingPathComponent("settings.json")
        let userSettings = (try? JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: userSettingsURL))) ?? AppSettings()
        var omlxSettings = AppSettings()
        omlxSettings.llmProvider = .omlx
        omlxSettings.omlxBaseURL = userSettings.omlxBaseURL
        omlxSettings.omlxAPIKey = userSettings.omlxAPIKey
        omlxSettings.omlxModel = userSettings.omlxModel
        omlxSettings.omlxParallelRequests = max(3, userSettings.omlxParallelRequests)
        omlxSettings.omlxGeneration.thinkingMode = .off

        let checkClient = SummarizerClient(settings: omlxSettings)
        let wasRunning: Bool
        if case .success = await checkClient.testConnection() {
            wasRunning = true
        } else {
            wasRunning = false
            let startedOK = await OMLXLifecycleManager.startServer(timeout: 45)
            XCTAssertTrue(startedOK, "oMLX-Server konnte nicht gestartet werden")
        }
        defer {
            if !wasRunning {
                Task { _ = await OMLXLifecycleManager.stopServer(timeout: 15) }
            }
        }

        // Pick first available model if configured model isn't loaded
        let llmClient = LLMClient(settings: omlxSettings)
        let availableModels = ((try? await llmClient.listModels()) ?? []).map(\.id)
        if !availableModels.isEmpty, !availableModels.contains(omlxSettings.omlxModel) {
            omlxSettings.omlxModel = availableModels[0]
        }

        // Warm-up call so model weights are already in GPU RAM before timing Saver vs Maximum
        _ = try await SummarizerClient(settings: omlxSettings).summarizeIntoChapters(
            bookTitle: "Warmup",
            chapters: [("Start", para)],
            documentType: .general,
            characterBudget: 2000,
            outputLanguage: "de"
        )

        // 6 distinct short chapters (~860 chars each):
        // - With budget 2200 → buildBatches packs 6 chapters into 3 real batches (real batching!)
        // - Saver runs 1 batch at a time vs Maximum runs 3 batches in parallel on oMLX!
        let realChapters = makeChapters(6, repeats: 2).map { ($0.title, $0.cleanedText) }
        var omlxResults: [[String: Any]] = []
        for mode in [PowerMode.saver, .maximum] {
            var s = omlxSettings
            s.powerModeOnAdapter = mode
            s.powerModeOnBattery = mode
            _ = PowerMonitor.shared.mode(for: s)
            let callsBox = LockedBox<Int>(0)
            let started = Date()
            let summarized = try await SummarizerClient(settings: s).summarizeIntoChapters(
                bookTitle: "Real oMLX Batching",
                chapters: realChapters,
                documentType: .general,
                characterBudget: 2200,
                outputLanguage: "de",
                onProgress: { line in
                    if line.hasPrefix("Fasse ") { callsBox.withLock { $0 += 1 } }
                }
            )
            let wall = Date().timeIntervalSince(started)
            XCTAssertFalse(summarized.isEmpty)
            let totalOutChars = summarized.map(\.summarizedText.count).reduce(0, +)
            omlxResults.append([
                "model": s.omlxModel,
                "mode": mode.rawValue,
                "effective_parallel": mode.llmRequests(configured: s.omlxParallelRequests),
                "input_chapters": realChapters.count,
                "batched_llm_calls": callsBox.withLock { $0 },
                "output_chapters": summarized.count,
                "output_chars": totalOutChars,
                "wall_s": (wall * 100).rounded() / 100,
            ])
        }

        let saverWall = (omlxResults.first { ($0["mode"] as? String) == "saver" }?["wall_s"] as? Double) ?? 1
        let maxWall = (omlxResults.first { ($0["mode"] as? String) == "maximum" }?["wall_s"] as? Double) ?? 1
        let report: [String: Any] = [
            "tts_long_book_benchmarks": ttsResults,
            "real_omlx_benchmarks": omlxResults,
            "real_omlx_speedup": ((saverWall / max(maxWall, 0.01)) * 100).rounded() / 100,
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: outDir.appendingPathComponent("real-omlx-tts-bench.json"))
    }
}
