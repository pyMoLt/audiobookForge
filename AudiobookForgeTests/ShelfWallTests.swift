import XCTest
@testable import AudiobookForge

/// v5.1 library, phase 1: walls and compartments as wide as their books.
@MainActor
final class ShelfWallTests: XCTestCase {
    private func books(_ count: Int) -> [BookProject] {
        (0..<count).map { index in
            BookProject(title: "B\(index)", author: "", sourceType: .pdf, sourceURL: URL(fileURLWithPath: "/"), chapters: [],
                        outputFormat: .mp3Chapters, voice: "af_heart", speechSpeed: 1.0)
        }
    }

    private func section(_ id: String, _ count: Int) -> ShelfCompartment {
        ShelfCompartment(id: id, title: id, systemImage: "book", books: books(count))
    }

    /// Cells 100 wide, uprights 10, 10 padding, no bookend; every book 20:
    /// a cell holds 4 books, two cells 10, three cells 15.
    private let metrics = ShelfLayout.Metrics(columns: 3, cellWidth: 100, upright: 10, padding: 10, bookend: 0)
    private func layout(_ sections: [ShelfCompartment], extraRows: Int = 0, minimumEmpty: Int = 0) -> [[ShelfLayout.Cell]] {
        ShelfLayout.rows(sections, metrics: metrics, bookWidth: { _ in 20 }, extraRows: extraRows, minimumEmpty: minimumEmpty)
    }

    private func spans(_ rows: [[ShelfLayout.Cell]]) -> [[String]] {
        rows.map { row in
            row.map { cell in
                switch cell.kind {
                case .books(let id, _, _, let books, _, _): return "\(id):\(cell.span)x\(books.count)"
                case .add: return "add"
                case .empty: return "empty"
                }
            }
        }
    }

    func testCompartmentGrowsInsteadOfSplittingIntoSeparateCubbies() {
        let rows = layout([section("topic.medicine", 7), section("topic.history", 2)])
        XCTAssertEqual(spans(rows), [["topic.medicine.0:2x7", "topic.history.0:1x2"], ["add", "empty", "empty"]])
    }

    func testNoForcedEmptyRows() {
        // Before: at least two full rows; now only the last row is padded.
        let rows = layout([section("topic.a", 2)])
        XCTAssertEqual(spans(rows), [["topic.a.0:1x2", "add", "empty"]])
    }

    func testCompartmentThatDoesNotFitTheRowStartsTheNextOne() {
        let rows = layout([section("topic.a", 4), section("topic.b", 4), section("topic.c", 8)])
        // c needs two cells, one is left: it starts a new row, the free cell
        // stays room for objects.
        XCTAssertEqual(spans(rows), [["topic.a.0:1x4", "topic.b.0:1x4", "empty"], ["topic.c.0:2x8", "add"]])
    }

    func testCompartmentWiderThanARowContinues() {
        let rows = layout([section("topic.big", 20)])
        XCTAssertEqual(spans(rows), [["topic.big.0:3x15"], ["topic.big.1:2x5", "add"]])
        guard case .books(_, _, _, _, let count, let part) = rows[1][0].kind else { return XCTFail() }
        XCTAssertEqual(count, 20, "the name plate counts the whole compartment")
        XCTAssertEqual(part, 1)
        XCTAssertEqual(rows[1][1].column, 2)
    }

    func testExtraRowsAndRoomForObjects() {
        XCTAssertEqual(layout([section("topic.a", 2)], extraRows: 2).count, 3)
        let rows = layout([section("topic.a", 2)], minimumEmpty: 4)
        let empties = rows.joined().filter { if case .empty = $0.kind { return true } else { return false } }
        XCTAssertGreaterThanOrEqual(empties.count, 4)
        XCTAssertEqual(rows.count, 2)
    }

    func testWallsPersistAndFilterCompartments() throws {
        let suite = "ShelfWallTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ShelfWallStore(defaults: defaults)
        let study = store.addWall(name: "Studium", sections: ["topic.medicine"])
        store.addWall(name: "  ", sections: [])
        store.move(section: "topic.history", to: study.id)
        store.select(study.id)
        store.changeExtraRows(by: 9, for: study.id)

        let all = [section("topic.medicine", 1), section("topic.history", 1), section("topic.art", 1)]
        XCTAssertEqual(store.sections(all, on: study.id).map(\.id), ["topic.medicine", "topic.history"])
        XCTAssertEqual(store.sections(all, on: nil).count, 3, "„Alle“ shows everything")
        XCTAssertEqual(store.extraRows(for: study.id), ShelfWallStore.maxExtraRows)

        // A compartment lives on one wall only.
        let second = try XCTUnwrap(store.walls.last)
        XCTAssertEqual(second.name, L("Neue Wand"))
        store.move(section: "topic.medicine", to: second.id)
        XCTAssertEqual(store.wallID(containing: "topic.medicine"), second.id)

        let reloaded = ShelfWallStore(defaults: defaults)
        XCTAssertEqual(reloaded.walls, store.walls)
        XCTAssertEqual(reloaded.selectedWallID, study.id)

        reloaded.remove(study.id)
        XCTAssertNil(reloaded.selectedWallID, "back to „Alle“")
        XCTAssertNil(reloaded.wallID(containing: "topic.history"))
    }

