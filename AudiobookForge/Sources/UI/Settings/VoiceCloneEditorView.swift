import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

/// Creates a custom voice (v5): one calm sheet with three equal paths —
/// record with microphone, import an audio file, or describe a voice in words
/// (VoxCPM2 default / Ming-3.0: generates 3 candidates to audition, then
/// stores the chosen one as a constant reference for cloning).
struct VoiceCloneEditorView: View {
    enum Mode: Equatable {
        case record
        case importedFile(URL)
        case describe
    }

    enum CreationTab: String, CaseIterable, Identifiable {
        case record
        case importFile
        case describe

        var id: String { rawValue }
        var title: String {
            switch self {
            case .record: return L("Aufnehmen")
            case .importFile: return L("Importieren")
            case .describe: return L("Beschreiben")
            }
        }
        var subtitle: String {
            switch self {
            case .record: return L("10–20 s Mikrofon")
            case .importFile: return L("Audiodatei wählen")
            case .describe: return L("Per Text entwerfen")
            }
        }
        var systemImage: String {
            switch self {
            case .record: return "mic.fill"
            case .importFile: return "waveform.badge.plus"
            case .describe: return "wand.and.stars"
            }
        }
    }

    let mode: Mode
    /// Called after the clone was saved (gallery refreshes its list).
    var onSaved: (VoiceClone) -> Void

    @Environment(SettingsStore.self) private var settingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var activeTab: CreationTab = .record
    @State private var name = ""
    @State private var refText = ""
    @State private var languageCode = "de"
    /// nil = follow the global preferredCloneEngine fallback.
    @State private var preferredEngine: TTSEngineID? = nil

    // Record / Import state
    @State private var isRecording = false
    @State private var playingURL: URL?
    @State private var recordingURL: URL?
    @State private var importedURL: URL?
    @State private var showingFileImporter = false
    @State private var recorder: AVAudioRecorder?
    @State private var player: AVAudioPlayer?
    @State private var errorMessage: String?
    @State private var secondsRecorded: TimeInterval = 0
    @State private var meterTimer: Timer?

    // Voice Design state (v5)
    @State private var voiceDescription = ""
    @State private var designEngine: TTSEngineID = .voxCPM2
    @State private var designCandidates: [URL] = []
    @State private var selectedCandidateIndex: Int? = nil
    @State private var isGeneratingCandidates = false
    @State private var designStatusMessage = ""
    @State private var designTempDir: URL?
    @State private var designEngineReady: [TTSEngineID: Bool] = [:]

    private let suggestedText = "Willkommen bei meinem Hörbuch. Diese Aufnahme dient als Vorlage für meine eigene Stimme. Ich lese hierfür einen kurzen, gleichmäßig gesprochenen Satz vor."

    private let designExamples: [(label: String, prompt: String)] = [
        ("Ruhiger Erzähler", "Ein ruhiger, warmer Erzähler mittleren Alters mit tiefer, klarer Aussprache."),
        ("Klare Sprecherin", "Eine freundliche, klare weibliche Stimme, Ende 30, angenehm und sachlich."),
        ("Lebendiger Vorleser", "Eine ausdrucksstarke, lebendige männliche Stimme mit warmem Klang für Romane."),
    ]

    nonisolated private static let designEngines: [TTSEngineID] = [.voxCPM2, .ming3]

