import Foundation

/// One installable, removable piece of an engine: its runtime, a
/// language model, a voice or a Neural Engine export. The voice gallery
/// installs the pieces a voice needs; "Engines & Downloads" lists them all
/// with size and lets them be removed.
struct EngineComponent: Identifiable, Sendable {
    enum Kind: Sendable { case runtime, model, voice, neural }
    typealias Action = @Sendable (@escaping @Sendable (String) -> Void) async throws -> Void

    let id: String
    let kind: Kind
    let title: String
    let installed: Bool
    /// On disk when installed, otherwise the expected download.
    let sizeBytes: Int64
    /// Gated Hugging Face repo: needs a sign-in and accepted terms.
    var gatedRepo: String? = nil
    /// Engines that use this piece too (the shared MLX runtime).
    var sharedBy: [TTSEngineID] = []
    var install: Action? = nil
    var remove: (@Sendable () throws -> Void)? = nil
    /// an installed runtime older than the version the app was tested
    /// with. Synthesis keeps working; running `install` again upgrades it.
    var updateAvailable: Bool = false
    /// Version of this very piece, when it differs from the engine's
    /// headline version (the shared MLX runtime under Supertonic, whose
    /// headline is the CoreML package).
    var version: String? = nil

    var sizeText: String { (installed ? "" : "~") + ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) }
}

/// An engine with its pieces and installed runtime version.
struct EngineStatus: Identifiable, Sendable {
    let engine: TTSEngineID
    let version: String?
    let components: [EngineComponent]
    var id: TTSEngineID { engine }
    /// Space of this engine's own pieces; a runtime shared with other
    /// engines (MLX) is listed but not counted, else it would appear five times.
    var installedBytes: Int64 { components.filter { $0.installed && $0.sharedBy.isEmpty }.reduce(0) { $0 + $1.sizeBytes } }
    var usesSharedRuntime: Bool { components.contains { !$0.sharedBy.isEmpty } }
    var installedCount: Int { components.filter(\.installed).count }
    /// a runtime of this engine can be upgraded (see `EngineInventory.minimumVersions`).
    var updateAvailable: Bool { components.contains(where: \.updateAvailable) }
    /// Usable: runtime there and at least one model/voice (or nothing to install).
    /// Supertonic CoreML runs in-process without Python/MLX.
    var isReady: Bool {
        if engine == .supertonic3, components.contains(where: { $0.id == "supertonic.coreml" && $0.installed }) {
            return true
        }
        let runtimeOK = components.filter { $0.kind == .runtime }.allSatisfy(\.installed)
        let payload = components.filter { $0.kind == .model || $0.kind == .voice }
        return runtimeOK && (payload.isEmpty || payload.contains(where: \.installed))
    }
}

