import Foundation

/// User-selectable Apple Silicon unified memory tier for scaling worker caps,
/// Metal buffer caches, and RAM watchdog ceilings cleanly across Macs.
/// Machines with more than 64 GB of unified memory map to `.gb64`.
enum HardwareMemoryTierSetting: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case gb16
    case gb24
    case gb48
    case gb64

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return L("Automatisch")
        case .gb16: return "16 GB"
        case .gb24: return "24 GB"
        case .gb48: return "48 GB"
        case .gb64: return "64 GB+"
        }
    }
}

/// Resolved concrete unified memory class used for worker and cache scaling.
enum HardwareMemoryClass: Int, Comparable, CaseIterable, Sendable {
    case gb16 = 16
    case gb24 = 24
    case gb48 = 48
    case gb64 = 64

    static func < (lhs: HardwareMemoryClass, rhs: HardwareMemoryClass) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    static func from(physicalMemoryGB: Int) -> HardwareMemoryClass {
        switch physicalMemoryGB {
        case ..<19: return .gb16
        case 19...36: return .gb24
        case 37...56: return .gb48
        default: return .gb64
        }
    }

    var label: String {
        self == .gb64 ? "64 GB+" : "\(rawValue) GB"
    }

    /// Safe auto RAM-watchdog ceiling (GB) per memory class.
    var watchdogCeilingGB: Double {
        switch self {
        case .gb16: return 11.0
        case .gb24: return 17.0
        case .gb48: return 34.0
        case .gb64: return 46.0
        }
    }

    /// Per-process MLX buffer cache cap (MB) per energy profile.
    func mlxCacheMB(for mode: PowerMode) -> Int {
        switch mode {
        case .saver:
            return self == .gb16 ? 64 : 96
        case .balanced:
            switch self {
            case .gb16: return 160
            case .gb24: return 224
            case .gb48: return 256
            case .gb64: return 320
            }
        case .maximum:
            switch self {
            case .gb16: return 256
            case .gb24: return 384
            case .gb48: return 512
            case .gb64: return 768
            }
        }
    }
}

/// Generation-agnostic Apple Silicon chip tier (works from M1 through M6+).
/// Distinguishes GPU core count & memory bandwidth across Base, Pro, Max, and Ultra
/// even when two Macs share the same RAM capacity (e.g. 24 GB Base vs. 24 GB Pro).
enum AppleSiliconTier: String, Equatable, Sendable {
    case base
    case pro
    case max
    case ultra

    static func from(chipName: String) -> AppleSiliconTier {
        let lower = chipName.lowercased()
        if lower.contains("ultra") { return .ultra }
        if lower.contains("max") { return .max }
        if lower.contains("pro") { return .pro }
        return .base
    }
}

/// One CPU performance level reported dynamically by `sysctl hw.perflevel{N}.name`
/// and `hw.perflevel{N}.physicalcpu` (e.g. "Performance" + "Efficiency" on M1–M4,
/// "Super" + "Performance" on M5 Pro/Max, "Super" + "Efficiency" on M5 Base,
/// or 3+ tiers on future Apple Silicon generations).
struct CoreTier: Equatable, Sendable {
    let name: String
    let count: Int
}

/// Optional power-saving load limiter applied exclusively in `.saver` mode.
/// Defaults to `.full` (standard Saver behavior: 1 worker at background priority).
/// Lower tiers add clean inter-segment pacing in bridge processes so sustained
/// CPU/GPU draw, fan noise, and heat drop noticeably without modifying firmware.
enum SaverPowerBudget: String, Codable, CaseIterable, Identifiable, Sendable {
    case full
    case quiet
    case ultraQuiet

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .full: return L("Voll (Standard)")
        case .quiet: return L("Leise (65 %)")
        case .ultraQuiet: return L("Sehr leise (40 %)")
        }
    }

    /// Duty cycle percentage passed via `ABF_SAVER_DUTY_PCT` when `.saver` mode is active.
    var dutyCyclePercent: Int {
        switch self {
        case .full: return 100
        case .quiet: return 65
        case .ultraQuiet: return 40
        }
    }
}

/// Detected Apple Silicon hardware profile used for safe defaults and recommendations
/// across all MacBooks and Desktop Macs (iMac, Mac mini, Mac Studio, Mac Pro) from M1 to M6+.
struct HardwareProfile: Equatable, Sendable {
    let chipName: String
    let physicalMemoryGB: Int
    let coreTiers: [CoreTier]
    let totalCores: Int
    let isDesktop: Bool

