import SwiftUI
import UniformTypeIdentifiers

/// Voice gallery: a curated list per language
/// ("Beste Qualität" / "Am schnellsten") and "Alle Stimmen" with filters for
/// engine, gender and installed voices; picking an engine shows what it
/// can. Five languages (DE/EN/FR/ES/IT); previews play instantly.
///
/// Two modes:
/// - Defaults mode (Settings → „Stimmen"): selecting a voice sets the
///   language's default voice.
/// - Book mode (Review, Neu vertonen): `onSelect` receives the chosen voice.
struct VoiceGalleryView: View {
    var onSelect: ((VoiceID) -> Void)?
    /// The book's current voice (book mode) — marked with a ribbon.
    var currentVoice: VoiceID?
    /// Language shown first (book language); nil = German.
    var languageCode: String? = nil
    /// Sentence from the book for previews (book mode, same language).
    var previewText: String? = nil
    /// Book mode: close the sheet after picking (false when embedded).
    var dismissOnSelect: Bool = true
    var embedded: Bool = false

    @Environment(SettingsStore.self) private var settingsStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var preview = VoicePreviewPlayer()

    enum GenderFilter: String, CaseIterable, Identifiable {
        case all = "Alle"
        case female = "Weiblich"
        case male = "Männlich"
        var id: String { rawValue }
        var menuLabel: String {
            switch self {
            case .all: return L("Alle Geschlechter")
            case .female: return L("Weiblich")
            case .male: return L("Männlich")
            }
        }
        func matches(_ gender: VoiceGender) -> Bool {
            switch self {
            case .all: return true
            case .female: return gender == .female
            case .male: return gender == .male
            }
        }
    }

