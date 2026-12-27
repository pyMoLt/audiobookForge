import AppKit
import SwiftUI

/// The librarian's desk as a pixel-art banner above the case (drawn
/// from code — `PixelKit.libraryRoom()` and `PixelKit.catSprite`): the cat
/// with her round glasses on a cushion, the window light, the reading lamp,
/// and the books that wait to be shelved lying on the desk to her left.
///
/// Coordinates are pixels of the art: a 320×104 band of the 320×180 room
/// (rows 44…147), measured from the top left.
enum DeskBannerArt {
    static let size = CGSize(width: 320, height: 98)
    /// The band's first row in the room (compact vertical crop around the cat & desk).
    static let top = 45
    static var aspect: CGFloat { size.width / size.height }
    /// The bookcase at the left edge; repeated to the left when the banner
    /// is wider than the art.
    static let tileWidth: CGFloat = 68
    /// The cat sprite's frame.
    static let cat = CGRect(x: CGFloat(PixelKit.catOrigin.x), y: CGFloat(PixelKit.catOrigin.y - top),
                            width: CGFloat(26 * PixelKit.Kitty.scale), height: CGFloat(29 * PixelKit.Kitty.scale + 1))
    /// Just above the cat's head (the z's and the heart rise from here).
    static let head = CGPoint(x: cat.minX + 33, y: cat.minY + 4)
    /// The window light where dust drifts.
    static let window = CGRect(x: 152, y: 0, width: 58, height: 52)
    /// Desk surface: books rest at this fraction of the height and stop
    /// before the cushion (fraction of the art width).
    static let deskRest: CGFloat = 0.96
    static let deskEnd: CGFloat = 0.46

    /// The band of the room, drawn once per pixel detail (high: twice the
    /// pixels for the same frame).
    @MainActor static var roomImage: CGImage? { roomImage(for: .low) }
    @MainActor static var tileImage: CGImage? { tileImage(for: .low) }

    @MainActor private static var rooms: [PixelDetail: CGImage] = [:]
    @MainActor static func roomImage(for detail: PixelDetail) -> CGImage? {
        if let image = rooms[detail] { return image }
        let room = PixelKit.libraryRoom(detail: detail)
        let k = room.w / PixelKit.W
        let band = PixelKit.Layer(Int(size.width) * k, Int(size.height) * k)
        for y in 0..<band.h { for x in 0..<band.w { band[x, y] = room[x, y + top * k] } }
        let image = PixelKit.cgImage(band, scale: 1)
        rooms[detail] = image
        return image
    }

    @MainActor static func tileImage(for detail: PixelDetail) -> CGImage? {
        guard let room = roomImage(for: detail) else { return nil }
        let k = CGFloat(room.width) / size.width
        return room.cropping(to: CGRect(x: 0, y: 0, width: tileWidth * k, height: size.height * k))
    }
}

/// Banner geometry for one width; pure so tests can check it.
struct DeskBannerLayout: Equatable {
    /// Compact, discreet art scales so the banner sits calmly above the bookcase
    /// (~122 pt tall on desktop windows, ~98 pt narrow) while staying crisp.
    static let scales: [CGFloat] = [1.0, 1.25]
    /// Width one pile of books takes on the desk, note & quick-shelve arrow included (art pixels).
    static let pileArtWidth: CGFloat = 148
    /// Fewer, bigger books: three to a pile.
    static let pileSize = 3

    let width: CGFloat
    let height: CGFloat
    /// The art's scale and left edge (negative when it is cut off on
    /// narrow windows: the cat at the right always stays in view).
    let scale: CGFloat
    let artX: CGFloat

    init(width: CGFloat) {
        self.width = max(1, width)
        scale = self.width >= DeskBannerArt.size.width * Self.scales[1] ? Self.scales[1] : Self.scales[0]
        height = DeskBannerArt.size.height * scale
        artX = self.width - DeskBannerArt.size.width * scale
    }

    /// A point of the art in banner coordinates (top left origin).
    func point(_ art: CGPoint) -> CGPoint { CGPoint(x: artX + art.x * scale, y: art.y * scale) }
    func rect(_ art: CGRect) -> CGRect {
        CGRect(origin: point(art.origin), size: CGSize(width: art.width * scale, height: art.height * scale))
    }

