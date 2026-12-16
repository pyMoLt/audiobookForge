import SwiftUI
import AppKit
import QuartzCore
import ImageIO

/// Pixel-art ambient scenes. Since v5.2 every scene is drawn from code
/// (`PixelKit`, Sources/UI/Player/Procedural) — no image assets.
///
/// Two views:
/// - `PixelSceneView` — the scene itself, opaque, behind the whole UI.
/// - `PixelSceneGlow` — what falls onto the UI (firelight, drops on the
///   glass, lightning, fireflies, neon), above it, never hit-testable;
///   Core Animation only (render server, no per-frame app work).
enum PixelSceneSupport {
    /// One shared start time so scene and overlay animations stay in step
    /// even though they live in different views.
    static let epoch = CACurrentMediaTime()

    nonisolated(unsafe) private static let cache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.countLimit = 64
        return c
    }()

    static func image(_ name: String, ext: String = "png") -> CGImage? {
        let key = "\(name).\(ext)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let url = Bundle.main.url(forResource: name, withExtension: ext),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    /// Asset prefix per scene (Resources/Scenes/scene_<prefix>_*).
    static func assetName(_ scene: AmbientSound) -> String { scene.rawValue }

    /// Deterministic random numbers: the same scene always looks the same.
    struct Random {
        var state: UInt64
        init(_ seed: Int) { state = UInt64(truncatingIfNeeded: seed &* 2_654_435_761 &+ 0x9E37_79B9) | 1 }
        mutating func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state % 1_000_000) / 1_000_000
        }
        mutating func range(_ lower: Double, _ upper: Double) -> Double { lower + (upper - lower) * next() }
    }

    /// Caps every animation under `root` to one shared frame rate (energy,
    /// 2026-12-16). Without a range Core Animation drives the display at
    /// its full refresh (120 Hz on ProMotion) for as long as an endless
    /// animation runs, and the window server recomposites the glass above
    /// the scene every frame. One rate for the whole scene matters: mixed
    /// rates (10 + 15 + 20 fps) make the display run at a common multiple.
    static func pace(_ root: CALayer) {
        var stack = [root]
        while let layer = stack.popLast() {
            stack.append(contentsOf: layer.sublayers ?? [])
            for key in layer.animationKeys() ?? [] {
                guard let animation = layer.animation(forKey: key)?.copy() as? CAAnimation else { continue }
                pace(animation)
                layer.add(animation, forKey: key)
            }
        }
    }

    /// Sets `animation`'s frame-rate range to `frameRate(for:)`.
    static func pace(_ animation: CAAnimation) {
        let rate = frameRate(for: animation)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }

    /// Explicit frame rate for one animation (overrides `frameRate(for:)`).
    static let frameRateKey = "abfFrameRate"

    /// One particle of a fixed pool, replacing `CAEmitterLayer` (energy,
    /// 2026-12-16): an emitter is simulated in every display frame and
    /// can't be paced — six fire sparks cost ~17 % WindowServer CPU. Each
    /// pooled layer instead runs one long keyframe track through `cycles`
    /// lives: it appears at a random start, travels and fades, then waits
    /// invisible (and moves to its next start) for a random gap.
    static func particleTrack(seed: Int, cycles: Int, life: ClosedRange<Double>, gap: ClosedRange<Double>,
                              peak: Float, end: Float = 0,
                              start: (inout Random) -> CGPoint, travel: (inout Random) -> CGVector) -> CAAnimationGroup {
        var random = Random(seed)
        var times: [Double] = [], points: [NSValue] = [], opacities: [Float] = []
        var t = 0.0
        let first = start(&random)
        var from = first
        for cycle in 0..<cycles {
            let lifetime = random.range(life.lowerBound, life.upperBound)
            let wait = random.range(gap.lowerBound, gap.upperBound)
            let move = travel(&random)
            let to = CGPoint(x: from.x + move.dx, y: from.y + move.dy)
            let next = cycle == cycles - 1 ? first : start(&random)
            times += [t, t + lifetime, t + lifetime + 0.01, t + lifetime + wait]
            points += [from, to, to, next].map { NSValue(point: $0) }
            opacities += [peak, end, 0, 0]
            t += lifetime + wait
            from = next
        }
        let keyTimes = times.map { NSNumber(value: $0 / t) }
        let position = CAKeyframeAnimation(keyPath: "position")
        position.values = points
        position.keyTimes = keyTimes
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = opacities
        opacity.keyTimes = keyTimes
        let group = CAAnimationGroup()
        group.animations = [position, opacity]
        group.duration = t
        group.repeatCount = .infinity
        group.beginTime = epoch - random.range(0, t)
        group.isRemovedOnCompletion = false
        return group
    }

    /// The scene's one display rate: pixel sprites step at 8–10 fps, and
    /// flicker, sparks and drops read fine at 15.
    static let sceneFrameRate: Float = 15

    /// `frameRateKey` when set, else `sceneFrameRate`.
    static func frameRate(for animation: CAAnimation) -> Float {
        (animation.value(forKey: frameRateKey) as? Float) ?? sceneFrameRate
    }

    /// Irregular flicker of `opacity` between `low` and `high`; seamless loop.
    static func flicker(duration: CFTimeInterval, low: Float, high: Float, seed: Int, steps: Int = 14) -> CAKeyframeAnimation {
        var random = Random(seed)
        var values: [Float] = (0..<steps).map { _ in low + (high - low) * Float(random.next()) }
        values.append(values[0])
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = values
        animation.keyTimes = (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.beginTime = epoch
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// Mostly `rest`, with short random `blip` moments — neon dropouts,
    /// windows switching off, glints catching light.
    static func blips(duration: CFTimeInterval, rest: Float, blip: Float, count: Int, length: Double, seed: Int,
                      discrete: Bool = true) -> CAKeyframeAnimation {
        var random = Random(seed)
        var times: [Double] = [0], values: [Float] = [rest]
        let starts = (0..<count).map { _ in random.range(0.02, 0.92) }.sorted()
        var last = 0.0
        for start in starts where start > last + length / duration + 0.01 {
            let end = min(0.99, start + length / duration * random.range(0.5, 1.5))
            times += [start, end]; values += [blip, rest]
            last = end
        }
        times.append(1); values.append(rest)
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.calculationMode = discrete ? .discrete : .linear
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.beginTime = epoch + random.range(0, duration)
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// Sleep timer: over the last ten minutes before `end` the layer fades
    /// to a glow (the fire burns down). Runs in the render server.
    static func applyBurnDown(to layer: CALayer, end: Date?, from opacity: Float) {
        layer.removeAnimation(forKey: "burnDown")
        guard let end else { return }
        let remaining = end.timeIntervalSinceNow
        guard remaining > 0 else { layer.opacity = 0.08; return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = 0.08
        fade.beginTime = CACurrentMediaTime() + max(0, remaining - 600)
        fade.duration = min(600, remaining)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        layer.add(fade, forKey: "burnDown")
    }

    /// Lightning: a double flash, then afterglow.
    static func lightningFlash() -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [0, 1, 0.2, 0.85, 0.3, 0]
        animation.keyTimes = [0, 0.05, 0.14, 0.22, 0.45, 1]
        animation.duration = 1.1
        animation.isRemovedOnCompletion = true
        return animation
    }

    /// One white pixel; tinted per particle.
    static let pixel: CGImage? = {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        return context?.makeImage()
    }()
}

// MARK: - Scene (behind the UI)

struct PixelSceneView: NSViewRepresentable {
    let scene: AmbientSound
    let intensity: Double
    let animated: Bool
    /// How far the content area's centre sits right of the window centre
    /// (half the sidebar width): the scene's focus goes there, not under
    /// the sidebar.
    var contentOffsetX: CGFloat = 0
    var lastFlash: Date? = nil
    var burnDownEnd: Date? = nil
    /// Coarse (default) or fine pixel art.
    var detail: PixelDetail = .low

    func makeNSView(context: Context) -> PixelSceneNSView { PixelSceneNSView() }

    func updateNSView(_ view: PixelSceneNSView, context: Context) {
        view.configure(scene: scene, intensity: intensity, animated: animated, contentOffsetX: contentOffsetX, lastFlash: lastFlash, detail: detail)
        view.setBurnDown(burnDownEnd)
    }
}

/// Plays a code-drawn scene (v5.2, `PixelKit`): the still background is
/// drawn once; while `animated`, a display link at the scenes' one rate
/// (15 Hz) paints the moving parts into a 160×90 frame (well under a
/// millisecond) and hands it to Core Animation, which scales it up without
/// smoothing. Now and then — every 5–10 minutes, at random — one of the
/// scene's rare events plays (a mouse, a whale, an airship …).
final class PixelSceneNSView: NSView {
    private let canvas = CALayer()
    /// The still picture.
    private let base = CALayer()
    /// Full frames with everything that moves; its opacity follows the
    /// intensity slider (fainter motion over the identical still).
    private let film = CALayer()
    /// Lightning that comes with the storm's thunder.
    private let flashLayer = CALayer()
    private var scene: (any PixelKit.AmbientScene)?
    private var sound: AmbientSound?
    private var detail: PixelDetail = .low
    private var renderer: PixelKit.SceneRenderer?
    private var animated = false
    private var canvasSize = CGSize(width: PixelKit.SW, height: PixelKit.SH)
    /// Point of the image that stays visible when the window crops it.
    private var focus = CGPoint(x: 0.5, y: 0.5)
    private var contentOffsetX: CGFloat = 0
    private var lastFlash: Date?
    private var link: CADisplayLink?
    private var clock: CFTimeInterval = 0
    private var lastTick: CFTimeInterval?
    private var nextEvent: CFTimeInterval = 0
    private var event: (index: Int, start: CFTimeInterval)?
    private var lastEventIndex: Int?

    /// Where each scene's subject is (kept in view when the window crops).
    private static let focusPoints: [String: CGPoint] = [
        "fire": CGPoint(x: 0.5, y: 0.6), "rain": CGPoint(x: 0.5, y: 0.6), "storm": CGPoint(x: 0.6, y: 0.5),
        "forest": CGPoint(x: 0.52, y: 0.55), "water": CGPoint(x: 0.5, y: 0.55), "ocean": CGPoint(x: 0.5, y: 0.45),
        "cyberpunk": CGPoint(x: 0.5, y: 0.45), "train": CGPoint(x: 0.5, y: 0.4),
    ]

    /// Seconds between rare events: random 5–10 min; `scene.eventInterval`
    /// (user default, seconds) overrides it for testing.
    nonisolated static func eventInterval(defaults: UserDefaults = .standard, random: Double = Double.random(in: 0...1)) -> Double {
        let override = defaults.double(forKey: "scene.eventInterval")
        return override > 0 ? override : 300 + random * 300
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        canvas.anchorPoint = .zero
        canvas.masksToBounds = true
        for l in [base, film] {
            l.anchorPoint = .zero
            l.magnificationFilter = .nearest
            l.contentsGravity = .resize
            canvas.addSublayer(l)
        }
        flashLayer.anchorPoint = .zero
        flashLayer.backgroundColor = NSColor(red: 0.85, green: 0.9, blue: 1, alpha: 1).cgColor
        flashLayer.opacity = 0
        canvas.addSublayer(flashLayer)
        layer?.addSublayer(canvas)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(scene sound: AmbientSound, intensity: Double, animated: Bool, contentOffsetX: CGFloat, lastFlash: Date?, detail: PixelDetail = .low) {
        if sound != self.sound || detail != self.detail { build(sound, detail: detail) }
        if animated != self.animated {
            self.animated = animated
            animated ? startLink() : stopLink()
        }
        if self.contentOffsetX != contentOffsetX {
            self.contentOffsetX = contentOffsetX
            // glide along with the sidebar (not on the first layout)
            slideNextLayout = canvas.bounds.width > 0
            needsLayout = true
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        film.opacity = Float(0.35 + 0.65 * intensity)
        CATransaction.commit()
        if lastFlash != self.lastFlash {
            let isNew = self.lastFlash != nil || (lastFlash.map { Date().timeIntervalSince($0) < 2 } ?? false)
            self.lastFlash = lastFlash
            if isNew, lastFlash != nil, animated { flashLayer.add(PixelSceneSupport.lightningFlash(), forKey: "flash") }
        }
    }

    private var burnDownEnd: Date?

    func setBurnDown(_ end: Date?) {
        guard end != burnDownEnd else { return }
        burnDownEnd = end
        PixelSceneSupport.applyBurnDown(to: film, end: end, from: film.opacity)
    }

    private var slideNextLayout = false

    override func layout() {
        super.layout()
        CATransaction.begin()
        if slideNextLayout {
            CATransaction.setAnimationDuration(0.35)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        slideNextLayout = false
        // Fill the window; zoom a little further if that's what it takes to
        // put the focus in the middle of the content area (right of the
        // sidebar) instead of the middle of the window.
        let scale = max(bounds.width / canvasSize.width, bounds.height / canvasSize.height,
                        (bounds.width + 2 * contentOffsetX) / canvasSize.width)
        let scaled = CGSize(width: canvasSize.width * scale, height: canvasSize.height * scale)
        let targetX = bounds.width / 2 + contentOffsetX
        let x = min(0, max(bounds.width - scaled.width, targetX - scaled.width * focus.x))
        let y = min(0, max(bounds.height - scaled.height, bounds.height / 2 - scaled.height * (1 - focus.y)))
        canvas.bounds = CGRect(origin: .zero, size: canvasSize)
        canvas.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        canvas.position = CGPoint(x: x, y: y)
        CATransaction.commit()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [base, film, flashLayer] { l.frame = CGRect(origin: .zero, size: canvasSize) }
        CATransaction.commit()
    }

    private func build(_ sound: AmbientSound, detail: PixelDetail) {
        self.sound = sound
        self.detail = detail
        scene = PixelKit.scene(named: sound.rawValue)
        focus = Self.focusPoints[sound.rawValue] ?? CGPoint(x: 0.5, y: 0.5)
        event = nil
        guard let scene else { return }
        let renderer = PixelKit.SceneRenderer(scene: scene, detail: detail)
        self.renderer = renderer
        canvasSize = CGSize(width: renderer.width, height: renderer.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base.contents = PixelKit.cgImage(renderer.still, scale: 1)
        CATransaction.commit()
        render() // a still frame with the moving parts at rest
        needsLayout = true
    }

    private func startLink() {
        guard link == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        let rate = PixelSceneSupport.sceneFrameRate
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTick = nil
        if nextEvent <= clock { nextEvent = clock + Self.eventInterval() }
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        event = nil // an event in progress ends with the motion
        render()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopLink() } else if animated { startLink() }
    }

    @objc private func tick(_ link: CADisplayLink) {
        // Scene time only runs while animating (no jumps after a pause).
        if let lastTick { clock += min(0.25, link.timestamp - lastTick) }
        lastTick = link.timestamp
        if let scene {
            if let current = event, clock - current.start >= scene.events[current.index].duration {
                event = nil
                nextEvent = clock + Self.eventInterval()
            }
            if event == nil, clock >= nextEvent, !scene.events.isEmpty {
                var index = Int.random(in: 0..<scene.events.count)
                if scene.events.count > 1, index == lastEventIndex { index = (index + 1) % scene.events.count }
                lastEventIndex = index
                event = (index, clock)
            }
        }
        render()
    }

    /// Paints one frame for the scene clock (and the event, if one plays).
    private func render() {
        guard let scene, let renderer else { return }
        let playing = event.map { (index: $0.index, p: min(1, (clock - $0.start) / scene.events[$0.index].duration)) }
        let frame = renderer.frame(t: animated ? clock : 0.4, event: playing)
        let image = PixelKit.cgImage(frame, scale: 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        film.contents = image
        CATransaction.commit()
    }

    /// For tests and previews: play event `index` now.
    func playEvent(_ index: Int) {
        guard let scene, scene.events.indices.contains(index) else { return }
        event = (index, clock)
    }
}

// MARK: - Glow (above the UI)

struct PixelSceneGlow: NSViewRepresentable {
    let scene: AmbientSound
    let intensity: Double
    let animated: Bool
    var lastFlash: Date? = nil
    var burnDownEnd: Date? = nil

    func makeNSView(context: Context) -> PixelSceneGlowNSView { PixelSceneGlowNSView() }

    func updateNSView(_ view: PixelSceneGlowNSView, context: Context) {
        view.configure(scene: scene, intensity: intensity, animated: animated, lastFlash: lastFlash)
        view.setBurnDown(burnDownEnd)
    }
}

final class PixelSceneGlowNSView: NSView {
    private let root = CALayer()
    private var built: (scene: AmbientSound, animated: Bool)?
    private var flashLayer: CALayer?
    private var lastFlash: Date?
    private var intensity: Double = 0.6
    /// Screen points per canvas pixel (keeps sprites the scene's size).
    private var artScale: CGFloat { max(2, bounds.height / 180) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(root)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var burnDownEnd: Date?

    func setBurnDown(_ end: Date?) {
        guard end != burnDownEnd else { return }
        burnDownEnd = end
        PixelSceneSupport.applyBurnDown(to: root, end: end, from: root.opacity)
    }

    func configure(scene: AmbientSound, intensity: Double, animated: Bool, lastFlash: Date?) {
        self.intensity = intensity
        if built?.scene != scene || built?.animated != animated {
            built = (scene, animated)
            rebuild()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.opacity = Float(0.4 + 0.6 * intensity)
        CATransaction.commit()
        if lastFlash != self.lastFlash {
            let isNew = self.lastFlash != nil || (lastFlash.map { Date().timeIntervalSince($0) < 2 } ?? false)
            self.lastFlash = lastFlash
            if isNew, animated { flashLayer?.add(PixelSceneSupport.lightningFlash(), forKey: "flash") }
        }
    }

    override func layout() {
        super.layout()
        // Sprite sizes and emitter areas depend on the window size.
        if root.frame != bounds { rebuild() }
    }

    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        root.frame = bounds
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        flashLayer = nil
        guard let (scene, animated) = built, bounds.width > 0 else { return }
        switch scene {
        case .fire: addFirelight(animated: animated)
        case .rain: addDrops(animated: animated, rate: 0.5)
        case .storm:
            addDrops(animated: animated, rate: 0.9)
            addFlash()
        case .forest: if animated { addFireflies() }
        case .cyberpunk: addNeonSpill(animated: animated)
        case .train: if animated { addPassingLamps() }
        case .ocean, .water: break
        }
        if animated { PixelSceneSupport.pace(root) }
    }

    private func radial(_ colours: [CGColor], centre: CGPoint, reach: CGPoint) -> CAGradientLayer {
        let glow = CAGradientLayer()
        glow.type = .radial
        glow.frame = bounds
        glow.startPoint = centre
        glow.endPoint = reach
        glow.colors = colours
        glow.compositingFilter = CIFilter(name: "CIAdditionCompositing")
        return glow
    }

    private func addFirelight(animated: Bool) {
        let glow = radial([
            CGColor(red: 1.0, green: 0.50, blue: 0.18, alpha: 0.22),
            CGColor(red: 0.9, green: 0.32, blue: 0.10, alpha: 0.10),
            CGColor(red: 0.6, green: 0.18, blue: 0.05, alpha: 0),
        ], centre: CGPoint(x: 0.5, y: 0), reach: CGPoint(x: 1.15, y: 1.05))
        glow.locations = [0, 0.45, 1]
        if animated { glow.add(PixelSceneSupport.flicker(duration: 3.1, low: 0.55, high: 1.0, seed: 1), forKey: "flicker") }
        root.addSublayer(glow)
    }

    /// Raindrops landing on the "glass" in front of the UI and slowly
    /// running down before they fade.
    private func addDrops(animated: Bool, rate: Float) {
        guard animated, let image = PixelKit.overlaySprite(.drop) else { return }
        // As many as the old emitter kept alive: rate per megapixel and
        // second × ~9 s life (pooled, see particleTrack).
        let alive = Double(rate) * Double(bounds.width * bounds.height) / 1_000_000 * 9
        let count = min(24, max(3, Int(alive.rounded(.up))))
        let size = CGSize(width: CGFloat(image.width) * artScale * 0.6, height: CGFloat(image.height) * artScale * 0.6)
        let area = bounds
        for index in 0..<count {
            let drop = CALayer()
            drop.contents = image
            drop.magnificationFilter = .nearest
            drop.bounds = CGRect(origin: .zero, size: size)
            drop.opacity = 0
            drop.add(PixelSceneSupport.particleTrack(
                seed: 900 + index, cycles: 5, life: 6...12, gap: 0.5...6, peak: 1, end: 0.1,
                start: { random in CGPoint(x: area.minX + area.width * random.next(), y: area.minY + area.height * random.next()) },
                travel: { random in CGVector(dx: 0, dy: -random.range(8, 60)) }), forKey: "run")
            root.addSublayer(drop)
        }
    }

    private func addFlash() {
        let flash = CALayer()
        flash.frame = bounds
        flash.backgroundColor = CGColor(red: 0.8, green: 0.86, blue: 1, alpha: 0.28)
        flash.compositingFilter = CIFilter(name: "CIAdditionCompositing")
        flash.opacity = 0
        root.addSublayer(flash)
        flashLayer = flash
    }

    /// A handful of fireflies that wander out of the jungle over the UI.
    private func addFireflies() {
        var random = PixelSceneSupport.Random(77)
        for index in 0..<5 {
            let fly = CALayer()
            fly.contents = PixelKit.overlaySprite(.firefly)
            fly.magnificationFilter = .nearest
            fly.bounds = CGRect(x: 0, y: 0, width: 3 * artScale, height: 3 * artScale)
            let move = CAKeyframeAnimation(keyPath: "position")
            move.values = (0..<5).map { _ in NSValue(point: NSPoint(x: random.range(0, bounds.width), y: random.range(0, bounds.height * 0.7))) }
            move.calculationMode = .cubicPaced
            move.duration = 30 + Double(index) * 6
            move.autoreverses = true
            move.repeatCount = .infinity
            move.isRemovedOnCompletion = false
            fly.add(move, forKey: "move")
            fly.opacity = 0
            fly.add(PixelSceneSupport.blips(duration: 5 + Double(index), rest: 0, blip: 0.9, count: 2, length: 1.1,
                                            seed: 600 + index, discrete: false), forKey: "glow")
            root.addSublayer(fly)
        }
    }

    private func addNeonSpill(animated: Bool) {
        let magenta = radial([CGColor(red: 0.85, green: 0.25, blue: 0.75, alpha: 0.12), CGColor(red: 0.5, green: 0.1, blue: 0.5, alpha: 0)],
                             centre: CGPoint(x: 0.12, y: 0.35), reach: CGPoint(x: 0.75, y: 1.1))
        let cyan = radial([CGColor(red: 0.2, green: 0.75, blue: 0.95, alpha: 0.10), CGColor(red: 0.1, green: 0.4, blue: 0.6, alpha: 0)],
                          centre: CGPoint(x: 0.92, y: 0.55), reach: CGPoint(x: 0.3, y: 1.2))
        if animated {
            // In step with the left sign group's dropouts (same seed/timing).
            magenta.add(PixelSceneSupport.blips(duration: 7.3, rest: 1, blip: 0.35, count: 3, length: 0.12, seed: 400), forKey: "dropout")
        }
        root.addSublayer(magenta)
        root.addSublayer(cyan)
    }

    /// Lamps along the track sweep a warm band of light across the
    /// compartment (and the UI) now and then.
    private func addPassingLamps() {
        let band = CAGradientLayer()
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.colors = [CGColor(red: 1, green: 0.75, blue: 0.45, alpha: 0), CGColor(red: 1, green: 0.75, blue: 0.45, alpha: 0.16),
                       CGColor(red: 1, green: 0.75, blue: 0.45, alpha: 0)]
        band.compositingFilter = CIFilter(name: "CIAdditionCompositing")
        band.bounds = CGRect(x: 0, y: 0, width: bounds.width * 0.35, height: bounds.height)
        let sweep = CAKeyframeAnimation(keyPath: "position.x")
        sweep.values = [bounds.width * 1.2, -bounds.width * 0.2, -bounds.width * 0.2]
        sweep.keyTimes = [0, 0.09, 1]
        sweep.duration = 13
        sweep.repeatCount = .infinity
        sweep.isRemovedOnCompletion = false
        band.position = CGPoint(x: -bounds.width, y: bounds.midY)
        band.add(sweep, forKey: "sweep")
        root.addSublayer(band)
    }
}
