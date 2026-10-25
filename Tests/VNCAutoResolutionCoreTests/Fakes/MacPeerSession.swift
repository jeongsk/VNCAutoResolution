@testable import VNCAutoResolutionCore

extension AppCore {
    /// 뷰어 앱을 실행 중인 맥 피어가 붙어 세션 신호를 보낸 상태로 만든다.
    /// 목표 해상도는 이 신호가 있을 때만 적용된다(#21).
    func startMacPeerSession(connection id: PeerConnectionID = 900, deviceID: String = "macbook") {
        peers.handle(.connected(id, route: .manual, isOutbound: true))
        peers.handle(.received(id, PeerCodec.encode(
            .hello(deviceID: deviceID, name: "맥북", protocolVersion: 1, route: nil))))
        peers.handle(.received(id, PeerCodec.encode(.session(deviceID: deviceID, active: true))))
    }

    /// 맥 피어가 세션 종료 신호를 보낸다.
    func endMacPeerSession(connection id: PeerConnectionID = 900, deviceID: String = "macbook") {
        peers.handle(.received(id, PeerCodec.encode(.session(deviceID: deviceID, active: false))))
    }
}
