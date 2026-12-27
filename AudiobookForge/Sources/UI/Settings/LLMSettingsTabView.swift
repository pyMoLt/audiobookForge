import SwiftUI

struct LLMSettingsTabView: View {
    enum SubTab: String, CaseIterable, Identifiable {
        case general
        case profiles
        case prompts

        var id: String { rawValue }
        var label: String {
            switch self {
            case .general: return L("Allgemein")
            case .profiles: return L("Modell-Profile")
            case .prompts: return L("Vorlagen")
            }
        }
        var systemImage: String {
            switch self {
            case .general: return "sparkles"
            case .profiles: return "cpu"
            case .prompts: return "text.quote"
            }
        }
    }

    @Environment(SettingsStore.self) private var settingsStore
    @State private var activeSubTab: SubTab = .general
    @State private var testResult: TestResult?
    @State private var isTesting = false
    @State private var availableModels: [String] = []
    @State private var modelInfos: [LLMModelInfo] = []
    @State private var serverPreset: LLMServerPreset?
    @State private var customAPIKeyInput = ""
    @State private var customHasKey = CustomEndpointKeychain.hasKey
    @State private var customKeyError: String?
    @State private var expandedProfileID: UUID?
    @State private var dismissedRecommendationForModel: String?

    private enum TestResult {
        case success(String)
        case failure(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                SegmentedPills(
                    selection: $activeSubTab,
                    options: SubTab.allCases.map { PillOption(value: $0, label: $0.label, systemImage: $0.systemImage, verbatim: true) }
                )
                Spacer()
                if activeSubTab == .general, let activeProfile = settingsStore.settings.activeModelProfile {
                    Button {
                        expandedProfileID = activeProfile.id
                        activeSubTab = .profiles
                    } label: {
                        StatusBadge(text: String(format: L("Profil: %@"), activeProfile.name), systemImage: "slider.horizontal.3", tint: .accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }

            switch activeSubTab {
            case .general:
                generalTab
            case .profiles:
                modelProfilesTab
            case .prompts:
                PillSection("Prompt-Vorlagen", footer: "Steuern Stil, Aufbau und Detailtiefe der KI-Zusammenfassung je Dokumenttyp.") {
                    PromptsSettingsTabView()
                }
            }
        }
        .onAppear {
            customHasKey = CustomEndpointKeychain.hasKey
            refreshPreset()
        }
        .onChange(of: settingsStore.settings.llmProvider) { _, _ in
            availableModels = []
            modelInfos = []
            testResult = nil
            customHasKey = CustomEndpointKeychain.hasKey
            refreshPreset()
            if settingsStore.settings.llmProvider != .custom {
                testConnection()
            }
        }
        .onChange(of: settingsStore.settings.activeLLMModel) { _, _ in
            refreshPreset()
            dismissedRecommendationForModel = nil
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: DebugAutomation.navigate)) { note in
            let info = note.userInfo as? [String: String] ?? [:]
            if let sub = info["aiTab"], let tab = SubTab(rawValue: sub) { activeSubTab = tab }
            if info["expandFirstProfile"] == "1" {
                expandedProfileID = settingsStore.settings.llmModelProfiles.first?.id
            }
        }
        #endif
    }

    // MARK: - General tab (primary controls up top, rest in Erweitert)

