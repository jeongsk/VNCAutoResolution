import XCTest
@testable import VNCAutoResolutionCore

/// 목표 해상도는 맥 피어 세션 신호가 있을 때만 적용한다(#21). 아이폰처럼 이 앱 없이 들어온 접속은 해상도를 바꾸지 않는다.
final class PeerSessionGateTests: XCTestCase {
    private var vnc: FakeVNCDetector!
    private var display: FakeDisplay!
    private var settings: FakeSettingsStore!
    private var clock: FakeClock!
    private var core: AppCore!

    override func setUp() {
        vnc = FakeVNCDetector()
        display = FakeDisplay()
        settings = FakeSettingsStore()
        clock = FakeClock()
        settings.targetResolutionID = FakeDisplay.small.id
        core = AppCore(vnc: vnc, display: display, settings: settings, clock: clock)
    }

    private func vncConnect() { vnc.clients = ["192.168.0.7"]; core.tick() }
    private func vncDisconnect() { vnc.clients = []; core.tick(); core.tick() }

    func testConnectionWithoutPeerSessionKeepsResolution() {
        vncConnect()
        for _ in 0..<3 { clock.advance(by: 30); core.tick() }
        vncDisconnect()

        XCTAssertTrue(display.applied.isEmpty)
        XCTAssertNil(settings.originalResolutionID)
    }

    func testPeerSessionBeforeConnectionAppliesTarget() {
        core.startMacPeerSession()
        vncConnect()

        XCTAssertEqual(display.applied, [FakeDisplay.small.id])
    }

    func testPeerSessionArrivingAfterConnectionAppliesTarget() {
        vncConnect()
        XCTAssertTrue(display.applied.isEmpty)

        core.startMacPeerSession()
        XCTAssertEqual(display.applied, [FakeDisplay.small.id])
        XCTAssertEqual(settings.originalResolutionID, FakeDisplay.hd.id)
    }

    func testPeerSessionEndingDuringConnectionRestoresOriginal() {
        core.startMacPeerSession()
        vncConnect()
        core.endMacPeerSession()

        XCTAssertEqual(display.applied, [FakeDisplay.small.id, FakeDisplay.hd.id])
        XCTAssertNil(settings.originalResolutionID)
        XCTAssertTrue(core.resolution.isConnected, "VNC 세션은 이어진다(아이폰만 남은 경우)")
    }

    func testPeerSessionExpiringDuringConnectionRestoresOriginal() {
        core.startMacPeerSession()
        vncConnect()
        clock.advance(by: core.inputSync.sessionTTL + 1)
        core.tick()

        XCTAssertEqual(display.applied, [FakeDisplay.small.id, FakeDisplay.hd.id])
    }

    func testManualRestoreIsNotUndoneByUnrelatedSyncChanges() {
        core.startMacPeerSession()
        vncConnect()
        core.resolution.restoreOriginal()
        // 피어 세션 여부가 그대로인 상태 변화(세션 신호 갱신)로는 다시 적용하지 않는다.
        core.startMacPeerSession()

        XCTAssertEqual(display.applied, [FakeDisplay.small.id, FakeDisplay.hd.id])
    }

    func testApplyNowIsNotGated() {
        core.resolution.applyTargetNow()

        XCTAssertEqual(display.applied, [FakeDisplay.small.id])
    }
}
