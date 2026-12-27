import AppKit
import IOKit.ps
import SwiftUI
import XmRipKit

/// Bulle sous la barre des menus, comme celle de macOS quand une manette ou des AirPods se connectent.
///
/// macOS dessine les siennes par un service réservé à ses propres programmes, et n'en montre pas pour un casque d'une
/// autre marque. Une activité en direct (ActivityKit, macOS 27.3) ne peut pas naître pendant que l'app est en
/// arrière-plan. La bulle est donc une fenêtre de l'app, aux mesures de celle de macOS. Elle laisse passer les clics.
@MainActor
final class Bubble {
    struct Content: Equatable {
        var title: String
        var message: String
        var battery: Battery?
        var look: HeadsetLook
    }

    @Observable
    final class Model {
        var content: Content?
        var isShown = false
    }

    private let model = Model()
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    var isVisible: Bool { model.isShown }

    func show(_ content: Content, for duration: Duration = .seconds(4)) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let panel = panel ?? makePanel()
        self.panel = panel
        let size = BubbleView.canvas
        // Comme macOS : au milieu en plein écran, sinon sous l'icône du Centre de contrôle. Aucune API ne donne la place
        // de l'icône, qui dépend de la largeur de l'heure : 170 pt est la mesure pour « dim. 27 déc. 01:07 ».
        let center = Self.isFullScreen(screen) ? screen.frame.midX : screen.frame.maxX - 170
        panel.setFrame(NSRect(x: center - size.width / 2, y: screen.visibleFrame.maxY - size.height, width: size.width, height: size.height), display: false)
        model.content = content
        if !isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            model.isShown = true
            fade(panel, to: 1, during: 0.4)
        }
        announce(content)
        hide(after: duration)
    }

    /// Complète la bulle déjà affichée ; sans effet sinon.
    func update(battery: Battery) {
        if isVisible, model.content?.battery != battery { model.content?.battery = battery }
    }

    private func hide(after duration: Duration) {
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            model.isShown = false
            if let panel { fade(panel, to: 0, during: 0.3) }
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            panel?.orderOut(nil)
        }
    }

    /// Sur la fenêtre entière : un verre à demi transparent dans une vue ne verrait plus ce qu'il y a derrière.
    private func fade(_ panel: NSPanel, to alpha: CGFloat, during duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = duration
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = alpha
        }
    }

    /// L'écran montre-t-il une app en plein écran ? `currentSystemPresentationOptions` ne le dit pas pour toutes les apps :
    /// on lit la liste des espaces de macOS. Elle n'est pas publique ; si elle disparaît, la bulle reste à droite.
    private static func isFullScreen(_ screen: NSScreen) -> Bool {
        typealias Connection = @convention(c) () -> Int32
        typealias Spaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
        let library = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connection = dlsym(library, "CGSMainConnectionID"), let spaces = dlsym(library, "CGSCopyManagedDisplaySpaces"),
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let displays = unsafeBitCast(spaces, to: Spaces.self)(unsafeBitCast(connection, to: Connection.self)())?.takeRetainedValue() as? [[String: Any]]
        else { return false }
        let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        // « Main » quand les écrans partagent les mêmes espaces.
        let display = displays.first { $0["Display Identifier"] as? String == uuid } ?? displays.first
        return (display?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: BubbleView(model: model))
        return panel
    }

    private func announce(_ content: Content) {
        let text = [content.title, content.message, content.battery.map { "\($0.level) %" }].compactMap { $0 }.joined(separator: ", ")
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

private struct BubbleView: View {
    let model: Bubble.Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// La fenêtre déborde de la bulle, pour l'ombre et l'animation.
    static let canvas = CGSize(width: 368, height: 154)

    var body: some View {
        VStack {
            if let content = model.content { BubbleCapsule(content: content) }
        }
        // macOS fait paraître la sienne sur place, presque à sa taille.
        .scaleEffect(model.isShown || reduceMotion ? 1 : 0.93)
        .animation(.smooth(duration: model.isShown ? 0.4 : 0.3), value: model.isShown)
        .animation(.easeInOut(duration: 0.25), value: model.content)
        .padding(.top, 10).padding(.leading, 40)
        .frame(width: Self.canvas.width, height: Self.canvas.height, alignment: .topLeading)
    }
}

/// Mesures relevées sur la bulle de macOS 27.3 pour une manette DualSense.
private struct BubbleCapsule: View {
    let content: Bubble.Content

    var body: some View {
        VStack(spacing: 1) {
            Text(content.title).fontWeight(.medium).lineLimit(1)
            Text(content.message).foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .contentTransition(.opacity)
        .padding(.horizontal, 56)
        .frame(width: 287.5, height: 52)
        .overlay(alignment: .leading) { HeadsetPhoto(look: content.look).frame(width: 36, height: 36).padding(.leading, 12) }
        .overlay(alignment: .trailing) {
            if let battery = content.battery { BatteryRing(battery: battery).padding(.trailing, 16).transition(.opacity) }
        }
        .modifier(BubbleBackground())
    }
}

private struct BubbleBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            // Verre des bulles de macOS. Il suit la teinte choisie dans Réglages > Apparence.
            content.glassEffect(.clear, in: .capsule).overlay {
                // Celui donné aux apps n'a pas leur liseré clair, en haut et en bas.
                let shine = LinearGradient(colors: [.white, .clear, .white], startPoint: .top, endPoint: .bottom)
                ZStack {
                    Capsule().strokeBorder(shine, lineWidth: 1).opacity(0.1)
                    Capsule().strokeBorder(shine, lineWidth: 0.5).opacity(0.085)
                }
                .blendMode(.plusLighter)
            }
        } else {
            content.background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        }
    }
}

/// Anneau de charge. Vert et non couleur d'accentuation : avec un accent rouge, il aurait toujours l'air vide.
private struct BatteryRing: View {
    let battery: Battery

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 3)
            Circle().trim(from: 0, to: Double(battery.level) / 100).stroke(battery.isLow ? .red : .green, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(battery.level)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
        }
        .frame(width: 28, height: 28)
    }
}

/// Batterie que le casque donne à macOS. Connue moins d'une seconde après la connexion, bien avant
/// la liaison de contrôle, et sans ouvrir celle-ci. La fonction n'est pas publique : nil si une version de macOS la retire.
enum SystemBattery {
    private typealias Copy = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    private static let accessories: Int32 = 4
    private static let copy = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPSCopyPowerSourcesByType").map { unsafeBitCast($0, to: Copy.self) }

    static func read(name: String) -> Battery? {
        guard let info = copy?(accessories)?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  values[kIOPSNameKey] as? String == name, let level = values[kIOPSCurrentCapacityKey] as? Int else { continue }
            return Battery(level: level, charging: values[kIOPSIsChargingKey] as? Bool == true ? .charging : .no)
        }
        return nil
    }
}