    /// Free desk to the left of the cushion.
    var deskWidth: CGFloat { max(0, artX + DeskBannerArt.size.width * DeskBannerArt.deskEnd * scale) }
    var deskRestY: CGFloat { height * DeskBannerArt.deskRest }
    var pileWidth: CGFloat { Self.pileArtWidth * scale }
    var pilesFit: Int { max(1, Int((deskWidth - 8 * scale) / pileWidth)) }
    /// How many of `count` waiting books lie on the desk (the rest is
    /// counted on a slip).
    func visibleBooks(of count: Int) -> Int { min(count, pilesFit * Self.pileSize) }
}

// MARK: - Animated backdrop

/// The art plus its moving parts, all Core Animation at the scenes' one
/// paced rate (no per-frame app work): the cat breathes, blinks, looks at
/// the books, flicks an ear and swishes her tail (sleeps with rising z's
/// when nothing waits); dust drifts in the window light; a heart when a
/// book gets shelved or she is petted. Still when `animated` is off
/// (battery saver, hidden window, reduced motion).
struct DeskBannerBackdrop: NSViewRepresentable {
    enum Mood: Equatable { case watching, sleeping }

    let mood: Mood
    /// Changes → one heart.
    let cheer: Int
    let animated: Bool
    /// Settings → Appearance → Pixel-Detail.
    var detail: PixelDetail = .low

    func makeNSView(context: Context) -> DeskBannerBackdropView { DeskBannerBackdropView() }

    func updateNSView(_ view: DeskBannerBackdropView, context: Context) {
        view.update(mood: mood, cheer: cheer, animated: animated, detail: detail)
    }
}

/// The cat's poses, drawn once from code.
@MainActor
enum DeskCatPoses {
    enum Pose: Int, CaseIterable { case open, breathe, half, closed, look, ear, tailRight, tailLeft }

    static var images: [Pose: CGImage] { images(for: .low) }

    private static var cache: [PixelDetail: [Pose: CGImage]] = [:]
    static func images(for detail: PixelDetail) -> [Pose: CGImage] {
        if let done = cache[detail] { return done }
        var out: [Pose: CGImage] = [:]
        for pose in Pose.allCases {
            var p = PixelKit.CatPose()
            switch pose {
            case .open: break
            case .breathe: p.breath = 1
            case .half: p.eyes = 0.45
            case .closed: p.eyes = 0
            case .look: p.look = -1
            case .ear: p.earTwitch = 1
            case .tailRight: p.tail = 1
            case .tailLeft: p.tail = -1
            }
            out[pose] = PixelKit.cgImage(PixelKit.catSprite(p, detail: detail), scale: 1)
        }
        cache[detail] = out
        return out
    }

    /// A 12-second routine for a watching cat, as (time, pose) steps.
    static let watching: [(Double, Pose)] = [
        (0, .open), (1.5, .breathe), (3.0, .half), (3.08, .closed), (3.2, .half), (3.28, .open),
        (4.5, .breathe), (5.4, .look), (6.0, .breathe), (6.9, .look), (7.6, .open), (8.4, .ear), (8.7, .open),
        (9.0, .breathe), (9.6, .tailRight), (10.0, .tailLeft), (10.4, .tailRight), (10.8, .open),
        (11.2, .half), (11.3, .closed), (11.42, .half), (11.5, .open),
    ]
    /// Sleeping: eyes shut, slow breaths.
    static let sleeping: [(Double, Pose)] = [(0, .closed), (2, .closed)]
}

