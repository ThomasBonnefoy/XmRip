import SwiftUI
import XmRipKit

enum Page: String, CaseIterable, Identifiable {
    case home = "Accueil", sound = "Son", devices = "Appareils", settings = "Réglages"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .home: return "headphones"
        case .sound: return "slider.vertical.3"
        case .devices: return "laptopcomputer.and.iphone"
        case .settings: return "gearshape"
        }
    }
}

struct MainWindow: View {
    @Environment(HeadsetModel.self) private var model
    @State private var page: Page = .home

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: Binding(get: { page }, set: { page = $0 ?? page })) { page in
                Label(page.rawValue, systemImage: page.symbol)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 185, max: 230)
            .safeAreaInset(edge: .bottom) { SidebarStatus().padding(12) }
        } detail: {
            detail
                .frame(minWidth: 480, minHeight: 480)
                .navigationTitle(page.rawValue)
                .safeAreaInset(edge: .bottom, spacing: 0) { MessageBar() }
                .toolbar {
                    Button { page == .devices ? model.readDevices() : model.refreshAll() } label: {
                        Label("Actualiser", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.pending > 0 || model.headset == nil)
                    .help("Relire l'état du casque")
                }
        }
    }

    @ViewBuilder private var detail: some View {
        // Les réglages du Mac restent accessibles sans casque.
        if page == .settings {
            SettingsPage()
        } else if !model.isConnected || model.state.battery == nil {
            WaitingView()
        } else {
            switch page {
            case .home, .settings: HomePage()
            case .sound: SoundPage()
            case .devices: DevicesPage()
            }
        }
    }
}

private struct SidebarStatus: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        HStack(spacing: 9) {
            HeadsetPhoto(look: model.look).frame(width: 26, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.name).font(.callout).fontWeight(.medium).lineLimit(1)
                HStack(spacing: 4) {
                    if model.isConnected, let battery = model.state.battery {
                        Image(systemName: battery.symbol)
                        Text("\(battery.level) %").monospacedDigit()
                    } else {
                        Text(model.isConnected ? "Connecté" : "Non connecté")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if model.pending > 0 { ProgressView().controlSize(.small) }
        }
    }
}

private struct MessageBar: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        if let message = model.message {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { model.message = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).accessibilityLabel("Fermer le message")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.bar)
        }
    }
}

/// Pas de casque, casque éteint, ou première lecture en cours.
private struct WaitingView: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            BatteryRing(look: model.look, battery: nil, noise: nil)
            if model.headset == nil {
                Text("Aucun casque Sony appairé").font(.title2).fontWeight(.semibold)
                Text("Appaire ton casque dans les réglages Bluetooth du Mac, puis actualise.").foregroundStyle(.secondary)
                Button("Ouvrir les réglages Bluetooth") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
                }
            } else if model.pending > 0 {
                Text("Lecture du casque…").font(.title2).fontWeight(.semibold)
                ProgressView().controlSize(.small)
            } else {
                Text(model.isConnected ? "\(model.name) ne répond pas" : "\(model.name) n'est pas connecté").font(.title2).fontWeight(.semibold)
                Text(model.isConnected ? "Une autre app le pilote peut-être déjà, par exemple sur ton téléphone."
                                       : "Allume le casque, puis connecte-le à ce Mac.").foregroundStyle(.secondary)
                Button(model.isConnected ? "Réessayer" : "Connecter") { model.refreshAll() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .multilineTextAlignment(.center)
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
