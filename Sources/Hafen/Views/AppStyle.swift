import SwiftUI
import AppKit

/// Zentrale Schriftgrößen der App (etwas größer als die macOS-Standards).
extension Font {
    static let appBody = Font.system(size: 15)
    static let appCallout = Font.system(size: 14)
    static let appCaption = Font.system(size: 13)
    static let appCaption2 = Font.system(size: 12)
}

extension View {
    /// Grundschrift und Symbolgröße für ein Fenster oder Sheet.
    func appStyle() -> some View {
        font(.appBody).imageScale(.large).buttonStyle(AppButtonStyle()).labelStyle(CenteredLabelStyle())
    }
}

/// Text-Buttons mit mehr Innenabstand: nativer macOS-Button in großer Ausführung (bei „Dark Slate“
/// in Schiefertönen, siehe `ThemedBorderedButtonStyle`).
/// Buttons mit eigenem Stil (z. B. `.borderless` für Symbole) sowie Menü-, Alert- und
/// Toolbar-Einträge (dort `.buttonStyle(.automatic)`) sind nicht betroffen.
struct AppButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        AppButton(configuration: configuration)
    }

    private struct AppButton: View {
        let configuration: PrimitiveButtonStyleConfiguration
        @Environment(\.appTheme) private var theme
        @Environment(\.keyboardShortcut) private var shortcut

        var body: some View {
            // Schrifthöhe angleichen: im nativen Button 1 pt tiefer, auf der Schiefer-Fläche 1 pt höher –
            // so steht der Text wie im nativen Standard-Button („Im Browser öffnen“) daneben.
            let slate = theme == .darkSlate && shortcut != .defaultAction
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
                    .imageScale(.medium)   // Symbole etwas kleiner als im übrigen Fenster
                    .padding(.horizontal, 8)
                    .offset(y: slate ? -1 : 1)
            }
                .buttonStyle(ThemedBorderedButtonStyle())
                .controlSize(.large)
        }
    }
}

/// Ersatz für `.buttonStyle(.bordered)`: bei „Standard“ der native Button, bei „Dark Slate“ eine
/// Schiefer-Fläche statt des neutralen Graus. Der Standard-Button (Return, `.defaultAction`) bleibt
/// auch bei „Dark Slate“ nativ und damit in der Akzentfarbe.
struct ThemedBorderedButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ThemedBorderedButton(configuration: configuration)
    }
}

private struct ThemedBorderedButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @Environment(\.appTheme) private var theme
    @Environment(\.keyboardShortcut) private var shortcut

    var body: some View {
        let button = Button(role: configuration.role, action: configuration.trigger) { configuration.label }
        if theme == .darkSlate && shortcut != .defaultAction {
            button.buttonStyle(SlateButtonStyle())
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

/// Gefüllter Text-Button in Schiefertönen (nur „Dark Slate“) mit denselben Maßen wie `.bordered`
/// (Höhe je nach `controlSize`), Hover- und Gedrückt-Zustand.
struct SlateButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SlateButton(configuration: configuration)
    }

    private struct SlateButton: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        @State private var hovering = false

        var body: some View {
            let large = controlSize == .large || controlSize == .extraLarge
            let shape = RoundedRectangle(cornerRadius: large ? 6 : 5, style: .continuous)
            configuration.label
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, large ? 2 : 1)
                .frame(minHeight: large ? 28 : 20)
                .background(fill, in: shape)
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.5)
                .onHover { hovering = $0 }
        }

        private var fill: Color {
            guard isEnabled else { return .slateButton }
            if configuration.isPressed { return .slateButtonPressed }
            return hovering ? .slateButtonHover : .slateButton
        }
    }
}

/// Symbol und Text eines Labels vertikal mittig zueinander (statt an der Grundlinie).
struct CenteredLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 6) {
            configuration.icon.frame(height: 18)
            configuration.title
        }
    }
}

/// Voll gefüllter Button in frei wählbaren Farben (über die volle Breite).
struct FilledButtonStyle: ButtonStyle {
    let background: Color
    let foreground: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.appBody.weight(.medium))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(background.opacity(configuration.isPressed ? 0.8 : 1),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// Eine Schaltfläche im Bestätigungsdialog. Destruktive Aktionen erscheinen weiß mit roter Schrift.
struct ConfirmAction: Identifiable {
    let id = UUID()
    let title: String
    var destructive = true
    let run: () -> Void
}

/// Rückfrage vor einer folgenreichen Aktion. Eigenes Sheet statt `confirmationDialog`,
/// weil macOS die Buttons im System-Alert nicht einfärben lässt (im Dark Mode stünde rote
/// Schrift auf dunklem Grund).
struct ConfirmSheet: View {
    let title: String
    let message: String
    let actions: [ConfirmAction]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 64, height: 64)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            if !message.isEmpty {
                Text(message)
                    .font(.appCallout)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                ForEach(actions) { action in
                    if action.destructive {
                        Button { run(action) } label: { Text(action.title) }
                            .buttonStyle(FilledButtonStyle(background: .white, foreground: .red))
                    } else {
                        Button { run(action) } label: { Text(action.title).frame(maxWidth: .infinity) }
                            .buttonStyle(ThemedBorderedButtonStyle())
                    }
                }
                Button { dismiss() } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .buttonStyle(ThemedBorderedButtonStyle())
                .keyboardShortcut(.cancelAction)
                .padding(.top, 16)
            }
            .controlSize(.large)
            .padding(.top, 14)
        }
        .padding(32)
        .frame(width: 400)
        .themedContentBackground()
    }

    private func run(_ action: ConfirmAction) {
        action.run()
        dismiss()
    }
}


