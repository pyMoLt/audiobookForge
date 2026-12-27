import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// True while the sidebar shows (beside the content or as the narrow
    /// window's overlay). The player hides its toolbar title then: the
    /// sidebar already highlights the book, and the title sat over it.
    @Entry var sidebarShown: Bool = true
}

enum SidebarSelection: Hashable {
    /// Library shelf (continue listening, all books, import).
    case home
    case book(UUID)
    case settings(SettingsPane)

    var isSettings: Bool {
        if case .settings = self { return true }
        return false
    }
}

struct ContentView: View {
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PipelineController.self) private var pipelineController
    @Environment(PlaybackSession.self) private var playback
    @Environment(\.colorScheme) private var colorScheme

    @State private var selection: SidebarSelection? = .home
    /// Book whose "Neu vertonen" sheet is open.
    @State private var revoiceBook: RevoiceRequest?
    /// Book whose "Teilen / Exportieren" sheet is open.
    @State private var exportBook: ExportRequest?
    @State private var importError: String?
    /// Files of the running imports that failed; shown together once all are done.
    @State private var failedImports: [String] = []
    /// Duplicate imports waiting for user confirmation (shown one at a time).
    @State private var duplicateQueue: [PendingDuplicateImport] = []
    /// Files currently being read in (shown right away, so a large
    /// textbook doesn't look like nothing happened).
    @State private var importingFiles: [String] = []
    @State private var isDropTargeted = false
    @AppStorage("sidebar.visible") private var sidebarVisible = true
    /// Window width; below 820 pt the sidebar folds away by itself (the
    /// stored preference stays) and the toggle shows it just for now.
    @State private var windowWidth: CGFloat = 1320
    @State private var narrowSidebarShown = false
    private var isNarrow: Bool { windowWidth < 820 }
    private var showsSidebar: Bool { isNarrow ? narrowSidebarShown : sidebarVisible }
    @State private var showSetup = false
    /// Easter eggs: achievements, owl post, pixel-mode cascade.
    @State private var fun = FunCenter()
    @State private var konami = KonamiCodeMonitor()
    @AppStorage("sidebar.width") private var sidebarWidth: Double = 290
    @AppStorage("window.alwaysOnTop") private var alwaysOnTop = false

    private var accent: AppAccent { settingsStore.settings.accent }
    private var textScale: Double { Theme.textScale(for: settingsStore.settings.textSizeStep) }

    /// The ambience paints the whole window only while its book is open.
    /// Energy profile in force (adapter/battery, macOS Low Power Mode).
    private var powerMode: PowerMode { PowerMonitor.shared.mode(for: settingsStore.settings) }

    private var ambientMotionAllowed: Bool {
        !reduceMotion && settingsStore.settings.motionMode == .system && decorationsAnimate && !ambientStill
    }

    /// "Ohne Animation" in the ambience panel: the scene stays still, the sound plays.
    @AppStorage(AmbientController.stillSceneKey) private var ambientStill = false
    /// Settings → Appearance → Pixel-Detail.
    @AppStorage(PixelDetail.key) private var pixelDetail: PixelDetail = .low

    /// Decorative motion (background drift, shelf cat, scenes): only in an
    /// energy mode that allows it and while a window is on screen.
    private var decorationsAnimate: Bool { powerMode.animates && PowerMonitor.shared.appVisible }

    /// The scene only moves while its sound runs (book playing or the
    /// short preview); paused it is a still picture (saves energy: a paused fire kept WindowServer at ~40 % CPU and the GPU at ~45 %).
    /// …and only while the app is in front: in the background the scene is a
    /// still picture (the sound keeps playing).
    private var ambientAnimates: Bool { ambientMotionAllowed && playback.ambient.isAudible && PowerMonitor.shared.appActive }

    private var showsAmbientVisuals: Bool {
        guard playback.ambient.scene != nil, let bookID = playback.bookID else { return false }
        return selection == .book(bookID)
    }

    var body: some View {
        ZStack {
            FlowBackground()
                .environment(\.backgroundMood, showsAmbientVisuals ? playback.ambient.mood : nil)
                // Fully covered by the opaque scene: don't redraw it 3×/s.
                .environment(\.energyAnimates, decorationsAnimate && !showsAmbientVisuals)

            if showsAmbientVisuals, let scene = playback.ambient.scene {
                PixelSceneView(scene: scene, intensity: playback.ambient.intensity, animated: ambientAnimates,
                               // the sidebar pushes the content right: centre the scene behind it
                               contentOffsetX: showsSidebar ? sidebarWidth / 2 : 0,
                               lastFlash: playback.ambient.lastFlash,
                               detail: pixelDetail)
                    .ignoresSafeArea()
                .transition(.opacity)
            }

            // One continuous surface: sidebar and content share the same
            // background with no divider (measured).
            HStack(spacing: 0) {
                if showsSidebar {
                    SidebarView(selection: $selection, importingFiles: importingFiles, onImport: importDocuments)
                        .frame(width: sidebarWidth)
                        .background {
                            if showsAmbientVisuals {
                                ambientSidebarBackground
                            }
                        }
                        .overlay(alignment: .trailing) { SidebarResizeHandle(width: $sidebarWidth) }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                // minWidth 0: a page that can't shrink far enough overflows to
                // the right instead of shoving the sidebar out of the window.
                detailView
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button {
                        withAnimation(Theme.Motion.flow) {
                            if isNarrow { narrowSidebarShown.toggle() } else { sidebarVisible.toggle() }
                        }
                    } label: {
                        Label("Seitenleiste", systemImage: "sidebar.left")
                    }
                    .help("Seitenleiste ein-/ausblenden (⌃⌘S)")
                    .keyboardShortcut("s", modifiers: [.control, .command])
                }
                if selection == .home || selection?.isSettings == true {
                    ToolbarSpacer(.flexible)
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            alwaysOnTop.toggle()
                            NSApp.setAlwaysOnTop(alwaysOnTop)
                        } label: {
                            Image(systemName: alwaysOnTop ? "pin.fill" : "pin")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(alwaysOnTop ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        }
                        .help(alwaysOnTop ? L("Immer im Vordergrund (aktiv)") : L("Immer im Vordergrund anheften"))
                    }
                }
            }

            if showsAmbientVisuals, powerMode.animates, let scene = playback.ambient.scene {
                PixelSceneGlow(scene: scene, intensity: playback.ambient.intensity, animated: ambientAnimates,
                               lastFlash: playback.ambient.lastFlash, burnDownEnd: playback.ambient.burnDownEnd)
                    .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if isDropTargeted {
                DropOverlay()
                    .transition(.opacity)
            }

            if let delivery = fun.owlPost {
                OwlPostOverlay(delivery: delivery, onOpen: {
                    selection = .book(delivery.bookID)
                    fun.owlPost = nil
                }, onDone: {
                    withAnimation { if fun.owlPost == delivery { fun.owlPost = nil } }
                })
                .id(delivery.id)
            }

            if let toast = fun.toast {
                AchievementToast(achievement: toast)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 28)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            if fun.cascadeStep > 0 {
                RetroCascadeOverlay()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.8), value: showsAmbientVisuals)
        .animation(.easeInOut(duration: 0.8), value: playback.ambient.scene)
        .animation(Theme.Motion.quick, value: isDropTargeted)
        .animation(Theme.Motion.flow, value: isNarrow)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            windowWidth = width
            if width >= 820 { narrowSidebarShown = false }
        }
        .onDrop(of: [.pdf, .epubDocument, .fileURL], isTargeted: $isDropTargeted) { providers in
            loadDroppedFiles(providers)
            return true
        }
        .preferredColorScheme(colorSchemeOverride)
        .dynamicTypeSize(Theme.dynamicTypeSize(for: settingsStore.settings.textSizeStep))
        .environment(\.appTextScale, textScale)
        .environment(\.sidebarShown, showsSidebar)
        .environment(\.flowAccent, accent)
        .environment(\.energyAnimates, decorationsAnimate)
        .environment(\.surfaceLevel, SurfaceLevel(intensity: settingsStore.settings.glassIntensity))
        .appFont(size: 13 * textScale)
        .environment(\.pixelMode, settingsStore.settings.pixelMode)
        .environment(fun)
        .tint(accent.textColor)
        .onChange(of: settingsStore.settings.appearanceMode) { _, newValue in applyAppearance(newValue) }
        .onChange(of: settingsStore.settings.appIconStyle) { _, newValue in AppIconRenderer.apply(newValue) }
        .onChange(of: alwaysOnTop) { _, newValue in applyAlwaysOnTop(newValue) }
        .onChange(of: settingsStore.settings.soundEffectsEnabled) { _, enabled in SoundFX.shared.enabled = enabled }
        .onReceive(NotificationCenter.default.publisher(for: .selectBookInSidebar)) { note in
            if let id = note.object as? UUID {
                selection = .book(id)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .audiobookCompleted)) { note in
            if let id = note.object as? UUID, let book = libraryStore.book(id: id) {
                fun.bookCompleted(book, library: libraryStore.books)
            }
        }
        #if DEBUG
        // fun=owl | toast:<id> | cascade | yes | no — previews, nothing is stored.
        .onReceive(NotificationCenter.default.publisher(for: DebugAutomation.navigate)) { note in
            guard let value = (note.userInfo as? [String: String])?["fun"] else { return }
            if value == "owl", let book = libraryStore.books.first {
                fun.owlPost = FunCenter.OwlDelivery(bookID: book.id, title: book.title)
                SoundFX.shared.play(.owlHoot)
            } else if value.hasPrefix("toast:"), let achievement = Achievement(rawValue: String(value.dropFirst(6))) {
                withAnimation { fun.toast = achievement }
            } else if value == "notoast" {
                fun.toast = nil
            } else if value == "cascade" {
                fun.cascadeStep = 1
            } else if value == "yes", fun.cascadeStep < FunCenter.cascadeMessages.count {
                fun.cascadeStep += 1
            } else if value == "no" {
                fun.cancelCascade()
            }
        }
        #endif
        .onAppear {
            fun.attach(settingsStore)
            SoundFX.shared.enabled = settingsStore.settings.soundEffectsEnabled
            konami.start { [fun] in fun.konamiEntered() }
            applyAppearance(settingsStore.settings.appearanceMode)
            AppIconRenderer.apply(settingsStore.settings.appIconStyle)
            if alwaysOnTop { applyAlwaysOnTop(true) }
            if SetupAssistantView.shouldShowAutomatically { showSetup = true }
        }
        .modifier(ContentSheetsModifier(
            showSetup: $showSetup,
            revoiceBook: $revoiceBook,
            exportBook: $exportBook,
            selection: $selection,
            importError: $importError,
            duplicateQueue: $duplicateQueue,
            accent: accent,
            pixelMode: settingsStore.settings.pixelMode,
            fun: fun,
            onImportConfirmed: { pending in
                if let alreadyExtracted = pending.extractedBook {
                    libraryStore.upsert(alreadyExtracted)
                    selection = .book(alreadyExtracted.id)
                } else {
                    performImport(url: pending.match.incomingURL, skipDuplicateCheck: true)
                }
            }
        ))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            playback.savePosition()
        }
        .overlay(alignment: .top) { migrationBanner }
        .focusedSceneValue(\.navigateTo, { selection = $0 })
        .focusedSceneValue(\.importDocuments, importDocuments)
        #if DEBUG
        .modifier(DebugAutomationReceiver(selection: $selection, importDocuments: importDocuments))
        #endif
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection {
        case .none, .home:
            LibraryHomeView(selection: $selection, importingFiles: importingFiles, onImport: importDocuments)
        case .settings(let pane):
            SettingsView(pane: pane, onSelectPane: { selection = .settings($0) })
        case .book(let id):
            if libraryStore.book(id: id) != nil {
                BookDetailView(bookID: id)
            } else {
                LibraryHomeView(selection: $selection, importingFiles: importingFiles, onImport: importDocuments)
            }
        }
    }

    @ViewBuilder
    private var migrationBanner: some View {
        if let notice = libraryStore.migrationNotice {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(notice)
                    .flowFont(.callout)
                    .lineLimit(3)
                Spacer()
                Button("OK") { libraryStore.migrationNotice = nil }
                    .buttonStyle(.flowSecondary)
            }
            .padding(14)
            .flowGlass(cornerRadius: 18)
            .padding(.horizontal, 80)
            .padding(.top, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var colorSchemeOverride: ColorScheme? {
        switch settingsStore.settings.appearanceMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private var isDarkMode: Bool {
        colorSchemeOverride == .dark || (colorSchemeOverride == nil && colorScheme == .dark)
    }

    private var ambientSidebarBackground: some View {
        ZStack {
            Rectangle().fill(.regularMaterial)
            Rectangle().fill(isDarkMode ? Color.black.opacity(0.60) : Color.white.opacity(0.65))
            Rectangle().fill(accent.color.opacity(isDarkMode ? 0.20 : 0.15))
        }
        .ignoresSafeArea(edges: .vertical)
    }

    /// NSApp.appearance keeps native panels (open/save dialogs) consistent
    /// with the chosen mode.
    private func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func applyAlwaysOnTop(_ onTop: Bool) {
        NSApp.setAlwaysOnTop(onTop)
    }

    private func loadDroppedFiles(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                let expanded = DocumentFolderScanner.collectSupportedFiles(from: [url])
                guard !expanded.isEmpty else { return }
                Task { @MainActor in importDocuments(expanded) }
            }
        }
    }

    /// One failure in full; several with one line each, so that the dialog still fits on the screen.
    nonisolated static func importMessage(_ failures: [String]) -> String {
        guard failures.count > 1 else { return failures.first ?? "" }
        let lines = failures.prefix(12).map { failure in
            let line = failure.prefix { !$0.isNewline }
            return line.count > 160 ? line.prefix(160) + "…" : String(line)
        }
        return (lines + (failures.count > 12 ? ["… +\(failures.count - 12)"] : [])).joined(separator: "\n\n")
    }

    fileprivate struct PendingDuplicateImport: Identifiable {
        let id = UUID()
        let match: DuplicateImportDetector.Match
        let extractedBook: BookProject?
    }

    private func importDocuments(_ urls: [URL]) {
        let expanded = DocumentFolderScanner.collectSupportedFiles(from: urls)
        for url in expanded {
            if let match = DuplicateImportDetector.findFileMatch(for: url, in: libraryStore.books) {
                duplicateQueue.append(PendingDuplicateImport(match: match, extractedBook: nil))
                continue
            }
            performImport(url: url, skipDuplicateCheck: false)
        }
    }

    private func performImport(url: URL, skipDuplicateCheck: Bool) {
        let name = url.lastPathComponent
        importingFiles.append(name)
        let settings = settingsStore.settings
        Task {
            defer {
                importingFiles.removeAll { $0 == name }
                if importingFiles.isEmpty, !failedImports.isEmpty {
                    importError = Self.importMessage(failedImports)
                    failedImports = []
                }
            }
            do {
                // Off the main actor: extraction of a large textbook
                // takes seconds.
                let book = try await Task.detached(priority: .userInitiated) {
                    try await DocumentImportService.importDocument(at: url, settings: settings)
                }.value
                if !skipDuplicateCheck,
                   let match = DuplicateImportDetector.findContentMatch(for: book, in: libraryStore.books) {
                    duplicateQueue.append(PendingDuplicateImport(match: match, extractedBook: book))
                    return
                }
                libraryStore.upsert(book)
                selection = .book(book.id)
            } catch {
                failedImports.append("\(name): \(error.localizedDescription)")
            }
        }
    }
}

