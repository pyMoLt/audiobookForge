import XCTest
import SwiftUI
import CoreGraphics
@testable import AudiobookForge

final class LibraryAndEditorFeatureTests: XCTestCase {

    // MARK: - Shelf texture channel ordering

    func testShelfTextureWoodHasWarmBrownPixelsNotBlue() throws {
        let image = try XCTUnwrap(ShelfTextureCache.wood(vertical: false, dark: false, cols: 16, rows: 8))
        let rgb = try sampleRGB(image: image, x: 4, y: 4)
        // Warm wood (r ≈ 0.76, g ≈ 0.50, b ≈ 0.30) must keep red noticeably above blue.
        XCTAssertGreaterThan(rgb.r, rgb.b + 40, "Wood pixel must be warm brown (R > B), got \(rgb)")
    }

    func testShelfTextureSpinePreservesRedChannel() throws {
        let image = try XCTUnwrap(ShelfTextureCache.spine(color: Color(red: 0.85, green: 0.12, blue: 0.15), gold: Color(red: 0.9, green: 0.75, blue: 0.2), cols: 16, rows: 32))
        let rgb = try sampleRGB(image: image, x: 8, y: 16)
        XCTAssertGreaterThan(rgb.r, 150, "Red book spine must stay red, got \(rgb)")
        XCTAssertLessThan(rgb.b, 80, "Red book spine must not swap red into blue, got \(rgb)")
    }