    @ViewBuilder
    private var generalTab: some View {
        @Bindable var store = settingsStore
        VStack(alignment: .leading, spacing: 24) {
            PillSection("Sprachmodell", footer: "Für Zusammenfassungen und Bildbeschreibungen. Unterstützt LM Studio, oMLX sowie beliebige OpenAI-kompatible Endpunkte (/v1/models und /v1/chat/completions).") {
                PillRow(title: "Backend") {
                    SegmentedPills(selection: $store.settings.llmProvider,
                                   options: LLMProviderID.allCases.map { PillOption(value: $0, label: $0.displayName, verbatim: true) })
                }
                PillRow(title: "Server", subtitle: String(localized: "Basis-URL — Standard: \(settingsStore.settings.llmProvider.defaultBaseURL)")) {
                    HStack(spacing: 8) {
                        TextField(settingsStore.settings.llmProvider.defaultBaseURL, text: activeBaseURLBinding)
                            .textFieldStyle(.flow)
                            .frame(width: 230)
                        Button("Standard") {
                            activeBaseURLBinding.wrappedValue = settingsStore.settings.llmProvider.defaultBaseURL
                            testConnection()
                        }
                        .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                    }
                }
                if settingsStore.settings.llmProvider == .custom {
                    PillRow(
                        title: "API-Key",
                        subtitle: customKeyError ?? (customHasKey ? L("Sicher im Schlüsselbund gespeichert") : L("Optional — wird im Schlüsselbund gespeichert"))
                    ) {
                        HStack(spacing: 8) {
                            SecureField(customHasKey ? L("Neuen Key eingeben …") : "sk-…", text: $customAPIKeyInput)
                                .textFieldStyle(.flow)
                                .frame(width: 185)
                            Button("Speichern") { saveCustomAPIKey() }
                                .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                                .disabled(customAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            if customHasKey {
                                Button("Löschen") { deleteCustomAPIKey() }
                                    .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                            }
                        }
                    }
                } else {
                    PillRow(title: "API-Key", subtitle: "Optional") {
                        SecureField("—", text: activeAPIKeyBinding)
                            .textFieldStyle(.flow)
                            .frame(width: 230)
                    }
                }
                PillRow(title: "Modell", subtitle: selectedModelInfo?.contextWindow.map { String(format: L("Kontextfenster: %d Tokens"), $0) } ?? L("Frei eintippbar oder über „Verbinden & Modelle abrufen“ wählen")) {
                    HStack(spacing: 8) {
                        TextField("Modell-ID", text: activeModelBinding)
                            .textFieldStyle(.flow)
                            .frame(width: availableModels.isEmpty ? 230 : 175)
                        if !availableModels.isEmpty {
                            PillPicker(selection: activeModelBinding, options: modelOptions, minWidth: 150)
                        }
                    }
                }
                if settingsStore.settings.visionEndpointMode == .sameAsLLM {
                    PillRow(title: "Vision-Modell", subtitle: L("Optional — leer nutzt das Hauptmodell")) {
                        HStack(spacing: 8) {
                            TextField(L("Wie Hauptmodell"), text: activeVisionModelBinding)
                                .textFieldStyle(.flow)
                                .frame(width: availableModels.isEmpty ? 230 : 175)
                            if !availableModels.isEmpty {
                                PillPicker(selection: activeVisionModelBinding, options: visionModelOptions, minWidth: 150)
                            }
                        }
                    }
                } else {
                    PillRow(
                        title: "Vision-Modell",
                        subtitle: String(format: L("Eigener Endpunkt aktiv (%@)"), settingsStore.settings.visionProvider.displayName)
                    ) {
                        Button(L("In Bilder öffnen")) {
                            NotificationCenter.default.post(name: .openSettingsPane, object: SettingsPane.images.rawValue)
                        }
                        .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                    }
                }
                HStack(spacing: 12) {
                    Button {
                        testConnection()
                    } label: {
                        if isTesting {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Verbinden & Modelle abrufen", systemImage: "bolt.horizontal.circle")
                        }
                    }
                    .buttonStyle(.flowProminent)
                    .fixedSize()
                    .disabled(isTesting)
                    if case .success(let message) = testResult {
                        StatusBadge(text: message, systemImage: "checkmark.circle.fill", tint: .green)
                    }
                }
                .padding(.horizontal, 6)
                // Below the button and in as many lines as it needs: a badge never breaks and would squeeze the button.
                if case .failure(let message) = testResult {
                    Label(message, systemImage: "xmark.circle.fill")
                        .flowFont(.caption, weight: .semibold)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6)
                }

                schemaBanner
            }

            PillSection(
                settingsStore.settings.activeModelProfile != nil ? "Aktive Parameter (Modell-Profil)" : "Globale Haupt-Parameter",
                footer: settingsStore.settings.activeModelProfile != nil
                    ? "Dieses Modell nutzt ein gespeichertes Modell-Profil. Änderungen gelten für alle Modelle dieses Namensschemas."
                    : "Gelten für alle Modelle ohne eigenes Modell-Profil. Weitere Parameter liegen unter „Erweitert“."
            ) {
                PillRow(title: "Thinking (Reasoning)", subtitle: "Für Zusammenfassungen ist „Aus“ (No-Think) meist schneller und stabiler.") {
                    SegmentedPills(selection: generationBinding(\.thinkingMode),
                                   options: LLMThinkingMode.allCases.map { PillOption(value: $0, label: $0.displayName) }, size: .small)
                }
                OptionalDoubleRow(title: "Temperatur", value: generationBinding(\.temperature), serverValue: serverPreset?.temperature, range: 0...2, step: 0.05)
                PillRow(title: "Übergangskontext zwischen Aufrufen", subtitle: "Gibt dem Modell das Ende des vorherigen Abschnitts mit.") {
                    PillToggle(isOn: $store.settings.aiChapterContinuityEnabled)
                }
                PillRow(title: "Zusammenfassungs-Budget", subtitle: "Zeichen pro KI-Aufruf (Typ „Allgemein“).") {
                    PillStepper(value: $store.settings.summarizationChunkCharacterBudget, range: 10000...150000, step: 5000)
                }
            }

            AdvancedSection(
                "Erweitert",
                subtitle: "Thinking-Details (preserve_thinking, Reasoning-Tiefe), Sampling, Timeouts, KI-Gliederung & lokale Server",
                systemImage: "slider.horizontal.3"
            ) {
                PillSection("Thinking & Chat-Template", footer: thinkingExplanation) {
                    preserveThinkingRow(binding: generationBinding(\.preserveThinking))
                    if settingsStore.settings.activeGenerationOptions.thinkingMode != .off {
                        if settingsStore.settings.activeGenerationOptions.thinkingMode == .on {
                            PillRow(title: "Thinking-Budget", subtitle: "0 = unbegrenzt") {
                                PillStepper(value: generationBinding(\.thinkingBudgetTokens), range: 0...65536, step: 1024, suffix: "Tokens")
                            }
                        }
                        PillRow(title: "Reasoning-Tiefe", subtitle: "Für Qwen 4 / Reasoning-Modelle (reasoning_effort)") {
                            SegmentedPills(selection: generationBinding(\.reasoningEffort), options: [
                                PillOption(value: "", label: "Nicht senden"),
                                PillOption(value: "low", label: "low", verbatim: true),
                                PillOption(value: "medium", label: "medium", verbatim: true),
                                PillOption(value: "high", label: "high", verbatim: true),
                                PillOption(value: "xhigh", label: "xhigh", verbatim: true),
                            ], size: .small)
                        }
                    }
                    CustomChatKwargsEditor(kwargs: generationBinding(\.customChatKwargs))
                }

                PillSection("Sampling (Global / Profil)", footer: "Nicht überschriebene Werte werden nicht gesendet — der Server nutzt sein Modell-Preset. Qwen 3/4 Instruct (No-Think) empfiehlt Temperatur 0.7, Top P 0.80, Top K 20 und Presence Penalty 1.5.") {
                    OptionalDoubleRow(title: "Top P", value: generationBinding(\.topP), serverValue: serverPreset?.topP, range: 0.05...1, step: 0.01)
                    OptionalIntRow(title: "Top K", value: generationBinding(\.topK), serverValue: serverPreset?.topK, range: 1...200, step: 1)
                    OptionalDoubleRow(title: "Min P", value: generationBinding(\.minP), serverValue: serverPreset?.minP, range: 0...1, step: 0.01)
                    OptionalDoubleRow(title: "Presence Penalty", value: generationBinding(\.presencePenalty), serverValue: serverPreset?.presencePenalty, range: 0...2, step: 0.1)
                    OptionalDoubleRow(title: "Repetition Penalty", value: generationBinding(\.repetitionPenalty), serverValue: serverPreset?.repetitionPenalty, range: 1...2, step: 0.01)
                    OptionalIntRow(title: "Seed", value: generationBinding(\.seed), serverValue: nil, range: 1...999_999, step: 1)
                    OptionalIntRow(title: "Max. Ausgabetokens", value: generationBinding(\.maxOutputTokens), serverValue: nil, range: 512...131_072, step: 512, defaultLabel: settingsStore.settings.activeGenerationOptions.usesServerMaxTokens ? "Modell-Standard" : "Automatisch")
                    if settingsStore.settings.activeGenerationOptions.maxOutputTokens == nil {
                        PillRow(title: "Ausgabelänge dem Server überlassen", subtitle: "Lange Zusammenfassungen können dann abgeschnitten werden.") {
                            PillToggle(isOn: generationBinding(\.usesServerMaxTokens))
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button("Preset als Overrides übernehmen") { adoptServerPreset() }
                                .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                                .disabled(serverPreset == nil)
                            Button("Alle auf Modell-Standard") { resetToModelDefaults() }
                                .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                        }
                    }
                    .padding(.top, 4)
                }

                PillSection("KI-Gliederung & Grenzen", footer: "Kontextlimit 0 = vom Server gemeldetes Fenster.") {
                    PillRow(title: "Mindestlänge KI-Kapitel") {
                        PillStepper(value: $store.settings.minAIChapterCharacters, range: 0...12000, step: 100, suffix: "Zeichen")
                    }
                    PillRow(title: "Maximale KI-Kapitellänge", subtitle: "0 = aus") {
                        PillStepper(value: $store.settings.aiChapterMaxCharacters, range: 0...60000, step: 1000, suffix: "Zeichen")
                    }
                    PillRow(title: "Toleranz beim Bündeln") {
                        PillSlider(value: $store.settings.summarizationBatchTolerance, range: 0...0.5, step: 0.01, format: "%.2f")
                    }
                    PillRow(title: "Parallele Anfragen", subtitle: "Zusammen mit der Sprachausgabe unter „Leistung“ eingestellt.") {
                        Button(String(format: L("%d · in Leistung ändern"), parallelRequestsBinding.wrappedValue)) {
                            NotificationCenter.default.post(name: .openSettingsPane, object: SettingsPane.performance.rawValue)
                        }
                        .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                    }
                    PillRow(title: "Kontextlimit", subtitle: "0 = automatisch") {
                        PillStepper(value: $store.settings.llmContextLimitTokens, range: 0...262_144, step: 4096, suffix: "Tokens")
                    }
                    PillRow(title: "Antwort-Timeout") {
                        PillSlider(value: $store.settings.llmRequestTimeoutSeconds, range: 30...3600, step: 30, format: "%.0f s")
                    }
                    PillRow(title: "Verbindungs-Timeout") {
                        PillSlider(value: $store.settings.llmConnectionTimeoutSeconds, range: 1...60, step: 1, format: "%.0f s")
                    }
                }

                if settingsStore.settings.llmProvider == .omlx {
                    PillSection(
                        "Lokaler Server (oMLX)",
                        footer: OMLXLifecycleManager.isCLIAvailable
                            ? nil
                            : "Die oMLX-CLI (`omlx`) wurde nicht gefunden. Installiere oMLX, um den automatischen Start/Stopp zu nutzen."
                    ) {
                        PillRow(title: "Bei Bedarf automatisch starten", subtitle: "`omlx start`, falls der Server vor einem KI- oder Bildpass nicht läuft.") {
                            PillToggle(isOn: $store.settings.autoStartOMLX)
                        }
                        PillRow(title: "Nach KI-Phasen beenden", subtitle: "Gibt vor dem Vorlesen belegten Arbeitsspeicher frei (`omlx stop`).") {
                            PillToggle(isOn: $store.settings.autoUnloadOMLXAfterPass)
                        }
                    }
                } else if settingsStore.settings.llmProvider == .lmStudio {
                    PillSection(
                        "Lokaler Server (LM Studio)",
                        footer: LMStudioLifecycleManager.isCLIAvailable
                            ? nil
                            : "Die LM-Studio-CLI (`lms`) wurde nicht gefunden. Aktiviere sie einmalig in LM Studio unter Developer → CLI."
                    ) {
                        PillRow(title: "Bei Bedarf automatisch starten", subtitle: "`lms server start`, falls der Server vor einem KI- oder Bildpass nicht läuft.") {
                            PillToggle(isOn: $store.settings.autoStartLMStudio)
                        }
                        PillRow(title: "Nach KI-Phasen entladen & stoppen", subtitle: "Entlädt Modelle (`lms unload --all`) und stoppt den Server vor dem Vorlesen.") {
                            PillToggle(isOn: $store.settings.autoUnloadLMStudioAfterPass)
                        }
                    }
                }
            }
        }
    }

