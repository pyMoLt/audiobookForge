import SwiftUI

/// Compact text preview window for a single chapter — opened by clicking a chapter
/// in Review (before generation) or in Processing (live during image pass, LLM
/// condensing, and narration).
struct ChapterTextPreviewSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case original
        case images
        case summary

        var id: String { rawValue }
        var label: String {
            switch self {
            case .original: return L("Original")
            case .images: return L("Bildbeschreibungen")
            case .summary: return L("KI-Zusammenfassung")
            }
        }
    }

    let chapter: Chapter
    let book: BookProject
    var isProcessingMode: Bool = false
    var onToggleNarration: ((Bool) -> Void)? = nil
    var onOpenSplitEditor: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var settingsStore
    @StateObject private var previewPlayer = VoicePreviewPlayer()
    @State private var selectedTab: Tab = .original
    @State private var showDiffSheet = false

    private var cleanOriginalText: String {
        ImageDescriptionMarker.unwrap(chapter.cleanedText)
    }

    private var extractedFigureDescriptions: [String] {
        let blocks = cleanOriginalText
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { PausePlanner.isFigureLine($0) }
        return blocks
    }

    private var availableTabs: [Tab] {
        var tabs: [Tab] = [.original]
        if !extractedFigureDescriptions.isEmpty { tabs.append(.images) }
        if let summary = chapter.summarizedText, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tabs.append(.summary)
        }
        return tabs
    }

    private var activeText: String {
        switch selectedTab {
        case .original:
            return cleanOriginalText
        case .images:
            return extractedFigureDescriptions.joined(separator: "\n\n")
        case .summary:
            return ImageDescriptionMarker.unwrap(chapter.summarizedText ?? "")
        }
    }

    private var narrationExcluded: Bool {
        if let included = chapter.includeInNarration { return !included }
        return chapter.matterKind.map(FrontBackMatterClassifier.suggestsSkipping) ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if availableTabs.count > 1 {
                HStack(spacing: 12) {
                    SegmentedPills(
                        selection: $selectedTab,
                        options: availableTabs.map { PillOption(value: $0, label: $0.label, verbatim: true) },
                        size: .small
                    )
                    Spacer()
                    if let summary = chapter.summarizedText, !summary.isEmpty {
                        Button {
                            showDiffSheet = true
                        } label: {
                            Label(L("Im Vergleich öffnen"), systemImage: "rectangle.split.2x1")
                        }
                        .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                Divider()
            }

            ScrollView {
                if activeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(L("Noch kein Text für diesen Abschnitt vorhanden."))
                        .flowFont(.body)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                } else {
                    Text(activeText)
                        .appFont(size: 14, design: .serif)
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                }
            }
            .scrollIndicators(.visible)

            if let error = previewPlayer.errorMessage {
                Text(error)
                    .flowFont(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }

            Divider()
            footer
        }
        .resizableSheet(preferred: CGSize(width: 720, height: 560), floor: CGSize(width: 520, height: 400))
        .background { PaperPage() }
        .onAppear {
            if chapter.summarizedText != nil && isProcessingMode {
                selectedTab = .summary
            }
        }
        .onDisappear { previewPlayer.stop() }
        .sheet(isPresented: $showDiffSheet) {
            SummaryDiffView(
                chapterTitle: chapter.title,
                originalText: cleanOriginalText,
                summaryText: ImageDescriptionMarker.unwrap(chapter.summarizedText ?? "")
            )
        }
    }

    private var header: some View {
        let chars = activeText.count
        let words = activeText.split(whereSeparator: \.isWhitespace).count
        let minutes = max(1, Int((Double(chars) / 950.0 / max(book.speechSpeed, 0.25)).rounded()))
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                if let group = chapter.groupTitle, !group.isEmpty {
                    Text(group)
                        .flowFont(.caption2, weight: .semibold)
                        .foregroundStyle(.tint)
                        .textCase(.uppercase)
                        .tracking(0.8)
                }
                Text(chapter.title)
                    .appFont(size: 20, weight: .semibold, design: .serif)
                    .lineLimit(2)
                Text(String(format: L("%d Wörter · %d Zeichen · ca. %d Min."), words, chars, minutes))
                    .flowFont(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            Button {
                previewPlayer.stop()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .appFont(size: 12, weight: .bold)
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(L("Schließen"))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                if previewPlayer.isPlaying || previewPlayer.isGenerating {
                    previewPlayer.stop()
                } else {
                    var previewSettings = settingsStore.settings
                    previewSettings.voicePreviewSentenceCount = 1
                    previewSettings.voicePreviewMaxCharacters = 220
                    let spoken = PipelineController.spokenText(for: chapter, book: book, settings: previewSettings)
                    previewPlayer.preview(
                        text: spoken.isEmpty ? activeText : spoken,
                        engineID: book.engineID,
                        voice: book.voice,
                        speed: book.speechSpeed,
                        settings: previewSettings
                    )
                }
            } label: {
                if previewPlayer.isGenerating {
                    Label(L("Erzeuge Probe …"), systemImage: "waveform")
                } else if previewPlayer.isPlaying {
                    Label(L("Stopp"), systemImage: "stop.fill")
                } else {
                    Label(L("Anfang vorhören"), systemImage: "play.fill")
                }
            }
            .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
            .disabled(activeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if let onToggleNarration {
                Button {
                    onToggleNarration(narrationExcluded)
                } label: {
                    Label(
                        narrationExcluded ? L("Wieder vorlesen") : L("Nicht vorlesen"),
                        systemImage: narrationExcluded ? "speaker.wave.2" : "speaker.slash"
                    )
                }
                .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
            }

            if let onOpenSplitEditor {
                Button {
                    previewPlayer.stop()
                    dismiss()
                    onOpenSplitEditor()
                } label: {
                    Label(L("Im Kapitel-Editor öffnen"), systemImage: "book.pages")
                }
                .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
            }

            Spacer()

            Button(L("Fertig")) {
                previewPlayer.stop()
                dismiss()
            }
            .buttonStyle(FlowButtonStyle(variant: .prominent, size: .small))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}