    private func sampleRGB(image: CGImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw XCTSkip("Could not create sample CGContext")
        }
        // Render the target pixel into a 1×1 RGBA buffer to verify final channel order.
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (pixel[0], pixel[1], pixel[2])
    }

    // MARK: - Voice gallery gender filter

    func testVoiceGalleryGenderFilterMatchesRealCatalogVoices() {
        let deVoices = VoiceCatalog.profiles(language: "de")
        XCTAssertFalse(deVoices.isEmpty)

        let femaleVoices = deVoices.filter { VoiceGalleryView.GenderFilter.female.matches($0.gender) }
        let maleVoices = deVoices.filter { VoiceGalleryView.GenderFilter.male.matches($0.gender) }
        let allVoices = deVoices.filter { VoiceGalleryView.GenderFilter.all.matches($0.gender) }

        XCTAssertFalse(femaleVoices.isEmpty, "Female filter must match German female voices")
        XCTAssertFalse(maleVoices.isEmpty, "Male filter must match German male voices")
        XCTAssertEqual(allVoices.count, deVoices.count)
        XCTAssertTrue(femaleVoices.allSatisfy { $0.gender == .female })
        XCTAssertTrue(maleVoices.allSatisfy { $0.gender == .male })
    }

    // MARK: - Duplicate import detection

    func testDuplicateImportDetectorMatchesPathSizeAndContent() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("abf-dup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let dirA = tmp.appendingPathComponent("A", isDirectory: true)
        let dirB = tmp.appendingPathComponent("B", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        let pdfA = dirA.appendingPathComponent("Gynäkologie.pdf")
        let pdfCopy = dirB.appendingPathComponent("Gynäkologie.pdf")
        let pdfDifferent = dirB.appendingPathComponent("AnderesBuch.pdf")
        let payload = Data(repeating: 0x41, count: 4096)
        try payload.write(to: pdfA)
        try payload.write(to: pdfCopy)
        try Data(repeating: 0x42, count: 2048).write(to: pdfDifferent)

        var existing = BookProject(
            title: "Gynäkologie und Geburtshilfe",
            author: "Prof. Muster",
            sourceType: .pdf,
            sourceURL: pdfA,
            chapters: [],
            outputFormat: .m4b,
            voice: "martin",
            speechSpeed: 1.0
        )
        existing.status = .completed

        // Exact path match catches re-importing the same file.
        let matchExact = DuplicateImportDetector.findFileMatch(for: pdfA, in: [existing])
        XCTAssertEqual(matchExact?.reason, .sameFilePath)
        XCTAssertEqual(matchExact?.existingBookID, existing.id)

        // Matching filename and byte size catches copied or moved files.
        let matchMoved = DuplicateImportDetector.findFileMatch(for: pdfCopy, in: [existing])
        XCTAssertEqual(matchMoved?.reason, .sameFileNameAndSize)
        XCTAssertEqual(matchMoved?.existingBookID, existing.id)

        // Unrelated file does not trigger a file-level match.
        XCTAssertNil(DuplicateImportDetector.findFileMatch(for: pdfDifferent, in: [existing]))

        // Content fallback catches renamed files with the same normalized title and author.
        let renamedImport = BookProject(
            title: "Gynäkologie und Geburtshilfe!",
            author: "prof muster",
            sourceType: .pdf,
            sourceURL: pdfDifferent,
            chapters: [],
            outputFormat: .m4b,
            voice: "martin",
            speechSpeed: 1.0
        )
        let matchContent = DuplicateImportDetector.findContentMatch(for: renamedImport, in: [existing])
        XCTAssertEqual(matchContent?.reason, .sameTitleAndAuthor)
        XCTAssertEqual(matchContent?.existingBookID, existing.id)

        // Different author with the same title is not treated as a duplicate.
        let otherAuthor = BookProject(
            title: "Gynäkologie und Geburtshilfe",
            author: "Dr. Jemand Anders",
            sourceType: .pdf,
            sourceURL: pdfDifferent,
            chapters: [],
            outputFormat: .m4b,
            voice: "martin",
            speechSpeed: 1.0
        )
        XCTAssertNil(DuplicateImportDetector.findContentMatch(for: otherAuthor, in: [existing]))
    }

    // MARK: - Safe book deletion

    func testBookDeletionSafetyGuardsProtectSourceAndSharedFolders() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("abf-del-guard-\(UUID().uuidString)", isDirectory: true)
        let baseOut = tmp.appendingPathComponent("Audiobooks", isDirectory: true)
        let bookDir = baseOut.appendingPathComponent("Author/Mein Buch", isDirectory: true)
        let sharedDir = baseOut.appendingPathComponent("Shared", isDirectory: true)
        let sourcePDF = tmp.appendingPathComponent("Original.pdf")
        try FileManager.default.createDirectory(at: bookDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sharedDir, withIntermediateDirectories: true)
        try Data("pdf".utf8).write(to: sourcePDF)
        defer { try? FileManager.default.removeItem(at: tmp) }

        var bookA = BookProject(title: "Mein Buch", author: "Author", sourceType: .pdf, sourceURL: sourcePDF, chapters: [], outputFormat: .m4b, voice: "martin", speechSpeed: 1.0)
        bookA.outputDirectoryURL = bookDir

        var bookB = BookProject(title: "Zweites Buch", author: "Author", sourceType: .pdf, sourceURL: sourcePDF, chapters: [], outputFormat: .m4b, voice: "martin", speechSpeed: 1.0)
        bookB.outputDirectoryURL = sharedDir

        // Dedicated per-book output directory is allowed.
        XCTAssertTrue(BookDeletionService.isSafeOutputTarget(bookDir, book: bookA, allBooks: [bookA, bookB], outputBaseFolderPath: baseOut.path))
        // Original source PDF and any ancestor containing it must never be deleted.
        XCTAssertFalse(BookDeletionService.isSafeOutputTarget(sourcePDF, book: bookA, allBooks: [bookA], outputBaseFolderPath: baseOut.path))
        XCTAssertFalse(BookDeletionService.isSafeOutputTarget(tmp, book: bookA, allBooks: [bookA], outputBaseFolderPath: baseOut.path))
        // Base output root, home directory, and filesystem root are always protected.
        XCTAssertFalse(BookDeletionService.isSafeOutputTarget(baseOut, book: bookA, allBooks: [bookA], outputBaseFolderPath: baseOut.path))
        XCTAssertFalse(BookDeletionService.isSafeOutputTarget(FileManager.default.homeDirectoryForCurrentUser, book: bookA, allBooks: [bookA], outputBaseFolderPath: baseOut.path))
        XCTAssertFalse(BookDeletionService.isSafeOutputTarget(URL(fileURLWithPath: "/"), book: bookA, allBooks: [bookA], outputBaseFolderPath: baseOut.path))
        // Directories referenced by another book must not be deleted as a whole.
        var bookAShared = bookA
        bookAShared.outputDirectoryURL = sharedDir
        XCTAssertFalse(BookDeletionService.isSafeOutputTarget(sharedDir, book: bookAShared, allBooks: [bookAShared, bookB], outputBaseFolderPath: baseOut.path))
    }

    @MainActor
    func testBookDeletionRemovesFilesInFullScopeAndKeepsSourcePDF() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("abf-del-run-\(UUID().uuidString)", isDirectory: true)
        let appSupport = tmp.appendingPathComponent("AppSupport", isDirectory: true)
        let baseOut = tmp.appendingPathComponent("Audiobooks", isDirectory: true)
        let authorDir = baseOut.appendingPathComponent("Max Mustermann", isDirectory: true)
        let bookOutDir = authorDir.appendingPathComponent("Testbuch", isDirectory: true)
        let sourcePDF = tmp.appendingPathComponent("Original.pdf")
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bookOutDir, withIntermediateDirectories: true)
        try Data("orig-pdf".utf8).write(to: sourcePDF)
        let m4bFile = bookOutDir.appendingPathComponent("Testbuch.m4b")
        try Data(repeating: 0x33, count: 2048).write(to: m4bFile)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let libraryStore = LibraryStore(root: appSupport)
        let settingsStore = SettingsStore(fileURL: appSupport.appendingPathComponent("settings.json"))
        settingsStore.settings.outputBaseFolderPath = baseOut.path
        let pipeline = PipelineController(libraryStore: libraryStore, settingsStore: settingsStore)
        let playback = PlaybackSession()
        let defaultsSuite = "abf.del.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsSuite))
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }

        // libraryOnly removes app state while keeping finished audiobook files intact.
        var book1 = BookProject(title: "Testbuch", author: "Max Mustermann", sourceType: .pdf, sourceURL: sourcePDF, chapters: [], outputFormat: .m4b, voice: "martin", speechSpeed: 1.0)
        book1.status = .completed
        book1.outputDirectoryURL = bookOutDir
        book1.packagedAudio = PackagedAudioInfo(url: m4bFile, bookmarkData: Data(), sizeBytes: 2048, verifiedAt: Date())
        libraryStore.upsert(book1)
        PlaybackProgressStore.save(.init(chapterIndex: 0, time: 12, isAbsolute: true, lastPlayedAt: Date()), bookID: book1.id, defaults: defaults)

        BookDeletionService.delete(
            book: book1,
            scope: .libraryOnly,
            libraryStore: libraryStore,
            pipelineController: pipeline,
            playback: playback,
            settings: settingsStore.settings,
            defaults: defaults
        )

        XCTAssertNil(libraryStore.book(id: book1.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: m4bFile.path), "libraryOnly must keep exported audiobook file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourcePDF.path), "Original source PDF must never be deleted")
        XCTAssertNil(PlaybackProgressStore.load(bookID: book1.id, defaults: defaults))

        // includeAudiobookFiles removes the book folder and empty author folder while keeping baseOut and sourcePDF.
        var book2 = BookProject(title: "Testbuch", author: "Max Mustermann", sourceType: .pdf, sourceURL: sourcePDF, chapters: [], outputFormat: .m4b, voice: "martin", speechSpeed: 1.0)
        book2.status = .completed
        book2.outputDirectoryURL = bookOutDir
        book2.packagedAudio = PackagedAudioInfo(url: m4bFile, bookmarkData: Data(), sizeBytes: 2048, verifiedAt: Date())
        libraryStore.upsert(book2)

        BookDeletionService.delete(
            book: book2,
            scope: .includeAudiobookFiles,
            libraryStore: libraryStore,
            pipelineController: pipeline,
            playback: playback,
            settings: settingsStore.settings,
            defaults: defaults
        )

        XCTAssertNil(libraryStore.book(id: book2.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: bookOutDir.path), "Book output folder must be deleted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: authorDir.path), "Empty parent author folder should be cleaned up")
        XCTAssertTrue(FileManager.default.fileExists(atPath: baseOut.path), "Output root folder must stay")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourcePDF.path), "Original source PDF must NEVER be deleted")
    }

    // MARK: - Clone engine speed tiers

    func testCloneSpeedHintsAreChipAgnostic() {
        for engine in TTSEngineID.cloneEngines {
            XCTAssertFalse(engine.cloneSpeedHint.isEmpty)
            XCTAssertFalse(engine.cloneSpeedHint.contains("×"), "Clone speed hint must not hardcode chip-specific multipliers: \(engine.cloneSpeedHint)")
            XCTAssertFalse(engine.cloneMenuLabel.contains("×"), "Clone menu label must not hardcode chip-specific multipliers: \(engine.cloneMenuLabel)")
            XCTAssertTrue(engine.cloneMenuLabel.contains(engine.shortLicense))
        }
    }

    // MARK: - Smart chapter splitting & Oberkapitel

    func testSmartChapterSplitterPrefersDetectedSubheadings() {
        let paraA = String(repeating: "Einleitungstext zur Anatomie der Zelle und ihrer Organellen. ", count: 12)
        let paraB = String(repeating: "Weitere wichtige Details zum Zellkern und zur Transkription. ", count: 12)
        let subheading = "1.2 Pathophysiologie"
        let paraC = String(repeating: "Bei pathologischen Veränderungen kommt es zu charakteristischen Störungen. ", count: 12)
        let paraD = String(repeating: "Abschließende klinische Bewertung und therapeutische Konsequenzen. ", count: 12)

        let text = [paraA, paraB, subheading, paraC, paraD].joined(separator: "\n\n")
        let chapter = Chapter(title: "1 Grundlagen", groupTitle: "Teil I", rawText: text, cleanedText: text, order: 0)

        let subheadings = SmartChapterSplitter.detectSubheadings(in: SmartChapterSplitter.paragraphs(of: text))
        XCTAssertEqual(subheadings.map(\.paragraphIndex), [2])
        XCTAssertEqual(subheadings.first?.title, "1.2 Pathophysiologie")

        // Smart 2-way split snaps to the detected subheading and adopts its title.
        let twoParts = SmartChapterSplitter.split(chapter: chapter, into: 2)
        XCTAssertEqual(twoParts.count, 2)
        XCTAssertEqual(twoParts[0].title, "1 Grundlagen")
        XCTAssertEqual(twoParts[1].title, "1.2 Pathophysiologie")
        XCTAssertEqual(twoParts[0].groupTitle, "Teil I")
        XCTAssertEqual(twoParts[1].groupTitle, "Teil I")
        XCTAssertTrue(twoParts[1].cleanedText.hasPrefix("1.2 Pathophysiologie"))

        // Splitting at all detected subheadings respects the minimum section size.
        let bySub = SmartChapterSplitter.splitAtDetectedSubheadings(chapter: chapter, minimumPartCharacters: 300)
        XCTAssertEqual(bySub.count, 2)
        XCTAssertEqual(bySub[1].title, "1.2 Pathophysiologie")
    }

    func testSmartChapterSplitterEditorOperationsMergeMoveAndShiftBoundary() {
        let ch1 = SmartChapterSplitter.EditableChapter(title: "Eins", groupTitle: "G1", paragraphs: ["A1", "A2", "A3"], colorIndex: 0)
        let ch2 = SmartChapterSplitter.EditableChapter(title: "Zwei", groupTitle: "G1", paragraphs: ["B1", "B2"], colorIndex: 1)
        let ch3 = SmartChapterSplitter.EditableChapter(title: "Drei", groupTitle: "G2", paragraphs: ["C1"], colorIndex: 2)
        let list = [ch1, ch2, ch3]

        // Moving a boundary up shifts the last paragraph of the preceding chapter into the next.
        let shiftedUp = SmartChapterSplitter.shiftBoundary(list, boundaryIndex: 1, delta: -1)
        XCTAssertEqual(shiftedUp[0].paragraphs, ["A1", "A2"])
        XCTAssertEqual(shiftedUp[1].paragraphs, ["A3", "B1", "B2"])

        // Moving a boundary down shifts the first paragraph of the following chapter into the preceding one.
        let shiftedDown = SmartChapterSplitter.shiftBoundary(list, boundaryIndex: 1, delta: 1)
        XCTAssertEqual(shiftedDown[0].paragraphs, ["A1", "A2", "A3", "B1"])
        XCTAssertEqual(shiftedDown[1].paragraphs, ["B2"])

        // Multi-select merge combines selected chapters in order into the first.
        let (merged, mergedID) = SmartChapterSplitter.mergeEditable(list, ids: [ch1.id, ch2.id])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(mergedID, ch1.id)
        XCTAssertEqual(merged[0].paragraphs, ["A1", "A2", "A3", "B1", "B2"])

        // Drag-and-drop merge appends the dragged chapter's text into the drop target.
        let dragMerged = SmartChapterSplitter.mergeEditable(list, sourceID: ch3.id, into: ch1.id)
        XCTAssertEqual(dragMerged.count, 2)
        XCTAssertEqual(dragMerged[0].paragraphs, ["A1", "A2", "A3", "C1"])

        // Reordering moves the chapter to the requested target index.
        let moved = SmartChapterSplitter.moveEditable(list, sourceID: ch3.id, toIndex: 0)
        XCTAssertEqual(moved.map(\.title), ["Drei", "Eins", "Zwei"])

        // Numbered headings infer parent groups for multi-part sections.
        let flat = [
            Chapter(title: "1 Grundlagen", rawText: "x", cleanedText: "x", order: 0),
            Chapter(title: "1.1 Aufbau", rawText: "x", cleanedText: "x", order: 1),
            Chapter(title: "1.2 Funktion", rawText: "x", cleanedText: "x", order: 2),
            Chapter(title: "2 Klinik", rawText: "x", cleanedText: "x", order: 3),
            Chapter(title: "2.1 Diagnostik", rawText: "x", cleanedText: "x", order: 4),
        ]
        let grouped = SmartChapterSplitter.inferGroupsFromNumbering(chapters: flat)
        XCTAssertEqual(grouped[0].groupTitle, "1 Grundlagen")
        XCTAssertEqual(grouped[1].groupTitle, "1 Grundlagen")
        XCTAssertEqual(grouped[2].groupTitle, "1 Grundlagen")
        XCTAssertEqual(grouped[3].groupTitle, "2 Klinik")
        XCTAssertEqual(grouped[4].groupTitle, "2 Klinik")
    }

    func testChapterRebundlerPreservesGroupTitleAndDoesNotCrossGroupBoundary() {
        let a = Chapter(title: "Intro", groupTitle: "Teil 1", rawText: "aaa", cleanedText: "aaa", order: 0)
        let b = Chapter(title: "Details", groupTitle: "Teil 1", rawText: "bbb", cleanedText: "bbb", order: 1)
        let c = Chapter(title: "Start", groupTitle: "Teil 2", rawText: "ccc", cleanedText: "ccc", order: 2)
        let rebundled = ChapterRebundler.rebundle(chapters: [a, b, c], targetCharacters: 10_000)
        XCTAssertEqual(rebundled.count, 2)
        XCTAssertEqual(rebundled[0].groupTitle, "Teil 1")
        XCTAssertEqual(rebundled[1].groupTitle, "Teil 2")
    }

    // MARK: - M4B chapter-mark bundling & FFMETADATA

    func testChapterNamingBundlesMarksByOberkapitelWithExactTimestamps() {
        let chapters = [
            Chapter(title: "Anatomie", groupTitle: "1 Grundlagen", rawText: "", cleanedText: "", order: 0),
            Chapter(title: "Physiologie", groupTitle: "1 Grundlagen", rawText: "", cleanedText: "", order: 1),
            Chapter(title: "Hormone", groupTitle: "1 Grundlagen", rawText: "", cleanedText: "", order: 2),
            Chapter(title: "Schwangerschaft", groupTitle: "2 Geburtshilfe", rawText: "", cleanedText: "", order: 3),
            Chapter(title: "Geburt", groupTitle: "2 Geburtshilfe", rawText: "", cleanedText: "", order: 4),
        ]
        let durations = [10_000, 15_000, 20_000, 30_000, 25_000]

        let allMarks = ChapterNaming.marks(for: chapters, durationsMs: durations, bundleByGroup: false)
        XCTAssertEqual(allMarks.count, 5)
        XCTAssertEqual(allMarks.last?.endMs, 100_000)

        let bundled = ChapterNaming.marks(for: chapters, durationsMs: durations, bundleByGroup: true)
        XCTAssertEqual(bundled.count, 2)
        XCTAssertEqual(bundled[0].title, "1 Grundlagen")
        XCTAssertEqual(bundled[0].startMs, 0)
        XCTAssertEqual(bundled[0].endMs, 45_000)
        XCTAssertEqual(bundled[0].chapterCount, 3)
        XCTAssertEqual(bundled[1].title, "2 Geburtshilfe")
        XCTAssertEqual(bundled[1].startMs, 45_000)
        XCTAssertEqual(bundled[1].endMs, 100_000)
        XCTAssertEqual(bundled[1].chapterCount, 2)

        let ffmeta = ChapterNaming.ffmetadata(
            title: "Gynäkologie",
            author: "Dr. Test",
            narratorLabel: "Martin",
            sourceNote: "",
            marks: bundled
        )
        XCTAssertTrue(ffmeta.contains("START=0\nEND=45000\ntitle=1 Grundlagen"))
        XCTAssertTrue(ffmeta.contains("START=45000\nEND=100000\ntitle=2 Geburtshilfe"))
    }
}
