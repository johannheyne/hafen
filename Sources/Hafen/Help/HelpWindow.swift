import SwiftUI

/// Hilfefenster: Inhaltsverzeichnis (Kapitel → Themen) mit Suche links, Artikel rechts.
struct HelpWindow: View {
    static let id = "help"

    @EnvironmentObject private var engine: Engine
    @ObservedObject var navigator: HelpNavigator
    @Environment(\.appTheme) private var theme
    @State private var sidebarEmphasized = false

    private var chapters: [HelpChapter] { HelpCatalog.search(navigator.searchText) }

    var body: some View {
        NavigationSplitView {
            List(selection: $navigator.selection) {
                ForEach(chapters) { chapter in
                    Section(chapter.title) {
                        ForEach(chapter.topics) { topic in
                            Text(topic.title)
                                .tag(topic.id)
                                .sidebarSelectionBackground(isSelected: navigator.selection == topic.id,
                                                            emphasized: sidebarEmphasized)
                        }
                    }
                }
            }
            .background(SidebarSelectionAccessor(theme: theme, emphasized: $sidebarEmphasized))
            .overlay {
                if chapters.isEmpty {
                    ContentUnavailableView.search(text: navigator.searchText)
                }
            }
            .searchable(text: $navigator.searchText, placement: .sidebar, prompt: "Search help")
            .navigationSplitViewColumnWidth(min: 220, ideal: 270)
            .themedSidebarBackground()
        } detail: {
            if let id = navigator.selection, let topic = HelpCatalog.topic(id) {
                HelpArticleView(topic: topic) { navigator.show($0) }
                    .id(topic.id)
            } else {
                ContentUnavailableView("No Topic Selected", systemImage: "book")
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                let on = engine.settings.showHelpButtons
                Button {
                    engine.setShowHelpButtons(!on)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: on ? "info.circle.fill" : "info.circle")
                        if on { Text("Info Buttons: On") } else { Text("Info Buttons: Off") }
                    }
                }
                .help("Turn info buttons on or off")
            }
        }
    }
}

/// Ein Hilfeartikel mit „Siehe auch“.
private struct HelpArticleView: View {
    let topic: HelpTopic
    let onSelect: (HelpTopic.ID) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let chapter = HelpCatalog.chapter(of: topic.id) {
                    Text(chapter.title.uppercased())
                        .font(.appCaption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(topic.title)
                    .font(.largeTitle.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                HelpArticleBody(topic: topic)
                let related = topic.related.compactMap(HelpCatalog.topic)
                if !related.isEmpty {
                    Divider().padding(.top, 8)
                    Text("See Also").font(.headline)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(related) { other in
                            Button { onSelect(other.id) } label: {
                                Label(other.title, systemImage: "arrow.right.circle")
                            }
                            .buttonStyle(.link)
                        }
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 680, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .themedContentBackground()
    }
}
