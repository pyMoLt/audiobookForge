import Foundation

enum SourceDocumentType: String, Codable, Sendable {
    case pdf
    case epub
}

enum ProcessingMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case transcription
    case summary

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .transcription: return L("Transkription")
        case .summary: return L("Zusammenfassung")
        }
    }
}

/// How chapter loudness is evened out.
enum LoudnessMode: String, Codable, CaseIterable, Sendable, Identifiable {
    /// One fixed gain per chapter plus a peak limiter: the voice stays as
    /// the engine made it.
    case calm
    /// EBU R128 loudnorm: rides the gain continuously (the pre-4.4 way).
    case dynamic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .calm: return L("Ruhig")
        case .dynamic: return L("Dynamisch")
        }
    }
}

enum OutputFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case m4b
    case m4a
    case mp3Chapters

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .m4b: return L("M4B (Hörbuch, ein File)")
        case .m4a: return L("M4A (ein File, ohne Audiobook-Flag)")
        case .mp3Chapters: return L("MP3-Kapitel-Ordner")
        }
    }

    var fileExtension: String {
        switch self {
        case .m4b: return "m4b"
        case .m4a: return "m4a"
        case .mp3Chapters: return "mp3"
        }
    }
}

enum TTSEngineID: String, Codable, CaseIterable, Sendable, Identifiable {
    case kokoro
    case piper
    case kokoroGerman
    case kokoroThorsten
    case supertonic3
    case omniVoice
    /// macOS system voices (AVSpeechSynthesizer), incl. Premium voices.
    case appleSystem
    /// Phonon 40m (Gradium) via the ptts runtime.
    case phonon
    /// Pocket TTS (Kyutai) via its official runtime, with local cloning.
    case pocketTTS
    /// mlx-audio engines (shared bridge `mlxaudio_bridge.py`).
    /// ZONOS3-Mini (Zyphra, Apache 2.0): voices + cloning.
    case zonos3
    /// Ming-3.0-tts 0.5B (inclusionAI, MIT): voices, cloning, voice design.
    case ming3
    /// VoxCPM2 (OpenBMB, Apache 2.0): cloning + voices described in words.
    case voxCPM2
    /// Reverb-TTS (Software Mansion, CC BY-NC 4.0): voices + fast cloning.
    case reverb
    /// Kitten TTS 2 nano (KittenML, Apache 2.0): tiny ONNX model, own venv.
    case kitten
    /// kikiri-de (Apache 2.0, AudioSeal watermark): German-only, PyTorch/MPS, own venv.
    case kikiri

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .kokoro: return L("Kokoro (lokal, via mlx-audio)")
        case .piper: return L("Piper (lokal, deutsche & weitere Stimmen)")
        case .kokoroGerman: return L("Kokoro Deutsch (MLX: Martin/Victoria/Kerstin/Anna)")
        case .kokoroThorsten: return L("Kokoro Thorsten (MLX)")
        case .supertonic3: return L("Supertonic 3 (Neural Engine / MLX)")
        case .omniVoice: return L("OmniVoice (MLX, 600+ Sprachen)")
        case .appleSystem: return L("macOS-Systemstimmen (schnell, mittlere Qualität)")
        case .phonon: return L("Phonon (Gradium, sehr schnell, DE/EN/FR/ES)")
        case .pocketTTS: return L("Pocket TTS (Kyutai, schnell, DE/EN/FR/ES/IT, Klonen)")
        case .zonos3: return L("ZONOS3-Mini (Zyphra, MLX, Klonen)")
        case .ming3: return L("Ming-3.0-tts (MLX, sehr sauber, Klonen & Beschreiben)")
        case .voxCPM2: return L("VoxCPM2 (MLX, Klonen & Stimme beschreiben)")
        case .reverb: return L("Reverb-TTS (MLX, schnelles Klonen, nicht kommerziell)")
        case .kitten: return L("Kitten TTS 2 (winzig, CPU, DE/EN/FR/ES/IT)")
        case .kikiri: return L("kikiri-de (rein deutsch, Metal)")
        }
    }

    /// Books (and settings) written by a newer app version can contain an
    /// engine this build doesn't know — decode those as the default engine
    /// instead of throwing away the whole book record.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        // "qwen3" was removed: its books and clone choices continue
        // on OmniVoice, the remaining cloning engine.
        if raw == "qwen3" { self = .omniVoice; return }
        self = TTSEngineID(rawValue: raw) ?? .kokoro
    }
}


