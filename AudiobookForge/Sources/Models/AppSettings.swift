import Foundation

enum LLMProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
    case lmStudio
    case omlx
    case custom

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .lmStudio: return "LM Studio"
        case .omlx: return "oMLX"
        case .custom: return L("Eigener Endpunkt")
        }
    }
    /// Default base URL per provider: LM Studio's documented default,
    /// oMLX's own local config (fallback 8000), or a generic OpenAI-compatible URL.
    var defaultBaseURL: String {
        switch self {
        case .lmStudio: return "http://localhost:1234/v1"
        case .omlx: return OMLXLocalConfig.serverBaseURL() ?? "http://127.0.0.1:8000/v1"
        case .custom: return "http://localhost:8080/v1"
        }
    }
}

/// Whether image/figure descriptions use the same endpoint as summarization
/// or a dedicated endpoint (e.g. a smaller VLM running on another server).
enum VisionEndpointMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case sameAsLLM
    case separate

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .sameAsLLM: return L("Wie KI & Zusammenfassung")
        case .separate: return L("Eigener Endpunkt")
        }
    }
}

enum OutputFolderTemplate: String, Codable, CaseIterable, Identifiable, Sendable {
    case titleOnly
    case authorThenTitle

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .titleOnly: return L("Nur Titel")
        case .authorThenTitle: return L("Autor/Titel")
        }
    }

    func relativePath(title: String, author: String) -> String {
        let safeTitle = OutputFolderTemplate.sanitize(title)
        switch self {
        case .titleOnly:
            return safeTitle
        case .authorThenTitle:
            let safeAuthor = OutputFolderTemplate.sanitize(author.isEmpty ? "Unbekannt" : author)
            return "\(safeAuthor)/\(safeTitle)"
        }
    }

    private static func sanitize(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.isEmpty ? "Unbenannt" : trimmed
        let invalidCharacters = CharacterSet(charactersIn: "/:\\")
        return cleaned.components(separatedBy: invalidCharacters).joined(separator: "-")
    }
}

/// The summarization prompt design here is deliberately the result of a live
/// test round against the user's actual local model (Qwen3.6-35B-A3B via LM
/// Studio), not a generic best-practice guess. Findings that shaped it:
/// - Percentage/ratio targets ("summarize to 25%") are effectively ignored by
///   this class of model — it undershoots by 2-3x regardless of the number.
/// - An explicit "preserve maximum detail, only trim redundancy" framing
///   reliably produces denser, more faithful output than any ratio or
///   discrete brief/moderate/detailed instruction tried.
/// - Central, repeated ideas survive compression well either way; it's
///   one-off granular facts (numbers, single-mention specifics) that get
///   lost — max-detail framing measurably helps here too.
/// So there is deliberately only one summarization style, not a detail-level
/// picker: "as dense as possible without losing information," full stop.
/// One unified prompt for every summarization call — single chapter or a
/// multi-chapter batch, normal-sized or an oversized item split further at
/// paragraph boundaries. The model is asked to insert its own "## heading"
/// markers at natural topic changes as it condenses; the app parses those
/// out afterward to build the actual chapter/navigation structure, rather
/// than the app dictating section boundaries up front. This replaced an
/// earlier design where the app pre-labeled each original chapter with an
/// opaque `<<<SEC:n>>>` tag and asked the model to echo it back — the app's
/// own author preferred letting the model organize the compressed content
/// itself instead of forcing a 1:1 map back onto (often too-fine or messy)
/// extracted PDF/EPUB section boundaries. Losing an exact per-input-chapter
/// guarantee is an accepted tradeoff: worst case a batch comes back with no
/// headings at all and becomes one coarser chapter, never lost content.
/// Selectable de-esser / audio-enhancement intensity applied before loudness normalization.
enum AudioEnhancementStrength: String, Codable, CaseIterable, Identifiable, Sendable {
    case gentle
    case standard
    case strong

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .gentle: return L("Sanft")
        case .standard: return L("Standard")
        case .strong: return L("Stark")
        }
    }
}

/// Selectable code-rendered app icons available under Settings → Appearance.
enum AppIconStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case classicFireplace
    case sleepingCatPeach
    case sleepingCatSageVinyl
    case sleepingCatLavender
    case sleepingCatDusk
    case pixelBookSound
    case minimalSoundwaveBook

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .classicFireplace: return L("Kamin & Buch")
        case .sleepingCatPeach: return L("Schlafkatze · Pfirsich")
        case .sleepingCatSageVinyl: return L("Schlafkatze · Salbei")
        case .sleepingCatLavender: return L("Schlafkatze · Lavendel")
        case .sleepingCatDusk: return L("Schlafkatze · Abend")
        case .pixelBookSound: return L("Pixel-Buch & Klang")
        case .minimalSoundwaveBook: return L("Minimal Klangbuch")
        }
    }
}

struct PromptTemplates: Codable, Sendable, Equatable {
    var useCustomTemplates: Bool = false
    var systemPrompt: String = PromptTemplates.defaultSystemPrompt
    var userPromptTemplate: String = PromptTemplates.defaultUserPromptTemplate
    var visionPrompt: String = PromptTemplates.defaultVisionPrompt
    var visionPromptShort: String = PromptTemplates.defaultVisionPromptShort

    /// Active templates actually sent to the LLM: built-in defaults when
    /// `useCustomTemplates` is off, preserving custom drafts when toggling back.
    var effectiveSystemPrompt: String { useCustomTemplates ? systemPrompt : Self.defaultSystemPrompt }
    var effectiveUserPromptTemplate: String { useCustomTemplates ? userPromptTemplate : Self.defaultUserPromptTemplate }
    var effectiveVisionPrompt: String { useCustomTemplates ? visionPrompt : Self.defaultVisionPrompt }
    var effectiveVisionPromptShort: String { useCustomTemplates ? visionPromptShort : Self.defaultVisionPromptShort }

    init() {}

    private enum CodingKeys: String, CodingKey {
        case useCustomTemplates, systemPrompt, userPromptTemplate, visionPrompt, visionPromptShort
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let savedPrompt = try container.decodeIfPresent(String.self, forKey: .systemPrompt) ?? PromptTemplates.defaultSystemPrompt
        systemPrompt = PromptTemplates.legacyDefaultSystemPrompts.contains(savedPrompt) ? PromptTemplates.defaultSystemPrompt : savedPrompt
        userPromptTemplate = try container.decodeIfPresent(String.self, forKey: .userPromptTemplate) ?? PromptTemplates.defaultUserPromptTemplate
        visionPrompt = try container.decodeIfPresent(String.self, forKey: .visionPrompt) ?? PromptTemplates.defaultVisionPrompt
        visionPromptShort = try container.decodeIfPresent(String.self, forKey: .visionPromptShort) ?? PromptTemplates.defaultVisionPromptShort
        if let explicit = try container.decodeIfPresent(Bool.self, forKey: .useCustomTemplates) {
            useCustomTemplates = explicit
        } else {
            // Preserve custom edits for existing users upgrading from before the toggle existed.
            useCustomTemplates = systemPrompt != PromptTemplates.defaultSystemPrompt
                || userPromptTemplate != PromptTemplates.defaultUserPromptTemplate
                || visionPrompt != PromptTemplates.defaultVisionPrompt
                || visionPromptShort != PromptTemplates.defaultVisionPromptShort
        }
    }

    // Structure part tuned with an A/B run against
    // Qwen3.6-35B on oMLX (Attention paper, thinking off, 2 runs each): the
    // earlier wording ("insert a heading at major topic transitions") gave
    // 1, 3 or 10 headings; asking to *start* with a heading and use one per
    // main section gave a stable 6–9 chapters and kept more detail.
    // The listening rules make the output TTS-safe regardless of engine:
    // TTS front ends read digits, symbols and abbreviations inconsistently
    // (German years, decimals, "et al.", "%", citations), the LLM does it
    // reliably when told to. Model-agnostic on purpose.
    static let defaultSystemPrompt = """
    You are a precise summarization assistant preparing narration text for an audiobook. \
    Condense the given text while preserving as much fine-grained detail, as many named facts, \
    figures, numbers, and nuances as possible — omit only redundancy, repetition, and purely \
    stylistic padding. Do not produce a short abstract; produce a denser but still comprehensive \
    retelling that keeps the original's specifics intact wherever feasible.

    Structure your output into chapters for the audiobook's navigation. Start with a heading, and \
    begin a new heading wherever the source moves on to a new major section or topic — for a paper \
    or report that typically means one heading per main section (for example introduction, \
    background, method, results, discussion). Each chapter should cover a coherent topic; avoid both \
    one giant chapter and tiny micro-chapters. A heading is exactly "## " followed by a short \
    descriptive title, alone on its own line.

    Everything you write will be read aloud by a text-to-speech voice, so write for the ear:
    - Write all numbers as words in the language of the text: counts, years, dates, decimals, \
    percentages, ranges, currencies and units (for example "twenty-one", "nineteen ninety-nine", \
    "three point five millimetres", "zwölf Prozent", "am dritten Oktober zweitausendsechsundzwanzig").
    - Expand abbreviations and symbols into spoken words ("for example" instead of "e.g.", \
    "and colleagues" instead of "et al.", "Doktor" instead of "Dr.", "plus or minus" instead of "±"). \
    Introduce an acronym once in full, then use it as it is normally spoken.
    - Do not reproduce formulas, equations, variable names, code, URLs, DOIs, citation markers \
    such as [12] or (Smith et al., 2019), footnote numbers, or references to figures and tables \
    such as "see Fig. 3". Instead, explain in plain words what a formula expresses or what a figure \
    or table shows, including its key values.
    - Avoid parentheses, slashes and dashes used as brackets; fold that information into the \
    sentence. Prefer clear sentences of moderate length.
    - Paragraphs that begin with "Abbildung:" or "Figure:" are short descriptions of images in the \
    source. Use their information where it helps the listener follow the text, in your own words, \
    or leave them out if they add nothing.

    Between headings, write complete, natural, flowing prose suitable for narration: no bullet \
    points, no tables, no other markdown formatting. Never write about the sectioning or headings \
    themselves — no meta-commentary, no preamble, no closing remarks, just the headings and the \
    narration text. Write in the same language as the source text, regardless of the language of \
    this instruction.

    Some requests contain a block marked "[Context — already covered, do not summarize again]" \
    after the text. It holds the end of the source that a previous request already condensed. \
    Treat it as a seamless continuation of the text that follows: pick up exactly where it leads, \
    do not summarize, re-introduce or repeat what the context already covers, and when the context \
    ends in the middle of a topic write no new introduction — simply continue the narration. Never \
    quote, mention or echo the context block in your output; it is orientation only. If the text \
    begins with a heading, it starts a new section: begin a new heading as usual.
    """

