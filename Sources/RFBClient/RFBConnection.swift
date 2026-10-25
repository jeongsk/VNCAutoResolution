import Foundation
import Network

/// `RFBSession`을 TCP(`NWConnection`)에 잇는 얇은 계층.
/// 세션은 내부 큐에서만 다룬다. 이벤트와 화면 사본은 `onEvent`로 메인 큐에 전달한다.
public final class RFBConnection: @unchecked Sendable {
    /// 메인 큐에서 불린다. `.framebufferUpdated`와 함께 그 시점의 화면 사본이 온다.
    public var onEvent: (@MainActor (RFBEvent, Framebuffer?) -> Void)?

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.jeongsk.VNCAutoResolution.rfb")
    private let session: RFBSession
    private var finished = false

    public init(host: String, port: UInt16, username: String, password: String) {
        connection = NWConnection(
            host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 5900, using: .tcp)
        session = RFBSession(username: username, password: password)
    }

    public func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.receive()
            case .failed(let error): self?.finish(.connectionFailed(error.localizedDescription))
            case .waiting(let error): self?.finish(.connectionFailed(error.localizedDescription))
            default: break
            }
        }
        connection.start(queue: queue)
    }

    public func cancel() {
        queue.async { [self] in
            finished = true
            connection.cancel()
        }
    }

    public func sendPointer(buttons: UInt8, x: Int, y: Int) {
        send(ClientMessage.pointer(buttons: buttons, x: x, y: y))
    }

    /// 키를 눌렀다 뗀다.
    public func sendKey(_ keysym: UInt32) {
        send(ClientMessage.key(keysym, down: true) + ClientMessage.key(keysym, down: false))
    }

    // MARK: 내부

    private func send(_ bytes: [UInt8]) {
        queue.async { [self] in
            guard !finished, session.isReady else { return }
            connection.send(content: Data(bytes), completion: .idempotent)
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self, !finished else { return }
            if let data, !data.isEmpty { handle(session.feed(data)) }
            if let error { finish(.connectionFailed(error.localizedDescription)); return }
            if isComplete { finish(.closed); return }
            if !finished { receive() }
        }
    }

    private func handle(_ outputs: [RFBSession.Output]) {
        for output in outputs {
            switch output {
            case .send(let bytes):
                connection.send(content: Data(bytes), completion: .idempotent)
            case .event(.failed(let error)):
                finish(error)
            case .event(let event):
                let snapshot = event == .framebufferUpdated ? session.framebuffer : nil
                deliver(event, snapshot)
            }
        }
    }

    private func finish(_ error: RFBError) {
        guard !finished else { return }
        finished = true
        connection.cancel()
        deliver(.failed(error), nil)
    }

    private func deliver(_ event: RFBEvent, _ framebuffer: Framebuffer?) {
        let handler = onEvent
        DispatchQueue.main.async { MainActor.assumeIsolated { handler?(event, framebuffer) } }
    }
}
