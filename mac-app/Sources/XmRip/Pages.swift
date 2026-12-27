import SwiftUI
import XmRipKit

struct HomePage: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        Form {
            Section {
                NoisePicker().padding(.vertical, 4)
                AmbientControls()
            } header: {
                // Dans l'en-tête, le casque s'affiche sans cadre et défile avec la page.
                VStack(alignment: .leading, spacing: 18) {
                    HeadsetHeader()
                    Text("Contrôle du bruit")
                }
            }
            Section("Lecture") {
                PlaybackControls()
                VolumeControl()
            }
            Section {
                SettingToggle("Speak-to-Chat", "La musique se met en pause quand tu parles", model.state.settings.speakToChat) {
                    model.set(\.speakToChat, $0) { try $0.setSpeakToChat($1) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Le casque, son nom et sa batterie, centrés en haut de la page.
private struct HeadsetHeader: View {
    @Environment(HeadsetModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 2) {
            HeadsetPhoto(look: model.look).frame(height: 158)
                .background {
                    // Le casque noir se perdrait sur le fond du mode sombre.
                    if colorScheme == .dark {
                        RadialGradient(colors: [.white.opacity(0.2), .clear], center: .center, startRadius: 0, endRadius: 110)
                            .frame(width: 220, height: 220)
                    }
                }
                .padding(.bottom, 10)
                .accessibilityHidden(true)
            Text(model.name).font(.title2).fontWeight(.semibold).foregroundStyle(.primary)
            if let battery = model.state.battery { BatteryLabel(battery: battery, showsCaption: true).font(.body).fontWeight(.regular) }
        }
        .frame(maxWidth: .infinity)
    }
}

struct SoundPage: View {
    @Environment(HeadsetModel.self) private var model

    static let presets: [(String, EqPreset)] = [
        ("Neutre", .off), ("Heavy", .heavy), ("Clear", .clear), ("Hard", .hard), ("Soft", .soft), ("Perso", .custom),
    ]

    var body: some View {
        let settings = model.state.settings
        Form {
            Section("Égaliseur") {
                SettingPicker("Préréglage", Self.presets, model.state.eq?.preset) { model.setPreset($0) }
                Equalizer()
            }
            Section {
                SettingPicker("Mode d'écoute", [("Standard", ListeningMode.standard), ("Musique de fond", .bgm), ("Cinéma", .cinema)],
                              settings.listeningMode) { model.setListening($0) }
                if settings.listeningMode == .bgm {
                    SettingPicker("Pièce", [("Chambre", BgmRoom.small), ("Salon", .middle), ("Café", .large)], settings.bgmRoom) {
                        model.setListening(.bgm, room: $0)
                    }
                }
            } header: {
                Text("Écoute")
            } footer: {
                Text(listeningHint).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.secondary)
            }
            Section("Qualité") {
                SettingToggle("DSEE Extreme", "Recrée les aigus perdus par la compression", settings.dsee) {
                    model.set(\.dsee, $0) { try $0.setDsee($1) }
                }
                SettingPicker("Priorité Bluetooth", [("Qualité du son", LinkPriority.quality), ("Connexion stable", .stability)], settings.priority) {
                    model.set(\.priority, $0) { try $0.setPriority($1) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var listeningHint: String {
        switch model.state.settings.listeningMode {
        case .bgm: return "La musique semble venir d'enceintes dans la pièce, en arrière-plan."
        case .cinema: return "Son spatialisé pour les films et les séries."
        default: return "Rendu habituel du casque, avec l'égaliseur."
        }
    }
}

/// Dix curseurs verticaux. Modifiables sur « Perso » seulement : ailleurs, le casque remplacerait la courbe perso.
private struct Equalizer: View {
    @Environment(HeadsetModel.self) private var model
    @State private var draft: [Int]?
    private static let names = ["31", "63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    var body: some View {
        let eq = model.state.eq
        let editable = eq?.preset == .custom
        let bands = draft ?? (eq?.bands.count == Mdr.eqBandCount ? eq!.bands : [Int](repeating: 0, count: Mdr.eqBandCount))
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading) {
                    Text("\(Mdr.eqGainRange.upperBound, format: .number.sign(strategy: .always())) dB")
                    Spacer()
                    Text("0")
                    Spacer()
                    Text("\(Mdr.eqGainRange.lowerBound, format: .number) dB")
                }
                .font(.caption).foregroundStyle(.secondary).frame(height: BandFader.height).padding(.top, BandFader.valueHeight)
                .accessibilityHidden(true)
                ForEach(0..<Mdr.eqBandCount, id: \.self) { i in
                    BandFader(name: Self.names[i], gain: bands[i], active: editable) { gain, done in
                        var new = bands
                        new[i] = gain
                        draft = done ? nil : new
                        if done, new != eq?.bands { model.setBands(new) }
                    }
                }
            }
            .compositingGroup() // sinon chaque curseur devient transparent et laisse voir sa piste
            .opacity(editable ? 1 : 0.55)
            HStack {
                Text(editable ? "Fais glisser une bande pour changer ta courbe." : "Choisis « Perso » pour modifier la courbe.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Remettre à plat") { model.setBands([Int](repeating: 0, count: Mdr.eqBandCount)) }
                    .disabled(!editable || bands.allSatisfy { $0 == 0 })
            }
        }
        .padding(.vertical, 4)
    }
}

private struct BandFader: View {
    let name: String
    let gain: Int
    let active: Bool
    /// Gain voulu, et vrai quand le geste est fini.
    let change: (Int, Bool) -> Void

    static let height: CGFloat = 140
    /// Place prise par la valeur au-dessus du curseur.
    static let valueHeight: CGFloat = 20
    private let height = Self.height
    private let knob: CGFloat = 16

    private func y(_ gain: Int) -> CGFloat {
        let range = Mdr.eqGainRange
        return CGFloat(range.upperBound - gain) / CGFloat(range.count - 1) * (height - knob) + knob / 2
    }

    private func gain(at y: CGFloat) -> Int {
        let range = Mdr.eqGainRange
        let value = CGFloat(range.upperBound) - (y - knob / 2) / (height - knob) * CGFloat(range.count - 1)
        return min(max(Int(value.rounded()), range.lowerBound), range.upperBound)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(gain, format: .number.sign(strategy: .always(includingZero: false))).font(.caption).monospacedDigit()
                .foregroundStyle(gain == 0 ? .secondary : .primary).frame(height: Self.valueHeight, alignment: .top)
            GeometryReader { geometry in
                let x = geometry.size.width / 2
                Rectangle().fill(.separator).frame(height: 1).position(x: x, y: height / 2)
                Capsule().fill(.quaternary).frame(width: 4, height: height).position(x: x, y: height / 2)
                Capsule().fill(.tint).frame(width: 4, height: abs(y(gain) - y(0))).position(x: x, y: (y(gain) + y(0)) / 2)
                Capsule().fill(.white).strokeBorder(.black.opacity(0.1), lineWidth: 0.5).frame(width: 24, height: knob).shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .position(x: x, y: y(gain))
            }
            .frame(height: height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { change(gain(at: $0.location.y), false) }
                .onEnded { change(gain(at: $0.location.y), true) }, including: active ? .all : .none)
            Text(name).font(.caption).foregroundStyle(.secondary).padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.15), value: gain)
        .accessibilityElement()
        .accessibilityLabel("Bande \(name) hertz")
        .accessibilityValue("\(gain) décibels")
        .accessibilityAdjustableAction { direction in
            guard active else { return }
            let new = gain + (direction == .increment ? 1 : -1)
            if Mdr.eqGainRange.contains(new) { change(new, true) }
        }
    }
}

struct DevicesPage: View {
    @Environment(HeadsetModel.self) private var model
    @State private var forgetting: PairedDevice?

    var body: some View {
        Form {
            Section {
                if let devices = model.state.devices {
                    if devices.isEmpty { Text("Aucun appareil appairé au casque.").foregroundStyle(.secondary) }
                    ForEach(devices.sorted { ($0.isConnected ? $0.link : 99) < ($1.isConnected ? $1.link : 99) }) { row($0) }
                } else {
                    HStack {
                        Text("Lecture de la liste…").foregroundStyle(.secondary)
                        Spacer()
                        if model.pending > 0 { ProgressView().controlSize(.small) }
                    }
                }
            } header: {
                Text("Appareils du casque")
            } footer: {
                Text("Le casque reste connecté à deux appareils au plus.").frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.secondary)
            }
            Section {
                SettingToggle("Mode appairage", "Rend le casque visible pour un nouvel appareil", model.state.pairingMode) { model.setPairingMode($0) }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.readDevices() }
        .confirmationDialog("Oublier « \(forgetting?.name ?? "") » ?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            presenting: forgetting) { device in
            Button("Oublier", role: .destructive) { model.deviceAction(repeatable: false) { try $0.unpair(device.address) } }
        } message: { _ in
            Text("Il faudra l'appairer à nouveau pour l'utiliser avec ce casque.")
        }
    }

    private func row(_ device: PairedDevice) -> some View {
        let isThisMac = device.address == model.macAddress
        return HStack(spacing: 12) {
            Image(systemName: isThisMac ? "laptopcomputer" : "dot.radiowaves.left.and.right")
                .font(.title3).foregroundStyle(device.isConnected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name.isEmpty ? "Sans nom" : device.name)
                Text([device.isPlaying ? "En lecture" : device.isConnected ? "Connecté" : "Non connecté", isThisMac ? "ce Mac" : nil]
                    .compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            // Déconnecter ce Mac couperait la liaison qui sert à piloter le casque.
            if device.isConnected && !device.isPlaying {
                Button("Écouter") { model.deviceAction { try $0.switchPlayback(to: device.address) } }.help("Basculer la lecture vers cet appareil")
            }
            if !device.isConnected { Button("Connecter") { model.deviceAction { try $0.connect(device.address) } } }
            if !isThisMac {
                Menu {
                    if device.isConnected { Button("Déconnecter") { model.deviceAction { try $0.disconnect(device.address) } } }
                    Button("Oublier…", role: .destructive) { forgetting = device }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Actions pour \(device.name)")
            }
        }
        .disabled(model.pending > 0)
    }
}

/// Réglages du casque lui-même. Ceux de l'app sont dans la fenêtre Réglages.
struct ControlsPage: View {
    @Environment(HeadsetModel.self) private var model
    @State private var confirmsPowerOff = false

    var body: some View {
        @Bindable var model = model
        let settings = model.state.settings
        Form {
            Section("Zone tactile") {
                Toggle(isOn: $model.rescuesTouch) {
                    Text("Rattraper les gestes")
                    Text("Le casque cesse parfois de transmettre ses gestes au Mac. XmRip fait alors la pause ou change de piste à sa place, tant que l'app tourne, même sans fenêtre.")
                }
                if let last = model.lastRescue { Text(last).font(.caption).foregroundStyle(.secondary) }
            }
            Section("Conversation et port") {
                SettingToggle("Speak-to-Chat", "La musique se met en pause quand tu parles", settings.speakToChat) {
                    model.set(\.speakToChat, $0) { try $0.setSpeakToChat($1) }
                }
                SettingPicker("Reprise de la musique", [("Rapide", ChatTimeout.short), ("Standard", .standard), ("Lente", .long), ("Jamais", .never)], settings.chatTimeout) {
                    model.set(\.chatTimeout, $0) { try $0.setChatTimeout($1) }
                }
                SettingToggle("Pause au retrait", "La lecture reprend quand tu remets le casque", settings.pauseWhenRemoved) {
                    model.set(\.pauseWhenRemoved, $0) { try $0.setPauseWhenRemoved($1) }
                }
            }
            Section {
                SettingPicker("Modes parcourus", [("Réduction, ambiant, désactivé", NoiseButton.all), ("Réduction et ambiant", .cancellingAmbient),
                                                  ("Réduction et désactivé", .cancellingOff), ("Ambiant et désactivé", .ambientOff)], settings.noiseButton) {
                    model.set(\.noiseButton, $0) { try $0.setNoiseButton($1) }
                }
                GestureRows()
            } header: {
                Text("Bouton de bruit")
            } footer: {
                Text("Un double ou triple appui agit sur le Mac. Il garde la liaison ouverte : l'app du téléphone ne peut plus piloter le casque.")
                    .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.secondary)
            }
            Section {
                SettingToggle("Annonces vocales", "Connexion, batterie, changement de mode", settings.voiceGuidance) {
                    model.set(\.voiceGuidance, $0) { try $0.setVoiceGuidance($1) }
                }
                SettingPicker("Volume des annonces", [("−2", -2), ("−1", -1), ("0", 0), ("+1", 1), ("+2", 2)], settings.voiceVolume) {
                    model.set(\.voiceVolume, $0) { try $0.setVoiceVolume($1) }
                }
            }
            Section("Alimentation") {
                SettingPicker("Extinction automatique", [("Au retrait du casque", AutoPowerOff.whenRemoved), ("Jamais", .never)], settings.autoPowerOff) {
                    model.set(\.autoPowerOff, $0) { try $0.setAutoPowerOff($1) }
                }
                Button("Éteindre le casque…", role: .destructive) { confirmsPowerOff = true }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Éteindre le casque ?", isPresented: $confirmsPowerOff) {
            Button("Éteindre", role: .destructive) { model.powerOff() }
        } message: {
            Text("La musique s'arrête tout de suite. Il se rallume avec son bouton.")
        }
    }
}