final class DeskBannerBackdropView: NSView {
    private let art = CALayer()
    private var tiles: [CALayer] = []
    private let cat = CALayer()
    private var dust: [CALayer] = []
    private var zees: [CATextLayer] = []
    private let heart = CATextLayer()
    private var state: (mood: DeskBannerBackdrop.Mood, animated: Bool)?
    private var lastCheer: Int?
    private var builtSize: CGSize = .zero
    private var detail: PixelDetail = .low
    private var poses: [DeskCatPoses.Pose: CGImage] { DeskCatPoses.images(for: detail) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        for l in [art, cat] {
            l.contentsGravity = .resize
            l.magnificationFilter = .nearest
            layer?.addSublayer(l)
        }
        art.contents = DeskBannerArt.roomImage
        cat.contents = DeskCatPoses.images[.open]
        for index in 0..<10 {
            let mote = CALayer()
            mote.backgroundColor = NSColor(red: 1, green: 0.95, blue: 0.78, alpha: 1).cgColor
            mote.opacity = 0
            mote.setValue(index, forKey: "index")
            dust.append(mote)
            layer?.addSublayer(mote)
        }
        for _ in 0..<3 {
            let z = Self.textLayer("z", color: NSColor(red: 0.98, green: 0.96, blue: 0.9, alpha: 1))
            zees.append(z)
            layer?.addSublayer(z)
        }
        heart.string = "♥"
        heart.foregroundColor = NSColor(red: 0.93, green: 0.3, blue: 0.36, alpha: 1).cgColor
        heart.alignmentMode = .center
        heart.opacity = 0
        layer?.addSublayer(heart)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func textLayer(_ text: String, color: NSColor) -> CATextLayer {
        let layer = CATextLayer()
        layer.string = text
        layer.foregroundColor = color.cgColor
        layer.alignmentMode = .center
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 1
        layer.shadowOffset = CGSize(width: 0, height: -1)
        layer.opacity = 0
        return layer
    }

    /// Decorative only: clicks and drops go to the SwiftUI views on top.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard bounds.size != builtSize, bounds.width > 0, bounds.height > 0 else { return }
        builtSize = bounds.size
        let previous = state
        state = nil
        if let previous { update(mood: previous.mood, cheer: lastCheer ?? 0, animated: previous.animated) }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for text in zees + [heart] { text.contentsScale = scale }
    }

    func update(mood: DeskBannerBackdrop.Mood, cheer: Int, animated: Bool, detail: PixelDetail? = nil) {
        defer { lastCheer = cheer }
        if let detail, detail != self.detail {
            self.detail = detail
            art.contents = DeskBannerArt.roomImage(for: detail)
            for tile in tiles { tile.contents = DeskBannerArt.tileImage(for: detail) }
            state = nil
        }
        let cheered = lastCheer.map { $0 != cheer } ?? false
        if let state, state.mood == mood, state.animated == animated {
            if cheered, animated { popHeart() }
            return
        }
        state = (mood, animated)
        guard bounds.width > 0 else { return }
        rebuild(mood: mood, animated: animated)
        if cheered, animated { popHeart() }
    }

    private func rebuild(mood: DeskBannerBackdrop.Mood, animated: Bool) {
        // The art fills the height; `layout` follows the real bounds so a
        // banner taller than its preferred size still lines up.
        let s = bounds.height / DeskBannerArt.size.height
        let artX = bounds.width - DeskBannerArt.size.width * s
        let height = bounds.height
        // Layer space has its origin at the bottom left; the art is
        // measured from the top left.
        func frame(_ r: CGRect) -> CGRect { CGRect(x: artX + r.minX * s, y: height - r.maxY * s, width: r.width * s, height: r.height * s) }
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: artX + p.x * s, y: height - p.y * s) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        art.frame = CGRect(x: artX, y: 0, width: DeskBannerArt.size.width * s, height: height)
        // Widen with repeated bookcases on the left.
        let tileWidth = DeskBannerArt.tileWidth * s
        let needed = artX > 0 ? Int((artX / tileWidth).rounded(.up)) : 0
        while tiles.count < needed {
            let tile = CALayer()
            tile.contents = DeskBannerArt.tileImage(for: detail)
            tile.contentsGravity = .resize
            tile.magnificationFilter = .nearest
            layer?.insertSublayer(tile, below: art)
            tiles.append(tile)
        }
        for (index, tile) in tiles.enumerated() {
            tile.isHidden = index >= needed
            tile.frame = CGRect(x: artX - tileWidth * CGFloat(index + 1), y: 0, width: tileWidth, height: height)
        }

        cat.frame = frame(DeskBannerArt.cat)
        cat.removeAllAnimations()
        cat.contents = poses[mood == .sleeping ? .closed : .open]

        // Rising z's while she sleeps.
        let head = point(DeskBannerArt.head)
        let zSize = max(12, 9 * s)
        for (index, z) in zees.enumerated() {
            z.removeAllAnimations()
            z.fontSize = zSize * (0.7 + 0.2 * CGFloat(index))
            z.bounds = CGRect(x: 0, y: 0, width: z.fontSize * 1.2, height: z.fontSize * 1.3)
            z.position = CGPoint(x: head.x + 8, y: head.y)
            z.opacity = 0
        }
        heart.fontSize = zSize * 1.1
        heart.bounds = CGRect(x: 0, y: 0, width: heart.fontSize * 1.3, height: heart.fontSize * 1.3)
        heart.position = CGPoint(x: head.x - 20, y: head.y)
        heart.removeAllAnimations()
        heart.opacity = 0

