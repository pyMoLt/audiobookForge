import SwiftUI

/// Figures, captions and textbook clean-up — everything that decides what
/// of a figure-heavy book is read aloud and how.
struct ImageSettingsTabView: View {
    @Environment(SettingsStore.self) private var settingsStore
    @State private var availableModels: [String] = []
    @State private var isTesting = false
    @State private var testResult: TestResult?
    @State private var customAPIKeyInput = ""
    @State private var customHasKey = CustomEndpointKeychain.hasVisionKey
    @State private var customKeyError: String?

    private enum TestResult {
        case success(String)
        case failure(String)
    }

    var body: some View {
        @Bindable var store = settingsStore
        VStack(alignment: .leading, spacing: 26) {
            PillSection("Abbildungen", footer: "Jede Beschreibung wird als eigener Absatz genau an der Stelle des Bildes eingefügt. Pro Buch in der Prüfung umschaltbar.") {
                PillRow(title: "Standard für neue Bücher") {
                    SegmentedPills(selection: $store.settings.describeImagesWithVisionModel, options: [
                        PillOption(value: true, label: "Beschreiben", systemImage: "eye"),
                        PillOption(value: false, label: "Verwerfen", systemImage: "eye.slash"),
                    ])
                }
                PillRow(title: "Beschreibungen verwenden in") {
                    PillPicker(selection: $store.settings.imageDescriptionScope,
                               options: ImageDescriptionScope.allCases.map { PillOption(value: $0, label: $0.displayName) })
                }
            }

            PillSection("Vision-Endpunkt & Modell", footer: "Nutzt standardmäßig denselben Endpunkt wie KI & Zusammenfassung — oder wahlweise einen eigenen Server mit dediziertem Bildmodell.") {
                PillRow(title: "Vision-Endpunkt") {
                    SegmentedPills(
                        selection: $store.settings.visionEndpointMode,
                        options: VisionEndpointMode.allCases.map { PillOption(value: $0, label: $0.displayName, verbatim: true) }
                    )
                }

                if store.settings.visionEndpointMode == .separate {
                    PillRow(title: "Backend") {
                        SegmentedPills(
                            selection: $store.settings.visionProvider,
                            options: LLMProviderID.allCases.map { PillOption(value: $0, label: $0.displayName, verbatim: true) }
                        )
                    }
                    PillRow(
                        title: "Server",
                        subtitle: String(format: L("Basis-URL — Standard: %@"), store.settings.visionProvider.defaultBaseURL)
                    ) {
                        HStack(spacing: 8) {
                            TextField(store.settings.visionProvider.defaultBaseURL, text: $store.settings.visionBaseURL)
                                .textFieldStyle(.flow)
                                .frame(width: 230)
                            Button("Standard") {
                                store.settings.visionBaseURL = store.settings.visionProvider.defaultBaseURL
                                testVisionConnection()
                            }
                            .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                        }
                    }
                    if store.settings.visionProvider == .custom {
                        PillRow(
                            title: "API-Key",
                            subtitle: customKeyError ?? (customHasKey ? L("Sicher im Schlüsselbund gespeichert") : L("Optional — wird im Schlüsselbund gespeichert"))
                        ) {
                            HStack(spacing: 8) {
                                SecureField(customHasKey ? L("Neuen Key eingeben …") : "sk-…", text: $customAPIKeyInput)
                                    .textFieldStyle(.flow)
                                    .frame(width: 185)
                                Button("Speichern") { saveCustomVisionAPIKey() }
                                    .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                                    .disabled(customAPIKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                if customHasKey {
                                    Button("Löschen") { deleteCustomVisionAPIKey() }
                                        .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                                }
                            }
                        }
                    } else {
                        PillRow(title: "API-Key", subtitle: "Optional") {
                            SecureField("—", text: $store.settings.visionAPIKey)
                                .textFieldStyle(.flow)
                                .frame(width: 230)
                        }
                    }
                }

                PillRow(
                    title: "Vision-Modell",
                    subtitle: visionModelSubtitle
                ) {
                    HStack(spacing: 8) {
                        TextField(
                            store.settings.visionEndpointMode == .sameAsLLM ? L("Wie Hauptmodell") : L("Modell-ID"),
                            text: activeVisionModelBinding
                        )
                        .textFieldStyle(.flow)
                        .frame(width: availableModels.isEmpty ? 230 : 175)
                        if !availableModels.isEmpty {
                            PillPicker(selection: activeVisionModelBinding, options: visionModelOptions, minWidth: 150)
                        }
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        testVisionConnection()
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

                if case .failure(let message) = testResult {
                    Label(message, systemImage: "xmark.circle.fill")
                        .flowFont(.caption, weight: .semibold)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6)
                }
            }

            AdvancedSection(
                "Erweitert · Bildfilter, Vision & Lehrbücher",
                subtitle: "Mindestgröße, Vektor-Grafiken, Thinking, Timeout & Beschriftungen",
                systemImage: "photo.on.rectangle.angled"
            ) {
                PillSection("Bildfilter", footer: "Logos, Icons, Zierlinien und Wasserzeichen fallen so automatisch heraus.") {
                    PillRow(title: "Einleitungswort", subtitle: "Leer = automatisch „Abbildung“ / „Figure“.") {
                        TextField("Abbildung", text: $store.settings.imageDescriptionLabel)
                            .textFieldStyle(.flow)
                            .frame(width: 200)
                    }
                    PillRow(title: "Mindestgröße", subtitle: "Kürzere Bildseite") {
                        PillStepper(value: $store.settings.minimumImageDimensionForVisionPass, range: 0...1000, step: 20, suffix: "px")
                    }
                    PillRow(title: "Mindestfläche", subtitle: "Anteil an der Seite") {
                        PillSlider(value: $store.settings.minimumImageAreaPercent, range: 0...30, step: 0.5, format: "%.1f %%")
                    }
                    PillRow(title: "Mindest-Dateigröße") {
                        PillStepper(value: $store.settings.minimumImageKilobytes, range: 0...500, step: 2, suffix: "KB")
                    }
                    PillRow(title: "Maximales Seitenverhältnis") {
                        PillSlider(value: $store.settings.maximumImageAspectRatio, range: 2...20, step: 0.5, format: "%.1f : 1")
                    }
                    PillRow(title: "Grafiken, Schemata und Tabellen erkennen", subtitle: "Gezeichnete Abbildungen zählen als Bild.") {
                        PillToggle(isOn: $store.settings.detectVectorFigures)
                    }
                }

                PillSection("Vision-Details") {
                    PillRow(title: "Parallele Bildbeschreibungen", subtitle: "Zusammen mit der Sprachausgabe unter „Leistung“ eingestellt.") {
                        Button(String(format: L("%d · in Leistung ändern"), store.settings.visionParallelRequests)) {
                            NotificationCenter.default.post(name: .openSettingsPane, object: SettingsPane.performance.rawValue)
                        }
                        .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                    }
                    PillRow(title: "Thinking für Bildbeschreibung") {
                        SegmentedPills(selection: $store.settings.llmVisionThinkingMode,
                                       options: LLMThinkingMode.allCases.map { PillOption(value: $0, label: $0.displayName) }, size: .small)
                    }
                    PillRow(title: "Timeout pro Bild") {
                        PillSlider(value: $store.settings.llmVisionTimeoutSeconds, range: 10...600, step: 10, format: "%.0f s")
                    }
                }

                PillSection("Lehrbücher & Skripte") {
                    PillRow(title: "Beschriftungen in Abbildungen nicht vorlesen", subtitle: "z. B. „rER“, „N*“, „a b“") {
                        PillToggle(isOn: $store.settings.removeFigureLabelText)
                    }
                    PillRow(title: "Bildunterschriften vorlesen", subtitle: "„Abb. 6.8 …“") {
                        PillToggle(isOn: $store.settings.keepFigureCaptions)
                    }
                    PillRow(title: "Reine Verweise weglassen", subtitle: "„(S. 403)“, „(▶ Abb. 6.8)“") {
                        PillToggle(isOn: $store.settings.removeCrossReferences)
                    }
                }
            }
        }
        .onAppear {
            customHasKey = CustomEndpointKeychain.hasVisionKey
        }
        .onChange(of: settingsStore.settings.visionEndpointMode) { _, _ in
            availableModels = []
            testResult = nil
        }
        .onChange(of: settingsStore.settings.visionProvider) { _, newProvider in
            settingsStore.settings.visionBaseURL = newProvider.defaultBaseURL
            availableModels = []
            testResult = nil
            customHasKey = CustomEndpointKeychain.hasVisionKey
        }
    }

    private var visionModelSubtitle: String {
        if settingsStore.settings.visionEndpointMode == .sameAsLLM {
            return String(format: L("Nutzt %@ — leer verwendet das Hauptmodell"), settingsStore.settings.llmProvider.displayName)
        }
        return L("Frei eintippbar oder über „Verbinden & Modelle abrufen“ wählen")
    }

    private var activeVisionModelBinding: Binding<String> {
        Binding(
            get: {
                settingsStore.settings.visionEndpointMode == .separate
                    ? settingsStore.settings.visionModel
                    : settingsStore.settings.activeProviderVisionModel
            },
            set: { newValue in
                if settingsStore.settings.visionEndpointMode == .separate {
                    settingsStore.settings.visionModel = newValue
                } else {
                    settingsStore.settings.activeProviderVisionModel = newValue
                }
            }
        )
    }

    private var visionModelOptions: [PillOption<String>] {
        var options: [PillOption<String>] = []
        if settingsStore.settings.visionEndpointMode == .sameAsLLM {
            options.append(PillOption(value: "", label: L("Wie Hauptmodell"), verbatim: true))
        }
        var ids = availableModels
        let current = activeVisionModelBinding.wrappedValue
        if !current.isEmpty && !ids.contains(current) { ids.insert(current, at: 0) }
        options.append(contentsOf: ids.map { PillOption(value: $0, label: $0, verbatim: true) })
        return options
    }

    private func saveCustomVisionAPIKey() {
        do {
            try CustomEndpointKeychain.saveVision(customAPIKeyInput)
            customAPIKeyInput = ""
            customHasKey = CustomEndpointKeychain.hasVisionKey
            customKeyError = nil
        } catch {
            customKeyError = L("API-Key konnte nicht im Schlüsselbund gespeichert werden.")
        }
    }

    private func deleteCustomVisionAPIKey() {
        CustomEndpointKeychain.deleteVision()
        customHasKey = false
        customKeyError = nil
    }

    private func testVisionConnection() {
        isTesting = true
        testResult = nil
        let snapshot = settingsStore.settings
        let client = LLMClient.forVision(settings: snapshot)
        Task {
            let result: Result<[LLMModelInfo], Error>
            do { result = .success(try await client.listModels()) } catch { result = .failure(error) }
            await MainActor.run {
                guard snapshot.visionEndpointMode == settingsStore.settings.visionEndpointMode,
                      snapshot.effectiveVisionProvider == settingsStore.settings.effectiveVisionProvider else { return }
                isTesting = false
                switch result {
                case .success(let models):
                    availableModels = models.map(\.id).sorted()
                    if settingsStore.settings.visionEndpointMode == .separate,
                       settingsStore.settings.visionModel.isEmpty,
                       let preferred = LLMClient.preferredModel(from: models.map(\.id), hint: "") {
                        settingsStore.settings.visionModel = preferred
                    }
                    let chosen = settingsStore.settings.effectiveVisionModel
                    if !chosen.isEmpty && !availableModels.contains(chosen) {
                        testResult = .failure(String(format: L("Erreichbar, aber Modell „%@“ ist dort nicht verfügbar"), chosen))
                    } else {
                        testResult = .success(String(format: L("Erreichbar (%d Modell(e))"), models.count))
                    }
                case .failure(let error):
                    testResult = .failure(error.localizedDescription)
                }
            }
        }
    }
}
