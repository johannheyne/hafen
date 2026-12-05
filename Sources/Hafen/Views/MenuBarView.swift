import SwiftUI
import AppKit

/// Menü des Symbols in der Menüleiste: Server steuern und Projekte öffnen, ohne das Hauptfenster.
struct MenuBarView: View {
    @EnvironmentObject var engine: Engine
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(engine.busy ?? (engine.isRunning ? String(localized: "Servers running") : String(localized: "Servers stopped")))
        Button(engine.isRunning ? "Stop All Servers" : "Start All Servers") {
            Task { engine.isRunning ? await engine.stopAll() : await engine.startAll() }
        }
        .disabled(engine.busy != nil)

        Divider()

        let enabled = engine.projects.filter(\.enabled)
        if enabled.isEmpty {
            Text("No Active Projects")
        }
        ForEach(enabled) { project in
            Menu {
                Button("Open in Browser") { engine.open(project) }
                    .disabled(!engine.isServed(project))
                if engine.isServed(project) {
                    Button("Stop") { Task { await engine.stop(project) } }
                } else {
                    Button("Start") { Task { await engine.start(project) } }
                }
                Button("Show Folder in Finder") { engine.revealInFinder(project.documentRoot) }
                if project.database != nil {
                    Button("Open Database in Adminer") { engine.openDatabase(project) }
                        .disabled(!engine.isRunning || engine.adminerSite == nil)
                }
            } label: {
                Text((engine.isServed(project) ? "● " : "○ ") + project.name)
            }
            .disabled(engine.busy != nil)
        }

        Divider()

        if engine.mailpitActive {
            Button("Show Mail") { engine.openMailpit() }
                .disabled(!engine.processes.isRunning(MailpitService.processName))
        }
        if engine.adminerInstalled {
            Button("All Databases (Adminer)") { engine.openDatabase(nil) }
                .disabled(!engine.isRunning || engine.adminerSite == nil)
        }
        Button("Hafen Help") {
            openWindow(id: HelpWindow.id)
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Open Hafen") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button("Quit Hafen") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
