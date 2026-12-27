import AppKit
import Foundation
import SwiftUI
import IOKit.ps
import Observation

/// Energy profile: one choice for the power adapter, one for the
/// battery. It changes real work, not just a label — how many chapters are
/// rendered at once, how the speech-engine processes are scheduled (fast
/// cores vs. efficiency cores), how much GPU memory MLX may keep cached,
/// how many LLM requests run in parallel, and whether scenes animate.
enum PowerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case maximum
    case balanced
    case saver

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .maximum: return L("Maximal")
        case .balanced: return L("Ausgewogen")
        case .saver: return L("Stromsparend")
        }
    }

    var summary: String {
        summary(hasEfficiencyTier: HardwareProfile.current.hasEfficiencyTier)
    }

    func summary(hasEfficiencyTier: Bool) -> String {
        switch self {
        case .maximum: return L("Alle Worker je Engine, volle Kernleistung, großer MLX-Cache, volle Animationen")
        case .balanced: return L("Halbe Worker (mind. 2), normale Priorität, Animationen an")
        case .saver:
            return hasEfficiencyTier
                ? L("1 Worker auf Effizienzkernen, kleiner Speicher, ruhende Szenen")
                : L("1 Worker mit niedriger Priorität, kleiner Speicher, ruhende Szenen")
        }
    }

    /// Parallel chapter workers, given the user's setting (1…4).
    func ttsWorkers(userSetting: Int) -> Int {
        switch self {
        // Measured (Kokoro, 12k chars): 1 worker 448 chars/s,
        // 2 → 617 (+38 %), 3 → 618 (GPU saturated, +4 GB RAM). So the
        // maximum profile runs at least 2; more only if set explicitly.
        // the user's per-engine choice (defaults from the engine
        // benchmarks) applies in full; balanced halves it.
        case .maximum: return max(1, userSetting)
        case .balanced: return max(1, min(userSetting, max(2, userSetting / 2)))
        case .saver: return 1
        }
    }

    /// Parallel LLM requests, given the configured value.
    func llmRequests(configured: Int) -> Int {
        switch self {
        case .maximum: return max(1, configured)
        case .balanced: return max(1, min(configured, 2))
        case .saver: return 1
        }
    }

    /// MLX buffer cache cap per bridge process (MB), passed as
    /// ABF_MLX_CACHE_MB (bridges default to 256).
    var mlxCacheMB: Int {
        switch self {
        case .maximum: return 512
        case .balanced: return 256
        case .saver: return 96
        }
    }

    /// Scheduling of the speech-engine processes. `.background` keeps them
    /// on the efficiency cores on Apple silicon.
    var processQoS: QualityOfService {
        switch self {
        case .maximum: return .userInitiated
        // Normal priority, as the summary promises: .utility pushed the
        // processes onto the efficiency cores and halved the CPU engines
        // (M5 Pro, Piper 4 workers: 62x vs 123x) — balanced was a second saver.
        // Half the workers and half the cores keep it below maximum.
        case .balanced: return .default
        case .saver: return .background
        }
    }

    /// Scenes, the shelf cat and the moving background animate.
    var animates: Bool { self != .saver }
}

/// Watches the power source (adapter/battery) and macOS Low Power Mode.
@MainActor @Observable
final class PowerMonitor {
    static let shared = PowerMonitor()

    private(set) var onAdapter = true
    /// True on MacBooks with an internal battery; false on Desktop Macs
    /// (iMac, Mac mini, Mac Studio, Mac Pro — even if connected to a USB UPS).
    private(set) var hasBattery = true
    private(set) var systemLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// False while no window of the app is on screen (covered, minimized,
    /// on another Space, hidden). Decorative animations stop then: a
    /// SwiftUI TimelineView keeps ticking in an invisible window.
    private(set) var appVisible = true
    /// True while the app is in front (the active app). The ambient scene
    /// only moves then — in the background nobody watches it.
    private(set) var appActive = true
    @ObservationIgnored private var runLoopSource: CFRunLoopSource?