/// Invisible drag handle on the sidebar's trailing edge (no divider line).
/// Divider between sidebar and content, doubling as the resize grip: a
/// hairline that fades out toward the window edges (no hard panel border,
/// the background stays one surface) and firms up in the accent colour
/// while hovered or dragged.
private struct SidebarResizeHandle: View {
    @Binding var width: Double
    @State private var start: Double?
    @State private var isHovered = false
    @Environment(\.flowAccent) private var accent
    @Environment(\.colorScheme) private var colorScheme

    private var isActive: Bool { isHovered || start != nil }

    var body: some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(LinearGradient(
                    stops: [
                        .init(color: lineColor.opacity(0), location: 0.04),
                        .init(color: lineColor, location: 0.18),
                        .init(color: lineColor, location: 0.82),
                        .init(color: lineColor.opacity(0), location: 0.98),
                    ],
                    startPoint: .top, endPoint: .bottom
                ))
                .frame(width: isActive ? 2 : 1)
        }
        .frame(width: 8)
        .contentShape(Rectangle())
        .animation(Theme.Motion.flow, value: isActive)
        .onHover { inside in
            isHovered = inside
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if start == nil { start = width }
                    width = min(440, max(230, (start ?? width) + value.translation.width))
                }
                .onEnded { _ in start = nil }
        )
        .offset(x: 4)
    }

    private var lineColor: Color {
        isActive ? accent.color.opacity(0.7) : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10)
    }
}