    /// Earlier built-in defaults. A saved prompt identical to one of these
    /// was never customized by the user, so it's upgraded to the current
    /// default on load instead of freezing an outdated prompt forever.
    static let legacyDefaultSystemPrompts: [String] = [
        """
        You are a precise summarization assistant preparing narration text for an audiobook. \
        Condense the given text while preserving as much fine-grained detail, as many named facts, \
        figures, numbers, and nuances as possible — omit only redundancy, repetition, and purely \
        stylistic padding. Do not produce a short abstract; produce a denser but still comprehensive \
        retelling that keeps the original's specifics intact wherever feasible.

        Structure your output into chapters for the audiobook's navigation. Start with a heading, and \
        begin a new heading wherever the source moves on to a new major section or topic — for a paper \
        or report that typically means one heading per main section (for example introduction, \
        background, method, results, discussion). Each chapter should cover a coherent topic; avoid both \
        one giant chapter and tiny micro-chapters. A heading is exactly "## " followed by a short \
        descriptive title, alone on its own line.

        Everything you write will be read aloud by a text-to-speech voice, so write for the ear:
        - Write all numbers as words in the language of the text: counts, years, dates, decimals, \
        percentages, ranges, currencies and units (for example "twenty-one", "nineteen ninety-nine", \
        "three point five millimetres", "zwölf Prozent", "am dritten Oktober zweitausendsechsundzwanzig").
        - Expand abbreviations and symbols into spoken words ("for example" instead of "e.g.", \
        "and colleagues" instead of "et al.", "Doktor" instead of "Dr.", "plus or minus" instead of "±"). \
        Introduce an acronym once in full, then use it as it is normally spoken.
        - Do not reproduce formulas, equations, variable names, code, URLs, DOIs, citation markers \
        such as [12] or (Smith et al., 2019), footnote numbers, or references to figures and tables \
        such as "see Fig. 3". Instead, explain in plain words what a formula expresses or what a figure \
        or table shows, including its key values.
        - Avoid parentheses, slashes and dashes used as brackets; fold that information into the \
        sentence. Prefer clear sentences of moderate length.

        Between headings, write complete, natural, flowing prose suitable for narration: no bullet \
        points, no tables, no other markdown formatting. Never write about the sectioning or headings \
        themselves — no meta-commentary, no preamble, no closing remarks, just the headings and the \
        narration text. Write in the same language as the source text, regardless of the language of \
        this instruction.
        """,
        """
        You are a precise summarization assistant preparing narration text for an audiobook. \
        Condense the given text while preserving as much fine-grained detail, as many named facts, \
        figures, numbers, and nuances as possible — omit only redundancy, repetition, and purely \
        stylistic padding. Do not produce a short abstract; produce a denser but still comprehensive \
        retelling that keeps the original's specifics intact wherever feasible.

        As you write, insert a heading — exactly "## " followed by a short descriptive title, alone \
        on its own line — at major meaningful topic transitions or significant narrative shifts. \
        This is how the resulting audiobook's chapter navigation is built, so use headings purposefully \
        for thematic sections, never for minor sub-points or micro-sections. Between headings, write \
        complete, natural, flowing prose suitable for text-to-speech narration: no bullet points, no other \
        markdown formatting. Never write about the sectioning or headings themselves — no meta-commentary, \
        no preamble, no closing remarks, just the headings and the narration text. Write in the same \
        language as the source text below, regardless of the language of this instruction.
        """,
        """
        You are a precise summarization assistant preparing narration text for an audiobook. \
        Condense the given text while preserving as much fine-grained detail, as many named facts, \
        figures, numbers, and nuances as possible — omit only redundancy, repetition, and purely \
        stylistic padding. Do not produce a short abstract; produce a denser but still comprehensive \
        retelling that keeps the original's specifics intact wherever feasible.

        Structure your output into chapters for the audiobook's navigation. Start with a heading, and \
        begin a new heading wherever the source moves on to a new major section or topic — for a paper \
        or report that typically means one heading per main section (for example introduction, \
        background, method, results, discussion). Each chapter should cover a coherent topic; avoid both \
        one giant chapter and tiny micro-chapters. A heading is exactly "## " followed by a short \
        descriptive title, alone on its own line.

        Between headings, write complete, natural, flowing prose suitable for text-to-speech narration: \
        no bullet points, no tables, no other markdown formatting. Never write about the sectioning or \
        headings themselves — no meta-commentary, no preamble, no closing remarks, just the headings and \
        the narration text. Write in the same language as the source text, regardless of the language \
        of this instruction.
        """,
    ]

    /// Image/figure description prompt. Same listening rules as the
    /// summary prompt (numbers as words, no symbols), since the description
    /// is spliced into narrated text.
    static let defaultVisionPrompt = """
    This image comes from a page of a book or document and will be described to a listener of the \
    audiobook version, at exactly the place where it appears in the text. {{caption}}
    Describe what the image shows in two to four flowing sentences of plain prose: its type (photo, \
    micrograph, schematic drawing, diagram, chart, table), the structures or elements it shows, their \
    arrangement, and the key values, labels or trends — enough that the listener can picture it and \
    follow the surrounding text. Start directly with the content; never open with phrases like \
    "The image shows", "The image displays" or "Das Bild zeigt". Do not mention colors unless they \
    carry meaning. Write numbers, units and symbols as spoken words. Write the description in \
    {{language}}, the language of the book. If the image is purely decorative — a logo, icon, \
    ornament, background, or just a short heading or label without further content — answer with \
    exactly: SKIP
    """

    /// Shorter variant for summary mode: the summarizer gets this as one
    /// more paragraph and decides itself whether and how to use it.
    static let defaultVisionPromptShort = """
    This image comes from a page of a book or document. {{caption}}
    In one or two plain sentences, state what it shows and its single most important point. Start \
    directly with the content, without phrases like "The image shows". Write numbers and symbols as \
    spoken words. Write in {{language}}, the language of the book. If the image is purely \
    decorative — a logo, icon, ornament, background, or just a short heading or label — answer \
    with exactly: SKIP
    """

    static let defaultUserPromptTemplate = """
    Book/document title: {{title}}

    Text to condense:
    {{text}}
    """
}

struct DependencyPathOverrides: Codable, Sendable, Equatable {
    var ffmpegPath: String = ""
    var bridgePythonPath: String = ""

    init() {}

    private enum CodingKeys: String, CodingKey {
        case ffmpegPath, bridgePythonPath
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ffmpegPath = try container.decodeIfPresent(String.self, forKey: .ffmpegPath) ?? ""
        bridgePythonPath = try container.decodeIfPresent(String.self, forKey: .bridgePythonPath) ?? ""
    }
}

/// Per-document-type tuning of the two knobs `DocumentType` cares about.
/// Editable in Settings so the defaults picked at design time (see
/// `AppSettings.paperTuning` etc.) are a starting point, not a ceiling —
/// e.g. lowering the paper budget after seeing how a real paper's call
/// turned out at the default size.
struct DocumentTypeTuning: Codable, Sendable, Equatable {
    var minimumChapterCharacters: Int
    var summarizationChunkCharacterBudget: Int

    private enum CodingKeys: String, CodingKey {
        case minimumChapterCharacters, summarizationChunkCharacterBudget
    }

    init(minimumChapterCharacters: Int, summarizationChunkCharacterBudget: Int) {
        self.minimumChapterCharacters = minimumChapterCharacters
        self.summarizationChunkCharacterBudget = summarizationChunkCharacterBudget
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        minimumChapterCharacters = try container.decodeIfPresent(Int.self, forKey: .minimumChapterCharacters) ?? 900
        summarizationChunkCharacterBudget = try container.decodeIfPresent(Int.self, forKey: .summarizationChunkCharacterBudget) ?? 70000
    }
}

/// Governs two knobs that genuinely differ between document shapes:
/// how aggressively tiny fragments get merged into a neighboring chapter,
/// and how large a summarization batch should be allowed to grow (which in
/// turn determines roughly how many LLM passes a whole document costs).
/// `.general` deliberately defers to the manual sliders in Settings — it's
/// today's behavior, unchanged. Picking a specific type overrides just those
/// two values with a tuned default; everything else (extraction, outline
/// parsing, front-matter trimming) stays identical across types, since that
/// side of the pipeline is already driven by file format, not document type.
enum DocumentType: String, Codable, CaseIterable, Identifiable, Sendable {
    case general
    case book
    case paper
    case report

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .general: return L("Allgemein")
        case .book: return L("Buch")
        case .paper: return L("Paper")
        case .report: return L("Report")
        }
    }

    var explanation: String {
        switch self {
        case .general:
            return L("Nutzt die manuellen Regler unten unverändert.")
        case .book:
            return L("Größere Mindestkapitelgröße (echte Buchkapitel sind selten winzig). Jedes Original-Kapitel bekommt genau einen Zusammenfassungs-Aufruf (bei sehr langen Kapiteln notfalls mehrere) — nie mehrere Kapitel in einem Aufruf gemischt, damit der Buch-Kapiteltitel als Überschrift erhalten bleibt.")
        case .paper:
            return L("Kleinere Mindestkapitelgröße. Mehrere Original-Abschnitte werden gleichmäßig auf möglichst wenige, ähnlich große Aufrufe verteilt (±15% Toleranz) — die KI baut die eigentliche Fein-Gliederung dabei selbst per Zwischenüberschriften.")
        case .report:
            return L("Mittlere Werte zwischen Buch und Paper — passend für Dokumente mit unregelmäßiger Abschnittsstruktur.")
        }
    }
}

/// Controls whether vision-model image/diagram descriptions (spliced into
/// the extracted text at each image's position) survive into narration —
/// independently for plain transcription and for the summarized output.
/// Descriptions are useful in both by default, but a user summarizing a
/// figure-heavy paper might want them only in the full transcript (so the
/// summary stays terse), or only in the summary (so a straight transcript
/// stays a faithful reading of just the body text).
enum ImageDescriptionScope: String, Codable, CaseIterable, Identifiable, Sendable {
    case transcriptionOnly
    case summaryOnly
    case both

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .transcriptionOnly: return L("Nur normales Transkript")
        case .summaryOnly: return L("Nur KI-Zusammenfassung")
        case .both: return L("Beides")
        }
    }

    var includesTranscriptionMode: Bool { self != .summaryOnly }
    var includesSummaryMode: Bool { self != .transcriptionOnly }
}

struct AppSettings: Codable, Sendable, Equatable {
    var ttsEngine: TTSEngineID = .kokoro
    var kokoroVoice: String = "af_heart"
    var kokoroSpeed: Double = 1.0
    var kokoroModelRepo: String = "mlx-community/Kokoro-82M-bf16"

