import XCTest
import AppKit
import CoreGraphics
@testable import AudiobookForge

final class DocumentAndPolishTests: XCTestCase {

    // MARK: - Two-column PDF extraction with full-width bands & paired tables

    func testPDFColumnExtractorKeepsSpanningHeaderBeforeTwoColumns() {
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        // PDFKit coordinates: larger y = higher on the page.
        let lines: [PDFColumnTextExtractor.Line] = [
            // Full-width title + abstract at top
            .init(text: "Attention Is All You Need — Full-Width Title Banner", bounds: CGRect(x: 60, y: 740, width: 492, height: 18)),
            .init(text: "Abstract: Dominant sequence transduction models are based on complex networks.", bounds: CGRect(x: 60, y: 712, width: 492, height: 11)),
            // Two columns below the spanning abstract (interleaved in y)
            .init(text: "1 Introduction", bounds: CGRect(x: 54, y: 660, width: 220, height: 12)),
            .init(text: "2 Background", bounds: CGRect(x: 326, y: 660, width: 220, height: 12)),
            .init(text: "Recurrent neural networks have long", bounds: CGRect(x: 54, y: 642, width: 230, height: 11)),
            .init(text: "The goal of reducing sequential compu-", bounds: CGRect(x: 326, y: 642, width: 230, height: 11)),
            .init(text: "been established as state of the art", bounds: CGRect(x: 54, y: 626, width: 230, height: 11)),
            .init(text: "tation forms the foundation of Extended", bounds: CGRect(x: 326, y: 626, width: 230, height: 11)),
            .init(text: "approaches in language modeling.", bounds: CGRect(x: 54, y: 610, width: 220, height: 11)),
            .init(text: "Neural GPU and ByteNet architectures.", bounds: CGRect(x: 326, y: 610, width: 225, height: 11)),
            .init(text: "Numerous efforts continue to push", bounds: CGRect(x: 54, y: 594, width: 225, height: 11)),
            .init(text: "In all of these, the number of operations", bounds: CGRect(x: 326, y: 594, width: 230, height: 11)),
            // Full-width caption at bottom
            .init(text: "Figure 1: The Transformer model architecture spanning the entire width of the page.", bounds: CGRect(x: 60, y: 120, width: 492, height: 10)),
        ]

        let ordered = PDFColumnTextExtractor.orderLines(lines, pageBounds: pageBounds)
        let texts = ordered.map(\.text)

        XCTAssertEqual(texts.first, "Attention Is All You Need — Full-Width Title Banner")
        XCTAssertEqual(texts.last, "Figure 1: The Transformer model architecture spanning the entire width of the page.")

        let introIdx = try! XCTUnwrap(texts.firstIndex(of: "1 Introduction"))
        let leftEndIdx = try! XCTUnwrap(texts.firstIndex(of: "Numerous efforts continue to push"))
        let bgIdx = try! XCTUnwrap(texts.firstIndex(of: "2 Background"))
        XCTAssertLessThan(introIdx, leftEndIdx)
        XCTAssertLessThan(leftEndIdx, bgIdx, "Entire left column must precede right column even with full-width header/footer")
    }

    func testPDFColumnExtractorPairsTwoColumnGlossaryRows() {
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        // Two-column abbreviation table: short left key paired on identical y-baseline with right definition.
        let rows: [(String, String, CGFloat)] = [
            ("AED", "Automatisierter externer Defibrillator", 700),
            ("ALS", "Advanced Life Support", 682),
            ("ASS", "Acetylsalicylsäure", 664),
            ("BGA", "Blutgasanalyse", 646),
            ("CPR", "Cardiopulmonary Resuscitation", 628),
            ("EKG", "Elektrokardiogramm", 610),
        ]
        var lines: [PDFColumnTextExtractor.Line] = []
        for (k, v, y) in rows {
            lines.append(.init(text: k, bounds: CGRect(x: 54, y: y, width: 42, height: 11)))
            lines.append(.init(text: v, bounds: CGRect(x: 240, y: y, width: 210, height: 11)))
        }

        let ordered = PDFColumnTextExtractor.orderLines(lines, pageBounds: pageBounds)
        XCTAssertEqual(ordered.count, rows.count, "Paired tabular rows should be combined row-by-row")
        XCTAssertTrue(ordered[0].text.contains("AED") && ordered[0].text.contains("Defibrillator"))
        XCTAssertTrue(ordered[5].text.contains("EKG") && ordered[5].text.contains("Elektrokardiogramm"))
    }

    // MARK: - Unnumbered paper headings & ChapterHierarchyPolicy

