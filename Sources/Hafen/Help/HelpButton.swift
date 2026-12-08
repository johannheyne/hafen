import SwiftUI
import AppKit

/// Kleiner ⓘ-Button neben einer Einstellung. Nur sichtbar, wenn die Info-Buttons eingeschaltet sind;
/// ein Klick zeigt die Erklärung des Themas im Popover, „In der Hilfe öffnen“ dasselbe Thema im Hilfefenster.
struct HelpButton: View {
    @EnvironmentObject private var engine: Engine
    @Environment(\.openWindow) private var openWindow
    @State private var shown = false
    let topic: HelpTopic.ID

    init(_ topic: HelpTopic.ID) { self.topic = topic }

    var body: some View {
        if engine.settings.showHelpButtons, let content = HelpCatalog.topic(topic) {
            Button { shown.toggle() } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                    .imageScale(.medium)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(content.title)
            .accessibilityLabel(Text(content.title))
            .popover(isPresented: $shown, arrowEdge: .trailing) {
                HelpPopover(topic: content) {
                    shown = false
                    openInHelp()
                }
            }
        }
    }

    private func openInHelp() {
        engine.help.show(topic)
        openWindow(id: HelpWindow.id)
        NSApp.activate(ignoringOtherApps: true)
    }
}

extension View {
    /// Setzt einen Info-Button rechts neben das Element (nur bei eingeschalteten Info-Buttons).
    func infoButton(_ topic: HelpTopic.ID) -> some View {
        modifier(InfoButtonModifier(topic: topic))
    }
}

private struct InfoButtonModifier: ViewModifier {
    @EnvironmentObject private var engine: Engine
    let topic: HelpTopic.ID

    func body(content: Content) -> some View {
        if engine.settings.showHelpButtons {
            HStack(spacing: 6) {
                content
                HelpButton(topic)
            }
        } else {
            content
        }
    }
}

/// Inhalt des Popovers: Titel, Erklärung (scrollbar, auswählbar) und Link ins Hilfefenster.
private struct HelpPopover: View {
    let topic: HelpTopic
    let openInHelp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(topic.title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    HelpArticleBody(topic: topic, compact: true)
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .frame(minHeight: 120, maxHeight: 420)
            Divider()
            HStack {
                Spacer()
                Button(action: openInHelp) {
                    Label("Open in Help", systemImage: "book")
                }
                .buttonStyle(.link)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 400)
        .themedPopoverBackground()
    }
}

/// Text eines Hilfethemas (Kurzfassung und Absätze), gemeinsam für Popover und Hilfefenster.
struct HelpArticleBody: View {
    let topic: HelpTopic
    /// Kleinere Schrift (Popover).
    var compact = false

    private var bodyFont: Font { compact ? .appCallout : .appBody }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            Text(Self.markdown(topic.summary))
                .font(bodyFont.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(topic.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let text):
                    Text(Self.markdown(text))
                        .font(compact ? .appCallout.weight(.semibold) : .title3.weight(.semibold))
                        .padding(.top, compact ? 2 : 6)
                        .fixedSize(horizontal: false, vertical: true)
                case .paragraph(let text):
                    Text(Self.markdown(text))
                        .font(bodyFont)
                        .fixedSize(horizontal: false, vertical: true)
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "•")
                        Text(Self.markdown(text)).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(bodyFont)
                    .padding(.leading, compact ? 2 : 6)
                case .code(let code, let caption):
                    HelpCodeBlock(code: code, caption: caption, compact: compact)
                }
            }
        }
        .lineSpacing(compact ? 1 : 2)
    }

    /// Inline-Markdown (**fett**, `Code`); bei einem Fehler der reine Text.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// Code-Block der Hilfe: dicktengleich, auswählbar, waagerecht scrollbar (lange Zeilen werden nicht umbrochen),
/// mit dezentem Hintergrund und optionalem Dateinamen darüber.
private struct HelpCodeBlock: View {
    let code: String
    let caption: String?
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption {
                Text(verbatim: caption)
                    .font(.system(size: compact ? 11 : 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            ScrollView(.horizontal) {
                Text(verbatim: code)
                    .font(.system(size: compact ? 11 : 12.5, design: .monospaced))
                    .lineSpacing(1)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, compact ? 8 : 12)
                    .padding(.vertical, compact ? 6 : 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.1)))
        }
        .padding(.vertical, compact ? 0 : 2)
    }
}
