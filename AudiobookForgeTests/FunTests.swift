import XCTest
@testable import AudiobookForge

/// Easter eggs: achievements, Konami code, the long dog, sprites,
/// sounds, quips, settings defaults.
final class FunTests: XCTestCase {
    private func book(
        title: String = "T",
        author: String = "",
        chapters: Int,
        seconds: Double = 60,
        language: String = "de",
        summaryLanguage: String? = nil,
        voice: String = "af_heart",
        engine: TTSEngineID = .kokoro,
        status: BookProjectStatus = .completed
    ) -> BookProject {
        var book = BookProject(
            title: title,
            author: author,
            sourceType: .pdf,
            sourceURL: URL(fileURLWithPath: "/"),
            chapters: [],
            outputFormat: .mp3Chapters,
            engineID: engine,
            voice: voice,
            speechSpeed: 1.0
        )
        book.chapters = (0..<chapters).map { index in
            var chapter = Chapter(title: "K\(index)", rawText: "", cleanedText: "", order: index)
            chapter.audioStatus = .ready
            chapter.audioDurationSeconds = seconds
            return chapter
        }
        book.languageOverride = language
        book.summaryLanguageCode = summaryLanguage
        if summaryLanguage != nil { book.mode = .summary }
        book.status = status
        return book
    }