        let moteSize = max(2, 2 * s) // one coarse pixel
        let light = DeskBannerArt.window
        for mote in dust {
            mote.removeAllAnimations()
            mote.bounds = CGRect(x: 0, y: 0, width: moteSize, height: moteSize)
            mote.opacity = 0
        }

        guard animated else {
            if mood == .sleeping, let z = zees.last {
                // One quiet z on the still picture.
                z.position = CGPoint(x: head.x + 18, y: head.y + zSize * 0.4)
                z.opacity = 0.85
            }
            return
        }

        if mood == .sleeping {
            for (index, z) in zees.enumerated() {
                z.add(zAnimation(from: CGPoint(x: head.x + 8, y: head.y), lift: zSize * 2.4, offset: Double(index) * 1.4), forKey: "rise")
            }
        }
        cat.add(routine(mood == .sleeping ? DeskCatPoses.sleeping : DeskCatPoses.watching, period: mood == .sleeping ? 4 : 12), forKey: "routine")
        // Dust drifts slowly down and to the right through the light.
        for (index, mote) in dust.enumerated() {
            let track = PixelSceneSupport.particleTrack(
                seed: 4100 + index, cycles: 6, life: 5...9, gap: 0.5...3, peak: 0.75,
                start: { random in
                    point(CGPoint(x: light.minX + light.width * random.range(0, 0.8), y: light.minY + light.height * random.range(0, 0.6)))
                },
                travel: { random in
                    CGVector(dx: light.width * s * random.range(0.1, 0.35), dy: -light.height * s * random.range(0.15, 0.4))
                })
            PixelSceneSupport.pace(track)
            mote.add(track, forKey: "drift")
        }
    }

    /// The cat's poses as discrete frames on her layer's contents.
    private func routine(_ steps: [(Double, DeskCatPoses.Pose)], period: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = (steps.map(\.1) + [steps[0].1]).compactMap { poses[$0] }
        animation.keyTimes = (steps.map(\.0) + [period]).map { NSNumber(value: $0 / period) }
        animation.calculationMode = .discrete
        animation.duration = period
        animation.repeatCount = .infinity
        animation.beginTime = PixelSceneSupport.epoch
        animation.isRemovedOnCompletion = false
        PixelSceneSupport.pace(animation)
        return animation
    }

    private func zAnimation(from start: CGPoint, lift: CGFloat, offset: Double) -> CAAnimationGroup {
        let duration = 4.2
        let position = CAKeyframeAnimation(keyPath: "position")
        position.values = [start, CGPoint(x: start.x + lift * 0.35, y: start.y + lift * 0.5), CGPoint(x: start.x + lift * 0.55, y: start.y + lift)]
            .map { NSValue(point: $0) }
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 0.95, 0.9, 0]
        opacity.keyTimes = [0, 0.2, 0.7, 1]
        let group = CAAnimationGroup()
        group.animations = [position, opacity]
        group.duration = duration
        group.repeatCount = .infinity
        group.beginTime = PixelSceneSupport.epoch + offset
        group.isRemovedOnCompletion = false
        PixelSceneSupport.pace(group)
        return group
    }

    private func popHeart() {
        let start = heart.position
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: start)
        position.toValue = NSValue(point: CGPoint(x: start.x, y: start.y + heart.fontSize * 1.6))
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 1, 1, 0]
        opacity.keyTimes = [0, 0.15, 0.6, 1]
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.4, 1.15, 1, 1]
        scale.keyTimes = [0, 0.2, 0.35, 1]
        let group = CAAnimationGroup()
        group.animations = [position, opacity, scale]
        group.duration = 1.3
        PixelSceneSupport.pace(group)
        heart.add(group, forKey: "pop")
        // A happy squint with it; a sleeping cat opens her eyes for a moment.
        let sleeping = state?.mood == .sleeping
        let wink = CAKeyframeAnimation(keyPath: "contents")
        wink.values = [poses[sleeping ? .open : .closed], poses[sleeping ? .open : .half]].compactMap { $0 }
        wink.keyTimes = [0, 0.7]
        wink.calculationMode = .discrete
        wink.duration = sleeping ? 1.2 : 0.5
        PixelSceneSupport.pace(wink)
        cat.add(wink, forKey: "wink")
    }
}
