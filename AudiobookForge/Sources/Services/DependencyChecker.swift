import Foundation

struct DependencyStatus: Identifiable, Sendable {
    enum State: Sendable { case ok(String), missing(String) }
    let id: String
    let name: String
    let state: State
}

enum DependencyChecker {
    static func checkFFmpeg(settings: AppSettings) -> DependencyStatus {
        if let url = FFmpegLocator.resolve(settings: settings) {
            return DependencyStatus(id: "ffmpeg", name: "ffmpeg", state: .ok(url.path))
        }
        return DependencyStatus(id: "ffmpeg", name: "ffmpeg", state: .missing(L("Nicht gefunden. Automatisch über den Einrichtungsassistenten installierbar (oder per brew install ffmpeg).")))
    }

    static func checkPython() -> DependencyStatus {
        if RuntimeInstaller.shared.isStandalonePythonReady {
            return DependencyStatus(id: "python", name: "Python (AudiobookForge)", state: .ok(RuntimeInstaller.shared.pythonURL.path))
        }
        let candidates = [
            "/opt/homebrew/bin/python3.12",
            "/opt/homebrew/bin/python3.11",
            "/usr/local/bin/python3.12",
            "/usr/local/bin/python3.11"
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return DependencyStatus(id: "python", name: L("Python (System)"), state: .ok(c))
        }
        return DependencyStatus(id: "python", name: "Python", state: .missing(L("Nicht gefunden. Automatisch über Einstellungen → Engines & Downloads installierbar.")))
    }

    static func checkBridge(bridge: BridgeEnvironmentManager) -> DependencyStatus {
        if bridge.isEnvironmentReady() {
            return DependencyStatus(id: "kokoro", name: "Kokoro / mlx-audio", state: .ok(bridge.pythonExecutableURL.path))
        }
        return DependencyStatus(id: "kokoro", name: "Kokoro / mlx-audio", state: .missing(L("Noch nicht eingerichtet. Unter Einstellungen → Engines & Downloads installieren.")))
    }

    static func checkPiper(environment: PiperEnvironmentManager) -> DependencyStatus {
        if environment.isEnvironmentReady() {
            let downloaded = PiperVoiceCatalog.allVoices.filter { environment.isVoiceDownloaded($0.id) }.count
            return DependencyStatus(id: "piper", name: "Piper", state: .ok(String(format: L("Bereit, %d/%d Stimme(n) heruntergeladen"), downloaded, PiperVoiceCatalog.allVoices.count)))
        }
        return DependencyStatus(id: "piper", name: "Piper", state: .missing(L("Noch nicht eingerichtet. Unter Einstellungen → Engines & Downloads installieren.")))
    }

    static func checkGermanKokoro(environment: GermanKokoroEnvironmentManager) -> DependencyStatus {
        let ready = GermanKokoroEnvironmentManager.supportedVoices.filter { environment.isVoiceReady($0) }
        let detail = ready.isEmpty
            ? L("Keine deutsche Kokoro-Stimme installiert. Unter Einstellungen → Engines & Downloads laden.")
            : String(format: L("Bereit: %@"), ready.joined(separator: ", "))
        return DependencyStatus(id: "kokoroGerman", name: L("Kokoro Deutsch / MLX"),
                                state: ready.isEmpty ? .missing(detail) : .ok(detail))
    }

    static func checkSupertonic(environment: SupertonicEnvironmentManager) -> DependencyStatus {
        if SupertonicCoreMLRuntime.shared.isInstalled {
            return DependencyStatus(
                id: "supertonic3",
                name: "Supertonic 3 (CoreML / Neural Engine)",
                state: .ok(L("Neural Engine (CoreML) bereit"))
            )
        }
        if environment.isReady() {
            return DependencyStatus(
                id: "supertonic3",
                name: "Supertonic 3 / MLX",
                state: .ok(environment.modelDirectory.path)
            )
        }
        return DependencyStatus(
            id: "supertonic3",
            name: "Supertonic 3",
            state: .missing(L("Modell fehlt; unter Einstellungen → Engines & Downloads installieren."))
        )
    }

    static func checkOmniVoice(environment: OmniVoiceEnvironmentManager) -> DependencyStatus {
        DependencyStatus(id: "omnivoice", name: "OmniVoice Diffusion",
                         state: environment.isReady() ? .ok(environment.modelDirectory()?.path ?? L("Bereit")) : .missing(L("Modell fehlt; unter Einstellungen → Engines & Downloads herunterladen.")))
    }

    static func checkPhonon(environment: PhononEnvironmentManager = .shared) -> DependencyStatus {
        let languages = environment.installedLanguages
        return DependencyStatus(id: "phonon", name: "Phonon (Gradium)",
                                state: environment.isEnvironmentReady() && !languages.isEmpty
                                    ? .ok(languages.map { $0.uppercased() }.joined(separator: ", "))
                                    : .missing(L("Laufzeit oder Sprachmodell fehlt; unter Einstellungen → Engines & Downloads laden.")))
    }

    static func checkPocket(environment: PocketEnvironmentManager = .shared) -> DependencyStatus {
        let languages = environment.installedLanguages
        return DependencyStatus(id: "pocket", name: "Pocket TTS (Kyutai)",
                                state: environment.isEnvironmentReady() && !languages.isEmpty
                                    ? .ok(languages.map { $0.uppercased() }.joined(separator: ", "))
                                    : .missing(L("Laufzeit oder Sprachmodell fehlt; unter Einstellungen → Engines & Downloads laden.")))
    }

    /// Summarizes readiness of optional neural and voice-cloning TTS engines.
    static func checkAdditionalEngines(settings: AppSettings) -> DependencyStatus {
        let engines: [TTSEngineID] = [.zonos3, .ming3, .voxCPM2, .reverb, .kitten, .kikiri]
        let readyNames = engines.compactMap { engine -> String? in
            EngineInventory.status(of: engine, settings: settings).isReady ? engine.shortName : nil
        }
        if readyNames.isEmpty {
            return DependencyStatus(
                id: "additionalEngines",
                name: L("Weitere Engines (ZONOS3, Ming, VoxCPM2, Reverb, Kitten, kikiri)"),
                state: .missing(L("Optional — bei Bedarf unter Einstellungen → Engines & Downloads laden."))
            )
        }
        return DependencyStatus(
            id: "additionalEngines",
            name: L("Weitere Engines"),
            state: .ok(String(format: L("Bereit: %@"), readyNames.joined(separator: ", ")))
        )
    }

    static func checkSystemVoices() -> DependencyStatus {
        let voices = AppleSpeechEngine.installedVoices()
        let premium = voices.filter { $0.quality == .premium }.count
        let enhanced = voices.filter { $0.quality == .enhanced }.count
        return DependencyStatus(id: "systemVoices", name: L("macOS-Systemstimmen"),
                                state: voices.isEmpty
                                    ? .missing(L("Keine deutschen/englischen Systemstimmen installiert."))
                                    : .ok(String(format: L("%d Stimmen (Deutsch/Englisch), davon %d Premium und %d erweitert"), voices.count, premium, enhanced)))
    }

    static func checkLLMEndpoint(settings: AppSettings) async -> DependencyStatus {
        let client = SummarizerClient(settings: settings)
        switch await client.testConnection() {
        case .success(let models):
            return DependencyStatus(id: "llm", name: L("Lokaler LLM-Endpunkt"), state: .ok(String(format: L("Erreichbar, %d Modell(e) geladen"), models.count)))
        case .failure(let error):
            return DependencyStatus(id: "llm", name: L("Lokaler LLM-Endpunkt"), state: .missing(error.localizedDescription))
        }
    }
}
