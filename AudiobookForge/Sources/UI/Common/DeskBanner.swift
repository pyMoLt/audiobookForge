import AppKit
import SwiftUI

/// The librarian's desk as a picture banner above the case (v5.1): the cat
/// with her glasses on a cushion, the window light, the reading lamp, and
/// the books that wait to be shelved lying on the desk to her left.
///
/// Art: `scripts/make_desk_banner.py` cuts the band out of the full
/// picture. Coordinates below are pixels of `desk_banner.jpg`, measured
/// from the top left.
enum DeskBannerArt {
    static let size = CGSize(width: 2000, height: 640)
    static var aspect: CGFloat { size.width / size.height }
    /// `desk_banner_tile.jpg`: the bookcase at the left edge; repeated to
    /// the left when the banner is wider than the picture.
    static let tileWidth: CGFloat = 307
    /// Where `desk_eyes_closed.png` covers the open eyes.
    static let eyes = CGRect(x: 1100, y: 128, width: 175, height: 62)
    /// Just above the cat's head (the z's and the heart rise from here).
    static let head = CGPoint(x: 1235, y: 40)
    /// The cat's face and body, for the pointer and the tooltip.
    static let cat = CGRect(x: 1040, y: 20, width: 560, height: 360)
    /// The window light where dust drifts.
    static let window = CGRect(x: 900, y: 10, width: 330, height: 300)
    /// Desk surface: books rest at this fraction of the height and stop
    /// before the cushion (fraction of the picture width).
    static let deskRest: CGFloat = 0.9
    static let deskEnd: CGFloat = 0.44
}

/// Banner geometry for one width; pure so tests can check it.
struct DeskBannerLayout: Equatable {
    static let minHeight: CGFloat = 170
    static let maxHeight: CGFloat = 250
    /// Width one pile of books takes on the desk, note included.
    static let pileWidth: CGFloat = 236
    static let pileSize = 5

    let width: CGFloat
    let height: CGFloat
    /// The picture's scale and left edge (negative when it is cut off on
    /// narrow windows: the cat at the right always stays in view).
    let scale: CGFloat
    let artX: CGFloat

    init(width: CGFloat) {
        self.width = max(1, width)
        height = min(Self.maxHeight, max(Self.minHeight, self.width / DeskBannerArt.aspect))
        scale = height / DeskBannerArt.size.height
        artX = self.width - DeskBannerArt.size.width * scale
    }

    /// A point of the picture in banner coordinates (top left origin).
    func point(_ art: CGPoint) -> CGPoint { CGPoint(x: artX + art.x * scale, y: art.y * scale) }
    func rect(_ art: CGRect) -> CGRect {
        CGRect(origin: point(art.origin), size: CGSize(width: art.width * scale, height: art.height * scale))
    }

    /// Free desk to the left of the cushion.
    var deskWidth: CGFloat { max(0, artX + DeskBannerArt.size.width * DeskBannerArt.deskEnd * scale) }
    var deskRestY: CGFloat { height * DeskBannerArt.deskRest }
    var pilesFit: Int { max(1, Int((deskWidth - 16) / Self.pileWidth)) }
    /// How many of `count` waiting books lie on the desk (the rest is
    /// counted on a slip).
    func visibleBooks(of count: Int) -> Int { min(count, pilesFit * Self.pileSize) }
}

// MARK: - Animated backdrop

/// The picture plus its few moving parts, all Core Animation at the
/// scene's one paced rate: dust in the window light, the cat's blink
/// (books wait) or sleep with rising z's (desk empty), and a heart when a
/// book gets shelved or she is petted. Still when `animated` is off
/// (battery saver, hidden window, reduced motion).
struct DeskBannerBackdrop: NSViewRepresentable {
    enum Mood: Equatable { case watching, sleeping }

    let mood: Mood
    /// Changes → one heart.
    let cheer: Int
    let animated: Bool

    func makeNSView(context: Context) -> DeskBannerBackdropView { DeskBannerBackdropView() }

    func updateNSView(_ view: DeskBannerBackdropView, context: Context) {
        view.update(mood: mood, cheer: cheer, animated: animated)
    }
}

final class DeskBannerBackdropView: NSView {
    private let art = CALayer()
    private var tiles: [CALayer] = []
    private let eyes = CALayer()
    private var dust: [CALayer] = []
    private var zees: [CATextLayer] = []
    private let heart = CATextLayer()
    private var state: (mood: DeskBannerBackdrop.Mood, animated: Bool)?
    private var lastCheer: Int?
    private var builtSize: CGSize = .zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        art.contents = PixelSceneSupport.image("desk_banner", ext: "jpg")
        art.contentsGravity = .resize
        art.minificationFilter = .trilinear
        layer?.addSublayer(art)
        eyes.contents = PixelSceneSupport.image("desk_eyes_closed")
        eyes.contentsGravity = .resize
        eyes.minificationFilter = .trilinear
        layer?.addSublayer(eyes)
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

