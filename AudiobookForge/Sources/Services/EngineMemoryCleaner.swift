import Foundation

/// Releases in-process neural/CoreML TTS runtimes so unified memory and Neural
/// Engine buffers are returned cleanly between synthesis phases and queued books.
enum EngineMemoryCleaner {
    static func releaseInProcessEngines() async {
        await SupertonicCoreMLRuntime.shared.unload()
        await PhononNeuralEngine.shared.unloadAll()
    }
}