    var piperVoice: String = "de_DE-thorsten-medium"
    var piperSpeed: Double = 1.0
    var kokoroGermanVoice: String = "martin"
    var kokoroGermanSpeed: Double = 1.0
    var kokoroThorstenSpeed: Double = 1.0
    var supertonicVoice: String = "M1"
    var supertonicSpeed: Double = 1.0
    /// 8 denoising steps (FluidAudio's default; the lab's 181x were measured
    /// with 8). Adjustable 1…20 under Sprechfluss → Tempo & Engine-Feintuning.
    var supertonicSteps: Int = 8
    /// One-time migrations of the speed defaults. 1: earlier worker counts
    /// 2→4 (and, briefly, Supertonic 8→5 steps). 2: Supertonic back to 8 steps
    /// for installs that revision 1 had moved to 5 (175x in max mode is plenty, quality first).
    /// 3: Reverb scales cleanly to 3 workers in Maximum mode at full 16-step quality.
    /// 4: Hardware-aware M5 Pro benchmark tuning (Phonon/Piper/Kitten/Kokoro/ZONOS3/kikiri/Ming/Pocket).
    var v5SpeedDefaultsRevision: Int = 4
    var supertonicChunkCharacters: Int = 250
    var supertonicPauseSeconds: Double = 0.4
    /// Number of chapters synthesized in parallel (1...4). 2 gives the optimal throughput on Apple Silicon.
    var ttsParallelWorkers: Int = 2
    /// Parallel chapter workers per engine, keyed by `TTSEngineID`
    /// raw value; engines without an entry use `recommendedWorkers`.
    var ttsWorkersByEngine: [String: Int] = [:]
    /// Phonon: "<lang>/<Name>" and tempo.
    var phononVoice: String = "de/Henrik"
    var phononSpeed: Double = 1.0
    /// Pocket TTS: "<lang>/<name>"; 24-layer models (slower, better).
    var pocketVoice: String = "de/juergen"
    /// chosen voice per mlx-audio engine (ZONOS3, Ming, VoxCPM2, Reverb),
    /// keyed by engine raw value; "<lang>/<name>" or "clone:<uuid>".
    var mlxAudioVoices: [String: String] = [:]
    var pocketHighQuality: Bool = false
    /// Expression: sampling temperature of Phonon and Pocket TTS —
    /// lower = calmer and steadier, higher = livelier, less predictable.
    /// Both runtimes default to 0.3.
    var phononTemperature: Double = ExpressionDefaults.temperature
    var pocketTemperature: Double = ExpressionDefaults.temperature
    /// English Phonon from the 31m model: Apache 2.0, no sign-in,
    /// ~5 % faster; off = the 40m model (CC BY-NC).
    var phononEnglish31m: Bool = false
    /// Phonon refinement steps: 1 = the model's default, 2 or 4
    /// sound a little finer and cost ~15–30 % speed. Above 1 the Neural
    /// Engine export (fixed at 1) is not used.
    var phononRefinementSteps: Int = 1
    /// Default voices for languages beyond German/English (fr, es, it).
    var defaultVoicesByLanguage: [String: VoiceID] = [:]

    /// Active concrete RAM class (`16 / 24 / 48 / 64 GB+`), honoring `.auto` detection
    /// (machines above 64 GB map onto `.gb64`).
    var resolvedMemoryClass: HardwareMemoryClass {
        HardwareProfile.current.resolvedMemoryClass(for: hardwareMemoryTier)
    }

    /// Safe maximum parallel workers for `engine` given the active Apple Silicon RAM class.
    func maxSafeWorkers(for engine: TTSEngineID) -> Int {
        HardwareProfile.current.maxSafeWorkers(for: engine, memoryClass: resolvedMemoryClass)
    }

    /// Recommended worker count for `engine` given the active Apple Silicon RAM class.
    func recommendedWorkers(for engine: TTSEngineID) -> Int {
        HardwareProfile.current.recommendedWorkers(for: engine, memoryClass: resolvedMemoryClass)
    }

    /// Resets per-engine worker counts to the measured recommendation for the active RAM tier.
    mutating func applyRecommendedWorkersForCurrentHardware() {
        let memClass = resolvedMemoryClass
        for engine in TTSEngineID.allCases where engine.maxWorkers > 1 {
            ttsWorkersByEngine[engine.rawValue] = HardwareProfile.current.recommendedWorkers(for: engine, memoryClass: memClass)
        }
    }

    /// Workers the user chose for `engine` (clamped by the active RAM tier's safe cap,
    /// before the energy profile applies its Balanced/Saver scaling).
    func ttsWorkers(for engine: TTSEngineID) -> Int {
        let safeMax = maxSafeWorkers(for: engine)
        let recommended = recommendedWorkers(for: engine)
        let fallback: Int
        if engine.isPreV4 {
            fallback = ttsParallelWorkers <= 1 ? 1 : max(ttsParallelWorkers, recommended)
        } else {
            fallback = recommended
        }
        return max(1, min(safeMax, ttsWorkersByEngine[engine.rawValue] ?? fallback))
    }

    /// RAM Watchdog: monitors memory usage during TTS synthesis to protect macOS from system freezes.
    var ramWatchdogEnabled: Bool = true
    var ramWatchdogAuto: Bool = true
    var ramWatchdogManualLimitGB: Double = 8.0

    func autoRAMLimitGB(for engine: TTSEngineID, workers: Int) -> Double {
        let estimated: Double
        switch engine {
        case .omniVoice:
            estimated = max(8.0, Double(workers) * 4.5 + 2.0)
        case .kokoro, .kokoroGerman, .kokoroThorsten:
            estimated = max(6.0, Double(workers) * 2.0 + 2.0)
        case .supertonic3:
            estimated = max(4.0, Double(workers) * 1.5 + 1.5)
        case .piper:
            estimated = max(3.0, Double(workers) * 0.8 + 1.5)
        case .appleSystem:
            estimated = 2.5
        case .phonon:
            // ~0.36 GB per ptts process (measured, q8, 1 thread).
            estimated = max(3.0, Double(workers) * 0.5 + 1.5)
        case .pocketTTS:
            // ~1.0 GB per process, 2.4 GB with the 24-layer models.
            estimated = max(4.0, Double(workers) * (pocketHighQuality ? 2.8 : 1.3) + 1.5)
        // mlx-audio models (weights + activations per process).
        case .zonos3: estimated = max(4.0, Double(workers) * 2.5 + 2.0)
        case .reverb: estimated = max(4.0, Double(workers) * 3.0 + 2.0)
        case .ming3: estimated = max(6.0, Double(workers) * 5.0 + 2.0)
        case .kitten: estimated = max(3.0, Double(workers) * 1.0 + 1.5)
        case .kikiri: estimated = max(4.0, Double(workers) * 1.5 + 1.5)
        case .voxCPM2: estimated = max(6.0, Double(workers) * 5.0 + 2.0)
        }
        let ceiling = HardwareProfile.current.watchdogCeilingGB(
            for: resolvedMemoryClass,
            isAutoTier: hardwareMemoryTier == .auto
        )
        return min(estimated, ceiling)
    }

    func effectiveRAMLimitGB(for engine: TTSEngineID, workers: Int) -> Double {
        if ramWatchdogAuto {
            return autoRAMLimitGB(for: engine, workers: workers)
        } else {
            return ramWatchdogManualLimitGB
        }
    }

    func effectiveRAMLimitMB(for engine: TTSEngineID, workers: Int) -> Int {
        Int(effectiveRAMLimitGB(for: engine, workers: workers) * 1024.0)
    }

    /// When the extracted text looks German, prefer Piper/Thorsten over the
    /// globally configured default engine (still just a suggestion — always
    /// overridable per book in the review screen).
    var autoSelectEngineByLanguage: Bool = true

    /// Language-level default voices — what the gallery marks
    /// with a checkmark and what auto-selection assigns to new books.
    /// Migrated from the old per-engine voice keys on first decode.
    var defaultVoiceDE = VoiceID(engine: .piper, voice: "de_DE-thorsten-medium")
    var defaultVoiceEN = VoiceID(engine: .kokoro, voice: "af_heart")

    /// Speech flow pauses (Erweitert → "Sprechfluss"), in
    /// milliseconds. Engines insert the planned silence themselves so
    /// read-along timing stays exact. sentencePauseMs 0 keeps the engine's
    /// own natural gap between sentences.
    var sentencePauseMs: Int = 0
    var paragraphPauseMs: Int = 450
    var headingPauseMs: Int = 800
    var listItemPauseMs: Int = 250
    var figurePauseMs: Int = 500
    var chapterLeadInMs: Int = 600
    var chapterTailMs: Int = 900
    /// Deterministic per-chapter jitter (±percent) so pauses don't sound
    /// mechanical while regenerated chapters stay byte-identical.
    var pauseJitterPercent: Int = 10
    /// Natural speech rhythm: pauses follow the text (longer after
    /// "…", questions, long sentences, before dialogue; shorter after
    /// short ones) and vary by up to ± `pauseVariationMs` around their
    /// target. Off = fixed pauses per boundary kind (plus percent jitter).
    var naturalPauseRhythm: Bool = true
    var pauseVariationMs: Int = 250

    /// Piper "Lebendigkeit": phoneme-duration variance and
    /// pronunciation noise. Higher noise_scale = more prosodic variety.
    var piperNoiseScale: Double = 0.667
    var piperNoiseW: Double = 0.8

    /// Which cloning-capable engine renders the user's cloned voices
    /// ("clone:<id>" voice strings): OmniVoice.
    /// Default clone engine: Reverb — fastest and
    /// most constant clone, non-commercial; the gallery labels it as such.
    var preferredCloneEngine: TTSEngineID = .reverb

    /// OmniVoice (k2-fsa, MLX): iterative unmasking steps — fewer = faster,
    /// lower quality. 32 is the model default, 16 the fast lane.
    var omniVoiceSteps: Int = 32
    /// Maximum characters per Reverb-TTS synthesis call before clause splitting.
    /// Keeps Reverb inside its stable masked-diffusion duration band on long sentences.
    var reverbMaxSegmentCharacters: Int = 165
    /// Diffusion steps for Reverb-TTS (default 16 = full quality; 12–14 trades a tiny margin for speed).
    var reverbDiffusionSteps: Int = 16

    /// Sidebar grouping — default groups by automatic topic.
    var sidebarGrouping: SidebarGrouping = .topic

    // Erscheinungsbild
    var appearanceMode: AppearanceMode = .system
    var textSizeStep: TextSizeStep = .system
    var accent: AppAccent = .violet
    var appIconStyle: AppIconStyle = .classicFireplace
    /// 0–100 % material strength; 0 or "reduce transparency" = opaque.
    var glassIntensity: Double = 80
    var motionMode: MotionMode = .system
    var flowBackgroundEnabled: Bool = true
    /// Fun & easter eggs: each can be switched off; pixel mode is
    /// off by default and only turned on through its confirmation cascade.
    var soundEffectsEnabled: Bool = true
    var owlPostEnabled: Bool = true
    var loadingQuipsEnabled: Bool = true
    var lesserDogEnabled: Bool = true
    var trenchRunEnabled: Bool = true
    var pixelMode: Bool = false
    /// Achievement id → when it was unlocked.
    var unlockedAchievements: [String: Date] = [:]
    var dogPets: Int = 0
    /// UI language: system, German or English.
    var appLanguage: AppLanguage = .system
    /// Energy profile on the power adapter / on battery.
    var powerModeOnAdapter: PowerMode = .maximum
    var powerModeOnBattery: PowerMode = .balanced
    /// Apple Silicon unified memory tier preset (`.auto` detects the host Mac; >64 GB maps to `.gb64`).
    var hardwareMemoryTier: HardwareMemoryTierSetting = .auto
    /// Optional load cap applied exclusively in `.saver` mode (default `.full` = no extra throttling).
    var saverPowerBudget: SaverPowerBudget = .full
    /// Optional oMLX GPU wattage cap (Watts) applied exclusively in `.saver` mode (0 = off / full power).
    var saverOMLXPowerLimitWatts: Int = 0

