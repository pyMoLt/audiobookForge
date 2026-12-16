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

/// The librarian's desk above the case, a picture banner (v5.1): the cat
/// sleeps while the desk is empty and keeps watch (blinking) while books
/// wait. Waiting books lie in piles to her left with a note naming the
/// suggested compartment. Drag a book onto a compartment, or right-click
/// it; drop one back onto the desk. Click the cat to pet her.
struct ShelfDeskView: View {
    let books: [BookProject]
    let targets: [ShelfTarget]
    var namespace: Namespace.ID
    var suggestion: (BookProject) -> ShelfTarget?
    var onOpen: (BookProject) -> Void

    @Environment(LibraryStore.self) private var libraryStore
    @Environment(FunCenter.self) private var fun
    @Environment(\.energyAnimates) private var energyAnimates
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Settings → Appearance → Pixel-Detail.
    @AppStorage(PixelDetail.key) private var pixelDetail: PixelDetail = .low
    @State private var dropTargeted = false
    @State private var pets = 0
    @State private var width: CGFloat = 800

    private var desk: ShelfDeskStore { ShelfDeskStore.shared }

    var body: some View {
        let layout = DeskBannerLayout(width: width)
        ZStack(alignment: .topLeading) {
            DeskBannerBackdrop(mood: books.isEmpty ? .sleeping : .watching,
                               cheer: desk.shelvedCount + pets,
                               animated: energyAnimates && !reduceMotion,
                               detail: pixelDetail)
            piles(layout)
            catSpot(layout)
            if !books.isEmpty {
                // Stays left of the cat's face.
                header.frame(maxWidth: max(220, layout.rect(DeskBannerArt.cat).minX), alignment: .leading)
            }
        }
        .frame(height: layout.height)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(dropTargeted ? Color.accentColor : Color.black.opacity(0.25), lineWidth: dropTargeted ? 3 : 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first, item.hasPrefix("abf-book:"),
                  let id = UUID(uuidString: String(item.dropFirst(9))) else { return false }
            withAnimation(Theme.Motion.flow) { desk.putBack(id) }
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    /// How many books wait, and taking every suggestion at once.
    private var header: some View {
        let count = Label {
            Text(books.count == 1 ? L("1 Buch wartet aufs Einsortieren") : String(format: L("%d Bücher warten aufs Einsortieren"), books.count))
        } icon: {
            Image(systemName: "tray.full")
        }
        .flowFont(.callout, weight: .semibold)
        .foregroundStyle(.white)
        .lineLimit(1)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                count
                acceptAll(compact: false)
            }
            HStack(spacing: 8) {
                count
                acceptAll(compact: true)
            }
            acceptAll(compact: false)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        // Opaque enough to read over the picture; no blur (energy).
        .background(Capsule().fill(Color.black.opacity(0.62)))
        .padding(10)
    }

    private func acceptAll(compact: Bool) -> some View {
        Button {
            withAnimation(Theme.Motion.flow) {
                for book in books { ShelfShelving.shelve(book, into: nil, library: libraryStore, fun: fun) }
            }
        } label: {
            if compact {
                Image(systemName: "checkmark.circle")
                    .accessibilityLabel(Text("Alle Vorschläge übernehmen"))
            } else {
                Label("Alle Vorschläge übernehmen", systemImage: "checkmark.circle")
                    .lineLimit(1)
            }
        }
        .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
        .environment(\.colorScheme, .dark)
        .help("Jedes Buch in das Fach stellen, das sein Zettel vorschlägt")
    }

    /// Waiting books in piles on the desk, bottoms on the desk surface.
    private func piles(_ layout: DeskBannerLayout) -> some View {
        let shown = Array(books.prefix(layout.visibleBooks(of: books.count)))
        let piles = stride(from: 0, to: shown.count, by: DeskBannerLayout.pileSize)
            .map { Array(shown[$0..<min($0 + DeskBannerLayout.pileSize, shown.count)]) }
        let hidden = books.count - shown.count
        return HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(piles.enumerated()), id: \.offset) { _, pile in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(pile.reversed()) { book in lyingBook(book, scale: layout.scale) }
                }
                .frame(width: layout.pileWidth, alignment: .leading)
            }
            if hidden > 0 {
                // the rest is counted on a slip, in pixel art like the notes
                pixelImage(PixelKit.slipImage(String(format: L("+%d weitere"), hidden)), scale: layout.scale)
                    .help("Mehr Bücher liegen bereit — „Alle Vorschläge übernehmen“ stellt sie ein")
                    .accessibilityLabel(String(format: L("+%d weitere"), hidden))
            }
        }
        .padding(.leading, 8 * layout.scale)
        .frame(width: max(layout.pileWidth + 8 * layout.scale, layout.deskWidth), height: layout.deskRestY, alignment: .bottomLeading)
    }

    /// A drawn image, its pixels shown `scale` points big, unsmoothed.
    private func pixelImage(_ art: PixelKit.Layer, scale: CGFloat) -> some View {
        Image(decorative: PixelKit.cgImage(art, scale: 1), scale: 1)
            .interpolation(.none)
            .resizable()
            .frame(width: CGFloat(art.w) * scale, height: CGFloat(art.h) * scale)
    }

    /// Hover help and petting on the cat.
    private func catSpot(_ layout: DeskBannerLayout) -> some View {
        let rect = layout.rect(DeskBannerArt.cat)
        return Color.clear
            .contentShape(Rectangle())
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .onTapGesture { pets += 1 }
            .help(books.isEmpty ? L("Die Bibliothekskatze schläft — alles ist einsortiert") : L("Die Bibliothekskatze passt auf, bis alles einsortiert ist"))
            .accessibilityHidden(true)
    }

    /// A pixel-art book lying on the desk, title along its spine and the
    /// suggestion note tucked into its end; drag it onto a compartment,
    /// right-click to shelve, click to open.
    private func lyingBook(_ book: BookProject, scale: CGFloat) -> some View {
        let hint = suggestion(book)
        let art = DeskBookArt.art(for: book, note: hint?.title)
        let shelving = SpineShelving(
            suggestion: hint, targets: targets,
            onShelve: { target in
                withAnimation(Theme.Motion.flow) {
                    ShelfShelving.shelve(book, into: target?.id, library: libraryStore, fun: fun)
                }
            })
        return Button { onOpen(book) } label: { pixelImage(art, scale: scale) }
            .buttonStyle(.plain)
            .draggable("abf-book:\(book.id.uuidString)") { pixelImage(art, scale: scale) }
            .contextMenu {
                Button("Öffnen", systemImage: "book") { onOpen(book) }
                ShelvingMenuItems(shelving: shelving)
            }
            .help(hint.map { "Vorschlag: \($0.title) — ziehen oder Rechtsklick zum Einsortieren" } ?? book.title)
            .accessibilityLabel(book.title)
            .accessibilityHint("Buch öffnen")
    }
}

/// The desk books' pixel art, drawn once per book and note.
@MainActor
enum DeskBookArt {
    private static var cache: [String: PixelKit.Layer] = [:]

    static func art(for book: BookProject, note: String?) -> PixelKit.Layer {
        let key = "\(book.id.uuidString)|\(note ?? "")|\(book.title)"
        if let cached = cache[key] { return cached }
        let ns = NSColor(CoverColorCache.color(for: book)).usingColorSpace(.sRGB) ?? .brown
        let bytes = book.id.uuid
        let length = 60 + Int(bytes.2) % 9                   // real books differ a little
        let hours = book.chapters.compactMap(\.audioDurationSeconds).reduce(0, +) / 3600
        let thickness = min(13, 10 + Int(hours / 4))         // long listens are thicker
        let art = PixelKit.deskBook(title: book.title, rgb: (Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent)),
                                    note: note, length: length, thickness: thickness)
        if cache.count > 200 { cache.removeAll() }
        cache[key] = art
        return art
    }
}