    private enum LicenseFilter: String, CaseIterable, Identifiable {
        case all
        case commercial
        case nonCommercial
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return L("Alle Lizenzen")
            case .commercial: return L("Kommerziell")
            case .nonCommercial: return L("Nicht kommerziell")
            }
        }
    }

    private enum AvailabilityFilter: String, CaseIterable, Identifiable {
        case all
        case installed
        case cloning
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return L("Alle Status")
            case .installed: return L("Eingerichtet")
            case .cloning: return L("Mit Klonen")
            }
        }
    }

    private enum Tab: String, CaseIterable, Identifiable {
        case recommended, all
        var id: String { rawValue }
        var label: String { self == .recommended ? L("Empfohlen") : L("Alle Stimmen") }
    }

    @State private var language = "de"
    @State private var tab: Tab = .recommended
    @State private var engineFilter: TTSEngineID?
    @State private var licenseFilter: LicenseFilter = .all
    @State private var genderFilter: GenderFilter = .all
    @State private var availabilityFilter: AvailabilityFilter = .all
    @State private var searchQuery = ""
    /// Voice whose missing pieces the install sheet offers.
    @State private var installingProfile: VoiceProfile?
    /// Set when the card itself was tapped: choose the voice once installed.
    @State private var chooseAfterInstall: VoiceID?
    @State private var voicePendingRemoval: (profile: VoiceProfile, component: EngineComponent)?
    @State private var downloadError: String?
    @State private var clones: [VoiceClone] = []
    @State private var addCloneMode: VoiceCloneEditorView.Mode?
    @State private var clonePendingDeletion: VoiceClone?
    /// Verfügbarkeits-Cache: Modell-/Umgebungsprüfungen sind Festplatten-
    /// zugriffe und laufen deshalb NICHT im View-Body, sondern einmalig im
    /// Hintergrund.
    @State private var availability: [VoiceID: Bool] = [:]
    @State private var cloneEngineAvailability: [TTSEngineID: Bool] = [:]
    @State private var availabilityRefreshToken = 0

    private var settings: AppSettings { settingsStore.settings }

    private var isBookMode: Bool { onSelect != nil }

    private static let columns = [GridItem(.adaptive(minimum: 220), spacing: 10, alignment: .top)]

    var body: some View {
        VStack(spacing: 0) {
            header
            if let error = preview.errorMessage ?? downloadError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .flowFont(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 6)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if tab == .recommended {
                        cloneSection
                        ForEach(VoiceCatalog.Curation.allCases) { curation in
                            let voices = VoiceCatalog.curated(curation, language: language)
                            if !voices.isEmpty {
                                sectionTitle(curation.title)
                                LazyVGrid(columns: Self.columns, spacing: 10) {
                                    ForEach(voices) { profile in voiceRow(profile) }
                                }
                            }
                        }
                        Button {
                            tab = .all
                        } label: {
                            Label(String(format: L("Alle %d Stimmen auf %@ ansehen"), VoiceCatalog.profiles(language: language).count, languageDisplayName(language)), systemImage: "line.3.horizontal.decrease.circle")
                        }
                        .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                    } else {
                        if let engineFilter { engineCard(engineFilter) }
                        let voices = allVoices
                        if voices.isEmpty {
                            Text("Keine Stimme passt zu den Filtern.")
                                .flowFont(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        LazyVGrid(columns: Self.columns, spacing: 10) {
                            ForEach(voices) { profile in voiceRow(profile) }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.never)
        }
        .modifier(GallerySheetFrame(embedded: embedded))
        .background { if !embedded { PaperPage() } }
        .navigationTitle(isBookMode ? "Stimme für dieses Buch" : "Stimmen")
        .onAppear {
            clones = VoiceCloneStore.shared.clones()
            let initial = String((languageCode ?? "de").prefix(2))
            language = VoiceCatalog.galleryLanguages.contains(initial) ? initial : "de"
        }
        .onChange(of: language) { _, _ in
            if let engineFilter, !VoiceCatalog.engines(language: language).contains(engineFilter) { self.engineFilter = nil }
        }
        .task(id: availabilityRefreshToken) {
            await refreshAvailability()
        }
        .onDisappear {
            preview.stop()
        }
        .sheet(isPresented: Binding(get: { addCloneMode != nil }, set: { if !$0 { addCloneMode = nil } })) {
            if let mode = addCloneMode {
                VoiceCloneEditorView(mode: mode) { _ in clones = VoiceCloneStore.shared.clones() }
            }
        }
        .confirmationDialog("Eigene Stimme löschen?", isPresented: Binding(get: { clonePendingDeletion != nil }, set: { if !$0 { clonePendingDeletion = nil } })) {
            Button("Löschen", role: .destructive) {
                if let clone = clonePendingDeletion {
                    VoiceCloneStore.shared.delete(id: clone.id)
                    clones = VoiceCloneStore.shared.clones()
                }
                clonePendingDeletion = nil
            }
            Button("Abbrechen", role: .cancel) { clonePendingDeletion = nil }
        } message: {
            if let clone = clonePendingDeletion {
                Text("„\(clone.name)“ wird entfernt. Bücher, die sie nutzen, fallen auf ihre Standardstimme zurück.")
            }
        }
        .sheet(item: $installingProfile, onDismiss: { chooseAfterInstall = nil }) { profile in
            VoiceInstallSheet(profile: profile) {
                availabilityRefreshToken += 1
                if chooseAfterInstall == profile.id {
                    chooseAfterInstall = nil
                    applyDefault(profile)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .engineInventoryChanged)) { _ in availabilityRefreshToken += 1 }
        #if DEBUG
        // Visual pass: galleryTab=all|recommended, galleryLanguage=it,
        // galleryEngine=pocketTTS|none, galleryInstall=<engine>:<voice>
        .onReceive(NotificationCenter.default.publisher(for: DebugAutomation.navigate)) { note in
            let info = note.userInfo as? [String: String] ?? [:]
            if let value = info["galleryTab"] { tab = value == "all" ? .all : .recommended }
            if info["galleryRecord"] == "open" { addCloneMode = .record }
            if info["galleryDescribe"] == "open" { addCloneMode = .describe }
            if let value = info["galleryLanguage"] { language = value }
            if let value = info["galleryEngine"] { engineFilter = TTSEngineID(rawValue: value) }
            if let spec = info["galleryInstall"], let colon = spec.firstIndex(of: ":"),
               let engine = TTSEngineID(rawValue: String(spec[..<colon])),
               let profile = VoiceCatalog.profile(for: VoiceID(engine: engine, voice: String(spec[spec.index(after: colon)...]))) {
                installingProfile = profile
            }
        }
        #endif
        .confirmationDialog(String(format: L("„%@“ entfernen?"), voicePendingRemoval?.profile.displayName ?? ""),
                            isPresented: Binding(get: { voicePendingRemoval != nil }, set: { if !$0 { voicePendingRemoval = nil } })) {
            if let pending = voicePendingRemoval {
                Button(String(format: L("%@ freigeben"), pending.component.sizeText), role: .destructive) {
                    Task {
                        do { try await ComponentRunner.remove(pending.component) } catch { downloadError = error.localizedDescription }
                    }
                }
            }
        } message: {
            Text("Die Hörprobe bleibt; zum Vorlesen lädst du die Stimme hier wieder.")
        }
    }

    // MARK: - Header & filters

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isBookMode ? "Sprecher:in für dieses Buch" : "Sprecherkartei")
                        .appFont(size: 22, weight: .semibold, design: .serif)
                    Text("Hörprobe antippen · Karte wählen")
                        .flowFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !embedded {
                    Button("Fertig") { dismiss() }
                        .buttonStyle(.flowProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { languagePills; Spacer(minLength: 8); tabPills }
                VStack(alignment: .leading, spacing: 8) { languagePills; tabPills }
            }
            if tab == .all {
                HStack(spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            engineDropdown
                            licensePicker
                            genderPicker
                            availabilityPicker
                        }
                        .padding(.vertical, 2)
                    }
                    searchField
                }
                if hasActiveFilters {
                    activeFilterChips
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var languagePills: some View {
        SegmentedPills(selection: $language, options: VoiceCatalog.galleryLanguages.map {
            PillOption(value: $0, label: languageDisplayName($0), shortLabel: $0.uppercased(), verbatim: true)
        }, size: .small)
    }

    private var tabPills: some View {
        SegmentedPills(selection: $tab, options: Tab.allCases.map { PillOption(value: $0, label: $0.label, verbatim: true) }, size: .small)
    }

    /// Grouped engine dropdown in the app's pill style, with a subtle license dot per engine.
    private var engineDropdown: some View {
        let engines = VoiceCatalog.engines(language: language)
        return Menu {
            Button {
                engineFilter = nil
            } label: {
                if engineFilter == nil {
                    Label("Alle Engines", systemImage: "checkmark")
                } else {
                    Text("Alle Engines")
                }
            }
            ForEach(TTSEngineID.GalleryCategory.allCases) { category in
                let inCategory = engines.filter { $0.galleryCategory == category }
                if !inCategory.isEmpty {
                    Section(category.displayName) {
                        ForEach(inCategory) { engine in
                            Button {
                                engineFilter = engine
                            } label: {
                                let icon = engineFilter == engine
                                    ? "checkmark"
                                    : (engine.licenseUse == .nonCommercial ? "exclamationmark.triangle" : "checkmark.seal")
                                Label("\(engine.shortName) · \(engine.shortLicense)", systemImage: icon)
                            }
                        }
                    }
                }
            }
        } label: {
            filterPillLabel(
                title: engineFilter?.shortName ?? L("Alle Engines"),
                systemImage: "cpu",
                active: engineFilter != nil
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var licensePicker: some View {
        Menu {
            ForEach(LicenseFilter.allCases) { option in
                Button {
                    licenseFilter = option
                } label: {
                    if licenseFilter == option {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            filterPillLabel(
                title: licenseFilter.label,
                systemImage: licenseFilter == .nonCommercial ? "exclamationmark.triangle" : "checkmark.seal",
                active: licenseFilter != .all
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var genderPicker: some View {
        Menu {
            ForEach(GenderFilter.allCases) { option in
                Button {
                    genderFilter = option
                } label: {
                    if genderFilter == option {
                        Label(option.menuLabel, systemImage: "checkmark")
                    } else {
                        Text(option.menuLabel)
                    }
                }
            }
        } label: {
            filterPillLabel(
                title: genderFilter == .all ? L("Geschlecht") : L(genderFilter.rawValue),
                systemImage: "person.2",
                active: genderFilter != .all
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var availabilityPicker: some View {
        Menu {
            ForEach(AvailabilityFilter.allCases) { option in
                Button {
                    availabilityFilter = option
                } label: {
                    if availabilityFilter == option {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            filterPillLabel(
                title: availabilityFilter == .all ? L("Status") : availabilityFilter.label,
                systemImage: "line.3.horizontal.decrease",
                active: availabilityFilter != .all
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func filterPillLabel(title: String, systemImage: String, active: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .appFont(size: 11, weight: .medium)
                .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text(verbatim: title)
                .flowFont(.caption, weight: active ? .semibold : .medium)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .appFont(size: 8, weight: .bold)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Capsule().fill(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.055)))
        .overlay(Capsule().stroke(active ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 0.7))
        .contentShape(Capsule())
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .appFont(size: 11)
                .foregroundStyle(.secondary)
            TextField(L("Suchen …"), text: $searchQuery)
                .textFieldStyle(.plain)
                .flowFont(.caption)
            if !searchQuery.isEmpty {
                Button { searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .appFont(size: 11)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(width: 160)
        .background(Capsule().fill(Color.primary.opacity(0.055)))
        .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.7))
    }

    private var hasActiveFilters: Bool {
        engineFilter != nil || licenseFilter != .all || genderFilter != .all || availabilityFilter != .all || !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var activeFilterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let engine = engineFilter {
                    filterChip(engine.shortName) { engineFilter = nil }
                }
                if licenseFilter != .all {
                    filterChip(licenseFilter.label) { licenseFilter = .all }
                }
                if genderFilter != .all {
                    filterChip(L(genderFilter.rawValue)) { genderFilter = .all }
                }
                if availabilityFilter != .all {
                    filterChip(availabilityFilter.label) { availabilityFilter = .all }
                }
                if !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                    filterChip("„\(searchQuery.trimmingCharacters(in: .whitespaces))“") { searchQuery = "" }
                }
                Button("Zurücksetzen") {
                    engineFilter = nil
                    licenseFilter = .all
                    genderFilter = .all
                    availabilityFilter = .all
                    searchQuery = ""
                }
                .buttonStyle(.plain)
                .flowFont(.caption2, weight: .medium)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            }
        }
    }

    private func filterChip(_ title: String, onRemove: @escaping () -> Void) -> some View {
        Button(action: onRemove) {
            HStack(spacing: 4) {
                Text(verbatim: title)
                Image(systemName: "xmark")
                    .appFont(size: 8, weight: .bold)
            }
            .flowFont(.caption2, weight: .medium)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
            .foregroundStyle(.tint)
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .flowFont(.caption, weight: .semibold)
            .foregroundStyle(.tint)
            .textCase(.uppercase)
            .tracking(1.1)
            .padding(.top, 4)
    }

    /// Every voice of the language that passes the filters: recommended
    /// first, then by quality and speed.
    private var allVoices: [VoiceProfile] {
        filtered(VoiceCatalog.profiles(language: language))
            .filter { engineFilter == nil || $0.id.engine == engineFilter }
            .sorted {
                ($0.featured ? 0 : 1, -$0.quality.points, $0.id.engine.speedRank, $0.displayName)
                    < ($1.featured ? 0 : 1, -$1.quality.points, $1.id.engine.speedRank, $1.displayName)
            }
    }

    /// What one engine can: portrait, backend & Apple Silicon chips, languages, speed, cloning, license, setup.
    private func engineCard(_ engine: TTSEngineID) -> some View {
        let installed = VoiceCatalog.profiles(language: language).contains { $0.id.engine == engine && isAvailable($0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: engine.shortName).flowFont(.headline)
                Spacer()
                StatusBadge(
                    text: engine.licenseUse.label,
                    systemImage: engine.licenseUse == .nonCommercial ? "exclamationmark.triangle.fill" : "checkmark.seal.fill",
                    tint: engine.licenseUse == .nonCommercial ? .orange : .secondary
                )
                StatusBadge(text: installed ? L("Eingerichtet") : L("Nicht eingerichtet"),
                            systemImage: installed ? "checkmark.circle.fill" : "arrow.down.circle",
                            tint: installed ? .green : .secondary)
            }
            Text(verbatim: engine.portrait).flowFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                StatusBadge(text: engine.languageCodes.map { $0.uppercased() }.joined(separator: " · "), systemImage: "globe")
                let engineSpeed = VoiceSpeed.forEngine(engine)
                StatusBadge(text: engineSpeed.label, systemImage: engineSpeed.systemImage)
                    .help(engineSpeed.detail)
                if engine.supportsCloning { StatusBadge(text: L("Klonen"), systemImage: "person.2.wave.2") }
                if engine.supportsVoiceDesign { StatusBadge(text: L("Beschreiben"), systemImage: "wand.and.stars") }
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(engine.backendSummary, systemImage: "cpu")
                    .flowFont(.caption)
                    .foregroundStyle(.secondary)
                Label(engine.license, systemImage: "doc.text")
                    .flowFont(.caption)
                    .foregroundStyle(.secondary)
            }
            if !installed {
                if let first = VoiceCatalog.profiles(language: language).first(where: { $0.id.engine == engine }) {
                    Button { installingProfile = first } label: {
                        Label(String(format: L("%@ installieren"), engine.shortName), systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .flowSurface(cornerRadius: Theme.Radius.row)
    }

    private func sample(for profile: VoiceProfile) -> String {
        if let previewText, profile.baseLanguage == language { return previewText }
        return profile.sampleText
    }

    /// Eigene Stimmen (Stimmklon): Referenzaufnahmen, die von der
    /// bevorzugten Klon-Engine nachgeahmt werden. Nur sichtbar, wenn eine
    /// klon-fähige Engine installiert ist.
    private var cloneTitle: some View {
        Text("Eigene Stimmen")
            .flowFont(.caption, weight: .semibold)
            .foregroundStyle(.tint)
            .textCase(.uppercase)
            .tracking(1.1)
            .fixedSize()
    }

    private var globalCloneEngineDropdown: some View {
        CloneEnginePillPicker(
            selection: Binding(get: { settingsStore.settings.preferredCloneEngine },
                               set: { settingsStore.settings.preferredCloneEngine = $0 }),
            height: 30
        )
    }

    @ViewBuilder private var cloneButtons: some View {
        Button { addCloneMode = .record } label: {
            Label("Eigene Stimme …", systemImage: "plus.circle.fill")
                .flowFont(.callout, weight: .medium)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(.tint.opacity(0.14)))
                .foregroundStyle(.tint)
        }
        .buttonStyle(.plain)
        .fixedSize()
        Button { addCloneMode = .describe } label: {
            Label("Beschreiben", systemImage: "wand.and.stars")
                .flowFont(.callout, weight: .medium)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var cloneSection: some View {
        let globalEngine = settings.preferredCloneEngine
        return Group {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    cloneTitle
                    Spacer()
                    globalCloneEngineDropdown
                    cloneButtons
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack { cloneTitle; Spacer(); cloneButtons }
                    globalCloneEngineDropdown
                }
            }
            .padding(.top, 4)

            Text(String(format: L("Aufnehmen, importieren oder per Text beschreiben. Standard-Engine: %@ (pro Stimme überschreibbar)."), globalEngine.cloneLabel))
                .flowFont(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(clones) { clone in
                let effective = clone.effectiveEngine(fallback: globalEngine)
                cloneRow(clone, engine: effective, engineAvailable: cloneEngineAvailability[effective] ?? false)
            }
            if clones.isEmpty {
                Text("Noch keine eigene Stimme angelegt — über „Eigene Stimme …“ aufnehmen, importieren oder per Text beschreiben.")
                    .flowFont(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            }
        }
    }

    @ViewBuilder
    private func cloneRow(_ clone: VoiceClone, engine: TTSEngineID, engineAvailable: Bool) -> some View {
        let voiceID = VoiceCloneStore.voiceID(for: clone, engine: engine)
        let selected = isSelected(voiceID: voiceID, languageCode: clone.languageCode)
        let globalFallback = settings.preferredCloneEngine
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    preview.toggle(text: VoiceCatalog.sample(for: clone.languageCode), engineID: engine, voice: voiceID.voice, speed: 1.0, settings: settings)
                } label: {
                    Image(systemName: preview.currentVoiceID == voiceID && (preview.isPlaying || preview.isGenerating) ? "stop.circle.fill" : "play.circle")
                        .font(.title2)
                }
                .buttonStyle(.plain)
                .disabled(!engineAvailable)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(clone.name)
                            .font(.body.weight(.medium))
                        StatusBadge(text: clone.resolvedOrigin.label, tint: .secondary)
                    }
                    if let description = clone.voiceDescription, !description.isEmpty {
                        Text(description)
                            .flowFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        Text(languageDisplayName(String(clone.languageCode.prefix(2))) + (engineAvailable ? "" : " · " + L("Engine nicht installiert")))
                            .flowFont(.caption)
                            .foregroundStyle(engineAvailable ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    }
                }
                Spacer(minLength: 6)
                if selected {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.tint)
                        if !isBookMode {
                            Text(verbatim: "Standard (\(clone.languageCode.prefix(2).uppercased()))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tint)
                        }
                    }
                } else if isBookMode {
                    Button("Verwenden") {
                        choose(voiceID)
                    }
                    .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                }
                Menu {
                    Button("Löschen …", role: .destructive) { clonePendingDeletion = clone }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            // Discreet bottom bar: pill-shaped per-voice engine popover + stacked signature.
            HStack(spacing: 8) {
                CloneEnginePillPicker(
                    selection: Binding(
                        get: { clone.preferredEngine },
                        set: { updateCloneEngine(clone, to: $0) }
                    ),
                    fallback: globalFallback,
                    compact: true,
                    height: 24
                )

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: "\(engine.shortName) · \(languageDisplayName(String(clone.languageCode.prefix(2))))")
                        .appFont(size: 10, weight: .medium)
                        .foregroundStyle(.secondary.opacity(0.9))
                        .lineLimit(1)
                    Text(verbatim: engine.shortLicense)
                        .appFont(size: 9.5, weight: .regular)
                        .foregroundStyle(.secondary.opacity(0.7))
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
        .flowSurface(cornerRadius: Theme.Radius.row)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                    .strokeBorder(.tint, lineWidth: 1.8)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isBookMode {
                choose(voiceID)
            } else {
                applyCloneDefault(clone, engine: engine)
            }
        }
        .help("\(engine.license)\n\(engine.backendSummary)")
    }

    private func updateCloneEngine(_ clone: VoiceClone, to newEngine: TTSEngineID?) {
        let oldEffective = clone.effectiveEngine(fallback: settings.preferredCloneEngine)
        let wasSelected = isSelected(voiceID: VoiceCloneStore.voiceID(for: clone, engine: oldEffective), languageCode: clone.languageCode)
        VoiceCloneStore.shared.setPreferredEngine(id: clone.id, engine: newEngine)
        clones = VoiceCloneStore.shared.clones()
        if wasSelected && !isBookMode {
            let resolved = newEngine ?? settings.preferredCloneEngine
            setDefault(VoiceCloneStore.voiceID(for: clone, engine: resolved), language: String(clone.languageCode.prefix(2)))
        }
    }

    /// Background probe of a clone engine's readiness (file checks only).
    nonisolated private static func isCloneEngineReady(_ engine: TTSEngineID) -> Bool {
        switch engine {
        case .omniVoice: return OmniVoiceEnvironmentManager.shared.isReady()
        case .pocketTTS: return PocketEnvironmentManager.shared.isEnvironmentReady() && !PocketEnvironmentManager.shared.installedLanguages.isEmpty
        case .zonos3, .ming3, .voxCPM2, .reverb:
            return MLXAudioModels.spec(for: engine).map { MLXModelStore.shared.isReady($0) } ?? false
        default: return false
        }
    }

    private func isSelected(voiceID: VoiceID, languageCode: String) -> Bool {
        if isBookMode, let currentVoice { return currentVoice == voiceID }
        return settings.defaultVoiceID(forLanguage: String(languageCode.prefix(2))) == voiceID
    }

    private func applyCloneDefault(_ clone: VoiceClone, engine: TTSEngineID) {
        setDefault(VoiceCloneStore.voiceID(for: clone, engine: engine), language: String(clone.languageCode.prefix(2)))
    }

    /// Book mode: hand the voice to the caller (and close, unless embedded).
    private func choose(_ voiceID: VoiceID) {
        onSelect?(voiceID)
        if dismissOnSelect && !embedded { dismiss() }
    }

    /// Defaults mode: the language's default voice.
    private func setDefault(_ voiceID: VoiceID, language: String) {
        // The fallback for other languages has its own row: choosing
        // a language default no longer changes it behind the user's back.
        switch language {
        case "de": settingsStore.settings.defaultVoiceDE = voiceID
        case "en": settingsStore.settings.defaultVoiceEN = voiceID
        default: settingsStore.settings.defaultVoicesByLanguage[language] = voiceID
        }
    }

    private func filtered(_ profiles: [VoiceProfile]) -> [VoiceProfile] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return profiles.filter { profile in
            let genderOK = genderFilter.matches(profile.gender)
            let licenseOK: Bool = {
                switch licenseFilter {
                case .all: return true
                case .commercial: return profile.id.engine.licenseUse.allowsCommercialUse
                case .nonCommercial: return profile.id.engine.licenseUse == .nonCommercial
                }
            }()
            let statusOK: Bool = {
                switch availabilityFilter {
                case .all: return true
                case .installed: return isAvailable(profile)
                case .cloning: return profile.id.engine.supportsCloning
                }
            }()
            let queryOK = query.isEmpty
                || profile.displayName.lowercased().contains(query)
                || profile.id.engine.shortName.lowercased().contains(query)
                || profile.id.engine.shortLicense.lowercased().contains(query)
                || profile.tags.contains { $0.lowercased().contains(query) }
            return genderOK && licenseOK && statusOK && queryOK
        }
    }

    /// Prüft alle Stimmen und Klon-Engines einmalig im Hintergrund und
    /// füllt die Caches. Body-Lesezugriffe bleiben reine Dict-Lookups.
    private func refreshAvailability() async {
        let profiles = VoiceCatalog.allProfiles
        let settings = settingsStore.settings
        let result = await Task.detached(priority: .userInitiated) { () -> ([VoiceID: Bool], [TTSEngineID: Bool]) in
            var availability: [VoiceID: Bool] = [:]
            for profile in profiles {
                availability[profile.id] = Self.probeAvailability(profile, settings: settings)
            }
            var cloneEngines: [TTSEngineID: Bool] = [:]
            for engine in TTSEngineID.cloneEngines { cloneEngines[engine] = Self.isCloneEngineReady(engine) }
            return (availability, cloneEngines)
        }.value
        availability = result.0
        cloneEngineAvailability = result.1
    }

    /// A voice as a card in the speaker catalogue (discreet modelcard signature bottom-right).
    @ViewBuilder
    private func voiceRow(_ profile: VoiceProfile) -> some View {
        let selected = isSelected(profile)
        let available = isAvailable(profile)
        let busyWithThisVoice = preview.currentVoiceID == profile.id
        let needsDownload = !available && profile.id.engine != .appleSystem
        let engine = profile.id.engine
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    if needsDownload && !VoiceSampleLibrary.has(profile.id) {
                        Button { installingProfile = profile } label: {
                            Image(systemName: "arrow.down")
                                .appFont(size: 12, weight: .bold)
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Stimme installieren — zeigt vorher, was geladen wird")
                    } else {
                        Button {
                            preview.toggle(text: sample(for: profile), engineID: engine, voice: profile.id.voice, speed: settings.defaultSpeed(for: engine), settings: settings)
                        } label: {
                            Image(systemName: busyWithThisVoice && preview.isPlaying ? "stop.fill" : (busyWithThisVoice && preview.isGenerating ? "waveform" : "play.fill"))
                                .appFont(size: 12, weight: .bold)
                                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: busyWithThisVoice && preview.isGenerating)
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!available && !(VoiceSampleLibrary.has(profile.id) && sample(for: profile) == profile.sampleText))
                        .help(available ? L("Hörprobe") : (VoiceSampleLibrary.has(profile.id) ? L("Mitgelieferte Hörprobe") : L("Noch nicht installiert")))
                    }
                }
                .frame(width: 34, height: 34)
                .glassEffect(.regular.interactive(), in: Circle())

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(profile.displayName)
                            .flowFont(.callout, weight: .semibold)
                            .lineLimit(1)
                        Text(String(repeating: "★", count: profile.quality.points) + String(repeating: "☆", count: max(0, 3 - profile.quality.points)))
                            .appFont(size: 10)
                            .foregroundStyle(.orange)
                            .help(profile.quality.label)
                    }
                    let badges = HStack(spacing: 4) {
                        StatusBadge(text: profile.speed.label, systemImage: profile.speed.systemImage)
                            .help(profile.speed.detail)
                        ForEach(profile.tags.prefix(1), id: \.self) { tag in
                            StatusBadge(text: tag, tint: .secondary)
                        }
                    }
                    if needsDownload {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 4) { badges; installPill(profile) }
                            VStack(alignment: .leading, spacing: 4) { badges; installPill(profile) }
                        }
                    } else {
                        badges
                    }
                }
                Spacer(minLength: 0)
                if selected {
                    VStack(spacing: 1) {
                        RibbonShape()
                            .fill(.tint)
                            .frame(width: 12, height: 24)
                        if !isBookMode {
                            Text(verbatim: profile.baseLanguage.uppercased())
                                .appFont(size: 8.5, weight: .bold)
                                .foregroundStyle(.tint)
                        }
                    }
                    .offset(y: -10)
                    .help(isBookMode ? L("Aktuelle Stimme dieses Buches") : L("Standardstimme für") + " " + languageDisplayName(profile.baseLanguage))
                }
            }

            Spacer(minLength: 0)

            // Compact stacked bottom-right modelcard: Engine (+ gender) over License
            HStack {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: "\(engine.shortName) · \(profile.gender.label)")
                        .appFont(size: 10, weight: .medium)
                        .foregroundStyle(.secondary.opacity(0.9))
                        .lineLimit(1)
                    Text(verbatim: engine.shortLicense)
                        .appFont(size: 9.5, weight: .regular)
                        .foregroundStyle(.secondary.opacity(0.7))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.top, 10)
        .padding(.bottom, 8)
        // Same height for every card of a row, content at the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .flowSurface(cornerRadius: Theme.Radius.row)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                    .strokeBorder(.tint, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // Not installed yet: install first, then choose it —
            // a voice that cannot speak is never set silently.
            if needsDownload {
                chooseAfterInstall = profile.id
                installingProfile = profile
            } else if isBookMode {
                choose(profile.id)
            } else {
                applyDefault(profile)
            }
        }
        .contextMenu {
            if available {
                Button(role: .destructive) { askRemoval(profile) } label: { Label("Stimme entfernen …", systemImage: "trash") }
            }
        }
        .help("\(engine.license)\n\(engine.backendSummary)")
    }

    private func installPill(_ profile: VoiceProfile) -> some View {
        Button { installingProfile = profile } label: {
            Label("Installieren", systemImage: "arrow.down.circle")
                .flowFont(.caption, weight: .semibold)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(.tint.opacity(0.14)))
                .foregroundStyle(.tint)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Stimme installieren — zeigt vorher, was geladen wird")
    }

    /// Removable voices: Piper voices and the German Kokoro models (the
    /// others come with a language model — removed under Engines & Downloads).
    private func askRemoval(_ profile: VoiceProfile) {
        let settings = settingsStore.settings
        Task {
            let component = await Task.detached(priority: .userInitiated) { () -> EngineComponent? in
                let ids = EngineInventory.requiredComponentIDs(for: profile.id, settings: settings)
                return EngineInventory.status(of: profile.id.engine, settings: settings).components
                    .first { ids.contains($0.id) && $0.kind == .voice && $0.installed }
            }.value
            if let component {
                voicePendingRemoval = (profile, component)
            } else {
                NotificationCenter.default.post(name: .openSettingsPane, object: SettingsPane.engines.rawValue)
                if !embedded { dismiss() }
            }
        }
    }

    private func qualityBadge(_ quality: VoiceQuality) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { point in
                Image(systemName: point < quality.points ? "star.fill" : "star")
                    .font(.caption2)
                    .foregroundStyle(point < quality.points ? .yellow : .secondary)
            }
        }
        .help(quality.label)
    }

    private func isSelected(_ profile: VoiceProfile) -> Bool {
        if isBookMode, let currentVoice { return currentVoice == profile.id }
        return settings.defaultVoiceID(forLanguage: profile.baseLanguage) == profile.id
    }

    private func applyDefault(_ profile: VoiceProfile) {
        if isBookMode {
            choose(profile.id)
            return
        }
        setDefault(profile.id, language: profile.baseLanguage)
    }

    /// Cached availability — filled by `refreshAvailability()`; false until
    /// the background probe finishes.
    private func isAvailable(_ profile: VoiceProfile) -> Bool {
        availability[profile.id] ?? false
    }

    /// Synchronous probe (file/env checks) — background use only, never in
    /// a view body.
    nonisolated private static func probeAvailability(_ profile: VoiceProfile, settings: AppSettings) -> Bool {
        switch profile.id.engine {
        case .kokoro:
            return BridgeEnvironmentManager.shared.isEnvironmentReady()
        case .kokoroGerman, .kokoroThorsten:
            return GermanKokoroEnvironmentManager.shared.isVoiceReady(profile.id.voice)
        case .piper:
            return PiperEnvironmentManager.shared.isEnvironmentReady()
                && PiperEnvironmentManager.shared.isVoiceDownloaded(profile.id.voice)
        case .supertonic3:
            return SupertonicCoreMLRuntime.shared.isInstalled || SupertonicEnvironmentManager.shared.isReady()
        case .omniVoice:
            return OmniVoiceEnvironmentManager.shared.isReady()
        case .appleSystem:
            return true
        case .phonon:
            let (language, _) = PhononEngine.split(profile.id.voice)
            return PhononEnvironmentManager.shared.isReady(language: PhononEnvironmentManager.modelKey(language: language, english31m: settings.phononEnglish31m))
        case .pocketTTS:
            let (language, _) = PhononEngine.split(profile.id.voice)
            return PocketEnvironmentManager.shared.isModelReady(language) && PocketEnvironmentManager.shared.isEnvironmentReady()
        case .zonos3, .ming3, .voxCPM2, .reverb:
            guard let spec = MLXAudioModels.spec(for: profile.id.engine) else { return false }
            return MLXModelStore.shared.isReady(spec)
        case .kitten:
            return SidecarEnvironment.kitten.isReady(language: PhononEngine.split(profile.id.voice).language)
        case .kikiri:
            return SidecarEnvironment.kikiri.isReady(language: "de")
        }
    }
}

/// As a sheet the gallery opens at a size that fits the window and can be
/// resized; embedded (re-voice sheet) it just fills its space.
private struct GallerySheetFrame: ViewModifier {
    let embedded: Bool
    func body(content: Content) -> some View {
        if embedded {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content.resizableSheet(preferred: CGSize(width: 880, height: 720), floor: CGSize(width: 520, height: 460))
        }
    }
}
