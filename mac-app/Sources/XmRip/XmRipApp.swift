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
            MainWindow().environment(model).onAppear { delegate.showInDock() }
        }
        .defaultSize(width: 860, height: 700)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Casque") { HeadsetCommands(model: model) }
        }

        Settings { SettingsWindow().environment(model).onAppear { delegate.showInDock() } }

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
    /// `--demo [couleur] [batterie]` : faux casque en mémoire, pour essayer l'interface sans le vrai.
    let model: HeadsetModel = {
        let arguments = CommandLine.arguments
        guard let i = arguments.firstIndex(of: "--demo") else { return HeadsetModel() }
        let numbers = arguments[(i + 1)...].prefix(2).map { UInt8($0) }
        return HeadsetModel(demoColor: numbers.first.flatMap { $0 } ?? 1, demoBattery: numbers.dropFirst().first.flatMap { $0 } ?? 64)
    }()

    /// Sans fenêtre, l'app continue tant qu'elle sert à quelque chose : barre des menus ou gestes du casque.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.showsMenuBar && !model.holdsConnection }

    // MARK: Dock

    // `LSUIElement` lance l'app hors du Dock. Elle n'y passe que le temps d'une fenêtre, pour avoir sa barre de menus.

    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in
            // La fenêtre est encore visible à cet instant.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.leaveDockIfUnused() } }
        }
        // Ouverte avec la session, l'app reste discrète. `--background` fait pareil, pour l'essayer.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if atLogin || CommandLine.arguments.contains("--background") { windows.forEach { $0.close() } }
    }

    func showInDock() {
        guard NSApp.activationPolicy() != .regular else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    private func leaveDockIfUnused() {
        if windows.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    /// Les vraies fenêtres, réduites comprises ; pas le panneau de la barre des menus.
    private var windows: [NSWindow] { NSApp.windows.filter { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) } }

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
