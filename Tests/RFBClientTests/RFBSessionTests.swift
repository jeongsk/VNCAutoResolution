import XCTest
@testable import RFBClient

/// 서버 바이트를 넣고 보낸 바이트·이벤트를 확인한다.
final class RFBSessionTests: XCTestCase {
    private var session: RFBSession!

    /// 작은 모듈러스로 빠르게(배치만 확인한다. 실제 복호화는 ARDAuthTests).
    private let prime: [UInt8] = [0xa2, 0x8f, 0x5b, 0x37, 0x6b, 0x04, 0x04, 0xf3]
    private let serverPublic: [UInt8] = [0x41, 0x05, 0x3a, 0xae, 0x47, 0x87, 0xf9, 0x0c]

    override func setUp() {
        session = RFBSession(username: "u", password: "p", randomBytes: { [UInt8](repeating: 7, count: $0) })
    }

    private func sends(_ outputs: [RFBSession.Output]) -> [[UInt8]] {
        outputs.compactMap { if case .send(let b) = $0 { b } else { nil } }
    }

    private func events(_ outputs: [RFBSession.Output]) -> [RFBEvent] {
        outputs.compactMap { if case .event(let e) = $0 { e } else { nil } }
    }

    private var challengeBytes: [UInt8] { [0, 2, 0, UInt8(prime.count)] + prime + serverPublic }

    private func serverInit(width: Int, height: Int, name: String = "mini") -> [UInt8] {
        var b: [UInt8] = []
        b.appendBE(UInt16(width)); b.appendBE(UInt16(height))
        b += [32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]
        b.appendBE(UInt32(name.utf8.count)); b += Array(name.utf8)
        return b
    }

    private func rectHeader(_ x: Int, _ y: Int, _ w: Int, _ h: Int, encoding: Int32) -> [UInt8] {
        var b: [UInt8] = []
        for v in [x, y, w, h] { b.appendBE(UInt16(v)) }
        b.appendBE(UInt32(bitPattern: encoding))
        return b
    }

    /// 버전부터 ServerInit까지 진행한다(4×2 화면).
    @discardableResult
    private func handshake(width: Int = 4, height: Int = 2) -> [RFBSession.Output] {
        _ = session.feed(Array("RFB 003.889\n".utf8))
        _ = session.feed([2, 30, 2])
        _ = session.feed(challengeBytes)
        _ = session.feed([0, 0, 0, 0])
        return session.feed(serverInit(width: width, height: height))
    }

    // MARK: 핸드셰이크

    func testHandshakeSequence() {
        XCTAssertEqual(sends(session.feed(Array("RFB 003.889\n".utf8))), [Array("RFB 003.008\n".utf8)], "3.889는 3.8로 답한다")
        XCTAssertEqual(sends(session.feed([7, 30, 33, 36, 31, 32, 2, 35])), [[30]])

        let response = sends(session.feed(challengeBytes))
        XCTAssertEqual(response.count, 1)
        XCTAssertEqual(response[0].count, 128 + prime.count)

        XCTAssertEqual(sends(session.feed([0, 0, 0, 0])), [[1]], "ClientInit shared=1")
        XCTAssertFalse(session.isReady)

        let out = session.feed(serverInit(width: 1920, height: 1080))
        XCTAssertEqual(events(out), [.connected(name: "mini", width: 1920, height: 1080)])
        XCTAssertEqual(sends(out), [
            ClientMessage.setPixelFormat(),
            ClientMessage.setEncodings([.raw, .copyRect, .desktopSize]),
            ClientMessage.framebufferUpdateRequest(incremental: false, x: 0, y: 0, width: 1920, height: 1080),
        ])
        XCTAssertTrue(session.isReady)
        XCTAssertEqual(session.framebuffer.width, 1920)
    }

    func testHandshakeFedByteByByte() {
        var all = Array("RFB 003.889\n".utf8) + [2, 30, 2] + challengeBytes + [0, 0, 0, 0] + serverInit(width: 4, height: 2)
        var collected: [RFBEvent] = []
        while !all.isEmpty { collected += events(session.feed([all.removeFirst()])) }
        XCTAssertEqual(collected, [.connected(name: "mini", width: 4, height: 2)])
    }

    func testVersion33IsRejected() {
        XCTAssertEqual(events(session.feed(Array("RFB 003.003\n".utf8))), [.failed(.unsupportedVersion("RFB 003.003"))])
    }

    func testVersion37RepliesWith37AndHasNoFailureReason() {
        XCTAssertEqual(sends(session.feed(Array("RFB 003.007\n".utf8))), [Array("RFB 003.007\n".utf8)])
        _ = session.feed([1, 30])
        _ = session.feed(challengeBytes)
        XCTAssertEqual(events(session.feed([0, 0, 0, 1])), [.failed(.authFailed(""))])
    }