    /// Context-aware banner under the model row: shows active schema profile OR
    /// offers to load optimized settings when a known/saved naming schema matches.
    @ViewBuilder
    private var schemaBanner: some View {
        let model = settingsStore.settings.activeLLMModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if let key = settingsStore.settings.activePerModelGenerationKey, !model.isEmpty {
            if let active = settingsStore.settings.activeModelProfile {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: L("Modell-Profil aktiv: %@ (Schema „%@“)"), active.name, active.schemaPattern))
                            .flowFont(.caption, weight: .semibold)
                        Text(active.summary)
                            .flowFont(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Bearbeiten") {
                        expandedProfileID = active.id
                        activeSubTab = .profiles
                    }
                    .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                    Button("Global nutzen") {
                        if !settingsStore.settings.llmSchemaOptOutModels.contains(key) {
                            settingsStore.settings.llmSchemaOptOutModels.append(key)
                        }
                    }
                    .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Color.accentColor.opacity(0.08)))
            } else if let savedOptedOut = settingsStore.settings.matchingModelProfile(for: model),
                      dismissedRecommendationForModel != model {
                HStack(spacing: 10) {
                    Image(systemName: "wand.and.stars").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: L("Gespeichertes Profil „%@“ passt zum Schema „%@“"), savedOptedOut.name, savedOptedOut.schemaPattern))
                            .flowFont(.caption, weight: .semibold)
                        Text(savedOptedOut.summary).flowFont(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Profil laden") {
                        settingsStore.settings.llmSchemaOptOutModels.removeAll { $0 == key }
                    }
                    .buttonStyle(FlowButtonStyle(variant: .prominent, size: .small))
                    Button("Global behalten") { dismissedRecommendationForModel = model }
                        .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Color.accentColor.opacity(0.08)))
            } else if let template = LLMModelProfile.recommendedTemplate(for: model),
                      !settingsStore.settings.llmSchemaOptOutModels.contains(key),
                      dismissedRecommendationForModel != model {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: L("Modell-Schema „%@“ erkannt — optimierte Einstellungen laden?"), template.schemaPattern))
                            .flowFont(.caption, weight: .semibold)
                        Text("\(template.name) · \(template.summary)").flowFont(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Profil laden") {
                        var created = template
                        created.id = UUID()
                        settingsStore.settings.llmModelProfiles.append(created)
                        settingsStore.settings.llmSchemaOptOutModels.removeAll { $0 == key }
                        expandedProfileID = created.id
                    }
                    .buttonStyle(FlowButtonStyle(variant: .prominent, size: .small))
                    Button("Global behalten") {
                        settingsStore.settings.llmSchemaOptOutModels.append(key)
                        dismissedRecommendationForModel = model
                    }
                    .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Color.accentColor.opacity(0.08)))
            }
        }
    }

    // MARK: - Model Profiles tab (schema-matched per-model settings)

    @ViewBuilder
    private var modelProfilesTab: some View {
        @Bindable var store = settingsStore
        VStack(alignment: .leading, spacing: 20) {
            PillSection(
                "Modell-Profile nach Namensschema",
                footer: "Profile überschreiben die globalen Einstellungen automatisch für jedes Modell, dessen Name zum Schema passt (z. B. „qwen4“ für alle Qwen-4-Varianten). Ohne passendes Profil gelten immer die globalen Einstellungen."
            ) {
                HStack(spacing: 10) {
                    let currentModel = store.settings.activeLLMModel.trimmingCharacters(in: .whitespacesAndNewlines)
                    Button {
                        addProfileForCurrentModel()
                    } label: {
                        Label(
                            currentModel.isEmpty
                                ? L("Neues Profil")
                                : String(format: L("Profil für „%@“"), LLMModelProfile.inferredSchema(from: currentModel)),
                            systemImage: "plus.circle.fill"
                        )
                    }
                    .buttonStyle(.flowProminent)

                    Menu {
                        ForEach(LLMModelProfile.builtInTemplates) { template in
                            Button("\(template.name) (Schema: \(template.schemaPattern))") {
                                var copy = template
                                copy.id = UUID()
                                store.settings.llmModelProfiles.append(copy)
                                expandedProfileID = copy.id
                            }
                        }
                        Divider()
                        Button("Leeres Profil") {
                            let blank = LLMModelProfile(name: L("Neues Modell-Profil"), schemaPattern: "model", options: store.settings.providerGenerationOptions)
                            store.settings.llmModelProfiles.append(blank)
                            expandedProfileID = blank.id
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "wand.and.stars")
                            Text("Vorlage hinzufügen")
                            Image(systemName: "chevron.down").appFont(size: 9, weight: .bold)
                        }
                        .flowFont(.callout, weight: .medium)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                .padding(.horizontal, 4)

                if store.settings.llmModelProfiles.isEmpty {
                    Text("Noch keine Modell-Profile angelegt — alle Modelle nutzen aktuell die globalen Einstellungen. Lege oben ein Profil oder eine Qwen-4-/MiniMax-Vorlage an.")
                        .flowFont(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                } else {
                    ForEach($store.settings.llmModelProfiles) { $profile in
                        let profileID = profile.id
                        modelProfileCard(profile: $profile) {
                            deleteProfile(id: profileID)
                        }
                    }
                }
            }
        }
    }

    private func deleteProfile(id: UUID) {
        withAnimation(.snappy(duration: 0.2)) {
            if expandedProfileID == id { expandedProfileID = nil }
            settingsStore.settings.llmModelProfiles.removeAll { $0.id == id }
        }
    }

    private func modelProfileCard(profile: Binding<LLMModelProfile>, onDelete: @escaping () -> Void) -> some View {
        let current = profile.wrappedValue
        let isExpanded = expandedProfileID == current.id
        let matchesActive = current.isEnabled && current.matches(modelID: settingsStore.settings.activeLLMModel)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        expandedProfileID = isExpanded ? nil : current.id
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.down")
                            .appFont(size: 11, weight: .bold)
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(current.name).flowFont(.callout, weight: .semibold)
                                StatusBadge(text: String(format: L("Schema: %@"), current.schemaPattern), tint: matchesActive ? .accentColor : .secondary)
                                if matchesActive {
                                    StatusBadge(text: L("Aktiv"), systemImage: "checkmark.circle.fill", tint: .green)
                                }
                            }
                            Text(current.summary)
                                .flowFont(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                PillToggle(isOn: profile.isEnabled)

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .appFont(size: 12, weight: .medium)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
                .help(L("Profil löschen"))
            }

            if isExpanded {
                Divider().opacity(0.35)
                PillRow(title: "Profilname") {
                    TextField("z. B. Qwen 4 Instruct", text: profile.name)
                        .textFieldStyle(.flow)
                        .frame(width: 230)
                }
                PillRow(title: "Namensschema", subtitle: "Wird ohne Groß-/Kleinschreibung im Modellnamen gesucht (z. B. qwen4, minimax, deepseek).") {
                    TextField("qwen4", text: profile.schemaPattern)
                        .textFieldStyle(.flow)
                        .frame(width: 180)
                }
                PillRow(title: "Enable Thinking (chat_template_kwargs)") {
                    SegmentedPills(selection: profile.options.thinkingMode,
                                   options: LLMThinkingMode.allCases.map { PillOption(value: $0, label: $0.displayName) }, size: .small)
                }
                preserveThinkingRow(binding: profile.options.preserveThinking)
                if current.options.thinkingMode != .off {
                    PillRow(title: "Reasoning-Tiefe") {
                        SegmentedPills(selection: profile.options.reasoningEffort, options: [
                            PillOption(value: "", label: "Nicht senden"),
                            PillOption(value: "low", label: "low", verbatim: true),
                            PillOption(value: "medium", label: "medium", verbatim: true),
                            PillOption(value: "high", label: "high", verbatim: true),
                            PillOption(value: "xhigh", label: "xhigh", verbatim: true),
                        ], size: .small)
                    }
                    if current.options.thinkingMode == .on {
                        PillRow(title: "Thinking-Budget", subtitle: "0 = unbegrenzt") {
                            PillStepper(value: profile.options.thinkingBudgetTokens, range: 0...65536, step: 1024, suffix: "Tokens")
                        }
                    }
                }
                OptionalDoubleRow(title: "Temperatur", value: profile.options.temperature, serverValue: nil, range: 0...2, step: 0.05)
                OptionalDoubleRow(title: "Top P", value: profile.options.topP, serverValue: nil, range: 0.05...1, step: 0.01)
                OptionalIntRow(title: "Top K", value: profile.options.topK, serverValue: nil, range: 1...200, step: 1)
                OptionalDoubleRow(title: "Min P", value: profile.options.minP, serverValue: nil, range: 0...1, step: 0.01)
                OptionalDoubleRow(title: "Presence Penalty", value: profile.options.presencePenalty, serverValue: nil, range: 0...2, step: 0.1)
                OptionalDoubleRow(title: "Repetition Penalty", value: profile.options.repetitionPenalty, serverValue: nil, range: 1...2, step: 0.01)
                OptionalIntRow(title: "Max. Ausgabetokens", value: profile.options.maxOutputTokens, serverValue: nil, range: 512...131_072, step: 512, defaultLabel: "Automatisch")

                CustomChatKwargsEditor(kwargs: profile.options.customChatKwargs)

                HStack {
                    Spacer()
                    Button(role: .destructive, action: onDelete) {
                        Label("Profil löschen", systemImage: "trash")
                    }
                    .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .flowSurface(cornerRadius: Theme.Radius.row)
    }

    private func preserveThinkingRow(binding: Binding<Bool?>) -> some View {
        PillRow(title: "Preserve Thinking (chat_template_kwargs)", subtitle: "Steuert bei Qwen 4 / Hybrid-Modellen, ob Denk-Spuren im Kontext behalten werden.") {
            SegmentedPills(selection: binding, options: [
                PillOption(value: Bool?.none, label: "Standard"),
                PillOption(value: Bool?.some(true), label: "An"),
                PillOption(value: Bool?.some(false), label: "Aus"),
            ], size: .small)
        }
    }

    private func addProfileForCurrentModel() {
        let model = settingsStore.settings.activeLLMModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let schema = model.isEmpty ? "qwen4" : LLMModelProfile.inferredSchema(from: model)
        var created: LLMModelProfile
        if let template = LLMModelProfile.recommendedTemplate(for: model) {
            created = template
            created.id = UUID()
        } else {
            created = LLMModelProfile(
                name: schema.isEmpty ? L("Neues Modell-Profil") : schema.uppercased(),
                schemaPattern: schema.isEmpty ? "model" : schema,
                options: settingsStore.settings.providerGenerationOptions
            )
        }
        settingsStore.settings.llmModelProfiles.append(created)
        if let key = settingsStore.settings.activePerModelGenerationKey {
            settingsStore.settings.llmSchemaOptOutModels.removeAll { $0 == key }
        }
        expandedProfileID = created.id
    }

    // MARK: - Helpers

    private var modelOptions: [PillOption<String>] {
        var ids = availableModels
        let current = settingsStore.settings.activeLLMModel
        if !current.isEmpty && !ids.contains(current) { ids.insert(current, at: 0) }
        return ids.map { PillOption(value: $0, label: $0, verbatim: true) }
    }

    private var visionModelOptions: [PillOption<String>] {
        var options: [PillOption<String>] = [PillOption(value: "", label: L("Wie Hauptmodell"), verbatim: true)]
        var ids = availableModels
        let current = settingsStore.settings.activeProviderVisionModel
        if !current.isEmpty && !ids.contains(current) { ids.insert(current, at: 0) }
        options.append(contentsOf: ids.map { PillOption(value: $0, label: $0, verbatim: true) })
        return options
    }

    private var activeVisionModelBinding: Binding<String> {
        Binding(
            get: { settingsStore.settings.activeProviderVisionModel },
            set: { settingsStore.settings.activeProviderVisionModel = $0 }
        )
    }

    private var selectedModelInfo: LLMModelInfo? {
        modelInfos.first { $0.id == settingsStore.settings.activeLLMModel }
    }

    private var thinkingExplanation: String {
        var text = String(localized: "Wird über chat_template_kwargs (enable_thinking / preserve_thinking) und reasoning_effort gesteuert — passend für Qwen 3/4, oMLX und vLLM. Ein zu kleines Budget lässt Denktext in die Antwort überlaufen — deshalb mindestens \(LLMGenerationOptions.minimumThinkingBudget) Tokens.")
        if settingsStore.settings.llmProvider == .lmStudio {
            text += L(" LM Studio: Das Abschalten wirkt nur, wenn das Modell-Template es zulässt; ein Thinking-Budget unterstützt LM Studio nicht.")
        }
        return text
    }

    private func generationBinding<T>(_ keyPath: WritableKeyPath<LLMGenerationOptions, T>) -> Binding<T> {
        Binding(
            get: { settingsStore.settings.activeGenerationOptions[keyPath: keyPath] },
            set: { settingsStore.settings.activeGenerationOptions[keyPath: keyPath] = $0 }
        )
    }

    private var parallelRequestsBinding: Binding<Int> {
        Binding(
            get: { settingsStore.settings.activeParallelRequests },
            set: {
                switch settingsStore.settings.llmProvider {
                case .omlx: settingsStore.settings.omlxParallelRequests = $0
                case .lmStudio: settingsStore.settings.lmStudioParallelRequests = $0
                case .custom: settingsStore.settings.customLLMParallelRequests = $0
                }
            }
        )
    }

    private func refreshPreset() {
        serverPreset = settingsStore.settings.llmProvider == .omlx
            ? LLMServerPreset.readOMLXPreset(modelID: settingsStore.settings.activeLLMModel)
            : nil
    }

    private func saveCustomAPIKey() {
        do {
            try CustomEndpointKeychain.save(customAPIKeyInput)
            customAPIKeyInput = ""
            customHasKey = CustomEndpointKeychain.hasKey
            customKeyError = nil
        } catch {
            customKeyError = L("API-Key konnte nicht im Schlüsselbund gespeichert werden.")
        }
    }

    private func deleteCustomAPIKey() {
        CustomEndpointKeychain.delete()
        customHasKey = false
        customKeyError = nil
    }

    private func adoptServerPreset() {
        guard let preset = serverPreset else { return }
        var options = settingsStore.settings.activeGenerationOptions
        options.temperature = preset.temperature
        options.topP = preset.topP.map { $0 > 1 ? $0 / 100 : $0 }
        options.topK = preset.topK
        options.minP = preset.minP
        options.presencePenalty = preset.presencePenalty
        options.repetitionPenalty = preset.repetitionPenalty
        settingsStore.settings.activeGenerationOptions = options
    }

    private func resetToModelDefaults() {
        var options = LLMGenerationOptions()
        options.thinkingMode = settingsStore.settings.activeGenerationOptions.thinkingMode
        options.thinkingBudgetTokens = settingsStore.settings.activeGenerationOptions.thinkingBudgetTokens
        options.reasoningEffort = settingsStore.settings.activeGenerationOptions.reasoningEffort
        options.preserveThinking = settingsStore.settings.activeGenerationOptions.preserveThinking
        settingsStore.settings.activeGenerationOptions = options
    }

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

    private var activeAPIKeyBinding: Binding<String> {
        Binding(
            get: { settingsStore.settings.activeLLMAPIKey },
            set: {
                switch settingsStore.settings.llmProvider {
                case .omlx: settingsStore.settings.omlxAPIKey = $0
                case .lmStudio: settingsStore.settings.llmAPIKey = $0
                case .custom: break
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

    private func testConnection() {
        isTesting = true
        testResult = nil
        let requestedSettings = settingsStore.settings
        let client = LLMClient(settings: requestedSettings)
        Task {
            let result: Result<[LLMModelInfo], Error>
            do { result = .success(try await client.listModels()) } catch { result = .failure(error) }
            await MainActor.run {
                guard requestedSettings.llmProvider == settingsStore.settings.llmProvider else { return }
                isTesting = false
                switch result {
                case .success(let models):
                    modelInfos = models
                    availableModels = models.map(\.id).sorted()
                    if settingsStore.settings.activeLLMModel.isEmpty,
                       let preferred = LLMClient.preferredModel(from: models.map(\.id), hint: settingsStore.settings.llmModel) {
                        settingsStore.settings.activeLLMModel = preferred
                    }
                    if !settingsStore.settings.activeLLMModel.isEmpty && !availableModels.contains(settingsStore.settings.activeLLMModel) {
                        testResult = .failure(String(format: L("Erreichbar, aber Modell „%@“ ist dort nicht verfügbar"), settingsStore.settings.activeLLMModel))
                    } else {
                        testResult = .success(String(format: L("Erreichbar (%d Modell(e))"), models.count))
                    }
                case .failure(let error):
                    testResult = .failure(error.localizedDescription)
                }
                refreshPreset()
            }
        }
    }
}

/// One optional sampling parameter: off = "Modell-Standard" (not sent,
/// shows the server preset value if known), on = explicit override.
private struct OptionalDoubleRow: View {
    let title: String
    @Binding var value: Double?
    let serverValue: Double?
    let range: ClosedRange<Double>
    let step: Double

    /// Off = not sent, the server's model preset applies.
    private var isOverridden: Binding<Bool> {
        Binding(
            get: { value != nil },
            set: { value = $0 ? min(max(serverValue ?? range.lowerBound, range.lowerBound), range.upperBound) : nil }
        )
    }

    var body: some View {
        PillRow(title: title, subtitle: value == nil ? L("Modell-Standard") + (serverValue.map { String(format: " (%.2f)", $0) } ?? "") : nil) {
            HStack(spacing: 14) {
                if let current = value {
                    PillSlider(value: Binding(get: { current }, set: { value = ($0 / step).rounded() * step }), range: range, step: step)
                }
                PillToggle(isOn: isOverridden)
            }
        }
    }
}

private struct OptionalIntRow: View {
    let title: String
    @Binding var value: Int?
    let serverValue: Int?
    let range: ClosedRange<Int>
    let step: Int
    var defaultLabel: String = "Modell-Standard"

    private var isOverridden: Binding<Bool> {
        Binding(
            get: { value != nil },
            set: { value = $0 ? min(max(serverValue ?? range.lowerBound, range.lowerBound), range.upperBound) : nil }
        )
    }

    var body: some View {
        PillRow(title: title, subtitle: value == nil ? L(defaultLabel) + (serverValue.map { " (\($0))" } ?? "") : nil) {
            HStack(spacing: 14) {
                if let current = value {
                    PillStepper(value: Binding(get: { current }, set: { value = $0 }), range: range, step: step)
                }
                PillToggle(isOn: isOverridden)
            }
        }
    }
}

/// Editable list of arbitrary key/value parameters forwarded either inside
/// `chat_template_kwargs` or at the top level of the OpenAI-compatible JSON
/// request body, so future model flags work without an app update.
private struct CustomChatKwargsEditor: View {
    @Binding var kwargs: [CustomChatKwarg]

    private static let quickPresets: [(label: String, key: String, type: CustomChatKwarg.ValueType, value: String, placement: CustomChatKwarg.Placement)] = [
        ("enable_thinking = false", "enable_thinking", .bool, "false", .chatTemplateKwargs),
        ("preserve_thinking = false", "preserve_thinking", .bool, "false", .chatTemplateKwargs),
        ("clear_thinking = true", "clear_thinking", .bool, "true", .chatTemplateKwargs),
        ("reasoning_effort = low", "reasoning_effort", .string, "low", .topLevelBody),
        ("frequency_penalty = 0.2", "frequency_penalty", .double, "0.2", .topLevelBody),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Eigene Chat-Parameter (chat_template_kwargs / Request-Body)")
                        .flowFont(.callout, weight: .semibold)
                    Text("Beliebige Schlüssel/Wert-Paare für künftige Modelle und Server-Flags.")
                        .flowFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Menu {
                    Button(L("Leerer Parameter")) {
                        kwargs.append(CustomChatKwarg(key: "", valueType: .bool, rawValue: "false", placement: .chatTemplateKwargs))
                    }
                    Divider()
                    ForEach(Self.quickPresets, id: \.label) { preset in
                        Button(preset.label) {
                            kwargs.append(CustomChatKwarg(
                                key: preset.key,
                                valueType: preset.type,
                                rawValue: preset.value,
                                placement: preset.placement
                            ))
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus.circle.fill")
                        Text("Parameter hinzufügen")
                    }
                    .flowFont(.caption, weight: .semibold)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.accentColor.opacity(0.13)))
                    .foregroundStyle(.tint)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            if kwargs.isEmpty {
                Text("Keine eigenen Parameter — es werden nur die Standardfelder oben gesendet.")
                    .flowFont(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 8) {
                    ForEach($kwargs) { $item in
                        let itemID = item.id
                        CustomChatKwargRow(item: $item) {
                            withAnimation(.snappy(duration: 0.18)) {
                                kwargs.removeAll { $0.id == itemID }
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Color.primary.opacity(0.035)))
    }
}

private struct CustomChatKwargRow: View {
    @Binding var item: CustomChatKwarg
    let onDelete: () -> Void

    private var isValidValue: Bool {
        item.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || item.parsedJSONValue() != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle("", isOn: $item.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .help(L("Parameter aktivieren"))

                TextField(L("Schlüssel (z. B. clear_thinking)"), text: $item.key)
                    .textFieldStyle(.flow)
                    .appFont(size: 12, design: .monospaced)
                    .frame(minWidth: 130, maxWidth: 190)

                PillPicker(
                    selection: $item.valueType,
                    options: CustomChatKwarg.ValueType.allCases.map { PillOption(value: $0, label: $0.displayName) }
                )

                if item.valueType == .bool {
                    SegmentedPills(
                        selection: Binding(
                            get: { (item.parsedJSONValue() as? Bool) ?? false },
                            set: { item.rawValue = $0 ? "true" : "false" }
                        ),
                        options: [
                            PillOption(value: true, label: "true", verbatim: true),
                            PillOption(value: false, label: "false", verbatim: true),
                        ],
                        size: .small
                    )
                } else {
                    TextField(placeholderForValue, text: $item.rawValue)
                        .textFieldStyle(.flow)
                        .appFont(size: 12, design: .monospaced)
                        .frame(minWidth: 90)
                }

                PillPicker(
                    selection: $item.placement,
                    options: CustomChatKwarg.Placement.allCases.map { PillOption(value: $0, label: $0.displayName) }
                )

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .appFont(size: 11, weight: .medium)
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
                .help(L("Parameter entfernen"))
            }
            if !isValidValue {
                Text("Ungültiger Wert für den gewählten Typ — dieser Eintrag wird beim Senden übersprungen.")
                    .flowFont(.caption2)
                    .foregroundStyle(.orange)
                    .padding(.leading, 26)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.03)))
        .opacity(item.isEnabled ? 1 : 0.6)
    }

    private var placeholderForValue: String {
        switch item.valueType {
        case .bool: return "false"
        case .int: return "0"
        case .double: return "0.5"
        case .string: return L("Wert")
        case .json: return #"{"key": true}"#
        }
    }
}