/// Disk probes run off the main thread; everything here is synchronous.
enum EngineInventory {
    static let mlxEngines: [TTSEngineID] = [.kokoro, .kokoroGerman, .kokoroThorsten, .supertonic3, .omniVoice, .zonos3, .ming3, .voxCPM2, .reverb]
    static var userHubCache: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface/hub", isDirectory: true)
    }

    /// Display order: the app's main engines first, system voices last.
    static let displayOrder: [TTSEngineID] = [.phonon, .pocketTTS, .kokoro, .kokoroGerman, .kokoroThorsten, .kitten, .kikiri, .piper, .supertonic3, .zonos3, .ming3, .voxCPM2, .reverb, .omniVoice, .appleSystem]

    static func all(settings: AppSettings) -> [EngineStatus] {
        let order = displayOrder + TTSEngineID.allCases.filter { !displayOrder.contains($0) }
        return order.map { status(of: $0, settings: settings) }
    }

    /// Lightweight readiness probe using only file-existence checks (no directory
    /// size scans or Python version subprocesses) so Settings panes can show
    /// installed engine controls immediately on the first frame.
    static func fastInstalledEngines(settings: AppSettings) -> Set<TTSEngineID> {
        var ready: Set<TTSEngineID> = [.appleSystem]
        let bridgeReady = BridgeEnvironmentManager.shared.isEnvironmentReady()

        if SupertonicCoreMLRuntime.shared.isInstalled || (bridgeReady && SupertonicEnvironmentManager.shared.isReady()) {
            ready.insert(.supertonic3)
        }
        if PhononEnvironmentManager.shared.isEnvironmentReady(),
           PhononEnvironmentManager.models.contains(where: { PhononEnvironmentManager.shared.isModelReady($0) }) {
            ready.insert(.phonon)
        }
        if PocketEnvironmentManager.shared.isEnvironmentReady(),
           PocketEnvironmentManager.languages.contains(where: {
               PocketEnvironmentManager.shared.isModelReady($0, highQuality: false)
                   || PocketEnvironmentManager.shared.isModelReady($0, highQuality: true)
           }) {
            ready.insert(.pocketTTS)
        }
        if PiperEnvironmentManager.shared.isEnvironmentReady(),
           PiperVoiceCatalog.allVoices.contains(where: { PiperEnvironmentManager.shared.isVoiceDownloaded($0.id) }) {
            ready.insert(.piper)
        }
        if bridgeReady {
            let repo = settings.kokoroModelRepo.isEmpty ? "mlx-community/Kokoro-82M-bf16" : settings.kokoroModelRepo
            let repoDir = HFCacheJanitor.repoDirectory(repo, hubRoot: userHubCache)
            let snapshots = (try? FileManager.default.contentsOfDirectory(at: repoDir.appendingPathComponent("snapshots"), includingPropertiesForKeys: nil)) ?? []
            if snapshots.contains(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("config.json").path) }) {
                ready.insert(.kokoro)
            }
            if ["martin", "victoria", "kerstin", "anna"].contains(where: { GermanKokoroEnvironmentManager.shared.isVoiceReady($0) }) {
                ready.insert(.kokoroGerman)
            }
            if GermanKokoroEnvironmentManager.shared.isVoiceReady("thorsten") {
                ready.insert(.kokoroThorsten)
            }
            if OmniVoiceEnvironmentManager.shared.modelDirectory() != nil {
                ready.insert(.omniVoice)
            }
            for engine in [TTSEngineID.zonos3, .ming3, .voxCPM2, .reverb] {
                if let spec = MLXAudioModels.spec(for: engine), MLXModelStore.shared.isInstalled(spec) {
                    ready.insert(engine)
                }
            }
        }
        for (engine, env) in [(TTSEngineID.kitten, SidecarEnvironment.kitten), (.kikiri, SidecarEnvironment.kikiri)] {
            if env.isEnvironmentReady(), env.profile.languages.contains(where: { env.isModelReady($0) }) {
                ready.insert(engine)
            }
        }
        return ready
    }

    /// What still has to be installed before `voice` can speak — in order.
    static func missingComponents(for voice: VoiceID, settings: AppSettings) -> [EngineComponent] {
        let components = status(of: voice.engine, settings: settings).components
        return requiredComponentIDs(for: voice, settings: settings).compactMap { id in
            components.first { $0.id == id && !$0.installed }
        }
    }

    /// Ids of the pieces a voice needs (testable without disk access).
    static func requiredComponentIDs(for voice: VoiceID, settings: AppSettings) -> [String] {
        switch voice.engine {
        case .phonon:
            let language = PhononEngine.split(voice.voice).language
            return ["phonon.runtime", "phonon.model.\(PhononEnvironmentManager.modelKey(language: language, english31m: settings.phononEnglish31m))"]
        case .pocketTTS:
            let language = PhononEngine.split(voice.voice).language
            return ["pocket.runtime", "pocket.model.\(language)"] + (settings.pocketHighQuality ? ["pocket.model.\(language).24l"] : [])
        case .kokoro:
            return ["mlx.runtime", "kokoro.weights"]
        case .kokoroGerman, .kokoroThorsten:
            return ["mlx.runtime", "kokoroGerman.\(voice.voice)"]
        case .piper:
            return ["piper.runtime", "piper.voice.\(PiperEnvironmentManager.baseVoiceID(voice.voice))"]
        case .supertonic3:
            return ["supertonic.coreml"]
        case .omniVoice:
            return ["mlx.runtime", "omnivoice.model"]
        case .zonos3, .ming3, .voxCPM2, .reverb:
            return ["mlx.runtime", "\(voice.engine.rawValue).model"]
        case .kitten:
            return ["kitten.runtime", "kitten.model.\(PhononEngine.split(voice.voice).language)"]
        case .kikiri:
            return ["kikiri.runtime", "kikiri.model.de"]
        case .appleSystem:
            return []
        }
    }

    static func status(of engine: TTSEngineID, settings: AppSettings) -> EngineStatus {
        switch engine {
        case .phonon: return phonon()
        case .pocketTTS: return pocket()
        case .kokoro: return EngineStatus(engine: engine, version: mlxVersion, components: [mlxRuntime(), kokoroWeights(settings)])
        case .kokoroGerman: return EngineStatus(engine: engine, version: mlxVersion, components: [mlxRuntime()] + ["martin", "victoria", "kerstin", "anna"].map(germanKokoro))
        case .kokoroThorsten: return EngineStatus(engine: engine, version: mlxVersion, components: [mlxRuntime(), germanKokoro("thorsten")])
        case .piper: return piper()
        case .supertonic3:
            // the CoreML package (FluidAudio, Neural Engine) is the main path; MLX stays as fallback.
            return EngineStatus(engine: engine, version: SupertonicCoreMLRuntime.shared.isInstalled ? "CoreML (FluidAudio 0.18.7)" : mlxVersion,
                                components: [supertonicCoreML(), mlxRuntime(), supertonic()])
        case .omniVoice: return EngineStatus(engine: engine, version: mlxVersion, components: [mlxRuntime(), omniVoice()])
        case .zonos3, .ming3, .voxCPM2, .reverb:
            return EngineStatus(engine: engine, version: mlxVersion, components: [mlxRuntime(), mlxAudioModel(engine)])
        case .kitten, .kikiri:
            return sidecar(engine)
        case .appleSystem:
            let version = ProcessInfo.processInfo.operatingSystemVersion
            return EngineStatus(engine: engine, version: "macOS \(version.majorVersion).\(version.minorVersion)", components: [])
        }
    }

    // MARK: Phonon

    private static func phonon() -> EngineStatus {
        let env = PhononEnvironmentManager.shared
        var components = [EngineComponent(
            id: "phonon.runtime", kind: .runtime, title: L("Laufzeit (ptts)"), installed: env.isEnvironmentReady(),
            sizeBytes: size(of: env.directory, estimate: 100_000_000),
            install: { onLine in try await env.setupEnvironment(onOutput: onLine) },
            remove: { try removeIfPresent(env.directory) },
            updateAvailable: isOutdated("ptts", venv: env.directory))]
        for language in PhononEnvironmentManager.models {
            let installed = env.isModelReady(language)
            let base = languageDisplayName(PhononEnvironmentManager.language(ofModel: language))
            components.append(EngineComponent(
                id: "phonon.model.\(language)", kind: .model,
                title: language.hasSuffix("-31m") ? String(format: L("%@ · 31M-Modell mit Stimmen (Apache 2.0)"), base) : String(format: L("%@ · Sprachmodell mit Stimmen"), base),
                installed: installed, sizeBytes: installed ? env.modelSizeOnDisk(language) - size(of: env.neuralDirectory(for: language), estimate: 0) : (language.hasSuffix("-31m") ? 66_000_000 : 80_000_000),
                gatedRepo: PhononEnvironmentManager.isGated(language) ? PhononEnvironmentManager.repo(for: language) : nil,
                install: { onLine in try await env.installModel(language, onOutput: onLine) },
                remove: { try env.removeModel(language) }))
            if installed {
                components.append(EngineComponent(
                    id: "phonon.neural.\(language)", kind: .neural,
                    title: String(format: L("%@ · Neural Engine (Stromsparmodus)"), base + (language.hasSuffix("-31m") ? " 31M" : "")),
                    installed: env.isNeuralReady(language), sizeBytes: size(of: env.neuralDirectory(for: language), estimate: 195_000_000),
                    install: { onLine in try await env.prepareNeuralEngine(language, onOutput: onLine) },
                    remove: { try env.removeNeural(language) },
                    updateAvailable: env.isNeuralOutdated(language)))
            }
        }
        return EngineStatus(engine: .phonon, version: pythonPackageVersion("ptts", venv: env.directory), components: components)
    }

    // MARK: Pocket TTS

    private static func pocket() -> EngineStatus {
        let env = PocketEnvironmentManager.shared
        var components = [EngineComponent(
            id: "pocket.runtime", kind: .runtime, title: L("Laufzeit (pocket-tts, PyTorch)"), installed: env.isEnvironmentReady(),
            sizeBytes: size(of: env.directory, estimate: 950_000_000),
            install: { onLine in try await env.setupEnvironment(onOutput: onLine) },
            remove: { try removeIfPresent(env.directory) },
            updateAvailable: isOutdated("ptts", venv: env.directory) || isOutdated("pocket_tts", venv: env.directory))]
        for language in PocketEnvironmentManager.languages {
            for high in [false, true] {
                let installed = env.isModelReady(language, highQuality: high)
                let resolved = env.modelDirectories(language, highQuality: high).reduce(Int64(0)) { $0 + HFCacheJanitor.resolvedSize(of: $1) }
                components.append(EngineComponent(
                    id: "pocket.model.\(language)" + (high ? ".24l" : ""), kind: .model,
                    title: languageDisplayName(language) + " · " + (high ? L("Hohe Qualität (24 Schichten)") : L("Sprachmodell mit Stimmen")),
                    installed: installed, sizeBytes: installed && resolved > 0 ? resolved : (high ? 700_000_000 : 220_000_000),
                    gatedRepo: PocketEnvironmentManager.repo,
                    install: { onLine in try await env.installModel(language, highQuality: high, onOutput: onLine) },
                    remove: { try env.removeModel(language, highQuality: high) }))
            }
        }
        return EngineStatus(engine: .pocketTTS, version: pythonPackageVersion("pocket_tts", venv: env.directory), components: components)
    }

    // MARK: MLX engines (Kokoro, Kokoro German, Supertonic, OmniVoice)

    private static var mlxVersion: String? { pythonPackageVersion("mlx_audio", venv: BridgeEnvironmentManager.shared.bridgeDirectory) }

    private static func mlxRuntime() -> EngineComponent {
        let bridge = BridgeEnvironmentManager.shared
        return EngineComponent(
            id: "mlx.runtime", kind: .runtime, title: L("MLX-Laufzeit (mlx-audio)"), installed: bridge.isEnvironmentReady(),
            sizeBytes: size(of: bridge.bridgeDirectory, estimate: 1_400_000_000), sharedBy: mlxEngines,
            install: { onLine in try await bridge.runSetup(onOutput: onLine) },
            remove: { try removeIfPresent(bridge.bridgeDirectory) },
            updateAvailable: isOutdated("mlx_audio", venv: bridge.bridgeDirectory),
            version: mlxVersion)
    }

    private static func kokoroWeights(_ settings: AppSettings) -> EngineComponent {
        let repo = settings.kokoroModelRepo.isEmpty ? "mlx-community/Kokoro-82M-bf16" : settings.kokoroModelRepo
        let hub = userHubCache
        let repoDir = HFCacheJanitor.repoDirectory(repo, hubRoot: hub)
        let snapshots = (try? FileManager.default.contentsOfDirectory(at: repoDir.appendingPathComponent("snapshots"), includingPropertiesForKeys: nil)) ?? []
        let installed = snapshots.contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent("config.json").path) }
        return EngineComponent(
            id: "kokoro.weights", kind: .model, title: L("Modell (EN, FR, ES, IT, alle Stimmen)"), installed: installed,
            sizeBytes: installed ? HFCacheJanitor.resolvedSize(of: repoDir.appendingPathComponent("snapshots")) : 340_000_000,
            install: { onLine in
                let bridge = BridgeEnvironmentManager.shared
                let status = try await ScriptRunner.run(
                    executable: bridge.pythonExecutableURL,
                    arguments: ["-c", "from huggingface_hub import snapshot_download; snapshot_download(repo_id='\(repo)'); print('DONE')"],
                    environment: HuggingFaceAccount.processEnvironment(), onLine: onLine)
                guard status == 0 else { throw BridgeEnvironmentError.setupFailed(exitCode: status) }
            },
            remove: { try HFCacheJanitor.removeRepo(repo, hubRoot: hub) })
    }

    private static func germanKokoro(_ voice: String) -> EngineComponent {
        let manager = GermanKokoroEnvironmentManager.shared
        return EngineComponent(
            id: "kokoroGerman.\(voice)", kind: .voice, title: String(format: L("Stimme %@"), voice.capitalized),
            installed: manager.isVoiceReady(voice), sizeBytes: size(of: manager.modelDirectory(for: voice), estimate: 315_000_000),
            install: { onLine in try await manager.install(voice, onOutput: onLine) },
            remove: { try removeIfPresent(manager.modelDirectory(for: voice)) })
    }

    /// Kitten / kikiri on their own venv, one model component per language.
    private static func sidecar(_ engine: TTSEngineID) -> EngineStatus {
        let env = engine == .kikiri ? SidecarEnvironment.kikiri : SidecarEnvironment.kitten
        let key = env.profile.rawValue
        var components = [EngineComponent(
            id: "\(key).runtime", kind: .runtime,
            title: engine == .kikiri ? L("Laufzeit (kikiri-de, PyTorch)") : L("Laufzeit (kittenml, ONNX Runtime)"),
            installed: env.isEnvironmentReady(), sizeBytes: size(of: env.directory, estimate: engine == .kikiri ? 1_300_000_000 : 1_100_000_000),
            install: { onLine in try await env.setupEnvironment(onOutput: onLine) },
            remove: { try removeIfPresent(env.directory) })]
        for language in env.profile.languages {
            let installed = env.isModelReady(language)
            components.append(EngineComponent(
                id: "\(key).model.\(language)", kind: .model,
                title: languageDisplayName(language) + " · " + L("Modell mit Stimmen"),
                installed: installed, sizeBytes: installed ? env.modelBytes / Int64(max(1, env.installedLanguages.count)) : (engine == .kikiri ? 330_000_000 : 40_000_000),
                install: { onLine in try await env.installModel(language, onOutput: onLine) },
                remove: { try env.removeModel(language) }))
        }
        let version = pythonPackageVersion(engine == .kikiri ? "kikiri_de_inference" : "kittenml", venv: env.directory)
        return EngineStatus(engine: engine, version: version, components: components)
    }

    /// the model of one mlx-audio engine (ZONOS3, Ming, VoxCPM2, Reverb) in the app's MLX cache.
    private static func mlxAudioModel(_ engine: TTSEngineID) -> EngineComponent {
        let store = MLXModelStore.shared
        let spec = MLXAudioModels.spec(for: engine) ?? MLXAudioModels.zonos3
        let installed = store.isInstalled(spec)
        return EngineComponent(
            id: "\(engine.rawValue).model", kind: .model, title: String(format: L("Modell (%@)"), spec.repo),
            installed: installed, sizeBytes: installed ? store.installedBytes(spec) : spec.approximateBytes,
            install: { onLine in try await store.install(spec, onOutput: onLine) },
            remove: { try store.remove(spec) })
    }

    /// Supertonic 3 for CoreML / the Neural Engine (no Python needed).
    private static func supertonicCoreML() -> EngineComponent {
        let runtime = SupertonicCoreMLRuntime.shared
        let installed = runtime.isInstalled
        return EngineComponent(
            id: "supertonic.coreml", kind: .model, title: L("Modell für Neural Engine (CoreML, empfohlen)"),
            installed: installed, sizeBytes: installed ? runtime.installedBytes : 400_000_000,
            install: { onLine in try await runtime.install(onOutput: onLine) },
            remove: { try runtime.remove() })
    }

    private static func supertonic() -> EngineComponent {
        let manager = SupertonicEnvironmentManager.shared
        let installedBytes = size(of: manager.modelDirectory, estimate: 0) + size(of: manager.runtimeDirectory, estimate: 0)
        return EngineComponent(
            id: "supertonic.model", kind: .model, title: L("MLX-Modell & Laufzeit (Ersatz)"), installed: manager.isReady(),
            sizeBytes: installedBytes > 0 ? installedBytes : 400_000_000,
            install: { onLine in try await manager.install(onOutput: onLine) },
            remove: { try removeIfPresent(manager.modelDirectory); try removeIfPresent(manager.runtimeDirectory) })
    }

    private static func omniVoice() -> EngineComponent {
        let manager = OmniVoiceEnvironmentManager.shared
        let directory = manager.modelDirectory()
        let hub = userHubCache.resolvingSymlinksInPath().path
        var remove: (@Sendable () throws -> Void)?
        if let directory {
            let path = directory.resolvingSymlinksInPath().path
            if path.hasPrefix(AppPaths.modelsDirectory.resolvingSymlinksInPath().path) {
                remove = { try removeIfPresent(directory) }
            } else if path.hasPrefix(hub) {
                remove = { try HFCacheJanitor.removeRepo("mlx-community/OmniVoice-bfloat16", hubRoot: userHubCache) }
            } // LM Studio's folder belongs to LM Studio: not removed from here.
        }
        return EngineComponent(
            id: "omnivoice.model", kind: .model, title: L("Modell (bfloat16)"), installed: directory != nil,
            sizeBytes: directory.map { HFCacheJanitor.resolvedSize(of: $0) } ?? 2_040_000_000,
            install: { onLine in
                let models = ModelManager()
                guard let item = models.availableModels.first(where: { $0.id == "omnivoice-base" }) else { return }
                try await models.install(item, onOutput: onLine)
            },
            remove: remove)
    }

    // MARK: Piper

    private static func piper() -> EngineStatus {
        let env = PiperEnvironmentManager.shared
        var components = [EngineComponent(
            id: "piper.runtime", kind: .runtime, title: L("Laufzeit (piper-tts)"), installed: env.isEnvironmentReady(),
            sizeBytes: size(of: env.directory, estimate: 250_000_000),
            install: { onLine in try await env.runSetup(onOutput: onLine) },
            remove: {
                // The runtime folder also holds the voices: keep them.
                let fm = FileManager.default
                for item in (try? fm.contentsOfDirectory(at: env.directory, includingPropertiesForKeys: nil)) ?? [] where item.lastPathComponent != "voices" {
                    try fm.removeItem(at: item)
                }
            },
            updateAvailable: isOutdated("piper_tts", venv: env.directory))]
        for voice in PiperVoiceCatalog.allVoices {
            let installed = env.isVoiceDownloaded(voice.id)
            components.append(EngineComponent(
                id: "piper.voice.\(voice.id)", kind: .voice, title: voice.displayName, installed: installed,
                sizeBytes: installed ? fileSize(env.onnxURL(for: voice.id)) + fileSize(env.onnxConfigURL(for: voice.id)) : piperEstimate(voice.id),
                install: { onLine in try await env.downloadVoice(voice) { fraction in onLine(String(format: "PROGRESS %.2f", fraction)) } },
                remove: { try removeIfPresent(env.onnxURL(for: voice.id)); try removeIfPresent(env.onnxConfigURL(for: voice.id)) }))
        }
        return EngineStatus(engine: .piper, version: pythonPackageVersion("piper_tts", venv: env.directory), components: components)
    }

    static func piperEstimate(_ id: String) -> Int64 {
        if id.contains("emotional") { return 77_000_000 }
        if id.hasSuffix("-high") { return 115_000_000 }
        if id.hasSuffix("-x_low") { return 28_000_000 }
        return 63_000_000
    }

    // MARK: Helpers

    /// runtime versions the app was tested with (Python package → minimum).
    /// Older installs keep working; their runtime component offers an update.
    static let minimumVersions: [String: String] = [
        "mlx_audio": "0.6.11", "ptts": "0.9.0", "piper_tts": "1.9.1", "pocket_tts": "4.0.1",
    ]

    /// True when the package in `venv` is installed and older than its minimum.
    static func isOutdated(_ package: String, venv: URL) -> Bool {
        guard let minimum = minimumVersions[package], let installed = pythonPackageVersion(package, venv: venv) else { return false }
        return compareVersions(installed, minimum) < 0
    }

    /// Numeric comparison of dotted versions ("0.5.9" < "0.6.11"); suffixes are ignored.
    static func compareVersions(_ a: String, _ b: String) -> Int {
        func parts(_ v: String) -> [Int] {
            v.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }

    /// Version of an installed Python package in a venv (`<name>-<version>.dist-info`).
    static func pythonPackageVersion(_ name: String, venv: URL) -> String? {
        let fm = FileManager.default
        let lib = venv.appendingPathComponent(".venv/lib")
        let normalized = name.lowercased().replacingOccurrences(of: "-", with: "_")
        for python in (try? fm.contentsOfDirectory(atPath: lib.path)) ?? [] {
            let site = lib.appendingPathComponent("\(python)/site-packages")
            for entry in (try? fm.contentsOfDirectory(atPath: site.path)) ?? [] where entry.hasSuffix(".dist-info") {
                let stem = String(entry.dropLast(".dist-info".count))
                guard let dash = stem.lastIndex(of: "-") else { continue }
                if stem[..<dash].lowercased().replacingOccurrences(of: "-", with: "_") == normalized {
                    return String(stem[stem.index(after: dash)...])
                }
            }
        }
        return nil
    }

    private static func size(of url: URL, estimate: Int64) -> Int64 {
        FileManager.default.fileExists(atPath: url.path) ? StorageReportService.directorySize(at: url) : estimate
    }

    private static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    static func removeIfPresent(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