    func testMissingType30Fails() {
        _ = session.feed(Array("RFB 003.008\n".utf8))
        XCTAssertEqual(events(session.feed([2, 2, 35])), [.failed(.unsupportedSecurity([2, 35]))])
    }

    func testServerRefusalReason() {
        _ = session.feed(Array("RFB 003.008\n".utf8))
        XCTAssertEqual(events(session.feed([0, 0, 0, 0, 4] + Array("busy".utf8))), [.failed(.serverRefused("busy"))])
    }

    func testAuthFailureReason() {
        _ = session.feed(Array("RFB 003.889\n".utf8))
        _ = session.feed([1, 30])
        _ = session.feed(challengeBytes)
        let reason = Array("Authentication failed".utf8)
        var bytes: [UInt8] = [0, 0, 0, 1]
        bytes.appendBE(UInt32(reason.count))
        XCTAssertEqual(events(session.feed(bytes + reason)), [.failed(.authFailed("Authentication failed"))])
    }

    // MARK: 화면 업데이트

    func testRawRectangleUpdatesPixelsAndRequestsIncremental() {
        handshake()
        let pixels: [UInt8] = [1, 2, 3, 0, 4, 5, 6, 0]
        let message: [UInt8] = [0, 0, 0, 1] + rectHeader(1, 1, 2, 1, encoding: 0) + pixels
        var outputs: [RFBSession.Output] = []
        for byte in message { outputs += session.feed([byte]) }   // 조각나서 와도 같다.

        XCTAssertEqual(events(outputs), [.framebufferUpdated])
        XCTAssertEqual(sends(outputs), [ClientMessage.framebufferUpdateRequest(incremental: true, x: 0, y: 0, width: 4, height: 2)])
        let row1 = Array(session.framebuffer.pixels[16..<32])
        XCTAssertEqual(row1, [0, 0, 0, 0] + pixels + [0, 0, 0, 0])
    }

    func testCopyRect() {
        handshake()
        _ = session.feed([0, 0, 0, 1] + rectHeader(0, 0, 1, 1, encoding: 0) + [9, 8, 7, 0])
        let out = session.feed([0, 0, 0, 1] + rectHeader(3, 1, 1, 1, encoding: 1) + [0, 0, 0, 0])
        XCTAssertEqual(events(out), [.framebufferUpdated])
        XCTAssertEqual(Array(session.framebuffer.pixels[28..<32]), [9, 8, 7, 0])
    }

    func testDesktopSizeResizesAndRequestsFullUpdate() {
        handshake()
        let out = session.feed([0, 0, 0, 1] + rectHeader(0, 0, 8, 6, encoding: -223))
        XCTAssertEqual(events(out), [.resized(width: 8, height: 6), .framebufferUpdated])
        XCTAssertEqual(sends(out), [ClientMessage.framebufferUpdateRequest(incremental: false, x: 0, y: 0, width: 8, height: 6)])
        XCTAssertEqual(session.framebuffer.pixels.count, 8 * 6 * 4)
    }

    func testBellColorMapAndCutTextAreSkipped() {
        handshake()
        var bytes: [UInt8] = [2]                                   // Bell
        bytes += [1, 0, 0, 0, 0, 1] + [UInt8](repeating: 0, count: 6) // SetColorMapEntries 1개
        bytes += [3, 0, 0, 0, 0, 0, 0, 5] + Array("hello".utf8)     // ServerCutText
        bytes += [0, 0, 0, 0]                                      // 빈 FramebufferUpdate
        XCTAssertEqual(events(session.feed(bytes)), [.bell, .framebufferUpdated])
    }

    func testUnknownMessageTypeFails() {
        handshake()
        XCTAssertEqual(events(session.feed([200])), [.failed(.unexpectedMessage(200))])
        XCTAssertTrue(session.feed([2]).isEmpty, "실패 뒤에는 아무것도 처리하지 않는다")
    }

    func testRawRectPartlyOutsideScreenDoesNotCrash() {
        handshake()
        let out = session.feed([0, 0, 0, 1] + rectHeader(3, 1, 2, 2, encoding: 0) + [UInt8](repeating: 1, count: 16))
        XCTAssertEqual(events(out), [.framebufferUpdated])
        XCTAssertEqual(Array(session.framebuffer.pixels[28..<32]), [1, 1, 1, 1])
    }

    // MARK: 입력

    func testKeysyms() {
        XCTAssertEqual(Keysym.forCharacter("a"), 0x61)
        XCTAssertEqual(Keysym.forCharacter("é"), 0xe9)
        XCTAssertEqual(Keysym.forCharacter("한"), 0x0100_0000 + 0xd55c)
        XCTAssertEqual(Keysym.forCharacter("\n"), Keysym.returnKey)
        XCTAssertEqual(ClientMessage.key(0xff0d, down: true), [4, 1, 0, 0, 0, 0, 0xff, 0x0d])
        XCTAssertEqual(ClientMessage.pointer(buttons: 1, x: 300, y: 2), [5, 1, 1, 44, 0, 2])
    }
}