    func update(mood: DeskBannerBackdrop.Mood, cheer: Int, animated: Bool) {
        defer { lastCheer = cheer }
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

    // Layer space has its origin at the bottom left; the art is measured
    // from the top left.
    private func place(_ layout: DeskBannerLayout, _ art: CGPoint) -> CGPoint {
        let p = layout.point(art)
        return CGPoint(x: p.x, y: layout.height - p.y)
    }

    private func rebuild(mood: DeskBannerBackdrop.Mood, animated: Bool) {
        // The picture fills the height; `layout` follows the real bounds
        // so a banner taller than its preferred size still lines up.
        let layout = DeskBannerLayout(width: bounds.width, height: bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        art.frame = CGRect(x: layout.artX, y: 0, width: DeskBannerArt.size.width * layout.scale, height: layout.height)
        // Widen with repeated bookcases on the left.
        let tileWidth = DeskBannerArt.tileWidth * layout.scale
        let needed = layout.artX > 0 ? Int((layout.artX / tileWidth).rounded(.up)) : 0
        while tiles.count < needed {
            let tile = CALayer()
            tile.contents = PixelSceneSupport.image("desk_banner_tile", ext: "jpg")
            tile.contentsGravity = .resize
            tile.minificationFilter = .trilinear
            layer?.insertSublayer(tile, below: art)
            tiles.append(tile)
        }
        for (index, tile) in tiles.enumerated() {
            tile.isHidden = index >= needed
            tile.frame = CGRect(x: layout.artX - tileWidth * CGFloat(index + 1), y: 0, width: tileWidth, height: layout.height)
        }

        let eyeRect = layout.rect(DeskBannerArt.eyes)
        eyes.frame = CGRect(x: eyeRect.minX, y: layout.height - eyeRect.maxY, width: eyeRect.width, height: eyeRect.height)
        eyes.removeAllAnimations()
        eyes.opacity = mood == .sleeping ? 1 : 0

        // Rising z's while she sleeps.
        let head = place(layout, DeskBannerArt.head)
        let zSize = max(12, 22 * layout.scale * 2.2)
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

        let moteSize = max(2, 5 * layout.scale)
        let light = layout.rect(DeskBannerArt.window)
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
        } else {
            eyes.add(blink(), forKey: "blink")
        }
        // Dust drifts slowly down and to the right through the light.
        let height = layout.height
        for (index, mote) in dust.enumerated() {
            let track = PixelSceneSupport.particleTrack(
                seed: 4100 + index, cycles: 6, life: 5...9, gap: 0.5...3, peak: 0.75,
                start: { random in
                    CGPoint(x: light.minX + light.width * random.range(0, 0.8),
                            y: height - (light.minY + light.height * random.range(0, 0.6)))
                },
                travel: { random in
                    CGVector(dx: light.width * random.range(0.1, 0.35), dy: -light.height * random.range(0.15, 0.4))
                })
            PixelSceneSupport.pace(track)
            mote.add(track, forKey: "drift")
        }
    }

    /// Open eyes with a blink every few seconds, now and then a double one.
    private func blink() -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        let closed = 0.16, period = 11.0
        let blinks = [3.2, 7.9, 7.9 + closed + 0.22]
        var times: [Double] = [0], values: [Float] = [0]
        for start in blinks {
            times += [start, start + closed]
            values += [1, 0]
        }
        times.append(period)
        values.append(0)
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: $0 / period) }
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
        // A glad blink with it; a sleeping cat opens her eyes for a moment.
        let sleeping = state?.mood == .sleeping
        let wink = CAKeyframeAnimation(keyPath: "opacity")
        wink.values = sleeping ? [0, 1] : [1, 0]
        wink.keyTimes = [0, 1]
        wink.calculationMode = .discrete
        wink.duration = sleeping ? 1.2 : 0.35
        PixelSceneSupport.pace(wink)
        eyes.add(wink, forKey: "wink")
    }
}

extension DeskBannerLayout {
    /// Layout for a banner whose height was settled elsewhere.
    init(width: CGFloat, height: CGFloat) {
        self.width = max(1, width)
        self.height = max(1, height)
        scale = self.height / DeskBannerArt.size.height
        artX = self.width - DeskBannerArt.size.width * scale
    }
}
