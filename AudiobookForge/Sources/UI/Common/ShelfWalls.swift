import Foundation
import SwiftUI

// MARK: - Walls (v5.1, phase 1 of the new library)

/// One wall of the library: a named set of compartments ("Fächer") shown
/// together, so a view never turns into one endless case. A compartment
/// belongs to at most one wall; "Alle" shows every compartment.
struct ShelfWall: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    /// Compartment ids as `ShelfArrangement` builds them ("folder.<uuid>",
    /// "topic.<id>", …), in the order they were added.
    var sectionIDs: [String] = []
    /// Rows added with "Regal erweitern" (room for objects).
    var extraRows: Int = 0
}

/// The library's walls, which one is shown, and the extra rows of the
/// "Alle" view. Persisted in UserDefaults (small, per user).
@MainActor @Observable
final class ShelfWallStore {
    static let shared = ShelfWallStore()

    static let maxExtraRows = 6

    private(set) var walls: [ShelfWall] = []
    /// nil = "Alle".
    private(set) var selectedWallID: UUID?
    private(set) var extraRowsAll = 0

    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "shelf.walls.v1"

    private struct Stored: Codable {
        var walls: [ShelfWall]
        var selected: UUID?
        var extraRowsAll: Int
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            walls = stored.walls
            selectedWallID = stored.walls.contains { $0.id == stored.selected } ? stored.selected : nil
            extraRowsAll = stored.extraRowsAll
        }
    }

    var selectedWall: ShelfWall? { walls.first { $0.id == selectedWallID } }

    func select(_ id: UUID?) {
        selectedWallID = walls.contains { $0.id == id } ? id : nil
        save()
    }

    @discardableResult
    func addWall(name: String, sections: [String] = []) -> ShelfWall {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for section in sections { detach(section) }
        let wall = ShelfWall(name: trimmed.isEmpty ? L("Neue Wand") : trimmed, sectionIDs: sections)
        walls.append(wall)
        save()
        return wall
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = walls.firstIndex(where: { $0.id == id }) else { return }
        walls[index].name = trimmed
        save()
    }

    /// The wall goes; its compartments stay in "Alle".
    func remove(_ id: UUID) {
        walls.removeAll { $0.id == id }
        if selectedWallID == id { selectedWallID = nil }
        save()
    }

    /// Puts a compartment on a wall (nil: on no wall, only in "Alle").
    func move(section: String, to wall: UUID?) {
        detach(section)
        if let wall, let index = walls.firstIndex(where: { $0.id == wall }) {
            walls[index].sectionIDs.append(section)
        }
        save()
    }

    func wallID(containing section: String) -> UUID? {
        walls.first { $0.sectionIDs.contains(section) }?.id
    }

    func extraRows(for wall: UUID?) -> Int {
        guard let wall else { return extraRowsAll }
        return walls.first { $0.id == wall }?.extraRows ?? 0
    }

    func changeExtraRows(by delta: Int, for wall: UUID?) {
        let clamp = { (value: Int) in min(Self.maxExtraRows, max(0, value)) }
        if let wall, let index = walls.firstIndex(where: { $0.id == wall }) {
            walls[index].extraRows = clamp(walls[index].extraRows + delta)
        } else if wall == nil {
            extraRowsAll = clamp(extraRowsAll + delta)
        }
        save()
    }

    /// The compartments a view shows, in library order.
    func sections(_ all: [ShelfCompartment], on wall: UUID?) -> [ShelfCompartment] {
        guard let wall, let members = walls.first(where: { $0.id == wall })?.sectionIDs else { return all }
        let set = Set(members)
        return all.filter { set.contains($0.id) }
    }

    private func detach(_ section: String) {
        for index in walls.indices { walls[index].sectionIDs.removeAll { $0 == section } }
    }

    private func save() {
        let stored = Stored(walls: walls, selected: selectedWallID, extraRowsAll: extraRowsAll)
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Self.key) }
    }
}

// MARK: - Layout (pure, testable)

/// Lays compartments out on a case of `columns` equal cells. A compartment
/// is one continuous board as wide as its books need (1…columns cells, no
/// uprights inside). One that doesn't fit the rest of a row starts the next
/// row — the cells it leaves are room for objects; one wider than a whole
/// row continues on the next row ("Fortsetzung"). Only the last row is
/// padded: no forced empty rows any more.
enum ShelfLayout {
    enum Kind: Equatable {
        case books(id: String, title: String, systemImage: String, books: [BookProject], count: Int, part: Int)
        case add
        case empty(Int)
    }