    func testUnnumberedPaperHeadingsDetectIMRaDSections() {
        let page: [PDFColumnTextExtractor.Line] = [
            .init(text: "Abstract", bounds: CGRect(x: 60, y: 720, width: 70, height: 13), endsParagraph: true),
            .init(text: "This paper studies a clean method for reliable speech synthesis on desktop devices.", bounds: CGRect(x: 60, y: 700, width: 450, height: 11), endsParagraph: true),
            .init(text: "Introduction", bounds: CGRect(x: 60, y: 660, width: 95, height: 13), endsParagraph: true),
            .init(text: "Modern local models enable private narration without cloud infrastructure.", bounds: CGRect(x: 60, y: 640, width: 450, height: 11), endsParagraph: true),
            .init(text: "Methods", bounds: CGRect(x: 60, y: 600, width: 65, height: 13), endsParagraph: true),
            .init(text: "We evaluate clause segmentation and silence trimming across long German sentences.", bounds: CGRect(x: 60, y: 580, width: 450, height: 11), endsParagraph: true),
            .init(text: "Results", bounds: CGRect(x: 60, y: 540, width: 60, height: 13), endsParagraph: true),
            .init(text: "Hallucinations drop to zero while throughput remains above real time.", bounds: CGRect(x: 60, y: 520, width: 450, height: 11), endsParagraph: true),
        ]

        let chapters = PDFNumberedHeadingDetector.unnumberedPaperChapters(pageLines: [page])
        XCTAssertEqual(chapters?.map(\.title), ["Abstract", "Introduction", "Methods", "Results"])
    }

    func testChapterHierarchyPolicyKeepsPapersFlatAndGroupsLargeTextbooks() {
        let paperChapters = (0..<6).map { i in
            Chapter(title: "Section \(i + 1)", groupTitle: "Main", rawText: "Body", cleanedText: "Body", order: i)
        }
        let flattenedPaper = ChapterHierarchyPolicy.apply(to: paperChapters, documentType: .paper)
        XCTAssertTrue(flattenedPaper.allSatisfy { $0.groupTitle == nil }, "Standard scientific papers must stay flat without redundant parent groups")

        var largeTextbook: [Chapter] = []
        var order = 0
        for major in 1...4 {
            for minor in 1...6 {
                largeTextbook.append(Chapter(
                    title: "\(major).\(minor) Thema \(major)-\(minor)",
                    rawText: "Text",
                    cleanedText: "Text",
                    order: order
                ))
                order += 1
            }
        }
        let grouped = ChapterHierarchyPolicy.apply(to: largeTextbook, documentType: .book)
        let groups = Set(grouped.compactMap(\.groupTitle))
        XCTAssertGreaterThanOrEqual(groups.count, 2, "Large numbered textbooks (>20 chapters) should infer parent groups")
    }

    func testSmartAutoSplitDividesMonolithicAndOversizedChapters() {
        let paragraph = String(repeating: "Dies ist ein sauberer Absatz über die Struktur von Hörbüchern und ihre natürliche Gliederung. ", count: 14)
        let hugeText = (1...18).map { idx in
            "## Abschnitt \(idx)\n\n" + paragraph
        }.joined(separator: "\n\n")

        let mono = Chapter(title: "Gesamttext", rawText: hugeText, cleanedText: hugeText, order: 0)
        let splitMono = DocumentImportService.applySmartAutoSplit(
            chapters: [mono],
            targetCharacters: 6_000,
            maxChapterCharacters: 12_000
        )
        XCTAssertGreaterThan(splitMono.count, 1, "Monolithic long chapter must be split automatically")

        let shortCh = Chapter(title: "Kurz", rawText: "Kurztext.", cleanedText: "Kurztext.", order: 0)
        let oversizedCh = Chapter(title: "Sehr lang", rawText: hugeText, cleanedText: hugeText, order: 1)
        let splitMulti = DocumentImportService.applySmartAutoSplit(
            chapters: [shortCh, oversizedCh],
            targetCharacters: 6_000,
            maxChapterCharacters: 12_000
        )
        XCTAssertGreaterThan(splitMulti.count, 2, "Oversized individual chapters above maxChapterCharacters must subdivide")
        XCTAssertEqual(splitMulti.first?.title, "Kurz")
    }

    // MARK: - Folder scanner

    func testDocumentFolderScannerFindsNestedDocumentsAndIgnoresHiddenAndMacOSX() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("abf-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let sub = tmp.appendingPathComponent("Subfolder", isDirectory: true)
        let macosx = tmp.appendingPathComponent("__MACOSX", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: macosx, withIntermediateDirectories: true)

        let pdf1 = tmp.appendingPathComponent("Alpha.pdf")
        let epub1 = sub.appendingPathComponent("Beta.epub")
        let hidden = tmp.appendingPathComponent(".hidden.pdf")
        let macGhost = macosx.appendingPathComponent("._Alpha.pdf")
        let txt = tmp.appendingPathComponent("notes.txt")
        for url in [pdf1, epub1, hidden, macGhost, txt] {
            try Data("x".utf8).write(to: url)
        }

        let found = DocumentFolderScanner.collectSupportedFiles(from: [tmp, pdf1])
        XCTAssertEqual(found.map(\.lastPathComponent), ["Alpha.pdf", "Beta.epub"])
    }

    // MARK: - Custom chat kwargs & LLMClient request body