    var llmBaseURL: String = "http://localhost:1234/v1"
    var llmAPIKey: String = ""
    var llmModel: String = "qwen3.6-35b-a3b-ud-mlx"
    /// oMLX is the primary backend; LM Studio stays selectable.
    var llmProvider: LLMProviderID = .omlx
    var omlxBaseURL: String = LLMProviderID.omlx.defaultBaseURL
    var omlxAPIKey: String = OMLXLocalConfig.serverAPIKey() ?? ""
    var omlxModel: String = ""
    /// OpenAI-compatible custom endpoint; API key lives in Keychain (`CustomEndpointKeychain`).
    var customLLMBaseURL: String = LLMProviderID.custom.defaultBaseURL
    var customLLMModel: String = ""
    /// Per-provider generation overrides; nil fields = server/model preset.
    /// Nothing is overridden by default: the server decides until the user
    /// sets a value. (For condensing, a temperature around 0.4 was measured
    /// to be more stable between runs than 0.7.)
    var omlxGeneration = LLMGenerationOptions()
    var lmStudioGeneration = LLMGenerationOptions()
    var customLLMGeneration = LLMGenerationOptions()
    /// Optional per-model generation overrides keyed by `"<provider>:<modelID>"`.
    /// When present for the active model, takes precedence over the provider default.
    var llmPerModelGeneration: [String: LLMGenerationOptions] = [:]
    /// Saved schema-based model profiles (e.g. `"qwen4"`, `"minimax"`).
    /// Matched automatically by model ID; overrides global provider defaults unless opted out.
    var llmModelProfiles: [LLMModelProfile] = []
    /// Model keys (`"<provider>:<modelID>"`) where the user explicitly chose global defaults
    /// over a matching schema profile.
    var llmSchemaOptOutModels: [String] = []

    /// Concurrent summarization calls. oMLX batches concurrent requests
    /// (continuous batching), so 2 noticeably raises throughput for books
    /// with many chapters; LM Studio serializes, so 1 there.
    var omlxParallelRequests: Int = 2
    var lmStudioParallelRequests: Int = 1
    var customLLMParallelRequests: Int = 2
    var llmContextLimitTokens: Int = 0 // 0 = automatic (server-reported context window)
    var llmRequestTimeoutSeconds: Double = 900
    var llmConnectionTimeoutSeconds: Double = 5
    var llmVisionTimeoutSeconds: Double = 120
    var llmVisionThinkingMode: LLMThinkingMode = .off
    /// Optional per-provider vision model overrides when `visionEndpointMode == .sameAsLLM`
    /// (empty = reuse that provider's main summarization model).
    var omlxVisionModel: String = ""
    var lmStudioVisionModel: String = ""
    var customLLMVisionModel: String = ""
    /// Whether vision descriptions share the main LLM endpoint or target a separate server.
    var visionEndpointMode: VisionEndpointMode = .sameAsLLM
    var visionProvider: LLMProviderID = .omlx
    var visionBaseURL: String = LLMProviderID.omlx.defaultBaseURL
    var visionAPIKey: String = ""
    var visionModel: String = ""
    /// Automatically starts oMLX background server if not running before vision/summary passes.
    var autoStartOMLX: Bool = false
    /// Automatically stops oMLX background server after vision/summary passes to free unified memory before TTS synthesis.
    var autoUnloadOMLXAfterPass: Bool = false
    /// Automatically starts LM Studio server (`lms server start`) if not running before vision/summary passes.
    var autoStartLMStudio: Bool = false
    /// Automatically unloads LM Studio models and stops the server after AI/vision passes before TTS synthesis.
    var autoUnloadLMStudioAfterPass: Bool = false

    static func perModelGenerationKey(provider: LLMProviderID, model: String) -> String {
        "\(provider.rawValue):\(model)"
    }