/// Commercial use of an engine's output.
enum EngineLicenseUse: String, Sendable {
    case commercial
    case commercialWithAttribution
    case commercialWithConditions
    case nonCommercial
    /// macOS system voices: Apple's platform terms.
    case platformTerms

    var allowsCommercialUse: Bool { self != .nonCommercial && self != .platformTerms }

    var label: String {
        switch self {
        case .commercial: return L("Kommerziell nutzbar")
        case .commercialWithAttribution: return L("Kommerziell nutzbar (Namensnennung)")
        case .commercialWithConditions: return L("Kommerziell nutzbar (mit Auflagen)")
        case .nonCommercial: return L("Nicht kommerziell")
        case .platformTerms: return L("Apple-Nutzungsbedingungen")
        }
    }
}

enum BookProjectStatus: String, Codable, Sendable {
    case needsReview
    case queued
    case processing
    case paused
    case completed
    case failed
}

enum PipelineStage: String, Codable, Sendable {
    case extracting
    case describingImages
    case summarizing
    case synthesizing
    case packaging
    case done
    case failed

    var displayName: String {
        switch self {
        case .extracting: return L("Einlesen")
        case .describingImages: return L("Bilder beschreiben")
        case .summarizing: return L("Zusammenfassen")
        case .synthesizing: return L("Vorlesen")
        case .packaging: return L("Verpacken")
        case .done: return L("Fertig")
        case .failed: return L("Fehlgeschlagen")
        }
    }
}

enum ChapterAudioStatus: String, Codable, Sendable {
    case pending
    case summarizing
    case synthesizing
    case ready
    case failed
}

extension TTSEngineID {
    /// Parallel chapter workers measured fastest on Apple Silicon (M5 Pro, 48 GB);
    /// `HardwareProfile.recommendedWorkers(for:memoryClass:)` caps these safely on
    /// smaller 16 GB / 24 GB Macs and lower core counts.
    var recommendedWorkers: Int {
        switch self {
        // Phonon (1t/proc): 4w 137x -> 8w 143x -> 12w 155x RT.
        case .phonon: return 12
        // Pocket TTS (PyTorch CPU, 1t/proc, torch.no_grad): 6w 27.7x -> 10w 31.2x RT.
        case .pocketTTS: return 10
        case .omniVoice, .appleSystem: return 1
        // Kokoro MLX (batched cache cleanup): 4w 44.4x -> 6w 50.2x RT.
        case .kokoro, .kokoroGerman, .kokoroThorsten: return 6
        // Supertonic 3 CoreML Neural Engine peaks around 4 workers (~181x RT).
        case .supertonic3: return 4
        // Piper (ONNX, floor thread share): 6w 133.5x -> 12w×1t 148.2x RT.
        case .piper: return 12
        // ZONOS3-Mini MLX: 4w 17.2x -> 6w 17.7x RT.
        case .zonos3: return 6
        // Ming-3.0 MLX: 1w 4.8x -> 2w 6.2x -> 3w 7.6x RT (+23%).
        case .ming3: return 3
        // VoxCPM2 MLX: 1w 2.3x -> 2w 3.3x RT (~3.8 GB/proc).
        case .voxCPM2: return 2
        // Reverb MLX (full 16 steps): 1w 30.7x -> 2w 36.6x -> 3w 39.5x RT.
        case .reverb: return 3
        // Kitten nano (ONNX, floor thread share): 6w 88.9x -> 12w×1t 109.1x RT.
        case .kitten: return 12
        // kikiri-de (MPS, atomic espeak setup + batched empty_cache): 4w 26.8x -> 8w 28.5x RT.
        case .kikiri: return 8
        }
    }

