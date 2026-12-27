import SwiftUI
import AppKit

/// Graphical, two-column chapter-structure editor.
///
/// - **Top:** proportional visual timeline across the book + minimal toolbar (Undo, `•••` secondary actions, Cancel/Apply).
/// - **Left column (~330 pt):** interactive grouped chapter list with inline renaming,
///   drag-and-drop reordering (between rows) AND drag-and-drop merging (drop directly onto a row),
///   `⌘`/`⇧` multi-selection with contextual Merge & Oberkapitel bar, and direct `÷2` / `÷3` buttons.
/// - **Right column:** graphical text & boundary inspector showing the selected chapter
///   with faded previews of adjacent chapters, movable ↑/↓ boundary bars, highlighted
///   detected subheadings with 1-click "Hier teilen", and hoverable split dividers between paragraphs.
struct ChapterSplitEditorView: View {
    @Environment(LibraryStore.self) private var libraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.flowAccent) private var accent

    let bookID: UUID
    /// Optional chapter to focus and scroll to immediately upon opening.
    let targetChapterID: UUID?

    private typealias EditableChapter = SmartChapterSplitter.EditableChapter

    // MARK: - State

    @State private var chapters: [EditableChapter]
    @State private var originalSnapshot: [EditableChapter]
    @State private var undoStack: [[EditableChapter]] = []

    @State private var activeChapterID: UUID?
    @State private var selectedIDs: Set<UUID>
    @State private var collapsedGroups: Set<String> = []
    @State private var searchText: String = ""

    /// Pre-populates chapters synchronously when `initialBook` is available so
    /// the two-column editor renders at full width on the very first frame.
    init(bookID: UUID, targetChapterID: UUID?, initialBook: BookProject? = nil) {
        self.bookID = bookID
        self.targetChapterID = targetChapterID
        if let initialBook {
            let loaded = Self.buildEditableChapters(from: initialBook)
            let initialID = targetChapterID.flatMap { tid in loaded.first(where: { $0.id == tid })?.id } ?? loaded.first?.id
            _chapters = State(initialValue: loaded)
            _originalSnapshot = State(initialValue: loaded)
            _activeChapterID = State(initialValue: initialID)
            _selectedIDs = State(initialValue: initialID.map { [$0] } ?? [])
        } else {
            _chapters = State(initialValue: [])
            _originalSnapshot = State(initialValue: [])
            _activeChapterID = State(initialValue: nil)
            _selectedIDs = State(initialValue: [])
        }
    }

    private static func buildEditableChapters(from sourceBook: BookProject) -> [EditableChapter] {
        sourceBook.sortedChapters.enumerated().map { idx, ch in
            var paras = SmartChapterSplitter.paragraphs(of: ch.cleanedText)
            if paras.isEmpty { paras = [ch.cleanedText] }
            return EditableChapter(
                id: ch.id,
                title: ch.title,
                groupTitle: ch.groupTitle,
                paragraphs: paras,
                colorIndex: idx % Self.palette.count,
                includeInNarration: ch.includeInNarration,
                matterKind: ch.matterKind
            )
        }
    }

    @State private var hoveredSplitParagraph: Int?
    @State private var hoveredChapterID: UUID?
    @State private var mergeDropTargetID: UUID?
    @State private var reorderDropBeforeIndex: Int?

    @State private var groupSheetTargetIDs: Set<UUID> = []
    @State private var showGroupSheet: Bool = false
    @State private var groupSheetText: String = ""

    @State private var showEvenSplitSheet: Bool = false
    @State private var evenSplitTargetChars: Int = 15_000

    private static let palette: [Color] = [
        .blue, .teal, .orange, .purple, .pink,
        .green, .indigo, .mint, .cyan, .brown,
    ]

    private var book: BookProject {
        libraryStore.book(id: bookID) ?? BookProject(
            title: "", author: "", sourceType: .pdf,
            sourceURL: URL(fileURLWithPath: "/"), chapters: [],
            outputFormat: .mp3Chapters, voice: "af_heart", speechSpeed: 1.0
        )
    }

    private var activeIndex: Int? {
        guard let activeChapterID else { return nil }
        return chapters.firstIndex(where: { $0.id == activeChapterID })
    }

    private var distinctGroupCount: Int {
        Set(chapters.compactMap(\.groupTitle).filter { !$0.isEmpty }).count
    }

    private var totalCharacters: Int {
        max(chapters.reduce(0) { $0 + $1.characterCount }, 1)
    }

    private struct VisualGroup: Identifiable {
        let id: String
        let title: String?
        let indices: [Int]
    }

    private var visibleGroups: [VisualGroup] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matchingIndices = chapters.indices.filter { idx in
            guard !query.isEmpty else { return true }
            let ch = chapters[idx]
            return ch.title.lowercased().contains(query)
                || (ch.groupTitle?.lowercased().contains(query) ?? false)
        }
        guard !matchingIndices.isEmpty else { return [] }
        let hasAnyGroups = matchingIndices.contains {
            let g = chapters[$0].groupTitle ?? ""
            return !g.isEmpty
        }
        if !hasAnyGroups {
            return [VisualGroup(id: "all", title: nil, indices: matchingIndices)]
        }
        var groups: [VisualGroup] = []
        var runStart = 0
        while runStart < matchingIndices.count {
            let firstIdx = matchingIndices[runStart]
            let groupTitle = chapters[firstIdx].groupTitle
            var runEnd = runStart + 1
            while runEnd < matchingIndices.count, chapters[matchingIndices[runEnd]].groupTitle == groupTitle {
                runEnd += 1
            }
            let slice = Array(matchingIndices[runStart..<runEnd])
            groups.append(VisualGroup(id: "\(firstIdx)-\(groupTitle ?? "")", title: groupTitle, indices: slice))
            runStart = runEnd
        }
        return groups
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()
            timelineBar
            Divider()
            HStack(spacing: 0) {
                leftSidebar
                    .frame(width: 340)
                Divider()
                rightInspector
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { loadFromBook() }
        .resizableSheet(preferred: CGSize(width: 1080, height: 720), floor: CGSize(width: 780, height: 540))
        .background { PaperPage() }
        .alert(L("Oberkapitel festlegen"), isPresented: $showGroupSheet) {
            TextField(L("z. B. Teil 1 · Grundlagen (leer zum Entfernen)"), text: $groupSheetText)
            Button(L("Übernehmen")) {
                applyGroupTitle(groupSheetText, to: groupSheetTargetIDs)
            }
            Button(L("Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Kapitel mit demselben Oberkapitel werden im Player und beim Export gemeinsam gruppiert."))
        }
        .alert(L("Gleichmäßig aufteilen"), isPresented: $showEvenSplitSheet) {
            TextField(L("Zielgröße in Zeichen (z. B. 15000)"), value: $evenSplitTargetChars, format: .number)
            Button(L("Aufteilen")) { evenSplitAll(targetChars: max(2000, evenSplitTargetChars)) }
            Button(L("Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Teilt das gesamte Buch an Absatzgrenzen in ungefähr gleich lange Kapitel."))
        }
    }

    // MARK: - Top Toolbar (Minimalist)

    private var topToolbar: some View {
        HStack(spacing: 12) {
            Button {
                undo()
            } label: {
                Label(L("Rückgängig"), systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
            .keyboardShortcut("z", modifiers: .command)
            .disabled(undoStack.isEmpty)

            Menu {
                Button(L("Alle an Unterüberschriften teilen")) { splitAllAtSubheadings() }
                Button(L("Gleichmäßig aufteilen …")) { showEvenSplitSheet = true }
                Button(L("Oberkapitel aus Nummerierung erkennen")) { inferGroupsFromNumbering() }
                Divider()
                Button(L("Alle Kapitelgrenzen auflösen")) { mergeAllIntoOne() }
                    .disabled(chapters.count <= 1)
                Button(L("Auf Original zurücksetzen")) { resetToOriginal() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "ellipsis.circle")
                    Text(L("Weitere Aktionen"))
                }
                .flowFont(.callout, weight: .medium)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()

            Spacer()

            HStack(spacing: 6) {
                Text(String(format: L("%d Kapitel"), chapters.count))
                    .flowFont(.caption, weight: .semibold)
                    .monospacedDigit()
                if distinctGroupCount > 0 {
                    Text(verbatim: "·")
                        .foregroundStyle(.tertiary)
                    Text(String(format: L("%d Oberkapitel"), distinctGroupCount))
                        .flowFont(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.primary.opacity(0.05)))

            Button(L("Abbrechen")) { dismiss() }
                .buttonStyle(FlowButtonStyle(variant: .subtle, size: .small))
                .keyboardShortcut(.cancelAction)

            Button(L("Übernehmen")) { applyChanges() }
                .buttonStyle(FlowButtonStyle(variant: .prominent, size: .small))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Graphical Timeline Bar

    private var timelineBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let count = chapters.count
                let spacing: CGFloat = count > 80 ? 1 : 2
                let totalSpacing = spacing * CGFloat(max(count - 1, 0))
                let available = max(geo.size.width - totalSpacing, 0)
                let total = CGFloat(totalCharacters)

                HStack(spacing: spacing) {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { idx, ch in
                        let w = max(available * CGFloat(max(ch.characterCount, 1)) / total, count > 120 ? 2 : 5)
                        let isActive = ch.id == activeChapterID
                        let isMulti = selectedIDs.contains(ch.id)
                        let color = chapterColor(ch)

                        RoundedRectangle(cornerRadius: count > 80 ? 2 : 4, style: .continuous)
                            .fill(color.opacity(isActive ? 0.95 : (isMulti ? 0.80 : 0.48)))
                            .frame(width: w)
                            .overlay(
                                RoundedRectangle(cornerRadius: count > 80 ? 2 : 4, style: .continuous)
                                    .stroke(isActive ? Color.white : (isMulti ? accent.color : Color.clear), lineWidth: isActive ? 2 : 1.5)
                            )
                            .overlay {
                                if w > 56 {
                                    Text(ch.title)
                                        .appFont(size: 9.5, weight: .semibold)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .padding(.horizontal, 4)
                                }
                            }
                            .onTapGesture {
                                activeChapterID = ch.id
                                selectedIDs = [ch.id]
                            }
                            .help("\(idx + 1). \(ch.title) — \(ChapterRowMinutes.label(chars: ch.characterCount))")
                    }
                }
            }
            .frame(height: 26)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Left Column: Interactive Chapter Overview

    private var leftSidebar: some View {
        VStack(spacing: 0) {
            if chapters.count > 12 {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .appFont(size: 11)
                        .foregroundStyle(.secondary)
                    TextField(L("Kapitel filtern …"), text: $searchText)
                        .textFieldStyle(.plain)
                        .flowFont(.callout)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider()
            }

            HStack {
                Text(L("Kapitel ziehen: dazwischen = umsortieren · drauf = verbinden"))
                    .appFont(size: 10)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visibleGroups) { group in
                            let isCollapsed = group.title.map { collapsedGroups.contains($0) } ?? false
                            if let title = group.title, !title.isEmpty {
                                groupHeaderRow(title: title, count: group.indices.count, isCollapsed: isCollapsed)
                            }
                            if !isCollapsed {
                                ForEach(group.indices, id: \.self) { idx in
                                    let ch = chapters[idx]
                                    reorderDropSlot(beforeIndex: idx)
                                    sidebarChapterRow(index: idx, chapter: ch)
                                        .id(ch.id)
                                }
                            }
                        }
                        reorderDropSlot(beforeIndex: chapters.count)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
                .onAppear {
                    if let activeChapterID {
                        proxy.scrollTo(activeChapterID, anchor: .center)
                    }
                }
                .onChange(of: activeChapterID) { _, newID in
                    if let newID {
                        withAnimation(.snappy(duration: 0.2)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }

            if selectedIDs.count >= 2 {
                Divider()
                multiSelectBar
            }
        }
        .background(Color.primary.opacity(0.015))
    }

    private func groupHeaderRow(title: String, count: Int, isCollapsed: Bool) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) {
                if collapsedGroups.contains(title) {
                    collapsedGroups.remove(title)
                } else {
                    collapsedGroups.insert(title)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .appFont(size: 9, weight: .bold)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .foregroundStyle(.tertiary)
                Text(title)
                    .flowFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .flowFont(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func reorderDropSlot(beforeIndex: Int) -> some View {
        let isTargeted = reorderDropBeforeIndex == beforeIndex
        return Rectangle()
            .fill(isTargeted ? accent.color : Color.clear)
            .frame(height: isTargeted ? 3 : 4)
            .clipShape(Capsule())
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { items, _ in
                reorderDropBeforeIndex = nil
                guard let raw = items.first, let sourceID = UUID(uuidString: raw) else { return false }
                moveChapter(sourceID: sourceID, toIndex: beforeIndex)
                return true
            } isTargeted: { targeted in
                reorderDropBeforeIndex = targeted ? beforeIndex : (reorderDropBeforeIndex == beforeIndex ? nil : reorderDropBeforeIndex)
            }
    }

    private func sidebarChapterRow(index: Int, chapter: EditableChapter) -> some View {
        let isActive = chapter.id == activeChapterID
        let isSelected = selectedIDs.contains(chapter.id)
        let isHovered = hoveredChapterID == chapter.id
        let isMergeTarget = mergeDropTargetID == chapter.id
        let color = chapterColor(chapter)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text("\(index + 1)")
                    .flowFont(.caption2, weight: .semibold)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .frame(minWidth: 18, alignment: .trailing)

                TextField(
                    L("Kapiteltitel"),
                    text: Binding(
                        get: { chapters.indices.contains(index) ? chapters[index].title : chapter.title },
                        set: { newTitle in
                            guard let realIdx = chapters.firstIndex(where: { $0.id == chapter.id }) else { return }
                            chapters[realIdx].title = newTitle
                        }
                    )
                )
                .textFieldStyle(.plain)
                .flowFont(.callout, weight: isActive ? .semibold : .regular)
                .lineLimit(1)

                if isMergeTarget {
                    Text(L("Zusammenführen"))
                        .appFont(size: 9.5, weight: .semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(accent.color))
                } else if isHovered || isActive {
                    HStack(spacing: 3) {
                        Button {
                            smartSplit(chapterID: chapter.id, parts: 2)
                        } label: {
                            Text(verbatim: "÷2")
                                .appFont(size: 10, weight: .semibold)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .help(L("Smart in 2 Teile teilen"))
                        .disabled(chapter.paragraphs.count < 2)

                        Button {
                            smartSplit(chapterID: chapter.id, parts: 3)
                        } label: {
                            Text(verbatim: "÷3")
                                .appFont(size: 10, weight: .semibold)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .help(L("Smart in 3 Teile teilen"))
                        .disabled(chapter.paragraphs.count < 3)

                        Menu {
                            if !SmartChapterSplitter.detectSubheadings(in: chapter.paragraphs).isEmpty {
                                Button(L("An Unterüberschriften teilen")) {
                                    splitChapterAtSubheadings(chapterID: chapter.id)
                                }
                            }
                            if index > 0 {
                                Button(L("Mit vorherigem zusammenführen")) {
                                    mergeChapterWithPrevious(index: index)
                                }
                            }
                            if index + 1 < chapters.count {
                                Button(L("Mit nächstem zusammenführen")) {
                                    mergeChapterWithPrevious(index: index + 1)
                                }
                            }
                            Button(L("Oberkapitel setzen …")) {
                                openGroupSheet(for: [chapter.id], initial: chapter.groupTitle ?? "")
                            }
                            if chapters.count > 1 {
                                Divider()
                                Button(L("Grenze entfernen (verbinden)"), role: .destructive) {
                                    if index > 0 {
                                        mergeChapterWithPrevious(index: index)
                                    } else {
                                        mergeChapterWithPrevious(index: 1)
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .appFont(size: 10, weight: .semibold)
                                .frame(width: 20, height: 18)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                    }
                    .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                if let group = chapter.groupTitle, !group.isEmpty {
                    Text(group)
                        .appFont(size: 9.5)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(verbatim: "·")
                        .appFont(size: 9.5)
                        .foregroundStyle(.tertiary)
                }
                Text(ChapterRowMinutes.label(chars: chapter.characterCount))
                    .appFont(size: 10)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer()
                Text(String(format: L("%d Abs."), chapter.paragraphs.count))
                    .appFont(size: 10)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            .padding(.leading, 34)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isMergeTarget
                      ? accent.color.opacity(0.18)
                      : (isActive ? accent.color.opacity(0.13)
                         : (isSelected ? accent.color.opacity(0.08)
                            : (isHovered ? Color.primary.opacity(0.04) : Color.clear))))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isMergeTarget ? accent.color : (isActive ? accent.color.opacity(0.55) : Color.clear),
                        lineWidth: isMergeTarget ? 1.8 : 1.1)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredChapterID = hovering ? chapter.id : (hoveredChapterID == chapter.id ? nil : hoveredChapterID)
        }
        .onTapGesture {
            handleChapterClick(index: index, id: chapter.id)
        }
        .draggable(chapter.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            mergeDropTargetID = nil
            guard let raw = items.first, let sourceID = UUID(uuidString: raw), sourceID != chapter.id else { return false }
            mergeDropped(sourceID: sourceID, into: chapter.id)
            return true
        } isTargeted: { targeted in
            mergeDropTargetID = targeted ? chapter.id : (mergeDropTargetID == chapter.id ? nil : mergeDropTargetID)
        }
    }

    private var multiSelectBar: some View {
        HStack(spacing: 8) {
            Text(String(format: L("%d markiert"), selectedIDs.count))
                .flowFont(.caption, weight: .semibold)
                .foregroundStyle(.tint)
                .monospacedDigit()
            Spacer()
            Button {
                mergeSelected()
            } label: {
                Label(L("Zusammenführen"), systemImage: "arrow.triangle.merge")
            }
            .buttonStyle(FlowButtonStyle(variant: .prominent, size: .small))

            Button {
                let firstGroup = chapters.first(where: { selectedIDs.contains($0.id) })?.groupTitle ?? ""
                openGroupSheet(for: selectedIDs, initial: firstGroup)
            } label: {
                Image(systemName: "folder.badge.plus")
            }
            .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
            .help(L("Gemeinsames Oberkapitel setzen …"))

            Button {
                selectedIDs = activeChapterID.map { [$0] } ?? []
            } label: {
                Image(systemName: "xmark")
                    .appFont(size: 10, weight: .bold)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(accent.color.opacity(0.08))
    }

    // MARK: - Right Column: Graphical Text & Boundary Inspector

    @ViewBuilder
    private var rightInspector: some View {
        if let idx = activeIndex, chapters.indices.contains(idx) {
            let ch = chapters[idx]
            let subheadings = Dictionary(
                uniqueKeysWithValues: SmartChapterSplitter.detectSubheadings(in: ch.paragraphs).map { ($0.paragraphIndex, $0) }
            )
            let prevChapter = idx > 0 ? chapters[idx - 1] : nil
            let nextChapter = idx + 1 < chapters.count ? chapters[idx + 1] : nil

            VStack(spacing: 0) {
                inspectorHeader(index: idx, chapter: ch, detectedSubheadingCount: subheadings.count)
                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // Previous chapter transition preview + movable top boundary
                        if let prevChapter {
                            adjacentPreviewSection(
                                label: String(format: L("Ende von Kapitel %d · %@"), idx, prevChapter.title),
                                paragraphs: Array(prevChapter.paragraphs.suffix(2))
                            )
                            movableBoundaryBar(
                                boundaryIndex: idx,
                                chapter: ch,
                                canShiftUp: prevChapter.paragraphs.count > 1,
                                canShiftDown: ch.paragraphs.count > 1
                            )
                        }

                        // Active chapter paragraphs with detected subheading markers & hoverable split dividers
                        ForEach(Array(ch.paragraphs.enumerated()), id: \.offset) { pIdx, text in
                            if pIdx > 0 {
                                if let sub = subheadings[pIdx] {
                                    subheadingSplitBanner(subheading: sub, chapterID: ch.id)
                                } else {
                                    hoverSplitDivider(paragraphIndex: pIdx, chapterID: ch.id)
                                }
                            }
                            Text(text)
                                .appFont(size: 14, design: .serif)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        // Movable bottom boundary + next chapter start preview
                        if let nextChapter {
                            movableBoundaryBar(
                                boundaryIndex: idx + 1,
                                chapter: nextChapter,
                                canShiftUp: ch.paragraphs.count > 1,
                                canShiftDown: nextChapter.paragraphs.count > 1
                            )
                            adjacentPreviewSection(
                                label: String(format: L("Beginn von Kapitel %d · %@"), idx + 2, nextChapter.title),
                                paragraphs: Array(nextChapter.paragraphs.prefix(2))
                            )
                        }
                    }
                    .padding(.vertical, 12)
                }
            }
        } else {
            EmptyStateCard(systemImage: "book.pages", title: "Kapitel auswählen")
        }
    }

    private func inspectorHeader(index: Int, chapter: EditableChapter, detectedSubheadingCount: Int) -> some View {
        HStack(spacing: 10) {
            Circle().fill(chapterColor(chapter)).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                TextField(
                    L("Kapitelname"),
                    text: Binding(
                        get: { chapters.indices.contains(index) ? chapters[index].title : chapter.title },
                        set: { newTitle in
                            guard chapters.indices.contains(index) else { return }
                            chapters[index].title = newTitle
                        }
                    )
                )
                .textFieldStyle(.plain)
                .appFont(size: 17, weight: .semibold, design: .serif)

                HStack(spacing: 8) {
                    Button {
                        openGroupSheet(for: [chapter.id], initial: chapter.groupTitle ?? "")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .appFont(size: 9.5)
                            Text((chapter.groupTitle?.isEmpty == false) ? (chapter.groupTitle ?? "") : L("Oberkapitel hinzufügen …"))
                                .appFont(size: 11)
                        }
                        .foregroundStyle(chapter.groupTitle?.isEmpty == false ? .primary : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)

                    Text("\(ChapterRowMinutes.label(chars: chapter.characterCount)) · \(chapter.characterCount) \(L("Zeichen"))")
                        .flowFont(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Spacer(minLength: 8)

            Button {
                smartSplit(chapterID: chapter.id, parts: 2)
            } label: {
                Text(verbatim: "÷2")
            }
            .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
            .help(L("Smart in 2 Teile teilen"))
            .disabled(chapter.paragraphs.count < 2)

            Button {
                smartSplit(chapterID: chapter.id, parts: 3)
            } label: {
                Text(verbatim: "÷3")
            }
            .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
            .help(L("Smart in 3 Teile teilen"))
            .disabled(chapter.paragraphs.count < 3)

            if detectedSubheadingCount > 0 {
                Button {
                    splitChapterAtSubheadings(chapterID: chapter.id)
                } label: {
                    Label(String(format: L("An %d Unterüberschriften teilen"), detectedSubheadingCount), systemImage: "scissors")
                }
                .buttonStyle(FlowButtonStyle(variant: .secondary, size: .small))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func adjacentPreviewSection(label: String, paragraphs: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .flowFont(.caption2, weight: .semibold)
                .foregroundStyle(.tertiary)
                .textCase(.uppercase)
                .tracking(0.6)
                .padding(.horizontal, 24)
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, text in
                Text(text)
                    .appFont(size: 13, design: .serif)
                    .foregroundStyle(.secondary.opacity(0.65))
                    .lineLimit(3)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 3)
            }
        }
        .padding(.vertical, 6)
    }

    /// Movable graphical chapter boundary bar between chapter `boundaryIndex - 1` and `boundaryIndex`.
    private func movableBoundaryBar(boundaryIndex: Int, chapter: EditableChapter, canShiftUp: Bool, canShiftDown: Bool) -> some View {
        let color = chapterColor(chapter)
        return HStack(spacing: 8) {
            Rectangle().fill(color.opacity(0.7)).frame(height: 2)
            HStack(spacing: 6) {
                Image(systemName: "scissors")
                    .appFont(size: 10, weight: .bold)
                    .foregroundStyle(color)
                Text(String(format: L("Grenze Kapitel %d: %@"), boundaryIndex + 1, chapter.title))
                    .flowFont(.caption, weight: .semibold)
                    .foregroundStyle(color)
                    .lineLimit(1)

                Button {
                    shiftBoundary(boundaryIndex: boundaryIndex, delta: -1)
                } label: {
                    Image(systemName: "arrow.up")
                        .appFont(size: 10, weight: .bold)
                        .frame(width: 22, height: 20)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .disabled(!canShiftUp)
                .help(L("Kapitelgrenze 1 Absatz nach oben verschieben"))

                Button {
                    shiftBoundary(boundaryIndex: boundaryIndex, delta: 1)
                } label: {
                    Image(systemName: "arrow.down")
                        .appFont(size: 10, weight: .bold)
                        .frame(width: 22, height: 20)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .disabled(!canShiftDown)
                .help(L("Kapitelgrenze 1 Absatz nach unten verschieben"))

                Button {
                    mergeChapterWithPrevious(index: boundaryIndex)
                } label: {
                    Image(systemName: "xmark.circle")
                        .appFont(size: 11)
                        .foregroundStyle(.red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help(L("Kapitelgrenze auflösen (zusammenführen)"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(0.11)))
            .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 1))
            .layoutPriority(1)

            Rectangle().fill(color.opacity(0.7)).frame(height: 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func subheadingSplitBanner(subheading: SmartChapterSplitter.DetectedSubheading, chapterID: UUID) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(accent.color.opacity(0.3)).frame(height: 1)
            Button {
                splitChapter(chapterID: chapterID, atParagraph: subheading.paragraphIndex, title: subheading.title)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .appFont(size: 10)
                    Text(L("Unterüberschrift erkannt · Hier teilen"))
                        .appFont(size: 10.5, weight: .semibold)
                    Image(systemName: "scissors")
                        .appFont(size: 10)
                }
                .foregroundStyle(.tint)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(accent.color.opacity(0.12)))
                .overlay(Capsule().stroke(accent.color.opacity(0.35), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            Rectangle().fill(accent.color.opacity(0.3)).frame(height: 1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }

    private func hoverSplitDivider(paragraphIndex: Int, chapterID: UUID) -> some View {
        let isHovered = hoveredSplitParagraph == paragraphIndex
        return Button {
            splitChapter(chapterID: chapterID, atParagraph: paragraphIndex, title: nil)
        } label: {
            HStack(spacing: 6) {
                Rectangle()
                    .fill(isHovered ? accent.color.opacity(0.55) : Color.secondary.opacity(0.16))
                    .frame(height: isHovered ? 1.5 : 1)
                if isHovered {
                    HStack(spacing: 4) {
                        Image(systemName: "scissors")
                            .appFont(size: 9.5)
                        Text(L("Hier neue Kapitelgrenze setzen"))
                            .appFont(size: 10, weight: .medium)
                    }
                    .foregroundStyle(.tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(accent.color.opacity(0.12)))
                }
                Rectangle()
                    .fill(isHovered ? accent.color.opacity(0.55) : Color.secondary.opacity(0.16))
                    .frame(height: isHovered ? 1.5 : 1)
            }
            .frame(height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .opacity(isHovered ? 1 : 0.35)
        .onHover { hovering in
            hoveredSplitParagraph = hovering ? paragraphIndex : (hoveredSplitParagraph == paragraphIndex ? nil : hoveredSplitParagraph)
        }
    }

    // MARK: - Interactions & State Mutations

    private func chapterColor(_ ch: EditableChapter) -> Color {
        Self.palette[abs(ch.colorIndex) % Self.palette.count]
    }

    private func pushUndo() {
        undoStack.append(chapters)
        if undoStack.count > 40 { undoStack.removeFirst() }
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        chapters = previous
        if let active = activeChapterID, !chapters.contains(where: { $0.id == active }) {
            activeChapterID = chapters.first?.id
        }
        selectedIDs = selectedIDs.filter { id in chapters.contains { $0.id == id } }
        if selectedIDs.isEmpty, let activeChapterID { selectedIDs = [activeChapterID] }
    }

    private func handleChapterClick(index: Int, id: UUID) {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if flags.contains(.command) {
            if selectedIDs.contains(id) {
                if selectedIDs.count > 1 { selectedIDs.remove(id) }
            } else {
                selectedIDs.insert(id)
            }
            activeChapterID = id
        } else if flags.contains(.shift), let currentIdx = activeIndex {
            let lower = min(currentIdx, index)
            let upper = max(currentIdx, index)
            selectedIDs = Set(chapters[lower...upper].map(\.id))
            activeChapterID = id
        } else {
            activeChapterID = id
            selectedIDs = [id]
        }
    }

    private func splitChapter(chapterID: UUID, atParagraph pIdx: Int, title: String?) {
        let updated = SmartChapterSplitter.splitEditable(chapters, chapterID: chapterID, atParagraph: pIdx, title: title)
        guard updated != chapters else { return }
        pushUndo()
        chapters = updated
        if let origIdx = chapters.firstIndex(where: { $0.id == chapterID }), origIdx + 1 < chapters.count {
            let newID = chapters[origIdx + 1].id
            activeChapterID = newID
            selectedIDs = [newID]
        }
    }

    private func smartSplit(chapterID: UUID, parts: Int) {
        guard let idx = chapters.firstIndex(where: { $0.id == chapterID }) else { return }
        let ch = chapters[idx]
        let asChapter = Chapter(
            id: ch.id,
            title: ch.title,
            groupTitle: ch.groupTitle,
            rawText: ch.joinedText,
            cleanedText: ch.joinedText,
            order: idx
        )
        let splitResult = SmartChapterSplitter.split(chapter: asChapter, into: parts)
        guard splitResult.count > 1 else { return }
        pushUndo()
        let replacements = splitResult.enumerated().map { offset, piece in
            EditableChapter(
                id: offset == 0 ? ch.id : UUID(),
                title: piece.title,
                groupTitle: ch.groupTitle,
                paragraphs: SmartChapterSplitter.paragraphs(of: piece.cleanedText),
                colorIndex: (ch.colorIndex + offset) % Self.palette.count,
                includeInNarration: ch.includeInNarration,
                matterKind: ch.matterKind
            )
        }
        chapters.replaceSubrange(idx...idx, with: replacements)
        activeChapterID = replacements.first?.id
        selectedIDs = replacements.first.map { [$0.id] } ?? []
    }

    private func splitChapterAtSubheadings(chapterID: UUID) {
        guard let idx = chapters.firstIndex(where: { $0.id == chapterID }) else { return }
        let ch = chapters[idx]
        let asChapter = Chapter(
            id: ch.id,
            title: ch.title,
            groupTitle: ch.groupTitle,
            rawText: ch.joinedText,
            cleanedText: ch.joinedText,
            order: idx
        )
        let splitResult = SmartChapterSplitter.splitAtDetectedSubheadings(chapter: asChapter)
        guard splitResult.count > 1 else { return }
        pushUndo()
        let replacements = splitResult.enumerated().map { offset, piece in
            EditableChapter(
                id: offset == 0 ? ch.id : UUID(),
                title: piece.title,
                groupTitle: ch.groupTitle,
                paragraphs: SmartChapterSplitter.paragraphs(of: piece.cleanedText),
                colorIndex: (ch.colorIndex + offset) % Self.palette.count,
                includeInNarration: ch.includeInNarration,
                matterKind: ch.matterKind
            )
        }
        chapters.replaceSubrange(idx...idx, with: replacements)
        activeChapterID = replacements.first?.id
        selectedIDs = replacements.first.map { [$0.id] } ?? []
    }

    private func splitAllAtSubheadings() {
        var next: [EditableChapter] = []
        var changed = false
        for (idx, ch) in chapters.enumerated() {
            let asChapter = Chapter(id: ch.id, title: ch.title, groupTitle: ch.groupTitle, rawText: ch.joinedText, cleanedText: ch.joinedText, order: idx)
            let pieces = SmartChapterSplitter.splitAtDetectedSubheadings(chapter: asChapter)
            if pieces.count > 1 {
                changed = true
                for (offset, p) in pieces.enumerated() {
                    next.append(EditableChapter(
                        id: offset == 0 ? ch.id : UUID(),
                        title: p.title,
                        groupTitle: ch.groupTitle,
                        paragraphs: SmartChapterSplitter.paragraphs(of: p.cleanedText),
                        colorIndex: (next.count) % Self.palette.count,
                        includeInNarration: ch.includeInNarration,
                        matterKind: ch.matterKind
                    ))
                }
            } else {
                next.append(ch)
            }
        }
        guard changed else { return }
        pushUndo()
        chapters = next
    }

    private func mergeChapterWithPrevious(index: Int) {
        guard index > 0, index < chapters.count else { return }
        let pair: Set<UUID> = [chapters[index - 1].id, chapters[index].id]
        let (updated, mergedID) = SmartChapterSplitter.mergeEditable(chapters, ids: pair)
        guard updated != chapters else { return }
        pushUndo()
        chapters = updated
        if let mergedID {
            activeChapterID = mergedID
            selectedIDs = [mergedID]
        }
    }

    private func mergeSelected() {
        let (updated, mergedID) = SmartChapterSplitter.mergeEditable(chapters, ids: selectedIDs)
        guard updated != chapters else { return }
        pushUndo()
        chapters = updated
        if let mergedID {
            activeChapterID = mergedID
            selectedIDs = [mergedID]
        }
    }

    private func mergeDropped(sourceID: UUID, into targetID: UUID) {
        let updated = SmartChapterSplitter.mergeEditable(chapters, sourceID: sourceID, into: targetID)
        guard updated != chapters else { return }
        pushUndo()
        chapters = updated
        activeChapterID = targetID
        selectedIDs = [targetID]
    }

    private func moveChapter(sourceID: UUID, toIndex destination: Int) {
        let updated = SmartChapterSplitter.moveEditable(chapters, sourceID: sourceID, toIndex: destination)
        guard updated != chapters else { return }
        pushUndo()
        chapters = updated
    }

    private func shiftBoundary(boundaryIndex: Int, delta: Int) {
        let updated = SmartChapterSplitter.shiftBoundary(chapters, boundaryIndex: boundaryIndex, delta: delta)
        guard updated != chapters else { return }
        pushUndo()
        chapters = updated
    }

    private func openGroupSheet(for ids: Set<UUID>, initial: String) {
        groupSheetTargetIDs = ids
        groupSheetText = initial
        showGroupSheet = true
    }

    private func applyGroupTitle(_ raw: String, to ids: Set<UUID>) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: String? = trimmed.isEmpty ? nil : trimmed
        pushUndo()
        for idx in chapters.indices where ids.contains(chapters[idx].id) {
            chapters[idx].groupTitle = value
        }
    }

    private func inferGroupsFromNumbering() {
        let asChapters = chapters.enumerated().map { idx, ch in
            Chapter(id: ch.id, title: ch.title, groupTitle: ch.groupTitle, rawText: ch.joinedText, cleanedText: ch.joinedText, order: idx)
        }
        let grouped = SmartChapterSplitter.inferGroupsFromNumbering(chapters: asChapters)
        let changed = zip(chapters, grouped).contains { $0.groupTitle != $1.groupTitle }
        guard changed else { return }
        pushUndo()
        for idx in chapters.indices {
            chapters[idx].groupTitle = grouped[idx].groupTitle
        }
    }

    private func evenSplitAll(targetChars: Int) {
        let allParagraphs = chapters.flatMap(\.paragraphs)
        guard !allParagraphs.isEmpty else { return }
        let fullText = allParagraphs.joined(separator: "\n\n")
        let dummy = Chapter(title: book.title.isEmpty ? L("Kapitel") : book.title, rawText: fullText, cleanedText: fullText, order: 0)
        let parts = max(1, Int(round(Double(fullText.count) / Double(max(2000, targetChars)))))
        let pieces = SmartChapterSplitter.split(chapter: dummy, into: parts)
        pushUndo()
        chapters = pieces.enumerated().map { idx, piece in
            EditableChapter(
                title: piece.title,
                groupTitle: nil,
                paragraphs: SmartChapterSplitter.paragraphs(of: piece.cleanedText),
                colorIndex: idx % Self.palette.count
            )
        }
        activeChapterID = chapters.first?.id
        selectedIDs = activeChapterID.map { [$0] } ?? []
    }

    private func mergeAllIntoOne() {
        guard chapters.count > 1 else { return }
        let allIDs = Set(chapters.map(\.id))
        let (updated, mergedID) = SmartChapterSplitter.mergeEditable(chapters, ids: allIDs)
        pushUndo()
        chapters = updated
        if let mergedID {
            activeChapterID = mergedID
            selectedIDs = [mergedID]
        }
    }

    private func resetToOriginal() {
        guard chapters != originalSnapshot else { return }
        pushUndo()
        chapters = originalSnapshot
        activeChapterID = targetChapterID ?? chapters.first?.id
        selectedIDs = activeChapterID.map { [$0] } ?? []
    }

    // MARK: - Load & Save

    private func loadFromBook() {
        guard chapters.isEmpty else { return }
        let loaded = Self.buildEditableChapters(from: book)
        chapters = loaded
        originalSnapshot = loaded
        undoStack = []
        let initialID = targetChapterID.flatMap { tid in loaded.first(where: { $0.id == tid })?.id } ?? loaded.first?.id
        activeChapterID = initialID
        selectedIDs = initialID.map { [$0] } ?? []
    }

    private func applyChanges() {
        var updated = book
        updated.chapters = chapters.enumerated().map { idx, ch in
            let text = ch.joinedText
            var out = Chapter(
                id: ch.id,
                title: ch.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? String(format: L("Kapitel %d"), idx + 1)
                    : ch.title,
                groupTitle: ch.groupTitle,
                rawText: text,
                cleanedText: text,
                order: idx
            )
            out.includeInNarration = ch.includeInNarration
            out.matterKind = ch.matterKind
            return out
        }
        if updated.status == .needsReview, updated.mode == .transcription, updated.sourceChapters != nil {
            updated.sourceChapters = updated.chapters
        }
        libraryStore.upsert(updated)
        dismiss()
    }
}

private enum ChapterRowMinutes {
    static func label(chars: Int) -> String {
        let minutes = Double(chars) / 1000.0
        if minutes < 1 { return L("< 1 Min.") }
        if minutes >= 90 { return String(format: L("%d Std. %d Min."), Int(minutes) / 60, Int(minutes) % 60) }
        return String(format: L("%d Min."), Int(minutes.rounded()))
    }
}