    private init() {
        refresh()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PowerMonitor.shared.refresh() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PowerMonitor.shared.refreshVisibility() }
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PowerMonitor.shared.refreshActivity() }
            }
        }
    }

    func refreshActivity() {
        let active = NSApp?.isActive ?? true
        if appActive != active { appActive = active }
    }

    func refreshVisibility() {
        let visible = NSApp.map { $0.occlusionState.contains(.visible) } ?? true
        if appVisible != visible { appVisible = visible }
    }

    /// Checks IOKit power sources for a built-in laptop battery (ignoring external USB UPS devices).
    nonisolated static func detectInternalBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return false
        }
        return list.contains { source in
            guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else {
                return false
            }
            return (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType
        }
    }

    func refresh() {
        let internalBattery = Self.detectInternalBattery()
        hasBattery = internalBattery
        if internalBattery {
            let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
            let type = info.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
            onAdapter = type == nil || type == kIOPSACPowerValue
        } else {
            // Desktop Macs (iMac, Mac mini, Mac Studio, Mac Pro) have no internal battery;
            // they use the primary energy mode (defaults to Maximum, switchable for acoustics/thermals).
            onAdapter = true
        }
        systemLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// The mode in force now. macOS Low Power Mode always wins.
    /// Synchronizes thread-safe `PowerProfile` snapshots (mode, memory class, Saver budget).
    func mode(for settings: AppSettings) -> PowerMode {
        let mode = systemLowPower ? .saver : (onAdapter ? settings.powerModeOnAdapter : settings.powerModeOnBattery)
        PowerProfile.current = mode
        PowerProfile.currentMemoryClass = settings.resolvedMemoryClass
        PowerProfile.currentSaverBudget = settings.saverPowerBudget
        return mode
    }
}

/// Thread-safe snapshot of the mode, active RAM class, and optional Saver budget
/// for work off the main actor (engine processes, pipeline, LLM client).
enum PowerProfile {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: PowerMode = .balanced
    nonisolated(unsafe) private static var storedMemoryClass: HardwareMemoryClass = HardwareProfile.current.detectedMemoryClass
    nonisolated(unsafe) private static var storedSaverBudget: SaverPowerBudget = .full

    static var current: PowerMode {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    static var currentMemoryClass: HardwareMemoryClass {
        get { lock.withLock { storedMemoryClass } }
        set { lock.withLock { storedMemoryClass = newValue } }
    }

    static var currentSaverBudget: SaverPowerBudget {
        get { lock.withLock { storedSaverBudget } }
        set { lock.withLock { storedSaverBudget = newValue } }
    }
}

/// CPU threads per chapter process for ONNX engines (Piper, Kitten): the
/// cores shared out among the parallel workers via integer floor division so
/// `workers * threads` never oversubscribes physical cores (measured on M5 Pro:
/// Piper 10w × 2t oversubscribed = 111x vs 12w × 1t = 148x; Kitten 12w × 1t = 109x).
///
/// Per energy profile: Maximal shares out all cores, Ausgewogen half of them,
/// Stromsparend keeps its single worker inside the lowest core tier (up to 4 threads,
/// e.g. 2 threads on 2-E-core M1 Pro or 4 threads on M2–M5/M6) without waking top-tier cores.
enum CPUShare {
    static func threadsPerWorker(workers: Int, mode: PowerMode = PowerProfile.current,
                                 cores: Int = ProcessInfo.processInfo.activeProcessorCount,
                                 saverCoreCap: Int = HardwareProfile.current.lowestTierCoreCount) -> Int {
        let budget: Int
        switch mode {
        case .maximum: budget = max(1, cores)
        case .balanced: budget = max(1, cores / 2)
        case .saver: return min(4, max(1, min(cores, saverCoreCap)))
        }
        return max(1, budget / max(1, workers))
    }
}

extension Process {
    /// Applies the active energy profile, RAM-tier MLX cache ceiling, and optional
    /// Saver duty-cycle pacing to a speech-engine process. Call right before `run()`.
    func applyPowerProfile() {
        let mode = PowerProfile.current
        let memClass = PowerProfile.currentMemoryClass
        let saverBudget = PowerProfile.currentSaverBudget
        qualityOfService = mode.processQoS
        var env = environment ?? ProcessInfo.processInfo.environment
        env["ABF_MLX_CACHE_MB"] = String(memClass.mlxCacheMB(for: mode))
        env["ABF_SAVER_DUTY_PCT"] = mode == .saver ? String(saverBudget.dutyCyclePercent) : "100"
        environment = env
    }
}

extension EnvironmentValues {
    /// False in the power-saving profile: scenes, the shelf cat and the
    /// moving background stand still.
    @Entry var energyAnimates: Bool = true
}
