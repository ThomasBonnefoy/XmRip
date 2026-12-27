import XCTest
@testable import XmRipKit

final class ClientTests: XCTestCase {
    func testReusesTheSession() async throws {
        var opened = 0
        let client = HeadsetClient { _ in opened += 1; return FakeHeadset() }
        try await client.perform { try $0.setVolume(3) }
        try await client.perform { try $0.setVolume(4) }
        XCTAssertEqual(opened, 1)
    }

    func testRecoversFromADeadSession() async throws {
        var fakes: [FakeHeadset] = []
        let client = HeadsetClient { _ in fakes.append(FakeHeadset()); return fakes.last! }
        try await client.perform { try $0.setVolume(3) }
        fakes[0].close()
        try await client.perform { try $0.setVolume(4) }
        XCTAssertEqual(fakes.count, 2)
        XCTAssertTrue(fakes[1].requests.contains([0xA8, 0x20, 4]))
    }

    func testDoesNotReplayAnUnrepeatableAction() async throws {
        var opened = 0
        let client = HeadsetClient { _ in opened += 1; return FakeHeadset() }
        try await client.perform { _ in }
        do {
            try await client.perform(repeatable: false) { _ in throw MdrError.closed }
            XCTFail("l'erreur doit remonter")
        } catch { XCTAssertEqual(error as? MdrError, .closed) }
        XCTAssertEqual(opened, 1)
    }

    func testReleasesTheHeadsetWhenIdle() async throws {
        let client = HeadsetClient(idleLimit: 0.2) { _ in FakeHeadset() }
        let released = expectation(description: "liaison rendue")
        client.onLink = { if !$0 { released.fulfill() } }
        try await client.perform { _ in }
        await fulfillment(of: [released], timeout: 3)
    }

    /// La baisse n'est pas annoncée : seule une relecture la montre, sur la session déjà ouverte.
    func testRereadsTheBatteryOnAnOpenSession() async throws {
        let fake = FakeHeadset(battery: 64)
        var opened = 0
        let client = HeadsetClient { _ in opened += 1; return fake }
        let before = try await client.perform { try $0.refreshStatus() }
        fake.setBattery(18)
        let idle = try await client.perform { _ in }
        let after = try await client.perform { try $0.refreshStatus() }
        XCTAssertEqual([before, idle, after].map { $0.battery?.level }, [64, 64, 18])
        XCTAssertEqual(opened, 1)
    }

    func testPublishesSpontaneousChanges() async throws {
        let fake = FakeHeadset()
        let client = HeadsetClient { _ in fake }
        let seen = expectation(description: "volume annoncé")
        client.onState = { if $0.volume == 27 { seen.fulfill() } }
        try await client.perform { _ in }
        fake.notify([0xA9, 0x20, 27])
        await fulfillment(of: [seen], timeout: 3)
    }
}
