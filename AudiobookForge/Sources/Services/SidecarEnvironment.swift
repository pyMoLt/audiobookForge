import Foundation

/// A separate Python venv for one v5 engine whose runtime must not share the
/// MLX venv (v5): Kitten TTS 2 (kittenml, ONNX Runtime) and kikiri-de
/// (PyTorch/MPS + mideki). Venv under bridge_<profile>, models under
/// models/<profile> (Hugging Face cache layout, plus AudioSeal for kikiri),
/// so everything can be listed and removed from the app.
final class SidecarEnvironment: @unchecked Sendable {
    enum Profile: String, Sendable {
        case kitten, kikiri

        /// Python module whose presence marks a working venv.
        var module: String { self == .kitten ? "kittenml" : "kikiri_de" }
        var bridgeScript: String { self == .kitten ? "kitten_bridge" : "kikiri_bridge" }
        /// Languages the model can be installed for.
        var languages: [String] { self == .kitten ? ["de", "en", "fr", "es", "it"] : ["de"] }
    }

    static let kitten = SidecarEnvironment(profile: .kitten)
    static let kikiri = SidecarEnvironment(profile: .kikiri)

    let profile: Profile
    let directory: URL
    let modelsDirectory: URL

    init(profile: Profile, root: URL = AppPaths.applicationSupportDirectory) {
        self.profile = profile
        directory = root.appendingPathComponent("bridge_\(profile.rawValue)", isDirectory: true)
        modelsDirectory = root.appendingPathComponent("models/\(profile.rawValue)", isDirectory: true)
    }

    var pythonExecutableURL: URL { directory.appendingPathComponent(".venv/bin/python") }
    var hubCache: URL { modelsDirectory.appendingPathComponent("hub", isDirectory: true) }
    private var installedMarker: URL { modelsDirectory.appendingPathComponent("installed.json") }

    func isEnvironmentReady() -> Bool {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: pythonExecutableURL.path) else { return false }
        let lib = directory.appendingPathComponent(".venv/lib")
        let versions = (try? fm.contentsOfDirectory(atPath: lib.path)) ?? []
        return versions.contains { fm.fileExists(atPath: lib.appendingPathComponent("\($0)/site-packages/\(profile.module)").path) }
    }

    /// Languages whose model and voices were downloaded (recorded after a successful install).
    var installedLanguages: [String] {
        guard let data = try? Data(contentsOf: installedMarker),
              let languages = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return languages
    }

    func isModelReady(_ language: String) -> Bool { installedLanguages.contains(language) }

    func isReady(language: String) -> Bool { isEnvironmentReady() && isModelReady(language) }

    /// Environment for every process: the app's caches, the HF sign-in, offline once installed.
    func processEnvironment(offline: Bool = true) -> [String: String] {
        var env = HuggingFaceAccount.processEnvironment()
        env["HF_HUB_CACHE"] = hubCache.path
        env["AUDIOSEAL_CACHE_DIR"] = modelsDirectory.appendingPathComponent("audioseal", isDirectory: true).path
        if offline { env["HF_HUB_OFFLINE"] = "1" }
        return env
    }

    private func bundled(_ name: String, _ ext: String) throws -> URL {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Bridge")
            ?? Bundle.main.url(forResource: name, withExtension: ext) else {
            throw BridgeEnvironmentError.resourcesMissing
        }
        return url
    }

    func bridgeScriptURL() throws -> URL { try bundled(profile.bridgeScript, "py") }

    func setupEnvironment(onOutput: @escaping @Sendable (String) -> Void) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = try bundled("setup_sidecar_env", "sh")
        let status = try await ScriptRunner.run(executable: URL(fileURLWithPath: "/bin/bash"),
                                                arguments: [script.path, directory.path, profile.rawValue], onLine: onOutput)
        guard status == 0, isEnvironmentReady() else { throw BridgeEnvironmentError.setupFailed(exitCode: status) }
    }

    /// Downloads the model and voices for `language` (online once; offline afterwards).
    func installModel(_ language: String, onOutput: @escaping @Sendable (String) -> Void) async throws {
        if !isEnvironmentReady() { try await setupEnvironment(onOutput: onOutput) }
        try FileManager.default.createDirectory(at: hubCache, withIntermediateDirectories: true)
        let script = try bridgeScriptURL()
        let arguments = profile == .kitten ? ["-I", script.path, "--install", language] : ["-I", script.path, "--install"]
        let lastError = LockedBox<String?>(nil)
        let status = try await ScriptRunner.run(executable: pythonExecutableURL, arguments: arguments,
                                                environment: processEnvironment(offline: false)) { line in
            if line.hasPrefix("ERROR ") { lastError.withLock { $0 = String(line.dropFirst(6)) } }
            onOutput(line)
        }
        guard status == 0 else {
            throw PhononEnvironmentManager.InstallError.failed(lastError.withLock { $0 } ?? "Download fehlgeschlagen (Code \(status)).")
        }
        let languages = Array(Set(installedLanguages + [language])).sorted()
        try JSONEncoder().encode(languages).write(to: installedMarker, options: .atomic)
    }

    /// Removes one language (Kitten) or the whole model (kikiri). The Kitten
    /// model files are shared by all languages: they go with the last one.
    func removeModel(_ language: String) throws {
        let remaining = installedLanguages.filter { $0 != language }
        if remaining.isEmpty {
            if FileManager.default.fileExists(atPath: modelsDirectory.path) { try FileManager.default.removeItem(at: modelsDirectory) }
        } else {
            try JSONEncoder().encode(remaining).write(to: installedMarker, options: .atomic)
        }
    }

    var modelBytes: Int64 {
        FileManager.default.fileExists(atPath: modelsDirectory.path) ? StorageReportService.directorySize(at: modelsDirectory) : 0
    }
}
