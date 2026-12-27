import SwiftUI

/// Pixel-art Star Wars-inspired trench run shown during LLM phases
/// (`describingImages` and `summarizing`) in `ProcessingView`: a pixel
/// X-fighter flies along illuminated trench sectors toward a pixel space
/// station as calls complete. Drawn 100 % from code (no image assets) and
/// completely static (0 % CPU) when paused, in Low Power Mode, or with
/// Reduce Motion enabled.
struct TrenchRunTimeline: View {
    let stage: PipelineStage
    let fraction: Double
    let stepsDone: Int
    let stepsTotal: Int
    let isRunning: Bool

    @Environment(\.flowAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(SettingsStore.self) private var settingsStore

    @State private var laserProgress: CGFloat? = nil
    @State private var hitFlash: Bool = false

    private var animateMotion: Bool {
        isRunning
            && !systemReduceMotion
            && settingsStore.settings.motionMode == .system
            && !PowerMonitor.shared.systemLowPower
    }

    private var clampedFraction: Double {
        min(max(fraction, 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if animateMotion {
                    TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                        let tick = Int(timeline.date.timeIntervalSinceReferenceDate * 4)
                        canvas(tick: tick)
                    }
                } else {
                    canvas(tick: 0)
                }
            }
            .frame(height: 78)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onTapGesture { fireLaser() }
            .help(L("Anklicken, um einen Pixel-Laser abzufeuern"))

            HStack(spacing: 8) {
                Text(captionText)
                    .flowFont(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer()
                Text(L("Klick zum Feuern"))
                    .flowFont(.caption2)
                    .foregroundStyle(.quaternary)
            }
        }
    }

    private var captionText: String {
        let phaseLabel = stage == .describingImages ? L("Bildpass-Anflug") : L("KI-Grabenanflug")
        if stepsTotal > 0 {
            return String(format: L("%@ · Sektor %d/%d"), phaseLabel, min(stepsDone, stepsTotal), stepsTotal)
        }
        return String(format: L("%@ · Zielerfassung …"), phaseLabel)
    }

    private func canvas(tick: Int) -> some View {
        let accentColor = accent.color
        let frac = clampedFraction
        let total = max(stepsTotal, 10)
        let done = stepsTotal > 0 ? stepsDone : Int((frac * Double(total)).rounded(.down))
        let laser = laserProgress
        let flash = hitFlash
        let flicker = animateMotion && (tick % 2 == 1)

        return Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let px: CGFloat = 3

            // 1. Deep-space pixel sky
            ctx.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.04, green: 0.06, blue: 0.12),
                        Color(red: 0.07, green: 0.09, blue: 0.16),
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: h)
                )
            )

            // 2. Deterministic pixel starfield
            let starCount = max(18, Int(w / 24))
            for i in 0..<starCount {
                let sx = CGFloat((i * 73 + 19) % max(Int(w - 60), 1))
                let sy = CGFloat((i * 37 + 11) % max(Int(h - 28), 1))
                let bright = (i % 5 == 0) ? 0.85 : 0.42
                let starSize: CGFloat = (i % 7 == 0) ? 2 : 1.5
                ctx.fill(
                    Path(CGRect(x: sx, y: sy, width: starSize, height: starSize)),
                    with: .color(Color.white.opacity(bright))
                )
            }

            // 3. Pixel trench floor & perspective wall panels along bottom
            let trenchTop = h - 22
            ctx.fill(
                Path(CGRect(x: 0, y: trenchTop, width: w, height: 22)),
                with: .color(Color(red: 0.12, green: 0.14, blue: 0.19))
            )
            ctx.fill(
                Path(CGRect(x: 0, y: trenchTop, width: w, height: 2)),
                with: .color(Color(white: 0.32))
            )
            // Trench sector dividers along the progress track
            let trackLeft: CGFloat = 14
            let stationCenterX = w - 38
            let trackRight = max(trackLeft + 40, stationCenterX - 30)
            let trackWidth = trackRight - trackLeft
            let segSpacing: CGFloat = total > 40 ? 1 : 2
            let segWidth = max(2, (trackWidth - segSpacing * CGFloat(max(total - 1, 0))) / CGFloat(total))

            for idx in 0..<total {
                let sx = trackLeft + CGFloat(idx) * (segWidth + segSpacing)
                let color: Color
                if idx < done {
                    color = accentColor.opacity(0.92)
                } else if idx == done && isRunning {
                    color = accentColor.opacity(flicker ? 0.65 : 0.42)
                } else {
                    color = Color.white.opacity(0.14)
                }
                ctx.fill(
                    Path(CGRect(x: sx, y: trenchTop + 7, width: segWidth, height: 8)),
                    with: .color(color)
                )
            }

            // 4. Pixel battle station ("Death Star") on the right
            drawPixelStation(
                in: &ctx,
                center: CGPoint(x: stationCenterX, y: h * 0.44),
                pixel: px,
                flash: flash
            )

            // 5. Pixel X-Fighter positioned along approach progress
            let fighterMinX: CGFloat = 28
            let fighterMaxX = max(fighterMinX + 20, stationCenterX - 48)
            let fighterX = fighterMinX + (fighterMaxX - fighterMinX) * CGFloat(frac)
            let bobY: CGFloat = animateMotion ? (flicker ? -1.5 : 1.5) : 0
            let fighterY = h * 0.43 + bobY

            // Subtle engine contrail behind fighter
            if frac > 0.02 {
                let trailRect = CGRect(x: trackLeft, y: fighterY - 1, width: max(0, fighterX - trackLeft - 14), height: 2)
                ctx.fill(
                    Path(trailRect),
                    with: .linearGradient(
                        Gradient(colors: [accentColor.opacity(0.0), accentColor.opacity(0.45)]),
                        startPoint: CGPoint(x: trailRect.minX, y: trailRect.midY),
                        endPoint: CGPoint(x: trailRect.maxX, y: trailRect.midY)
                    )
                )
            }

            // Laser bolt when user clicks
            if let lp = laser {
                let startX = fighterX + 18
                let endX = stationCenterX - 18
                let boltX = startX + (endX - startX) * lp
                let boltW: CGFloat = 14
                ctx.fill(
                    Path(CGRect(x: boltX, y: fighterY - 5, width: boltW, height: 2)),
                    with: .color(Color(red: 1.0, green: 0.28, blue: 0.22))
                )
                ctx.fill(
                    Path(CGRect(x: boltX, y: fighterY + 3, width: boltW, height: 2)),
                    with: .color(Color(red: 1.0, green: 0.28, blue: 0.22))
                )
            }

            drawPixelXFighter(
                in: &ctx,
                center: CGPoint(x: fighterX, y: fighterY),
                pixel: px,
                thrusterBright: flicker
            )
        }
    }

    private func drawPixelXFighter(in ctx: inout GraphicsContext, center: CGPoint, pixel: CGFloat, thrusterBright: Bool) {
        // 13×9 pixel sprite facing right
        // w = hull white, g = wing gray, r = red squadron stripe, c = dark cockpit, o/y = thruster glow
        let rows: [String] = [
            "..rrgg.......",
            "...ggg.......",
            ".o.wwwg......",
            "oywwwwccwww..",
            ".ywwwwwwwwwww",
            "oywwwwccwww..",
            ".o.wwwg......",
            "...ggg.......",
            "..rrgg.......",
        ]
        let originX = center.x - CGFloat(rows[0].count) * pixel / 2
        let originY = center.y - CGFloat(rows.count) * pixel / 2

        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                let color: Color?
                switch ch {
                case "w": color = Color(white: 0.94)
                case "g": color = Color(white: 0.66)
                case "r": color = Color(red: 0.88, green: 0.22, blue: 0.22)
                case "c": color = Color(red: 0.18, green: 0.28, blue: 0.42)
                case "o": color = thrusterBright ? Color(red: 1.0, green: 0.62, blue: 0.16) : Color(red: 0.95, green: 0.42, blue: 0.12)
                case "y": color = thrusterBright ? Color(red: 1.0, green: 0.94, blue: 0.48) : Color(red: 1.0, green: 0.78, blue: 0.25)
                default: color = nil
                }
                guard let color else { continue }
                ctx.fill(
                    Path(CGRect(x: originX + CGFloat(x) * pixel, y: originY + CGFloat(y) * pixel, width: pixel, height: pixel)),
                    with: .color(color)
                )
            }
        }
    }

    private func drawPixelStation(in ctx: inout GraphicsContext, center: CGPoint, pixel: CGFloat, flash: Bool) {
        // 15×15 circular pixel station with dish + equatorial trench
        let rows: [String] = [
            ".....lllll.....",
            "...llgggggll...",
            "..lggddgggggl..",
            ".lgddkddgggggl.",
            ".lgdddddgggggl.",
            "lgggdddgggggggl",
            "lgggggggggggggl",
            "ddddddddddddddd",
            "lgggggggggggggl",
            "lgggggggdgggggl",
            ".lgggggggggggl.",
            ".lgggdgggggggl.",
            "..lgggggggggl..",
            "...llgggggll...",
            ".....lllll.....",
        ]
        let originX = center.x - CGFloat(rows[0].count) * pixel / 2
        let originY = center.y - CGFloat(rows.count) * pixel / 2

        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                let color: Color?
                switch ch {
                case "l": color = flash ? Color(red: 1.0, green: 0.86, blue: 0.55) : Color(white: 0.64)
                case "g": color = flash ? Color(red: 0.92, green: 0.58, blue: 0.34) : Color(white: 0.46)
                case "d": color = Color(white: 0.26)
                case "k": color = Color(white: 0.16)
                default: color = nil
                }
                guard let color else { continue }
                ctx.fill(
                    Path(CGRect(x: originX + CGFloat(x) * pixel, y: originY + CGFloat(y) * pixel, width: pixel, height: pixel)),
                    with: .color(color)
                )
            }
        }
    }

    private func fireLaser() {
        guard laserProgress == nil else { return }
        SoundFX.shared.play(.retroDing)
        if !animateMotion {
            hitFlash = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                hitFlash = false
            }
            return
        }
        laserProgress = 0
        Task { @MainActor in
            let steps = 8
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(26))
                laserProgress = CGFloat(step) / CGFloat(steps)
            }
            laserProgress = nil
            hitFlash = true
            try? await Task.sleep(for: .milliseconds(160))
            hitFlash = false
        }
    }
}
