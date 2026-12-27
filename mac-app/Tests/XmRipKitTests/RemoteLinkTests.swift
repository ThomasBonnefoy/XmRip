import XCTest
@testable import XmRipKit

/// Lignes relevées dans le journal d'un Mac, adresse remplacée.
final class RemoteLinkTests: XCTestCase {
    private func line(_ time: String, _ message: String) -> String {
        "2026-12-24 \(time) Df bluetoothd[406:6851b0] [com.apple.bluetooth:Server.Remote] \(message)"
    }
    private func date(_ time: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter.date(from: "2026-12-24 \(time)")!
    }
    private let playing = "[RemoteMediaInfoMac] playbackState is 1", paused = "[RemoteMediaInfoMac] playbackState is 2"
    private let subscribed = "Registering 'playback status changed' event for device AA:BB:CC:DD:EE:FF"

    func testUnknownUntilALineIsRecognised() {
        var link = RemoteLink()
        link.observe(line: "Timestamp               Ty Process[PID:TID]")
        link.observe(line: "Filtering the log data using \"process == ...\"")
        link.observe(line: line("21:12:18.283", "Something new from Apple"))
        XCTAssertFalse(link.isKnown)
        XCTAssertFalse(link.isDeaf())
    }

    func testHealthyLink() {
        var link = RemoteLink()
        link.observe(line: line("21:12:18.283", "Received AVRCP Pause command from device AA:BB:CC:DD:EE:FF"))
        link.observe(line: line("21:12:18.420", paused))
        XCTAssertFalse(link.isDeaf(at: date("21:12:18.700")), "le casque a une seconde pour se réabonner")
        link.observe(line: line("21:12:18.734", subscribed))
        XCTAssertTrue(link.isKnown)
        XCTAssertFalse(link.isDeaf(at: date("21:13:30.000")))
        XCTAssertTrue(link.heard(since: date("21:12:18.000")))
        XCTAssertFalse(link.heard(since: date("21:12:19.000")))
    }

    func testDeafLink() {
        var link = RemoteLink()
        link.observe(line: line("21:12:18.734", subscribed))
        link.observe(line: line("21:13:35.721", playing))
        XCTAssertTrue(link.isDeaf(at: date("21:13:37.000")))
        link.observe(line: line("21:14:58.411", paused))
        link.observe(line: line("21:14:58.716", playing))
        XCTAssertTrue(link.isDeaf(at: date("21:14:58.800")), "un nouveau changement ne remet pas le délai à zéro")
        // Le casque se reconnecte.
        link.observe(line: line("21:25:08.921", "RemoteClient connect confirm device AA:BB:CC:DD:EE:FF with result 0"))
        link.observe(line: line("21:25:08.922", paused))
        link.observe(line: line("21:25:09.363", subscribed))
        XCTAssertFalse(link.isDeaf(at: date("21:25:30.000")))
    }
}
