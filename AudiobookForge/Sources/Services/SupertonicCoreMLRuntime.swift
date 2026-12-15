import CoreML
import FluidAudio
import Foundation

/// Supertonic 3 on CoreML / the Neural Engine via FluidAudio (v5, user
/// approval 2026-12-15). Measured on an M5 Pro: 116–133x real time with one
/// worker (MLX: 68x), 181x with four, and the most battery-friendly path.
/// Runs in-process — no Python. Models live in the app's own folder
/// (models/supertonic-coreml), not in FluidAudio's default ~/.cache.
actor SupertonicCoreMLRuntime {
    static let shared = SupertonicCoreMLRuntime()

    /// Models folder, nonisolated so file checks need no actor hop.
    nonisolated let directory: URL
    private var idle: [Supertonic3Manager] = []
    private var styles: [String: Supertonic3VoiceStyle] = [:]

    init(root: URL = AppPaths.applicationSupportDirectory) {
        directory = root.appendingPathComponent("models/supertonic-coreml", isDirectory: true)
    }

    private nonisolated var installedMarker: URL { directory.appendingPathComponent("installed.json") }

    /// Models and all ten voice styles downloaded (written after a complete install).
    nonisolated var isInstalled: Bool { FileManager.default.fileExists(atPath: installedMarker.path) }

    nonisolated var installedBytes: Int64 {
        FileManager.default.fileExists(atPath: directory.path) ? StorageReportService.directorySize(at: directory) : 0
    }

    /// Downloads the four CoreML stages and the ten built-in voice styles.
    nonisolated func install(onOutput: @escaping @Sendable (String) -> Void) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        onOutput("STEP Lade Supertonic 3 (CoreML) …")
        try await Supertonic3ResourceDownloader.ensureModels(directory: directory) { progress in
            onOutput(String(format: "PROGRESS %.2f", progress.fractionCompleted))
        }
        for voice in Supertonic3Voice.allCases {
            onOutput("STEP Stimme \(voice.rawValue)")
            try await Supertonic3ResourceDownloader.downloadVoiceStyle(voice, directory: directory)
        }
        try Data("{\"version\":\"0.18.7\"}".utf8).write(to: installedMarker, options: .atomic)
        onOutput("DONE Supertonic 3 (CoreML) installiert.")
    }

    nonisolated func remove() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    /// Releases all loaded managers (frees the Neural Engine models).
    func unload() {
        idle.removeAll()
        styles.removeAll()
    }

    private func acquire() async throws -> Supertonic3Manager {
        if let manager = idle.popLast() { return manager }
        let manager = Supertonic3Manager(directory: directory, computeUnits: .cpuAndNeuralEngine)
        try await manager.initialize()
        return manager
    }

    private func release(_ manager: Supertonic3Manager) { idle.append(manager) }

    private func style(_ voice: String) async throws -> Supertonic3VoiceStyle {
        if let cached = styles[voice] { return cached }
        let resolved = Supertonic3Voice(rawValue: voice) ?? .default
        let style = try await Supertonic3ResourceDownloader.loadVoiceStyle(resolved, directory: directory)
        styles[voice] = style
        return style
    }

    /// One sentence → Float32 samples at 44.1 kHz. Each parallel chapter
    /// worker borrows its own manager from the pool (the manager is an actor
    /// and would otherwise serialize all workers).
    func synthesize(_ text: String, voice: String, language: String, steps: Int, speed: Double) async throws -> [Float] {
        let manager = try await acquire()
        let style = try await style(voice)
        do {
            let result = try await manager.synthesize(text: text, language: language, style: style,
                                                      totalSteps: steps, speed: Float(speed), silenceDuration: 0.05)
            release(manager)
            return Self.trimSilence(result.samples, sampleRate: Self.sampleRate)
        } catch {
            release(manager)
            throw error
        }
    }

    /// Drops leading/trailing near-silence from one synthesized chunk (same
    /// margin as `supertonic_bridge.py`). Supertonic pads every chunk with
    /// ~0.5 s in front and ~1 s at the end; without trimming, PausePlanner's
    /// inter-sentence pauses stack on top to >1.5 s mid-paragraph gaps.
    nonisolated static func trimSilence(
        _ samples: [Float],
        sampleRate: Int,
        thresholdDB: Float = -48.0,
        keepSeconds: Double = 0.08
    ) -> [Float] {
        guard !samples.isEmpty else { return samples }
        let threshold = powf(10, thresholdDB / 20)
        let window = max(1, Int(Double(sampleRate) * 0.02))
        var firstLoud: Int?
        var lastLoud: Int?
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + window)
            var peak: Float = 0
            for index in offset..<end {
                let amplitude = abs(samples[index])
                if amplitude > peak { peak = amplitude }
            }
            if peak > threshold {
                if firstLoud == nil { firstLoud = offset }
                lastLoud = end
            }
            offset = end
        }
        guard let first = firstLoud, let last = lastLoud else { return samples }
        let keep = Int(Double(sampleRate) * keepSeconds)
        let start = max(0, first - keep)
        let stop = min(samples.count, last + keep)
        var result = Array(samples[start..<stop])
        let fadeIn = min(Int(Double(sampleRate) * 0.010), result.count / 4)
        let fadeOut = min(Int(Double(sampleRate) * 0.015), result.count / 4)
        if start > 0 && fadeIn > 1 {
            for i in 0..<fadeIn {
                let t = Float(i) / Float(fadeIn - 1)
                result[i] *= 0.5 * (1 - cosf(.pi * t))
            }
        }
        if stop < samples.count && fadeOut > 1 {
            for i in 0..<fadeOut {
                let t = Float(i) / Float(fadeOut - 1)
                result[result.count - fadeOut + i] *= 0.5 * (1 + cosf(.pi * t))
            }
        }
        return result
    }

    static let sampleRate = Supertonic3Constants.sampleRate
}
