import Foundation

/// The app's own cache for the mlx-audio models (v5): ZONOS3-Mini,
/// Ming-3.0-tts, VoxCPM2, Reverb-TTS. Lives at models/mlx-hub (Hugging Face
/// cache layout), so the models can be listed with their size and removed
/// from "Engines & Downloads". Runs on the shared MLX bridge venv.
final class MLXModelStore: @unchecked Sendable {
    static let shared = MLXModelStore()

    let hubCache: URL
    private let bridge = BridgeEnvironmentManager.shared

    init(root: URL = AppPaths.applicationSupportDirectory) {
        hubCache = root.appendingPathComponent("models/mlx-hub", isDirectory: true)
    }

    /// Snapshot folders of a repo in the cache (newest last is irrelevant: one per pinned revision).
    private func snapshots(_ repo: String) -> [URL] {
        let dir = HFCacheJanitor.repoDirectory(repo, hubRoot: hubCache).appendingPathComponent("snapshots", isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    }

    /// The installed snapshot of a model (pinned revision if given), or nil.
    func modelDirectory(_ spec: MLXAudioSpec) -> URL? {
        let fm = FileManager.default
        let candidates = snapshots(spec.repo).filter { spec.revision == nil || $0.lastPathComponent == spec.revision }
        return candidates.first { dir in
            guard fm.fileExists(atPath: dir.appendingPathComponent("config.json").path) else { return false }
            let files = (try? fm.subpathsOfDirectory(atPath: dir.path)) ?? []
            return files.contains { $0.hasSuffix(".safetensors") }
        }
    }

    func isInstalled(_ spec: MLXAudioSpec) -> Bool { modelDirectory(spec) != nil }

    func isReady(_ spec: MLXAudioSpec) -> Bool { bridge.isEnvironmentReady() && isInstalled(spec) }

    /// On-disk size of a model (resolved through the cache's symlinks).
    func installedBytes(_ spec: MLXAudioSpec) -> Int64 {
        HFCacheJanitor.resolvedSize(of: HFCacheJanitor.repoDirectory(spec.repo, hubRoot: hubCache))
    }

    /// Environment for every process using these models: the app's cache,
    /// the Hugging Face sign-in, offline once installed.
    func processEnvironment(offline: Bool = true) -> [String: String] {
        var env = HuggingFaceAccount.processEnvironment()
        env["HF_HUB_CACHE"] = hubCache.path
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

    func bridgeScriptURL() throws -> URL { try bundled("mlxaudio_bridge", "py") }

    func install(_ spec: MLXAudioSpec, onOutput: @escaping @Sendable (String) -> Void) async throws {
        if !bridge.isEnvironmentReady() { try await bridge.runSetup(onOutput: onOutput) }
        try FileManager.default.createDirectory(at: hubCache, withIntermediateDirectories: true)
        let script = try bundled("setup_hf_snapshot", "py")
        var arguments = ["-I", script.path, "--repo", spec.repo]
        if let revision = spec.revision { arguments += ["--revision", revision] }
        let gated = LockedBox(false)
        let lastError = LockedBox<String?>(nil)
        let status = try await ScriptRunner.run(executable: bridge.pythonExecutableURL, arguments: arguments,
                                                environment: processEnvironment(offline: false)) { line in
            if line.hasPrefix("ERROR GATED") { gated.withLock { $0 = true } }
            if line.hasPrefix("ERROR ") { lastError.withLock { $0 = String(line.dropFirst(6)) } }
            onOutput(line)
        }
        if gated.withLock({ $0 }) { throw PhononEnvironmentManager.InstallError.termsRequired(spec.repo) }
        guard status == 0, isInstalled(spec) else {
            throw PhononEnvironmentManager.InstallError.failed(lastError.withLock { $0 } ?? "Download von \(spec.repo) fehlgeschlagen (Code \(status)).")
        }
    }

    func remove(_ spec: MLXAudioSpec) throws {
        _ = try HFCacheJanitor.removeRepo(spec.repo, hubRoot: hubCache)
    }
}