    func testCustomChatKwargsParseAndSerializeIntoRequestBody() {
        var settings = AppSettings()
        settings.llmProvider = .omlx
        settings.omlxModel = "qwen4-test"
        settings.omlxGeneration.customChatKwargs = [
            CustomChatKwarg(key: "clear_thinking", valueType: .bool, rawValue: "true", placement: .chatTemplateKwargs, isEnabled: true),
            CustomChatKwarg(key: "top_a", valueType: .double, rawValue: "0,25", placement: .topLevelBody, isEnabled: true),
            CustomChatKwarg(key: "custom_meta", valueType: .json, rawValue: #"{"mode":"fast","n":3}"#, placement: .chatTemplateKwargs, isEnabled: true),
            CustomChatKwarg(key: "disabled_flag", valueType: .bool, rawValue: "true", placement: .topLevelBody, isEnabled: false),
            CustomChatKwarg(key: "invalid_int", valueType: .int, rawValue: "abc", placement: .topLevelBody, isEnabled: true),
        ]

        let client = LLMClient(settings: settings)
        let body = client.requestBody(
            messages: [["role": "user", "content": "Hello"]],
            model: "qwen4-test",
            purpose: .summary,
            inputCharacters: 100,
            contextWindow: 32_768
        )

        let templateKwargs = body["chat_template_kwargs"] as? [String: Any]
        XCTAssertEqual(templateKwargs?["clear_thinking"] as? Bool, true)
        let meta = templateKwargs?["custom_meta"] as? [String: Any]
        XCTAssertEqual(meta?["mode"] as? String, "fast")
        XCTAssertEqual(meta?["n"] as? Int, 3)

        XCTAssertEqual(body["top_a"] as? Double ?? -1, 0.25, accuracy: 0.0001)
        XCTAssertNil(body["disabled_flag"], "Disabled custom kwargs must not be sent")
        XCTAssertNil(body["invalid_int"], "Unparseable custom kwargs must be skipped cleanly")
    }

    // MARK: - Prompt templates Standard vs Custom toggle & Audio enhancement strength

    func testPromptTemplatesSwitchPreservesCustomDraftsAndUpgradesLegacyJSON() throws {
        var templates = PromptTemplates()
        XCTAssertFalse(templates.useCustomTemplates)
        templates.systemPrompt = "CUSTOM SYSTEM PROMPT"
        XCTAssertEqual(templates.effectiveSystemPrompt, PromptTemplates.defaultSystemPrompt, "Standard mode must return built-in default even if a custom draft exists")

        templates.useCustomTemplates = true
        XCTAssertEqual(templates.effectiveSystemPrompt, "CUSTOM SYSTEM PROMPT", "Custom mode must use the user's edited draft")

        // Legacy JSON without `useCustomTemplates` key auto-enables custom mode when text was customized.
        let legacyJSON = #"{"systemPrompt":"MY LEGACY PROMPT","userPromptTemplate":"{{text}}"}"#
        let decoded = try JSONDecoder().decode(PromptTemplates.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.useCustomTemplates)
        XCTAssertEqual(decoded.effectiveSystemPrompt, "MY LEGACY PROMPT")
    }

    func testAudioEnhancementStrengthProducesDistinctDeEsserFilters() {
        let gentle = AudioPolish.enhancementFilter(strength: .gentle)
        let standard = AudioPolish.enhancementFilter(strength: .standard)
        let strong = AudioPolish.enhancementFilter(strength: .strong)
        XCTAssertTrue(gentle.contains("deesser=i=0.14"))
        XCTAssertTrue(standard.contains("deesser=i=0.25"))
        XCTAssertTrue(strong.contains("deesser=i=0.40"))
        XCTAssertNotEqual(gentle, standard)
        XCTAssertNotEqual(standard, strong)
    }

    // MARK: - Code-rendered App Icons

    func testAllAppIconStylesRenderNonEmptyBitmaps() {
        for style in AppIconStyle.allCases {
            let img = AppIconRenderer.image(for: style, size: 128)
            XCTAssertEqual(img.size.width, 128, accuracy: 0.5, "Icon \(style.rawValue) width mismatch")
            XCTAssertEqual(img.size.height, 128, accuracy: 0.5, "Icon \(style.rawValue) height mismatch")
            XCTAssertNotNil(img.tiffRepresentation, "Icon \(style.rawValue) must produce valid image data")
        }
        XCTAssertEqual(AppIconStyle.allCases.count, 7)
    }

    // MARK: - Reverb Max-mode concurrency & quality defaults

    func testReverbRecommendedWorkersScaleCleanlyAcrossPowerModes() {
        let settings = AppSettings()
        XCTAssertEqual(TTSEngineID.reverb.recommendedWorkers, 3)
        XCTAssertEqual(settings.ttsWorkers(for: .reverb), 3)
        XCTAssertEqual(settings.reverbDiffusionSteps, 16)
        XCTAssertEqual(PowerMode.maximum.ttsWorkers(userSetting: settings.ttsWorkers(for: .reverb)), 3)
        XCTAssertEqual(PowerMode.balanced.ttsWorkers(userSetting: settings.ttsWorkers(for: .reverb)), 2)
        XCTAssertEqual(PowerMode.saver.ttsWorkers(userSetting: settings.ttsWorkers(for: .reverb)), 1)
    }

    // MARK: - Hardware RAM tiers, CPUShare floor division & Saver-only power caps

    func testHardwareMemoryClassTierMappingAndSafeCaps() {
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 8), .gb16)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 16), .gb16)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 18), .gb16)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 24), .gb24)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 36), .gb24)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 48), .gb48)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 64), .gb64)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 96), .gb64)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 128), .gb64)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 192), .gb64)
        XCTAssertEqual(HardwareMemoryClass.from(physicalMemoryGB: 512), .gb64)

        // 1. M1 Base 8 GB (MacBook Air / Mac mini): physical RAM watchdog cap stays <= 6 GB
        let m1Base8 = HardwareProfile(
            chipName: "Apple M1",
            physicalMemoryGB: 8,
            coreTiers: [CoreTier(name: "Performance", count: 4), CoreTier(name: "Efficiency", count: 4)],
            totalCores: 8,
            isDesktop: true
        )
        XCTAssertEqual(m1Base8.chipTier, .base)
        XCTAssertTrue(m1Base8.hasEfficiencyTier)
        XCTAssertEqual(m1Base8.summaryLabel, "Apple M1 · 8 GB · 4 Performance + 4 Efficiency")
        XCTAssertEqual(m1Base8.watchdogCeilingGB(for: .gb16, isAutoTier: true), 6.0)
        XCTAssertEqual(m1Base8.maxSafeWorkers(for: .reverb, memoryClass: .gb16), 1)
        XCTAssertEqual(m1Base8.maxSafeWorkers(for: .zonos3, memoryClass: .gb16), 1)

        // 2. M1 Pro 16 GB (8 Performance + 2 Efficiency): Saver thread budget respects 2 E-cores
        let m1Pro16 = HardwareProfile(
            chipName: "Apple M1 Pro",
            physicalMemoryGB: 16,
            coreTiers: [CoreTier(name: "Performance", count: 8), CoreTier(name: "Efficiency", count: 2)],
            totalCores: 10,
            isDesktop: false
        )
        XCTAssertEqual(m1Pro16.chipTier, .pro)
        XCTAssertEqual(m1Pro16.lowestTierCoreCount, 2)
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 1, mode: .saver, cores: 10, saverCoreCap: m1Pro16.lowestTierCoreCount), 2)

        // 3. M3 Base 24 GB vs M4 Pro 24 GB: Base GPU keeps tighter MLX concurrency
        let m3Base24 = HardwareProfile(
            chipName: "Apple M3",
            physicalMemoryGB: 24,
            coreTiers: [CoreTier(name: "Performance", count: 4), CoreTier(name: "Efficiency", count: 4)],
            totalCores: 8,
            isDesktop: false
        )
        let m4Pro24 = HardwareProfile(
            chipName: "Apple M4 Pro",
            physicalMemoryGB: 24,
            coreTiers: [CoreTier(name: "Performance", count: 10), CoreTier(name: "Efficiency", count: 4)],
            totalCores: 14,
            isDesktop: true
        )
        XCTAssertEqual(m3Base24.maxSafeWorkers(for: .kokoroGerman, memoryClass: .gb24), 2)
        XCTAssertEqual(m3Base24.maxSafeWorkers(for: .reverb, memoryClass: .gb24), 1)
        XCTAssertEqual(m4Pro24.maxSafeWorkers(for: .kokoroGerman, memoryClass: .gb24), 3)
        XCTAssertEqual(m4Pro24.maxSafeWorkers(for: .reverb, memoryClass: .gb24), 2)

        // 4. M5 Base (Super + Efficiency) vs M5 Pro (Super + Performance, NO Efficiency cores!)
        let m5Base16 = HardwareProfile(
            chipName: "Apple M5",
            physicalMemoryGB: 16,
            coreTiers: [CoreTier(name: "Super", count: 4), CoreTier(name: "Efficiency", count: 6)],
            totalCores: 10,
            isDesktop: false
        )
        XCTAssertEqual(m5Base16.summaryLabel, "Apple M5 · 16 GB · 4 Super + 6 Efficiency")
        XCTAssertTrue(m5Base16.hasEfficiencyTier)

        let m5Pro48 = HardwareProfile(
            chipName: "Apple M5 Pro",
            physicalMemoryGB: 48,
            coreTiers: [CoreTier(name: "Super", count: 5), CoreTier(name: "Performance", count: 10)],
            totalCores: 15,
            isDesktop: false
        )
        XCTAssertEqual(m5Pro48.summaryLabel, "Apple M5 Pro · 48 GB · 5 Super + 10 Performance")
        XCTAssertFalse(m5Pro48.hasEfficiencyTier)
        XCTAssertFalse(PowerMode.saver.summary(hasEfficiencyTier: m5Pro48.hasEfficiencyTier).contains("Effizienz"))
        XCTAssertEqual(m5Pro48.recommendedWorkers(for: .phonon, memoryClass: .gb48), 12)
        XCTAssertEqual(m5Pro48.recommendedWorkers(for: .piper, memoryClass: .gb48), 12)
        XCTAssertEqual(m5Pro48.recommendedWorkers(for: .kitten, memoryClass: .gb48), 12)
        XCTAssertEqual(m5Pro48.recommendedWorkers(for: .pocketTTS, memoryClass: .gb48), 10)
        XCTAssertEqual(m5Pro48.recommendedWorkers(for: .kokoroGerman, memoryClass: .gb48), 6)
        XCTAssertEqual(m5Pro48.recommendedWorkers(for: .kikiri, memoryClass: .gb48), 8)
        XCTAssertEqual(m5Pro48.recommendedWorkers(for: .reverb, memoryClass: .gb48), 3)
        XCTAssertEqual(m5Pro48.recommendedWorkers(for: .ming3, memoryClass: .gb48), 3)

        // 5. Desktop Ultra workstation (M5/M6 Ultra, 256 GB, 36 cores)
        let m5UltraDesktop = HardwareProfile(
            chipName: "Apple M5 Ultra",
            physicalMemoryGB: 256,
            coreTiers: [CoreTier(name: "Super", count: 12), CoreTier(name: "Performance", count: 24)],
            totalCores: 36,
            isDesktop: true
        )
        XCTAssertEqual(m5UltraDesktop.chipTier, .ultra)
        XCTAssertEqual(m5UltraDesktop.detectedMemoryClass, .gb64)
        XCTAssertEqual(m5UltraDesktop.maxSafeWorkers(for: .phonon, memoryClass: .gb64), 16)
        XCTAssertEqual(m5UltraDesktop.maxSafeWorkers(for: .piper, memoryClass: .gb64), 16)
        XCTAssertEqual(m5UltraDesktop.maxSafeWorkers(for: .pocketTTS, memoryClass: .gb64), 12)
        XCTAssertEqual(m5UltraDesktop.maxSafeWorkers(for: .voxCPM2, memoryClass: .gb64), 3)
        XCTAssertEqual(m5UltraDesktop.recommendedWorkers(for: .reverb, memoryClass: .gb64), 4)

        // 6. Future M6 3-tier chip (Super + Performance + Efficiency)
        let m6Max = HardwareProfile(
            chipName: "Apple M6 Max",
            physicalMemoryGB: 64,
            coreTiers: [
                CoreTier(name: "Super", count: 6),
                CoreTier(name: "Performance", count: 8),
                CoreTier(name: "Efficiency", count: 4),
            ],
            totalCores: 18,
            isDesktop: false
        )
        XCTAssertEqual(m6Max.chipTier, .max)
        XCTAssertTrue(m6Max.hasEfficiencyTier)
        XCTAssertEqual(m6Max.lowestTierCoreCount, 4)
        XCTAssertEqual(m6Max.summaryLabel, "Apple M6 Max · 64 GB · 6 Super + 8 Performance + 4 Efficiency")

        // 7. Live host Mac sanity: kernel-reported core tiers must sum to physical core count and never hardcode wrong letters
        let host = HardwareProfile.current
        XCTAssertFalse(host.coreTiers.isEmpty)
        XCTAssertEqual(host.coreTiers.reduce(0) { $0 + $1.count }, host.totalCores)
        for tier in host.coreTiers {
            XCTAssertTrue(host.summaryLabel.contains("\(tier.count) \(tier.name)"))
        }

        var settings = AppSettings()
        settings.hardwareMemoryTier = .gb16
        settings.applyRecommendedWorkersForCurrentHardware()
        XCTAssertEqual(settings.ttsWorkers(for: .reverb), 1)
        XCTAssertLessThanOrEqual(settings.autoRAMLimitGB(for: .ming3, workers: 4), HardwareMemoryClass.gb16.watchdogCeilingGB)
    }

    func testCPUShareFloorDivisionAvoidsOversubscription() {
        // 15-core M5 Pro in Maximum mode: workers * threads must never exceed 15 cores.
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 12, mode: .maximum, cores: 15), 1)
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 10, mode: .maximum, cores: 15), 1)
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 8, mode: .maximum, cores: 15), 1)
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 6, mode: .maximum, cores: 15), 2)
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 4, mode: .maximum, cores: 15), 3)
        // Balanced shares half the cores (7 on 15-core Mac).
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 6, mode: .balanced, cores: 15), 1)
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 3, mode: .balanced, cores: 15), 2)
        // Saver stays capped at min(4, lowestTierCoreCount).
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 1, mode: .saver, cores: 15, saverCoreCap: 10), 4)
        XCTAssertEqual(CPUShare.threadsPerWorker(workers: 1, mode: .saver, cores: 10, saverCoreCap: 2), 2)
    }

    func testSaverPowerCapsApplyExclusivelyInSaverMode() {
        let prevMode = PowerProfile.current
        let prevMem = PowerProfile.currentMemoryClass
        let prevBudget = PowerProfile.currentSaverBudget
        defer {
            PowerProfile.current = prevMode
            PowerProfile.currentMemoryClass = prevMem
            PowerProfile.currentSaverBudget = prevBudget
        }

        // Default off: never sends gpu_power_limit_w even in Saver mode.
        var settings = AppSettings()
        settings.llmProvider = .omlx
        XCTAssertEqual(settings.saverOMLXPowerLimitWatts, 0)
        XCTAssertEqual(settings.saverPowerBudget, .full)
        PowerProfile.current = .saver
        let defaultBody = LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 1000, contextWindow: 32_768)
        XCTAssertNil(defaultBody["gpu_power_limit_w"])

        // Enabled (25 W): sent ONLY for oMLX in Saver mode.
        settings.saverOMLXPowerLimitWatts = 25
        PowerProfile.current = .maximum
        XCTAssertNil(LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 1000, contextWindow: 32_768)["gpu_power_limit_w"])
        PowerProfile.current = .balanced
        XCTAssertNil(LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 1000, contextWindow: 32_768)["gpu_power_limit_w"])
        PowerProfile.current = .saver
        XCTAssertEqual(LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 1000, contextWindow: 32_768)["gpu_power_limit_w"] as? Int, 25)

        // LM Studio and Custom endpoints never receive oMLX's gpu_power_limit_w field.
        settings.llmProvider = .lmStudio
        XCTAssertNil(LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 1000, contextWindow: 32_768)["gpu_power_limit_w"])
        settings.llmProvider = .custom
        XCTAssertNil(LLMClient(settings: settings).requestBody(messages: [], model: "m", purpose: .summary, inputCharacters: 1000, contextWindow: 32_768)["gpu_power_limit_w"])

        // Process.applyPowerProfile() enforces Saver duty-cycle ONLY in .saver mode.
        PowerProfile.currentMemoryClass = .gb16
        PowerProfile.currentSaverBudget = .ultraQuiet
        PowerProfile.current = .maximum
        let maxProc = Process()
        maxProc.applyPowerProfile()
        XCTAssertEqual(maxProc.environment?["ABF_SAVER_DUTY_PCT"], "100")
        XCTAssertEqual(maxProc.environment?["ABF_MLX_CACHE_MB"], "256")

        PowerProfile.current = .saver
        let saverProc = Process()
        saverProc.applyPowerProfile()
        XCTAssertEqual(saverProc.environment?["ABF_SAVER_DUTY_PCT"], "40")
        XCTAssertEqual(saverProc.environment?["ABF_MLX_CACHE_MB"], "64")
    }

    // MARK: - Multi-document real & synthetic PDF auto-splitting verification

    func testRealTestBooksAndSyntheticUnformattedPDFAutoSplitting() async throws {
        // 1. Synthetic monolithic unformatted plain-text PDF (zero outline, zero headings, ~26k chars)
        let monoURL = makeMonolithicPlainTextPDF(paragraphs: 44)
        defer { try? FileManager.default.removeItem(at: monoURL) }
        var monoSettings = AppSettings()
        monoSettings.autoSplitEnabled = true
        monoSettings.autoSplitTargetCharacters = 6_000
        let monoBook = try await DocumentImportService.importDocument(at: monoURL, settings: monoSettings)
        XCTAssertGreaterThanOrEqual(monoBook.chapters.count, 3, "Monolithic plain-text PDF must auto-split into balanced chapters")
        XCTAssertTrue(monoBook.chapters.allSatisfy { $0.groupTitle == nil }, "Short auto-split plain-text doc should remain flat")

        // 2. Real scientific paper (Attention Is All You Need) imported as Paper (when local dev-docs/TestBooks is present)
        let testBooksRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("dev-docs/TestBooks", isDirectory: true)
        let attentionURL = testBooksRoot.appendingPathComponent("Attention_Is_All_You_Need.pdf")
        if FileManager.default.fileExists(atPath: attentionURL.path) {
            var paperSettings = AppSettings()
            paperSettings.defaultDocumentType = .paper
            let paperBook = try await DocumentImportService.importDocument(at: attentionURL, settings: paperSettings)
            XCTAssertGreaterThanOrEqual(paperBook.chapters.count, 5, "Attention paper should extract structured sections")
            XCTAssertTrue(paperBook.chapters.allSatisfy { $0.groupTitle == nil }, "Standard scientific paper must stay flat without redundant parent groups")
        }

        // 3. Real literary EPUBs (A Christmas Carol + The Time Machine)
        for epubName in ["A_Christmas_Carol.epub", "The_Time_Machine.epub"] {
            let epubURL = testBooksRoot.appendingPathComponent(epubName)
            if FileManager.default.fileExists(atPath: epubURL.path) {
                let book = try await DocumentImportService.importDocument(at: epubURL, settings: AppSettings())
                XCTAssertGreaterThanOrEqual(book.chapters.count, 5, "\(epubName) should extract multiple chapters")
            }
        }
    }

    // MARK: - Opt-in live E2E test against running Splash/Qwen 4 + real TTS + M4B packager

    func testLiveSplashQwen4AndAudioE2E() async throws {
        guard ProcessInfo.processInfo.environment["ABF_LIVE_SPLASH_E2E"] == "1" else {
            throw XCTSkip("Set ABF_LIVE_SPLASH_E2E=1 to run live Splash/Qwen 4 + TTS E2E test")
        }

        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("abf-live-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer {
            CustomEndpointKeychain.keyOverride = nil
            try? FileManager.default.removeItem(at: workDir)
        }
        CustomEndpointKeychain.keyOverride = .some("admin")

        var settings = AppSettings()
        settings.llmProvider = .custom
        settings.customLLMBaseURL = "http://127.0.0.1:4300/v1"
        settings.customLLMModel = "local/Qwen4-35B-A3B-GGUF"
        if var qwenTemplate = LLMModelProfile.builtInTemplates.first(where: { $0.schemaPattern.lowercased().contains("qwen4") }) {
            qwenTemplate.options.customChatKwargs = [
                CustomChatKwarg(key: "enable_thinking", valueType: .bool, rawValue: "false", placement: .chatTemplateKwargs, isEnabled: true),
                CustomChatKwarg(key: "preserve_thinking", valueType: .bool, rawValue: "false", placement: .chatTemplateKwargs, isEnabled: true),
            ]
            settings.llmModelProfiles = [qwenTemplate]
        }

        // 1. Verify live model discovery + context window
        let llm = LLMClient(settings: settings)
        let models = try await llm.listModels()
        XCTAssertTrue(models.contains(where: { $0.id == "local/Qwen4-35B-A3B-GGUF" }), "Live Splash server must report Qwen4 model")

        // 2. Import real Attention paper & condense first 6 content chapters via 2x parallel Qwen 4 calls
        let attentionURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("dev-docs/TestBooks/Attention_Is_All_You_Need.pdf")
        guard FileManager.default.fileExists(atPath: attentionURL.path) else {
            throw XCTSkip("Local dev-docs/TestBooks/Attention_Is_All_You_Need.pdf not present")
        }
        var paperSettings = settings
        paperSettings.defaultDocumentType = .paper
        paperSettings.customLLMParallelRequests = 2
        let prevPowerMode = PowerProfile.current
        PowerProfile.current = .maximum
        defer { PowerProfile.current = prevPowerMode }
        let imported = try await DocumentImportService.importDocument(at: attentionURL, settings: paperSettings)
        let sampleInputs = imported.chapters.prefix(6).map { (title: $0.title, text: ImageDescriptionMarker.unwrap($0.cleanedText)) }
        XCTAssertFalse(sampleInputs.isEmpty)

        let logLines = LockedBox<[String]>([])
        let progressSnapshots = LockedBox<[SummarizerClient.Progress]>([])
        let summarizer = SummarizerClient(settings: paperSettings)
        let condensed = try await summarizer.summarizeIntoChapters(
            bookTitle: imported.title,
            chapters: sampleInputs,
            documentType: .paper,
            characterBudget: 12_000,
            contextWindow: models.first?.contextWindow,
            outputLanguage: "en",
            onProgress: { line in logLines.withLock { $0.append(line) } },
            onStructuredProgress: { snap in progressSnapshots.withLock { $0.append(snap) } }
        )
        let snaps = progressSnapshots.withLock { $0 }
        let maxReportedTPS = snaps.compactMap(\.lastTokensPerSecond).max() ?? 0
        let reportedStreams = snaps.map(\.parallelStreams).max() ?? 1
        print("LIVE_QWEN4_LOG:\n" + logLines.withLock { $0 }.joined(separator: "\n"))
        print("LIVE_QWEN4_PARALLEL: streams=\(reportedStreams), aggregated_max_tps=\(String(format: "%.1f", maxReportedTPS))")
        print("LIVE_QWEN4_CHAPTERS: \(condensed.count) -> \(condensed.map(\.title))")
        XCTAssertGreaterThanOrEqual(reportedStreams, 2, "2x parallel LLM batching must be active on multi-call paper")
        XCTAssertGreaterThan(maxReportedTPS, 150, "Aggregated 2x parallel tokens/s should reflect combined throughput (>150 tok/s)")
        XCTAssertFalse(condensed.isEmpty)
        for ch in condensed {
            XCTAssertFalse(ch.summarizedText.contains("<think>"), "No-think profile must not leak <think> reasoning into narration")
            XCTAssertGreaterThan(ch.summarizedText.count, 100)
        }

        // 2b. Benchmark Supertonic 3 CoreML 2w vs 4w vs 6w on this Mac
        let coreML = SupertonicCoreMLRuntime.shared
        if coreML.isInstalled {
            _ = try await coreML.synthesize("Warmup sentence.", voice: "M1", language: "en", steps: 8, speed: 1.0)
            let benchSentences = [
                "Modern neural speech models run completely locally on Apple Silicon.",
                "Clean pauses and even loudness make long textbooks comfortable to listen to.",
                "Each chapter is encoded directly without leaving temporary wave files behind.",
                "Parallel synthesis scales cleanly when worker limits respect unified memory.",
            ]
            for workers in [2, 4, 6] {
                let t0 = Date()
                let totalAudio = try await withThrowingTaskGroup(of: Double.self) { group -> Double in
                    for w in 0..<workers {
                        group.addTask {
                            var s = 0.0
                            for sentence in benchSentences {
                                let pcm = try await coreML.synthesize(sentence, voice: w % 2 == 0 ? "M1" : "F1", language: "en", steps: 8, speed: 1.0)
                                s += Double(pcm.count) / Double(SupertonicCoreMLRuntime.sampleRate)
                            }
                            return s
                        }
                    }
                    return try await group.reduce(0, +)
                }
                let dt = Date().timeIntervalSince(t0)
                print(String(format: "LIVE_SUPERTONIC_COREML: workers=%d audio=%.1fs wall=%.2fs -> %.1fx RT", workers, totalAudio, dt, totalAudio / max(0.01, dt)))
            }
        }

        // 3. Synthesize condensed chapter 1 with Supertonic 3 CoreML + package to M4B
        let firstCondensed = condensed[0]
        let shortExcerpt = String(firstCondensed.summarizedText.prefix(550))
        let chAudioURL = workDir.appendingPathComponent("ch01.m4a")
        let supertonic = SupertonicEngine(settings: settings, environment: .shared)
        guard await supertonic.isReady() else {
            throw XCTSkip("Supertonic 3 not installed")
        }
        let synthResult = try await supertonic.synthesize(
            text: shortExcerpt,
            voice: "en/F1",
            speed: 1.0,
            outputURL: chAudioURL,
            onProgress: { _ in }
        )
        XCTAssertGreaterThan(synthResult.durationSeconds, 4.0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: chAudioURL.path))

        var packagedChapter = Chapter(title: firstCondensed.title, rawText: shortExcerpt, cleanedText: shortExcerpt, summarizedText: shortExcerpt, order: 0)
        packagedChapter.audioDurationSeconds = synthResult.durationSeconds
        let packagedBook = BookProject(
            title: "Attention Live E2E",
            author: "Vaswani et al.",
            sourceType: .pdf,
            sourceURL: attentionURL,
            chapters: [packagedChapter],
            outputFormat: .m4b,
            engineID: .supertonic3,
            voice: "en/F1",
            speechSpeed: 1.0
        )
        let m4bURL = try await MP4ChapterPackager(settings: settings, format: .m4b).package(
            book: packagedBook,
            chapterAudioFiles: [ChapterAudioFile(chapter: packagedChapter, url: chAudioURL)],
            outputDirectory: workDir,
            onProgress: { _ in }
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: m4bURL.path))
        let m4bBytes = (try? FileManager.default.attributesOfItem(atPath: m4bURL.path)[.size] as? Int64) ?? 0
        print("LIVE_M4B_PACKAGED: \(m4bURL.lastPathComponent), \(m4bBytes) bytes, \(String(format: "%.1f", synthResult.durationSeconds))s")
        XCTAssertGreaterThan(m4bBytes, 20_000)

        // 4. Verify in-process CoreML engine release
        await EngineMemoryCleaner.releaseInProcessEngines()
    }

    private func makeMonolithicPlainTextPDF(paragraphs: Int) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("abf-mono-\(UUID().uuidString).pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else { fatalError() }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11)]
        let perPage = 4
        var idx = 0
        while idx < paragraphs {
            ctx.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            let chunk = (idx..<min(paragraphs, idx + perPage)).map { p in
                "Absatz Nummer \(p + 1) beschreibt ohne eigene Überschrift einen zusammenhängenden Gedanken über moderne Hörbuchproduktion, klare Aussprache, angenehme Pausen und flüssiges Vorlesen auf lokalen Geräten. Dabei achten wir auf natürliche Satzlängen und eine ausgewogene Struktur, damit Hörerinnen und Hörer auch bei längeren unformatierten Dokumenten niemals den roten Faden verlieren. Ein ruhiger Wechsel zwischen langen und kurzen Sätzen sorgt zusätzlich für einen sehr angenehmen Klang beim Zuhören."
            }.joined(separator: "\n\n")
            let fs = CTFramesetterCreateWithAttributedString(NSAttributedString(string: chunk, attributes: attrs))
            let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), CGPath(rect: CGRect(x: 60, y: 60, width: 492, height: 672), transform: nil), nil)
            CTFrameDraw(frame, ctx)
            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
            idx += perPage
        }
        ctx.closePDF()
        return url
    }
}
