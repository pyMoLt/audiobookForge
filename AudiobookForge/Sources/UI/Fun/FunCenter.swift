import SwiftUI

/// Small rewards for using the app, shown as a retro toast.
enum Achievement: String, CaseIterable, Identifiable, Sendable {
    case firstBook, bookworm, marathon, nightOwl, polyglot, answer42, longNeck, dogLover, secretAgent, konami, librarian
    case shelfMetre, privateLibrary, hundredHours, espresso, choir, fanClub, earlyBird, festive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .firstBook: return L("Erstes Hörbuch")
        case .bookworm: return L("Bücherwurm")
        case .marathon: return L("Marathon")
        case .nightOwl: return L("Nachteule")
        case .polyglot: return L("Polyglott")
        case .answer42: return L("Die Antwort")
        case .longNeck: return L("Sehr langer Hals")
        case .dogLover: return L("Bester Junge")
        case .secretAgent: return L("Zeitreise nach 1998")
        case .konami: return L("↑↑↓↓←→←→BA")
        case .librarian: return L("Bibliothekskatze")
        case .shelfMetre: return L("Regalmeter")
        case .privateLibrary: return L("Privatbibliothek")
        case .hundredHours: return L("Hundert Stunden")
        case .espresso: return L("Espresso")
        case .choir: return L("Stimmenvielfalt")
        case .fanClub: return L("Fanclub")
        case .earlyBird: return L("Früher Vogel")
        case .festive: return L("Frohes Fest")
        }
    }

    var detail: String {
        switch self {
        case .firstBook: return L("Dein erstes Hörbuch ist fertig.")
        case .bookworm: return L("Fünf Hörbücher fertiggestellt.")
        case .marathon: return L("Ein Hörbuch mit mehr als 20 Stunden.")
        case .nightOwl: return L("Nach Mitternacht fertig geworden. Schlaf ist überbewertet.")
        case .polyglot: return L("Hörbücher in drei Sprachen.")
        case .answer42: return L("Ein Buch mit genau 42 Kapiteln. Keine Panik.")
        case .longNeck: return L("Ein Buch mit über 500 Kapiteln — der Hund hat es gemerkt.")
        case .dogLover: return L("Den Hund zehnmal gestreichelt.")
        case .secretAgent: return L("Den Pixel-Modus eingeschaltet. Trotz aller Warnungen.")
        case .konami: return L("Den Code eingegeben. Du weißt Bescheid.")
        case .librarian: return L("Zehn Bücher vom Tresen einsortiert. Die Katze ist zufrieden.")
        case .shelfMetre: return L("Zehn Hörbücher fertiggestellt.")
        case .privateLibrary: return L("25 Hörbücher fertig. Es fehlt nur der Ohrensessel.")
        case .hundredHours: return L("Zusammen 100 Stunden Hörbuch. Gute Ohren!")
        case .espresso: return L("Ein Hörbuch unter zehn Minuten. Kurz und stark.")
        case .choir: return L("Hörbücher mit fünf verschiedenen Stimmen.")
        case .fanClub: return L("Drei Hörbücher aus derselben Feder.")
        case .earlyBird: return L("Zwischen 5 und 8 Uhr morgens fertig geworden.")
        case .festive: return L("An den Weihnachtstagen fertig geworden.")
        }
    }

    var systemImage: String {
        switch self {
        case .firstBook: return "book.closed.fill"
        case .bookworm: return "books.vertical.fill"
        case .marathon: return "figure.run"
        case .nightOwl: return "moon.stars.fill"
        case .polyglot: return "globe"
        case .answer42: return "sparkles"
        case .longNeck: return "ruler"
        case .dogLover: return "pawprint.fill"
        case .secretAgent: return "square.grid.3x3.fill"
        case .konami: return "gamecontroller.fill"
        case .librarian: return "tray.and.arrow.down.fill"
        case .shelfMetre: return "square.stack.3d.up.fill"
        case .privateLibrary: return "building.columns.fill"
        case .hundredHours: return "hourglass"
        case .espresso: return "cup.and.saucer.fill"
        case .choir: return "person.wave.2.fill"
        case .fanClub: return "heart.fill"
        case .earlyBird: return "sunrise.fill"
        case .festive: return "gift.fill"
        }
    }

    /// Which achievements a finished book earns (pure, testable).
    static func earned(by book: BookProject, completedBooks: [BookProject], at date: Date, calendar: Calendar = .current) -> Set<Achievement> {
        // Only genuinely completed books with actual narrated audio earn achievements,
        // preventing unfinished or zero-duration entries from triggering milestones.
        guard book.status == .completed else { return [] }

        func narratedChapters(of candidate: BookProject) -> [Chapter] {
            candidate.chapters.filter {
                $0.includeInNarration != false && ($0.audioStatus == .ready || ($0.audioDurationSeconds ?? 0) > 0)
            }
        }
        func duration(of candidate: BookProject) -> Double {
            narratedChapters(of: candidate).compactMap(\.audioDurationSeconds).filter { $0 > 0 }.reduce(0, +)
        }

        let narrated = narratedChapters(of: book)
        let seconds = duration(of: book)
        guard !narrated.isEmpty, seconds > 0 else { return [] }

        // Only completed books count toward collection milestones.
        let validCompleted = completedBooks.filter { $0.status == .completed }

        var result: Set<Achievement> = [.firstBook]
        if validCompleted.count >= 5 { result.insert(.bookworm) }
        if validCompleted.count >= 10 { result.insert(.shelfMetre) }
        if validCompleted.count >= 25 { result.insert(.privateLibrary) }

        if seconds >= 20 * 3600 { result.insert(.marathon) }
        // Espresso (< 10 min): only when EVERY narrated chapter has a known positive duration,
        // so missing/partial durations never falsely trigger it.
        if narrated.allSatisfy({ ($0.audioDurationSeconds ?? 0) > 0 }), seconds > 0, seconds < 600 {
            result.insert(.espresso)
        }
        if validCompleted.map(duration(of:)).reduce(0, +) >= 100 * 3600 { result.insert(.hundredHours) }

        let hour = calendar.component(.hour, from: date)
        if hour < 5 { result.insert(.nightOwl) }
        if (5..<8).contains(hour) { result.insert(.earlyBird) }
        if calendar.component(.month, from: date) == 12, (24...26).contains(calendar.component(.day, from: date)) {
            result.insert(.festive)
        }

        if Set(validCompleted.map { "\($0.engineID.rawValue)/\($0.voice)" }).count >= 5 { result.insert(.choir) }

        // Fanclub: 3 distinct titles by the same non-generic author.
        let genericAuthors: Set<String> = ["", "unbekannt", "unknown", "unbenannt", "anonymous", "anonym", "n/a", "-"]
        func normalizedAuthor(_ candidate: BookProject) -> String {
            candidate.author.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let author = normalizedAuthor(book)
        if !genericAuthors.contains(author) {
            let distinctTitlesByAuthor = Set(
                validCompleted
                    .filter { normalizedAuthor($0) == author }
                    .map { DuplicateImportDetector.normalize($0.title) }
                    .filter { !$0.isEmpty }
            )
            if distinctTitlesByAuthor.count >= 3 { result.insert(.fanClub) }
        }

        // Polyglot: 3 distinct audiobook output languages (not source document languages).
        if Set(validCompleted.map { String($0.outputLanguageCode.prefix(2)).lowercased() }).count >= 3 {
            result.insert(.polyglot)
        }

        // Chapter count achievements count only actually narrated chapters.
        if narrated.count == 42 { result.insert(.answer42) }
        if narrated.count > 500 { result.insert(.longNeck) }
        return result
    }
}

