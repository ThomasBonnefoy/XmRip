import SwiftUI
import XmRipKit

/// Panneau de la barre des menus : l'essentiel sans ouvrir la fenêtre.
struct MenuPanel: View {
    @Environment(HeadsetModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    private var ready: Bool { model.isConnected && model.state.battery != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(model.name).font(.headline)
                    Spacer()
                    if model.pending > 0 { ProgressView().controlSize(.small) }
                    if ready, let battery = model.state.battery { BatteryLabel(battery: battery) } else { Text(status).foregroundStyle(.secondary) }
                }
                if ready {
                    NoiseButtons()
                    AmbientControls().controlSize(.small)
                    Divider()
                    PlaybackControls()
                    VolumeControl()
                    HStack {
                        Text("Égaliseur")
                        Spacer()
                        SettingPicker("Égaliseur", SoundPage.presets, model.state.eq?.preset) { model.setPreset($0) }.labelsHidden().fixedSize()
                    }
                } else if model.headset != nil {
                    Button(model.isConnected ? "Réessayer" : "Connecter") { model.refreshAll() }
                        .frame(maxWidth: .infinity).disabled(model.pending > 0)
                }
                if let message = model.message {
                    Text(message).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
            }
            .padding(.horizontal, 14)
            VStack(spacing: 0) {
                MenuRow(title: "Ouvrir XmRip") {
                    dismiss()
                    openWindow(id: "main")
                    NSApp.activate()
                }
                MenuRow(title: "Réglages…", shortcut: ",") {
                    dismiss()
                    openSettings()
                    NSApp.activate()
                }
                MenuRow(title: "Quitter XmRip", shortcut: "q") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 6).padding(.top, -6)
        }
        .padding(.top, 14).padding(.bottom, 6)
        .frame(width: 300)
        .onAppear { if model.isConnected, !model.isLinked, model.pending == 0 { model.refreshAll(userInitiated: false) } }
    }

    private var status: String {
        model.headset == nil ? "Aucun casque appairé" : model.isConnected ? "Pas encore lu" : "Non connecté"
    }
}

/// Ligne qui se comporte comme un article de menu : toute la largeur, surlignée au survol.
private struct MenuRow: View {
    let title: String
    var shortcut: Character?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let shortcut { Text("⌘\(shortcut.uppercased())").foregroundStyle(.secondary).accessibilityHidden(true) }
            }
            .padding(.horizontal, 8).frame(height: 26)
            .background(hovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut.map { KeyboardShortcut(KeyEquivalent($0)) })
        .onHover { hovered = $0 }
    }
}
