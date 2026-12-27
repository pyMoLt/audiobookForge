import SwiftUI

/// Structured pill-card popover replacing flat native "Change" menus:
/// groups recommended voices by engine (showing speed tier + exact license per
/// engine, quality stars, gender, and inline preview) plus own voices at top.
struct VoiceQuickPickerPopover: View {
    @Binding var selectedVoice: VoiceID
    let languageCode: String?
    var allowLanguageSwitch: Bool = false
    /// Optional passage from the current book; used for previews matching `previewLanguageCode`.
    var previewText: String? = nil
    var previewLanguageCode: String? = nil
    var onOpenGallery: () -> Void
    var onDismiss: () -> Void

    @Environment(SettingsStore.self) private var settingsStore
    @Environment(\.flowAccent) private var accent
    @StateObject private var preview = VoicePreviewPlayer()
    @State private var searchText = ""
    @State private var activeLanguage: String = "de"

    private var showLanguagePills: Bool {
        languageCode == nil || allowLanguageSwitch
    }

    private var effectiveLanguage: String {
        showLanguagePills ? activeLanguage : (languageCode ?? activeLanguage)
    }

    private func sampleText(for voiceLang: String, fallback: String) -> String {
        guard let custom = previewText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !custom.isEmpty else {
            return fallback
        }
        let targetLang = String((previewLanguageCode ?? languageCode ?? activeLanguage).prefix(2)).lowercased()
        let vLang = String(voiceLang.prefix(2)).lowercased()
        return vLang == targetLang ? custom : fallback
    }

