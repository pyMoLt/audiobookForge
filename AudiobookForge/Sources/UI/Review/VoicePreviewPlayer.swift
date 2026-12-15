import Foundation
import AVFoundation

/// Plays short voice previews entirely from memory (plan 8.3): synthesis
/// and caching live in `VoicePreviewService` (NSCache of PCM buffers), and
/// this player feeds the buffer straight into AVAudioEngine — no preview
/// files, instant replay from the cache.
@MainActor
final class VoicePreviewPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isGenerating = false
    @Published var isPlaying = false
    @Published var errorMessage: String?

    /// The voice of the last requested preview (nil after stop) — the
    /// gallery uses it for its play/stop button state.
    private(set) var currentVoiceID: VoiceID?

    private var task: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?
    private var filePlayer: AVAudioPlayer?
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var engineRunning = false

    private let service: VoicePreviewService

    init(service: VoicePreviewService = .shared) {
        self.service = service
        super.init()
    }

    /// Play/stop toggle for a gallery row: re-clicking the busy voice
    /// stops it, clicking another voice switches immediately.
    func toggle(text: String, engineID: TTSEngineID, voice: String, speed: Double, settings: AppSettings) {
        let requested = VoiceID(engine: engineID, voice: voice)
        if currentVoiceID == requested, isPlaying || isGenerating {
            stop()
            return
        }
        preview(text: text, engineID: engineID, voice: voice, speed: speed, settings: settings)
    }

    func preview(text: String, engineID: TTSEngineID, voice: String, speed: Double, settings: AppSettings) {
        task?.cancel()
        finishTask?.cancel()
        errorMessage = nil
        isGenerating = true
        stopPlayback()
        currentVoiceID = VoiceID(engine: engineID, voice: voice)

        // v4/v5: play the bundled sample directly through Apple's native
        // AVAudioPlayer (clean CoreAudio decoding/SRC, instant playback).
        if let sampleURL = VoiceSampleLibrary.url(for: VoiceID(engine: engineID, voice: voice), text: text),
           let player = try? AVAudioPlayer(contentsOf: sampleURL) {
            isGenerating = false
            player.delegate = self
            player.prepareToPlay()
            filePlayer = player
            player.play()
            isPlaying = true
            return
        }

        let sampleText = Self.buildSampleText(
            from: text,
            maxSentences: max(1, settings.voicePreviewSentenceCount),
            maxCharacters: max(40, settings.voicePreviewMaxCharacters)
        )
        guard !sampleText.isEmpty else {
            isGenerating = false
            errorMessage = "Kein Text für eine Vorschau gefunden."
            return
        }

        let request = VoicePreviewService.Request(
            voiceID: VoiceID(engine: engineID, voice: voice),
            speed: speed,
            text: sampleText,
            expression: settings.expression(for: engineID) ?? 0
        )
        task = Task {
            do {
                let preview = try await service.buffer(for: request, settings: settings)
                guard !Task.isCancelled else { return }
                self.isGenerating = false
                self.play(preview.buffer)
            } catch is CancellationError {
                // Re-clicked: the new preview owns the UI state.
            } catch {
                self.isGenerating = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.filePlayer, ObjectIdentifier(current) == finishedID else { return }
            self.isPlaying = false
            self.filePlayer = nil
        }
    }

    private func play(_ buffer: AVAudioPCMBuffer) {
        finishTask?.cancel()
        do {
            if !engineRunning {
                engine.attach(playerNode)
                engineRunning = true
            }
            engine.connect(playerNode, to: engine.mainMixerNode, format: buffer.format)
            if !engine.isRunning {
                try engine.start()
            }
            playerNode.scheduleBuffer(buffer, at: nil, options: .interrupts)
            playerNode.play()
            isPlaying = true

            // Reset the button when the clip ends.
            let duration = Double(buffer.frameLength) / buffer.format.sampleRate
            finishTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000) + 200_000_000)
                guard let self, !Task.isCancelled else { return }
                self.isPlaying = false
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stop() {
        task?.cancel()
        finishTask?.cancel()
        stopPlayback()
        isPlaying = false
        isGenerating = false
        currentVoiceID = nil
    }

    /// Selects up to `maxSentences` whole sentences within `maxCharacters`
    /// without ever slicing a word in half.
    nonisolated static func buildSampleText(from text: String, maxSentences: Int, maxCharacters: Int) -> String {
        let sentences = SentenceSplitter.split(text).prefix(max(1, maxSentences))
        var chosen: [String] = []
        var length = 0
        for sentence in sentences {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let extra = chosen.isEmpty ? trimmed.count : trimmed.count + 1
            if !chosen.isEmpty && length + extra > maxCharacters { break }
            chosen.append(trimmed)
            length += extra
        }
        let joined = chosen.joined(separator: " ")
        guard joined.count > maxCharacters else { return joined }
        let prefix = joined.prefix(maxCharacters)
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
            return String(prefix[..<lastSpace])
        }
        return String(prefix)
    }

    private func stopPlayback() {
        if let filePlayer {
            filePlayer.delegate = nil
            filePlayer.stop()
            self.filePlayer = nil
        }
        if playerNode.isPlaying {
            playerNode.stop()
        }
        if engine.isRunning {
            engine.stop()
            engine.reset()
        }
    }
}
