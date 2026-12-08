import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var engine: Engine?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Nötig, wenn die App per `swift run` ohne Bundle gestartet wird.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Läuft gerade ein Installationsvorgang, fragt Hafen nach, statt ihn mittendrin abzuwürgen.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let engine, let task = engine.setupTask, task.error == nil else { return .terminateNow }
            // Abbruch läuft schon (Antwort per reply(toApplicationShouldTerminate:) folgt) – erneutes ⌘Q ignorieren.
            if engine.quitting { return .terminateCancel }

            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.icon = NSApp.applicationIconImage
            alert.messageText = String(localized: "An installation is still running")
            alert.informativeText = task.title + "\n\n"
                + String(localized: "If you quit now, the process will be cancelled and the component may be left incomplete. You can repair it in Setup afterwards.")
            alert.addButton(withTitle: String(localized: "Quit When Finished"))   // Return
            alert.addButton(withTitle: String(localized: "Cancel and Quit"))
            let dontQuit = alert.addButton(withTitle: String(localized: "Don’t Quit"))
            dontQuit.keyEquivalent = "\u{1b}"
            // Bewusst kein `hasDestructiveAction`: rote Schrift ist im Dark Mode schlecht lesbar.

            switch alert.runModal() {
            case .alertFirstButtonReturn:
                // Die Engine beendet die App selbst, sobald der Vorgang erfolgreich fertig ist.
                engine.quitAfterSetupTask = true
                return .terminateCancel
            case .alertSecondButtonReturn:
                engine.quitting = true
                DispatchQueue.global(qos: .userInitiated).async {
                    Shell.interruptAll()
                    // Die Main-Queue wird auch im Runloop-Modus des Wartens auf die Antwort abgearbeitet.
                    DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) }
                }
                return .terminateLater
            default:
                return .terminateCancel
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { engine?.stopAllSync() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct HafenApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var engine = Engine()

    var body: some Scene {
        Window("Hafen", id: "main") {
            ContentView()
                .environmentObject(engine)
                .appStyle()
                .frame(minWidth: 820, minHeight: 520)
                .appTheme(engine.settings.theme)
                .onAppear { delegate.engine = engine }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            HelpCommands(engine: engine,
                         showHelpButtons: Binding(get: { engine.settings.showHelpButtons },
                                                  set: { engine.setShowHelpButtons($0) }))
        }

        // SwiftUI ruft den Setter von `isInserted` bei jedem Szenen-Update auf, auch mit unverändertem Wert.
        // Ohne Vergleich würde jedes Setzen `settings` publizieren, das nächste Update auslösen und so endlos weiterlaufen.
        // Echte Änderungen (z. B. Icon mit ⌘ aus der Menüleiste gezogen) werden aus dem View-Update heraus verschoben.
        MenuBarExtra(isInserted: Binding(get: { engine.settings.showMenuBarIcon },
                                         set: { newValue in
                                             guard newValue != engine.settings.showMenuBarIcon else { return }
                                             DispatchQueue.main.async {
                                                 engine.settings.showMenuBarIcon = newValue
                                                 engine.saveSettings()
                                             }
                                         })) {
            MenuBarView().environmentObject(engine)
        } label: {
            Image(systemName: engine.isRunning ? "sailboat.fill" : "sailboat")
        }

        Window("Logs", id: "logs") {
            LogView()
                .environmentObject(engine)
                .appStyle()
                .frame(minWidth: 700, minHeight: 400)
                .appTheme(engine.settings.theme)
        }

        Window("Hafen Help", id: HelpWindow.id) {
            HelpWindow(navigator: engine.help)
                .environmentObject(engine)
                .frame(minWidth: 720, minHeight: 460)
                .appTheme(engine.settings.theme)
        }
        .defaultSize(width: 940, height: 640)
    }
}

/// Menü „Hilfe“: Hilfefenster öffnen (⌘?) und Info-Buttons ein-/ausschalten.
struct HelpCommands: Commands {
    let engine: Engine
    @Binding var showHelpButtons: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Hafen Help") {
                openWindow(id: HelpWindow.id)
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut("?", modifiers: .command)
            Divider()
            Toggle("Show Info Buttons", isOn: $showHelpButtons)
        }
    }
}
