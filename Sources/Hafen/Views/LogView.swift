import SwiftUI

struct LogView: View {
    @State private var files: [URL] = []
    @State private var selected: URL?
    @State private var content = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Log", selection: $selected) {
                    ForEach(files, id: \.self) { Text($0.deletingPathExtension().lastPathComponent).tag(Optional($0)) }
                }
                .frame(maxWidth: 320)
                Spacer()
                Button("Refresh", action: reload)
                Button("Clear", action: clearSelected)
                    .disabled(selected == nil || content.isEmpty)
                Button("Clear All", action: clearAll)
                    .disabled(files.isEmpty)
                Button("Show in Finder") {
                    NSWorkspace.shared.selectFile(selected?.path, inFileViewerRootedAtPath: Paths.logs.path)
                }
                HelpButton(.logs)
            }
            .padding(10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    Text(content.isEmpty ? String(localized: "(empty)") : content)
                        .font(.appCaption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: content) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .themedContentBackground()
        .onAppear(perform: reload)
        .onChange(of: selected) { loadContent() }
    }

    private func clearSelected() {
        guard let url = selected else { return }
        try? Data().write(to: url)
        loadContent()
    }

    private func clearAll() {
        for url in files { try? Data().write(to: url) }
        loadContent()
    }

    private func reload() {
        files = ((try? FileManager.default.contentsOfDirectory(at: Paths.logs, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if selected == nil || !files.contains(selected!) { selected = files.first }
        loadContent()
    }

    /// Zeigt die letzten ~200 KB der Datei.
    private func loadContent() {
        guard let url = selected, let handle = try? FileHandle(forReadingFrom: url) else { content = ""; return }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > 200_000 ? size - 200_000 : 0
        try? handle.seek(toOffset: start)
        content = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
    }
}
