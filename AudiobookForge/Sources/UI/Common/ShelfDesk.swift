import SwiftUI
import AppKit

// MARK: - The sorting desk (v5.1, phase 2 of the new library)

/// Books that arrived but aren't shelved yet. New imports wait on the
/// librarian's desk (unless "sort automatically" is on); the books already
/// in the library when this first runs count as shelved.
@MainActor @Observable
final class ShelfDeskStore {
    static let shared = ShelfDeskStore()

    /// Shelving this many books from the desk earns `.librarian`.
    static let librarianGoal = 10

    /// Waiting book ids, oldest first.
    private(set) var waiting: [UUID] = []
    /// Books shelved from the desk, ever.
    private(set) var shelvedCount = 0
    /// Per book: how often it was just shelved (drives its one-off hop).
    private(set) var hops: [UUID: Int] = [:]
    var autoSort = false { didSet { if autoSort != oldValue { save() } } }

    @ObservationIgnored private var known: Set<UUID> = []
    @ObservationIgnored private var initialized = false
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "shelf.desk.v1"

    private struct Stored: Codable {
        var waiting: [UUID]
        var known: [UUID]
        var shelvedCount: Int
        var autoSort: Bool
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            waiting = stored.waiting
            known = Set(stored.known)
            shelvedCount = stored.shelvedCount
            autoSort = stored.autoSort
            initialized = true
        }
    }

    func isWaiting(_ id: UUID) -> Bool { waiting.contains(id) }

    /// Follows the library: new books go to the desk, removed ones leave it.
    /// The first non-empty library counts as shelved (no flood on update).
    func sync(bookIDs: [UUID]) {
        guard initialized || !bookIDs.isEmpty else { return }
        let present = Set(bookIDs)
        var changed = false
        if !initialized {
            known = present
            initialized = true
            changed = true
        } else {
            let arrived = bookIDs.filter { !known.contains($0) }
            if !arrived.isEmpty {
                known.formUnion(arrived)
                if !autoSort { waiting.append(contentsOf: arrived.filter { !waiting.contains($0) }) }
                changed = true
            }
        }
        let before = waiting.count
        waiting.removeAll { !present.contains($0) }
        if waiting.count != before { changed = true }
        if changed { save() }
    }

    /// Off the desk onto the shelf. True if it was waiting.
    @discardableResult
    func shelve(_ id: UUID) -> Bool {
        hops[id, default: 0] += 1
        guard let index = waiting.firstIndex(of: id) else { return false }
        waiting.remove(at: index)
        shelvedCount += 1
        save()
        return true
    }

    /// Back onto the desk (from the shelf).
    func putBack(_ id: UUID) {
        guard !waiting.contains(id) else { return }
        waiting.append(id)
        save()
    }

    private func save() {
        let stored = Stored(waiting: waiting, known: Array(known), shelvedCount: shelvedCount, autoSort: autoSort)
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Self.key) }
    }
}

// MARK: - Shelving (shared by shelf and desk)

/// Where a book goes, as the shelf groups it right now.
struct ShelfTarget: Identifiable, Equatable {
    var id: String
    var title: String
    var systemImage: String
}

@MainActor
enum ShelfShelving {
    /// The compartment the current grouping puts `book` in.
    static func suggestion(for book: BookProject, grouping: SidebarGrouping, folders: [LibraryFolder]) -> ShelfTarget? {
        ShelfArrangement.compartments(for: [book], grouping: grouping, folders: folders).first
            .map { ShelfTarget(id: $0.id, title: $0.title, systemImage: $0.systemImage) }
    }

    /// The book with the change that files it under compartment `id`
    /// ("folder.<uuid>", "topic.<id>"; with a part suffix or without).
    static func assigning(_ book: BookProject, to id: String) -> BookProject {
        var updated = book
        let parts = id.split(separator: ".")
        if id.hasPrefix("folder."), parts.count >= 2, let folder = UUID(uuidString: String(parts[1])) {
            updated.folderID = folder
        } else if id.hasPrefix("topic."), parts.count >= 2 {
            updated.folderID = nil
            updated.topicOverride = String(parts[1])
        } else {
            updated.folderID = nil
        }
        return updated
    }

    /// Files the book (if the target changes anything), takes it off the
    /// desk, plays the little shelving moment.
    static func shelve(_ book: BookProject, into id: String?, library: LibraryStore, fun: FunCenter?) {
        if let id {
            let updated = assigning(book, to: id)
            if updated != book { library.upsert(updated) }
        }
        let desk = ShelfDeskStore.shared
        if desk.shelve(book.id) {
            SoundFX.shared.play(.retroDing)
            if desk.shelvedCount >= ShelfDeskStore.librarianGoal { fun?.unlock(.librarian) }
        }
    }
}

/// What a spine's context menu offers for shelving.
struct SpineShelving {
    /// The suggested compartment (desk books).
    var suggestion: ShelfTarget?
    /// Every compartment it can go to.
    var targets: [ShelfTarget]
    var onShelve: (ShelfTarget?) -> Void
    /// Shelf books: back onto the desk.
    var onBackToDesk: (() -> Void)?
    /// Shelf books: into a new folder.
    var onNewCompartment: (() -> Void)?
}

/// A one-off hop when a book lands on the shelf (no idle animation).
struct ShelfHop: ViewModifier {
    let trigger: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(0), trigger: trigger) { view, lift in
            view.offset(y: -lift)
        } keyframes: { _ in
            CubicKeyframe(PixelShelf.unit * 6, duration: 0.16)
            CubicKeyframe(0, duration: 0.18)
            CubicKeyframe(PixelShelf.unit * 2, duration: 0.1)
            CubicKeyframe(0, duration: 0.12)
        }
    }
}

