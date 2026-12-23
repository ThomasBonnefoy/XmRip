import XCTest
@testable import XmRipKit

final class FramerTests: XCTestCase {
    func testKnownFrame() {
        // Lecture de la batterie : 0C + 00 + taille 2 + 22 00, somme 0x30.
        XCTAssertEqual(MdrFramer.pack(type: 0x0C, seq: 0, payload: [0x22, 0x00]),
                       [0x3E, 0x0C, 0x00, 0x00, 0x00, 0x00, 0x02, 0x22, 0x00, 0x30, 0x3C])
    }

    func testRoundTripOfEveryByte() {
        let payload = (0...255).map { UInt8($0) }
        let raw = MdrFramer.pack(type: 0x0E, seq: 1, payload: payload)
        XCTAssertEqual(raw.dropFirst().dropLast().filter { $0 == 0x3E || $0 == 0x3C }.count, 0)
        XCTAssertEqual(MdrFramer.unpack(raw), MdrFrame(type: 0x0E, seq: 1, payload: payload))
    }

    func testEscapedChecksum() {
        // Contenus dont la somme tombe sur un octet réservé.
        for target in [0x3C, 0x3D, 0x3E] {
            let raw = MdrFramer.pack(type: 0x0C, seq: 0, payload: [UInt8(target - 0x0C - 1)])
            XCTAssertEqual(MdrFramer.unpack(raw)?.payload, [UInt8(target - 0x0D)])
        }
    }

    func testDamagedFramesAreRejected() {
        var raw = MdrFramer.pack(type: 0x0C, seq: 0, payload: [1, 2, 3])
        raw[8] ^= 1
        XCTAssertNil(MdrFramer.unpack(raw))
        XCTAssertNil(MdrFramer.unpack([0x3E, 0x3C]))
        XCTAssertNil(MdrFramer.unpack([0x3E, 0x0C, 0, 0, 0, 0, 0, 0x3D, 0x3C]))
    }

    func testReaderHandlesAnySplitAndNoise() {
        let a = MdrFramer.pack(type: 0x0C, seq: 0, payload: [0x3E, 0x3C]), b = MdrFramer.pack(type: 0x01, seq: 1, payload: [])
        let stream = [0x00, 0x11] + a + [0x3E, 0x05, 0x3C] + b
        for size in 1...stream.count {
            var reader = MdrFrameReader()
            var frames: [MdrFrame] = []
            for start in stride(from: 0, to: stream.count, by: size) {
                reader.feed(Array(stream[start..<min(start + size, stream.count)]))
                frames += reader.readAvailable()
            }
            XCTAssertEqual(frames.map(\.payload), [[0x3E, 0x3C], []], "découpage de \(size)")
        }
    }
}
