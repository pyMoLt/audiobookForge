import Foundation

enum DocumentImportService {
    static func importDocument(at url: URL, settings: AppSettings) async throws -> BookProject {
        guard let extractor = DocumentExtractorFactory.extractor(for: url, settings: settings) else {
            throw DocumentExtractionError.unsupportedFormat(url.pathExtension)
        }

        let extracted = try await extractor.extract(from: url)

        var processedChapters = extracted.chapters
        if settings.excludeBackMatterSections {
            processedChapters = ChapterPostProcessor.filterBackMatter(processedChapters)
        }
        let minimumChapterCharacters = settings.minimumChapterCharacters(for: settings.defaultDocumentType)
        processedChapters = ChapterPostProcessor.mergeUndersizedChapters(processedChapters, minimumCharacters: minimumChapterCharacters)

        let sourceType: SourceDocumentType = url.pathExtension.lowercased() == "epub" ? .epub : .pdf
        var rawChapters = processedChapters.enumerated().map { index, chapter in
            Chapter(
                title: chapter.title,
                groupTitle: chapter.groupTitle,
                rawText: chapter.text,
                cleanedText: chapter.text,
                order: index
            )
        }

        // Universal semantic auto-splitting:
        // 1. Single monolithic chapter (unformatted text, PDF without outline/headings):
        //    split at detected subheadings first, else balanced paragraph cuts.
        // 2. Oversized individual chapters (e.g. an EPUB packed into 2 giant parts or
        //    a long chapter > autoSplitMaxChapterCharacters): split semantically using
        //    SmartChapterSplitter while keeping the parent chapter as groupTitle when
        //    split into multiple sub-sections.
        let rawCountBeforeAutoSplit = rawChapters.count
        if settings.autoSplitEnabled {
            rawChapters = applySmartAutoSplit(
                chapters: rawChapters,
                targetCharacters: max(3000, settings.autoSplitTargetCharacters),
                maxChapterCharacters: settings.autoSplitMaxChapterCharacters
            )
        }
        let didAutoSplit = rawChapters.count > rawCountBeforeAutoSplit

        let targetSize = didAutoSplit
            ? min(settings.targetChapterCharacters, max(3000, settings.autoSplitTargetCharacters))
            : settings.targetChapterCharacters
        var initialChapters = (!didAutoSplit && settings.minimumChapterCharacters > 0 && targetSize > 0)
            ? ChapterRebundler.rebundle(chapters: rawChapters, targetCharacters: targetSize)
            : rawChapters

        // Apply smart hierarchy policy: keep or infer Oberkapitel only for large
        // multi-section works; keep standard papers and shorter books cleanly flat.
        initialChapters = ChapterHierarchyPolicy.apply(to: initialChapters, documentType: settings.defaultDocumentType)

        // Document-role classification: TOC/front-matter chapters get a skippable
        // suggestion in Review (always overridable by the user).
        for chapterIndex in initialChapters.indices {
            initialChapters[chapterIndex].matterKind = FrontBackMatterClassifier.classify(
                title: initialChapters[chapterIndex].title,
                text: initialChapters[chapterIndex].cleanedText
            )
            // Numbering helps the eye, not the ear.
            initialChapters[chapterIndex].title = ListNumberingFilter.cleanedTitle(initialChapters[chapterIndex].title)
        }

        // Sentence-boundary repair across chapter splits so mid-sentence fragments
        // move cleanly back to their predecessor.
        initialChapters = ChapterBoundaryRepair.repairBoundaries(chapters: initialChapters)

        let detectedLanguage = LanguageDetector.detectLanguageCode(chapterTexts: extracted.chapters.map(\.text))
        let suggestion = LanguageDetector.suggestEngineAndVoice(languageCode: detectedLanguage, settings: settings)

        var note = sourceType == .pdf ? "Erstellt aus PDF" : "Erstellt aus EPUB"
        note += " via \(suggestion.engine.displayName)"
        if extracted.usedOCR {
            note += " (Text via OCR erkannt)"
        }

        return BookProject(
            title: extracted.suggestedTitle,
            author: extracted.suggestedAuthor,
            sourceType: sourceType,
            sourceURL: url,
            chapters: initialChapters,
            documentType: settings.defaultDocumentType,
            rawImportedChapters: rawChapters,
            targetChapterCharacters: targetSize,
            summarizationBudget: settings.summarizationChunkCharacterBudget(for: settings.defaultDocumentType),
            outputFormat: settings.defaultOutputFormat,
            engineID: suggestion.engine,
            voice: suggestion.voice,
            speechSpeed: settings.defaultSpeed(for: suggestion.engine),
            detectedLanguageCode: detectedLanguage,
            sourceNote: note,
            coverImageData: extracted.coverImageData.flatMap { ImageConversion.toJPEG($0) },
            detectedImageCount: extracted.detectedImageCount
        )
    }

    /// Splits monolithic documents or overly long chapters along detected
    /// subheadings / plausible paragraph boundaries.
    static func applySmartAutoSplit(
        chapters: [Chapter],
        targetCharacters: Int,
        maxChapterCharacters: Int
    ) -> [Chapter] {
        guard !chapters.isEmpty else { return chapters }

        // Case 1: Single monolithic block — prefer subheading split if enough
        // subheadings exist, otherwise balanced semantic split via SmartChapterSplitter.
        if chapters.count == 1 {
            let only = chapters[0]
            let visibleLen = ChapterRebundler.visibleLength(only.cleanedText)
            guard visibleLen > targetCharacters else { return chapters }
            let bySubheadings = SmartChapterSplitter.splitAtDetectedSubheadings(chapter: only, minimumPartCharacters: 600)
            if bySubheadings.count >= 2 {
                // Further subdivide any remaining oversized subheading piece.
                let refined = subdivideOversized(bySubheadings, targetCharacters: targetCharacters, maxChapterCharacters: max(maxChapterCharacters, targetCharacters * 2))
                return renumbered(refined)
            }
            let parts = max(2, Int(round(Double(visibleLen) / Double(targetCharacters))))
            let split = SmartChapterSplitter.split(chapter: only, into: parts)
            return renumbered(split)
        }

        // Case 2: Multiple chapters where individual chapters are unusually long.
        guard maxChapterCharacters > 0 else { return chapters }
        return renumbered(subdivideOversized(chapters, targetCharacters: targetCharacters, maxChapterCharacters: maxChapterCharacters))
    }

    private static func subdivideOversized(_ chapters: [Chapter], targetCharacters: Int, maxChapterCharacters: Int) -> [Chapter] {
        var result: [Chapter] = []
        for chapter in chapters {
            let visibleLen = ChapterRebundler.visibleLength(chapter.cleanedText)
            guard maxChapterCharacters > 0, visibleLen > maxChapterCharacters else {
                result.append(chapter)
                continue
            }
            let parts = max(2, Int(round(Double(visibleLen) / Double(max(targetCharacters, 3000)))))
            let pieces = SmartChapterSplitter.split(chapter: chapter, into: parts)
            if pieces.count > 1 {
                let parentGroup = chapter.groupTitle ?? chapter.title
                for var piece in pieces {
                    if pieces.count >= 3, piece.groupTitle == nil {
                        piece.groupTitle = parentGroup
                    }
                    result.append(piece)
                }
            } else {
                result.append(chapter)
            }
        }
        return result
    }

    private static func renumbered(_ chapters: [Chapter]) -> [Chapter] {
        chapters.enumerated().map { idx, ch in
            var copy = ch
            copy.order = idx
            return copy
        }
    }
}
