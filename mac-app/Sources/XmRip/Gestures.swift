import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XmRipKit

extension HeadsetGesture {
    var title: String { self == .doublePress ? "Double appui" : "Triple appui" }
}

/// Ce que le Mac fait quand le casque annonce un geste.
enum GestureAction: Hashable {
    case playPause, next, previous, open(URL)

    var title: String {
        switch self {
        case .playPause: return "Lecture ou pause"
        case .next: return "Piste suivante"
        case .previous: return "Piste précédente"
        case .open(let url): return "Ouvrir \(url.deletingPathExtension().lastPathComponent)"
        }
    }

    var stored: String {
        switch self {
        case .playPause: return "playPause"
        case .next: return "next"
        case .previous: return "previous"
        case .open(let url): return url.absoluteString
        }
    }

    init?(stored: String) {
        switch stored {
        case "playPause": self = .playPause
        case "next": self = .next
        case "previous": self = .previous
        default:
            guard let url = URL(string: stored), url.isFileURL else { return nil }
            self = .open(url)
        }
    }
}

struct GestureSection: View {
    @Environment(HeadsetModel.self) private var model

    var body: some View {
        Section {
            ForEach(HeadsetGesture.allCases, id: \.self) { gesture in
                let action = model.gestureActions[gesture]
                LabeledContent(gesture.title) {
                    Menu(action?.title ?? "Rien") {
                        Button("Rien") { model.gestureActions[gesture] = nil }
                        Divider()
                        ForEach([GestureAction.playPause, .next, .previous], id: \.self) { choice in
                            Button(choice.title) { model.gestureActions[gesture] = choice }
                        }
                        Divider()
                        Button("Ouvrir une app…") { chooseApp(for: gesture) }
                    }
                    .fixedSize()
                }
            }
            if let last = model.lastGesture { Text(last).font(.caption).foregroundStyle(.secondary) }
        } header: {
            Text("Bouton de bruit : actions du Mac")
        } footer: {
            Text("Une action garde la liaison ouverte : l'app du téléphone ne peut plus piloter le casque.")
                .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.secondary)
        }
    }

    private func chooseApp(for gesture: HeadsetGesture) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Choisir"
        if panel.runModal() == .OK, let url = panel.url { model.gestureActions[gesture] = .open(url) }
    }
}