    /// Engines that shipped earlier (their worker count migrates from
    /// the former global `ttsParallelWorkers`).
    var isPreV4: Bool { [.kokoro, .piper, .kokoroGerman, .kokoroThorsten, .supertonic3, .omniVoice, .appleSystem].contains(self) }

    /// Absolute upper bound offered on 64 GB+ Macs (clamped by `HardwareProfile.maxSafeWorkers`).
    var maxWorkers: Int {
        switch self {
        case .phonon: return 12
        case .pocketTTS: return 10
        case .omniVoice: return 2
        case .appleSystem: return 1
        case .supertonic3, .kokoro, .kokoroGerman, .kokoroThorsten: return 6
        case .piper: return 12
        case .zonos3: return 8
        case .ming3: return 4
        case .voxCPM2: return 2
        case .reverb: return 4
        case .kitten: return 12
        case .kikiri: return 12
        }
    }
}

extension TTSEngineID {
    /// Throughput order (0 = fastest), from measurements.
    var speedRank: Int {
        switch self {
        case .phonon: return 0
        case .supertonic3: return 1
        case .appleSystem, .pocketTTS: return 2
        case .kokoro, .kokoroGerman, .kokoroThorsten: return 3
        case .piper: return 4
        case .omniVoice: return 5
        case .reverb: return 3
        case .zonos3: return 4
        case .ming3, .voxCPM2: return 5
        case .kitten: return 2
        case .kikiri: return 3
        }
    }

    var supportsCloning: Bool {
        if let spec = MLXAudioModels.spec(for: self) { return spec.supportsCloning }
        return self == .pocketTTS || self == .omniVoice
    }

    /// engines that can speak a cloned voice, in the order the pickers show them
    /// (default clone engine first, then commercial ones by speed).
    static var cloneEngines: [TTSEngineID] {
        [.reverb, .zonos3, .pocketTTS, .voxCPM2, .ming3, .omniVoice].filter(\.supportsCloning)
    }

    /// short picker label with exact license ("Reverb · CC BY-NC 4.0").
    var cloneLabel: String {
        "\(shortName) (\(shortLicense))"
    }

    /// Chip-agnostic synthesis speed tier label for cloning engines.
    var cloneSpeedHint: String {
        guard supportsCloning else { return "" }
        return VoiceSpeed.forEngine(self).label
    }

    /// Detailed clone menu label with exact license and chip-agnostic speed tier.
    var cloneMenuLabel: String {
        let speedHint = cloneSpeedHint
        return speedHint.isEmpty ? "\(shortName) · \(shortLicense)" : "\(shortName) · \(shortLicense) · \(speedHint)"
    }

    /// short exact license name for the discreet card footer ("Apache 2.0", "MIT", "CC BY-NC 4.0" …).
    var shortLicense: String {
        switch self {
        case .phonon: return "CC BY-NC 4.0"
        case .pocketTTS: return "CC BY 4.0"
        case .kokoro, .kokoroGerman, .zonos3, .voxCPM2, .kitten, .kikiri: return "Apache 2.0"
        case .kokoroThorsten: return "CC0"
        case .piper: return "MIT / CC"
        case .supertonic3: return "OpenRAIL-M"
        case .omniVoice: return "CC BY-NC"
        case .appleSystem: return "macOS"
        case .ming3: return "MIT"
        case .reverb: return "CC BY-NC 4.0"
        }
    }

    /// gallery filter category for the grouped engine picker.
    enum GalleryCategory: String, CaseIterable, Identifiable {
        case fast = "Schnell"
        case natural = "Natürlich"
        case cloning = "Klonen & Beschreiben"
        var id: String { rawValue }
        var displayName: String { L(rawValue) }
    }

    var galleryCategory: GalleryCategory {
        switch self {
        case .supertonic3, .phonon, .kokoro, .kokoroGerman, .kokoroThorsten, .kitten, .kikiri, .piper, .appleSystem:
            return .fast
        case .pocketTTS, .zonos3, .ming3:
            return .natural
        case .reverb, .voxCPM2, .omniVoice:
            return .cloning
        }
    }