    var chipTier: AppleSiliconTier {
        AppleSiliconTier.from(chipName: chipName)
    }

    var detectedMemoryClass: HardwareMemoryClass {
        HardwareMemoryClass.from(physicalMemoryGB: physicalMemoryGB)
    }

    /// True only when the chip actually exposes an Efficiency core tier
    /// (M1–M4, M5 Base, or 3-tier chips — false on M5 Pro/Max Super+Performance chips).
    var hasEfficiencyTier: Bool {
        coreTiers.contains { $0.name.localizedCaseInsensitiveContains("efficiency") }
    }

    /// Core count of the lowest-power perflevel (`perflevel{last}`), used to keep
    /// Saver-mode background workers inside the lowest tier without waking top-tier cores
    /// (e.g. 2 E-cores on M1 Pro, 4–6 on M2–M4, 10 Performance cores on M5 Pro).
    var lowestTierCoreCount: Int {
        coreTiers.last?.count ?? max(1, totalCores)
    }

    func resolvedMemoryClass(for setting: HardwareMemoryTierSetting) -> HardwareMemoryClass {
        switch setting {
        case .auto: return detectedMemoryClass
        case .gb16: return .gb16
        case .gb24: return .gb24
        case .gb48: return .gb48
        case .gb64: return .gb64
        }
    }

    /// Safe RAM-watchdog ceiling (GB). In automatic mode, also clamps to ~72% of
    /// actual physical RAM so 8 GB Base Macs never get an unsafe 11 GB ceiling.
    func watchdogCeilingGB(for memoryClass: HardwareMemoryClass, isAutoTier: Bool) -> Double {
        guard isAutoTier else { return memoryClass.watchdogCeilingGB }
        let physicalCap = max(4.5, (Double(physicalMemoryGB) * 0.72).rounded())
        return min(memoryClass.watchdogCeilingGB, physicalCap)
    }

    /// Human-readable hardware description using the exact kernel-reported perflevel names
    /// (e.g. `"Apple M5 Pro · 48 GB · 5 Super + 10 Performance"`,
    /// `"Apple M4 Pro · 24 GB · 10 Performance + 4 Efficiency"`).
    var summaryLabel: String {
        let nonEmpty = coreTiers.filter { $0.count > 0 && !$0.name.isEmpty }
        if !nonEmpty.isEmpty {
            let tierList = nonEmpty.map { "\($0.count) \($0.name)" }.joined(separator: " + ")
            return "\(chipName) · \(physicalMemoryGB) GB · \(tierList)"
        }
        return "\(chipName) · \(physicalMemoryGB) GB · \(totalCores) Cores"
    }

