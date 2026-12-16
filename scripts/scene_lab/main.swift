import Foundation

// Scene lab: renders the app's code-drawn scenes to PNG/GIF for review.
//   swiftc -O AudiobookForge/Sources/UI/Player/Procedural/*.swift scripts/scene_lab/*.swift -o /tmp/scene_lab
//   /tmp/scene_lab <out-dir> --scenes [name…]     ambient scenes (still + clip with every event)
//   /tmp/scene_lab <out-dir> --cat                the library room with the cat, poses, loop
//   /tmp/scene_lab <out-dir> --detail [name…] [--clips]   every scene at pixel detail low and high
//   /tmp/scene_lab <out-dir> --catfine            the library room with the cat at both levels

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let args = CommandLine.arguments

if args.contains("--scenes") {
    let wanted = Set(args.drop(while: { $0 != "--scenes" }).dropFirst())
    for scene in PixelKit.allScenes where wanted.isEmpty || wanted.contains(scene.name) {
        let start = Date()
        PixelKit.renderScene(scene, to: out)
        print(String(format: "%@: %.2f s", scene.name, Date().timeIntervalSince(start)))
    }
}

if args.contains("--cat") {
    let room = PixelKit.libraryRoom()
    func frame(_ pose: PixelKit.CatPose) -> PixelKit.Layer {
        let l = room.copy()
        l.over(PixelKit.drawCat(pose))
        return l
    }
    PixelKit.savePNG(frame(PixelKit.CatPose()), scale: 4, to: out.appendingPathComponent("cat_library_x4.png"))
    var frames: [PixelKit.Layer] = []
    for f in 0..<36 {
        var pose = PixelKit.CatPose()
        pose.breath = f % 18 < 9 ? 0 : 1
        if f == 9 || f == 11 { pose.eyes = 0.45 } else if f == 10 { pose.eyes = 0 }
        if f >= 24 && f <= 26 { pose.earTwitch = 1 }
        if f >= 14 && f <= 21 { pose.look = -1 }
        pose.tail = f % 12 < 6 ? 0 : 1
        frames.append(frame(pose))
    }
    PixelKit.saveGIF(frames, scale: 3, delay: 1.0 / 12, to: out.appendingPathComponent("cat_library_loop.gif"))
}

if args.contains("--detail") {
    // Every scene at both pixel-detail levels, through the app's renderer.
    let wanted = Set(args.drop(while: { $0 != "--detail" }).dropFirst())
    for scene in PixelKit.allScenes where wanted.isEmpty || wanted.contains(scene.name) {
        for detail in PixelDetail.allCases {
            let r = PixelKit.SceneRenderer(scene: scene, detail: detail)
            let f = r.frame(t: 0.4, event: nil)
            PixelKit.savePNG(f, scale: 1280 / f.w, to: out.appendingPathComponent("\(scene.name)_\(detail.rawValue).png"))
            if args.contains("--clips") {
                var frames: [PixelKit.Layer] = []
                var windows: [(Int, Double, Double)] = []
                var t = 2.0
                for (i, e) in scene.events.enumerated() { windows.append((i, t, e.duration)); t += e.duration + 1 }
                for k in 0..<Int(t * 10) {
                    let time = Double(k) / 10
                    let active = windows.first { time >= $0.1 && time < $0.1 + $0.2 }.map { (index: $0.0, p: (time - $0.1) / $0.2) }
                    frames.append(r.frame(t: time, event: active))
                }
                PixelKit.saveGIF(frames, scale: 640 / f.w, delay: 0.1, to: out.appendingPathComponent("\(scene.name)_\(detail.rawValue).gif"))
            }
        }
    }
}

if args.contains("--catfine") {
    // The librarian's room with the cat, at both pixel-detail levels.
    for detail in PixelDetail.allCases {
        let room = PixelKit.libraryRoom(detail: detail)
        let k = room.w / PixelKit.W
        room.over(PixelKit.catSprite(PixelKit.CatPose(), detail: detail), dx: PixelKit.catOrigin.x * k, dy: PixelKit.catOrigin.y * k)
        PixelKit.savePNG(room, scale: 1280 / room.w, to: out.appendingPathComponent("library_\(detail.rawValue).png"))
    }
}