    /// voices described in words (designed once, then cloned).
    var supportsVoiceDesign: Bool { MLXAudioModels.spec(for: self)?.supportsVoiceDesign ?? false }

    /// the engine ships its own voices (clone-only engines don't).
    var hasBuiltInVoices: Bool { MLXAudioModels.spec(for: self).map { !$0.voices.isEmpty } ?? true }

    /// Languages the engine speaks in this app (two-letter codes).
    var languageCodes: [String] {
        switch self {
        case .phonon: return ["de", "en", "fr", "es"]
        case .pocketTTS: return ["de", "en", "fr", "es", "it"]
        case .kokoro: return ["en", "fr", "es", "it"]
        case .kokoroGerman, .kokoroThorsten: return ["de"]
        case .piper: return ["de", "en"]
        case .supertonic3: return ["de", "en"]
        case .omniVoice: return ["de", "en", "fr", "es", "it"]
        case .appleSystem: return ["de", "en"]
        case .zonos3, .ming3, .voxCPM2, .reverb: return MLXAudioModels.spec(for: self)?.languages ?? []
        case .kitten: return ["de", "en", "fr", "es", "it"]
        case .kikiri: return ["de"]
        }
    }

    /// One-paragraph portrait for the gallery's engine view.
    var portrait: String {
        switch self {
        case .phonon: return L("Gradiums Phonon 40m: die schnellste Engine (viele Kapitel gleichzeitig auf der CPU), natürliche, gut verständliche Stimmen. Je Sprache ein kleines Modell (~78 MB). Nur nicht-kommerzielle Nutzung.")
        case .pocketTTS: return L("Kyutais Pocket TTS: schnell auf der CPU, fünf Sprachen, jede Stimme spricht jede Sprache. Klont eigene Stimmen lokal aus 10–20 Sekunden Aufnahme. Optional 24-Schichten-Modelle für mehr Natürlichkeit.")
        case .kokoro: return L("Kokoro (MLX): sehr schnell auf Apple Silicon, ausdrucksstarke englische Stimmen, dazu Französisch, Spanisch und Italienisch.")
        case .kokoroGerman, .kokoroThorsten: return L("Deutsche Kokoro-Feinabstimmungen (MLX): warme Erzählerstimmen, sehr schnell.")
        case .piper: return L("Piper: klein und robust, viele Community-Stimmen, Echtzeit-Tempo.")
        case .supertonic3: return L("Supertonic 3: extrem schnell, gut für lange Sachtexte. Läuft auf der Neural Engine (CoreML, über 100× Echtzeit, sparsam im Akkubetrieb); ohne CoreML-Modell über MLX.")
        case .omniVoice: return L("OmniVoice: Diffusionsmodell mit 600+ Sprachen und Stimmklonen, langsamer, ~2 GB.")
        case .appleSystem: return L("macOS-Systemstimmen: ohne Download, mittlere Qualität; Premium-Stimmen in den Systemeinstellungen.")
        case .zonos3: return L("Zyphras ZONOS3-Mini: natürliche Stimmen in fünf Sprachen und kommerziell nutzbares Stimmklonen aus wenigen Sekunden Aufnahme. Rund 10× Echtzeit, mit mehreren Prozessen bis 18×. ~1,4 GB.")
        case .ming3: return L("Ming-3.0-tts (inclusionAI): die sauberste Aussprache im Test, auch bei Zahlen und Uhrzeiten. Klont Stimmen und entwirft neue aus einer Beschreibung. Langsamer (~4–6× Echtzeit), ~3 GB.")
        case .voxCPM2: return L("VoxCPM2 (OpenBMB): Stimmen nach Beschreibung entwerfen („ruhiger Erzähler, Mitte 40“) und eigene Aufnahmen klonen, 48-kHz-Klang. Ohne eingebaute Stimmen. ~4× Echtzeit, ~3,2 GB.")
        case .reverb: return L("Reverb-TTS (Software Mansion): sehr schnelles und konstantes Stimmklonen (~20–30× Echtzeit) plus drei Vorlagestimmen, sieben Sprachen. Nur nicht-kommerziell. ~1,4 GB.")
        case .kitten: return L("Kitten TTS 2 nano: winziges Modell (17 MB je Sprache) auf der CPU — rund 36× Echtzeit mit einem Worker, über 100× im Modus „Maximal“; eigene Stimmen in fünf Sprachen.")
        case .kikiri: return L("kikiri-de: Kokoro-Architektur, von Grund auf deutsch trainiert, mit eigener deutscher Aussprache. Heinrich und Anna, ~20–30× Echtzeit. Jede Ausgabe trägt ein unhörbares KI-Wasserzeichen.")
        }
    }

