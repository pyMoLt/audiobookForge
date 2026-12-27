import SwiftUI

/// Settings: one page per area, chosen in the main sidebar
/// (`SettingsPane`). Every page is built from the same pill rows; switching
/// pages turns the page like a book. Nothing appears twice — the earlier
/// screens showed the document type in three places and "Galerie öffnen"
/// four times.
struct SettingsView: View {
    var pane: SettingsPane = .voices
    var onSelectPane: ((SettingsPane) -> Void)? = nil

    init(pane: SettingsPane = .voices, onSelectPane: ((SettingsPane) -> Void)? = nil) {
        self.pane = pane
        self.onSelectPane = onSelectPane
    }

    /// Every settings field appears in exactly one area (
    /// nothing is lost; the mirror test walks this mapping).
    static let settingsBuckets: [(name: String, fields: [String])] = [
        ("Stimmen", ["defaultVoiceDE", "defaultVoiceEN", "defaultVoicesByLanguage", "preferredCloneEngine", "voicePreviewSentenceCount", "voicePreviewMaxCharacters", "autoSelectEngineByLanguage", "ttsEngine", "phononVoice", "pocketVoice", "kokoroVoice", "piperVoice", "kokoroGermanVoice", "supertonicVoice", "mlxAudioVoices"]),
        ("Sprechfluss", ["sentencePauseMs", "paragraphPauseMs", "headingPauseMs", "listItemPauseMs", "figurePauseMs", "chapterLeadInMs", "chapterTailMs", "pauseJitterPercent", "naturalPauseRhythm", "pauseVariationMs", "kokoroSpeed", "kokoroGermanSpeed", "kokoroThorstenSpeed", "piperSpeed", "piperNoiseScale", "piperNoiseW", "supertonicSpeed", "supertonicPauseSeconds", "phononSpeed", "phononTemperature", "pocketTemperature", "phononEnglish31m", "phononRefinementSteps", "pocketHighQuality", "supertonicSteps", "supertonicChunkCharacters", "omniVoiceSteps", "reverbMaxSegmentCharacters", "reverbDiffusionSteps"]),
        ("Ausgabe", ["defaultOutputFormat", "outputBaseFolderPath", "outputFolderTemplate", "mp3Quality", "aacBitrateKbps", "loudnessNormalizationEnabled", "loudnessMode", "audioEnhancementEnabled", "audioEnhancementStrength", "audioDefaultsRevision", "loudnessTargetLUFS", "loudnessTruePeakDB", "loudnessRangeLU", "keepChapterAudioAfterPackaging", "bundleM4BChaptersByGroup"]),
        ("Textaufbereitung", ["stripRecurringHeadersFooters", "includeFootnotes", "minimumChapterCharacters", "targetChapterCharacters", "excludeBackMatterSections", "defaultDocumentType", "bookTuning", "paperTuning", "reportTuning", "autoSplitEnabled", "autoSplitTargetCharacters", "autoSplitMaxChapterCharacters", "boxLabelHandling", "speakHeadingNumbers"]),
        ("KI & Zusammenfassung", ["llmProvider", "llmBaseURL", "llmAPIKey", "llmModel", "omlxBaseURL", "omlxAPIKey", "omlxModel", "customLLMBaseURL", "customLLMModel", "omlxVisionModel", "lmStudioVisionModel", "customLLMVisionModel", "omlxGeneration", "lmStudioGeneration", "customLLMGeneration", "llmPerModelGeneration", "llmModelProfiles", "llmSchemaOptOutModels", "llmContextLimitTokens", "llmRequestTimeoutSeconds", "llmConnectionTimeoutSeconds", "autoStartOMLX", "autoUnloadOMLXAfterPass", "autoStartLMStudio", "autoUnloadLMStudioAfterPass", "promptTemplates", "summarizationChunkCharacterBudget", "aiChapterMaxCharacters", "minAIChapterCharacters", "aiChapterContinuityEnabled", "summarizationBatchTolerance"]),
        ("Bilder", ["llmVisionTimeoutSeconds", "llmVisionThinkingMode", "visionEndpointMode", "visionProvider", "visionBaseURL", "visionAPIKey", "visionModel", "describeImagesWithVisionModel", "minimumImageDimensionForVisionPass", "imageDescriptionScope", "minimumImageAreaPercent", "minimumImageKilobytes", "maximumImageAspectRatio", "detectVectorFigures", "removeFigureLabelText", "keepFigureCaptions", "removeCrossReferences", "imageDescriptionLabel"]),
        ("Erscheinungsbild", ["appearanceMode", "textSizeStep", "accent", "appIconStyle", "glassIntensity", "motionMode", "flowBackgroundEnabled", "sidebarGrouping", "appLanguage", "soundEffectsEnabled", "owlPostEnabled", "loadingQuipsEnabled", "lesserDogEnabled", "trenchRunEnabled", "pixelMode", "unlockedAchievements", "dogPets"]),
        ("Engines & Downloads", []),
        ("Leistung", ["powerModeOnAdapter", "powerModeOnBattery", "hardwareMemoryTier", "saverPowerBudget", "saverOMLXPowerLimitWatts", "ttsParallelWorkers", "ttsWorkersByEngine", "v5SpeedDefaultsRevision", "omlxParallelRequests", "lmStudioParallelRequests", "customLLMParallelRequests", "visionParallelRequests", "ramWatchdog", "ramWatchdogEnabled", "ramWatchdogAuto", "ramWatchdogManualLimitGB", "speicher"]),
        ("Diagnose", ["dependencyPathOverrides", "kokoroModelRepo"]),
    ]

    @Environment(SettingsStore.self) private var settingsStore
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// Page lying underneath (the destination when turning forward).
    @State private var basePane: SettingsPane?
    /// Page currently curling over the spine, on top of everything.
    @State private var turningPane: SettingsPane?
    /// 0 = flat on top of stack, 1 = completely turned past the left spine.
    @State private var curlProgress: Double = 0
    @State private var isDraggingTurn = false
    @State private var dragTargetPane: SettingsPane?
    @State private var dragForward = true
    @State private var skipNextOnChangeTurn = false
    @State private var hoveringNextCorner = false
    @State private var hoveringPrevCorner = false

    private var reduceMotion: Bool {
        systemReduceMotion || settingsStore.settings.motionMode != .system
    }

    private var nextPane: SettingsPane? {
        let all = SettingsPane.allCases
        guard let i = all.firstIndex(of: pane), i + 1 < all.count else { return nil }
        return all[i + 1]
    }

    private var previousPane: SettingsPane? {
        let all = SettingsPane.allCases
        guard let i = all.firstIndex(of: pane), i > 0 else { return nil }
        return all[i - 1]
    }

    var body: some View {
        let base = basePane ?? pane
        GeometryReader { geo in
            ZStack {
                page(base)
                    .overlay {
                        // Soft ambient shadow cast onto the underlying page mid-turn.
                        let shade = turningPane == nil ? 0.0 : sin(min(max(curlProgress, 0), 1) * .pi) * (colorScheme == .dark ? 0.24 : 0.12)
                        Color.black.opacity(shade)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                            .allowsHitTesting(false)
                    }
                    .zIndex(0)

                if let turningPane {
                    page(turningPane)
                        .modifier(OrganicPageCurlModifier(
                            progress: curlProgress,
                            size: geo.size,
                            isDark: colorScheme == .dark,
                            reduceMotion: reduceMotion
                        ))
                        .allowsHitTesting(false)
                        .zIndex(1)
                }

                // Interactive edge strips & subtle corner cues: drag OR 1-click to turn.
                if onSelectPane != nil {
                    if let next = nextPane {
                        edgeTurnHandle(forward: true, target: next, width: geo.size.width)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                            .zIndex(2)
                    }
                    if let prev = previousPane {
                        edgeTurnHandle(forward: false, target: prev, width: geo.size.width)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .zIndex(2)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .padding(.top, 4)
        .navigationTitle(pane.title)
        .onChange(of: pane) { old, new in
            if skipNextOnChangeTurn {
                skipNextOnChangeTurn = false
                return
            }
            turn(from: old, to: new)
        }
    }

    private func page(_ pane: SettingsPane) -> some View {
        SettingsPage(pane: pane)
            .background { PaperPage() }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
    }

    /// Subtle right/left margin strip: drag to peel the page interactively, or
    /// click the quiet bottom corner button for an instant 1-click page turn.
    private func edgeTurnHandle(forward: Bool, target: SettingsPane, width: CGFloat) -> some View {
        let isHovered = forward ? hoveringNextCorner : hoveringPrevCorner
        return ZStack(alignment: forward ? .bottomTrailing : .bottomLeading) {
            Color.clear
                .frame(width: 26)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            handleEdgeDrag(value: value, forward: forward, target: target, pageWidth: width)
                        }
                        .onEnded { value in
                            finishEdgeDrag(value: value, forward: forward, target: target, pageWidth: width)
                        }
                )
            Button {
                onSelectPane?(target)
            } label: {
                HStack(spacing: 4) {
                    if !forward {
                        Image(systemName: "chevron.left")
                            .appFont(size: 10, weight: .semibold)
                    }
                    if isHovered {
                        Text(target.title)
                            .flowFont(.caption2, weight: .medium)
                            .transition(.opacity)
                    }
                    if forward {
                        Image(systemName: "chevron.right")
                            .appFont(size: 10, weight: .semibold)
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, isHovered ? 10 : 7)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.primary.opacity(isHovered ? 0.08 : 0.03)))
                .padding(10)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.16)) {
                    if forward { hoveringNextCorner = hovering } else { hoveringPrevCorner = hovering }
                }
            }
            .help(forward
                  ? String(format: L("Nächste Seite (%@) — klicken oder am Rand ziehen"), target.title)
                  : String(format: L("Vorherige Seite (%@) — klicken oder am Rand ziehen"), target.title))
        }
    }

    private func handleEdgeDrag(value: DragGesture.Value, forward: Bool, target: SettingsPane, pageWidth: CGFloat) {
        let span = max(pageWidth * 0.68, 220)
        if !isDraggingTurn {
            let validDirection = forward ? value.translation.width < -4 : value.translation.width > 4
            guard validDirection else { return }
            isDraggingTurn = true
            dragForward = forward
            dragTargetPane = target
            if forward {
                basePane = target
                turningPane = pane
            } else {
                basePane = pane
                turningPane = target
            }
        }
        guard dragForward == forward else { return }
        if forward {
            curlProgress = min(max(-value.translation.width / span, 0), 1)
        } else {
            curlProgress = min(max(1.0 - value.translation.width / span, 0), 1)
        }
    }

    private func finishEdgeDrag(value: DragGesture.Value, forward: Bool, target: SettingsPane, pageWidth: CGFloat) {
        guard isDraggingTurn, dragForward == forward else { return }
        isDraggingTurn = false
        let span = max(pageWidth * 0.68, 220)
        let shouldCommit: Bool = forward
            ? (curlProgress > 0.28 || -value.predictedEndTranslation.width > span * 0.42)
            : (curlProgress < 0.72 || value.predictedEndTranslation.width > span * 0.42)

        let finishAnimation: Animation = reduceMotion
            ? .easeOut(duration: 0.18)
            : .spring(response: 0.44, dampingFraction: 0.86)

        if shouldCommit {
            skipNextOnChangeTurn = true
            onSelectPane?(target)
            withAnimation(finishAnimation) {
                curlProgress = forward ? 1.0 : 0.0
            } completion: {
                basePane = target
                turningPane = nil
                curlProgress = 0
                dragTargetPane = nil
            }
        } else {
            withAnimation(finishAnimation) {
                curlProgress = forward ? 0.0 : 1.0
            } completion: {
                basePane = pane
                turningPane = nil
                curlProgress = 0
                dragTargetPane = nil
            }
        }
    }

    /// Forward: the current page lifts at its right corner and curls organically
    /// over the spine, revealing the next page underneath. Backward: the previous
    /// page uncurls from the spine back onto the stack.
    private func turn(from old: SettingsPane, to new: SettingsPane) {
        let order = SettingsPane.allCases
        let forward = (order.firstIndex(of: new) ?? 0) >= (order.firstIndex(of: old) ?? 0)
        let anim: Animation = reduceMotion
            ? .easeInOut(duration: 0.2)
            : .spring(response: 0.54, dampingFraction: 0.85)
        if forward {
            basePane = new
            turningPane = old
            curlProgress = 0
            withAnimation(anim) {
                curlProgress = 1.0
            } completion: {
                guard !isDraggingTurn else { return }
                basePane = new
                turningPane = nil
                curlProgress = 0
            }
        } else {
            basePane = old
            turningPane = new
            curlProgress = 1.0
            withAnimation(anim) {
                curlProgress = 0.0
            } completion: {
                guard !isDraggingTurn else { return }
                basePane = new
                turningPane = nil
                curlProgress = 0
            }
        }
    }
}

