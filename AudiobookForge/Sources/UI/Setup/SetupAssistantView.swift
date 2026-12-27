import SwiftUI
import AppKit

/// First-launch onboarding wizard: language & accent → runtime prerequisites
/// (ffmpeg required, Python optional) → starter speech engine (Supertonic 3
/// CoreML recommended without Python, Kokoro MLX, or instant macOS system
/// voices) → first playable DE/EN voices → optional local AI endpoint → done.
///
/// Shown once on first launch and reopenable from Settings → Diagnostics.
struct SetupAssistantView: View {
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.flowAccent) private var accent

    enum Step: Int, CaseIterable {
        case welcome, requirements, engine, voices, ai, done

        var title: String {
            switch self {
            case .welcome: return L("Willkommen")
            case .requirements: return L("Voraussetzungen")
            case .engine: return L("Sprach-Engine")
            case .voices: return L("Erste Stimmen")
            case .ai: return L("Lokale KI")
            case .done: return L("Fertig")
            }
        }
    }

    enum StarterEngine: String, CaseIterable, Identifiable {
        case supertonicCoreML
        case kokoro
        case appleSystem

        var id: String { rawValue }
    }

    @State private var step: Step = .welcome
    @State private var forward = true

    // Requirements
    @State private var ffmpegOK: Bool?
    @State private var pythonOK: Bool?
    @State private var isAutoInstalling = false
    @State private var autoInstallProgress = 0.0
    @State private var autoInstallStatus = ""
    @State private var autoInstallError: String?

    // Starter engine setup
    @State private var selectedStarter: StarterEngine = Self.initialStarterEngine()
    @State private var installGerman = Locale.preferredLanguages.first?.hasPrefix("de") ?? true
    @State private var isInstalling = false
    @State private var installLog: [String] = []
    @State private var installError: String?
    @State private var supertonicReady = SupertonicCoreMLRuntime.shared.isInstalled
    @State private var kokoroReady = BridgeEnvironmentManager.shared.isEnvironmentReady()
    @State private var germanReady = GermanKokoroEnvironmentManager.shared.isVoiceReady("martin")

    // Optional AI onboarding
    @State private var aiTesting = false
    @State private var aiStatus: String?
    @State private var aiReachable = false
    @State private var aiModels: [String] = []
    @State private var customAPIKeyInput = ""
    @State private var customHasKey = CustomEndpointKeychain.hasKey

    @StateObject private var preview = VoicePreviewPlayer()

    private static func initialStarterEngine() -> StarterEngine {
        if SupertonicCoreMLRuntime.shared.isInstalled { return .supertonicCoreML }
        if BridgeEnvironmentManager.shared.isEnvironmentReady() { return .kokoro }
        return .supertonicCoreML
    }

    private var hasReadyNeuralEngine: Bool {
        supertonicReady || kokoroReady
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                page(step)
                    .id(step)
                    .transition(.asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            footer
        }
        .resizableSheet(preferred: CGSize(width: 780, height: 640), floor: CGSize(width: 620, height: 520))
        .background { PaperPage() }
        .task { await checkRequirements() }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: DebugAutomation.navigate)) { note in
            if let raw = (note.userInfo as? [String: String])?["setupStep"], let value = Int(raw), let target = Step(rawValue: value) {
                step = target
            }
        }
        #endif
    }

    // MARK: Chrome

    private var header: some View {
        HStack(spacing: 14) {
            AppIconTile(systemImage: "books.vertical.fill", size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("AudiobookForge einrichten")
                    .appFont(size: 20, weight: .semibold, design: .serif)
                Text(String(format: L("Kapitel %d von %d · %@"), step.rawValue + 1, Step.allCases.count, step.title))
                    .flowFont(.caption, weight: .semibold)
                    .foregroundStyle(.tint)
                    .textCase(.uppercase)
                    .tracking(0.8)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.rawValue) { s in
                    Capsule()
                        .fill(s.rawValue <= step.rawValue ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.12)))
                        .frame(width: s == step ? 22 : 8, height: 8)
                }
            }
            .animation(Theme.Motion.flow, value: step)
        }
        .padding(.horizontal, 28)
        .padding(.top, 24)
        .padding(.bottom, 12)
    }

    private var footer: some View {
        HStack {
            if step != .welcome && step != .done {
                Button("Zurück") { go(-1) }
                    .buttonStyle(.flowSubtle)
                    .disabled(isInstalling || isAutoInstalling)
            }
            Spacer()
            if step == .done {
                Button("Los geht's") { finish() }
                    .buttonStyle(FlowButtonStyle(variant: .prominent, size: .large))
                    .keyboardShortcut(.defaultAction)
            } else {
                if step == .ai || (step == .engine && !hasReadyNeuralEngine && selectedStarter != .appleSystem) {
                    Button("Überspringen") { go(1) }
                        .buttonStyle(.flowSubtle)
                        .disabled(isInstalling || isAutoInstalling)
                }
                Button("Weiter") {
                    if step == .engine && selectedStarter == .appleSystem {
                        applyAppleSystemDefaultsIfNeeded()
                    }
                    go(1)
                }
                .buttonStyle(FlowButtonStyle(variant: .prominent, size: .large))
                .keyboardShortcut(.defaultAction)
                .disabled(isInstalling || isAutoInstalling)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
    }

    private func go(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        forward = delta > 0
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) { step = next }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: SetupAssistantView.completedKey)
        preview.stop()
        dismiss()
    }

    static let completedKey = "setup.completed.v31"

    /// Show automatically once on initial launch until completed or skipped.
    /// Does not re-open just because Kokoro is absent when another engine
    /// (such as Supertonic CoreML or macOS system voices) was chosen.
    static var shouldShowAutomatically: Bool {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return false }
        return !UserDefaults.standard.bool(forKey: completedKey)
    }

    // MARK: Pages

    @ViewBuilder
    private func page(_ step: Step) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch step {
                case .welcome: welcomePage
                case .requirements: requirementsPage
                case .engine: enginePage
                case .voices: voicesPage
                case .ai: aiPage
                case .done: donePage
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    private var welcomePage: some View {
        @Bindable var store = settingsStore
        return VStack(alignment: .leading, spacing: 20) {
            Text("Aus jedem PDF und EPUB wird ein Hörbuch — komplett lokal auf deinem Mac.")
                .appFont(size: 24, weight: .semibold, design: .serif)
                .fixedSize(horizontal: false, vertical: true)
            Text("In wenigen Schritten richten wir eine Sprach-Engine, deine ersten Stimmen und optional einen lokalen KI-Endpunkt ein. Alles lässt sich später in den Einstellungen jederzeit ändern.")
                .flowFont(.body)
                .foregroundStyle(.secondary)
            PillRow(title: "App-Sprache", subtitle: "Wird nach einem Neustart vollständig übernommen.") {
                PillPicker(selection: $store.settings.appLanguage, options:
                    [PillOption(value: AppLanguage.system, label: "System", systemImage: "globe")]
                    + AppLanguage.concrete.map { PillOption(value: $0, label: $0.displayName, verbatim: true) })
            }
            .onChange(of: settingsStore.settings.appLanguage) { _, language in language.apply() }
            PillRow(title: "Akzentfarbe") {
                HStack(spacing: 8) {
                    ForEach(AppAccent.allCases.filter { $0 != .system }) { candidate in
                        Circle()
                            .fill(candidate.fill)
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(candidate == settingsStore.settings.accent ? 0.6 : 0), lineWidth: 2).padding(-3))
                            .onTapGesture { settingsStore.settings.accent = candidate }
                            .help(candidate.displayName)
                    }
                }
            }
        }
    }

    private var requirementsPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Grundausstattung auf deinem Mac")
                .appFont(size: 22, weight: .semibold, design: .serif)
            Text("Für das Verpacken von Hörbüchern braucht die App ffmpeg. Python ist nur für MLX-/Python-Engines nötig — Supertonic 3 (CoreML) und macOS-Stimmen laufen komplett ohne Python.")
                .flowFont(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            requirementRow(
                title: "ffmpeg",
                badge: L("Erforderlich"),
                detail: "Verpackt Kapitel sauber zu M4B oder MP3 mit Kapitelmarken.",
                ok: ffmpegOK,
                command: "brew install ffmpeg"
            )
            requirementRow(
                title: "Python 3.11 oder 3.12",
                badge: L("Optional"),
                detail: "Nur für Python-/MLX-Engines (Kokoro, Reverb, ZONOS3, Ming, VoxCPM2).",
                ok: pythonOK,
                command: "brew install python@3.12"
            )

            if ffmpegOK == false || pythonOK == false {
                if isAutoInstalling {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(autoInstallStatus.isEmpty ? L("Laufzeit wird eingerichtet …") : autoInstallStatus)
                                .flowFont(.callout, weight: .medium)
                        }
                        ProgressView(value: autoInstallProgress, total: 1.0)
                            .tint(accent.color)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .flowSurface(cornerRadius: Theme.Radius.row)
                } else {
                    HStack(spacing: 10) {
                        if ffmpegOK == false {
                            Button {
                                Task { await autoInstallFFmpegOnly() }
                            } label: {
                                Label("Nur ffmpeg einrichten", systemImage: "arrow.down.circle.fill")
                            }
                            .buttonStyle(FlowButtonStyle(variant: .prominent, size: .large))
                        }
                        Button {
                            Task { await autoInstallRuntime() }
                        } label: {
                            Label(
                                ffmpegOK == false ? L("ffmpeg & Python einrichten") : L("Python zusätzlich einrichten"),
                                systemImage: "shippingbox.fill"
                            )
                        }
                        .buttonStyle(FlowButtonStyle(variant: ffmpegOK == false ? .secondary : .prominent, size: .large))
                    }
                }

                if let autoInstallError {
                    Text(autoInstallError)
                        .flowFont(.caption)
                        .foregroundStyle(.red)
                }

                DisclosureGroup("Alternative: Manuelle Installation über Homebrew") {
                    Text("Befehle oben kopieren, im Terminal ausführen (brew.sh) und danach „Erneut prüfen“ klicken.")
                        .flowFont(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
                .flowFont(.caption)
                .foregroundStyle(.secondary)
            }

            Button {
                Task { await checkRequirements() }
            } label: {
                Label("Erneut prüfen", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.flowSecondary)
            .disabled(isAutoInstalling)
        }
    }

    private func requirementRow(title: String, badge: String, detail: String, ok: Bool?, command: String) -> some View {
        HStack(spacing: 14) {
            Group {
                switch ok {
                case .some(true): Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .some(false): Image(systemName: "exclamationmark.circle.fill").foregroundStyle(badge == L("Optional") ? Color.secondary : Color.orange)
                case .none: ProgressView().controlSize(.small)
                }
            }
            .appFont(size: 20)
            .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(L(title)).flowFont(.body, weight: .semibold)
                    StatusBadge(text: badge, tint: badge == L("Optional") ? .secondary : .accentColor)
                }
                Text(L(detail)).flowFont(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if ok == false {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                } label: {
                    Label(command, systemImage: "doc.on.doc")
                        .appFont(size: 12, design: .monospaced)
                }
                .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                .help("Befehl kopieren")
            }
        }
        .padding(16)
        .flowSurface(cornerRadius: Theme.Radius.row)
    }

    private var enginePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Start-Sprach-Engine wählen")
                .appFont(size: 22, weight: .semibold, design: .serif)
            Text("Wähle eine Engine für den schnellen Start. Alle weiteren Engines (Phonon, Pocket TTS, Piper, Reverb, ZONOS3, Ming, VoxCPM2) kannst du später unter Einstellungen → Engines & Downloads nachladen.")
                .flowFont(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                starterEngineCard(
                    .supertonicCoreML,
                    title: "Supertonic 3 (Neural Engine)",
                    subtitle: "Kein Python nötig, sehr schnell auf Apple Silicon, 10 Stimmen für Deutsch, Englisch, Französisch, Spanisch & Italienisch (~200 MB).",
                    badge: supertonicReady ? L("Bereit") : L("Empfohlen"),
                    badgeTint: supertonicReady ? .green : .accentColor,
                    icon: "cpu"
                )
                starterEngineCard(
                    .kokoro,
                    title: "Kokoro (MLX)",
                    subtitle: "Natürliche englische und optionale deutsche Stimmen (Martin & Victoria) über Python + MLX (~300–650 MB).",
                    badge: kokoroReady ? L("Bereit") : L("Python / MLX"),
                    badgeTint: kokoroReady ? .green : .secondary,
                    icon: "waveform"
                )
                starterEngineCard(
                    .appleSystem,
                    title: "macOS-Systemstimmen",
                    subtitle: "Sofort ohne Download nutzbar — ideal zum direkten Ausprobieren oder wenn du später eine andere Engine wählen möchtest.",
                    badge: L("Sofort bereit"),
                    badgeTint: .green,
                    icon: "speaker.wave.2.fill"
                )
            }

            if selectedStarter == .kokoro {
                PillRow(title: "Deutsche Stimmen mitinstallieren", subtitle: "Martin und Victoria (Kokoro Deutsch, ~350 MB).") {
                    PillToggle(isOn: $installGerman)
                }
                .disabled(isInstalling || germanReady)
            }

            if selectedStarter != .appleSystem {
                HStack(spacing: 12) {
                    Button {
                        Task { await installSelectedStarter() }
                    } label: {
                        if isInstalling {
                            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Wird eingerichtet …") }
                        } else {
                            Label(installButtonTitle, systemImage: "arrow.down.circle")
                        }
                    }
                    .buttonStyle(FlowButtonStyle(variant: isSelectedStarterReady ? .secondary : .prominent, size: .large))
                    .disabled(isInstalling || (selectedStarter == .kokoro && pythonOK == false))

                    if selectedStarter == .kokoro && pythonOK == false {
                        Text("Bitte zuerst Python im Schritt „Voraussetzungen“ einrichten oder Supertonic 3 (CoreML) wählen.")
                            .flowFont(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if let installError {
                Label(installError, systemImage: "exclamationmark.triangle.fill")
                    .flowFont(.callout)
                    .foregroundStyle(.red)
            }
            if !installLog.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(installLog.suffix(200).enumerated()), id: \.offset) { index, line in
                                Text(line).appFont(size: 11, design: .monospaced).id(index)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 120)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                    .onChange(of: installLog.count) { _, count in proxy.scrollTo(min(count, 200) - 1) }
                }
            }
        }
    }

    private var isSelectedStarterReady: Bool {
        switch selectedStarter {
        case .supertonicCoreML: return supertonicReady
        case .kokoro: return kokoroReady && (!installGerman || germanReady)
        case .appleSystem: return true
        }
    }

    private var installButtonTitle: String {
        switch selectedStarter {
        case .supertonicCoreML:
            return supertonicReady ? L("Supertonic 3 erneut prüfen") : L("Supertonic 3 herunterladen (~200 MB)")
        case .kokoro:
            return kokoroReady && (!installGerman || germanReady) ? L("Erneut prüfen / reparieren") : L("Kokoro jetzt einrichten")
        case .appleSystem:
            return L("Sofort bereit")
        }
    }

    private func starterEngineCard(
        _ starter: StarterEngine,
        title: String,
        subtitle: String,
        badge: String,
        badgeTint: Color,
        icon: String
    ) -> some View {
        let isSelected = selectedStarter == starter
        return Button {
            selectedStarter = starter
            installError = nil
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .appFont(size: 18, weight: .semibold)
                    .foregroundStyle(isSelected ? Color.white : accent.color)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(isSelected ? accent.color : accent.color.opacity(0.14)))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(L(title)).flowFont(.body, weight: .semibold)
                        StatusBadge(text: badge, tint: badgeTint)
                    }
                    Text(L(subtitle))
                        .flowFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .appFont(size: 18)
                    .foregroundStyle(isSelected ? accent.color : Color.secondary.opacity(0.4))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .flowSurface(cornerRadius: Theme.Radius.row)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                        .strokeBorder(accent.color, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(isInstalling)
    }

    private var voicesPage: some View {
        @Bindable var store = settingsStore
        let german = availableStarterVoices(languagePrefix: "de")
        let english = availableStarterVoices(languagePrefix: "en")
        return VStack(alignment: .leading, spacing: 16) {
            Text("Wer liest deine Bücher vor?")
                .appFont(size: 22, weight: .semibold, design: .serif)
            Text("Tippe auf ▶ für eine Hörprobe und wähle je Sprache deine Standardstimme. Alle weiteren Stimmen und eigene Stimmklone findest du später in der Stimmengalerie.")
                .flowFont(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !german.isEmpty {
                voiceGroup(title: "Deutsch", profiles: german, selection: $store.settings.defaultVoiceDE)
            }
            if !english.isEmpty {
                voiceGroup(title: "Englisch", profiles: english, selection: $store.settings.defaultVoiceEN)
            }
            if german.isEmpty && english.isEmpty {
                Text("Noch keine lokalen Stimmen verfügbar — macOS-Systemstimmen können jederzeit in den Systemeinstellungen unter Bedienungshilfen → Gesprochene Inhalte geladen werden.")
                    .flowFont(.callout)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .flowSurface(cornerRadius: Theme.Radius.row)
            }
            if let error = preview.errorMessage {
                Text(error).flowFont(.caption).foregroundStyle(.red)
            }
        }
    }

    private func availableStarterVoices(languagePrefix: String) -> [VoiceProfile] {
        var result: [VoiceProfile] = []
        if supertonicReady {
            result.append(contentsOf: VoiceCatalog.allProfiles.filter {
                $0.id.engine == .supertonic3 && $0.languageCode.hasPrefix(languagePrefix) && $0.featured
            })
        }
        if languagePrefix == "en", kokoroReady {
            result.append(contentsOf: VoiceCatalog.allProfiles.filter {
                $0.id.engine == .kokoro && $0.languageCode.hasPrefix("en") && $0.featured
            })
        }
        if languagePrefix == "de", germanReady {
            result.append(contentsOf: VoiceCatalog.allProfiles.filter {
                $0.id.engine == .kokoroGerman && $0.languageCode.hasPrefix("de")
            })
        }
        if result.isEmpty || selectedStarter == .appleSystem {
            let sys = VoiceCatalog.appleSystemVoices.filter { $0.languageCode.hasPrefix(languagePrefix) }
            result.append(contentsOf: sys.prefix(6))
        }
        return result
    }

    private func voiceGroup(title: String, profiles: [VoiceProfile], selection: Binding<VoiceID>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L(title))
                .flowFont(.caption, weight: .semibold)
                .foregroundStyle(.tint)
                .textCase(.uppercase)
                .tracking(1)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 205), spacing: 10)], spacing: 10) {
                ForEach(profiles) { profile in
                    let selected = selection.wrappedValue == profile.id
                    HStack(spacing: 10) {
                        Button {
                            let settings = settingsStore.settings
                            preview.toggle(
                                text: profile.sampleText,
                                engineID: profile.id.engine,
                                voice: profile.id.voice,
                                speed: settings.defaultSpeed(for: profile.id.engine),
                                settings: settings
                            )
                        } label: {
                            Image(systemName: preview.currentVoiceID == profile.id && (preview.isPlaying || preview.isGenerating) ? "stop.fill" : "play.fill")
                                .frame(width: 30, height: 30)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(profile.displayName).flowFont(.body, weight: .semibold)
                            Text("\(profile.gender.label) · \(profile.id.engine.shortName)")
                                .flowFont(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if selected {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                        }
                    }
                    .padding(10)
                    .flowSurface(cornerRadius: 14)
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.tint, lineWidth: 2)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { selection.wrappedValue = profile.id }
                }
            }
        }
    }

    private var aiPage: some View {
        @Bindable var store = settingsStore
        return VStack(alignment: .leading, spacing: 16) {
            Text("KI-Zusammenfassung & Bildbeschreibungen (optional)")
                .appFont(size: 22, weight: .semibold, design: .serif)
                .fixedSize(horizontal: false, vertical: true)
            Text("Für kompakte Hörbücher und Bildbeschreibungen kannst du hier direkt deinen lokalen Server (oMLX, LM Studio) oder einen eigenen OpenAI-kompatiblen Endpunkt verbinden. Zum reinen Vorlesen kannst du diesen Schritt einfach überspringen.")
                .flowFont(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            PillRow(title: "KI-Backend") {
                SegmentedPills(
                    selection: $store.settings.llmProvider,
                    options: LLMProviderID.allCases.map { PillOption(value: $0, label: $0.displayName) },
                    size: .small
                )
            }
            .onChange(of: settingsStore.settings.llmProvider) { _, _ in
                aiStatus = nil
                aiReachable = false
                aiModels = []
            }

            PillRow(title: "Endpunkt-URL") {
                TextField(store.settings.llmProvider.defaultBaseURL, text: activeBaseURLBinding)
                    .textFieldStyle(.flow)
                    .appFont(size: 12, design: .monospaced)
                    .frame(width: 280)
            }

            if store.settings.llmProvider == .custom {
                PillRow(title: "API-Key (optional)", subtitle: customHasKey ? L("Im Schlüsselbund gespeichert") : L("Wird sicher im Schlüsselbund abgelegt")) {
                    HStack(spacing: 8) {
                        SecureField(customHasKey ? "••••••••" : "sk-…", text: $customAPIKeyInput)
                            .textFieldStyle(.flow)
                            .frame(width: 170)
                        Button("Speichern") {
                            try? CustomEndpointKeychain.save(customAPIKeyInput)
                            customAPIKeyInput = ""
                            customHasKey = CustomEndpointKeychain.hasKey
                        }
                        .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                        .disabled(customAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }

            HStack(spacing: 12) {
                Button {
                    Task { await checkAIAndLoadModels() }
                } label: {
                    if aiTesting {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Prüfe Verbindung …") }
                    } else {
                        Label("Verbindung prüfen & Modelle laden", systemImage: "antenna.radiowaves.left.and.right")
                    }
                }
                .buttonStyle(.flowSecondary)
                .disabled(aiTesting)

                if let aiStatus {
                    StatusBadge(
                        text: aiStatus,
                        systemImage: aiReachable ? "checkmark.circle.fill" : "xmark.circle",
                        tint: aiReachable ? .green : .secondary
                    )
                }
            }

            if !aiModels.isEmpty {
                PillRow(title: "Standardmodell", subtitle: "Für Zusammenfassungen und Bildbeschreibungen.") {
                    PillPicker(
                        selection: activeModelBinding,
                        options: aiModels.map { PillOption(value: $0, label: $0, verbatim: true) }
                    )
                }
            } else if !store.settings.activeLLMModel.isEmpty {
                PillRow(title: "Standardmodell") {
                    TextField("Modell-ID", text: activeModelBinding)
                        .textFieldStyle(.flow)
                        .frame(width: 240)
                }
            }

            if store.settings.llmProvider == .omlx {
                PillRow(title: "oMLX automatisch starten & freigeben", subtitle: "Startet oMLX bei Bedarf und gibt RAM nach der KI-Phase vor dem Vorlesen frei.") {
                    PillToggle(isOn: Binding(
                        get: { store.settings.autoStartOMLX && store.settings.autoUnloadOMLXAfterPass },
                        set: { enabled in
                            store.settings.autoStartOMLX = enabled
                            store.settings.autoUnloadOMLXAfterPass = enabled
                        }
                    ))
                }
            } else if store.settings.llmProvider == .lmStudio {
                PillRow(title: "LM Studio automatisch starten & freigeben", subtitle: "Startet LM Studio bei Bedarf und gibt RAM nach der KI-Phase frei.") {
                    PillToggle(isOn: Binding(
                        get: { store.settings.autoStartLMStudio && store.settings.autoUnloadLMStudioAfterPass },
                        set: { enabled in
                            store.settings.autoStartLMStudio = enabled
                            store.settings.autoUnloadLMStudioAfterPass = enabled
                        }
                    ))
                }
            }
        }
    }

    private var donePage: some View {
        let deProfile = VoiceCatalog.profile(for: settingsStore.settings.defaultVoiceDE)
        let enProfile = VoiceCatalog.profile(for: settingsStore.settings.defaultVoiceEN)
        return VStack(spacing: 18) {
            Spacer(minLength: 16)
            Image(systemName: "books.vertical.fill")
                .appFont(size: 56)
                .foregroundStyle(.tint)
            Text("Dein Regal ist bereit.")
                .appFont(size: 28, weight: .semibold, design: .serif)
            Text("Zieh einfach ein PDF, EPUB oder einen ganzen Ordner ins Fenster. Alle weiteren Engines, eigenen Stimmklone und KI-Profile findest du jederzeit in den Einstellungen.")
                .flowFont(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 540)

            VStack(alignment: .leading, spacing: 8) {
                summaryLine(label: L("Standardstimme Deutsch"), value: deProfile.map { "\($0.displayName) (\($0.id.engine.shortName))" } ?? settingsStore.settings.defaultVoiceDE.voice)
                summaryLine(label: L("Standardstimme Englisch"), value: enProfile.map { "\($0.displayName) (\($0.id.engine.shortName))" } ?? settingsStore.settings.defaultVoiceEN.voice)
                summaryLine(
                    label: L("Lokale KI"),
                    value: aiReachable && !settingsStore.settings.activeLLMModel.isEmpty
                        ? "\(settingsStore.settings.llmProvider.displayName) · \(settingsStore.settings.activeLLMModel)"
                        : L("Später in den Einstellungen konfigurierbar")
                )
            }
            .padding(16)
            .frame(maxWidth: 500, alignment: .leading)
            .flowSurface(cornerRadius: Theme.Radius.row)
        }
        .frame(maxWidth: .infinity)
    }

    private func summaryLine(label: String, value: String) -> some View {
        HStack {
            Text(label).flowFont(.caption, weight: .semibold).foregroundStyle(.secondary)
            Spacer()
            Text(value).flowFont(.callout, weight: .medium).lineLimit(1)
        }
    }

    // MARK: Bindings & Actions

    private var activeBaseURLBinding: Binding<String> {
        Binding(
            get: { settingsStore.settings.activeLLMBaseURL },
            set: {
                switch settingsStore.settings.llmProvider {
                case .omlx: settingsStore.settings.omlxBaseURL = $0
                case .lmStudio: settingsStore.settings.llmBaseURL = $0
                case .custom: settingsStore.settings.customLLMBaseURL = $0
                }
            }
        )
    }

    private var activeModelBinding: Binding<String> {
        Binding(
            get: { settingsStore.settings.activeLLMModel },
            set: { settingsStore.settings.activeLLMModel = $0 }
        )
    }

    private func checkRequirements() async {
        let settings = settingsStore.settings
        let result = await Task.detached(priority: .userInitiated) { () -> (Bool, Bool) in
            let ffmpeg: Bool = { if case .ok = DependencyChecker.checkFFmpeg(settings: settings).state { return true } else { return false } }()
            let python: Bool = { if case .ok = DependencyChecker.checkPython().state { return true } else { return false } }()
            return (ffmpeg, python)
        }.value
        ffmpegOK = result.0
        pythonOK = result.1
    }

    private func autoInstallFFmpegOnly() async {
        isAutoInstalling = true
        autoInstallError = nil
        autoInstallStatus = L("Lade ffmpeg herunter …")
        autoInstallProgress = 0.08
        defer { isAutoInstalling = false }
        do {
            try await RuntimeInstaller.shared.installFFmpeg { prog in
                Task { @MainActor in
                    autoInstallProgress = min(1.0, prog.fractionCompleted * 3.0)
                    autoInstallStatus = prog.statusMessage
                }
            }
            await checkRequirements()
        } catch {
            autoInstallError = error.localizedDescription
            autoInstallStatus = String(format: L("Fehler: %@"), error.localizedDescription)
        }
    }

    private func autoInstallRuntime() async {
        isAutoInstalling = true
        autoInstallError = nil
        autoInstallStatus = L("Starte Einrichtung der eigenständigen Laufzeit …")
        autoInstallProgress = 0.05
        defer { isAutoInstalling = false }
        do {
            try await RuntimeInstaller.shared.installAll { prog in
                Task { @MainActor in
                    autoInstallProgress = prog.fractionCompleted
                    autoInstallStatus = prog.statusMessage
                }
            }
            await checkRequirements()
        } catch {
            autoInstallError = error.localizedDescription
            autoInstallStatus = String(format: L("Fehler: %@"), error.localizedDescription)
        }
    }

    private func installSelectedStarter() async {
        isInstalling = true
        installError = nil
        installLog = []
        defer { isInstalling = false }
        do {
            switch selectedStarter {
            case .supertonicCoreML:
                try await SupertonicCoreMLRuntime.shared.install { line in
                    Task { @MainActor in installLog.append(line) }
                }
                supertonicReady = SupertonicCoreMLRuntime.shared.isInstalled
                if supertonicReady {
                    settingsStore.settings.defaultVoiceDE = VoiceID(engine: .supertonic3, voice: "M1")
                    settingsStore.settings.defaultVoiceEN = VoiceID(engine: .supertonic3, voice: "en/F1")
                    NotificationCenter.default.post(name: .engineInventoryChanged, object: nil)
                }
            case .kokoro:
                if !BridgeEnvironmentManager.shared.isEnvironmentReady() {
                    try await BridgeEnvironmentManager.shared.runSetup { line in
                        Task { @MainActor in installLog.append(line) }
                    }
                }
                kokoroReady = BridgeEnvironmentManager.shared.isEnvironmentReady()
                if installGerman {
                    for voice in ["martin", "victoria"] where !GermanKokoroEnvironmentManager.shared.isVoiceReady(voice) {
                        installLog.append("— \(voice.capitalized) —")
                        try await GermanKokoroEnvironmentManager.shared.install(voice) { line in
                            Task { @MainActor in installLog.append(line) }
                        }
                    }
                    germanReady = GermanKokoroEnvironmentManager.shared.isVoiceReady("martin")
                    if germanReady {
                        settingsStore.settings.defaultVoiceDE = VoiceID(engine: .kokoroGerman, voice: "martin")
                    }
                }
                if kokoroReady {
                    settingsStore.settings.defaultVoiceEN = VoiceID(engine: .kokoro, voice: "af_heart")
                    NotificationCenter.default.post(name: .engineInventoryChanged, object: nil)
                }
            case .appleSystem:
                applyAppleSystemDefaultsIfNeeded()
            }
        } catch {
            installError = error.localizedDescription
        }
    }

    private func applyAppleSystemDefaultsIfNeeded() {
        if !hasReadyNeuralEngine {
            if let de = VoiceCatalog.appleSystemVoices.first(where: { $0.languageCode.hasPrefix("de") }) {
                settingsStore.settings.defaultVoiceDE = de.id
            }
            if let en = VoiceCatalog.appleSystemVoices.first(where: { $0.languageCode.hasPrefix("en") }) {
                settingsStore.settings.defaultVoiceEN = en.id
            }
        }
    }

    private func checkAIAndLoadModels() async {
        aiTesting = true
        aiStatus = nil
        let client = LLMClient(settings: settingsStore.settings)
        defer { aiTesting = false }
        do {
            let models = try await client.listModels().map(\.id).sorted()
            aiModels = models
            aiReachable = true
            if settingsStore.settings.activeLLMModel.isEmpty,
               let preferred = LLMClient.preferredModel(from: models, hint: settingsStore.settings.llmModel) {
                settingsStore.settings.activeLLMModel = preferred
            }
            aiStatus = String(format: L("Erreichbar (%d Modell(e))"), models.count)
        } catch {
            aiReachable = false
            aiStatus = error.localizedDescription
        }
    }
}
