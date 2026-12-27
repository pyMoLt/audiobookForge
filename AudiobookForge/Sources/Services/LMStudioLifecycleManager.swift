import Foundation

/// Controls the lifecycle of the local LM Studio server via the `lms` CLI
/// so it can optionally start before AI/Vision passes and unload models / stop
/// to free unified memory before TTS synthesis.
enum LMStudioLifecycleManager {
    static var cliURL: URL? {
        let homeCLI = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".lmstudio/bin/lms").path
        let candidates = [
            homeCLI,
            "/opt/homebrew/bin/lms",
            "/usr/local/bin/lms",
        ]
        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    static var isCLIAvailable: Bool { cliURL != nil }

    /// Starts the LM Studio server via `lms server start`.
    static func startServer(timeout: TimeInterval = 45) async -> Bool {
        guard let cli = cliURL else { return false }
        guard let result = try? await ProcessRunner.run(executable: cli, arguments: ["server", "start"]) else {
            return false
        }
        return result.terminationStatus == 0
    }

    /// Unloads all loaded models (`lms unload --all`) and stops the LM Studio server
    /// (`lms server stop`), freeing unified memory before TTS synthesis.
    static func stopServer(timeout: TimeInterval = 15) async -> Bool {
        guard let cli = cliURL else { return false }
        let unloadResult = try? await ProcessRunner.run(executable: cli, arguments: ["unload", "--all"])
        let stopResult = try? await ProcessRunner.run(executable: cli, arguments: ["server", "stop"])
        return stopResult?.terminationStatus == 0 || unloadResult?.terminationStatus == 0
    }
}