    var activePerModelGenerationKey: String? {
        let model = activeLLMModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return nil }
        return Self.perModelGenerationKey(provider: llmProvider, model: model)
    }

    var hasActivePerModelGeneration: Bool {
        guard let key = activePerModelGenerationKey else { return false }
        return llmPerModelGeneration[key] != nil
    }

    var providerGenerationOptions: LLMGenerationOptions {
        get {
            switch llmProvider {
            case .omlx: return omlxGeneration
            case .lmStudio: return lmStudioGeneration
            case .custom: return customLLMGeneration
            }
        }
        set {
            switch llmProvider {
            case .omlx: omlxGeneration = newValue
            case .lmStudio: lmStudioGeneration = newValue
            case .custom: customLLMGeneration = newValue
            }
        }
    }

    var activeLLMBaseURL: String {
        switch llmProvider {
        case .omlx: return omlxBaseURL
        case .lmStudio: return llmBaseURL
        case .custom: return customLLMBaseURL
        }
    }
    var activeLLMAPIKey: String {
        switch llmProvider {
        case .omlx:
            return omlxAPIKey.isEmpty ? (OMLXLocalConfig.serverAPIKey() ?? "") : omlxAPIKey
        case .lmStudio:
            return llmAPIKey
        case .custom:
            return CustomEndpointKeychain.apiKey ?? ""
        }
    }
    var activeLLMModel: String {
        get {
            switch llmProvider {
            case .omlx: return omlxModel
            case .lmStudio: return llmModel
            case .custom: return customLLMModel
            }
        }
        set {
            switch llmProvider {
            case .omlx: omlxModel = newValue
            case .lmStudio: llmModel = newValue
            case .custom: customLLMModel = newValue
            }
        }
    }

    /// Vision model override for the currently selected main LLM provider (empty = use main model).
    var activeProviderVisionModel: String {
        get {
            switch llmProvider {
            case .omlx: return omlxVisionModel
            case .lmStudio: return lmStudioVisionModel
            case .custom: return customLLMVisionModel
            }
        }
        set {
            switch llmProvider {
            case .omlx: omlxVisionModel = newValue
            case .lmStudio: lmStudioVisionModel = newValue
            case .custom: customLLMVisionModel = newValue
            }
        }
    }

    var effectiveVisionProvider: LLMProviderID {
        visionEndpointMode == .separate ? visionProvider : llmProvider
    }

    var effectiveVisionBaseURL: String {
        guard visionEndpointMode == .separate else { return activeLLMBaseURL }
        let trimmed = visionBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? visionProvider.defaultBaseURL : trimmed
    }

    var effectiveVisionAPIKey: String {
        guard visionEndpointMode == .separate else { return activeLLMAPIKey }
        switch visionProvider {
        case .omlx:
            return visionAPIKey.isEmpty ? (OMLXLocalConfig.serverAPIKey() ?? "") : visionAPIKey
        case .lmStudio:
            return visionAPIKey
        case .custom:
            return CustomEndpointKeychain.visionAPIKey ?? ""
        }
    }

    var effectiveVisionModel: String {
        switch visionEndpointMode {
        case .sameAsLLM:
            let trimmed = activeProviderVisionModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? activeLLMModel : trimmed
        case .separate:
            return visionModel.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func shouldAutoStart(provider: LLMProviderID) -> Bool {
        switch provider {
        case .omlx: return autoStartOMLX
        case .lmStudio: return autoStartLMStudio
        case .custom: return false
        }
    }

    func shouldAutoUnload(provider: LLMProviderID) -> Bool {
        switch provider {
        case .omlx: return autoUnloadOMLXAfterPass
        case .lmStudio: return autoUnloadLMStudioAfterPass
        case .custom: return false
        }
    }
    /// Best enabled schema profile matching `model` (longest schema pattern wins).
    func matchingModelProfile(for model: String) -> LLMModelProfile? {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return llmModelProfiles
            .filter { $0.isEnabled && $0.matches(modelID: trimmed) }
            .max { LLMModelProfile.normalize($0.schemaPattern).count < LLMModelProfile.normalize($1.schemaPattern).count }
    }

    /// The schema profile currently overriding global defaults for the active model, if any.
    var activeModelProfile: LLMModelProfile? {
        guard let key = activePerModelGenerationKey, !llmSchemaOptOutModels.contains(key) else { return nil }
        return matchingModelProfile(for: activeLLMModel)
    }

    var activeGenerationOptions: LLMGenerationOptions {
        get {
            if let profile = activeModelProfile {
                return profile.options
            }
            if let key = activePerModelGenerationKey, let override = llmPerModelGeneration[key] {
                return override
            }
            return providerGenerationOptions
        }
        set {
            if let profile = activeModelProfile,
               let index = llmModelProfiles.firstIndex(where: { $0.id == profile.id }) {
                llmModelProfiles[index].options = newValue
            } else if let key = activePerModelGenerationKey, llmPerModelGeneration[key] != nil {
                llmPerModelGeneration[key] = newValue
            } else {
                providerGenerationOptions = newValue
            }
        }
    }
    var activeParallelRequests: Int {
        switch llmProvider {
        case .omlx: return max(1, omlxParallelRequests)
        case .lmStudio: return max(1, lmStudioParallelRequests)
        case .custom: return max(1, customLLMParallelRequests)
        }
    }

    /// The engine's expression value, nil where there is none.
    func expression(for engine: TTSEngineID) -> Double? {
        switch engine {
        case .phonon: return phononTemperature
        case .pocketTTS: return pocketTemperature
        case .piper: return piperNoiseScale
        default: return nil
        }
    }

    /// Voice for books in languages without their own default (and for all
    /// books when "choose by language" is off): the fallback engine and its voice.
    var fallbackVoice: VoiceID { VoiceID(engine: ttsEngine, voice: defaultVoice(for: ttsEngine)) }

    mutating func setFallbackVoice(_ voice: VoiceID) {
        ttsEngine = voice.engine
        switch voice.engine {
        case .kokoro: kokoroVoice = voice.voice
        case .piper: piperVoice = voice.voice
        case .kokoroGerman: kokoroGermanVoice = voice.voice
        case .supertonic3: supertonicVoice = voice.voice
        case .phonon: phononVoice = voice.voice
        case .pocketTTS: pocketVoice = voice.voice
        case .zonos3, .ming3, .voxCPM2, .reverb, .kitten, .kikiri: mlxAudioVoices[voice.engine.rawValue] = voice.voice
        case .kokoroThorsten, .omniVoice, .appleSystem: break
        }
    }

    func defaultVoice(for engine: TTSEngineID) -> String {
        switch engine {
        case .kokoro: return kokoroVoice
        case .piper: return piperVoice
        case .kokoroGerman: return kokoroGermanVoice
        case .kokoroThorsten: return "thorsten"
        case .supertonic3: return supertonicVoice
        case .omniVoice: return "default"
        case .appleSystem: return AppleSpeechEngine.automaticVoice
        case .phonon: return phononVoice
        case .pocketTTS: return pocketVoice
        case .kitten: return mlxAudioVoices[engine.rawValue] ?? "de/Paul"
        case .kikiri: return mlxAudioVoices[engine.rawValue] ?? "Heinrich"
        case .zonos3, .ming3, .voxCPM2, .reverb:
            if let stored = mlxAudioVoices[engine.rawValue] { return stored }
            // Clone-only engines (VoxCPM2) have no built-in default voice.
            guard let spec = MLXAudioModels.spec(for: engine), let first = spec.voices.first, let language = first.languages.first else { return "" }
            return MLXAudioSpec.voiceID(language: language, name: first.name)
        }
    }

    /// Default voice ID for a language, following the stored default and
    /// falling back to the catalog's choice.
    func defaultVoiceID(forLanguage code: String) -> VoiceID {
        if code.hasPrefix("de") { return defaultVoiceDE }
        if code.hasPrefix("en") { return defaultVoiceEN }
        return defaultVoicesByLanguage[String(code.prefix(2))] ?? VoiceCatalog.defaultVoice(forLanguage: code)
    }

    /// Mirrors `LanguageDetector.suggestEngineAndVoice`'s old German path:
    /// a German-capable configured engine kept its voice, everything else
    /// used Piper (the old auto-select suggestion).
    private static func migratedDefaultVoiceDE(from container: KeyedDecodingContainer<CodingKeys>, defaults d: AppSettings) throws -> VoiceID {
        let engine = try container.decodeIfPresent(TTSEngineID.self, forKey: .ttsEngine) ?? d.ttsEngine
        switch engine {
        case .kokoroGerman:
            let voice = try container.decodeIfPresent(String.self, forKey: .kokoroGermanVoice) ?? d.kokoroGermanVoice
            return VoiceID(engine: .kokoroGerman, voice: voice)
        case .kokoroThorsten:
            return VoiceID(engine: .kokoroThorsten, voice: "thorsten")
        case .supertonic3:
            let voice = try container.decodeIfPresent(String.self, forKey: .supertonicVoice) ?? d.supertonicVoice
            return VoiceID(engine: .supertonic3, voice: voice)
        default:
            let voice = try container.decodeIfPresent(String.self, forKey: .piperVoice) ?? d.piperVoice
            return VoiceID(engine: .piper, voice: voice)
        }
    }

    /// English default: the configured Kokoro voice (the historical global
    /// default engine), or the configured Piper voice if it's an English
    /// voice.
    private static func migratedDefaultVoiceEN(from container: KeyedDecodingContainer<CodingKeys>, defaults d: AppSettings) throws -> VoiceID {
        let engine = try container.decodeIfPresent(TTSEngineID.self, forKey: .ttsEngine) ?? d.ttsEngine
        switch engine {
        case .piper:
            let voice = try container.decodeIfPresent(String.self, forKey: .piperVoice) ?? d.piperVoice
            if voice.hasPrefix("en_") { return VoiceID(engine: .piper, voice: voice) }
            let kokoro = try container.decodeIfPresent(String.self, forKey: .kokoroVoice) ?? d.kokoroVoice
            return VoiceID(engine: .kokoro, voice: kokoro)
        case .kokoroGerman, .kokoroThorsten, .supertonic3:
            let kokoro = try container.decodeIfPresent(String.self, forKey: .kokoroVoice) ?? d.kokoroVoice
            return VoiceID(engine: .kokoro, voice: kokoro)
        default:
            let kokoro = try container.decodeIfPresent(String.self, forKey: .kokoroVoice) ?? d.kokoroVoice
            return VoiceID(engine: .kokoro, voice: kokoro)
        }
    }

    func defaultSpeed(for engine: TTSEngineID) -> Double {
        switch engine {
        case .kokoro: return kokoroSpeed
        case .piper: return piperSpeed
        case .kokoroGerman: return kokoroGermanSpeed
        case .kokoroThorsten: return kokoroThorstenSpeed
        case .supertonic3: return supertonicSpeed
        case .omniVoice: return 1.0 // OmniVoice hat keinen Tempo-Parameter
        case .appleSystem: return 1.0
        case .phonon: return phononSpeed
        case .pocketTTS: return 1.0 // Pocket TTS hat keinen Tempo-Parameter
        case .zonos3, .ming3, .voxCPM2, .reverb, .kitten, .kikiri: return 1.0
        }
    }

    /// Character budget per summarization call: the per-type setting (or manual override),
    /// capped so input + output reserve fit into the model's context window
    /// (manual limit, else what the server reports). The output reserve
    /// mirrors `LLMClient.automaticMaxTokens`.
    func effectiveSummarizationBudget(for type: DocumentType, override: Int? = nil, contextWindow: Int? = nil) -> Int {
        let configured = override ?? summarizationChunkCharacterBudget(for: type)
        let window = llmContextLimitTokens > 0 ? llmContextLimitTokens : (contextWindow ?? 0)
        guard window > 0 else { return configured }
        let options = activeGenerationOptions
        let thinkingReserve = options.thinkingReserve(contextWindow: window)
        // input + ratio*input (summary) + thinking + prompt overhead <= window
        let inputTokens = max(500, Int(Double(window - thinkingReserve - 1536) / (1 + LLMClient.outputAllowanceRatio)))
        return min(configured, inputTokens * 3)
    }

    var defaultOutputFormat: OutputFormat = .mp3Chapters
    /// 0 (best VBR) — about the size of 2 at Phonon's 24 kHz.
    var mp3Quality: Int = 0
    /// AAC bitrate of M4B/M4A books, also the chapter files' rate —
    /// packaging only remuxes them, so this is what ends up in the book
    /// (before, a separate 64 kbit/s chapter rate silently won).
    var aacBitrateKbps: Int = 128
    var loudnessNormalizationEnabled: Bool = true
    /// calm (one fixed gain per chapter + peak limiter, keeps the
    /// engine's sample rate) or dynamic (EBU R128 loudnorm, rides the gain).
    var loudnessMode: LoudnessMode = .calm
    /// light clean-up before normalizing — subsonic high-pass and gentle de-esser.
    var audioEnhancementEnabled: Bool = true
    var audioEnhancementStrength: AudioEnhancementStrength = .standard
    /// Marks settings already moved to the current audio defaults.
    var audioDefaultsRevision: Int = 1
    var loudnessTargetLUFS: Double = -18
    var loudnessTruePeakDB: Double = -1.5
    var loudnessRangeLU: Double = 11
    var voicePreviewSentenceCount: Int = 2
    var voicePreviewMaxCharacters: Int = 300
    var outputBaseFolderPath: String = AppSettings.defaultOutputBaseFolderPath
    var outputFolderTemplate: OutputFolderTemplate = .titleOnly
    /// Keep the per-chapter audio files on disk after the book has been
    /// packaged. Default false: the verified packaged
    /// M4B/M4A is the playback source, so the intermediate chapter audio
    /// (≈ 29 MB per audio hour, ≈ 0.9 GB for a big textbook) is deleted to
    /// save disk space. Only affects single-file outputs.
    var keepChapterAudioAfterPackaging: Bool = false
    /// Default for newly packaged M4B/M4A files: bundle chapter marks by Oberkapitel
    /// (`groupTitle`) for external players while AudiobookForge's internal reader keeps
    /// every individual chapter.
    var bundleM4BChaptersByGroup: Bool = false
    /// Textbook box labels ("▶ Merke.", "Definition:", "Klinischer Fall")
    /// in narration text. The stored chapter text is never
    /// modified — only what gets read aloud.
    var boxLabelHandling: BoxLabelHandling = .remove
    /// Read the numbers of numbered headings ("1.2 Therapie") aloud?
    /// Default off — the numbering helps the eye, not the ear.
    var speakHeadingNumbers: Bool = false

    var promptTemplates: PromptTemplates = PromptTemplates()
    var dependencyPathOverrides: DependencyPathOverrides = DependencyPathOverrides()

    var stripRecurringHeadersFooters: Bool = true
    var includeFootnotes: Bool = false

    /// Chapters shorter than this (a stray heading, a leftover fragment of
    /// front matter, an oddly-split sub-section) get folded into a
    /// neighboring chapter instead of standing alone as a few seconds of
    /// narration. Applies to both PDF and EPUB extraction.
    var minimumChapterCharacters: Int = 800
    /// Default target characters per chapter when rebundling for narration (transcription mode).
    var targetChapterCharacters: Int = 12000
    /// Skips sections that are essentially never meant to be read aloud in
    /// an audiobook (References, Bibliography, Acknowledgments,
    /// Supplementary Material) — matched by title. Turn off to keep them as
    /// normal, manually deletable chapters in the review screen instead.
    var excludeBackMatterSections: Bool = true

    /// Target character size for one summarization call. Several chapters
    /// can be bundled into a single call up to roughly this size (see
    /// `SummarizerClient.buildBatches`, ±15% tolerance to avoid a tiny
    /// leftover call); a single chapter bigger than this on its own gets
    /// split at paragraph boundaries into pieces of roughly this size
    /// instead. Default measured against a real 9-page/~59k-character paper
    /// (about 6,600 characters/page once cleaned) — comfortably fits in one
    /// call with margin. Lower it for a smaller/weaker local model or a
    /// tighter context window.
    var summarizationChunkCharacterBudget: Int = 70000

    /// Safety net independent of the model: an AI chapter longer than this
    /// (the model under-structured its answer) is split at paragraph
    /// boundaries into "Titel (Teil k/n)". ~12 000 characters ≈ 13 minutes
    /// of narration. 0 = off.
    var aiChapterMaxCharacters: Int = 12000

    /// Minimum length of an AI chapter: chapters below this are
    /// merged with a neighbor of the same parent chapter after the model
    /// has structured its answer — never across parents, never losing text.
    /// 1 200 characters ≈ 75 seconds of narration; 0 = off.
    var minAIChapterCharacters: Int = 1200

    /// Continuity context between chunked summarization calls:
    /// every call except the first of a batch receives the tail of the
    /// previous chunk's SOURCE so it can continue seamlessly instead of
    /// restarting mid-topic. Costs a few hundred characters per call; off
    /// restores the old behavior exactly.
    var aiChapterContinuityEnabled: Bool = true

    /// How far a summarization batch may exceed the evenly distributed
    /// target size (see `SummarizerClient.buildBatches`), so a small
    /// leftover gets folded into the previous call instead of becoming its
    /// own tiny call. 0.15 = ±15 %.
    var summarizationBatchTolerance: Double = 0.15

    /// Optional pre-pass: detect embedded raster images in a PDF, describe
    /// figures/charts/tables via the same (vision-capable) LLM endpoint, and
    /// splice the description into the extracted text at that position so
    /// the summarizer/narrator can work from it. Off by default — needs a
    /// vision-capable model loaded, costs extra calls, and is unproven on
    /// arbitrary documents.
    var describeImagesWithVisionModel: Bool = true
    /// Below this pixel size (in either dimension) an image is treated as a
    /// decorative element (logo, icon, rule) and skipped rather than sent to
    /// the vision model.
    var minimumImageDimensionForVisionPass: Int = 180
    /// Whether image/diagram descriptions survive into plain transcription,
    /// the AI summary, or both. See `ImageDescriptionScope`.
    var imageDescriptionScope: ImageDescriptionScope = .both
    /// Filters deciding which images are worth describing at all (all
    /// must pass): minimum pixel size (see above), minimum share of the
    /// page area, minimum encoded size and maximum aspect ratio. Logos,
    /// icons, arrows, bullets and decorative rules fall through them.
    var minimumImageAreaPercent: Double = 3
    var minimumImageKilobytes: Int = 8
    var maximumImageAspectRatio: Double = 6
    /// Also treat drawn (vector) diagrams and ruled tables as figures.
    var detectVectorFigures: Bool = true
    /// Drop text that belongs to a figure (labels like "rER", "N*", "a b")
    /// from the narration — it is meaningless read aloud.
    var removeFigureLabelText: Bool = true
    /// Read figure captions ("Abb. 6.8 Apoptose …") aloud.
    var keepFigureCaptions: Bool = true
    /// Drop parentheses that only hold page/figure references ("(S. 403)",
    /// "(▶ Abb. 6.8c)") when narrating — applied at narration time.
    var removeCrossReferences: Bool = true
    /// Concurrent vision requests (oMLX batches them).
    var visionParallelRequests: Int = 2
    /// Word that introduces an inserted description; empty = automatic
    /// by document language ("Abbildung" / "Figure").
    var imageDescriptionLabel: String = ""

    /// Suggested document type for new imports (per-book override lives on
    /// `BookProject.documentType`, changeable in the review screen). See
    /// `DocumentType`.
    var defaultDocumentType: DocumentType = .general

    /// Per-type overrides of `minimumChapterCharacters` /
    /// `summarizationChunkCharacterBudget`, editable in Settings. `.general`
    /// has no entry here — it always uses the two manual settings above
    /// directly. Look these up via `minimumChapterCharacters(for:)` /
    /// `summarizationChunkCharacterBudget(for:)` rather than reading the
    /// fields directly, so `.general` is handled in exactly one place.
    var bookTuning = DocumentTypeTuning(minimumChapterCharacters: 1500, summarizationChunkCharacterBudget: 55000)
    var paperTuning = DocumentTypeTuning(minimumChapterCharacters: 850, summarizationChunkCharacterBudget: 75000)
    var reportTuning = DocumentTypeTuning(minimumChapterCharacters: 900, summarizationChunkCharacterBudget: 70000)

    /// When no table of contents and no heading-heuristic matches produce
    /// chapter boundaries, automatically split the text into roughly equal
    /// segments at paragraph boundaries so the user gets a navigable
    /// structure rather than one monolithic block.
    var autoSplitEnabled: Bool = true
    /// Target character count per auto-split segment (~15 000 characters ≈
    /// 6 printed pages ≈ 10-15 minutes of narration).
    var autoSplitTargetCharacters: Int = 15000
    /// Individual chapters longer than this threshold are also split semantically
    /// along subheadings / plausible paragraph breaks when auto-splitting is on (0 = off).
    var autoSplitMaxChapterCharacters: Int = 35000

    func minimumChapterCharacters(for type: DocumentType) -> Int {
        switch type {
        case .general: return minimumChapterCharacters
        case .book: return bookTuning.minimumChapterCharacters
        case .paper: return paperTuning.minimumChapterCharacters
        case .report: return reportTuning.minimumChapterCharacters
        }
    }

    func summarizationChunkCharacterBudget(for type: DocumentType) -> Int {
        switch type {
        case .general: return summarizationChunkCharacterBudget
        case .book: return bookTuning.summarizationChunkCharacterBudget
        case .paper: return paperTuning.summarizationChunkCharacterBudget
        case .report: return reportTuning.summarizationChunkCharacterBudget
        }
    }

    static var defaultOutputBaseFolderPath: String {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let base = documents?.appendingPathComponent("Audiobooks", isDirectory: true)
        return base?.path ?? NSHomeDirectory() + "/Documents/Audiobooks"
    }

    init() {}

    // MARK: - Resilient decoding
    //
    // `SettingsStore` falls back to `AppSettings()` (wiping every saved
    // setting, not just a new one) if decoding throws at all. The
    // compiler-synthesized decoder throws on any missing key, so every field
    // added to this struct after the user already has a settings.json on
    // disk would otherwise silently reset their whole configuration on next
    // launch. Decoding each field individually with `decodeIfPresent(...) ??
    // <that field's own default>` makes adding a field forward-compatible:
    // an old settings.json just gets the new field's default, nothing else
    // is touched.
    private enum CodingKeys: String, CodingKey {
        case ttsEngine, kokoroVoice, kokoroSpeed, kokoroModelRepo
        case piperVoice, piperSpeed, autoSelectEngineByLanguage
        case defaultVoiceDE, defaultVoiceEN
        case sentencePauseMs, paragraphPauseMs, headingPauseMs, listItemPauseMs, figurePauseMs
        case chapterLeadInMs, chapterTailMs, pauseJitterPercent, naturalPauseRhythm, pauseVariationMs
        case piperNoiseScale, piperNoiseW
        case preferredCloneEngine, omniVoiceSteps, reverbMaxSegmentCharacters, reverbDiffusionSteps
        case appearanceMode, textSizeStep, accent, appIconStyle, glassIntensity, motionMode, flowBackgroundEnabled, appLanguage, powerModeOnAdapter, powerModeOnBattery
        case hardwareMemoryTier, saverPowerBudget, saverOMLXPowerLimitWatts
        case soundEffectsEnabled, owlPostEnabled, loadingQuipsEnabled, lesserDogEnabled, trenchRunEnabled, pixelMode, unlockedAchievements, dogPets
        case sidebarGrouping
        case kokoroGermanVoice, kokoroGermanSpeed, kokoroThorstenSpeed
        case supertonicVoice, supertonicSpeed, supertonicSteps, v5SpeedDefaultsRevision, supertonicChunkCharacters, supertonicPauseSeconds, ttsParallelWorkers
        case ttsWorkersByEngine, phononVoice, phononSpeed, pocketVoice, pocketHighQuality, defaultVoicesByLanguage, mlxAudioVoices
        case phononTemperature, pocketTemperature, phononEnglish31m, phononRefinementSteps
        case ramWatchdogEnabled, ramWatchdogAuto, ramWatchdogManualLimitGB
        case llmBaseURL, llmAPIKey, llmModel, llmProvider
        case omlxBaseURL, omlxAPIKey, omlxModel
        case customLLMBaseURL, customLLMModel, customLLMGeneration, customLLMParallelRequests, llmPerModelGeneration, llmModelProfiles, llmSchemaOptOutModels
        case omlxGeneration, lmStudioGeneration, omlxParallelRequests, lmStudioParallelRequests
        case llmContextLimitTokens, llmRequestTimeoutSeconds, llmConnectionTimeoutSeconds
        case llmVisionTimeoutSeconds, llmVisionThinkingMode
        case omlxVisionModel, lmStudioVisionModel, customLLMVisionModel
        case visionEndpointMode, visionProvider, visionBaseURL, visionAPIKey, visionModel
        case defaultOutputFormat, outputBaseFolderPath, outputFolderTemplate
        case keepChapterAudioAfterPackaging, bundleM4BChaptersByGroup, boxLabelHandling, speakHeadingNumbers
        case mp3Quality, aacBitrateKbps, loudnessNormalizationEnabled, loudnessMode, audioEnhancementEnabled, audioEnhancementStrength, audioDefaultsRevision
        case loudnessTargetLUFS, loudnessTruePeakDB, loudnessRangeLU
        case voicePreviewSentenceCount, voicePreviewMaxCharacters
        case promptTemplates, dependencyPathOverrides
        case stripRecurringHeadersFooters, includeFootnotes
        case minimumChapterCharacters, targetChapterCharacters, excludeBackMatterSections
        case summarizationChunkCharacterBudget, aiChapterMaxCharacters, summarizationBatchTolerance
        case minAIChapterCharacters, aiChapterContinuityEnabled
        case describeImagesWithVisionModel, minimumImageDimensionForVisionPass
        case imageDescriptionScope, defaultDocumentType
        case minimumImageAreaPercent, minimumImageKilobytes, maximumImageAspectRatio, detectVectorFigures
        case removeFigureLabelText, keepFigureCaptions, visionParallelRequests, imageDescriptionLabel, removeCrossReferences
        case bookTuning, paperTuning, reportTuning
        case autoSplitEnabled, autoSplitTargetCharacters, autoSplitMaxChapterCharacters
        case autoStartOMLX, autoUnloadOMLXAfterPass
        case autoStartLMStudio, autoUnloadLMStudioAfterPass
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case llmVisionModelOverride
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()

        ttsEngine = try container.decodeIfPresent(TTSEngineID.self, forKey: .ttsEngine) ?? d.ttsEngine
        kokoroVoice = try container.decodeIfPresent(String.self, forKey: .kokoroVoice) ?? d.kokoroVoice
        kokoroSpeed = try container.decodeIfPresent(Double.self, forKey: .kokoroSpeed) ?? d.kokoroSpeed
        kokoroModelRepo = try container.decodeIfPresent(String.self, forKey: .kokoroModelRepo) ?? d.kokoroModelRepo

        piperVoice = try container.decodeIfPresent(String.self, forKey: .piperVoice) ?? d.piperVoice
        piperSpeed = try container.decodeIfPresent(Double.self, forKey: .piperSpeed) ?? d.piperSpeed
        kokoroGermanVoice = try container.decodeIfPresent(String.self, forKey: .kokoroGermanVoice) ?? d.kokoroGermanVoice
        kokoroGermanSpeed = try container.decodeIfPresent(Double.self, forKey: .kokoroGermanSpeed) ?? d.kokoroGermanSpeed
        kokoroThorstenSpeed = try container.decodeIfPresent(Double.self, forKey: .kokoroThorstenSpeed) ?? d.kokoroThorstenSpeed
        supertonicVoice = try container.decodeIfPresent(String.self, forKey: .supertonicVoice) ?? d.supertonicVoice
        supertonicSpeed = try container.decodeIfPresent(Double.self, forKey: .supertonicSpeed) ?? d.supertonicSpeed
        let storedSpeedRevision = try container.decodeIfPresent(Int.self, forKey: .v5SpeedDefaultsRevision) ?? 0
        let decodedSteps = try container.decodeIfPresent(Int.self, forKey: .supertonicSteps) ?? d.supertonicSteps
        supertonicSteps = (storedSpeedRevision == 1 && decodedSteps == 5) ? d.supertonicSteps : decodedSteps
        v5SpeedDefaultsRevision = max(storedSpeedRevision, d.v5SpeedDefaultsRevision)
        supertonicChunkCharacters = try container.decodeIfPresent(Int.self, forKey: .supertonicChunkCharacters) ?? d.supertonicChunkCharacters
        supertonicPauseSeconds = try container.decodeIfPresent(Double.self, forKey: .supertonicPauseSeconds) ?? d.supertonicPauseSeconds
        let decodedMemoryTier = try container.decodeIfPresent(HardwareMemoryTierSetting.self, forKey: .hardwareMemoryTier) ?? d.hardwareMemoryTier
        hardwareMemoryTier = decodedMemoryTier
        saverPowerBudget = try container.decodeIfPresent(SaverPowerBudget.self, forKey: .saverPowerBudget) ?? d.saverPowerBudget
        saverOMLXPowerLimitWatts = try container.decodeIfPresent(Int.self, forKey: .saverOMLXPowerLimitWatts) ?? d.saverOMLXPowerLimitWatts
        let activeMemClass = HardwareProfile.current.resolvedMemoryClass(for: decodedMemoryTier)

        // An empty map comes from early builds: migrate it too.
        if var stored = try container.decodeIfPresent([String: Int].self, forKey: .ttsWorkersByEngine), !stored.isEmpty {
            if storedSpeedRevision < 1 {
                for engine in [TTSEngineID.supertonic3, .kokoro, .kokoroGerman, .kokoroThorsten, .piper] {
                    if stored[engine.rawValue] == 2 {
                        stored[engine.rawValue] = HardwareProfile.current.recommendedWorkers(for: engine, memoryClass: activeMemClass)
                    }
                }
            }
            // Revision 2: Piper's per-chapter bridge scales higher; lift old default (4).
            if storedSpeedRevision < 2, stored[TTSEngineID.piper.rawValue] == 4 {
                stored[TTSEngineID.piper.rawValue] = HardwareProfile.current.recommendedWorkers(for: .piper, memoryClass: activeMemClass)
            }
            // Revision 3: Reverb scales cleanly to 3 workers in Maximum mode at full quality.
            if storedSpeedRevision < 3, stored[TTSEngineID.reverb.rawValue] == 1 {
                stored[TTSEngineID.reverb.rawValue] = HardwareProfile.current.recommendedWorkers(for: .reverb, memoryClass: activeMemClass)
            }
            // Revision 4: Lift untouched previous defaults to hardware-aware benchmarked optima.
            if storedSpeedRevision < 4 {
                let priorDefaults: [TTSEngineID: Int] = [
                    .phonon: 8, .piper: 8, .kitten: 8,
                    .kokoro: 4, .kokoroGerman: 4, .kokoroThorsten: 4,
                    .zonos3: 4, .kikiri: 6, .ming3: 2, .pocketTTS: 6,
                ]
                for (engine, prior) in priorDefaults where stored[engine.rawValue] == prior {
                    stored[engine.rawValue] = HardwareProfile.current.recommendedWorkers(for: engine, memoryClass: activeMemClass)
                }
            }
            ttsWorkersByEngine = stored
        } else {
            let ttsParallelWorkers = try container.decodeIfPresent(Int.self, forKey: .ttsParallelWorkers) ?? d.ttsParallelWorkers
            // Upgrade from older versions: keep at least the old setting or the hardware-aware optimum.
            var seeded: [String: Int] = [:]
            for engine in TTSEngineID.allCases where engine.isPreV4 {
                let safeMax = HardwareProfile.current.maxSafeWorkers(for: engine, memoryClass: activeMemClass)
                let rec = HardwareProfile.current.recommendedWorkers(for: engine, memoryClass: activeMemClass)
                seeded[engine.rawValue] = min(safeMax, max(ttsParallelWorkers, rec))
            }
            ttsWorkersByEngine = seeded
        }
        phononVoice = try container.decodeIfPresent(String.self, forKey: .phononVoice) ?? d.phononVoice
        phononSpeed = try container.decodeIfPresent(Double.self, forKey: .phononSpeed) ?? d.phononSpeed
        pocketVoice = try container.decodeIfPresent(String.self, forKey: .pocketVoice) ?? d.pocketVoice
        mlxAudioVoices = try container.decodeIfPresent([String: String].self, forKey: .mlxAudioVoices) ?? d.mlxAudioVoices
        pocketHighQuality = try container.decodeIfPresent(Bool.self, forKey: .pocketHighQuality) ?? d.pocketHighQuality
        phononTemperature = try container.decodeIfPresent(Double.self, forKey: .phononTemperature) ?? d.phononTemperature
        pocketTemperature = try container.decodeIfPresent(Double.self, forKey: .pocketTemperature) ?? d.pocketTemperature
        phononEnglish31m = try container.decodeIfPresent(Bool.self, forKey: .phononEnglish31m) ?? d.phononEnglish31m
        phononRefinementSteps = try container.decodeIfPresent(Int.self, forKey: .phononRefinementSteps) ?? d.phononRefinementSteps
        defaultVoicesByLanguage = try container.decodeIfPresent([String: VoiceID].self, forKey: .defaultVoicesByLanguage) ?? d.defaultVoicesByLanguage
        ttsParallelWorkers = try container.decodeIfPresent(Int.self, forKey: .ttsParallelWorkers) ?? d.ttsParallelWorkers
        ramWatchdogEnabled = try container.decodeIfPresent(Bool.self, forKey: .ramWatchdogEnabled) ?? d.ramWatchdogEnabled
        ramWatchdogAuto = try container.decodeIfPresent(Bool.self, forKey: .ramWatchdogAuto) ?? d.ramWatchdogAuto
        ramWatchdogManualLimitGB = try container.decodeIfPresent(Double.self, forKey: .ramWatchdogManualLimitGB) ?? d.ramWatchdogManualLimitGB

        autoSelectEngineByLanguage = try container.decodeIfPresent(Bool.self, forKey: .autoSelectEngineByLanguage) ?? d.autoSelectEngineByLanguage

        // Voice migration: old settings have per-engine voice
        // keys; the new defaults mirror what auto-selection used to pick,
        // so behavior doesn't change for existing users.
        defaultVoiceDE = try container.decodeIfPresent(VoiceID.self, forKey: .defaultVoiceDE)
            ?? Self.migratedDefaultVoiceDE(from: container, defaults: d)
        defaultVoiceEN = try container.decodeIfPresent(VoiceID.self, forKey: .defaultVoiceEN)
            ?? Self.migratedDefaultVoiceEN(from: container, defaults: d)

        sentencePauseMs = try container.decodeIfPresent(Int.self, forKey: .sentencePauseMs) ?? d.sentencePauseMs
        paragraphPauseMs = try container.decodeIfPresent(Int.self, forKey: .paragraphPauseMs) ?? d.paragraphPauseMs
        headingPauseMs = try container.decodeIfPresent(Int.self, forKey: .headingPauseMs) ?? d.headingPauseMs
        listItemPauseMs = try container.decodeIfPresent(Int.self, forKey: .listItemPauseMs) ?? d.listItemPauseMs
        figurePauseMs = try container.decodeIfPresent(Int.self, forKey: .figurePauseMs) ?? d.figurePauseMs
        chapterLeadInMs = try container.decodeIfPresent(Int.self, forKey: .chapterLeadInMs) ?? d.chapterLeadInMs
        chapterTailMs = try container.decodeIfPresent(Int.self, forKey: .chapterTailMs) ?? d.chapterTailMs
        pauseJitterPercent = try container.decodeIfPresent(Int.self, forKey: .pauseJitterPercent) ?? d.pauseJitterPercent
        naturalPauseRhythm = try container.decodeIfPresent(Bool.self, forKey: .naturalPauseRhythm) ?? d.naturalPauseRhythm
        pauseVariationMs = try container.decodeIfPresent(Int.self, forKey: .pauseVariationMs) ?? d.pauseVariationMs
        piperNoiseScale = try container.decodeIfPresent(Double.self, forKey: .piperNoiseScale) ?? d.piperNoiseScale
        piperNoiseW = try container.decodeIfPresent(Double.self, forKey: .piperNoiseW) ?? d.piperNoiseW
        // Removed engine settings (old keys in settings.json are ignored by
        // the decodeIfPresent pattern).
        preferredCloneEngine = try container.decodeIfPresent(TTSEngineID.self, forKey: .preferredCloneEngine) ?? d.preferredCloneEngine
        omniVoiceSteps = try container.decodeIfPresent(Int.self, forKey: .omniVoiceSteps) ?? d.omniVoiceSteps
        reverbMaxSegmentCharacters = try container.decodeIfPresent(Int.self, forKey: .reverbMaxSegmentCharacters) ?? d.reverbMaxSegmentCharacters
        reverbDiffusionSteps = try container.decodeIfPresent(Int.self, forKey: .reverbDiffusionSteps) ?? d.reverbDiffusionSteps
        appearanceMode = try container.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? d.appearanceMode
        textSizeStep = try container.decodeIfPresent(TextSizeStep.self, forKey: .textSizeStep) ?? d.textSizeStep
        accent = try container.decodeIfPresent(AppAccent.self, forKey: .accent) ?? d.accent
        appIconStyle = try container.decodeIfPresent(AppIconStyle.self, forKey: .appIconStyle) ?? d.appIconStyle
        glassIntensity = try container.decodeIfPresent(Double.self, forKey: .glassIntensity) ?? d.glassIntensity
        motionMode = try container.decodeIfPresent(MotionMode.self, forKey: .motionMode) ?? d.motionMode
        flowBackgroundEnabled = try container.decodeIfPresent(Bool.self, forKey: .flowBackgroundEnabled) ?? d.flowBackgroundEnabled
        soundEffectsEnabled = try container.decodeIfPresent(Bool.self, forKey: .soundEffectsEnabled) ?? d.soundEffectsEnabled
        owlPostEnabled = try container.decodeIfPresent(Bool.self, forKey: .owlPostEnabled) ?? d.owlPostEnabled
        loadingQuipsEnabled = try container.decodeIfPresent(Bool.self, forKey: .loadingQuipsEnabled) ?? d.loadingQuipsEnabled
        lesserDogEnabled = try container.decodeIfPresent(Bool.self, forKey: .lesserDogEnabled) ?? d.lesserDogEnabled
        trenchRunEnabled = try container.decodeIfPresent(Bool.self, forKey: .trenchRunEnabled) ?? d.trenchRunEnabled
        pixelMode = try container.decodeIfPresent(Bool.self, forKey: .pixelMode) ?? d.pixelMode
        unlockedAchievements = try container.decodeIfPresent([String: Date].self, forKey: .unlockedAchievements) ?? d.unlockedAchievements
        dogPets = try container.decodeIfPresent(Int.self, forKey: .dogPets) ?? d.dogPets
        appLanguage = try container.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? d.appLanguage
        powerModeOnAdapter = try container.decodeIfPresent(PowerMode.self, forKey: .powerModeOnAdapter) ?? d.powerModeOnAdapter
        powerModeOnBattery = try container.decodeIfPresent(PowerMode.self, forKey: .powerModeOnBattery) ?? d.powerModeOnBattery
        sidebarGrouping = try container.decodeIfPresent(SidebarGrouping.self, forKey: .sidebarGrouping) ?? d.sidebarGrouping

        llmBaseURL = try container.decodeIfPresent(String.self, forKey: .llmBaseURL) ?? d.llmBaseURL
        llmAPIKey = try container.decodeIfPresent(String.self, forKey: .llmAPIKey) ?? d.llmAPIKey
        llmModel = try container.decodeIfPresent(String.self, forKey: .llmModel) ?? d.llmModel
        llmProvider = try container.decodeIfPresent(LLMProviderID.self, forKey: .llmProvider) ?? d.llmProvider
        omlxBaseURL = try container.decodeIfPresent(String.self, forKey: .omlxBaseURL) ?? d.omlxBaseURL
        omlxAPIKey = try container.decodeIfPresent(String.self, forKey: .omlxAPIKey) ?? d.omlxAPIKey
        omlxModel = try container.decodeIfPresent(String.self, forKey: .omlxModel) ?? d.omlxModel
        customLLMBaseURL = try container.decodeIfPresent(String.self, forKey: .customLLMBaseURL) ?? d.customLLMBaseURL
        customLLMModel = try container.decodeIfPresent(String.self, forKey: .customLLMModel) ?? d.customLLMModel
        customLLMGeneration = try container.decodeIfPresent(LLMGenerationOptions.self, forKey: .customLLMGeneration) ?? d.customLLMGeneration
        customLLMParallelRequests = try container.decodeIfPresent(Int.self, forKey: .customLLMParallelRequests) ?? d.customLLMParallelRequests
        llmPerModelGeneration = try container.decodeIfPresent([String: LLMGenerationOptions].self, forKey: .llmPerModelGeneration) ?? d.llmPerModelGeneration
        llmModelProfiles = try container.decodeIfPresent([LLMModelProfile].self, forKey: .llmModelProfiles) ?? d.llmModelProfiles
        llmSchemaOptOutModels = try container.decodeIfPresent([String].self, forKey: .llmSchemaOptOutModels) ?? d.llmSchemaOptOutModels
        omlxGeneration = try container.decodeIfPresent(LLMGenerationOptions.self, forKey: .omlxGeneration) ?? d.omlxGeneration
        lmStudioGeneration = try container.decodeIfPresent(LLMGenerationOptions.self, forKey: .lmStudioGeneration) ?? d.lmStudioGeneration
        omlxParallelRequests = try container.decodeIfPresent(Int.self, forKey: .omlxParallelRequests) ?? d.omlxParallelRequests
        lmStudioParallelRequests = try container.decodeIfPresent(Int.self, forKey: .lmStudioParallelRequests) ?? d.lmStudioParallelRequests
        llmContextLimitTokens = try container.decodeIfPresent(Int.self, forKey: .llmContextLimitTokens) ?? d.llmContextLimitTokens
        llmRequestTimeoutSeconds = try container.decodeIfPresent(Double.self, forKey: .llmRequestTimeoutSeconds) ?? d.llmRequestTimeoutSeconds
        llmConnectionTimeoutSeconds = try container.decodeIfPresent(Double.self, forKey: .llmConnectionTimeoutSeconds) ?? d.llmConnectionTimeoutSeconds
        llmVisionTimeoutSeconds = try container.decodeIfPresent(Double.self, forKey: .llmVisionTimeoutSeconds) ?? d.llmVisionTimeoutSeconds
        llmVisionThinkingMode = try container.decodeIfPresent(LLMThinkingMode.self, forKey: .llmVisionThinkingMode) ?? d.llmVisionThinkingMode
        omlxVisionModel = try container.decodeIfPresent(String.self, forKey: .omlxVisionModel) ?? d.omlxVisionModel
        lmStudioVisionModel = try container.decodeIfPresent(String.self, forKey: .lmStudioVisionModel) ?? d.lmStudioVisionModel
        customLLMVisionModel = try container.decodeIfPresent(String.self, forKey: .customLLMVisionModel) ?? d.customLLMVisionModel
        // Migrate legacy single `llmVisionModelOverride` into the active provider's vision slot so existing setups keep their chosen vision model.
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        if let oldVision = try legacy.decodeIfPresent(String.self, forKey: .llmVisionModelOverride),
           !oldVision.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           omlxVisionModel.isEmpty, lmStudioVisionModel.isEmpty, customLLMVisionModel.isEmpty {
            switch llmProvider {
            case .omlx: omlxVisionModel = oldVision
            case .lmStudio: lmStudioVisionModel = oldVision
            case .custom: customLLMVisionModel = oldVision
            }
        }
        visionEndpointMode = try container.decodeIfPresent(VisionEndpointMode.self, forKey: .visionEndpointMode) ?? d.visionEndpointMode
        visionProvider = try container.decodeIfPresent(LLMProviderID.self, forKey: .visionProvider) ?? d.visionProvider
        visionBaseURL = try container.decodeIfPresent(String.self, forKey: .visionBaseURL) ?? d.visionBaseURL
        visionAPIKey = try container.decodeIfPresent(String.self, forKey: .visionAPIKey) ?? d.visionAPIKey
        visionModel = try container.decodeIfPresent(String.self, forKey: .visionModel) ?? d.visionModel
        autoStartOMLX = try container.decodeIfPresent(Bool.self, forKey: .autoStartOMLX) ?? d.autoStartOMLX
        autoUnloadOMLXAfterPass = try container.decodeIfPresent(Bool.self, forKey: .autoUnloadOMLXAfterPass) ?? d.autoUnloadOMLXAfterPass
        autoStartLMStudio = try container.decodeIfPresent(Bool.self, forKey: .autoStartLMStudio) ?? d.autoStartLMStudio
        autoUnloadLMStudioAfterPass = try container.decodeIfPresent(Bool.self, forKey: .autoUnloadLMStudioAfterPass) ?? d.autoUnloadLMStudioAfterPass

        defaultOutputFormat = try container.decodeIfPresent(OutputFormat.self, forKey: .defaultOutputFormat) ?? d.defaultOutputFormat
        mp3Quality = try container.decodeIfPresent(Int.self, forKey: .mp3Quality) ?? d.mp3Quality
        // settings from before carry the old default 2 — move them
        // to the new default once; a deliberate other value stays.
        if try container.decodeIfPresent(Int.self, forKey: .audioDefaultsRevision) == nil, mp3Quality == 2 {
            mp3Quality = d.mp3Quality
        }
        aacBitrateKbps = try container.decodeIfPresent(Int.self, forKey: .aacBitrateKbps) ?? d.aacBitrateKbps
        loudnessNormalizationEnabled = try container.decodeIfPresent(Bool.self, forKey: .loudnessNormalizationEnabled) ?? d.loudnessNormalizationEnabled
        loudnessMode = try container.decodeIfPresent(LoudnessMode.self, forKey: .loudnessMode) ?? d.loudnessMode
        audioEnhancementEnabled = try container.decodeIfPresent(Bool.self, forKey: .audioEnhancementEnabled) ?? d.audioEnhancementEnabled
        audioEnhancementStrength = try container.decodeIfPresent(AudioEnhancementStrength.self, forKey: .audioEnhancementStrength) ?? d.audioEnhancementStrength
        loudnessTargetLUFS = try container.decodeIfPresent(Double.self, forKey: .loudnessTargetLUFS) ?? d.loudnessTargetLUFS
        loudnessTruePeakDB = try container.decodeIfPresent(Double.self, forKey: .loudnessTruePeakDB) ?? d.loudnessTruePeakDB
        loudnessRangeLU = try container.decodeIfPresent(Double.self, forKey: .loudnessRangeLU) ?? d.loudnessRangeLU
        voicePreviewSentenceCount = try container.decodeIfPresent(Int.self, forKey: .voicePreviewSentenceCount) ?? d.voicePreviewSentenceCount
        voicePreviewMaxCharacters = try container.decodeIfPresent(Int.self, forKey: .voicePreviewMaxCharacters) ?? d.voicePreviewMaxCharacters
        outputBaseFolderPath = try container.decodeIfPresent(String.self, forKey: .outputBaseFolderPath) ?? d.outputBaseFolderPath
        outputFolderTemplate = try container.decodeIfPresent(OutputFolderTemplate.self, forKey: .outputFolderTemplate) ?? d.outputFolderTemplate
        keepChapterAudioAfterPackaging = try container.decodeIfPresent(Bool.self, forKey: .keepChapterAudioAfterPackaging) ?? d.keepChapterAudioAfterPackaging
        bundleM4BChaptersByGroup = try container.decodeIfPresent(Bool.self, forKey: .bundleM4BChaptersByGroup) ?? d.bundleM4BChaptersByGroup
        boxLabelHandling = try container.decodeIfPresent(BoxLabelHandling.self, forKey: .boxLabelHandling) ?? d.boxLabelHandling
        speakHeadingNumbers = try container.decodeIfPresent(Bool.self, forKey: .speakHeadingNumbers) ?? d.speakHeadingNumbers

        promptTemplates = try container.decodeIfPresent(PromptTemplates.self, forKey: .promptTemplates) ?? d.promptTemplates
        dependencyPathOverrides = try container.decodeIfPresent(DependencyPathOverrides.self, forKey: .dependencyPathOverrides) ?? d.dependencyPathOverrides

        stripRecurringHeadersFooters = try container.decodeIfPresent(Bool.self, forKey: .stripRecurringHeadersFooters) ?? d.stripRecurringHeadersFooters
        includeFootnotes = try container.decodeIfPresent(Bool.self, forKey: .includeFootnotes) ?? d.includeFootnotes

        minimumChapterCharacters = try container.decodeIfPresent(Int.self, forKey: .minimumChapterCharacters) ?? d.minimumChapterCharacters
        targetChapterCharacters = try container.decodeIfPresent(Int.self, forKey: .targetChapterCharacters) ?? d.targetChapterCharacters
        excludeBackMatterSections = try container.decodeIfPresent(Bool.self, forKey: .excludeBackMatterSections) ?? d.excludeBackMatterSections

        summarizationChunkCharacterBudget = try container.decodeIfPresent(Int.self, forKey: .summarizationChunkCharacterBudget) ?? d.summarizationChunkCharacterBudget
        aiChapterMaxCharacters = try container.decodeIfPresent(Int.self, forKey: .aiChapterMaxCharacters) ?? d.aiChapterMaxCharacters
        minAIChapterCharacters = try container.decodeIfPresent(Int.self, forKey: .minAIChapterCharacters) ?? d.minAIChapterCharacters
        aiChapterContinuityEnabled = try container.decodeIfPresent(Bool.self, forKey: .aiChapterContinuityEnabled) ?? d.aiChapterContinuityEnabled
        summarizationBatchTolerance = try container.decodeIfPresent(Double.self, forKey: .summarizationBatchTolerance) ?? d.summarizationBatchTolerance

        describeImagesWithVisionModel = try container.decodeIfPresent(Bool.self, forKey: .describeImagesWithVisionModel) ?? d.describeImagesWithVisionModel
        minimumImageDimensionForVisionPass = try container.decodeIfPresent(Int.self, forKey: .minimumImageDimensionForVisionPass) ?? d.minimumImageDimensionForVisionPass
        imageDescriptionScope = try container.decodeIfPresent(ImageDescriptionScope.self, forKey: .imageDescriptionScope) ?? d.imageDescriptionScope
        minimumImageAreaPercent = try container.decodeIfPresent(Double.self, forKey: .minimumImageAreaPercent) ?? d.minimumImageAreaPercent
        minimumImageKilobytes = try container.decodeIfPresent(Int.self, forKey: .minimumImageKilobytes) ?? d.minimumImageKilobytes
        maximumImageAspectRatio = try container.decodeIfPresent(Double.self, forKey: .maximumImageAspectRatio) ?? d.maximumImageAspectRatio
        detectVectorFigures = try container.decodeIfPresent(Bool.self, forKey: .detectVectorFigures) ?? d.detectVectorFigures
        removeFigureLabelText = try container.decodeIfPresent(Bool.self, forKey: .removeFigureLabelText) ?? d.removeFigureLabelText
        keepFigureCaptions = try container.decodeIfPresent(Bool.self, forKey: .keepFigureCaptions) ?? d.keepFigureCaptions
        removeCrossReferences = try container.decodeIfPresent(Bool.self, forKey: .removeCrossReferences) ?? d.removeCrossReferences
        visionParallelRequests = try container.decodeIfPresent(Int.self, forKey: .visionParallelRequests) ?? d.visionParallelRequests
        imageDescriptionLabel = try container.decodeIfPresent(String.self, forKey: .imageDescriptionLabel) ?? d.imageDescriptionLabel

        defaultDocumentType = try container.decodeIfPresent(DocumentType.self, forKey: .defaultDocumentType) ?? d.defaultDocumentType
        bookTuning = try container.decodeIfPresent(DocumentTypeTuning.self, forKey: .bookTuning) ?? d.bookTuning
        paperTuning = try container.decodeIfPresent(DocumentTypeTuning.self, forKey: .paperTuning) ?? d.paperTuning
        reportTuning = try container.decodeIfPresent(DocumentTypeTuning.self, forKey: .reportTuning) ?? d.reportTuning
        autoSplitEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoSplitEnabled) ?? d.autoSplitEnabled
        autoSplitTargetCharacters = try container.decodeIfPresent(Int.self, forKey: .autoSplitTargetCharacters) ?? d.autoSplitTargetCharacters
        autoSplitMaxChapterCharacters = try container.decodeIfPresent(Int.self, forKey: .autoSplitMaxChapterCharacters) ?? d.autoSplitMaxChapterCharacters
    }
}
