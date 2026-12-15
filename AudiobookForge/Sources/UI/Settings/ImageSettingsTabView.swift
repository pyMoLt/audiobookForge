import SwiftUI

/// Figures, captions and textbook clean-up — everything that decides what
/// of a figure-heavy book is read aloud and how.
struct ImageSettingsTabView: View {
    @Environment(SettingsStore.self) private var settingsStore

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
                PillRow(title: "Vision-Modell-ID", subtitle: "Leer = Zusammenfassungsmodell (z. B. Qwen VLM in oMLX)") {
                    TextField("Modell-ID", text: $store.settings.llmVisionModelOverride)
                        .textFieldStyle(.flow)
                        .frame(width: 240)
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
    }
}
