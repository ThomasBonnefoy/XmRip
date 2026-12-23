import SwiftUI
import XmRipKit

enum Page: String, CaseIterable, Identifiable {
    case home = "Casque", sound = "Son", devices = "Appareils", controls = "Commandes"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .home: return "headphones"
        case .sound: return "slider.vertical.3"
        case .devices: return "laptopcomputer.and.iphone"
        case .controls: return "hand.tap"
        }
    }
}

struct MainWindow: View {
    @Environment(HeadsetModel.self) private var model
    @State private var page: Page = .home

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { page }, set: { page = $0 ?? page })) {
                Section(model.name) {
                    ForEach(Page.allCases) { Label($0.rawValue, systemImage: $0.symbol) }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 204, max: 250)
        } detail: {
            detail
                .frame(minWidth: 480, minHeight: 480)
                .navigationTitle(page.rawValue)
                .navigationSubtitle(subtitle)
                .safeAreaInset(edge: .bottom, spacing: 0) { MessageBar() }
                .toolbar {
                    if model.pending > 0 { ProgressView().controlSize(.small).padding(.horizontal, 6) }
                    Button { page == .devices ? model.readDevices() : model.refreshAll() } label: {
                        Label("Actualiser", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.pending > 0 || model.headset == nil)
                    .help("Relire l'état du casque")
                }
        }
    }

    private var ready: Bool { model.isConnected && model.state.battery != nil }

    private var subtitle: String {
        guard ready, let battery = model.state.battery else { return model.isConnected ? "Connecté à ce Mac" : "Non connecté" }
        // La page Casque montre déjà le nom et la batterie en grand.
        return page == .home ? "Connecté à ce Mac" : "\(model.name) · \(battery.level) %"
    }

    @ViewBuilder private var detail: some View {
        if ready {
            switch page {
            case .home: HomePage()
            case .sound: SoundPage()
            case .devices: DevicesPage()
            case .controls: ControlsPage()
            }
        } else {
            WaitingView()
        }
    }
}

struct MessageBar: View {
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
            HeadsetPhoto(look: model.look).frame(height: 150).opacity(0.45).accessibilityHidden(true)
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