/// Organic pure-SwiftUI cylindrical page-curl modifier: peels the page
/// along a slightly diagonal fold line from right edge to left spine with a
/// rolling paper-back flap, specular crest highlight, inner crease shade and
/// travelling drop shadow — zero Metal toolchain needed, 120fps, smooth for
/// both 1-click spring turns and live trackpad/mouse dragging.
private struct OrganicPageCurlModifier: ViewModifier, @preconcurrency Animatable {
    var progress: Double
    let size: CGSize
    let isDark: Bool
    let reduceMotion: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(max(progress, 0), 1)
        if reduceMotion {
            content.opacity(1.0 - p)
        } else {
            let width = max(size.width, 1)
            let mid = sin(p * .pi)
            let edgeFade = min(1.0, p / 0.06) * min(1.0, (1.0 - p) / 0.08)
            // Fold sweeps smoothly from right edge (width) to past left spine.
            let foldX = width * (1.0 - p)
            // Natural slight corner lead: bottom leads top by a few degrees mid-turn.
            let skew = min(width * 0.08, 56) * mid
            // Rolled-over back flap width grows as the page lifts, then tucks into the spine.
            let flapWidth = min(width * 0.24, max(28, width * 0.22 * mid + 20 * p))
            let paperBack = isDark
                ? Color(red: 0.148, green: 0.142, blue: 0.135)
                : Color(red: 0.968, green: 0.954, blue: 0.928)

            ZStack(alignment: .leading) {
                // 1. Turning front page, peeled away cleanly along the curved diagonal fold.
                content
                    .overlay {
                        // Gentle curvature shading approaching the fold ridge.
                        LinearGradient(
                            colors: [.clear, .clear, Color.black.opacity((isDark ? 0.22 : 0.11) * edgeFade)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: max(foldX + skew, 1))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .allowsHitTesting(false)
                    }
                    .mask(PagePeelMask(foldX: foldX, skew: skew))
                    // Subtle micro-arch lift near the spine as the sheet bends.
                    .rotation3DEffect(
                        .degrees(-6.5 * mid),
                        axis: (x: 0, y: 1, z: 0),
                        anchor: .leading,
                        perspective: 0.45
                    )

                // 2. Travelling cast shadow falling onto the next page to the right of the curl.
                if edgeFade > 0.01 {
                    LinearGradient(
                        colors: [Color.black.opacity((isDark ? 0.36 : 0.20) * edgeFade), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 44 + 28 * mid)
                    .offset(x: foldX - skew * 0.25)
                    .allowsHitTesting(false)
                }

                // 3. Curled-over paper reverse flap with specular ridge & crease shadow.
                if edgeFade > 0.01 {
                    let flapLeading = foldX - flapWidth
                    ZStack {
                        PageFlapShape(skew: skew)
                            .fill(
                                LinearGradient(
                                    stops: [
                                        .init(color: paperBack.opacity(0.96), location: 0.0),
                                        .init(color: isDark ? Color(red: 0.21, green: 0.20, blue: 0.19) : Color(red: 0.995, green: 0.988, blue: 0.972), location: 0.68),
                                        .init(color: paperBack, location: 0.88),
                                        .init(color: isDark ? Color(red: 0.09, green: 0.085, blue: 0.08) : Color(red: 0.86, green: 0.84, blue: 0.80), location: 1.0),
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                        // Subtle edge highlight along the outer lifted paper edge.
                        PageFlapShape(skew: skew)
                            .stroke(Color.white.opacity(isDark ? 0.10 : 0.65), lineWidth: 0.8)
                    }
                    .frame(width: flapWidth)
                    .shadow(color: .black.opacity((isDark ? 0.38 : 0.18) * edgeFade), radius: 14, x: -6, y: 2)
                    .offset(x: flapLeading)
                    .opacity(edgeFade)
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        }
    }
}

/// Mask revealing the still-unturned left portion of the sheet up to the curved diagonal fold.
private struct PagePeelMask: Shape {
    var foldX: CGFloat
    var skew: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(foldX, skew) }
        set { foldX = newValue.first; skew = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let topX = foldX + skew * 0.45
        let bottomX = foldX - skew * 0.55
        let controlX = foldX + skew * 0.28
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: topX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: bottomX, y: rect.maxY),
            control: CGPoint(x: controlX, y: rect.midY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Gently bowed paper-reverse strip rolling across the page along the fold.
private struct PageFlapShape: Shape {
    var skew: CGFloat

    var animatableData: CGFloat {
        get { skew }
        set { skew = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let topOffset = skew * 0.45
        let bottomOffset = -skew * 0.55
        let midBend = skew * 0.28
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + topOffset * 0.6, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX + topOffset, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX + bottomOffset, y: rect.maxY),
            control: CGPoint(x: rect.maxX + midBend, y: rect.midY)
        )
        path.addLine(to: CGPoint(x: rect.minX + bottomOffset * 0.6, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topOffset * 0.6, y: rect.minY),
            control: CGPoint(x: rect.minX + midBend * 0.55, y: rect.midY)
        )
        path.closeSubpath()
        return path
    }
}

/// An opaque sheet of paper: the settings page, the read-along page.
struct PaperPage: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(colorScheme == .dark ? Color(red: 0.115, green: 0.11, blue: 0.105) : Color(red: 0.99, green: 0.982, blue: 0.965))
            // Spine shadow along the bound edge.
            LinearGradient(colors: [Color.black.opacity(colorScheme == .dark ? 0.4 : 0.09), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 30)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.06 : 0.7), lineWidth: 0.7)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.1), radius: 18, y: 8)
    }
}

/// One settings page: book-style chapter heading + the area's rows.
private struct SettingsPage: View {
    let pane: SettingsPane

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                BookPageHeading(
                    overline: pane.group.rawValue,
                    title: pane.title,
                    subtitle: pane.subtitle,
                    systemImage: pane.systemImage
                )
                content
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 30)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectHidden(true, for: .top)
        .scrollIndicators(.never)
        .id(pane)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: DebugAutomation.navigate)) { note in
            if let section = (note.userInfo as? [String: String])?["scrollTo"] { proxy.scrollTo(section, anchor: .top) }
        }
        #endif
        }
    }

    @ViewBuilder
    private var content: some View {
        switch pane {
        case .voices: VoicesSettingsPane()
        case .speech: SpeechSettingsPane()
        case .output: OutputSettingsPane()
        case .text: TextSettingsPane()
        case .ai: AISettingsPane()
        case .images: ImageSettingsTabView()
        case .appearance: AppearanceSettingsSection()
        case .engines: EnginesSettingsPane()
        case .performance: PerformanceSettingsPane()
        case .diagnostics: DiagnosticsTabView()
        }
    }
}