    func testAchievementsForAFinishedBook() {
        let calendar = Calendar(identifier: .gregorian)
        let noon = calendar.date(from: DateComponents(year: 2026, month: 10, day: 26, hour: 12))!
        let night = calendar.date(from: DateComponents(year: 2026, month: 10, day: 26, hour: 2))!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 10, day: 26, hour: 6))!
        let christmas = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!

        // 1. Plain book (10 min = 600s -> NOT espresso)
        let plain = book(chapters: 10, seconds: 60)
        XCTAssertEqual(Achievement.earned(by: plain, completedBooks: [plain], at: noon, calendar: calendar), [.firstBook])

        // 2. Time-based achievements: nightOwl (00..04), earlyBird (05..07), festive (Dec 24..26)
        XCTAssertTrue(Achievement.earned(by: plain, completedBooks: [plain], at: night, calendar: calendar).contains(.nightOwl))
        XCTAssertFalse(Achievement.earned(by: plain, completedBooks: [plain], at: morning, calendar: calendar).contains(.nightOwl))
        XCTAssertTrue(Achievement.earned(by: plain, completedBooks: [plain], at: morning, calendar: calendar).contains(.earlyBird))
        XCTAssertFalse(Achievement.earned(by: plain, completedBooks: [plain], at: noon, calendar: calendar).contains(.earlyBird))
        XCTAssertTrue(Achievement.earned(by: plain, completedBooks: [plain], at: christmas, calendar: calendar).contains(.festive))

        // 3. Espresso (< 600s, ALL narrated chapters must have positive duration)
        let shortBook = book(chapters: 3, seconds: 120) // 360s
        XCTAssertTrue(Achievement.earned(by: shortBook, completedBooks: [shortBook], at: noon, calendar: calendar).contains(.espresso))

        var missingDurBook = book(chapters: 3, seconds: 120)
        missingDurBook.chapters[2].audioDurationSeconds = nil // incomplete durations -> must NOT falsely trigger espresso!
        XCTAssertFalse(Achievement.earned(by: missingDurBook, completedBooks: [missingDurBook], at: noon, calendar: calendar).contains(.espresso))

        // 4. Incomplete/zero-audio books must earn NOTHING
        let unfinished = book(chapters: 5, seconds: 60, status: .paused)
        XCTAssertTrue(Achievement.earned(by: unfinished, completedBooks: [unfinished], at: noon, calendar: calendar).isEmpty)
        let zeroAudio = book(chapters: 5, seconds: 0)
        XCTAssertTrue(Achievement.earned(by: zeroAudio, completedBooks: [zeroAudio], at: noon, calendar: calendar).isEmpty)

        // 5. answer42 & longNeck count ONLY narrated chapters (excluding skipped front/back matter)
        var answerWithSkipped = book(chapters: 45, seconds: 60)
        answerWithSkipped.chapters[0].includeInNarration = false
        answerWithSkipped.chapters[1].includeInNarration = false
        answerWithSkipped.chapters[2].includeInNarration = false
        XCTAssertTrue(Achievement.earned(by: answerWithSkipped, completedBooks: [answerWithSkipped], at: noon, calendar: calendar).contains(.answer42))

        var not42BecauseSkipped = book(chapters: 42, seconds: 60)
        not42BecauseSkipped.chapters[0].includeInNarration = false
        XCTAssertFalse(Achievement.earned(by: not42BecauseSkipped, completedBooks: [not42BecauseSkipped], at: noon, calendar: calendar).contains(.answer42))

        let long = book(chapters: 501, seconds: 150) // 501 * 150s > 20h
        let earnedLong = Achievement.earned(by: long, completedBooks: [long], at: noon, calendar: calendar)
        XCTAssertTrue(earnedLong.contains(.longNeck))
        XCTAssertTrue(earnedLong.contains(.marathon))

        // 6. Collection milestones: bookworm (5), shelfMetre (10), privateLibrary (25), hundredHours (>= 100h), choir (5 voices)
        let twentyFiveBooks: [BookProject] = (0..<25).map { idx in
            book(title: "Book \(idx)", author: "Author \(idx)", chapters: 10, seconds: 1500, voice: "v\(idx % 5)")
        } // 25 * 15000s = 375000s > 104h
        let earnedAllMilestones = Achievement.earned(by: twentyFiveBooks[0], completedBooks: twentyFiveBooks, at: noon, calendar: calendar)
        XCTAssertTrue(earnedAllMilestones.contains(.bookworm))
        XCTAssertTrue(earnedAllMilestones.contains(.shelfMetre))
        XCTAssertTrue(earnedAllMilestones.contains(.privateLibrary))
        XCTAssertTrue(earnedAllMilestones.contains(.hundredHours))
        XCTAssertTrue(earnedAllMilestones.contains(.choir))

        // 7. Polyglot uses outputLanguageCode (actual audiobook language)
        let deBook = book(title: "A", chapters: 1, language: "de")
        let enBook = book(title: "B", chapters: 1, language: "en")
        let frSummaryOfEn = book(title: "C", chapters: 1, language: "en", summaryLanguage: "fr")
        XCTAssertTrue(Achievement.earned(by: frSummaryOfEn, completedBooks: [deBook, enBook, frSummaryOfEn], at: noon, calendar: calendar).contains(.polyglot))

        // 8. Fanclub: 3 DISTINCT titles by same real author; generic "Unbekannt"/"Unknown" & duplicate titles must NOT trigger
        let dupSameTitle = [
            book(title: "Dune", author: "Frank Herbert", chapters: 1),
            book(title: "Dune", author: "Frank Herbert", chapters: 1),
            book(title: "Dune!", author: "Frank Herbert", chapters: 1),
        ]
        XCTAssertFalse(Achievement.earned(by: dupSameTitle[0], completedBooks: dupSameTitle, at: noon, calendar: calendar).contains(.fanClub))

        let unknownAuthorBooks = [
            book(title: "One", author: "Unbekannt", chapters: 1),
            book(title: "Two", author: "unbekannt", chapters: 1),
            book(title: "Three", author: "Unbekannt", chapters: 1),
        ]
        XCTAssertFalse(Achievement.earned(by: unknownAuthorBooks[0], completedBooks: unknownAuthorBooks, at: noon, calendar: calendar).contains(.fanClub))

        let realTrilogy = [
            book(title: "Dune", author: "Frank Herbert", chapters: 1),
            book(title: "Dune Messiah", author: "Frank Herbert", chapters: 1),
            book(title: "Children of Dune", author: "Frank Herbert", chapters: 1),
        ]
        XCTAssertTrue(Achievement.earned(by: realTrilogy[0], completedBooks: realTrilogy, at: noon, calendar: calendar).contains(.fanClub))
    }

    @MainActor
    func testInteractiveAchievementsDogLoverSecretAgentKonamiAndLibrarian() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("abf-fun-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = SettingsStore(fileURL: tmp)
        let fun = FunCenter()
        fun.attach(store)

        // dogLover unlocks strictly on 10th pet
        for _ in 0..<9 { fun.petDog() }
        XCTAssertNil(store.settings.unlockedAchievements[Achievement.dogLover.rawValue])
        fun.petDog()
        XCTAssertNotNil(store.settings.unlockedAchievements[Achievement.dogLover.rawValue])

        // konami + secretAgent via cascade
        fun.konamiEntered()
        XCTAssertNotNil(store.settings.unlockedAchievements[Achievement.konami.rawValue])
        XCTAssertEqual(fun.cascadeStep, 1)
        for _ in 0..<FunCenter.cascadeMessages.count { fun.confirmCascadeStep() }
        XCTAssertTrue(store.settings.pixelMode)
        XCTAssertNotNil(store.settings.unlockedAchievements[Achievement.secretAgent.rawValue])

        // librarian counts unique shelved book IDs (not repeated putBack + shelve of the same book)
        let deskSuite = "abf.desk.test.\(UUID().uuidString)"
        let deskDefaults = UserDefaults(suiteName: deskSuite)!
        defer { deskDefaults.removePersistentDomain(forName: deskSuite) }
        let desk = ShelfDeskStore(defaults: deskDefaults)
        let sameID = UUID()
        for _ in 0..<12 {
            desk.putBack(sameID)
            desk.shelve(sameID)
        }
        XCTAssertEqual(desk.shelvedCount, 1, "Re-shelving the same book must only count once")
        for _ in 0..<9 {
            let nextID = UUID()
            desk.putBack(nextID)
            desk.shelve(nextID)
        }
        XCTAssertEqual(desk.shelvedCount, 10)
    }

    @MainActor
    func testKonamiCode() {
        let code = KonamiCodeMonitor.sequence
        XCTAssertTrue(KonamiCodeMonitor.matches(code))
        XCTAssertTrue(KonamiCodeMonitor.matches([126] + code), "an extra ↑ at the start still counts")
        XCTAssertTrue(KonamiCodeMonitor.matches([0, 11] + code))
        XCTAssertFalse(KonamiCodeMonitor.matches(Array(code.dropLast())))
        XCTAssertFalse(KonamiCodeMonitor.matches([126, 125, 126, 125, 123, 124, 123, 124, 11, 0]))
    }

    func testTheDogAppearsOnlyWhenTheBarOverflows() {
        XCTAssertEqual(ChapterTimelineView.naturalWidth(count: 1), 3)
        XCTAssertEqual(ChapterTimelineView.naturalWidth(count: 118), 118 * 3 + 117 * 2)
        XCTAssertGreaterThan(ChapterTimelineView.naturalWidth(count: 300), 900, "300 chapters overflow a normal window")
        XCTAssertLessThan(ChapterTimelineView.naturalWidth(count: 33), 900)
    }

    func testSpritesMirrorAndHaveAKnownPalette() {
        XCTAssertEqual(Sprites.mirrored(["ab.", "c"]), [".ba", "..c"])
        for sprite in [Sprites.dogHead, Sprites.dogBody, Sprites.owlWingsUp, Sprites.owlWingsDown, Sprites.heart, Sprites.letter] {
            for character in sprite.joined() where character != "." {
                XCTAssertNotNil(FunSprite.color(character, dark: false), "unknown pixel \(character)")
            }
        }
    }

    @MainActor
    func testEverySoundIsShortAndAudible() {
        for effect in SoundFX.Effect.allCases {
            let samples = SoundFX.samples(for: effect)
            XCTAssertGreaterThan(samples.count, 2000, "\(effect)")
            XCTAssertLessThan(Double(samples.count) / 44_100, 1.0, "\(effect) stays under a second")
            XCTAssertLessThanOrEqual(samples.map(abs).max() ?? 0, 1)
        }
    }

    func testPlentyOfQuipsInBothLanguages() {
        XCTAssertGreaterThanOrEqual(LoadingQuips.german.count, 40)
        XCTAssertGreaterThanOrEqual(LoadingQuips.english.count, 40)
        XCTAssertEqual(Set(LoadingQuips.german).count, LoadingQuips.german.count)
    }

    @MainActor
    func testFunDefaultsForOldSettings() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(settings.soundEffectsEnabled)
        XCTAssertTrue(settings.owlPostEnabled)
        XCTAssertTrue(settings.loadingQuipsEnabled)
        XCTAssertTrue(settings.lesserDogEnabled)
        XCTAssertFalse(settings.pixelMode, "pixel mode is opt-in")
        XCTAssertTrue(settings.unlockedAchievements.isEmpty)
        XCTAssertEqual(FunCenter.cascadeMessages.count, 4, "four ever more insistent questions")
    }
}