    // MARK: Phase 2: the sorting desk

    private func deskStore() throws -> (ShelfDeskStore, UserDefaults, String) {
        let suite = "ShelfDeskTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (ShelfDeskStore(defaults: defaults), defaults, suite)
    }

    func testExistingLibraryIsShelvedNewBooksWaitOnTheDesk() throws {
        let (desk, defaults, suite) = try deskStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = books(3).map(\.id)

        desk.sync(bookIDs: [])
        desk.sync(bookIDs: old)
        XCTAssertTrue(desk.waiting.isEmpty, "the library present at the first sync counts as shelved")

        let new = UUID()
        desk.sync(bookIDs: old + [new])
        XCTAssertEqual(desk.waiting, [new])

        // Persisted; a removed book leaves the desk.
        let reloaded = ShelfDeskStore(defaults: defaults)
        XCTAssertEqual(reloaded.waiting, [new])
        reloaded.sync(bookIDs: old)
        XCTAssertTrue(reloaded.waiting.isEmpty)
    }

    func testAutoSortSkipsTheDeskAndShelvingCounts() throws {
        let (desk, defaults, suite) = try deskStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = UUID()
        desk.sync(bookIDs: [old])

        desk.autoSort = true
        let quiet = UUID()
        desk.sync(bookIDs: [old, quiet])
        XCTAssertTrue(desk.waiting.isEmpty)

        desk.autoSort = false
        let a = UUID(), b = UUID()
        desk.sync(bookIDs: [old, quiet, a, b])
        XCTAssertEqual(desk.waiting, [a, b])
        XCTAssertTrue(desk.shelve(a))
        XCTAssertFalse(desk.shelve(a), "already shelved")
        XCTAssertEqual(desk.shelvedCount, 1)
        XCTAssertEqual(desk.hops[a], 2, "every landing hops")

        desk.putBack(old)
        XCTAssertEqual(desk.waiting, [b, old])
    }

    func testShelvingFilesTheBookUnderTheTarget() {
        let book = books(1)[0]
        let folder = UUID()
        XCTAssertEqual(ShelfShelving.assigning(book, to: "folder.\(folder).2").folderID, folder)
        let topic = ShelfShelving.assigning(book, to: "topic.medicine")
        XCTAssertNil(topic.folderID)
        XCTAssertEqual(topic.topicOverride, "medicine")
        var inFolder = book
        inFolder.folderID = folder
        XCTAssertNil(ShelfShelving.assigning(inFolder, to: "author.Kafka.0").folderID)
    }

    // MARK: Phase 3: decor pack, free placement

    func testEveryCatalogObjectHasItsPixelArt() {
        XCTAssertGreaterThanOrEqual(ShelfDecor.catalog.count, 20)
        for entry in ShelfDecor.catalog {
            XCTAssertNotNil(PixelSceneSupport.image(entry.sprite), entry.sprite)
        }
        for sprite in ShelfDecor.hanging { XCTAssertTrue(ShelfDecor.catalog.contains { $0.sprite == sprite }) }
    }

    func testFreePositionsStayInsideTheCompartment() {
        func item(_ x: Double?) -> ShelfDecor.Item { ShelfDecor.Item(id: UUID().uuidString, sprite: "shelf_globe", slot: 0, x: x) }
        // Where it was dropped (centre), clamped at both uprights.
        XCTAssertEqual(ShelfDecor.positions([item(0.5)], widths: [20], in: 200), [90])
        XCTAssertEqual(ShelfDecor.positions([item(0.0)], widths: [20], in: 200), [0])
        XCTAssertEqual(ShelfDecor.positions([item(1.0)], widths: [20], in: 200), [180])
        // Not placed yet: spread evenly.
        XCTAssertEqual(ShelfDecor.positions([item(nil), item(nil)], widths: [20, 20], in: 300), [90, 190])
    }

    func testSuggestionsSuitTheTopicsOnView() {
        let medicine = ShelfDecor.suggestions(forSections: ["topic.medicine", "folder.\(UUID())"])
        XCTAssertEqual(medicine, ["shelf_microscope", "shelf_stethoscope", "shelf_skull"])
        let mixed = ShelfDecor.suggestions(forSections: ["topic.medicine", "topic.science"])
        XCTAssertEqual(mixed.filter { $0 == "shelf_microscope" }.count, 1, "no duplicates")
        XCTAssertTrue(ShelfDecor.suggestions(forSections: ["author.Kafka"]).isEmpty)
    }