    /// Safe worker upper bound for `engine` given the active memory class, chip tier,
    /// and physical core count so Base 8–24 GB Macs never OOM or saturate small GPUs
    /// while Pro/Max/Ultra workstations (including Desktops) scale to full throughput.
    func maxSafeWorkers(for engine: TTSEngineID, memoryClass: HardwareMemoryClass) -> Int {
        let baseMax = engine.maxWorkers
        let isBase = chipTier == .base
        let isUltra = chipTier == .ultra && memoryClass == .gb64 && totalCores >= 20
        let memCap: Int
        switch (engine, memoryClass) {
        case (.appleSystem, _): memCap = 1
        // Heavy MLX cloning / generative models (~3–5 GB per process)
        case (.omniVoice, .gb16), (.omniVoice, .gb24): memCap = 1
        case (.omniVoice, .gb48), (.omniVoice, .gb64): memCap = 2
        case (.ming3, .gb16), (.ming3, .gb24): memCap = 1
        case (.ming3, .gb48): memCap = 3
        case (.ming3, .gb64): memCap = 4
        case (.voxCPM2, .gb16), (.voxCPM2, .gb24): memCap = 1
        case (.voxCPM2, .gb48): memCap = 2
        case (.voxCPM2, .gb64): memCap = isUltra ? 3 : 2
        // Medium MLX models (~1.5–3 GB per process)
        case (.reverb, .gb16): memCap = 1
        case (.reverb, .gb24): memCap = isBase ? 1 : 2
        case (.reverb, .gb48): memCap = 3
        case (.reverb, .gb64): memCap = 4
        case (.zonos3, .gb16): memCap = isBase ? 1 : 2
        case (.zonos3, .gb24): memCap = isBase ? 2 : 3
        case (.zonos3, .gb48): memCap = 6
        case (.zonos3, .gb64): memCap = 8
        case (.kokoro, .gb16), (.kokoroGerman, .gb16), (.kokoroThorsten, .gb16): memCap = 2
        case (.kokoro, .gb24), (.kokoroGerman, .gb24), (.kokoroThorsten, .gb24): memCap = isBase ? 2 : 3
        case (.kokoro, .gb48), (.kokoroGerman, .gb48), (.kokoroThorsten, .gb48): memCap = 6
        case (.kokoro, .gb64), (.kokoroGerman, .gb64), (.kokoroThorsten, .gb64): memCap = 6
        // In-process CoreML Neural Engine (shared model weights, ~0.8–1.5 GB)
        case (.supertonic3, .gb16): memCap = 3
        case (.supertonic3, .gb24): memCap = 4
        case (.supertonic3, .gb48), (.supertonic3, .gb64): memCap = 6
        // Lightweight CPU / MPS engines
        case (.pocketTTS, .gb16): memCap = 3
        case (.pocketTTS, .gb24): memCap = 5
        case (.pocketTTS, .gb48): memCap = 10
        case (.pocketTTS, .gb64): memCap = isUltra ? 12 : 10
        case (.kikiri, .gb16): memCap = 2
        case (.kikiri, .gb24): memCap = isBase ? 3 : 4
        case (.kikiri, .gb48): memCap = 8
        case (.kikiri, .gb64): memCap = 10
        case (.phonon, .gb16): memCap = 6
        case (.phonon, .gb24): memCap = 8
        case (.phonon, .gb48): memCap = 12
        case (.phonon, .gb64): memCap = isUltra ? 16 : 12
        case (.piper, .gb16): memCap = 4
        case (.piper, .gb24): memCap = 6
        case (.piper, .gb48): memCap = 12
        case (.piper, .gb64): memCap = isUltra ? 16 : 12
        case (.kitten, .gb16): memCap = 4
        case (.kitten, .gb24): memCap = 6
        case (.kitten, .gb48): memCap = 12
        case (.kitten, .gb64): memCap = isUltra ? 16 : 12
        }
        let coreCap = max(1, totalCores)
        return max(1, min(baseMax, min(memCap, coreCap)))
    }

    /// Recommended worker count for `engine` tailored to the active RAM class, chip tier, and cores.
    func recommendedWorkers(for engine: TTSEngineID, memoryClass: HardwareMemoryClass) -> Int {
        let safeMax = maxSafeWorkers(for: engine, memoryClass: memoryClass)
        // Ultra desktops (20–36+ cores, 64+ GB) benefit from scaling lightweight CPU engines
        // above the 48 GB Pro recommendation without saturating memory.
        if chipTier == .ultra && memoryClass == .gb64 && totalCores >= 20 {
            switch engine {
            case .phonon, .piper, .kitten, .pocketTTS, .reverb, .ming3:
                return safeMax
            default:
                break
            }
        }
        return min(engine.recommendedWorkers, safeMax)
    }

    /// Current machine snapshot (computed once via dynamic sysctl queries).
    static let current: HardwareProfile = {
        let brand = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let memBytes = ProcessInfo.processInfo.physicalMemory
        let memGB = max(8, Int((Double(memBytes) / 1_073_741_824.0).rounded()))
        let total = max(1, ProcessInfo.processInfo.activeProcessorCount)

        let levelCount = max(0, min(8, sysctlInt("hw.nperflevels") ?? 0))
        var tiers: [CoreTier] = []
        for idx in 0..<levelCount {
            guard let count = sysctlInt("hw.perflevel\(idx).physicalcpu"), count > 0 else { continue }
            let rawName = sysctlString("hw.perflevel\(idx).name")
            let name = (rawName?.isEmpty == false) ? rawName! : "Tier \(idx)"
            tiers.append(CoreTier(name: name, count: count))
        }

        let desktop = !PowerMonitor.detectInternalBattery()
        return HardwareProfile(
            chipName: brand,
            physicalMemoryGB: memGB,
            coreTiers: tiers,
            totalCores: total,
            isDesktop: desktop
        )
    }()

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}