// MARK: - Farbschema

extension Color {
    /// Farbe aus einem Hex-Wert (0xRRGGBB).
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    /// „Dark Slate“: Hintergrund von Inhalt und Detailbereich (rechter Bereich).
    static let slateContent = Color(hex: 0x1F282C)
    /// „Dark Slate“: Hintergrund der Seitenleiste.
    static let slateSidebar = Color(hex: 0x1F282C)
    /// „Dark Slate“: Titel- bzw. Werkzeugleiste des Fensters.
    static let slateToolbar = Color(hex: 0x242730)
    /// „Dark Slate“: Statuskasten der Dienste unten in der Seitenleiste.
    static let slateStatus = Color(hex: 0x141B1E)
    /// „Dark Slate“: Hintergrund der Hilfe-Popover (ⓘ).
    static let slatePopover = Color(hex: 0x1C2428)
    /// „Dark Slate“: Auswahl in der Seitenleiste, wenn sie nicht hervorgehoben ist (Fenster bzw. Liste ohne Fokus).
    static let slateSelection = Color(hex: 0x2E3C43)
    /// „Dark Slate“: Fläche der Text-Buttons.
    static let slateButton = Color(hex: 0x2E3C43)
    /// „Dark Slate“: Text-Button unter dem Mauszeiger.
    static let slateButtonHover = Color(hex: 0x36464E)
    /// „Dark Slate“: gedrückter Text-Button.
    static let slateButtonPressed = Color(hex: 0x3E5059)
}

private struct AppThemeKey: EnvironmentKey {
    static let defaultValue = AppTheme.standard
}

extension EnvironmentValues {
    /// Aktuelles Farbschema der App.
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}

/// Setzt Fensterhintergrund und Erscheinungsbild, sobald die View in einem Fenster hängt.
private struct WindowThemeAccessor: NSViewRepresentable {
    let theme: AppTheme

    final class Anchor: NSView {
        var theme = AppTheme.standard
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
        func apply() {
            window?.backgroundColor = theme == .darkSlate ? NSColor(Color.slateContent) : .windowBackgroundColor
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        view.theme = theme
        // Erst nach dem Update, da das Fenster beim ersten Aufruf evtl. noch fehlt.
        DispatchQueue.main.async { view.apply() }
    }
}

/// Gesamtes Farbschema auf ein Fenster anwenden (Umgebung, Werkzeugleiste, Fensterfarbe, App-Erscheinungsbild).
private struct AppThemeModifier: ViewModifier {
    let theme: AppTheme

    func body(content: Content) -> some View {
        content
            .environment(\.appTheme, theme)
            // Farbe nur bei „Dark Slate“ sichtbar; bei „Standard“ bleibt die Sichtbarkeit automatisch.
            .toolbarBackground(Color.slateToolbar, for: .windowToolbar)
            .toolbarBackground(theme == .darkSlate ? Visibility.visible : Visibility.automatic, for: .windowToolbar)
            .background(WindowThemeAccessor(theme: theme))
            .onAppear { Self.applyAppearance(theme) }
            .onChange(of: theme) { Self.applyAppearance(theme) }
    }

    /// Bewusst `NSApp.appearance` statt `preferredColorScheme`: Letzteres springt unter macOS nicht zuverlässig zurück.
    private static func applyAppearance(_ theme: AppTheme) {
        NSApp.appearance = theme == .darkSlate ? NSAppearance(named: .darkAqua) : nil
    }
}

extension View {
    /// Wendet das Farbschema auf eine Fenster-Wurzel an.
    func appTheme(_ theme: AppTheme) -> some View { modifier(AppThemeModifier(theme: theme)) }
    /// Hintergrund für Formulare, Scroll-Bereiche und Sheets (nur bei „Dark Slate“).
    func themedContentBackground() -> some View { modifier(ThemedBackground(color: .slateContent)) }
    /// Hintergrund für die Seitenleiste (nur bei „Dark Slate“).
    func themedSidebarBackground() -> some View { modifier(ThemedBackground(color: .slateSidebar)) }
    /// Hintergrund eines Popovers samt Pfeil (nur bei „Dark Slate“).
    func themedPopoverBackground() -> some View { modifier(ThemedPopoverBackground()) }
}

private struct ThemedPopoverBackground: ViewModifier {
    @Environment(\.appTheme) private var theme

