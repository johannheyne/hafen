import SwiftUI
import AppKit

/// Rechte Seite des Hauptfensters, wenn kein Projekt ausgewählt ist: App-Name, Version und die
/// wichtigsten Aktionen der Toolbar als Kacheln (gleiche Symbole, Hinweise und Freigabe – siehe `MainAction`).
struct OverviewView: View {
    @EnvironmentObject var engine: Engine
    let perform: (MainAction) -> Void

    private static let primary: [MainAction] = [.newProject, .importWordPress]
    private static let secondary: [MainAction] = [.databases, .mail, .logs, .setup]

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                header
                HStack(spacing: 14) {
                    ForEach(Self.primary, id: \.self) { tile($0, prominent: true) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Tools")
                        .font(.appCallout.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        ForEach(Self.secondary.filter { $0.isAvailable(engine) }, id: \.self) { tile($0, prominent: false) }
                    }
                }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 40)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .themedContentBackground()
        .navigationTitle(Text(verbatim: "Hafen"))
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 88, height: 88)
            Text("Hafen")
                .font(.system(size: 28, weight: .semibold))
            Group {
                if let version = AppInfo.version {
                    Text("Version \(version)")
                } else {
                    Text("Development version")
                }
            }
            .font(.appCallout)
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }
    }

    private func tile(_ action: MainAction, prominent: Bool) -> some View {
        Button { perform(action) } label: {
            VStack(spacing: prominent ? 10 : 6) {
                Image(systemName: action.systemImage(engine))
                    .font(.system(size: prominent ? 30 : 20))
                    .foregroundStyle(action.tint(engine) ?? (prominent ? Color.accentColor : Color.primary))
                    .frame(height: prominent ? 36 : 24)
                Text(action.title)
                    .font(prominent ? .appBody.weight(.semibold) : .appCaption)
                if prominent {
                    Text(action.help(engine))
                        .font(.appCaption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, prominent ? 22 : 12)
            .padding(.horizontal, 10)
        }
        .buttonStyle(TileButtonStyle())
        .disabled(action.isDisabled(engine))
        .help(action.help(engine))
    }
}

/// Kachel-Button der Übersicht: dezente Fläche, beim Überfahren und Drücken etwas kräftiger.
private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TileBody(label: configuration.label, isPressed: configuration.isPressed)
    }

    private struct TileBody: View {
        let label: Configuration.Label
        let isPressed: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            label
                .background(shape.fill(Color.primary.opacity(isPressed ? 0.12 : hovering && isEnabled ? 0.08 : 0.05)))
                .overlay(shape.strokeBorder(Color.primary.opacity(0.08)))
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}