/// Chapter-style heading used by settings pages: icon tile, small-caps
/// overline, serif title.
struct BookPageHeading: View {
    let overline: String
    let title: String
    var subtitle: String? = nil
    var systemImage: String

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            AppIconTile(systemImage: systemImage, size: 58)
            VStack(alignment: .leading, spacing: 4) {
                Text(L(overline))
                    .flowFont(.caption, weight: .semibold)
                    .foregroundStyle(.tint)
                    .textCase(.uppercase)
                    .tracking(1.2)
                Text(L(title))
                    .appFont(size: 30, weight: .semibold, design: .serif)
                if let subtitle {
                    Text(L(subtitle))
                        .flowFont(.body)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Page-turn transition

/// Settings pages turn like the pages of a book, fully opaque.
/// Forward: the current page lifts at its right edge and swings over the
/// spine (left edge) while the next page lies underneath. Backward: the
/// previous page swings back from the spine onto the stack.
struct PageTurnTransition: Transition {
    var forward: Bool = true

    func body(content: Content, phase: TransitionPhase) -> some View {
        // The moving page is the leaving one when turning forward and the
        // arriving one when turning back.
        let isMoving = forward ? phase == .didDisappear : phase == .willAppear
        let isUnder = !isMoving && phase != .identity
        content
            .overlay {
                // Shade: the page underneath is in the turning page's shadow.
                Rectangle().fill(Color.black.opacity(isUnder ? 0.18 : 0)).allowsHitTesting(false)
            }
            .overlay {
                // Light catching the curling page.
                LinearGradient(colors: [.clear, Color.white.opacity(isMoving ? 0.25 : 0)], startPoint: .leading, endPoint: .trailing)
                    .allowsHitTesting(false)
            }
            .rotation3DEffect(.degrees(isMoving ? -88 : 0), axis: (x: 0, y: 1, z: 0), anchor: .leading, anchorZ: 0, perspective: 0.35)
            .shadow(color: .black.opacity(isMoving ? 0.3 : 0), radius: 30, x: 20)
            .zIndex(isMoving ? 2 : 1)
    }
}

extension AnyTransition {
    static var pageTurn: AnyTransition { AnyTransition(PageTurnTransition()) }
    static func pageTurn(forward: Bool) -> AnyTransition { AnyTransition(PageTurnTransition(forward: forward)) }
}

// MARK: - Voices

private struct VoicesSettingsPane: View {
    @Environment(SettingsStore.self) private var settingsStore
    @State private var galleryMode: GalleryRequest?
    @State private var addOwnVoiceMode: VoiceCloneEditorView.Mode?

    struct GalleryRequest: Identifiable {
        let id = UUID()
        let languageCode: String?
    }

    var body: some View {
        @Bindable var store = settingsStore
        VStack(alignment: .leading, spacing: 26) {
            PillSection("Standardstimmen", footer: "Neue Bücher bekommen automatisch die Stimme ihrer Sprache — pro Buch in der Prüfung änderbar.") {
                DefaultVoiceCard(language: "Deutsch", flag: "DE", voice: $store.settings.defaultVoiceDE, languageCode: "de") {
                    galleryMode = GalleryRequest(languageCode: "de")
                }
                DefaultVoiceCard(language: "Englisch", flag: "EN", voice: $store.settings.defaultVoiceEN, languageCode: "en") {
                    galleryMode = GalleryRequest(languageCode: "en")
                }
            }

            PillSection("Stimmen-Galerie") {
                HStack(spacing: 16) {
                    Image(systemName: "rectangle.stack.badge.play")
                        .appFont(size: 26)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Alle Stimmen durchhören").flowFont(.body, weight: .semibold)
                        Text("Hörproben, Qualität, Tempo, Downloads und eigene Stimmen an einem Ort.")
                            .flowFont(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Galerie öffnen") { galleryMode = GalleryRequest(languageCode: nil) }
                        .buttonStyle(.flowProminent)
                }
                .padding(18)
                .flowSurface(cornerRadius: Theme.Radius.row)
            }

            PillSection("Eigene Stimmen") {
                PillRow(title: "Standard-Klon-Engine", subtitle: "Fallback für eigene Stimmen (pro Stimme in der Galerie überschreibbar).") {
                    CloneEnginePillPicker(selection: $store.settings.preferredCloneEngine)
                }
                PillRow(title: "Eigene Stimme hinzufügen", subtitle: "Aufnehmen, Audiodatei importieren oder per Text beschreiben.") {
                    HStack(spacing: 8) {
                        Button("Aufnehmen / Import …") { addOwnVoiceMode = .record }
                            .buttonStyle(FlowButtonStyle(variant: .secondary, size: .regular))
                        Button("Beschreiben …") { addOwnVoiceMode = .describe }
                            .buttonStyle(FlowButtonStyle(variant: .secondary, size: .regular))
                    }
                }
            }

            AdvancedSection(
                "Erweitert",
                subtitle: "Weitere Sprachen (FR, ES, IT, Fallback), Sprachautomatik & Hörproben-Länge",
                systemImage: "globe"
            ) {
                PillSection("Weitere Sprachen") {
                    ForEach(["fr", "es", "it"], id: \.self) { code in
                        DefaultVoiceCard(language: languageDisplayName(code), flag: code.uppercased(), voice: Binding(
                            get: { store.settings.defaultVoiceID(forLanguage: code) },
                            set: { store.settings.defaultVoicesByLanguage[code] = $0 }
                        ), languageCode: code) {
                            galleryMode = GalleryRequest(languageCode: code)
                        }
                    }
                    DefaultVoiceCard(language: "Andere Sprachen", flag: "··", voice: Binding(
                        get: { store.settings.fallbackVoice },
                        set: { store.settings.setFallbackVoice($0) }
                    ), languageCode: nil, title: L("Für andere Sprachen")) {
                        galleryMode = GalleryRequest(languageCode: nil)
                    }
                    PillRow(title: "Engine nach Sprache wählen", subtitle: "Erkennt die Buchsprache und nimmt die passende Standardstimme; aus = immer die Stimme für andere Sprachen.") {
                        PillToggle(isOn: $store.settings.autoSelectEngineByLanguage)
                    }
                }

                PillSection("Hörprobe") {
                    PillRow(title: "Länge der Hörprobe", subtitle: "Wie viele Sätze die Probe in der Galerie und Prüfung vorliest.") {
                        PillStepper(value: $store.settings.voicePreviewSentenceCount, range: 1...8, suffix: "Sätze")
                    }
                    PillRow(title: "Maximale Zeichen", subtitle: "Obergrenze für lange Sätze in der Hörprobe.") {
                        PillStepper(value: $store.settings.voicePreviewMaxCharacters, range: 40...1200, step: 20)
                    }
                }
            }
        }
        .sheet(item: $galleryMode) { request in
            VoiceGalleryView(onSelect: nil, currentVoice: nil, languageCode: request.languageCode)
        }
        .sheet(isPresented: Binding(get: { addOwnVoiceMode != nil }, set: { if !$0 { addOwnVoiceMode = nil } })) {
            if let mode = addOwnVoiceMode {
                VoiceCloneEditorView(mode: mode) { _ in }
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: DebugAutomation.navigate)) { note in
            let info = note.userInfo as? [String: String] ?? [:]
            if info["gallery"] == "open" { galleryMode = GalleryRequest(languageCode: nil) }
            if info["gallery"] == "close" { galleryMode = nil }
            switch info["voiceEditor"] {
            case "record": addOwnVoiceMode = .record
            case "describe": addOwnVoiceMode = .describe
            case "close": addOwnVoiceMode = nil
            default: break
            }
        }
        #endif
    }
}

/// Default voice: name, quality/tempo, quick preview and direct choice.
private struct DefaultVoiceCard: View {
    let language: String
    let flag: String
    @Binding var voice: VoiceID
    /// nil = the fallback for other languages (choices from every language).
    let languageCode: String?
    var title: String? = nil
    var onOpenGallery: () -> Void

    @StateObject private var preview = VoicePreviewPlayer()
    @State private var showPicker = false
    @Environment(SettingsStore.self) private var settingsStore

    private var profile: VoiceProfile? { VoiceCatalog.profile(for: voice) }
    private var clone: VoiceClone? { VoiceCloneStore.shared.clone(forVoice: voice.voice) }

    var body: some View {
        let resolvedClone = clone
        let cloneEngine = resolvedClone?.effectiveEngine(fallback: settingsStore.settings.preferredCloneEngine) ?? voice.engine
        HStack(spacing: 16) {
            Text(flag)
                .appFont(size: 13, weight: .heavy, design: .rounded)
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .background(Circle().fill(.tint.opacity(0.14)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title ?? String(format: L("Standardstimme %@"), L(language)))
                    .flowFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.6)
                Text(profile?.displayName ?? resolvedClone?.name ?? (voice.voice.hasPrefix("clone:") ? L("Eigene Stimme") : voice.voice))
                    .flowFont(.title3)
                if let profile {
                    let stars = Text(String(repeating: "★", count: profile.quality.points) + String(repeating: "☆", count: max(0, 3 - profile.quality.points)))
                        .flowFont(.caption)
                        .foregroundStyle(.orange)
                    // Narrow windows: drop badges instead of overflowing.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            StatusBadge(text: profile.gender.label, tint: .secondary)
                            StatusBadge(text: profile.speed.label, systemImage: profile.speed.systemImage)
                                .help(profile.speed.detail)
                            stars
                        }
                        HStack(spacing: 6) {
                            StatusBadge(text: profile.speed.label, systemImage: profile.speed.systemImage)
                                .help(profile.speed.detail)
                            stars
                        }
                        stars
                    }
                } else if let resolvedClone {
                    HStack(spacing: 6) {
                        StatusBadge(text: L("Eigene Stimme"), systemImage: resolvedClone.isDesigned ? "sparkles" : "mic.fill")
                        StatusBadge(text: cloneEngine.shortName, tint: .secondary)
                    }
                }
            }
            Spacer(minLength: 12)
            Button {
                let settings = settingsStore.settings
                if let profile {
                    preview.toggle(text: profile.sampleText, engineID: profile.id.engine, voice: profile.id.voice,
                                   speed: settings.defaultSpeed(for: profile.id.engine), settings: settings)
                } else if let resolvedClone {
                    let sampleText = VoiceCatalog.sample(for: resolvedClone.languageCode)
                    preview.toggle(text: sampleText, engineID: cloneEngine, voice: voice.voice, speed: 1.0, settings: settings)
                }
            } label: {
                Image(systemName: preview.isPlaying || preview.isGenerating ? "stop.fill" : "play.fill")
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .help("Hörprobe")

            Button {
                showPicker.toggle()
            } label: {
                HStack(spacing: 5) {
                    Text("Ändern")
                    Image(systemName: "chevron.down")
                        .appFont(size: 9, weight: .bold)
                        .rotationEffect(.degrees(showPicker ? 180 : 0))
                }
                .flowFont(.body, weight: .semibold)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(.tint.opacity(0.13)))
                .foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                VoiceQuickPickerPopover(
                    selectedVoice: $voice,
                    languageCode: languageCode,
                    onOpenGallery: {
                        showPicker = false
                        onOpenGallery()
                    },
                    onDismiss: { showPicker = false }
                )
            }
        }
        .padding(18)
        .flowSurface(cornerRadius: Theme.Radius.row)
    }
}

// MARK: - Speech flow

private struct SpeechSettingsPane: View {
    @Environment(SettingsStore.self) private var settingsStore
    @StateObject private var rhythmPreview = VoicePreviewPlayer()
    @State private var installedEngines: Set<TTSEngineID>?
    @State private var refreshToken = 0