    struct Cell: Identifiable, Equatable {
        var kind: Kind
        var column: Int
        var span: Int

        var id: String {
            switch kind {
            case .books(let id, _, _, _, _, _): return id
            case .add: return "add"
            case .empty(let n): return "empty.\(n)"
            }
        }
    }

    struct Metrics {
        var columns: Int
        var cellWidth: CGFloat
        var upright: CGFloat
        /// Inner padding left + right of a compartment.
        var padding: CGFloat
        /// Room a bookend takes (short rows get one).
        var bookend: CGFloat

        func width(span: Int) -> CGFloat { CGFloat(span) * cellWidth + CGFloat(max(0, span - 1)) * upright }
        func capacity(span: Int) -> CGFloat { width(span: span) - padding }
    }

    static func rows(_ sections: [ShelfCompartment], metrics m: Metrics, bookWidth: (BookProject) -> CGFloat,
                     extraRows: Int = 0, minimumEmpty: Int = 0) -> [[Cell]] {
        let columns = max(1, m.columns)
        var rows: [[Cell]] = [[]]
        var used = 0
        var emptyCount = 0

        func place(_ kind: Kind, span: Int) {
            rows[rows.count - 1].append(Cell(kind: kind, column: used, span: span))
            used += span
        }
        func padRow() {
            while used < columns { place(.empty(emptyCount), span: 1); emptyCount += 1 }
        }
        func newRow() {
            padRow()
            rows.append([])
            used = 0
        }
        func needed(_ books: [BookProject]) -> CGFloat {
            books.reduce(0) { $0 + bookWidth($1) } + (books.count < 5 ? m.bookend : 0)
        }
        func span(for books: [BookProject]) -> Int? {
            let width = needed(books)
            return (1...columns).first { m.capacity(span: $0) >= width }
        }

        for section in sections {
            var remaining = section.books
            var part = 0
            while !remaining.isEmpty {
                if used >= columns { newRow() }
                let free = columns - used
                if let span = span(for: remaining) {
                    if span <= free {
                        place(.books(id: "\(section.id).\(part)", title: section.title, systemImage: section.systemImage,
                                     books: remaining, count: section.books.count, part: part), span: span)
                        remaining = []
                    } else {
                        // Fits a fresh row: start one, the cells left over
                        // stay free for objects.
                        newRow()
                        continue
                    }
                } else {
                    // Wider than a whole row: fill this row, continue below.
                    var taken: [BookProject] = []
                    for book in remaining {
                        if !taken.isEmpty, needed(taken + [book]) > m.capacity(span: free) { break }
                        taken.append(book)
                    }
                    place(.books(id: "\(section.id).\(part)", title: section.title, systemImage: section.systemImage,
                                 books: taken, count: section.books.count, part: part), span: free)
                    remaining.removeFirst(taken.count)
                }
                part += 1
            }
        }
        if used >= columns { newRow() }
        place(.add, span: 1)
        padRow()
        while emptyCount < minimumEmpty {
            rows.append([]); used = 0; padRow()
        }
        for _ in 0..<max(0, extraRows) {
            rows.append([]); used = 0; padRow()
        }
        return rows
    }
}

// MARK: - Wall bar (above the case)

/// "Alle" and the walls as pills, "+" for a new wall (or one per group),
/// right-click on a wall to rename or remove it.
struct ShelfWallBar: View {
    /// All compartments (for "one wall per group" and the empty-wall hint).
    let compartments: [ShelfCompartment]

    @Environment(\.flowAccent) private var accent
    @State private var naming: Naming?
    @State private var name = ""
    @State private var wallToRemove: ShelfWall?

    private enum Naming: Identifiable {
        case new
        case rename(UUID)
        var id: String {
            switch self {
            case .new: return "new"
            case .rename(let id): return id.uuidString
            }
        }
    }