    func testCatSheetAndItsLivelierDay() throws {
        let sheet = try XCTUnwrap(PixelSceneSupport.image("shelf_cat"))
        XCTAssertEqual(Double(sheet.width) / 20, PixelShelf.catFrames, "20 px per frame")
        let routine = ShelfCatRoutine(home: CGPoint(x: 100, y: 0), targets: [.init(id: "x", stand: CGPoint(x: 300, y: 0))],
                                      nap: CGPoint(x: 200, y: 240), uprights: [0, 400], cycle: 0)
        let acts = Set(routine.steps.map(\.act))
        for act in [ShelfCatRoutine.Act.groom, .stretch, .yawn, .sleep, .climb, .paw] {
            XCTAssertTrue(acts.contains(act), "\(act)")
        }
        let odd = ShelfCatRoutine(home: .zero, targets: [], nap: nil, uprights: [0], cycle: 1)
        XCTAssertEqual(odd.steps.dropFirst().first?.act, .stretch, "rounds alternate grooming and stretching")
    }

    /// Desk banner: art pixels shown 1.5 or 2 pt big (crisp), the cat
    /// (right side) stays in view, wide windows get extra bookcases on the
    /// left, and the desk holds whole piles only.
    func testDeskBannerLayout() {
        let fitting = DeskBannerLayout(width: 640)
        XCTAssertEqual(fitting.scale, 2)
        XCTAssertEqual(fitting.height, DeskBannerArt.size.height * 2)
        XCTAssertEqual(fitting.artX, 0, accuracy: 0.01, "art fits exactly")

        let wide = DeskBannerLayout(width: 1400)
        XCTAssertEqual(wide.scale, 2)
        XCTAssertGreaterThan(wide.artX, 0, "room on the left for repeated bookcases")
        XCTAssertGreaterThan(wide.pilesFit, fitting.pilesFit)

        let narrow = DeskBannerLayout(width: 400)
        XCTAssertEqual(narrow.scale, 1.5)
        XCTAssertLessThan(narrow.artX, 0, "the left of the art is cut off")
        let cat = narrow.rect(DeskBannerArt.cat)
        XCTAssertGreaterThanOrEqual(cat.minX, 0, "the cat stays in view")
        XCTAssertLessThanOrEqual(cat.maxX, 400.5)
        XCTAssertEqual(narrow.pilesFit, 1, "at least one pile")

        XCTAssertEqual(fitting.visibleBooks(of: 3), 3)
        XCTAssertEqual(fitting.visibleBooks(of: 100), fitting.pilesFit * DeskBannerLayout.pileSize)
    }

    /// The banner is drawn from code: the room band, the bookcase tile and
    /// every pose of the cat.
    func testDeskBannerArtIsDrawn() throws {
        let room = try XCTUnwrap(DeskBannerArt.roomImage)
        XCTAssertEqual(CGSize(width: room.width, height: room.height), DeskBannerArt.size)
        XCTAssertEqual(DeskBannerArt.tileImage?.width, Int(DeskBannerArt.tileWidth))
        for pose in DeskCatPoses.Pose.allCases {
            let image = try XCTUnwrap(DeskCatPoses.images[pose], "\(pose)")
            XCTAssertEqual(CGSize(width: image.width, height: image.height), DeskBannerArt.cat.size)
        }
        XCTAssertNotEqual(DeskCatPoses.images[.open]?.dataProvider?.data as Data?, DeskCatPoses.images[.closed]?.dataProvider?.data as Data?,
                          "closed eyes look different")
        // high detail: twice the pixels for the same frames
        let fine = try XCTUnwrap(DeskBannerArt.roomImage(for: .high))
        XCTAssertEqual(CGSize(width: fine.width, height: fine.height), CGSize(width: DeskBannerArt.size.width * 2, height: DeskBannerArt.size.height * 2))
        XCTAssertEqual(DeskBannerArt.tileImage(for: .high)?.width, Int(DeskBannerArt.tileWidth) * 2)
        for pose in DeskCatPoses.Pose.allCases {
            let image = try XCTUnwrap(DeskCatPoses.images(for: .high)[pose], "\(pose)")
            XCTAssertEqual(CGSize(width: image.width, height: image.height), CGSize(width: DeskBannerArt.cat.width * 2, height: DeskBannerArt.cat.height * 2))
        }
        let sheet = try XCTUnwrap(ShelfCatView.sheet(.low)), detailed = try XCTUnwrap(ShelfCatView.sheet(.high))
        XCTAssertEqual(detailed.width, sheet.width * 2, "the shelf cat's sheet keeps its frames")
        XCTAssertEqual(detailed.height, sheet.height * 2)
        XCTAssertLessThanOrEqual(DeskBannerArt.cat.maxX, DeskBannerArt.size.width)
        XCTAssertLessThanOrEqual(DeskBannerArt.cat.maxY, DeskBannerArt.size.height)
    }
}