/// Full-window drop target shown while files hover over the window.
private struct DropOverlay: View {
    @Environment(\.flowAccent) private var accent

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).opacity(0.85)
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .strokeBorder(accent.color.opacity(0.7), style: StrokeStyle(lineWidth: 3, dash: [14, 10]))
                .padding(28)
            VStack(spacing: 14) {
                AppIconTile(systemImage: "arrow.down.doc.fill", size: 84)
                Text("Loslassen zum Importieren")
                    .flowFont(.title)
                Text("PDF und EPUB · mehrere Dateien gleichzeitig möglich")
                    .flowFont(.body)
                    .foregroundStyle(.secondary)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Menu commands → scene

struct NavigateToKey: FocusedValueKey {
    typealias Value = (SidebarSelection) -> Void
}

struct ImportDocumentsKey: FocusedValueKey {
    typealias Value = ([URL]) -> Void
}

extension FocusedValues {
    var navigateTo: NavigateToKey.Value? {
        get { self[NavigateToKey.self] }
        set { self[NavigateToKey.self] = newValue }
    }
    var importDocuments: ImportDocumentsKey.Value? {
        get { self[ImportDocumentsKey.self] }
        set { self[ImportDocumentsKey.self] = newValue }
    }
}

extension Notification.Name {
    /// Reopens the setup assistant (Settings → Diagnose, Engines & Downloads).
    static let openSetupAssistant = Notification.Name("ABFOpenSetupAssistant")
    /// Shows a settings page; `object` is the `SettingsPane` raw value.
    static let openSettingsPane = Notification.Name("ABFOpenSettingsPane")
    /// Opens "Neu vertonen" for a book; `object` is its UUID.
    static let openRevoice = Notification.Name("ABFOpenRevoice")
    /// Opens "Teilen / Exportieren" for a book; `object` is its UUID.
    static let openExport = Notification.Name("ABFOpenExport")
}

struct RevoiceRequest: Identifiable {
    let id: UUID
}

struct ExportRequest: Identifiable {
    let id: UUID
}

private struct ContentSheetsModifier: ViewModifier {
    @Binding var showSetup: Bool
    @Binding var revoiceBook: RevoiceRequest?
    @Binding var exportBook: ExportRequest?
    @Binding var selection: SidebarSelection?
    @Binding var importError: String?
    @Binding var duplicateQueue: [ContentView.PendingDuplicateImport]
    let accent: AppAccent
    let pixelMode: Bool
    let fun: FunCenter
    let onImportConfirmed: (ContentView.PendingDuplicateImport) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showSetup) {
                SetupAssistantView()
                    .environment(\.flowAccent, accent)
                    .environment(\.pixelMode, pixelMode)
                    .environment(fun)
                    .tint(accent.textColor)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openSetupAssistant)) { _ in showSetup = true }
            .onReceive(NotificationCenter.default.publisher(for: .openSettingsPane)) { note in
                if let raw = note.object as? String, let pane = SettingsPane(rawValue: raw) { selection = .settings(pane) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .openRevoice)) { note in
                if let id = note.object as? UUID { revoiceBook = RevoiceRequest(id: id) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .openExport)) { note in
                if let id = note.object as? UUID { exportBook = ExportRequest(id: id) }
            }
            .sheet(item: $revoiceBook) { request in
                RevoiceSheet(bookID: request.id)
                    .environment(\.flowAccent, accent)
                    .environment(\.pixelMode, pixelMode)
                    .environment(fun)
                    .tint(accent.textColor)
            }
            .sheet(item: $exportBook) { request in
                BookExportSheet(bookID: request.id)
                    .environment(\.flowAccent, accent)
                    .environment(\.pixelMode, pixelMode)
                    .environment(fun)
                    .tint(accent.textColor)
            }
            .alert("Import fehlgeschlagen", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .alert(
                String(format: L("„%@“ ist bereits in der Bibliothek"), duplicateQueue.first?.match.existingTitle ?? ""),
                isPresented: Binding(
                    get: { !duplicateQueue.isEmpty },
                    set: { if !$0 && !duplicateQueue.isEmpty { duplicateQueue.removeFirst() } }
                ),
                presenting: duplicateQueue.first
            ) { pending in
                Button(L("Vorhandenes Buch öffnen")) {
                    duplicateQueue.removeFirst()
                    selection = .book(pending.match.existingBookID)
                }
                if pending.match.existingStatus == .completed {
                    Button(L("Neu vertonen …")) {
                        duplicateQueue.removeFirst()
                        selection = .book(pending.match.existingBookID)
                        revoiceBook = RevoiceRequest(id: pending.match.existingBookID)
                    }
                }
                Button(L("Trotzdem neu importieren")) {
                    duplicateQueue.removeFirst()
                    onImportConfirmed(pending)
                }
                Button(L("Abbrechen"), role: .cancel) {
                    duplicateQueue.removeFirst()
                }
            } message: { pending in
                Text(String(format: L("Dieses Buch liegt bereits vor (Status: %@). Möchtest du es öffnen, neu vertonen oder trotzdem als neue Kopie importieren?"), pending.match.existingStatus.displayName))
            }
    }
}

extension UTType {
    static var epubDocument: UTType { UTType(filenameExtension: "epub") ?? .data }
}

extension Notification.Name {
    static let selectBookInSidebar = Notification.Name("AudiobookForge.selectBookInSidebar")
}

extension NSApplication {
    func setAlwaysOnTop(_ onTop: Bool) {
        for window in windows {
            if window.canBecomeMain {
                window.level = onTop ? .floating : .normal
            }
        }
    }
}