    private var designLanguages: [String] {
        MLXAudioModels.spec(for: designEngine)?.languages ?? ["de", "en"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tonstudio")
                    .flowFont(.caption, weight: .semibold)
                    .foregroundStyle(.tint)
                    .textCase(.uppercase)
                    .tracking(1.1)
                Text("Eigene Stimme hinzufügen")
                    .appFont(size: 26, weight: .semibold, design: .serif)
            }
            .padding(.horizontal, 26)
            .padding(.top, 22)

            // Three equal source cards
            HStack(spacing: 10) {
                ForEach(CreationTab.allCases) { tab in
                    sourceTabCard(tab)
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch activeTab {
                    case .record:
                        recordContent
                    case .importFile:
                        importContent
                    case .describe:
                        describeContent
                    }

                    commonDetailsSection

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .flowFont(.callout)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 16)
            }
            .scrollIndicators(.never)

            HStack {
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .buttonStyle(.flowSubtle)
                Spacer()
                Button(activeTab == .describe ? L("Diese Stimme behalten") : L("Stimme anlegen")) { save() }
                    .buttonStyle(FlowButtonStyle(variant: .prominent, size: .large))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 16)
        }
        .resizableSheet(preferred: CGSize(width: 640, height: 730), floor: CGSize(width: 520, height: 520))
        .background { PaperPage() }
        .navigationTitle("Eigene Stimme")
        .fileImporter(isPresented: $showingFileImporter, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result {
                importedURL = url
                if name.isEmpty {
                    name = url.deletingPathExtension().lastPathComponent
                }
            }
        }
        .onAppear {
            switch mode {
            case .record: activeTab = .record
            case .importedFile(let url):
                activeTab = .importFile
                importedURL = url
                if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
            case .describe: activeTab = .describe
            }
            refreshDesignAvailability()
        }
        .onChange(of: designEngine) { _, _ in
            if !designLanguages.contains(languageCode) {
                languageCode = designLanguages.first ?? "de"
            }
        }
        .onDisappear {
            meterTimer?.invalidate()
            recorder?.stop()
            player?.stop()
            if let dir = designTempDir { try? FileManager.default.removeItem(at: dir) }
        }
    }

    // MARK: - Source cards

    private func sourceTabCard(_ tab: CreationTab) -> some View {
        let isSelected = activeTab == tab
        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                stopPlayback()
                activeTab = tab
                errorMessage = nil
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: tab.systemImage)
                        .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    Text(tab.title)
                        .flowFont(.callout, weight: .semibold)
                }
                Text(tab.subtitle)
                    .flowFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .flowSurface(cornerRadius: Theme.Radius.row)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                        .strokeBorder(.tint, lineWidth: 1.8)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Record tab

    private var recordContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 18) {
                    Button {
                        if recordingURL != nil && !isRecording { startRecording() } else { isRecording ? stopRecording() : startRecording() }
                    } label: {
                        ZStack {
                            Circle().fill(Color.red.opacity(isRecording ? 0.9 : 0.85))
                            if isRecording {
                                RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 18, height: 18)
                            } else {
                                Circle().fill(.white.opacity(0.9)).frame(width: 18, height: 18)
                            }
                        }
                        .frame(width: 56, height: 56)
                        .shadow(color: .red.opacity(0.35), radius: 10, y: 4)
                    }
                    .buttonStyle(PressableStyle())
                    .help(isRecording ? L("Aufnahme stoppen") : L("Aufnahme starten"))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(isRecording ? "Aufnahme läuft …" : (recordingURL == nil ? "Bereit zur Aufnahme" : "Aufnahme vorhanden"))
                            .flowFont(.headline)
                        Text(String(format: "%.0f s", secondsRecorded))
                            .appFont(size: 22, weight: .semibold, design: .rounded)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let url = recordingURL, !isRecording {
                        Button {
                            togglePlayback(url)
                        } label: {
                            Label(playingURL == url ? "Stoppen" : "Anhören", systemImage: playingURL == url ? "stop.fill" : "play.fill")
                        }
                        .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                    }
                }
                Text("10–20 Sekunden gleichmäßiges Sprechen EINER Stimme in ruhiger Umgebung. Längere Aufnahmen werden auf ~10 Sekunden gekürzt.")
                    .flowFont(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .flowSurface(cornerRadius: Theme.Radius.card)

            transcriptCard(showSuggestion: true)
        }
    }

    // MARK: - Import tab

    private var importContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    if let url = importedURL {
                        Label(url.lastPathComponent, systemImage: "waveform")
                            .flowFont(.body, weight: .semibold)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button { togglePlayback(url) } label: {
                            Label(playingURL == url ? "Stoppen" : "Anhören", systemImage: playingURL == url ? "stop.fill" : "play.fill")
                        }
                        .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                        Button("Andere Datei …") { showingFileImporter = true }
                            .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                    } else {
                        Button { showingFileImporter = true } label: {
                            Label("Audiodatei auswählen …", systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.flowProminent)
                        Spacer()
                    }
                }
                Text("Die Datei (WAV, M4A, MP3 …) wird kopiert — das Original bleibt unverändert. Ideal sind 10–20 Sekunden saubere Sprache ohne Hintergrundgeräusche.")
                    .flowFont(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .flowSurface(cornerRadius: Theme.Radius.card)

            transcriptCard(showSuggestion: false)
        }
    }

    private func transcriptCard(showSuggestion: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Wortlaut der Aufnahme (erhöht die Klangtreue deutlich — Pflicht für Reverb, VoxCPM2 und Ming)")
                .flowFont(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $refText)
                .appFont(size: 13, design: .serif)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 72)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            if showSuggestion && refText.isEmpty {
                Button("Vorschlagstext übernehmen") { refText = suggestedText }
                    .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
            }
        }
        .padding(14)
        .flowSurface(cornerRadius: Theme.Radius.row)
    }

    // MARK: - Describe tab (Voice Design)

    private var describeContent: some View {
        let ready = designEngineReady[designEngine] ?? false
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("Entwurfs-Engine").flowFont(.callout, weight: .medium)
                    Spacer()
                    SegmentedPills(selection: $designEngine, options: Self.designEngines.map {
                        PillOption(value: $0, label: "\($0.shortName) · \($0.shortLicense)", verbatim: true)
                    }, size: .small)
                }
                Text("Die Stimme wird einmal nach deiner Beschreibung entworfen. Der gewählte Vorschlag dient danach als feste Vorlage beim Klonen — so bleibt der Sprecher über das ganze Hörbuch konstant.")
                    .flowFont(.caption)
                    .foregroundStyle(.secondary)

                TextEditor(text: $voiceDescription)
                    .appFont(size: 13, design: .serif)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 70)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                    .overlay(alignment: .topLeading) {
                        if voiceDescription.isEmpty {
                            Text("z. B. „Ein ruhiger, warmer Erzähler mittleren Alters mit klarer Aussprache“")
                                .flowFont(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(12)
                                .allowsHitTesting(false)
                        }
                    }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(designExamples, id: \.label) { example in
                            Button(L(example.label)) { voiceDescription = example.prompt }
                                .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                        }
                    }
                }

                HStack(spacing: 10) {
                    Button { generateCandidates() } label: {
                        if isGeneratingCandidates {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(designStatusMessage.isEmpty ? L("Erzeuge 3 Vorschläge …") : designStatusMessage)
                            }
                        } else {
                            Label(designCandidates.isEmpty ? L("3 Vorschläge erzeugen") : L("Neue 3 Vorschläge"), systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(.flowProminent)
                    .disabled(isGeneratingCandidates || voiceDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !ready)

                    if !ready {
                        StatusBadge(text: String(format: L("%@ noch nicht geladen (Engines & Downloads)"), designEngine.shortName),
                                    systemImage: "arrow.down.circle", tint: .orange)
                    }
                }
            }
            .padding(16)
            .flowSurface(cornerRadius: Theme.Radius.card)

            if !designCandidates.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Vorschläge anhören & auswählen")
                        .flowFont(.caption, weight: .semibold)
                        .foregroundStyle(.tint)
                        .textCase(.uppercase)
                        .tracking(1.0)
                    HStack(spacing: 10) {
                        ForEach(Array(designCandidates.enumerated()), id: \.offset) { index, url in
                            candidateCard(index: index, url: url)
                        }
                    }
                }
            }
        }
    }

    private func candidateCard(index: Int, url: URL) -> some View {
        let selected = selectedCandidateIndex == index
        let isPlaying = playingURL == url
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(format: L("Vorschlag %d"), index + 1))
                    .flowFont(.callout, weight: .semibold)
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.tint)
                }
            }
            Button {
                togglePlayback(url)
            } label: {
                Label(isPlaying ? L("Stoppen") : L("Abspielen"), systemImage: isPlaying ? "stop.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .flowSurface(cornerRadius: Theme.Radius.row)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                    .strokeBorder(.tint, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { selectedCandidateIndex = index }
    }

    // MARK: - Common metadata section

    private var commonDetailsSection: some View {
        let globalFallback = settingsStore.settings.preferredCloneEngine
        return PillSection("Einstellungen") {
            PillRow(title: "Name") {
                TextField("Name (z. B. „Meine Stimme“)", text: $name)
                    .textFieldStyle(.flow)
                    .frame(width: 240)
            }
            PillRow(title: "Sprache") {
                let langs = activeTab == .describe ? designLanguages : VoiceCatalog.galleryLanguages
                SegmentedPills(selection: $languageCode, options: langs.map {
                    PillOption(value: $0, label: languageDisplayName($0), shortLabel: $0.uppercased(), verbatim: true)
                }, size: .small)
            }
            PillRow(
                title: "Vorlese-Engine",
                subtitle: preferredEngine == nil
                    ? String(format: L("Folgt der globalen Standard-Engine (%@)"), globalFallback.cloneLabel)
                    : preferredEngine?.license
            ) {
                CloneEnginePillPicker(selection: $preferredEngine, fallback: globalFallback)
            }
        }
    }

    // MARK: - Validation & actions

    private var canSave: Bool {
        switch activeTab {
        case .record: return recordingURL != nil && !isRecording
        case .importFile: return importedURL != nil
        case .describe:
            guard let index = selectedCandidateIndex, designCandidates.indices.contains(index) else { return false }
            return !isGeneratingCandidates
        }
    }

    private func refreshDesignAvailability() {
        Task.detached(priority: .userInitiated) {
            var map: [TTSEngineID: Bool] = [:]
            for engine in Self.designEngines {
                map[engine] = MLXAudioModels.spec(for: engine).map { MLXModelStore.shared.isReady($0) } ?? false
            }
            await MainActor.run { designEngineReady = map }
        }
    }

    private func generateCandidates() {
        let prompt = voiceDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        stopPlayback()
        errorMessage = nil
        isGeneratingCandidates = true
        designStatusMessage = L("Starte Modell …")
        designCandidates = []
        selectedCandidateIndex = nil
        let engineID = designEngine
        let lang = languageCode
        let settings = settingsStore.settings
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("AudiobookForge-design-\(UUID().uuidString)", isDirectory: true)
        if let old = designTempDir { try? FileManager.default.removeItem(at: old) }
        designTempDir = tempDir

        Task {
            do {
                let engine = MLXAudioEngine(id: engineID, settings: settings)
                let files = try await engine.designCandidates(description: prompt, language: lang, count: 3, into: tempDir) { line in
                    Task { @MainActor in
                        if line.hasPrefix("CANDIDATE ") {
                            let done = designCandidates.count + 1
                            designStatusMessage = String(format: L("Vorschlag %d/3 fertig …"), min(done, 3))
                        }
                    }
                }
                await MainActor.run {
                    designCandidates = files
                    selectedCandidateIndex = files.isEmpty ? nil : 0
                    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        name = String(prompt.prefix(32))
                    }
                    isGeneratingCandidates = false
                    designStatusMessage = ""
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isGeneratingCandidates = false
                    designStatusMessage = ""
                }
            }
        }
    }

    private func startRecording() {
        errorMessage = nil
        stopPlayback()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudiobookForge-clone-\(UUID().uuidString).wav")
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 24000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
            ]
            let newRecorder = try AVAudioRecorder(url: url, settings: settings)
            newRecorder.record()
            recorder = newRecorder
            recordingURL = url
            isRecording = true
            secondsRecorded = 0
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
                secondsRecorded = recorder?.currentTime ?? 0
            }
        } catch {
            errorMessage = "Mikrofon nicht verfügbar: \(error.localizedDescription)"
        }
    }

    private func stopRecording() {
        recorder?.stop()
        recorder = nil
        isRecording = false
        meterTimer?.invalidate()
    }

    private func togglePlayback(_ url: URL) {
        if playingURL == url {
            stopPlayback()
            return
        }
        stopPlayback()
        do {
            let newPlayer = try AVAudioPlayer(contentsOf: url)
            newPlayer.play()
            player = newPlayer
            playingURL = url
            let playedURL = url
            DispatchQueue.main.asyncAfter(deadline: .now() + newPlayer.duration + 0.2) {
                if playingURL == playedURL { playingURL = nil }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func stopPlayback() {
        player?.stop()
        player = nil
        playingURL = nil
    }

    /// Normalizes a reference recording to clean -18 LUFS / -1.5 dBTP mono 24 kHz WAV
    /// (with de-click & subsonic filter) so quiet mic recordings clone cleanly and
    /// match gallery playback volume. Falls back to `sourceURL` if ffmpeg is unavailable.
    private func masterReferenceIfPossible(_ sourceURL: URL) async -> (url: URL, temporary: Bool) {
        guard let ffmpeg = await FFmpegLocator.resolveAsync(settings: settingsStore.settings) else {
            return (sourceURL, false)
        }
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent("abf-ref-stage-\(UUID().uuidString).flac")
        let mastered = fm.temporaryDirectory.appendingPathComponent("abf-ref-master-\(UUID().uuidString).wav")
        defer { try? fm.removeItem(at: stage) }
        do {
            try await FFmpegRunner.run(executable: ffmpeg, arguments: [
                "-y", "-hide_banner", "-loglevel", "error", "-i", sourceURL.path,
                "-ac", "1", "-ar", "24000",
                // Microphone recordings keep adeclick (mouth clicks); one
                // short file, so its speed does not matter here.
                "-af", "adeclick," + AudioPolish.enhancementFilter,
                "-c:a", "flac", stage.path,
            ])
            let loudness = try await AudioPolish.measureLoudness(of: stage, ffmpeg: ffmpeg)
            let gain = AudioPolish.calmGain(measuredLUFS: loudness.integratedLUFS, targetLUFS: -18.0)
            try await FFmpegRunner.run(executable: ffmpeg, arguments: [
                "-y", "-hide_banner", "-loglevel", "error", "-i", stage.path,
                "-af", AudioPolish.calmFilter(gainDB: gain, truePeakDB: -1.5),
                "-ac", "1", "-ar", "24000", "-c:a", "pcm_s16le", mastered.path,
            ])
            return (mastered, true)
        } catch {
            try? fm.removeItem(at: mastered)
            return (sourceURL, false)
        }
    }

    private func save() {
        Task { @MainActor in
            do {
                let clone: VoiceClone
                switch activeTab {
                case .record:
                    guard let url = recordingURL else {
                        errorMessage = L("Keine Aufnahme vorhanden.")
                        return
                    }
                    let prepared = await masterReferenceIfPossible(url)
                    defer { if prepared.temporary { try? FileManager.default.removeItem(at: prepared.url) } }
                    clone = try VoiceCloneStore.shared.add(
                        name: name,
                        refText: refText,
                        languageCode: languageCode,
                        audioURL: prepared.url,
                        preferredEngine: preferredEngine,
                        origin: .recorded
                    )
                case .importFile:
                    guard let url = importedURL else {
                        errorMessage = L("Keine Audiodatei ausgewählt.")
                        return
                    }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let prepared = await masterReferenceIfPossible(url)
                    defer { if prepared.temporary { try? FileManager.default.removeItem(at: prepared.url) } }
                    clone = try VoiceCloneStore.shared.add(
                        name: name,
                        refText: refText,
                        languageCode: languageCode,
                        audioURL: prepared.url,
                        preferredEngine: preferredEngine,
                        origin: .imported
                    )
                case .describe:
                    guard let index = selectedCandidateIndex, designCandidates.indices.contains(index) else {
                        errorMessage = L("Bitte zuerst einen Vorschlag auswählen.")
                        return
                    }
                    let sampleURL = designCandidates[index]
                    let prepared = await masterReferenceIfPossible(sampleURL)
                    defer { if prepared.temporary { try? FileManager.default.removeItem(at: prepared.url) } }
                    let refSentence = MLXAudioEngine.designSentence(language: languageCode)
                    clone = try VoiceCloneStore.shared.add(
                        name: name,
                        refText: refSentence,
                        languageCode: languageCode,
                        audioURL: prepared.url,
                        voiceDescription: voiceDescription,
                        designedWith: designEngine,
                        preferredEngine: preferredEngine ?? designEngine,
                        origin: .designed
                    )
                }
                onSaved(clone)
                dismiss()
            } catch {
                errorMessage = "Speichern fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }
}
