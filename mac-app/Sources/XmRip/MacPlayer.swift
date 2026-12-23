import Foundation
import XmRipKit

/// Morceau en cours sur le Mac, quelle que soit l'app qui joue, et commandes de lecture.
///
/// macOS ne donne au casque ni le titre (il envoie « Not Provided ») ni un état lecture ou pause fiable. Le Mac le
/// connaît par MediaRemote, un framework privé qu'il ne laisse lire qu'à ses propres programmes : on passe donc par
/// `osascript`. Si une version de macOS ferme cet accès, on retombe sur ce que dit le casque.
enum MacPlayer {
    /// Nil si rien n'est en cours ou si macOS ne répond pas.
    static func current() async -> Playback? {
        struct Info: Decodable { var playing: Bool; var title: String?; var artist: String?; var album: String? }
        guard let output = await run(read), let info = try? JSONDecoder().decode(Info.self, from: Data(output.utf8)) else { return nil }
        func text(_ s: String?) -> String? { s.flatMap { $0.isEmpty ? nil : $0 } }
        var playback = Playback()
        (playback.isPlaying, playback.title) = (info.playing, text(info.title))
        (playback.artist, playback.album) = (text(info.artist), text(info.album))
        return playback
    }

    /// Faux si macOS a refusé la commande.
    static func send(_ command: PlaybackCommand) async -> Bool {
        let code: Int
        switch command {
        case .play: code = 0
        case .pause: code = 1
        case .next: code = 4
        case .previous: code = 5
        }
        return await run(write, String(code)) == "true"
    }

    private static let load = """
    ObjC.import('Foundation');
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;

    """

    private static let read = load + """
    function run() {
      const R = $.NSClassFromString('MRNowPlayingRequest'), info = R.localNowPlayingItem.nowPlayingInfo;
      const get = k => { const v = info.valueForKey('kMRMediaRemoteNowPlayingInfo' + k); return v.isNil() ? null : String(ObjC.unwrap(v)) };
      return JSON.stringify({playing: !!R.localIsPlaying, title: get('Title'), artist: get('Artist'), album: get('Album')});
    }
    """

    private static let write = load + """
    function run(args) {
      ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]);
      const accepted = $.MRMediaRemoteSendCommand(Number(args[0]), $());
      // La commande part en arrière-plan : quitter tout de suite la perdrait.
      $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.4));
      return String(accepted);
    }
    """

    /// Sortie du script, ou nil s'il échoue ou dépasse trois secondes.
    private static func run(_ script: String, _ arguments: String...) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-l", "JavaScript", "-e", script] + arguments
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { return done.resume(returning: nil) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if process.isRunning { process.terminate() } }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                done.resume(returning: process.terminationStatus == 0 ? output : nil)
            }
        }
    }
}