/// Coordinates the easter eggs: achievement toasts, owl post, the
/// pixel-mode confirmation cascade. One instance, owned by the app window.
@MainActor
@Observable
final class FunCenter {
    struct OwlDelivery: Identifiable, Equatable {
        let id = UUID()
        let bookID: UUID
        let title: String
    }

    var toast: Achievement?
    var owlPost: OwlDelivery?
    /// Steps of the "are you sure?" cascade currently open (0 = none).
    var cascadeStep = 0

    @ObservationIgnored private var settingsStore: SettingsStore?
    @ObservationIgnored private var toastQueue: [Achievement] = []

    func attach(_ store: SettingsStore) { settingsStore = store }

    func unlock(_ achievement: Achievement) {
        guard let store = settingsStore, store.settings.unlockedAchievements[achievement.rawValue] == nil else { return }
        store.settings.unlockedAchievements[achievement.rawValue] = Date()
        toastQueue.append(achievement)
        showNextToast()
    }

    private func showNextToast() {
        guard toast == nil, !toastQueue.isEmpty else { return }
        let next = toastQueue.removeFirst()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { toast = next }
        SoundFX.shared.play(.achievement)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.easeIn(duration: 0.25)) { toast = nil }
            try? await Task.sleep(for: .seconds(0.4))
            showNextToast()
        }
    }

    /// A book is finished: fanfare, owl post, achievements.
    func bookCompleted(_ book: BookProject, library: [BookProject]) {
        guard let store = settingsStore else { return }
        SoundFX.shared.play(.bookDone)
        if store.settings.owlPostEnabled {
            owlPost = OwlDelivery(bookID: book.id, title: book.title)
        }
        let completed = library.filter { $0.status == .completed }
        for achievement in Achievement.earned(by: book, completedBooks: completed, at: Date()).sorted(by: { $0.rawValue < $1.rawValue }) {
            unlock(achievement)
        }
    }

    func petDog() {
        guard let store = settingsStore else { return }
        store.settings.dogPets += 1
        SoundFX.shared.play(store.settings.dogPets % 3 == 0 ? .bark : .pet)
        if store.settings.dogPets >= 10 { unlock(.dogLover) }
    }

    // MARK: Pixel mode cascade

    static let cascadeMessages: [String] = [
        L("Pixel-Modus einschalten? Die ganze App sieht danach aus wie 1998."),
        L("Bist du sicher?"),
        L("Bist du dir WIRKLICH sicher?"),
        L("Wirklich, wirklich sicher? Es gibt kein Zurück.*\n\n*Doch, in den Einstellungen."),
    ]

    func requestPixelMode() {
        guard let store = settingsStore, !store.settings.pixelMode, cascadeStep == 0 else { return }
        cascadeStep = 1
        SoundFX.shared.play(.retroDing)
    }

    func confirmCascadeStep() {
        guard let store = settingsStore else { return }
        if cascadeStep < Self.cascadeMessages.count {
            cascadeStep += 1
            SoundFX.shared.play(.retroDing)
        } else {
            cascadeStep = 0
            store.settings.pixelMode = true
            SoundFX.shared.play(.powerUp)
            unlock(.secretAgent)
        }
    }

    func cancelCascade() { cascadeStep = 0 }

    func konamiEntered() {
        unlock(.konami)
        requestPixelMode()
    }
}

extension Notification.Name {
    /// Posted by the pipeline when a book is finished (object: the book id).
    static let audiobookCompleted = Notification.Name("AudiobookForge.audiobookCompleted")
}
