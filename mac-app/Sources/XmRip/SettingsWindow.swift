import SwiftUI
import XmRipKit

/// Fenêtre Réglages (⌘,) : ce qui concerne l'app et ce Mac, disponible même sans casque.
struct SettingsWindow: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Général") {
                Toggle("Ouvrir au démarrage du Mac", isOn: $model.launchesAtLogin)
                Toggle(isOn: $model.showsMenuBar) {
                    Text("Afficher dans la barre des menus")
                    if !model.showsMenuBar { Text("Pour retrouver XmRip, ouvre-la depuis Applications.") }
                }
            }
            Section("Bulle sous la barre des menus") {
                Toggle("À la connexion du casque", isOn: $model.showsConnection)
                Toggle(isOn: $model.warnsLowBattery) {
                    Text("Quand la batterie est faible")
                    Text("À 20 %, puis à 10 %.")
                }
            }
            Section("Liaison avec le casque") {
                Toggle(isOn: model.needsGestures ? .constant(true) : $model.keepsConnection) {
                    Text("Garder le contrôle du casque")
                    Text(model.needsGestures
                         ? "Obligatoire tant que XmRip s'occupe des gestes ou du bouton du casque (page Commandes)."
                         : "L'app du téléphone ne peut plus le piloter. Sinon XmRip le rend après une minute.")
                }
                .disabled(model.needsGestures)
                LabeledContent("Liaison") {
                    HStack {
                        Text(model.isLinked ? "Ouverte" : "Rendue au téléphone")
                        if model.isLinked { Button("Rendre maintenant") { model.releaseHeadset() } }
                    }
                }
            }
            Section("Casque") {
                if model.headsets.count > 1 {
                    Picker("Modèle", selection: Binding(get: { model.headset?.address ?? "" }, set: { model.choose($0) })) {
                        ForEach(model.headsets) { Text($0.name).tag($0.address) }
                    }
                } else {
                    LabeledContent("Modèle", value: model.headset == nil ? "–" : model.name)
                }
                LabeledContent("Firmware", value: model.state.firmware ?? "–")
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) { MessageBar() }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