    private var store: ShelfWallStore { ShelfWallStore.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    pill(title: L("Alle"), systemImage: "books.vertical", selected: store.selectedWallID == nil) {
                        store.select(nil)
                    }
                    ForEach(store.walls) { wall in
                        pill(title: wall.name, systemImage: "rectangle.split.3x1", selected: store.selectedWallID == wall.id,
                             count: wall.sectionIDs.count) {
                            store.select(wall.id)
                        }
                        .contextMenu {
                            Button("Umbenennen …", systemImage: "pencil") {
                                name = wall.name
                                naming = .rename(wall.id)
                            }
                            Button("Wand entfernen …", systemImage: "trash", role: .destructive) { wallToRemove = wall }
                        }
                    }
                    addMenu
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            if let wall = store.selectedWall, store.sections(compartments, on: wall.id).isEmpty {
                Label("Diese Wand ist noch leer: Rechtsklick auf das Schild eines Fachs → „Auf Wand“.", systemImage: "info.circle")
                    .flowFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .animation(Theme.Motion.flow, value: store.walls)
        .animation(Theme.Motion.flow, value: store.selectedWallID)
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name der Wand", text: $name)
            Button(namingIsNew ? "Anlegen" : "Umbenennen") {
                switch naming {
                case .new: store.select(store.addWall(name: name).id)
                case .rename(let id): store.rename(id, to: name)
                case nil: break
                }
                naming = nil
            }
            Button("Abbrechen", role: .cancel) { naming = nil }
        }
        .alert("Wand „\(wallToRemove?.name ?? "")“ entfernen?",
               isPresented: Binding(get: { wallToRemove != nil }, set: { if !$0 { wallToRemove = nil } }),
               presenting: wallToRemove) { wall in
            Button("Entfernen", role: .destructive) {
                withAnimation(Theme.Motion.flow) {
                    ShelfDecor.shared.moveAll(fromWall: wall.id, toWall: nil)
                    store.remove(wall.id)
                }
                wallToRemove = nil
            }
            Button("Abbrechen", role: .cancel) { wallToRemove = nil }
        } message: { _ in
            Text("Bücher und Fächer bleiben erhalten und stehen weiter unter „Alle“.")
        }
    }

    private var namingIsNew: Bool { if case .new = naming { return true } else { return false } }
    private var namingTitle: LocalizedStringKey { namingIsNew ? "Neue Wand" : "Wand umbenennen" }

    private var addMenu: some View {
        Menu {
            Button("Neue Wand …", systemImage: "plus") {
                name = ""
                naming = .new
            }
            Button("Eine Wand je Gruppe", systemImage: "square.split.2x2") {
                withAnimation(Theme.Motion.flow) {
                    for section in compartments where store.wallID(containing: section.id) == nil {
                        store.addWall(name: section.title, sections: [section.id])
                    }
                }
            }
            .disabled(compartments.allSatisfy { store.wallID(containing: $0.id) != nil })
        } label: {
            Image(systemName: "plus")
                .flowFont(.callout, weight: .semibold)
                .frame(width: 28, height: 26)
                .background(Capsule().fill(Color.primary.opacity(0.055)))
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Neue Wand anlegen")
    }

    private func pill(title: String, systemImage: String, selected: Bool, count: Int? = nil, action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(Theme.Motion.flow) { action() } }) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                Text(verbatim: title).lineLimit(1)
                if let count {
                    Text("\(count)").monospacedDigit().opacity(0.6)
                }
            }
            .flowFont(.callout, weight: selected ? .semibold : .regular)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .frame(maxWidth: 220)
            .foregroundStyle(selected ? AnyShapeStyle(accent.onAccent) : AnyShapeStyle(.primary))
            .background(Capsule().fill(selected ? AnyShapeStyle(accent.fill) : AnyShapeStyle(Color.primary.opacity(0.055))))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Decorate menu (v5.1)

/// The objects to put on the shown wall: suggestions that suit its
/// compartments first, then everything, and "on top of the case".
struct DecorMenuItems: View {
    /// Compartments on view (for the suggestions).
    let sectionIDs: [String]

    private var wall: UUID? { ShelfWallStore.shared.selectedWallID }

    var body: some View {
        let suggested = ShelfDecor.suggestions(forSections: sectionIDs)
        if !suggested.isEmpty {
            Section("Passt zu diesem Regal") {
                ForEach(suggested, id: \.self) { sprite in
                    Button(ShelfDecor.name(of: sprite)) { add(sprite) }
                }
            }
        }
        Section(suggested.isEmpty ? "" : L("Alle Gegenstände")) {
            ForEach(ShelfDecor.catalog, id: \.sprite) { entry in
                Button(L(entry.name)) { add(entry.sprite) }
            }
        }
        Menu {
            ForEach(ShelfDecor.catalog, id: \.sprite) { entry in
                Button(L(entry.name)) { add(entry.sprite, onTop: true) }
            }
        } label: {
            Label("Oben aufs Regal stellen", systemImage: "arrow.up.to.line")
        }
    }