    private var activeInstalledEngines: Set<TTSEngineID> {
        installedEngines ?? EngineInventory.fastInstalledEngines(settings: settingsStore.settings)
    }

    private func isInstalled(_ engine: TTSEngineID) -> Bool {
        activeInstalledEngines.contains(engine)
    }

    private var hasAnyExpressionEngine: Bool {
        isInstalled(.phonon) || isInstalled(.pocketTTS) || isInstalled(.piper)
    }

    private var hasAnySpeedEngine: Bool {
        [.kokoro, .kokoroGerman, .kokoroThorsten, .piper, .supertonic3, .phonon].contains(where: isInstalled)
    }

    private var hasAnyTuningEngine: Bool {
        [.phonon, .pocketTTS, .supertonic3, .omniVoice, .reverb].contains(where: isInstalled)
    }

    var body: some View {
        @Bindable var store = settingsStore
        VStack(alignment: .leading, spacing: 26) {
            PillSection("Rhythmus & Hauptpausen", footer: "Die App plant Pausen an Satz- und Absatzgrenzen direkt in die Audiodaten — Mitlesen und Kapitelmarken bleiben exakt.") {
                PillRow(title: "Natürlicher Sprechrhythmus", subtitle: "Pausen folgen dem Text: länger nach „…“, Fragen und langen Sätzen, kürzer nach kurzen Sätzen.") {
                    PillToggle(isOn: $store.settings.naturalPauseRhythm)
                }
                pauseRow("Zwischen Sätzen", "0 = natürliche Pause der Engine (im natürlichen Rhythmus mind. 160 ms)", $store.settings.sentencePauseMs, 0...2000)
                pauseRow("Nach Absätzen", nil, $store.settings.paragraphPauseMs, 0...2000)
                PillRow(title: "Rhythmus testen", subtitle: "Spielt drei kurze Beispielsätze (Aussage, Frage, Auslassung & Absatz) mit den aktuellen Pausen ab.") {
                    Button {
                        playRhythmPreview()
                    } label: {
                        if rhythmPreview.isGenerating {
                            Label(L("Erzeuge Probe …"), systemImage: "waveform")
                        } else if rhythmPreview.isPlaying {
                            Label(L("Stopp"), systemImage: "stop.fill")
                        } else {
                            Label(L("Rhythmus-Hörprobe"), systemImage: "play.fill")
                        }
                    }
                    .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                }
                if let error = rhythmPreview.errorMessage {
                    Text(error).flowFont(.caption).foregroundStyle(.red).padding(.horizontal, 6)
                }
            }

            if hasAnyExpressionEngine {
                PillSection("Ausdruck", footer: "Ruhiger = gleichmäßiger und vorhersehbarer, lebendiger = mehr Betonung. Es werden nur installierte Engines mit Ausdrucks-Regler angezeigt.") {
                    if isInstalled(.phonon) {
                        ExpressionRow(engine: .phonon, value: $store.settings.phononTemperature,
                                      range: ExpressionDefaults.temperatureRange, standard: ExpressionDefaults.temperature)
                    }
                    if isInstalled(.pocketTTS) {
                        ExpressionRow(engine: .pocketTTS, value: $store.settings.pocketTemperature,
                                      range: ExpressionDefaults.temperatureRange, standard: ExpressionDefaults.temperature)
                    }
                    if isInstalled(.piper) {
                        ExpressionRow(engine: .piper, value: Binding(
                            get: { store.settings.piperNoiseScale },
                            set: {
                                store.settings.piperNoiseScale = $0
                                store.settings.piperNoiseW = ExpressionDefaults.piperNoiseW(forNoiseScale: $0)
                            }
                        ), range: ExpressionDefaults.piperNoiseScaleRange, standard: ExpressionDefaults.piperNoiseScale)
                    }
                }
            }

            AdvancedSection(
                "Erweitert · Pausen & Rhythmus",
                subtitle: "Überschriften, Listen, Abbildungen, Kapitelanfang/-ende, Schwankung & Jitter",
                systemImage: "text.word.spacing"
            ) {
                PillSection("Detail-Pausen") {
                    pauseRow("Nach Überschriften", nil, $store.settings.headingPauseMs, 0...3000)
                    pauseRow("Nach Listenpunkten", nil, $store.settings.listItemPauseMs, 0...2000)
                    pauseRow("Nach Bildbeschreibungen", nil, $store.settings.figurePauseMs, 0...3000)
                    pauseRow("Kapitelanfang (Vorlauf)", nil, $store.settings.chapterLeadInMs, 0...3000)
                    pauseRow("Kapitelende (Auslauf)", nil, $store.settings.chapterTailMs, 0...5000)
                    if store.settings.naturalPauseRhythm {
                        PillRow(title: "Schwankung um den Zielwert", subtitle: "Jede Pause weicht bis zu so viel nach oben oder unten ab.") {
                            PillStepper(value: $store.settings.pauseVariationMs, range: 0...2000, step: 50, suffix: "± ms")
                        }
                    }
                    PillRow(title: "Menschliche Abweichung", subtitle: "Pausen schwanken leicht, damit es nicht maschinell klingt.") {
                        PillStepper(value: $store.settings.pauseJitterPercent, range: 0...50, step: 5, suffix: "%")
                    }
                    if isInstalled(.supertonic3) {
                        PillRow(title: "Supertonic · Pause zwischen Segmenten", subtitle: "Für den MLX-Fallback-Pfad.") {
                            PillSlider(value: $store.settings.supertonicPauseSeconds, range: 0...1, step: 0.05, format: "%.2f s")
                        }
                    }
                }
            }

            if hasAnySpeedEngine || hasAnyTuningEngine {
                AdvancedSection(
                    "Erweitert · Tempo & Engine-Feintuning",
                    subtitle: "Feineinstellungen der bei dir installierten Sprach-Engines",
                    systemImage: "dial.medium"
                ) {
                    if hasAnySpeedEngine {
                        PillSection("Tempo je Engine") {
                            if isInstalled(.kokoro) { speedRow("Kokoro (EN, FR, ES, IT)", $store.settings.kokoroSpeed, 0.5...2.0) }
                            if isInstalled(.kokoroGerman) { speedRow("Kokoro Deutsch", $store.settings.kokoroGermanSpeed, 0.5...2.0) }
                            if isInstalled(.kokoroThorsten) { speedRow("Kokoro Thorsten", $store.settings.kokoroThorstenSpeed, 0.5...2.0) }
                            if isInstalled(.piper) { speedRow("Piper", $store.settings.piperSpeed, 0.5...2.0) }
                            if isInstalled(.supertonic3) { speedRow("Supertonic", $store.settings.supertonicSpeed, 0.7...2.0) }
                            if isInstalled(.phonon) { speedRow("Phonon", $store.settings.phononSpeed, 0.75...1.5) }
                        }
                    }

                    if hasAnyTuningEngine {
                        PillSection("Engine-Qualität & Modelle", footer: "Es werden nur installierte Engines angezeigt. Weitere Engines lädst du unter Engines & Downloads.") {
                            if isInstalled(.phonon) {
                                PillRow(title: "Phonon · Englisch-Modell", subtitle: "40M (nicht-kommerziell, HF-Anmeldung) oder 31M (Apache 2.0, ohne Anmeldung).") {
                                    SegmentedPills(selection: $store.settings.phononEnglish31m, options: [
                                        PillOption(value: false, label: "40M"),
                                        PillOption(value: true, label: "31M · Apache 2.0"),
                                    ], size: .small)
                                }
                                PillRow(title: "Phonon · Verfeinerungsschritte", subtitle: "Mehr Schritte klingen etwas feiner (15–30 % langsamer; über 1 ohne Neural Engine).") {
                                    SegmentedPills(selection: $store.settings.phononRefinementSteps, options: [
                                        PillOption(value: 1, label: "1"),
                                        PillOption(value: 2, label: "2"),
                                        PillOption(value: 4, label: "4"),
                                    ], size: .small)
                                }
                            }
                            if isInstalled(.pocketTTS) {
                                PillRow(title: "Pocket TTS · Hohe Qualität (24 Schichten)", subtitle: "Natürlicher, ~3× langsamer, 2,4 GB RAM je Worker.") {
                                    PillToggle(isOn: $store.settings.pocketHighQuality)
                                }
                            }
                            if isInstalled(.supertonic3) {
                                PillRow(title: "Supertonic · Syntheseschritte", subtitle: "Mehr Schritte = sauberer, langsamer.") {
                                    PillStepper(value: $store.settings.supertonicSteps, range: 1...20)
                                }
                                PillRow(title: "Supertonic · Zeichen pro Segment") {
                                    PillStepper(value: $store.settings.supertonicChunkCharacters, range: 40...300, step: 10)
                                }
                            }
                            if isInstalled(.omniVoice) {
                                PillRow(title: "OmniVoice · Qualitätsstufen", subtitle: "Weniger Stufen = schneller, mehr = hochwertiger.") {
                                    PillStepper(value: $store.settings.omniVoiceSteps, range: 4...64, step: 4)
                                }
                            }
                            if isInstalled(.reverb) {
                                PillRow(title: "Reverb · Max. Segmentlänge", subtitle: "Teilt sehr lange Sätze automatisch an Satzzeichen, damit Reverb am Satzende sauber bleibt.") {
                                    PillStepper(value: $store.settings.reverbMaxSegmentCharacters, range: 80...350, step: 15, suffix: "Zeichen")
                                }
                                PillRow(title: "Reverb · Diffusionsschritte", subtitle: "Standard 16 für höchste Qualität; 12–14 ist im Maximalmodus etwas schneller.") {
                                    PillStepper(value: $store.settings.reverbDiffusionSteps, range: 10...20, step: 1, suffix: "Schritte")
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            installedEngines = EngineInventory.fastInstalledEngines(settings: settingsStore.settings)
        }
        .onReceive(NotificationCenter.default.publisher(for: .engineInventoryChanged)) { _ in
            installedEngines = EngineInventory.fastInstalledEngines(settings: settingsStore.settings)
        }
        .onDisappear { rhythmPreview.stop() }
    }

    private func playRhythmPreview() {
        if rhythmPreview.isPlaying || rhythmPreview.isGenerating {
            rhythmPreview.stop()
            return
        }
        var previewSettings = settingsStore.settings
        previewSettings.voicePreviewSentenceCount = 4
        previewSettings.voicePreviewMaxCharacters = 420
        let isGerman = AppLanguage.current.hasPrefix("de")
        let targetVoice = isGerman ? previewSettings.defaultVoiceDE : previewSettings.defaultVoiceEN
        let passage = isGerman
            ? "Ein ruhiger Satz zum Einstieg. Klingt diese Pause nach einer Frage natürlich? Und nach einem langen Gedanken …\n\nBeginnt ein neuer Absatz mit frischem Atem."
            : "A calm sentence to begin. Does this pause after a question feel natural? And after a lingering thought…\n\nA new paragraph begins with a fresh breath."
        rhythmPreview.preview(
            text: passage,
            engineID: targetVoice.engine,
            voice: targetVoice.voice,
            speed: previewSettings.defaultSpeed(for: targetVoice.engine),
            settings: previewSettings
        )
    }

    private func pauseRow(_ title: String, _ subtitle: String?, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        PillRow(title: title, subtitle: subtitle) {
            PillStepper(value: value, range: range, step: 50, suffix: "ms")
        }
    }

    private func speedRow(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        PillRow(title: title) {
            PillSlider(value: value, range: range, step: 0.05, format: "%.2f×")
        }
    }
}

// MARK: - Output

private struct OutputSettingsPane: View {
    @Environment(SettingsStore.self) private var settingsStore
    @State private var showFolderPicker = false

    var body: some View {
        @Bindable var store = settingsStore
        VStack(alignment: .leading, spacing: 26) {
            PillSection("Ausgabe & Klang") {
                PillRow(title: "Standardformat", subtitle: "M4B ist ein Hörbuch mit Kapitelmarken in einer kompakten Datei.") {
                    PillPicker(selection: $store.settings.defaultOutputFormat,
                               options: OutputFormat.allCases.map { PillOption(value: $0, label: $0.displayName) })
                }
                PillRow(title: "Zielordner", subtitle: settingsStore.settings.outputBaseFolderPath.isEmpty ? L("Standard: ~/Documents/Audiobooks") : (settingsStore.settings.outputBaseFolderPath as NSString).abbreviatingWithTildeInPath) {
                    Button("Wählen …") { showFolderPicker = true }
                        .buttonStyle(.flowSecondary)
                }
                PillRow(title: "Lautheit normalisieren", subtitle: "Gleich laute Kapitel, keine Sprünge zwischen Stimmen.") {
                    PillToggle(isOn: $store.settings.loudnessNormalizationEnabled)
                }
                PillRow(title: "Klang aufbereiten", subtitle: "Entfernt Klicks, Subbass-Rumpeln und glättet scharfe Zischlaute.") {
                    PillToggle(isOn: $store.settings.audioEnhancementEnabled)
                }
            }

            AdvancedSection(
                "Erweitert · Audio & Ablage",
                subtitle: "Bitrate, MP3-Qualität, LUFS/True Peak, Ordner-Vorlage & Kapitel-Audio",
                systemImage: "waveform"
            ) {
                PillSection("Qualität & Kompression") {
                    PillRow(title: "AAC-Bitrate", subtitle: "Für M4B/M4A. Sprache in Mono braucht selten mehr als 128 kbit/s.") {
                        PillStepper(value: $store.settings.aacBitrateKbps, range: 64...320, step: 16, suffix: "kbit/s")
                    }
                    PillRow(title: "MP3-Qualität", subtitle: "0 = höchste Qualität, 9 = kleinste Dateien.") {
                        PillStepper(value: $store.settings.mp3Quality, range: 0...9)
                    }
                    if settingsStore.settings.audioEnhancementEnabled {
                        PillRow(title: "De-Esser-Stärke", subtitle: "Wie stark scharfe Zischlaute (S/Sch) geglättet werden.") {
                            SegmentedPills(
                                selection: $store.settings.audioEnhancementStrength,
                                options: AudioEnhancementStrength.allCases.map { PillOption(value: $0, label: $0.displayName, verbatim: true) },
                                size: .small
                            )
                        }
                    }
                }

                if settingsStore.settings.loudnessNormalizationEnabled {
                    PillSection("Lautheits-Details") {
                        PillRow(title: "Verfahren", subtitle: settingsStore.settings.loudnessMode == .calm
                                ? "Ein fester Pegel pro Kapitel, nur Spitzen werden sanft begrenzt."
                                : "Regelt die Lautstärke laufend nach (EBU R128).") {
                            SegmentedPills(selection: $store.settings.loudnessMode,
                                           options: LoudnessMode.allCases.map { PillOption(value: $0, label: $0.displayName) }, size: .small)
                        }
                        PillRow(title: "Ziel-Lautheit") {
                            PillSlider(value: $store.settings.loudnessTargetLUFS, range: -30 ... -10, step: 0.5, format: "%.1f LUFS")
                        }
                        PillRow(title: "True Peak") {
                            PillSlider(value: $store.settings.loudnessTruePeakDB, range: -6 ... 0, step: 0.5, format: "%.1f dB")
                        }
                        if settingsStore.settings.loudnessMode == .dynamic {
                            PillRow(title: "Loudness Range") {
                                PillSlider(value: $store.settings.loudnessRangeLU, range: 1...20, step: 0.5, format: "%.1f LU")
                            }
                        }
                    }
                }

                PillSection("Ablage") {
                    PillRow(title: "Unterordner") {
                        PillPicker(selection: $store.settings.outputFolderTemplate,
                                   options: OutputFolderTemplate.allCases.map { PillOption(value: $0, label: $0.displayName) })
                    }
                    PillRow(title: "Kapitel-Audio behalten", subtitle: "Standard aus: Zwischen-Audios werden nach geprüfter Verpackung gelöscht (spart Speicher & SSD).") {
                        PillToggle(isOn: $store.settings.keepChapterAudioAfterPackaging)
                    }
                    PillRow(
                        title: "Kapitelmarken für externe Player (M4B/M4A)",
                        subtitle: "Bündelt M4B-Kapitelmarken auf Oberkapitel — der AudiobookForge-Player behält immer alle Einzelkapitel."
                    ) {
                        SegmentedPills(
                            selection: $store.settings.bundleM4BChaptersByGroup,
                            options: [
                                PillOption(value: false, label: "Alle Kapitel"),
                                PillOption(value: true, label: "Oberkapitel"),
                            ],
                            size: .small
                        )
                    }
                }
            }
        }
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                settingsStore.settings.outputBaseFolderPath = url.path
            }
        }
    }
}

// MARK: - Text preparation

private struct TextSettingsPane: View {
    @Environment(SettingsStore.self) private var settingsStore

    var body: some View {
        @Bindable var store = settingsStore
        VStack(alignment: .leading, spacing: 26) {
            PillSection("Hauptoptionen") {
                PillRow(title: "Standard-Dokumenttyp", subtitle: settingsStore.settings.defaultDocumentType.explanation) {
                    SegmentedPills(selection: $store.settings.defaultDocumentType,
                                   options: DocumentType.allCases.map { PillOption(value: $0, label: $0.displayName, systemImage: $0.systemImage) })
                }
                PillRow(title: "Kopf- und Fußzeilen entfernen", subtitle: "Wiederkehrende Seitentitel und Seitenzahlen.") {
                    PillToggle(isOn: $store.settings.stripRecurringHeadersFooters)
                }
                PillRow(title: "Fußnoten einbeziehen") {
                    PillToggle(isOn: $store.settings.includeFootnotes)
                }
                PillRow(title: "Ohne Inhaltsverzeichnis automatisch teilen", subtitle: "Teilt an Absatzgrenzen in etwa gleich große Kapitel.") {
                    PillToggle(isOn: $store.settings.autoSplitEnabled)
                }
            }

            AdvancedSection(
                "Erweitert · Bereinigung & Kapitelgrößen",
                subtitle: "Literaturverzeichnis, Kästen, Überschriften-Nummern & Dokumenttyp-Feinabstimmung",
                systemImage: "doc.text.magnifyingglass"
            ) {
                PillSection("Weitere Bereinigung") {
                    PillRow(title: "Literaturverzeichnis & Danksagungen auslassen") {
                        PillToggle(isOn: $store.settings.excludeBackMatterSections)
                    }
                    PillRow(title: "Kästen (Merke, Klinischer Fall …)") {
                        SegmentedPills(selection: $store.settings.boxLabelHandling, options: [
                            PillOption(value: BoxLabelHandling.remove, label: "Entfernen"),
                            PillOption(value: BoxLabelHandling.keep, label: "Behalten"),
                            PillOption(value: BoxLabelHandling.spoken, label: "Vorlesen"),
                        ])
                    }
                    PillRow(title: "Nummern vor Überschriften vorlesen", subtitle: "„2.3 Diagnostik“ statt „Diagnostik“.") {
                        PillToggle(isOn: $store.settings.speakHeadingNumbers)
                    }
                }

                PillSection("Kapitelgrößen") {
                    PillRow(title: "Mindestgröße pro Kapitel", subtitle: "Kürzere Abschnitte werden mit dem vorherigen zusammengeführt (Typ „Allgemein“).") {
                        PillStepper(value: $store.settings.minimumChapterCharacters, range: 0...5000, step: 100, suffix: "Zeichen")
                    }
                    PillRow(title: "Ziel-Kapitelgröße", subtitle: "Richtwert beim Bündeln zu Hörbuch-Tracks.") {
                        PillStepper(value: $store.settings.targetChapterCharacters, range: 2000...60000, step: 1000, suffix: "Zeichen")
                    }
                    if settingsStore.settings.autoSplitEnabled {
                        PillRow(title: "Zielgröße beim Teilen") {
                            PillStepper(value: $store.settings.autoSplitTargetCharacters, range: 3000...60000, step: 1000, suffix: "Zeichen")
                        }
                        PillRow(title: "Einzelkapitel automatisch teilen ab", subtitle: "0 = nur wenn kein Inhaltsverzeichnis vorliegt.") {
                            PillStepper(value: $store.settings.autoSplitMaxChapterCharacters, range: 0...120000, step: 5000, suffix: "Zeichen")
                        }
                    }
                }

                PillSection("Feinabstimmung je Dokumenttyp") {
                    tuningRow("Buch", $store.settings.bookTuning)
                    tuningRow("Paper", $store.settings.paperTuning)
                    tuningRow("Report", $store.settings.reportTuning)
                }
            }
        }
    }

    private func tuningRow(_ title: String, _ tuning: Binding<DocumentTypeTuning>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L(title)).flowFont(.body, weight: .semibold)
            HStack {
                Text("Mindestgröße pro Kapitel").flowFont(.callout).foregroundStyle(.secondary)
                Spacer()
                PillStepper(value: tuning.minimumChapterCharacters, range: 0...5000, step: 50, suffix: "Zeichen")
            }
            HStack {
                Text("Zusammenfassungs-Budget je Aufruf").flowFont(.callout).foregroundStyle(.secondary)
                Spacer()
                PillStepper(value: tuning.summarizationChunkCharacterBudget, range: 10000...150000, step: 5000, suffix: "Zeichen")
            }
        }
        .padding(18)
        .flowSurface(cornerRadius: Theme.Radius.row)
    }
}

// MARK: - AI

private struct AISettingsPane: View {
    var body: some View {
        LLMSettingsTabView()
    }
}

// MARK: - Performance

/// Leistung: energy modes, parallelism of every engine, the LLM and
/// the vision model side by side, and the RAM watchdog.
private struct PerformanceSettingsPane: View {
    @Environment(SettingsStore.self) private var settingsStore
    @State private var installedEngines: Set<TTSEngineID>?
    @State private var refreshToken = 0
    @State private var appliedRecommendations = false

    var body: some View {
        @Bindable var store = settingsStore
        let hw = HardwareProfile.current
        let resolvedMem = store.settings.resolvedMemoryClass
        let mode = PowerMonitor.shared.mode(for: store.settings)
        let activeInstalled = installedEngines ?? EngineInventory.fastInstalledEngines(settings: store.settings)
        let installedWorkerEngines = TTSEngineID.allCases.filter { $0.maxWorkers > 1 && activeInstalled.contains($0) }
        VStack(alignment: .leading, spacing: 26) {
            PillSection("Hardware & RAM-Profil", footer: "Skaliert sichere Worker-Obergrenzen, MLX-GPU-Cache und RAM-Watchdog passend zum Unified Memory dieses Apple-Silicon-Macs. Geräte über 64 GB nutzen das 64-GB+-Profil.") {
                PillRow(title: "Erkannter Mac", subtitle: String(format: L("Aktives Profil: %@ · MLX-Cache: %d MB (%@)"), resolvedMem.label, resolvedMem.mlxCacheMB(for: mode), mode.displayName)) {
                    Text(verbatim: hw.summaryLabel)
                        .flowFont(.callout, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
                PillRow(title: "RAM-Profil", subtitle: store.settings.hardwareMemoryTier == .auto
                        ? String(format: L("Automatisch erkannt: %@ (schützt kleinere Macs vor OOM)."), hw.detectedMemoryClass.label)
                        : String(format: L("Manuell gewählt: %@."), resolvedMem.label)) {
                    SegmentedPills(
                        selection: $store.settings.hardwareMemoryTier,
                        options: HardwareMemoryTierSetting.allCases.map { PillOption(value: $0, label: $0.displayName) },
                        size: .small
                    )
                }
                PillRow(title: "Empfohlene Werte", subtitle: String(format: L("Setzt alle Engine-Worker auf die für %@ gemessenen Maximalwerte zurück."), resolvedMem.label)) {
                    Button {
                        store.settings.applyRecommendedWorkersForCurrentHardware()
                        appliedRecommendations = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            appliedRecommendations = false
                        }
                    } label: {
                        Label(
                            appliedRecommendations ? L("Übernommen") : L("Empfehlungen anwenden"),
                            systemImage: appliedRecommendations ? "checkmark" : "sparkles"
                        )
                    }
                    .buttonStyle(FlowButtonStyle(variant: appliedRecommendations ? .prominent : .secondary, size: .small))
                }
            }

            let hasBattery = PowerMonitor.shared.hasBattery
            let energyFooter: String = {
                if !hasBattery {
                    return hw.hasEfficiencyTier
                        ? L("Auf Desktop-Macs standardmäßig auf Maximal. Ausgewogen und Stromsparend reduzieren Wärme, Lüftergeräusch und Last (Stromsparend rendert mit einem Worker auf Effizienzkernen). Der macOS-Stromsparmodus schaltet immer auf Stromsparend.")
                        : L("Auf Desktop-Macs standardmäßig auf Maximal. Ausgewogen und Stromsparend reduzieren Wärme, Lüftergeräusch und Last (Stromsparend rendert mit einem Worker bei niedriger Priorität). Der macOS-Stromsparmodus schaltet immer auf Stromsparend.")
                }
                return hw.hasEfficiencyTier
                    ? L("Netzteil und Batterie getrennt. Maximal nutzt alle Worker und volle Kernleistung; Stromsparend rendert mit einem Worker auf den Effizienzkernen. Der macOS-Stromsparmodus schaltet immer auf Stromsparend.")
                    : L("Netzteil und Batterie getrennt. Maximal nutzt alle Worker und volle Kernleistung; Stromsparend rendert mit einem Worker bei niedriger Priorität. Der macOS-Stromsparmodus schaltet immer auf Stromsparend.")
            }()
            PillSection("Energie", footer: energyFooter) {
                PillRow(title: hasBattery ? "Am Netzteil" : "Energiemodus", subtitle: store.settings.powerModeOnAdapter.summary(hasEfficiencyTier: hw.hasEfficiencyTier)) {
                    SegmentedPills(selection: $store.settings.powerModeOnAdapter,
                                   options: PowerMode.allCases.map { PillOption(value: $0, label: $0.displayName) }, size: .small)
                }
                if hasBattery {
                    PillRow(title: "Im Akkubetrieb", subtitle: store.settings.powerModeOnBattery.summary(hasEfficiencyTier: hw.hasEfficiencyTier)) {
                        SegmentedPills(selection: $store.settings.powerModeOnBattery,
                                       options: PowerMode.allCases.map { PillOption(value: $0, label: $0.displayName) }, size: .small)
                    }
                }
                let sourceLabel = hasBattery ? (PowerMonitor.shared.onAdapter ? L("Netzteil") : L("Batterie")) : L("Desktop")
                PillRow(title: "Gerade aktiv", subtitle: PowerMonitor.shared.systemLowPower ? L("macOS-Stromsparmodus ist an") : nil) {
                    Text(verbatim: "\(sourceLabel) · \(mode.displayName)")
                        .flowFont(.callout, weight: .semibold)
                }
            }

            PillSection("Speicher-Schutz & RAM-Watchdog", footer: "Überwacht den Arbeitsspeicher während der Audio-Synthese, um macOS vor Überlastung zu schützen.") {
                PillRow(title: "RAM-Watchdog aktiv", subtitle: "Pausiert die Synthese kontrolliert, falls der Speicherverbrauch das Limit überschreitet.") {
                    PillToggle(isOn: $store.settings.ramWatchdogEnabled)
                }
                if store.settings.ramWatchdogEnabled {
                    PillRow(title: "Modus", subtitle: store.settings.ramWatchdogAuto ? "Passt das Limit automatisch an Engine, Worker-Anzahl und RAM-Profil an." : "Festes manuelles Limit für alle Engines.") {
                        SegmentedPills(
                            selection: $store.settings.ramWatchdogAuto,
                            options: [
                                PillOption(value: true, label: "Automatisch"),
                                PillOption(value: false, label: "Manuell")
                            ],
                            size: .small
                        )
                    }
                    if !store.settings.ramWatchdogAuto {
                        let maxManualGB = max(32, Int(resolvedMem.watchdogCeilingGB))
                        PillRow(title: "Manuelles RAM-Limit", subtitle: String(format: L("%d GB Höchstgrenze für den gesamten Syntheseprozess."), Int(store.settings.ramWatchdogManualLimitGB))) {
                            PillStepper(
                                value: Binding(
                                    get: { min(maxManualGB, max(4, Int(store.settings.ramWatchdogManualLimitGB))) },
                                    set: { store.settings.ramWatchdogManualLimitGB = Double($0) }
                                ),
                                range: 4...maxManualGB,
                                step: 1
                            )
                        }
                    } else {
                        let deEngine = store.settings.defaultVoiceDE.engine
                        let enEngine = store.settings.defaultVoiceEN.engine
                        let deWorkers = store.settings.ttsWorkers(for: deEngine)
                        let enWorkers = store.settings.ttsWorkers(for: enEngine)
                        let deLimit = store.settings.autoRAMLimitGB(for: deEngine, workers: deWorkers)
                        let enLimit = store.settings.autoRAMLimitGB(for: enEngine, workers: enWorkers)
                        let sameEngine = deEngine == enEngine
                        let subtitle: String = sameEngine
                            ? String(format: deWorkers == 1 ? L("%@ mit %d Worker") : L("%@ mit %d Workern"), deEngine.shortName, deWorkers)
                            : String(format: L("DE: %@ (%d) · EN: %@ (%d)"), deEngine.shortName, deWorkers, enEngine.shortName, enWorkers)
                        let limitLabel: String = sameEngine
                            ? String(format: "%.1f GB", deLimit)
                            : String(format: "DE %.1f GB · EN %.1f GB", deLimit, enLimit)
                        PillRow(title: "Aktives Auto-Limit", subtitle: subtitle) {
                            Text(verbatim: limitLabel)
                                .flowFont(.callout, weight: .semibold)
                        }
                    }
                }
            }

            AdvancedSection(
                "Erweitert · Parallelität je Engine & KI",
                subtitle: "Anzahl gleichzeitiger Worker pro Sprach-Engine, KI- und Bildanfragen",
                systemImage: "cpu"
            ) {
                PillSection("Parallelität", footer: "Startwerte aus Messungen auf Apple Silicon, begrenzt durch dein RAM-Profil (es werden nur installierte Sprach-Engines angezeigt); der Energiemodus skaliert sie.") {
                    ForEach(installedWorkerEngines) { engine in
                        let safeMax = store.settings.maxSafeWorkers(for: engine)
                        let configured = store.settings.ttsWorkers(for: engine)
                        PillRow(title: engine.shortName, subtitle: String(format: L("wirksam: %d (%@) · Empfohlen: %d"), mode.ttsWorkers(userSetting: configured), mode.displayName, store.settings.recommendedWorkers(for: engine))) {
                            PillStepper(value: Binding(
                                get: { configured },
                                set: { store.settings.ttsWorkersByEngine[engine.rawValue] = $0 }
                            ), range: 1...safeMax)
                        }
                    }
                    PillRow(title: "KI-Anfragen", subtitle: {
                        switch store.settings.llmProvider {
                        case .omlx: return L("Zusammenfassung und Gliederung (oMLX bündelt parallele Anfragen).")
                        case .lmStudio: return L("Zusammenfassung und Gliederung (LM Studio arbeitet sie nacheinander ab).")
                        case .custom: return L("Zusammenfassung und Gliederung (eigener OpenAI-kompatibler Endpunkt).")
                        }
                    }()) {
                        PillStepper(value: Binding(
                            get: { store.settings.activeParallelRequests },
                            set: {
                                switch store.settings.llmProvider {
                                case .omlx: store.settings.omlxParallelRequests = $0
                                case .lmStudio: store.settings.lmStudioParallelRequests = $0
                                case .custom: store.settings.customLLMParallelRequests = $0
                                }
                            }
                        ), range: 1...8)
                    }
                    PillRow(title: "Bildbeschreibungen", subtitle: "Gleichzeitige Anfragen an das Vision-Modell.") {
                        PillStepper(value: $store.settings.visionParallelRequests, range: 1...8)
                    }
                }
            }

            AdvancedSection(
                "Erweitert · Leistungsbegrenzung (nur Stromsparend)",
                subtitle: "Optionale Last- und Watt-Begrenzung im Energiesparmodus — standardmäßig auf Voll",
                systemImage: "leaf"
            ) {
                PillSection("Energiesparmodus · Zusätzliche Drosselung", footer: "Greift ausschließlich im Profil „Stromsparend“ (sonst immer volle Leistung). Für eigene Sprach-Engines senkt eine geringere Laststufe die Dauerlast per Pause zwischen Segmenten; für oMLX wird pro Anfrage das offizielle GPU-Wattlimit mitgegeben (LM Studio und eigene Endpunkte nutzen stattdessen Einzelanfragen).") {
                    PillRow(title: "App-Last (Sprach-Engines)", subtitle: store.settings.saverPowerBudget == .full
                            ? (hw.hasEfficiencyTier
                                ? L("Standard-Stromsparmodus (1 Worker auf Effizienzkernen ohne Zusatzpause).")
                                : L("Standard-Stromsparmodus (1 Worker bei niedriger Priorität ohne Zusatzpause)."))
                            : String(format: L("Begrenzt die Dauerlast der Sprach-Engines im Stromsparmodus auf ca. %d %%."), store.settings.saverPowerBudget.dutyCyclePercent)) {
                        SegmentedPills(
                            selection: $store.settings.saverPowerBudget,
                            options: SaverPowerBudget.allCases.map { PillOption(value: $0, label: $0.displayName) },
                            size: .small
                        )
                    }
                    PillRow(title: "oMLX-Leistungslimit (Watt)", subtitle: store.settings.saverOMLXPowerLimitWatts >= 5
                            ? String(format: L("Sendet %d W als GPU-Wattlimit an oMLX (ausschließlich im Stromsparmodus)."), store.settings.saverOMLXPowerLimitWatts)
                            : L("Aus (Standard) — oMLX nutzt auch im Stromsparmodus volle Leistung.")) {
                        HStack(spacing: 8) {
                            PillToggle(isOn: Binding(
                                get: { store.settings.saverOMLXPowerLimitWatts >= 5 },
                                set: { enabled in
                                    store.settings.saverOMLXPowerLimitWatts = enabled ? 25 : 0
                                }
                            ))
                            if store.settings.saverOMLXPowerLimitWatts >= 5 {
                                PillStepper(
                                    value: Binding(
                                        get: { max(10, min(60, store.settings.saverOMLXPowerLimitWatts)) },
                                        set: { store.settings.saverOMLXPowerLimitWatts = $0 }
                                    ),
                                    range: 10...60,
                                    step: 5,
                                    suffix: "W"
                                )
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            installedEngines = EngineInventory.fastInstalledEngines(settings: settingsStore.settings)
        }
        .onReceive(NotificationCenter.default.publisher(for: .engineInventoryChanged)) { _ in
            installedEngines = EngineInventory.fastInstalledEngines(settings: settingsStore.settings)
        }
    }
}

// MARK: - Engines

private struct EnginesSettingsPane: View {
    @Environment(SettingsStore.self) private var settingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            PillSection("Installiert", footer: "Jede Engine mit Version, Lizenz und belegtem Platz; aufgeklappt mit Backend (Apple Silicon) und Bestandteilen zum Laden oder Entfernen.") {
                EngineInventoryList()
            }

            AdvancedSection(
                "Hugging Face & macOS-Systemstimmen",
                subtitle: "Konto für geschützte Modelle (Phonon, Pocket TTS) & Apple-Premium-Stimmen",
                systemImage: "person.crop.circle",
                badge: HuggingFaceAccount.hasToken ? L("HF angemeldet") : nil
            ) {
                PillSection("Hugging Face", footer: "Phonon und Pocket TTS sind geschützte Modelle: einmal anmelden und je Modell den Nutzungsbedingungen zustimmen.") {
                    HuggingFaceAccountCard()
                }

                PillSection("macOS-Systemstimmen", footer: "Schnell, ohne Download in der App. Premium-Stimmen lädst du in den macOS-Systemeinstellungen.") {
                    PillRow(title: "Installiert", subtitle: AppleSpeechEngine.installedVoices().prefix(4).map { AppleSpeechEngine.label(for: $0) }.joined(separator: " · ")) {
                        Text(verbatim: "\(AppleSpeechEngine.installedVoices().count)").flowFont(.callout, weight: .semibold)
                    }
                    PillRow(title: "Premium-Stimmen laden") {
                        Button("Systemeinstellungen öffnen") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
                    }
                }
            }
        }
    }
}

extension TTSEngineID {
    /// Short engine names for pickers (the long names explain the runtime).
    var shortName: String {
        switch self {
        case .kokoro: return L("Kokoro")
        case .piper: return L("Piper")
        case .kokoroGerman: return L("Kokoro Deutsch")
        case .kokoroThorsten: return L("Kokoro Thorsten")
        case .supertonic3: return L("Supertonic 3")
        case .omniVoice: return L("OmniVoice")
        case .appleSystem: return L("macOS-Systemstimmen")
        case .phonon: return L("Phonon")
        case .pocketTTS: return L("Pocket TTS")
        case .zonos3: return L("ZONOS3-Mini")
        case .ming3: return L("Ming-3.0")
        case .voxCPM2: return L("VoxCPM2")
        case .reverb: return L("Reverb")
        case .kitten: return L("Kitten TTS")
        case .kikiri: return L("kikiri-de")
        }
    }
}

// MARK: - Appearance

/// Erscheinungsbild — live preview up top, primary surface/icon controls directly visible.
struct AppearanceSettingsSection: View {
    /// Pixel art: coarse (default) or fine with more detail.
    @AppStorage(PixelDetail.key) private var pixelDetail: PixelDetail = .low
    @Environment(FunCenter.self) private var fun: FunCenter?
    @Environment(SettingsStore.self) private var settingsStore

    var body: some View {
        @Bindable var store = settingsStore
        VStack(alignment: .leading, spacing: 26) {
            PillSection("Vorschau") {
                AppearancePreview()
            }

            PillSection("Darstellung & Flächen") {
                PillRow(title: "Erscheinungsbild", subtitle: "„System“ folgt der Einstellung deines Macs.") {
                    SegmentedPills(selection: $store.settings.appearanceMode, options: [
                        PillOption(value: AppearanceMode.system, label: "System", systemImage: "circle.lefthalf.filled"),
                        PillOption(value: AppearanceMode.light, label: "Hell", systemImage: "sun.max"),
                        PillOption(value: AppearanceMode.dark, label: "Dunkel", systemImage: "moon"),
                    ])
                }
                PillRow(title: "Glas", subtitle: SurfaceLevel(intensity: settingsStore.settings.glassIntensity).explanation) {
                    SegmentedPills(selection: Binding(
                        get: { SurfaceLevel(intensity: settingsStore.settings.glassIntensity) },
                        set: { settingsStore.settings.glassIntensity = $0.intensity }
                    ), options: SurfaceLevel.allCases.map { PillOption(value: $0, label: $0.displayName) })
                }
                PillRow(title: "Farbverlauf", subtitle: "Die weichen Farben hinter den Fenstern.") {
                    SegmentedPills(selection: $store.settings.flowBackgroundEnabled, options: [
                        PillOption(value: true, label: "An"),
                        PillOption(value: false, label: "Aus"),
                    ])
                }
                PillRow(title: "Textgröße", subtitle: "Eine feste Größe für die App. Symbole und Zeilen wachsen mit.") {
                    SegmentedPills(selection: $store.settings.textSizeStep,
                                   options: TextSizeStep.allCases.map { PillOption(value: $0, label: $0.displayName) },
                                   size: .small)
                }
                LanguageRow()
                PillRow(title: "Übergänge & Ambiente", subtitle: "Farben fließen ineinander, Seiten blättern organisch um.") {
                    SegmentedPills(selection: $store.settings.motionMode, options: [
                        PillOption(value: MotionMode.system, label: "Fließend", shortLabel: "Fließend"),
                        PillOption(value: MotionMode.reduced, label: "Reduziert"),
                        PillOption(value: MotionMode.off, label: "Aus"),
                    ])
                }
                PillRow(title: "Pixel-Detail", subtitle: "Ambiente-Szenen und Bibliothek: grob gepixelt oder feiner mit mehr Details.") {
                    HStack(spacing: 12) {
                        PixelCatDetailPreview(detail: pixelDetail)
                        SegmentedPills(selection: $pixelDetail, options: [
                            PillOption(value: PixelDetail.low, label: "Niedrig"),
                            PillOption(value: PixelDetail.high, label: "Hoch"),
                        ])
                    }
                }
                .id("pixelDetail")
            }

            PillSection("Akzentfarbe", footer: "Für Auswahl, Schalter, Fortschritt, Wiedergabe und den Farbverlauf hinter den Fenstern.") {
                AccentSwatchPicker(accent: $store.settings.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 18)
                    .flowSurface(cornerRadius: Theme.Radius.card)
            }

            PillSection("App-Icon", footer: "Wechselt sofort das Icon im Dock und App-Umschalter.") {
                AppIconPicker(selection: $store.settings.appIconStyle)
                    .padding(14)
                    .flowSurface(cornerRadius: Theme.Radius.card)
            }

            AdvancedSection(
                "Erweitert · Bibliothek & Extras",
                subtitle: "Bibliothek-Gruppierung, Soundeffekte, Eulenpost, Lade-Sprüche, Sehr langer Hund, Pixel-Modus & Erfolge",
                systemImage: "sparkles"
            ) {
                PillSection("Bibliothek") {
                    PillRow(title: "Bibliothek gruppieren nach", subtitle: "Gruppierung der Bücher in der Seitenleiste.") {
                        PillPicker(selection: $store.settings.sidebarGrouping,
                                   options: SidebarGrouping.allCases.map { PillOption(value: $0, label: $0.displayName) })
                    }
                }

                PillSection("Spaß & Easter Eggs", footer: "Kleine Extras mit Anspielungen auf Spiele, Filme und Bücher — der Konami-Code führt übrigens auch zum Pixel-Modus.") {
                    PillRow(title: "Soundeffekte", subtitle: "Kurze 8-Bit-Töne: fertiges Hörbuch, Eulenpost, Erfolge, Streicheln.") {
                        PillToggle(isOn: $store.settings.soundEffectsEnabled)
                    }
                    PillRow(title: "Eulenpost", subtitle: "Eine Eule bringt die Nachricht, wenn ein Hörbuch fertig ist.") {
                        PillToggle(isOn: $store.settings.owlPostEnabled)
                    }
                    PillRow(title: "Lade-Sprüche", subtitle: "Etwas zu lesen, während die Werkstatt arbeitet.") {
                        PillToggle(isOn: $store.settings.loadingQuipsEnabled)
                    }
                    PillRow(title: "Grabenanflug (KI-Phase)", subtitle: "Ein Pixel-Sternenjäger fliegt während Bildpass und KI-Zusammenfassung auf die Raumstation zu.") {
                        PillToggle(isOn: $store.settings.trenchRunEnabled)
                    }
                    PillRow(title: "Sehr langer Hund", subtitle: "Passt die Kapitelleiste beim Vorlesen nicht mehr ins Fenster, wird sie zum Hals eines Hundes.") {
                        PillToggle(isOn: $store.settings.lesserDogEnabled)
                    }
                    PillRow(title: "Pixel-Modus", subtitle: "Die ganze App im Look von 1998. Mit Sicherheitsabfrage. Mehreren.") {
                        PillToggle(isOn: Binding(
                            get: { store.settings.pixelMode },
                            set: { on in if on { fun?.requestPixelMode() } else { store.settings.pixelMode = false } }
                        ))
                    }
                    AchievementsGrid(
                        unlocked: store.settings.unlockedAchievements,
                        dogPets: store.settings.dogPets,
                        onReset: {
                            store.settings.unlockedAchievements = [:]
                            store.settings.dogPets = 0
                        }
                    )
                }
            }
        }
    }
}

/// System or one of the app languages (also Français, Español,
/// Italiano), applied on relaunch (macOS loads the app's
/// language at start); the restart button relaunches immediately.
private struct LanguageRow: View {
    @Environment(SettingsStore.self) private var settingsStore
    @State private var launchedWith = AppLanguage.current

    private var pendingRestart: Bool {
        let chosen = settingsStore.settings.appLanguage
        let effective = chosen == .system ? AppLanguage.resolvedSystemLanguage() : chosen.rawValue
        return effective != launchedWith
    }

    var body: some View {
        @Bindable var store = settingsStore
        PillRow(title: "App-Sprache", subtitle: pendingRestart ? "Wird nach dem Neustart übernommen." : "„System“ folgt der Sprache deines Macs.") {
            HStack(spacing: 10) {
                PillPicker(selection: $store.settings.appLanguage, options:
                    [PillOption(value: AppLanguage.system, label: "System", systemImage: "globe")]
                    + AppLanguage.concrete.map { PillOption(value: $0, label: $0.displayName, verbatim: true) })
                if pendingRestart {
                    Button("Neu starten") { relaunch() }
                        .buttonStyle(FlowButtonStyle(variant: .prominent, size: .small))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(Theme.Motion.flow, value: pendingRestart)
        }
        .onChange(of: settingsStore.settings.appLanguage) { _, language in
            language.apply()
        }
    }

    private func relaunch() {
        let url = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

/// Live miniature librarian cat beside the Pixel-Detail picker so low vs. high
/// pixelation is immediately visible.
private struct PixelCatDetailPreview: View {
    let detail: PixelDetail

    private var catImage: CGImage {
        let layer = PixelKit.catSprite(PixelKit.CatPose(eyes: 1.0, look: 0), detail: detail)
        return PixelKit.cgImage(layer, scale: 1)
    }

    var body: some View {
        Image(decorative: catImage, scale: 1.0)
            .interpolation(.none)
            .resizable()
            .scaledToFit()
        .frame(width: 44, height: 48)
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        .help(detail == .high ? L("Hohes Pixel-Detail") : L("Niedriges Pixel-Detail"))
    }
}

/// Visual grid for switching between the code-rendered macOS app icons.
private struct AppIconPicker: View {
    @Binding var selection: AppIconStyle
    @Environment(\.flowAccent) private var accent

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 10)], spacing: 10) {
            ForEach(AppIconStyle.allCases) { style in
                let isSelected = selection == style
                Button {
                    selection = style
                } label: {
                    VStack(spacing: 6) {
                        Image(nsImage: AppIconRenderer.thumbnail(for: style))
                            .resizable()
                            .scaledToFit()
                            .frame(width: 60, height: 60)
                        Text(style.displayName)
                            .flowFont(.caption2, weight: isSelected ? .semibold : .regular)
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isSelected ? accent.color.opacity(0.14) : Color.primary.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(isSelected ? accent.color : Color.clear, lineWidth: 2)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Template preview row: three mode cards + one example setting.
private struct AppearancePreview: View {
    @State private var example = true

    var body: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 10)], spacing: 10) {
                cards
            }
            PillRow(title: "Eine Einstellung", subtitle: "Jede Einstellung ist eine Pille: Text links, Steuerung rechts.") {
                PillToggle(isOn: $example)
            }
        }
    }

    @ViewBuilder
    private var cards: some View {
        previewCard("Hören", "Große Bühne mit Cover und Ambiente", "headphones", prominent: true)
        previewCard("Lesen", "Text als Buchseite, Satz für Satz", "text.book.closed", prominent: false)
        previewCard("Lernen", "Inhaltsverzeichnis und Text nebeneinander", "rectangle.split.3x1", prominent: false)
    }

    private func previewCard(_ title: String, _ subtitle: String, _ image: String, prominent: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: image)
                .appFont(size: 17, weight: .semibold)
                .foregroundStyle(prominent ? AnyShapeStyle(Color.white) : AnyShapeStyle(.tint))
                .frame(width: 44, height: 44)
                .background(Circle().fill(prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(.tint.opacity(0.14))))
            VStack(alignment: .leading, spacing: 2) {
                Text(L(title)).flowFont(.body, weight: .semibold)
                Text(L(subtitle)).flowFont(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .flowSurface(cornerRadius: Theme.Radius.card)
    }
}

/// Unlocked and still hidden achievements.
private struct AchievementsGrid: View {
    let unlocked: [String: Date]
    let dogPets: Int
    var onReset: () -> Void
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Erfolge").flowFont(.body, weight: .semibold)
                Spacer()
                Text(String(format: L("%d von %d"), unlocked.count, Achievement.allCases.count))
                    .flowFont(.caption).foregroundStyle(.secondary)
                if !unlocked.isEmpty || dogPets > 0 {
                    Button(L("Zurücksetzen")) { confirmReset = true }
                        .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8)], spacing: 8) {
                ForEach(Achievement.allCases) { achievement in
                    let done = unlocked[achievement.rawValue] != nil
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: done ? achievement.systemImage : "lock.fill")
                            .frame(width: 24)
                            .padding(.top, 2)
                            .foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: done ? achievement.title : "???").flowFont(.callout, weight: .semibold)
                            Text(verbatim: done ? achievement.detail : L("Noch nicht freigeschaltet"))
                                .flowFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(done ? 0.05 : 0.025)))
                }
            }
            if dogPets > 0 {
                Text(String(format: L("Den Hund %d-mal gestreichelt."), dogPets))
                    .flowFont(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(18)
        .flowSurface(cornerRadius: Theme.Radius.row)
        .alert(L("Alle Erfolge zurücksetzen?"), isPresented: $confirmReset) {
            Button(L("Zurücksetzen"), role: .destructive) { onReset() }
            Button(L("Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Dadurch werden alle bisher freigeschalteten Erfolge und der Streichelzähler geleert."))
        }
    }
}
