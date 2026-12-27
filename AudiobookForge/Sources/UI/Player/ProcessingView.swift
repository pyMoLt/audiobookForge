import SwiftUI

struct ProcessingView: View {
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(PipelineController.self) private var pipelineController
    @Environment(\.colorScheme) private var colorScheme
    @Environment(SettingsStore.self) private var settingsStore
    let bookID: UUID

    @State private var expandedGroups: Set<String>?
    @State private var previewChapterID: UUID?
    @State private var showVoicePopover = false
    @State private var showVoiceGallery = false

    private var book: BookProject? { libraryStore.book(id: bookID) }

    var body: some View {
        if let book {
            let progress = pipelineController.progress[bookID]
            let isRunning = pipelineController.isRunning(bookID)
            let isLLMPhase = progress.map { $0.stage == .describingImages || $0.stage == .summarizing } ?? false
            let sorted = book.sortedChapters
            let groups = ChapterOutlineGroup.make(sorted)
            let hasCollapsibleGroups = groups.count > 1 && groups.contains(where: { $0.title != nil })
            let expanded = resolvedExpandedGroups(groups: groups, chapters: sorted)
            let allExpanded = hasCollapsibleGroups && groups.allSatisfy { expanded.contains($0.id) }

            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    workshopHeader(book)

                    if let error = book.lastErrorMessage, book.status == .paused || book.status == .failed {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Unterbrochen")
                                    .flowFont(.headline)
                                    .foregroundStyle(Color.orange)
                                Text(error)
                                    .flowFont(.callout)
                                    .foregroundStyle(.primary)
                            }
                            Spacer()
                        }
                        .padding(16)
                        .background(Color.orange.opacity(colorScheme == .dark ? 0.22 : 0.10), in: RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous))
                    }

                    if let progress {
                        RunProgressPanel(progress: progress)
                        if settingsStore.settings.loadingQuipsEnabled, isRunning {
                            LoadingQuipLine()
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("Inhalt")
                                .appFont(size: 24, weight: .semibold, design: .serif)
                            Text(contentsSummaryText(book: book, progress: progress))
                                .flowFont(.callout)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if hasCollapsibleGroups {
                                Button {
                                    withAnimation(.snappy(duration: 0.2)) {
                                        expandedGroups = allExpanded ? [] : Set(groups.map(\.id))
                                    }
                                } label: {
                                    Label(
                                        allExpanded ? L("Alle zuklappen") : L("Alle aufklappen"),
                                        systemImage: allExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical"
                                    )
                                }
                                .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                            }
                        }

                        if isLLMPhase, settingsStore.settings.trenchRunEnabled, let progress {
                            let stepsDone = progress.stage == .describingImages ? progress.imagesDone : progress.llmCallsDone
                            let stepsTotal = progress.stage == .describingImages ? progress.imagesTotal : progress.llmCallsTotal
                            TrenchRunTimeline(
                                stage: progress.stage,
                                fraction: progress.phaseFraction,
                                stepsDone: stepsDone,
                                stepsTotal: stepsTotal,
                                isRunning: isRunning
                            )
                            .padding(14)
                            .flowSurface(cornerRadius: Theme.Radius.card)
                        } else {
                            ChapterTimelineView(chapters: book.chapters)
                                .padding(14)
                                .flowSurface(cornerRadius: Theme.Radius.card)
                        }

                        LazyVStack(spacing: 0) {
                            ForEach(groups) { group in
                                let isOpen = group.title == nil || !hasCollapsibleGroups || expanded.contains(group.id)
                                if let groupTitle = group.title, !groupTitle.isEmpty {
                                    let slice = sorted[group.range]
                                    let doneCount = slice.filter { $0.audioStatus == .ready }.count
                                    Button {
                                        toggleGroup(group, groups: groups, chapters: sorted)
                                    } label: {
                                        HStack(spacing: 8) {
                                            if hasCollapsibleGroups {
                                                Image(systemName: "chevron.right")
                                                    .appFont(size: 10, weight: .bold)
                                                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                                                    .foregroundStyle(.tertiary)
                                                    .frame(width: 14)
                                            }
                                            Text(groupTitle)
                                                .flowFont(.caption, weight: .semibold)
                                                .foregroundStyle(.secondary)
                                                .textCase(.uppercase)
                                                .tracking(0.8)
                                                .lineLimit(1)
                                            Spacer()
                                            Text("\(doneCount)/\(slice.count)")
                                                .flowFont(.caption)
                                                .monospacedDigit()
                                                .foregroundStyle(.tertiary)
                                        }
                                        .padding(.horizontal, 18)
                                        .padding(.top, group.range.lowerBound == 0 ? 6 : 14)
                                        .padding(.bottom, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!hasCollapsibleGroups)
                                }
                                if isOpen {
                                    ForEach(group.range, id: \.self) { index in
                                        let chapter = sorted[index]
                                        ChapterProgressRow(index: index, chapter: chapter) {
                                            previewChapterID = chapter.id
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 8)
                        .flowSurface(cornerRadius: Theme.Radius.card)
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 26)
                .frame(maxWidth: 980, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectHidden(true, for: .top)
            .scrollIndicators(.never)
            .navigationTitle(book.title)
            .sheet(isPresented: Binding(
                get: { previewChapterID != nil },
                set: { if !$0 { previewChapterID = nil } }
            )) {
                if let id = previewChapterID, let ch = book.chapters.first(where: { $0.id == id }) {
                    ChapterTextPreviewSheet(chapter: ch, book: book, isProcessingMode: true)
                }
            }
            .sheet(isPresented: $showVoiceGallery) {
                VoiceGalleryView(
                    onSelect: { voiceID in
                        updateNarrator(engine: voiceID.engine, voice: voiceID.voice)
                    },
                    currentVoice: VoiceID(engine: book.engineID, voice: book.voice),
                    languageCode: book.outputLanguageCode,
                    previewText: RevoiceSheet.previewPassage(of: book, settings: settingsStore.settings)
                )
            }
        } else {
            EmptyStateCard(systemImage: "questionmark.folder", title: "Buch nicht gefunden")
        }
    }

    /// Phase-aware subtitle beside "Inhalt": reflects image pass, LLM condensing, or TTS narration.
    private func contentsSummaryText(book: BookProject, progress: RunProgress?) -> String {
        if let stage = progress?.stage {
            switch stage {
            case .describingImages:
                if let total = progress?.imagesTotal, total > 0 {
                    return String(format: L("%d von %d Abbildungen beschrieben"), progress?.imagesDone ?? 0, total)
                }
                return L("Abbildungen werden geprüft …")
            case .summarizing:
                if let total = progress?.llmCallsTotal, total > 0 {
                    return String(format: L("%d von %d Abschnitten verdichtet"), progress?.llmCallsDone ?? 0, total)
                }
                return L("Kapitel werden verdichtet …")
            default:
                break
            }
        }
        let ready = book.chapters.filter { $0.audioStatus == .ready }.count
        return String(format: L("%d von %d Kapiteln eingesprochen"), ready, book.chapters.count)
    }

    private func updateNarrator(engine: TTSEngineID, voice: String) {
        guard var updated = libraryStore.book(id: bookID) else { return }
        updated.engineID = engine
        updated.voice = voice
        updated.speechSpeed = settingsStore.settings.defaultSpeed(for: engine)
        libraryStore.upsert(updated)
    }

    private func updateNarratorSpeed(_ speed: Double) {
        guard var updated = libraryStore.book(id: bookID) else { return }
        updated.speechSpeed = min(max((speed * 20).rounded() / 20, 0.70), 1.60)
        libraryStore.upsert(updated)
    }

    private func resolvedExpandedGroups(groups: [ChapterOutlineGroup], chapters: [Chapter]) -> Set<String> {
        if let expandedGroups { return expandedGroups }
        if chapters.count <= ChapterOutlineGroup.collapseThreshold {
            return Set(groups.map(\.id))
        }
        if let activeIdx = chapters.firstIndex(where: { $0.audioStatus == .synthesizing || $0.audioStatus == .summarizing }),
           let activeGroup = groups.first(where: { $0.range.contains(activeIdx) }) {
            return [activeGroup.id]
        }
        return groups.first.map { [$0.id] } ?? []
    }

    private func toggleGroup(_ group: ChapterOutlineGroup, groups: [ChapterOutlineGroup], chapters: [Chapter]) {
        var current = resolvedExpandedGroups(groups: groups, chapters: chapters)
        if current.contains(group.id) { current.remove(group.id) } else { current.insert(group.id) }
        withAnimation(.snappy(duration: 0.2)) { expandedGroups = current }
    }

    /// The book being made: its cover fills up like fresh ink.
    private func workshopHeader(_ book: BookProject) -> some View {
        let fraction = pipelineController.progress[bookID]?.overallFraction ?? 0
        let isRunning = pipelineController.isRunning(bookID)
        return HStack(alignment: .center, spacing: 26) {
            ZStack(alignment: .bottom) {
                BookCoverView(book: book, width: 130)
                    .saturation(0.25 + 0.75 * fraction)
                // Ink rising.
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor.opacity(0), Color.white.opacity(0.35)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 130, height: (130 / 0.72) * (1 - fraction))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .blendMode(.screen)
                    .allowsHitTesting(false)
            }
            .frame(width: 130, height: 130 / 0.72)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                ProgressRing(fraction: fraction, lineWidth: 4)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(.regularMaterial))
                    .offset(x: 14, y: 14)
            }
            .animation(.easeInOut(duration: 0.6), value: fraction)

            VStack(alignment: .leading, spacing: 8) {
                Text(book.status == .paused ? L("In der Werkstatt · pausiert") : (isRunning ? L("In der Werkstatt") : L("Wird vorbereitet")))
                    .flowFont(.caption, weight: .semibold)
                    .foregroundStyle(book.status == .paused ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.tint))
                    .textCase(.uppercase)
                    .tracking(1.1)
                Text(book.title)
                    .appFont(size: 28, weight: .semibold, design: .serif)
                    .lineLimit(3)
                if !book.author.isEmpty {
                    Text(book.author).flowFont(.title3, weight: .regular).foregroundStyle(.secondary)
                }
                // Before TTS synthesis begins (during extraction, image pass, or LLM
                // condensing), the user can still switch the narrator voice live.
                if let stage = pipelineController.progress[bookID]?.stage,
                   [.extracting, .describingImages, .summarizing].contains(stage) {
                    preSynthesisVoiceBar(book)
                }
                HStack(spacing: 10) {
                    if book.status == .paused || book.status == .failed {
                        Button {
                            pipelineController.resumeProcessing(bookID: bookID)
                        } label: {
                            Label("Fortsetzen", systemImage: "play.fill")
                        }
                        .buttonStyle(FlowButtonStyle(variant: .prominent, size: .large))
                    } else if isRunning {
                        Button {
                            pipelineController.pauseProcessing(bookID: bookID)
                        } label: {
                            Label("Pausieren", systemImage: "pause.fill")
                        }
                        .buttonStyle(FlowButtonStyle(variant: .secondary, size: .large))
                    }
                    Button(role: .destructive) {
                        pipelineController.cancelProcessing(bookID: bookID)
                    } label: {
                        Label("Abbrechen", systemImage: "xmark")
                    }
                    .buttonStyle(FlowButtonStyle(variant: .destructive, size: .large))
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
    }

    private func preSynthesisVoiceBar(_ book: BookProject) -> some View {
        let currentID = VoiceID(engine: book.engineID, voice: book.voice)
        let profile = VoiceCatalog.profile(for: currentID)
        let clone = VoiceCloneStore.shared.clone(forVoice: book.voice)
        let displayName = clone?.name ?? profile?.displayName ?? book.voice
        return HStack(spacing: 8) {
            Image(systemName: "person.wave.2")
                .foregroundStyle(.tint)
                .appFont(size: 12)
            Text(String(format: L("Sprecher: %@ (%@)"), displayName, book.engineID.shortName))
                .flowFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)
            Button {
                showVoicePopover.toggle()
            } label: {
                Text(L("Stimme ändern"))
                    .flowFont(.caption, weight: .semibold)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(.tint.opacity(0.14)))
                    .foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showVoicePopover, arrowEdge: .bottom) {
                VoiceQuickPickerPopover(
                    selectedVoice: Binding(
                        get: { VoiceID(engine: book.engineID, voice: book.voice) },
                        set: { voiceID in
                            updateNarrator(engine: voiceID.engine, voice: voiceID.voice)
                        }
                    ),
                    languageCode: book.outputLanguageCode,
                    allowLanguageSwitch: true,
                    previewText: RevoiceSheet.previewPassage(of: book, settings: settingsStore.settings),
                    previewLanguageCode: book.outputLanguageCode,
                    onOpenGallery: {
                        showVoicePopover = false
                        showVoiceGallery = true
                    },
                    onDismiss: { showVoicePopover = false }
                )
            }
            HStack(spacing: 4) {
                Button {
                    updateNarratorSpeed(book.speechSpeed - 0.05)
                } label: {
                    Image(systemName: "minus")
                        .appFont(size: 9, weight: .bold)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .disabled(book.speechSpeed <= 0.71)
                Text(String(format: "%.2f×", book.speechSpeed))
                    .flowFont(.caption, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 36)
                Button {
                    updateNarratorSpeed(book.speechSpeed + 0.05)
                } label: {
                    Image(systemName: "plus")
                        .appFont(size: 9, weight: .bold)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .disabled(book.speechSpeed >= 1.59)
            }
            .help(L("Sprechtempo"))
        }
        .padding(.top, 2)
    }
}

private struct ChapterProgressRow: View {
    let index: Int
    let chapter: Chapter
    var onSelect: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                statusIcon
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chapter.title)
                        .appFont(size: 14, design: .serif)
                        .foregroundStyle(chapter.audioStatus == .pending ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .lineLimit(2)
                    if let error = chapter.lastError {
                        Text(error).flowFont(.caption).foregroundStyle(.red)
                    }
                }
                .layoutPriority(1)
                DottedLeader().frame(minWidth: 16)
                if hovering {
                    Image(systemName: "eye")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let duration = chapter.audioDurationSeconds {
                    Text(ListeningTimeFormatter.clock(duration))
                        .flowFont(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                } else {
                    Text("\(index + 1)")
                        .flowFont(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hovering ? 0.04 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(L("Klicken für Text- & Fortschrittsvorschau"))
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch chapter.audioStatus {
        case .pending:
            Image(systemName: "circle.dotted").foregroundStyle(.tertiary)
        case .summarizing, .synthesizing:
            Image(systemName: "bookmark.fill")
                .foregroundStyle(.tint)
        case .ready:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}

/// Live run progress: overall bar with percent/ETA, phase stepper, the
/// current phase's details, and a clean localized tail of the run log.
private struct RunProgressPanel: View {
    let progress: RunProgress

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int((progress.overallFraction * 100).rounded())) %")
                        .appFont(size: 40, weight: .semibold, design: .serif)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        if let total = progress.estimatedTotalRemainingSeconds {
                            Text(String(format: L("Fertig in ca. %@"), DurationFormatter.short(total)))
                                .font(.headline)
                            Text(String(format: L("um %@ Uhr"), Date().addingTimeInterval(total).formatted(date: .omitted, time: .shortened)))
                                .foregroundStyle(.secondary)
                        }
                        Text(String(format: L("Verstrichen %@"), DurationFormatter.short(progress.elapsed)))
                            .foregroundStyle(.secondary)
                        if let remaining = progress.estimatedRemainingSeconds {
                            Text(String(format: L("Aktuelle Phase noch ca. %@"), DurationFormatter.short(remaining)))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                    .monospacedDigit()
                }
                FlowProgressBar(fraction: progress.overallFraction, height: 10)

                phaseStepper

                phaseDetails

                if !progress.recentLog.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(progress.recentLog.suffix(6).enumerated()), id: \.offset) { _, line in
                            Text(cleanTerminalLine(line))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(22)
            .flowSurface(cornerRadius: Theme.Radius.card)
        }
    }

    /// Normalizes indented log prefixes (e.g. `    -> `) into crisp bullets for the mini-terminal.
    private func cleanTerminalLine(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("-> ") {
            return "› " + trimmed.dropFirst(3)
        }
        return trimmed
    }

    private var phaseStepper: some View {
        let currentIndex = progress.phases.firstIndex { $0.stage == progress.stage }
        return HStack(spacing: 6) {
            ForEach(Array(progress.phases.enumerated()), id: \.offset) { index, phase in
                let isDone = progress.stage == .done || (currentIndex.map { index < $0 } ?? false)
                let isCurrent = index == currentIndex
                HStack(spacing: 4) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : (isCurrent ? "circle.inset.filled" : "circle"))
                        .foregroundStyle(isDone || isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    Text(Self.bookPhaseName(phase.stage))
                        .flowFont(.callout, weight: isCurrent ? .semibold : .regular)
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                }
                if index < progress.phases.count - 1 {
                    Rectangle().fill(Color.secondary.opacity(0.3)).frame(height: 1).frame(maxWidth: 24)
                }
            }
        }
    }

    @ViewBuilder
    private var phaseDetails: some View {
        switch progress.stage {
        case .describingImages:
            detailRow(
                title: L("Bildpass"),
                value: String(format: L("%d von %d Abbildungen"), progress.imagesDone, progress.imagesTotal),
                fraction: progress.phaseFraction
            )
        case .summarizing:
            VStack(alignment: .leading, spacing: 6) {
                detailRow(
                    title: L("KI-Zusammenfassung"),
                    value: progress.llmCallsTotal > 0
                        ? String(format: L("%d/%d Aufrufe · %dk/%dk Zeichen"), progress.llmCallsDone, progress.llmCallsTotal, progress.llmCharactersDone / 1000, progress.llmCharactersTotal / 1000)
                        : progress.detail,
                    fraction: progress.llmCallsTotal > 0 ? progress.phaseFraction : nil
                )
                if let tps = progress.llmTokensPerSecond {
                    Text(
                        progress.llmParallelStreams > 1
                            ? String(format: L("Generierung: %.0f Tokens/s (%d× parallel)"), tps, progress.llmParallelStreams)
                            : String(format: L("Generierung: %.0f Tokens/s"), tps)
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
        case .synthesizing:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(progress.sortedActiveChapters, id: \.index) { chapter in
                    detailRow(
                        title: String(format: L("Kapitel %d"), chapter.index + 1),
                        value: workerDetail(chapter),
                        fraction: chapter.fraction
                    )
                }
                HStack(spacing: 16) {
                    Text(String(format: L("Kapitel %d von %d fertig"), progress.chaptersCompleted, progress.chapterCount))
                    Text(String(format: L("Audio: %@ von ca. %@"), DurationFormatter.short(progress.producedAudioSeconds), DurationFormatter.short(progress.estimatedTotalAudioSeconds)))
                    if let rtf = progress.realTimeFactor {
                        Text(String(format: L("%.1f× Echtzeit"), 1 / max(rtf, 0.001)))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        case .packaging:
            detailRow(title: L("Verpacken"), value: progress.detail, fraction: nil)
        default:
            if !progress.detail.isEmpty { Text(progress.detail).font(.callout) }
        }
    }

    /// The making of a book, in book words.
    static func bookPhaseName(_ stage: PipelineStage) -> String {
        switch stage {
        case .extracting: return L("Lesen")
        case .describingImages: return L("Bilder")
        case .summarizing: return L("Verdichten")
        case .synthesizing: return L("Einsprechen")
        case .packaging: return L("Binden")
        case .done: return L("Fertig")
        case .failed: return L("Fehler")
        }
    }

    private func workerDetail(_ chapter: RunProgress.ChapterProgress) -> String {
        var parts = [chapter.title]
        if let planned = chapter.plannedSegments {
            parts.append(String(format: L("Segment %d/%d"), chapter.segmentsDone, planned))
        }
        return parts.joined(separator: " · ")
    }

    private func detailRow(title: String, value: String, fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).flowFont(.body, weight: .semibold)
                Text(value).flowFont(.body).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if let fraction {
                    Text("\(Int((fraction * 100).rounded())) %").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let fraction {
                FlowProgressBar(fraction: fraction, height: 5)
            } else {
                ProgressView().progressViewStyle(.linear).tint(.accentColor)
            }
        }
    }
}
