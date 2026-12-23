import AppKit
import SwiftUI
import XmRipKit

@main
enum Launcher {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--check") {
            Task.detached { exit(await Diagnostic.run()) }
        } else if let i = arguments.firstIndex(of: "--listen") {
            let seconds = arguments.dropFirst(i + 1).first.flatMap { Int($0) } ?? 60
            Task.detached { exit(await Diagnostic.listen(seconds: seconds)) }
        } else {
            if arguments.contains("--log") { Diagnostic.logFrames() }
            return XmRipApp.main()
        }
        RunLoop.main.run()
    }
}

struct XmRipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        @Bindable var model = delegate.model
        Window("XmRip", id: "main") {
            MainWindow().environment(model)
        }
        .defaultSize(width: 860, height: 700)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Casque") { HeadsetCommands(model: model) }
        }

        Settings { SettingsWindow().environment(model) }

        MenuBarExtra(isInserted: $model.showsMenuBar) {
            MenuPanel().environment(model)
        } label: {
            Image(systemName: "headphones")
            if model.isConnected, let battery = model.state.battery { Text("\(battery.level) %") }
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// `--demo [couleur]` : faux casque en mémoire, pour essayer l'interface sans le vrai.
    let model: HeadsetModel = {
        let arguments = CommandLine.arguments
        guard let i = arguments.firstIndex(of: "--demo") else { return HeadsetModel() }
        return HeadsetModel(demoColor: arguments.dropFirst(i + 1).first.flatMap { UInt8($0) } ?? 1)
    }()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.showsMenuBar }

    func applicationDidBecomeActive(_ notification: Notification) {
        if model.isConnected, !model.isLinked, model.pending == 0 { model.refreshAll(userInitiated: false) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.shutDown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// Raccourcis clavier quand l'app est au premier plan.
private struct HeadsetCommands: View {
    let model: HeadsetModel

    var body: some View {
        Group {
            Button("Réduction de bruit") { model.setNoise(.cancelling) }.keyboardShortcut("1")
            Button("Son ambiant") { model.setNoise(.ambient) }.keyboardShortcut("2")
            Button("Bruit désactivé") { model.setNoise(.off) }.keyboardShortcut("3")
            Divider()
            Button("Lecture ou pause") { model.togglePlayback() }.keyboardShortcut("p")
            Button("Piste suivante") { model.skip(.next) }.keyboardShortcut(.rightArrow)
            Button("Piste précédente") { model.skip(.previous) }.keyboardShortcut(.leftArrow)
            Divider()
            Button("Augmenter le volume") { model.setVolume(min((model.state.volume ?? 0) + 1, Mdr.volumeMax)) }
                .keyboardShortcut(.upArrow)
            Button("Baisser le volume") { model.setVolume(max((model.state.volume ?? 0) - 1, 0)) }
                .keyboardShortcut(.downArrow)
            Divider()
            Button("Actualiser") { model.refreshAll() }.keyboardShortcut("r")
        }
        .disabled(!model.isConnected || model.state.battery == nil)
    }
}
