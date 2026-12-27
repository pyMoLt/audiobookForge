import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Calm, focused Export & Share sheet for finished audiobooks:
/// lets the user preview & optionally bundle chapter marks into Oberkapitel
/// (lossless M4B/M4A remux), pick format/metadata/cover, and immediately hand
/// the result to macOS AirDrop / Share (`NSSharingServicePicker`), Save Copy,
/// or Show in Finder.
struct BookExportSheet: View {
    let bookID: UUID

    @Environment(LibraryStore.self) private var libraryStore
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.flowAccent) private var accent

    @State private var bundleByGroup: Bool = false
    @State private var format: BookExportService.FormatOption = .original
    @State private var exportTitle: String = ""
    @State private var exportAuthor: String = ""
    @State private var includeCover: Bool = true
    @State private var showChapterPreview: Bool = false

    @State private var isPreparing: Bool = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var shareAnchorView: NSView?
    @State private var preparedTempURLs: [URL] = []

    private var book: BookProject? { libraryStore.book(id: bookID) }

    var body: some View {
        Group {
            if let book {
                sheetContent(book)
            } else {
                EmptyStateCard(systemImage: "questionmark.folder", title: "Buch nicht gefunden")
            }
        }
        .resizableSheet(preferred: CGSize(width: 560, height: 610), floor: CGSize(width: 470, height: 480))
        .background { PaperPage() }
        .onAppear { loadDefaults() }
        .onDisappear { cleanupTempExports() }
    }

    private func sheetContent(_ book: BookProject) -> some View {
        let source = BookExportService.inspectSource(for: book)
        let hasGroups = BookExportService.hasGroups(in: book)
        let allMarks = BookExportService.previewMarks(for: book, bundleByGroup: false)
        let bundledMarks = BookExportService.previewMarks(for: book, bundleByGroup: true)
        let activeMarks = (bundleByGroup && hasGroups) ? bundledMarks : allMarks
        let totalDuration = book.chapters.compactMap(\.audioDurationSeconds).reduce(0, +)

        return VStack(spacing: 0) {
            // Header
            HStack(alignment: .center, spacing: 14) {
                BookCoverView(book: book, width: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Hörbuch teilen & exportieren"))
                        .flowFont(.caption, weight: .semibold)
                        .foregroundStyle(.tint)
                        .textCase(.uppercase)
                        .tracking(0.8)
                    Text(book.title)
                        .appFont(size: 18, weight: .semibold, design: .serif)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        if !book.author.isEmpty {
                            Text(book.author)
                                .flowFont(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(verbatim: "·").foregroundStyle(.tertiary)
                        }
                        if totalDuration > 0 {
                            Text(ListeningTimeFormatter.long(totalDuration))
                                .flowFont(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        if source.sizeBytes > 0 {
                            Text(verbatim: "·").foregroundStyle(.tertiary)
                            Text(source.formattedSize)
                                .flowFont(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Chapter marks & Oberkapitel bundling
                    PillSection(
                        "Kapitelmarken",
                        footer: hasGroups
                            ? "Für externe Player (z. B. Apple Bücher auf iPhone/iPad) lassen sich viele Unterkapitel verlustfrei auf Oberkapitel bündeln. In AudiobookForge bleiben alle Kapitel erhalten."
                            : "Dieses Buch enthält keine Oberkapitel — alle Kapitelmarken werden direkt übernommen."
                    ) {
                        if hasGroups {
                            PillRow(title: "Struktur im Export") {
                                SegmentedPills(
                                    selection: $bundleByGroup,
                                    options: [
                                        PillOption(value: false, label: String(format: L("Alle (%d)"), allMarks.count), verbatim: true),
                                        PillOption(value: true, label: String(format: L("Oberkapitel (%d)"), bundledMarks.count), verbatim: true),
                                    ],
                                    size: .small
                                )
                            }
                        }

                        // Expandable chapter marks preview
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) { showChapterPreview.toggle() }
                            } label: {
                                HStack {
                                    Image(systemName: "chevron.right")
                                        .appFont(size: 10, weight: .bold)
                                        .rotationEffect(.degrees(showChapterPreview ? 90 : 0))
                                        .foregroundStyle(.secondary)
                                    Text(String(format: L("Vorschau: %d Kapitelmarken"), activeMarks.count))
                                        .flowFont(.callout, weight: .medium)
                                    Spacer()
                                    Text(showChapterPreview ? L("Ausblenden") : L("Anzeigen"))
                                        .flowFont(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if showChapterPreview {
                                Divider().padding(.horizontal, 12)
                                ScrollView {
                                    LazyVStack(alignment: .leading, spacing: 4) {
                                        ForEach(activeMarks) { mark in
                                            HStack(spacing: 8) {
                                                Text(ListeningTimeFormatter.clock(Double(mark.startMs) / 1000.0))
                                                    .flowFont(.caption2)
                                                    .monospacedDigit()
                                                    .foregroundStyle(.tertiary)
                                                    .frame(width: 48, alignment: .trailing)
                                                Text(mark.title)
                                                    .flowFont(.caption)
                                                    .lineLimit(1)
                                                Spacer()
                                                if mark.chapterCount > 1 {
                                                    Text(String(format: L("%d Kap."), mark.chapterCount))
                                                        .flowFont(.caption2)
                                                        .foregroundStyle(.secondary)
                                                        .monospacedDigit()
                                                }
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 2)
                                        }
                                    }
                                    .padding(.vertical, 6)
                                }
                                .frame(maxHeight: 165)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
                    }

                    // Format selection
                    PillSection("Export-Format") {
                        if source.isSingleContainerFile {
                            PillRow(title: "Dateiformat", subtitle: format == .original ? L("Verlustfreier Remux in unter einer Sekunde.") : L("Erzeugt einzelne MP3-Kapitel als kompaktes ZIP-Archiv.")) {
                                SegmentedPills(
                                    selection: $format,
                                    options: [
                                        PillOption(value: BookExportService.FormatOption.original, label: source.originalExtension.uppercased(), verbatim: true),
                                        PillOption(value: BookExportService.FormatOption.mp3Zip, label: L("MP3-ZIP"), verbatim: true),
                                    ],
                                    size: .small
                                )
                            }
                        } else {
                            PillRow(title: "Dateiformat", subtitle: L("MP3-Kapitelordner werden für AirDrop & Teilen automatisch als ZIP gebündelt.")) {
                                StatusBadge(text: "MP3 · ZIP", systemImage: "doc.zipper", tint: .secondary)
                            }
                        }
                    }

                    // Advanced: Metadata & Cover
                    AdvancedSection(
                        "Metadaten & Cover",
                        subtitle: "Titel, Autor & Cover-Bild für diese Export-Kopie anpassen",
                        systemImage: "tag"
                    ) {
                        PillSection("Metadaten") {
                            PillRow(title: "Titel") {
                                TextField(L("Buchtitel"), text: $exportTitle)
                                    .textFieldStyle(.flow)
                                    .frame(width: 240)
                            }
                            PillRow(title: "Autor") {
                                TextField(L("Autor"), text: $exportAuthor)
                                    .textFieldStyle(.flow)
                                    .frame(width: 240)
                            }
                            if book.coverImageData != nil, source.isSingleContainerFile, format == .original {
                                PillRow(title: "Cover-Bild einbetten") {
                                    PillToggle(isOn: $includeCover)
                                }
                            }
                        }
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "xmark.circle.fill")
                            .flowFont(.caption, weight: .semibold)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let statusMessage {
                        Label(statusMessage, systemImage: "checkmark.circle.fill")
                            .flowFont(.caption, weight: .semibold)
                            .foregroundStyle(.green)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            }

            Divider()

            // Action Footer
            HStack(spacing: 10) {
                if let url = source.primaryURL ?? book.outputDirectoryURL {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Label(L("Im Finder zeigen"), systemImage: "folder")
                    }
                    .buttonStyle(FlowButtonStyle(variant: .subtle, size: .regular))
                }

                Spacer()

                if isPreparing {
                    ProgressView().controlSize(.small)
                }

                Button {
                    saveCopy(book: book)
                } label: {
                    Label(L("Kopie sichern …"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(FlowButtonStyle(variant: .secondary, size: .regular))
                .disabled(isPreparing || source.primaryURL == nil)

                Button {
                    shareViaSystemPicker(book: book)
                } label: {
                    Label(L("Teilen …"), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(FlowButtonStyle(variant: .prominent, size: .regular))
                .background(ShareAnchorRepresentable(anchorView: $shareAnchorView))
                .disabled(isPreparing || source.primaryURL == nil)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
    }

    private func currentOptions() -> BookExportService.Options {
        BookExportService.Options(
            bundleByGroup: bundleByGroup,
            format: format,
            title: exportTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            author: exportAuthor.trimmingCharacters(in: .whitespacesAndNewlines),
            includeCover: includeCover
        )
    }

    private func loadDefaults() {
        guard let book else { return }
        exportTitle = book.title
        exportAuthor = book.author
        includeCover = book.coverImageData != nil
        let hasGroups = BookExportService.hasGroups(in: book)
        bundleByGroup = hasGroups && (settingsStore.settings.bundleM4BChaptersByGroup || book.chapters.count > 40)
        format = .original
    }

    private func shareViaSystemPicker(book: BookProject) {
        isPreparing = true
        errorMessage = nil
        statusMessage = nil
        let options = currentOptions()
        let settings = settingsStore.settings
        Task {
            do {
                let preparedURL = try await BookExportService.prepareExportFile(book: book, options: options, settings: settings)
                await MainActor.run {
                    isPreparing = false
                    preparedTempURLs.append(preparedURL)
                    let picker = NSSharingServicePicker(items: [preparedURL])
                    if let anchor = shareAnchorView {
                        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
                    } else if let contentView = NSApp.keyWindow?.contentView {
                        picker.show(relativeTo: CGRect(x: contentView.bounds.midX, y: contentView.bounds.midY, width: 1, height: 1), of: contentView, preferredEdge: .minY)
                    }
                }
            } catch {
                await MainActor.run {
                    isPreparing = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func saveCopy(book: BookProject) {
        isPreparing = true
        errorMessage = nil
        statusMessage = nil
        let options = currentOptions()
        let settings = settingsStore.settings
        Task {
            do {
                let preparedURL = try await BookExportService.prepareExportFile(book: book, options: options, settings: settings)
                await MainActor.run {
                    isPreparing = false
                    preparedTempURLs.append(preparedURL)
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = preparedURL.lastPathComponent
                    if let utType = UTType(filenameExtension: preparedURL.pathExtension) {
                        panel.allowedContentTypes = [utType]
                    }
                    panel.canCreateDirectories = true
                    if panel.runModal() == .OK, let dest = panel.url {
                        do {
                            if FileManager.default.fileExists(atPath: dest.path) {
                                try FileManager.default.removeItem(at: dest)
                            }
                            try FileManager.default.copyItem(at: preparedURL, to: dest)
                            statusMessage = String(format: L("Gespeichert unter „%@“."), dest.lastPathComponent)
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    isPreparing = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func cleanupTempExports() {
        for url in preparedTempURLs {
            let parent = url.deletingLastPathComponent()
            if parent.lastPathComponent.hasPrefix("AudiobookForge-Export-") {
                try? FileManager.default.removeItem(at: parent)
            }
        }
        preparedTempURLs.removeAll()
    }
}

private struct ShareAnchorRepresentable: NSViewRepresentable {
    @Binding var anchorView: NSView?
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { anchorView = view }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        if anchorView !== nsView {
            DispatchQueue.main.async { anchorView = nsView }
        }
    }
}
