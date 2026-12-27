import AppKit
import SwiftUI
import XmRipKit

extension NoiseMode {
    var title: String {
        switch self {
        case .cancelling: return "Réduction"
        case .ambient: return "Ambiant"
        case .off: return "Désactivé"
        }
    }

    var symbol: String {
        switch self {
        case .cancelling: return "waveform.slash"
        case .ambient: return "ear"
        case .off: return "circle.slash"
        }
    }

    static let displayed: [NoiseMode] = [.cancelling, .ambient, .off]
}

extension Battery {
    var symbol: String {
        if charging == .charging { return "battery.100percent.bolt" }
        switch level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var isLow: Bool { level <= 15 && charging == .no }

    var caption: String {
        switch charging {
        case .charging: return "En charge"
        case .charged: return "Chargée"
        default: return "Sur batterie"
        }
    }
}

/// Photos du casque copiées dans l'app par build.sh (les mêmes que l'app Android).
@MainActor
struct HeadsetPhoto: View {
    let look: HeadsetLook
    private static var cache: [HeadsetLook: NSImage] = [:]

    private var image: NSImage? {
        if let cached = Self.cache[look] { return cached }
        let image = Bundle.main.url(forResource: "headphones_\(look.rawValue)", withExtension: "webp").flatMap(NSImage.init)
        Self.cache[look] = image
        return image
    }

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
        } else {
            Image(systemName: "headphones").resizable().scaledToFit().foregroundStyle(.secondary).padding(8)
        }
    }
}

/// Icône et pourcentage, en rouge seulement quand il faut recharger.
struct BatteryLabel: View {
    let battery: Battery
    var showsCaption = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: battery.symbol).accessibilityHidden(true)
                .foregroundStyle(battery.isLow ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
            Text(showsCaption ? "\(battery.level) %, \(battery.caption.lowercased())" : "\(battery.level) %").monospacedDigit()
        }
        .foregroundStyle(battery.isLow ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Batterie du casque")
        .accessibilityValue("\(battery.level) %, \(battery.caption)")
    }
}

/// Sélecteur segmenté des modes de bruit. Le `Picker` segmenté de macOS ne montre pas l'icône et le texte ensemble.
struct NoisePicker: View {
    @Environment(HeadsetModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(NoiseMode.displayed, id: \.self) { mode in
                let selected = model.state.noise?.mode == mode
                Button { if !selected { model.setNoise(mode) } } label: {
                    VStack(spacing: 3) {
                        Image(systemName: mode.symbol).font(.title3).frame(height: 20)
                        Text(mode.title).fontWeight(selected ? .semibold : .regular)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 10).fill(colorScheme == .dark ? Color.white.opacity(0.24) : .white)
                                .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 13))
        .disabled(model.state.noise == nil)
        .animation(.easeInOut(duration: 0.2), value: model.state.noise?.mode)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Contrôle du bruit")
    }
}

/// Boutons ronds du panneau de la barre des menus, comme dans le Centre de contrôle.
struct NoiseButtons: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(NoiseMode.displayed, id: \.self) { mode in
                let selected = model.state.noise?.mode == mode
                Button { if !selected { model.setNoise(mode) } } label: {
                    VStack(spacing: 6) {
                        Image(systemName: mode.symbol).font(.title2)
                            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .frame(width: 44, height: 44)
                            .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: Circle())
                        Text(mode.title).font(.callout).fontWeight(selected ? .semibold : .regular)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .disabled(model.state.noise == nil)
        .animation(.easeInOut(duration: 0.2), value: model.state.noise?.mode)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Contrôle du bruit")
    }
}

/// Curseur entier qui n'écrit au casque qu'au relâché : chaque écriture est un échange Bluetooth.
struct CommitSlider: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    let commit: (Int) -> Void
    @State private var draft: Double?

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { draft ?? Double(value) }, set: { draft = $0 }),
                   in: Double(range.lowerBound)...Double(range.upperBound)) {
                Text(label)
            } onEditingChanged: { editing in
                guard !editing, let final = draft else { return }
                draft = nil
                if Int(final.rounded()) != value { commit(Int(final.rounded())) }
            }
            .labelsHidden()
            Text("\(Int((draft ?? Double(value)).rounded()))").monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)
        }
    }
}

/// Morceau en cours et boutons de lecture.
struct PlaybackControls: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        let playback = model.playback
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(playback?.title ?? "Titre inconnu").fontWeight(.medium).lineLimit(1)
                    .foregroundStyle(playback?.title == nil ? .secondary : .primary)
                if let artist = playback?.artist { Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Group {
                button("backward.fill", "Piste précédente") { model.skip(.previous) }
                button(playback?.isPlaying == true ? "pause.fill" : "play.fill", playback?.isPlaying == true ? "Pause" : "Lecture") { model.togglePlayback() }
                    .font(.title2)
                button("forward.fill", "Piste suivante") { model.skip(.next) }
            }
            .disabled(playback == nil)
        }
        .task {
            while !Task.isCancelled {
                await model.refreshMacPlayback()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 26, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }
}

struct AmbientControls: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        if let noise = model.state.noise, noise.mode == .ambient {
            Toggle(isOn: Binding(get: { noise.auto }, set: { model.setNoise(.ambient, auto: $0) })) {
                Text("Niveau automatique").frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
                .help("Le casque règle le niveau selon le bruit autour de toi")
            LabeledContent("Niveau") {
                CommitSlider(label: "Niveau du son ambiant", value: model.ambientLevel, range: 1...Mdr.ambientMax) {
                    model.setNoise(.ambient, level: $0)
                }
            }
            .disabled(noise.auto)
        }
    }
}

struct VolumeControl: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        let volume = model.state.volume ?? 0
        HStack(spacing: 10) {
            Button { model.toggleMute() } label: {
                Image(systemName: volume == 0 ? "speaker.slash.fill" : volume < 11 ? "speaker.wave.1.fill" : volume < 21 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
                    .frame(width: 22)
            }
            .buttonStyle(.borderless)
            .help(volume == 0 ? "Rétablir le son" : "Couper le son")
            .accessibilityLabel(volume == 0 ? "Rétablir le son" : "Couper le son")
            CommitSlider(label: "Volume du casque", value: volume, range: 0...Mdr.volumeMax) { model.setVolume($0) }
        }
        .disabled(model.state.volume == nil)
    }
}

/// Interrupteur grisé tant que le casque n'a pas donné sa valeur.
struct SettingToggle: View {
    let title: String
    let detail: String
    let value: Bool?
    let set: (Bool) -> Void

    init(_ title: String, _ detail: String, _ value: Bool?, set: @escaping (Bool) -> Void) {
        (self.title, self.detail, self.value, self.set) = (title, detail, value, set)
    }

    var body: some View {
        Toggle(isOn: Binding(get: { value ?? false }, set: set)) {
            Text(title)
            Text(detail)
        }
        .disabled(value == nil)
    }
}

/// Choix parmi quelques valeurs, sans sélection tant que le casque n'a pas donné la sienne.
struct SettingPicker<Value: Hashable>: View {
    let title: String
    let options: [(String, Value)]
    let value: Value?
    let set: (Value) -> Void

    init(_ title: String, _ options: [(String, Value)], _ value: Value?, set: @escaping (Value) -> Void) {
        (self.title, self.options, self.value, self.set) = (title, options, value, set)
    }

    var body: some View {
        Picker(title, selection: Binding(get: { value }, set: { if let new = $0 { set(new) } })) {
            ForEach(options, id: \.1) { Text($0.0).tag(Optional($0.1)) }
        }
        .disabled(value == nil)
    }
}