    @ViewBuilder func body(content: Content) -> some View {
        if theme == .darkSlate {
            content.presentationBackground(Color.slatePopover)
        } else {
            content
        }
    }
}

private struct ThemedBackground: ViewModifier {
    let color: Color
    @Environment(\.appTheme) private var theme

    @ViewBuilder func body(content: Content) -> some View {
        if theme == .darkSlate {
            content.scrollContentBackground(.hidden).background(color)
        } else {
            content
        }
    }
}

// MARK: - Auswahl in der Seitenleiste

/// Bei „Dark Slate“ zeichnet die Seitenleiste ihre Auswahl selbst: Die Systemauswahl ist ohne Fokus ein
/// neutrales Grau, das sich nicht einfärben lässt. Dieser Helfer sucht die `NSTableView` hinter der `List`,
/// schaltet deren Auswahlhervorhebung bei „Dark Slate“ ab (bei „Standard“ wieder ein) und meldet, ob die
/// Auswahl hervorgehoben wäre – wie bei AppKit: Fenster ist Hauptfenster und die Liste hat den Fokus.
/// Einbinden als `.background(…)` der `List`; die Zeilen verwenden `sidebarSelectionBackground`.
struct SidebarSelectionAccessor: NSViewRepresentable {
    let theme: AppTheme
    @Binding var emphasized: Bool

    final class Anchor: NSView {
        var theme = AppTheme.standard
        var onChange: (Bool) -> Void = { _ in }
        private weak var table: NSTableView?
        /// Ursprünglicher Hervorhebungsstil, solange er für „Dark Slate“ abgeschaltet ist.
        private var originalStyle: NSTableView.SelectionHighlightStyle?
        private var observers: [NSObjectProtocol] = []
        private var responderObservation: NSKeyValueObservation?

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            responderObservation = nil
            guard let window else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.refresh()
                })
            }
            responderObservation = window.observe(\.firstResponder) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refresh() }
            }
            DispatchQueue.main.async { self.apply() }
        }

        func apply() {
            if table?.window == nil { table = findTable(); originalStyle = nil }
            guard let table else { return }
            if theme == .darkSlate {
                if originalStyle == nil { originalStyle = table.selectionHighlightStyle }
                if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
            } else if let originalStyle {
                table.selectionHighlightStyle = originalStyle
                self.originalStyle = nil
            }
            refresh()
        }

        private func refresh() {
            guard let window, let table else { return }
            onChange(window.isKeyWindow && window.firstResponder === table)
        }

        /// Nächstgelegene Tabelle: von hier aus schrittweise nach oben suchen (findet die Liste der
        /// Seitenleiste, bevor die Suche den Detailbereich erreicht).
        private func findTable() -> NSTableView? {
            var view = superview
            while let current = view {
                if let table = Self.table(in: current) { return table }
                view = current.superview
            }
            return nil
        }

        private static func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for sub in view.subviews { if let table = table(in: sub) { return table } }
            return nil
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        view.theme = theme
        let binding = $emphasized
        view.onChange = { value in if binding.wrappedValue != value { binding.wrappedValue = value } }
        // Erst nach dem Update, da die Tabelle beim ersten Aufruf evtl. noch fehlt.
        DispatchQueue.main.async { view.apply() }
    }
}

extension View {
    /// Selbst gezeichnete Auswahl einer Seitenleisten-Zeile (nur bei „Dark Slate“): hervorgehoben in der
    /// Systemfarbe der Auswahl, sonst in Schiefer. Bei „Standard“ bleibt die Systemauswahl.
    func sidebarSelectionBackground(isSelected: Bool, emphasized: Bool) -> some View {
        modifier(SidebarSelectionBackground(isSelected: isSelected, emphasized: emphasized))
    }
}

private struct SidebarSelectionBackground: ViewModifier {
    let isSelected: Bool
    let emphasized: Bool
    @Environment(\.appTheme) private var theme

    // Gleichbleibende Struktur (kein if/else), damit der Wechsel des Farbschemas die Zeilen nicht
    // neu aufbaut (sonst meldet die NSTableView eine „reentrant operation“).
    func body(content: Content) -> some View {
        let slate = theme == .darkSlate
        content
            // Helle Schrift und Symbole auf der Akzentfläche, wie bei der Systemauswahl.
            .transformEnvironment(\.backgroundProminence) { prominence in
                if slate { prominence = isSelected && emphasized ? .increased : .standard }
            }
            .listRowBackground(slate ? background : nil)
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(isSelected ? (emphasized ? Color(nsColor: .selectedContentBackgroundColor) : .slateSelection) : .clear)
            .padding(.horizontal, 10)
    }
}
