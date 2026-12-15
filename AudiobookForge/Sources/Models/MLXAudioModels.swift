import Foundation

/// One built-in voice of an mlx-audio model (v5).
struct MLXAudioVoice: Hashable, Sendable {
    /// The model's own voice name, passed as `--voice`.
    let name: String
    let displayName: String
    /// Languages the voice is offered in (gallery entry per language).
    let languages: [String]
    let gender: VoiceGender
    var quality: VoiceQuality = .good
    var featured: Bool = true
}

/// What the app knows about one mlx-audio model (v5): where it comes from,
/// what it can do and how the shared `mlxaudio_bridge.py` drives it.
/// Measurements: engine-lab (M5 Pro, 2026-12-15).
struct MLXAudioSpec: Sendable {
    let engine: TTSEngineID
    /// Hugging Face repo, downloaded into the app's own MLX model cache.
    let repo: String
    /// Pinned revision (nil = latest at install time).
    let revision: String?
    let approximateBytes: Int64
    let languages: [String]
    let voices: [MLXAudioVoice]
    let supportsCloning: Bool
    /// Voices described in words (`--instruct`): designed once, then cloned.
    let supportsVoiceDesign: Bool
    /// Clones also pass the reference as a continuation prompt, which keeps
    /// the speaker constant across sentences (VoxCPM2: 0.80 → 0.90 similarity).
    let cloneUsesContinuation: Bool
    /// The model needs the reference transcript for cloning.
    let cloneNeedsTranscript: Bool
    /// Diffusion/flow steps per audio token passed as `--steps` (0 = model
    /// default, 10 for Ming/VoxCPM2). Measured 15.12.2026 (M5 Pro, German):
    /// Ming 10/6/4 steps 3.7x/5.2x/6.6x, VoxCPM2 2.5x/3.0x/3.4x, WER 1–3 %
    /// throughout. User decision: quality first, fewer steps only where it
    /// pays off clearly — Ming 6 (+40 %), VoxCPM2 stays at 10 (+20 % was not
    /// worth it). Reverb loses words below its 16 (WER 39 %); ZONOS3 has no
    /// such knob.
    var diffusionSteps: Int = 0

    /// Voice id of a built-in voice in one language: "<lang>/<name>".
    static func voiceID(language: String, name: String) -> String { "\(language)/\(name)" }

    /// Splits "<lang>/<name>"; a bare name falls back to the first language.
    func split(_ voice: String) -> (language: String, name: String) {
        if let slash = voice.firstIndex(of: "/") {
            return (String(voice[..<slash]), String(voice[voice.index(after: slash)...]))
        }
        return (languages.first ?? "de", voice)
    }
}

enum MLXAudioModels {
    static let zonos3 = MLXAudioSpec(
        engine: .zonos3, repo: "mlx-community/ZONOS3-Mini", revision: "c3b1320037be83fdbe57586bd6678573de1789f4",
        approximateBytes: 1_410_000_000, languages: ["de", "en", "fr", "es", "it"],
        voices: [
            MLXAudioVoice(name: "wolfgang", displayName: "Wolfgang", languages: ["de"], gender: .male),
            MLXAudioVoice(name: "liesel", displayName: "Liesel", languages: ["de"], gender: .female),
            MLXAudioVoice(name: "wyatt", displayName: "Wyatt", languages: ["en"], gender: .male),
            MLXAudioVoice(name: "savannah", displayName: "Savannah", languages: ["en"], gender: .female),
            MLXAudioVoice(name: "rupert", displayName: "Rupert", languages: ["en"], gender: .male, featured: false),
            MLXAudioVoice(name: "imogen", displayName: "Imogen", languages: ["en"], gender: .female, featured: false),
            MLXAudioVoice(name: "gaspard", displayName: "Gaspard", languages: ["fr"], gender: .male),
            MLXAudioVoice(name: "rodrigo", displayName: "Rodrigo", languages: ["es"], gender: .male),
            MLXAudioVoice(name: "ximena", displayName: "Ximena", languages: ["es"], gender: .female),
            MLXAudioVoice(name: "lorenzo", displayName: "Lorenzo", languages: ["it"], gender: .male),
            MLXAudioVoice(name: "ginevra", displayName: "Ginevra", languages: ["it"], gender: .female),
        ],
        supportsCloning: true, supportsVoiceDesign: false, cloneUsesContinuation: false, cloneNeedsTranscript: false)

    static let ming3 = MLXAudioSpec(
        engine: .ming3, repo: "mlx-community/Ming-3.0-tts-0.5B-bf16", revision: "283b3c342c6fb69a7a87832c97f9799567efe05d",
        approximateBytes: 3_000_000_000, languages: ["de", "en", "fr", "es"],
        voices: [
            MLXAudioVoice(name: "UK_George", displayName: "George", languages: ["de", "en", "fr", "es"], gender: .male, quality: .top),
            MLXAudioVoice(name: "US_Emma", displayName: "Emma", languages: ["de", "en", "fr", "es"], gender: .female, quality: .top),
        ],
        supportsCloning: true, supportsVoiceDesign: true, cloneUsesContinuation: false, cloneNeedsTranscript: true,
        diffusionSteps: 6)

    static let voxCPM2 = MLXAudioSpec(
        engine: .voxCPM2, repo: "mlx-community/VoxCPM2-8bit", revision: "d52725898a0675703f7f9ddc5a4d1a3cdbb99032",
        approximateBytes: 3_230_000_000, languages: ["de", "en", "fr", "es", "it"],
        voices: [],
        supportsCloning: true, supportsVoiceDesign: true, cloneUsesContinuation: true, cloneNeedsTranscript: true)

    static let reverb = MLXAudioSpec(
        engine: .reverb, repo: "nativ-community/Reverb-TTS-bf16", revision: "e4d91817689c00d8a766bd3cf3385f1be9982025",
        approximateBytes: 1_400_000_000, languages: ["de", "en", "fr", "es", "it"],
        voices: [
            MLXAudioVoice(name: "standard_male", displayName: "Standard", languages: ["de", "en", "fr", "es", "it"], gender: .male),
            MLXAudioVoice(name: "sensual_female", displayName: "Sanft", languages: ["de", "en", "fr", "es", "it"], gender: .female),
            MLXAudioVoice(name: "angry_male", displayName: "Energisch", languages: ["de", "en"], gender: .male, quality: .ok, featured: false),
        ],
        supportsCloning: true, supportsVoiceDesign: false, cloneUsesContinuation: false, cloneNeedsTranscript: true)

    static let all: [MLXAudioSpec] = [zonos3, ming3, voxCPM2, reverb]

    static func spec(for engine: TTSEngineID) -> MLXAudioSpec? { all.first { $0.engine == engine } }

    /// Gallery entries for every built-in voice, one per language.
    static var profiles: [VoiceProfile] {
        all.flatMap { spec in
            spec.voices.flatMap { voice in
                voice.languages.map { language in
                    VoiceProfile(id: VoiceID(engine: spec.engine, voice: MLXAudioSpec.voiceID(language: language, name: voice.name)),
                                 displayName: voice.displayName, languageCode: language, gender: voice.gender,
                                 tags: [], quality: voice.quality, sampleText: VoiceCatalog.sample(for: language), featured: voice.featured)
                }
            }
        }
    }
}
