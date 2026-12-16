import Foundation

extension PixelKit {
    // MARK: - Rendering stills and clips

    static func renderScene(_ scene: AmbientScene, to dir: URL, fps: Double = 10, idle: Double = 3, gap: Double = 1.5, stillScale: Int = 8, gifScale: Int = 4) {
        let bg = scene.background()
        let still = bg.copy()
        scene.animate(still, t: 0.4, event: nil)
        savePNG(still, scale: max(1, stillScale / scene.nativeScale), to: dir.appendingPathComponent("\(scene.name).png"))

        // clip: idle, then every event once with a pause in between
        var windows: [(Int, Double, Double)] = []
        var t = idle
        for (i, e) in scene.events.enumerated() { windows.append((i, t, e.duration)); t += e.duration + gap }
        let total = t
        var frames: [Layer] = []
        for f in 0..<Int(total * fps) {
            let time = Double(f) / fps
            let frame = bg.copy()
            let active = windows.first { time >= $0.1 && time < $0.1 + $0.2 }.map { (index: $0.0, p: (time - $0.1) / $0.2) }
            scene.animate(frame, t: time, event: active)
            frames.append(frame)
        }
        saveGIF(frames, scale: max(1, gifScale / scene.nativeScale), delay: 1 / fps, to: dir.appendingPathComponent("\(scene.name).gif"))
    }

}
