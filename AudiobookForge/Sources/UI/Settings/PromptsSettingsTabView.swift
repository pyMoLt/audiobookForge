import SwiftUI
import AppKit

/// Prompt templates for summaries and image descriptions with a Standard/Custom
/// switch and live syntax highlighting for `{{placeholders}}` and `## ` headings.
struct PromptsSettingsTabView: View {
    @Environment(SettingsStore.self) private var settingsStore
    @Environment(\.flowAccent) private var accent

    var body: some View {
        @Bindable var store = settingsStore
        let isCustom = store.settings.promptTemplates.useCustomTemplates

        VStack(alignment: .leading, spacing: 14) {
            PillRow(
                title: "Vorlagen-Modus",
                subtitle: isCustom
                    ? "Verwendet deine eigenen Vorlagen unten. Platzhalter wie {{text}} oder {{caption}} sind farblich markiert."
                    : "Verwendet die geprüften Standard-Vorlagen der App (deine eigenen Entwürfe bleiben beim Umschalten erhalten)."
            ) {
                SegmentedPills(
                    selection: $store.settings.promptTemplates.useCustomTemplates,
                    options: [
                        PillOption(value: false, label: "Standard"),
                        PillOption(value: true, label: "Eigene Vorlagen"),
                    ],
                    size: .small
                )
            }

            promptCard(
                title: "System-Prompt",
                note: "Hörbuch-Regeln (Zahlen als Wörter, keine Quellenverweise …). Das Modell setzt „## Zwischenüberschriften“ an Themenwechseln — daraus entstehen die KI-Kapitel; das Format „## “ bitte beibehalten.",
                text: isCustom
                    ? $store.settings.promptTemplates.systemPrompt
                    : .constant(PromptTemplates.defaultSystemPrompt),
                editable: isCustom,
                height: 170
            )
            promptCard(
                title: "Nutzer-Prompt",
                note: "Platzhalter: {{text}}, {{title}}. Ein Aufruf kann mehrere Original-Kapitel gebündelt enthalten.",
                text: isCustom
                    ? $store.settings.promptTemplates.userPromptTemplate
                    : .constant(PromptTemplates.defaultUserPromptTemplate),
                editable: isCustom,
                height: 120
            )
            promptCard(
                title: "Bildbeschreibung · Vorlesen",
                note: "Platzhalter: {{caption}}, {{language}}. Antwort „SKIP“ überspringt das Bild.",
                text: isCustom
                    ? $store.settings.promptTemplates.visionPrompt
                    : .constant(PromptTemplates.defaultVisionPrompt),
                editable: isCustom,
                height: 130
            )
            promptCard(
                title: "Bildbeschreibung · Zusammenfassung",
                note: "Kürzere Beschreibung, die der Zusammenfassung an der Bildstelle mitgegeben wird (Platzhalter: {{caption}}, {{language}}).",
                text: isCustom
                    ? $store.settings.promptTemplates.visionPromptShort
                    : .constant(PromptTemplates.defaultVisionPromptShort),
                editable: isCustom,
                height: 110
            )

            if isCustom {
                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        var reset = PromptTemplates()
                        reset.useCustomTemplates = true
                        settingsStore.settings.promptTemplates = reset
                    } label: {
                        Label("Eigene Vorlagen auf Standard zurücksetzen", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(FlowButtonStyle(variant: .destructive, size: .small))
                }
            }
        }
    }

    private func promptCard(title: String, note: String, text: Binding<String>, editable: Bool, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L(title)).flowFont(.body, weight: .semibold)
                Spacer()
                if !editable {
                    StatusBadge(text: L("Standard"), tint: .secondary)
                }
            }
            Text(L(note)).flowFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HighlightedPromptEditor(text: text, isEditable: editable, accentColor: NSColor(accent.textColor))
                .frame(minHeight: height, maxHeight: height + 80)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(editable ? 0.045 : 0.025)))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(editable ? 0.08 : 0.04), lineWidth: 1)
                )
        }
        .padding(18)
        .flowSurface(cornerRadius: Theme.Radius.row)
    }
}

/// AppKit NSTextView editor that syntax-highlights prompt template placeholders
/// (`{{text}}`, `{{title}}`, `{{caption}}`, `{{language}}`) and `## ` heading cues
/// live while preserving cursor position, selection, and native undo/redo.
struct HighlightedPromptEditor: NSViewRepresentable {
    @Binding var text: String
    var isEditable: Bool
    var accentColor: NSColor

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.string = text

        scrollView.documentView = textView
        Self.applyHighlighting(to: textView, accent: accentColor, dimmed: !isEditable)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.isEditable = isEditable
        if textView.string != text {
            let selection = textView.selectedRange()
            textView.string = text
            Self.applyHighlighting(to: textView, accent: accentColor, dimmed: !isEditable)
            let clampedLoc = min(selection.location, (text as NSString).length)
            textView.setSelectedRange(NSRange(location: clampedLoc, length: 0))
        } else {
            Self.applyHighlighting(to: textView, accent: accentColor, dimmed: !isEditable)
        }
    }

    static func applyHighlighting(to textView: NSTextView, accent: NSColor, dimmed: Bool) {
        guard let storage = textView.textStorage else { return }
        let full = storage.string as NSString
        let fullRange = NSRange(location: 0, length: full.length)
        let baseFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
        let baseColor = dimmed ? NSColor.secondaryLabelColor : NSColor.labelColor

        storage.beginEditing()
        storage.setAttributes([
            .font: baseFont,
            .foregroundColor: baseColor,
        ], range: fullRange)

        // Highlight `{{placeholder}}` tokens with accent foreground and soft tinted pill background.
        if let placeholderRegex = try? NSRegularExpression(pattern: #"\{\{[a-zA-Z0-9_]+\}\}"#) {
            let matches = placeholderRegex.matches(in: storage.string, range: fullRange)
            for match in matches {
                storage.addAttributes([
                    .font: boldFont,
                    .foregroundColor: accent,
                    .backgroundColor: accent.withAlphaComponent(0.14),
                ], range: match.range)
            }
        }

        // Highlight literal "## " heading instruction markers gently.
        if let headingRegex = try? NSRegularExpression(pattern: #"##\s+"#) {
            let matches = headingRegex.matches(in: storage.string, range: fullRange)
            for match in matches {
                storage.addAttributes([
                    .font: boldFont,
                    .foregroundColor: NSColor.systemOrange,
                    .backgroundColor: NSColor.systemOrange.withAlphaComponent(0.12),
                ], range: match.range)
            }
        }
        storage.endEditing()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: HighlightedPromptEditor

        init(_ parent: HighlightedPromptEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let updated = textView.string
            if parent.text != updated {
                parent.text = updated
            }
            HighlightedPromptEditor.applyHighlighting(to: textView, accent: parent.accentColor, dimmed: !parent.isEditable)
        }
    }
}