    /// Whether audio from this engine may be used commercially. Drives the
    /// gallery's licence filter and the "nicht kommerziell" badges.
    var licenseUse: EngineLicenseUse {
        switch self {
        case .phonon, .omniVoice, .reverb: return .nonCommercial
        case .zonos3, .ming3, .voxCPM2, .kitten, .kikiri: return .commercial
        case .supertonic3: return .commercialWithConditions
        case .pocketTTS: return .commercialWithAttribution
        case .kokoro, .kokoroGerman, .kokoroThorsten, .piper: return .commercial
        case .appleSystem: return .platformTerms
        }
    }

    /// Where the engine computes and on which Macs it runs, shown in the
    /// engine descriptions so compatibility questions have an answer.
    var backendSummary: String {
        switch self {
        case .kokoro, .kokoroGerman, .kokoroThorsten, .omniVoice, .zonos3, .ming3, .voxCPM2, .reverb:
            return L("Backend: MLX (Apple-GPU) — alle Apple-Silicon-Macs (M1–M5)")
        case .supertonic3:
            return L("Backend: CoreML (Neural Engine) — alle Apple-Silicon-Macs (M1–M5); ohne CoreML-Modell über MLX (Apple-GPU)")
        case .phonon:
            return L("Backend: CPU (Rust, ptts) — alle Apple-Silicon-Macs (M1–M5)")
        case .pocketTTS:
            return L("Backend: PyTorch (CPU) — alle Apple-Silicon-Macs (M1–M5)")
        case .piper, .kitten:
            return L("Backend: ONNX Runtime (CPU) — alle Apple-Silicon-Macs (M1–M5)")
        case .kikiri:
            return L("Backend: PyTorch (Apple-GPU über Metal, sonst CPU) — alle Apple-Silicon-Macs (M1–M5)")
        case .appleSystem:
            return L("Backend: macOS (AVSpeechSynthesizer) — ohne Download")
        }
    }

    /// Model license in one line, shown on the gallery's engine card.
    var license: String {
        switch self {
        case .phonon: return L("Lizenz: CC BY-NC 4.0 — nur nicht-kommerziell; Englisch 31M: Apache 2.0")
        case .pocketTTS: return L("Lizenz: CC BY 4.0 — Namensnennung (Kyutai)")
        case .kokoro, .kokoroGerman: return L("Lizenz: Apache 2.0")
        case .kokoroThorsten: return L("Lizenz: CC0 (Thorsten-Voice)")
        case .piper: return L("Lizenz: je nach Stimme (meist MIT oder CC)")
        case .supertonic3: return L("Lizenz: OpenRAIL-M — kommerziell erlaubt, mit Nutzungsauflagen")
        // the OmniVoice code is Apache 2.0, but its weights are CC BY-NC
        // (training data Emilia) — the official model card.
        case .omniVoice: return L("Lizenz: CC BY-NC (Modell) — nur nicht-kommerziell; Code Apache 2.0")
        case .appleSystem: return L("Lizenz: macOS-Systemstimmen")
        case .zonos3: return L("Lizenz: Apache 2.0")
        case .ming3: return L("Lizenz: MIT")
        case .voxCPM2: return L("Lizenz: Apache 2.0")
        case .reverb: return L("Lizenz: CC BY-NC 4.0 — nur nicht-kommerziell")
        case .kitten: return L("Lizenz: Apache 2.0")
        case .kikiri: return L("Lizenz: Apache 2.0 (mit KI-Wasserzeichen)")
        }
    }
}