    private var matchingClones: [VoiceClone] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return VoiceCloneStore.shared.clones().filter { clone in
            String(clone.languageCode.prefix(2)).lowercased() == effectiveLanguage
                && (q.isEmpty || clone.name.lowercased().contains(q))
        }
    }

    private var groupedVoices: [(engine: TTSEngineID, voices: [VoiceProfile])] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pool = VoiceCatalog.profiles(language: effectiveLanguage).filter { profile in
            let featuredOrActive = profile.featured || profile.id == selectedVoice || !q.isEmpty
            guard featuredOrActive else { return false }
            guard !q.isEmpty else { return true }
            return profile.displayName.lowercased().contains(q)
                || profile.id.engine.shortName.lowercased().contains(q)
                || profile.id.engine.shortLicense.lowercased().contains(q)
                || profile.gender.label.lowercased().contains(q)
        }
        let grouped = Dictionary(grouping: pool, by: { $0.id.engine })
        return grouped.keys
            .sorted { ($0.speedRank, $0.shortName) < ($1.speedRank, $1.shortName) }
            .compactMap { engine in
                guard let list = grouped[engine], !list.isEmpty else { return nil }
                let sorted = list.sorted { (-$0.quality.points, $0.displayName) < (-$1.quality.points, $1.displayName) }
                return (engine: engine, voices: sorted)
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .appFont(size: 12)
                TextField(L("Stimme oder Engine suchen …"), text: $searchText)
                    .textFieldStyle(.plain)
                    .flowFont(.callout)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color.primary.opacity(0.06)))

            if showLanguagePills {
                SegmentedPills(
                    selection: $activeLanguage,
                    options: VoiceCatalog.galleryLanguages.map {
                        PillOption(value: $0, label: $0.uppercased(), verbatim: true)
                    },
                    size: .small
                )
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !matchingClones.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Eigene Stimmen"))
                                .flowFont(.caption, weight: .semibold)
                                .foregroundStyle(.tint)
                                .textCase(.uppercase)
                                .tracking(0.6)
                                .padding(.horizontal, 4)

                            ForEach(matchingClones) { clone in
                                clonePill(clone)
                            }
                        }
                    }

                    ForEach(groupedVoices, id: \.engine) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            engineHeader(group.engine)
                            ForEach(group.voices) { profile in
                                voicePill(profile)
                            }
                        }
                    }

                    if groupedVoices.isEmpty && matchingClones.isEmpty {
                        Text(L("Keine passende Stimme gefunden."))
                            .flowFont(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 20)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 380)

            Divider()

            Button(action: onOpenGallery) {
                HStack {
                    Label(L("Alle Stimmen in der Galerie …"), systemImage: "square.grid.2x2")
                        .flowFont(.callout, weight: .semibold)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .appFont(size: 10, weight: .semibold)
                }
                .foregroundStyle(.tint)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Capsule().fill(accent.color.opacity(0.11)))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 360)
        .onAppear {
            if let code = languageCode {
                let short = String(code.prefix(2)).lowercased()
                if VoiceCatalog.galleryLanguages.contains(short) {
                    activeLanguage = short
                }
            }
        }
        .onDisappear { preview.stop() }
    }

    private func engineHeader(_ engine: TTSEngineID) -> some View {
        let speed = VoiceSpeed.forEngine(engine)
        return HStack(spacing: 6) {
            Text(verbatim: engine.shortName)
                .flowFont(.caption, weight: .bold)
                .foregroundStyle(.primary)
            HStack(spacing: 3) {
                Image(systemName: speed.systemImage)
                    .appFont(size: 9)
                Text(speed.label)
                    .appFont(size: 9.5, weight: .medium)
            }
            .foregroundStyle(.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(accent.color.opacity(0.11)))
            .help(speed.detail)
            Spacer(minLength: 4)
            Text(verbatim: engine.shortLicense)
                .appFont(size: 9.5, weight: .regular)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }

    private func voicePill(_ profile: VoiceProfile) -> some View {
        let isSelected = profile.id == selectedVoice
        let isGenerating = preview.currentVoiceID == profile.id && preview.isGenerating
        let isPlaying = preview.currentVoiceID == profile.id && preview.isPlaying
        return HStack(spacing: 10) {
            Button {
                let settings = settingsStore.settings
                let text = sampleText(for: profile.languageCode, fallback: profile.sampleText)
                preview.toggle(text: text, engineID: profile.id.engine, voice: profile.id.voice,
                               speed: settings.defaultSpeed(for: profile.id.engine), settings: settings)
            } label: {
                Group {
                    if isGenerating {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                            .appFont(size: 10, weight: .bold)
                    }
                }
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L("Hörprobe"))

            Button {
                selectedVoice = profile.id
                onDismiss()
            } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(profile.displayName)
                                .flowFont(.callout, weight: isSelected ? .semibold : .medium)
                                .foregroundStyle(.primary)
                            Text(String(repeating: "★", count: profile.quality.points) + String(repeating: "☆", count: max(0, 3 - profile.quality.points)))
                                .appFont(size: 9.5)
                                .foregroundStyle(.orange)
                        }
                        HStack(spacing: 5) {
                            Text(profile.gender.label)
                                .appFont(size: 10)
                                .foregroundStyle(.secondary)
                            if let tag = profile.tags.first {
                                Text(verbatim: "· \(L(tag))")
                                    .appFont(size: 10)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .appFont(size: 11, weight: .bold)
                            .foregroundStyle(.tint)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? accent.color.opacity(0.13) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isSelected ? accent.color.opacity(0.55) : Color.clear, lineWidth: 1.1)
        )
    }

    private func clonePill(_ clone: VoiceClone) -> some View {
        let engine = clone.effectiveEngine(fallback: settingsStore.settings.preferredCloneEngine)
        let speed = VoiceSpeed.forEngine(engine)
        let id = VoiceCloneStore.voiceID(for: clone, engine: engine)
        let isSelected = id == selectedVoice
        let isGenerating = preview.currentVoiceID == id && preview.isGenerating
        let isPlaying = preview.currentVoiceID == id && preview.isPlaying
        return HStack(spacing: 10) {
            Button {
                let text = sampleText(for: clone.languageCode, fallback: VoiceCatalog.sample(for: clone.languageCode))
                preview.toggle(text: text, engineID: engine, voice: id.voice,
                               speed: 1.0, settings: settingsStore.settings)
            } label: {
                Group {
                    if isGenerating {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                            .appFont(size: 10, weight: .bold)
                    }
                }
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L("Hörprobe"))

            Button {
                selectedVoice = id
                onDismiss()
            } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(clone.name)
                            .flowFont(.callout, weight: isSelected ? .semibold : .medium)
                            .foregroundStyle(.primary)
                        HStack(spacing: 4) {
                            Text(verbatim: "\(engine.shortName) · \(engine.shortLicense) ·")
                            Image(systemName: speed.systemImage)
                                .appFont(size: 9)
                            Text(speed.label)
                        }
                        .appFont(size: 10)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .appFont(size: 11, weight: .bold)
                            .foregroundStyle(.tint)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? accent.color.opacity(0.13) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isSelected ? accent.color.opacity(0.55) : Color.clear, lineWidth: 1.1)
        )
    }
}
