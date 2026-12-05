import SwiftUI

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

/// Text-Buttons mit mehr Innenabstand: nativer macOS-Button in großer Ausführung.
/// Buttons mit eigenem Stil (z. B. `.borderless` für Symbole) sowie Menü-, Alert- und
/// Toolbar-Einträge (dort `.buttonStyle(.automatic)`) sind nicht betroffen.
struct AppButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label
                .padding(.horizontal, 8)
                .offset(y: 1)
        }
            .buttonStyle(.bordered)
            .controlSize(.large)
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
                            .buttonStyle(.bordered)
                    }
                }
                Button { dismiss() } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                .padding(.top, 16)
            }
            .controlSize(.large)
            .padding(.top, 14)
        }
        .padding(32)
        .frame(width: 400)
    }

    private func run(_ action: ConfirmAction) {
        action.run()
        dismiss()
    }
}