// MARK: - Desk view

/// The librarian's desk above the case: waiting books lie in piles with a
/// note naming the suggested compartment; the cat keeps watch while there
/// is work. Drag a book onto a compartment, or right-click it.
struct ShelfDeskView: View {
    let books: [BookProject]
    let targets: [ShelfTarget]
    var namespace: Namespace.ID
    var suggestion: (BookProject) -> ShelfTarget?
    var onOpen: (BookProject) -> Void

    @Environment(LibraryStore.self) private var libraryStore
    @Environment(FunCenter.self) private var fun
    @Environment(\.colorScheme) private var colorScheme
    @State private var dropTargeted = false

    private static let pileSize = 4
    private var desk: ShelfDeskStore { ShelfDeskStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Label {
                    Text(books.count == 1 ? L("1 Buch wartet aufs Einsortieren") : String(format: L("%d Bücher warten aufs Einsortieren"), books.count))
                } icon: {
                    Image(systemName: "tray.full")
                }
                .flowFont(.callout, weight: .semibold)
                Spacer()
                Button {
                    withAnimation(Theme.Motion.flow) {
                        for book in books { ShelfShelving.shelve(book, into: nil, library: libraryStore, fun: fun) }
                    }
                } label: {
                    Label("Alle Vorschläge übernehmen", systemImage: "checkmark.circle")
                }
                .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                .help("Jedes Buch in das Fach stellen, das sein Zettel vorschlägt")
            }
            counter
        }
    }

    private var counter: some View {
        let u = PixelShelf.unit
        let piles = stride(from: 0, to: books.count, by: Self.pileSize).map { Array(books[$0..<min($0 + Self.pileSize, books.count)]) }
        return ZStack(alignment: .bottom) {
            // The desk: a top board on a panelled front.
            VStack(spacing: 0) {
                PixelWood(vertical: false, dark: colorScheme == .dark).frame(height: 4 * u)
                PixelPanel(dark: colorScheme == .dark).frame(height: 10 * u)
            }
            .overlay {
                if dropTargeted { Rectangle().strokeBorder(Color.accentColor, lineWidth: 2) }
            }
            HStack(alignment: .bottom, spacing: 6 * u) {
                ForEach(Array(piles.enumerated()), id: \.offset) { _, pile in
                    VStack(spacing: 1) {
                        ForEach(pile.reversed()) { book in lyingBook(book) }
                    }
                }
                Spacer(minLength: 0)
                DeskCat()
                    .padding(.trailing, 6 * u)
            }
            .padding(.horizontal, 6 * u)
            .padding(.bottom, 14 * u)
        }
        .background {
            Rectangle()
                .fill(Color.black.opacity(colorScheme == .dark ? 0.45 : 0.18))
                .frame(height: 14 * u)
                .offset(x: 2 * u, y: 2 * u)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first, item.hasPrefix("abf-book:"),
                  let id = UUID(uuidString: String(item.dropFirst(9))) else { return false }
            withAnimation(Theme.Motion.flow) { desk.putBack(id) }
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    /// A spine turned on its side, with the suggestion note.
    private func lyingBook(_ book: BookProject) -> some View {
        let u = PixelShelf.unit
        let width = (ShelfArrangement.spineWidth(for: book) / u).rounded() * u
        let height = (ShelfArrangement.spineHeight(for: book) / u).rounded() * u * 0.8
        let hint = suggestion(book)
        return HStack(spacing: 4) {
            BookSpine(book: book, isOpening: false, namespace: namespace, onOpen: { onOpen(book) },
                      shelving: SpineShelving(
                        suggestion: hint, targets: targets,
                        onShelve: { target in
                            withAnimation(Theme.Motion.flow) {
                                ShelfShelving.shelve(book, into: target?.id, library: libraryStore, fun: fun)
                            }
                        }))
                .frame(width: width, height: height / 0.8)
                .scaleEffect(0.8)
                // Turned clockwise: the spine title reads left to right.
                .rotationEffect(.degrees(90))
                .frame(width: height, height: width * 0.8)
            if let hint {
                Label(hint.title, systemImage: hint.systemImage)
                    .appFont(size: 9.5, weight: .semibold)
                    .lineLimit(1)
                    .foregroundStyle(Color.black.opacity(0.75))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Rectangle().fill(Color(red: 1, green: 0.93, blue: 0.55)))
                    .rotationEffect(.degrees(-3))
                    .help("Vorschlag: \(hint.title) — ziehen oder Rechtsklick zum Einsortieren")
            }
        }
    }
}

/// The cat on duty at the desk: one still frame of the shelf cat's sheet
/// (sitting), no animation — it only shows while books wait.
struct DeskCat: View {
    private static let frame: CGImage? = {
        guard let sheet = PixelSceneSupport.image("shelf_cat") else { return nil }
        let width = sheet.width / Int(PixelShelf.catFrames)
        return sheet.cropping(to: CGRect(x: 0, y: 0, width: width, height: sheet.height))
    }()

    var body: some View {
        if let image = Self.frame {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: CGFloat(image.width) * PixelShelf.unit * PixelShelf.catScale,
                       height: CGFloat(image.height) * PixelShelf.unit * PixelShelf.catScale)
                .scaleEffect(x: -1, y: 1)
                .help("Die Bibliothekskatze passt auf, bis alles einsortiert ist")
                .accessibilityHidden(true)
        }
    }
}
