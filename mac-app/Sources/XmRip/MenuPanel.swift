import SwiftUI
import XmRipKit

/// Panneau de la barre des menus : l'essentiel sans ouvrir la fenêtre.
struct MenuPanel: View {
    @Environment(HeadsetModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    private var ready: Bool { model.isConnected && model.state.battery != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                BatteryRing(look: model.look, battery: ready ? model.state.battery : nil, noise: ready ? model.state.noise?.mode : nil, size: 58)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name).font(.headline)
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if model.pending > 0 { ProgressView().controlSize(.small) }
            }
            if ready {
                NoisePicker(compact: true)
                AmbientControls()
                PlaybackControls()
                VolumeControl()
                SettingPicker("Égaliseur", SoundPage.presets, model.state.eq?.preset) { model.setPreset($0) }
            } else if model.headset != nil {
                Button(model.isConnected ? "Réessayer" : "Connecter") { model.refreshAll() }
                    .frame(maxWidth: .infinity).disabled(model.pending > 0)
            }
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("Ouvrir XmRip") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Spacer()
                Button("Quitter") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { if model.isConnected, !model.isLinked, model.pending == 0 { model.refreshAll(userInitiated: false) } }
    }

    private var subtitle: String {
        guard ready, let battery = model.state.battery else {
            return model.headset == nil ? "Aucun casque appairé" : model.isConnected ? "Pas encore lu" : "Non connecté"
        }
        return "\(battery.level) % · \(battery.caption.lowercased())"
    }
}