    private func add(_ sprite: String, onTop: Bool = false) {
        withAnimation(Theme.Motion.flow) { ShelfDecor.shared.add(sprite, wall: wall, onTop: onTop) }
    }
}

// MARK: - Shelf menu (v5.1): one button for the case and its decoration

/// "Regal": a custom drop-down (popover) with the case settings and the
/// decoration as a grid of pixel previews — clicking one puts it on the
/// shown wall; the panel stays open for more.
struct ShelfMenuButton: View {
    /// Compartments on view (topic suggestions).
    let sectionIDs: [String]

    @State private var isPresented = false
    @State private var onTop = false
    @State private var lastAdded: String?
    @Environment(\.flowAccent) private var accent

    private var walls: ShelfWallStore { ShelfWallStore.shared }
    private var desk: ShelfDeskStore { ShelfDeskStore.shared }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.grid.3x2")
                Text("Regal").lineLimit(1)
                Image(systemName: "chevron.down")
                    .appFont(size: 9, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isPresented ? 180 : 0))
            }
            .flowFont(.callout, weight: .medium)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(Color.primary.opacity(0.065)))
            .overlay(Capsule().stroke(isPresented ? accent.color.opacity(0.45) : Color.primary.opacity(0.06), lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Regal einrichten und dekorieren")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) { panel }
    }

    private var panel: some View {
        let wall = walls.selectedWallID
        let rows = walls.extraRows(for: wall)
        let suggested = ShelfDecor.suggestions(forSections: sectionIDs)
        return VStack(alignment: .leading, spacing: 12) {
            heading("Regal")
            HStack {
                Label("Zusätzliche Reihen", systemImage: "square.split.1x2")
                    .flowFont(.callout)
                Spacer()
                stepButton("minus", disabled: rows == 0) { walls.changeExtraRows(by: -1, for: wall) }
                Text("\(rows)").monospacedDigit().flowFont(.callout, weight: .semibold).frame(minWidth: 18)
                stepButton("plus", disabled: rows >= ShelfWallStore.maxExtraRows) { walls.changeExtraRows(by: 1, for: wall) }
            }
            Toggle(isOn: Binding(get: { desk.autoSort }, set: { desk.autoSort = $0 })) {
                Label("Neue Bücher automatisch einsortieren", systemImage: "tray.and.arrow.down")
                    .flowFont(.callout)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider().padding(.vertical, 2)

            HStack {
                heading("Dekorieren")
                Spacer()
                SegmentedPills(selection: $onTop, options: [
                    PillOption(value: false, label: "Ins Regal"),
                    PillOption(value: true, label: "Oben aufs Regal"),
                ], size: .small)
            }
            if !suggested.isEmpty {
                Text("Passt zu diesem Regal").flowFont(.caption).foregroundStyle(.secondary)
                grid(suggested)
                Text("Alle Gegenstände").flowFont(.caption).foregroundStyle(.secondary)
            }
            grid(ShelfDecor.catalog.map(\.sprite))
        }
        .padding(14)
        .frame(width: 380)
    }

    private func heading(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .flowFont(.caption, weight: .semibold)
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .tracking(0.6)
    }

    private func stepButton(_ symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Theme.Motion.flow) { action() }
        } label: {
            Image(systemName: symbol)
                .appFont(size: 11, weight: .semibold)
                .frame(width: 24, height: 22)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    private func grid(_ sprites: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
            ForEach(sprites, id: \.self) { sprite in
                Button {
                    withAnimation(Theme.Motion.flow) {
                        ShelfDecor.shared.add(sprite, wall: walls.selectedWallID, onTop: onTop)
                        lastAdded = sprite
                    }
                } label: {
                    VStack(spacing: 4) {
                        DecorPreview(sprite: sprite)
                            .frame(height: 38)
                        Text(verbatim: ShelfDecor.name(of: sprite))
                            .appFont(size: 9.5, weight: .medium)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(lastAdded == sprite ? accent.color.opacity(0.16) : Color.primary.opacity(0.045))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(onTop ? "Oben aufs Regal stellen" : "Ins Regal stellen")
            }
        }
    }
}

/// A decor object's pixel art, scaled to fit, crisp.
struct DecorPreview: View {
    let sprite: String

    var body: some View {
        if let image = PixelSceneSupport.image(sprite) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 44, maxHeight: 38)
        }
    }
}
