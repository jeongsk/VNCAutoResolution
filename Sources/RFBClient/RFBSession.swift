import Foundation

public enum RFBEvent: Sendable, Equatable {
    /// 핸드셰이크가 끝났다(ServerInit 수신).
    case connected(name: String, width: Int, height: Int)
    /// FramebufferUpdate 하나를 모두 반영했다. `framebuffer`를 읽어 그린다.
    case framebufferUpdated
    case resized(width: Int, height: Int)
    case bell
    case failed(RFBError)
}

/// RFB 클라이언트 프로토콜 상태 머신. 입출력이 없다: 받은 바이트를 `feed`로 넣으면 보낼 바이트와 이벤트가 나온다.
/// 스레드: 한 큐에서만 쓴다(`RFBConnection`이 자기 큐에서 부른다).
public final class RFBSession {
    public enum Output: Equatable {
        case send([UInt8])
        case event(RFBEvent)
    }

    public private(set) var framebuffer = Framebuffer(width: 0, height: 0)
    public private(set) var serverName = ""

    private let username: String
    private let password: String
    private let randomBytes: (Int) -> [UInt8]

    private enum State {
        case version
        case securityTypes
        case refusalReason
        case ardChallenge
        case securityResult
        case authFailureReason
        case serverInit
        case message
        case updateHeader
        case rectHeader(remaining: Int)
        case raw(Framebuffer.Rect, offset: Int, remaining: Int)
        case copyRect(Framebuffer.Rect, remaining: Int)
        case colorMapHeader
        case cutTextHeader
        case skip(bytes: Int)
        case failed
    }

    private var state = State.version
    private var minorVersion = 8
    /// DesktopSize를 받은 뒤 다음 요청은 전체 화면(non-incremental)으로 한다.
    private var needsFullUpdate = false

    private var buffer: [UInt8] = []
    private var head = 0
    private var outputs: [Output] = []

    public convenience init(username: String, password: String) {
        self.init(username: username, password: password, randomBytes: ARDAuth.secureRandomBytes)
    }

    init(username: String, password: String, randomBytes: @escaping (Int) -> [UInt8]) {
        self.username = username
        self.password = password
        self.randomBytes = randomBytes
    }

    public var isReady: Bool {
        switch state {
        case .version, .securityTypes, .refusalReason, .ardChallenge, .securityResult, .authFailureReason,
             .serverInit, .failed: false
        default: true
        }
    }

    /// 받은 바이트를 넣는다. 처리할 수 있는 만큼 처리하고 결과를 돌려준다.
    public func feed<C: Collection>(_ bytes: C) -> [Output] where C.Element == UInt8 {
        buffer.append(contentsOf: bytes)
        while stepIfPossible() {}
        if head > 1 << 16, head * 2 > buffer.count {
            buffer.removeFirst(head)
            head = 0
        }
        defer { outputs = [] }
        return outputs
    }

    // MARK: 단계

    private var available: Int { buffer.count - head }

    private func peek(_ n: Int) -> ArraySlice<UInt8>? { available >= n ? buffer[head..<head + n] : nil }

    private func take(_ n: Int) -> ArraySlice<UInt8>? {
        guard let s = peek(n) else { return nil }
        head += n
        return s
    }

    private func send(_ bytes: [UInt8]) { outputs.append(.send(bytes)) }
    private func emit(_ event: RFBEvent) { outputs.append(.event(event)) }

    private func fail(_ error: RFBError) {
        state = .failed
        emit(.failed(error))
    }

    /// 한 단계를 진행했으면 true, 바이트가 모자라거나 끝났으면 false.
    private func stepIfPossible() -> Bool {
        switch state {
        case .version:
            guard let line = take(12) else { return false }
            let text = String(decoding: line, as: UTF8.self)
            guard text.hasPrefix("RFB "), let dot = text.firstIndex(of: "."),
                  let major = Int(text[text.index(text.startIndex, offsetBy: 4)..<dot]),
                  let minor = Int(text[text.index(after: dot)...].trimmingCharacters(in: .newlines))
            else { fail(.unsupportedVersion(text)); return false }
            guard major == 3, minor >= 7 else { fail(.unsupportedVersion(text.trimmingCharacters(in: .newlines))); return false }
            // 3.889(Apple)는 3.8로 다룬다.
            minorVersion = minor == 7 ? 7 : 8
            send(Array("RFB 003.00\(minorVersion)\n".utf8))
            state = .securityTypes

        case .securityTypes:
            guard let n = peek(1)?.first else { return false }
            if n == 0 { head += 1; state = .refusalReason; return true }
            guard let types = take(1 + Int(n))?.dropFirst() else { return false }
            guard types.contains(ARDAuth.securityType) else { fail(.unsupportedSecurity(Array(types))); return false }
            send([ARDAuth.securityType])
            state = .ardChallenge

        case .refusalReason, .authFailureReason:
            guard let lengthBytes = peek(4) else { return false }
            let length = Int(lengthBytes.readUInt32())
            guard let all = take(4 + length) else { return false }
            let reason = String(decoding: all.dropFirst(4), as: UTF8.self)
            if case .refusalReason = state { fail(.serverRefused(reason)) } else { fail(.authFailed(reason)) }
            return false

        case .ardChallenge:
            guard let header = peek(4) else { return false }
            let keyLength = Int(header.dropFirst(2).readUInt16())
            guard keyLength > 0, let all = take(4 + 2 * keyLength) else { return keyLength == 0 ? failed(.authFailed("잘못된 인증 재료")) : false }
            let body = Array(all.dropFirst(4))
            let challenge = ARDAuth.Challenge(
                generator: Array(all.prefix(2)), prime: Array(body[0..<keyLength]),
                serverPublicKey: Array(body[keyLength..<2 * keyLength]))
            do {
                send(try ARDAuth.response(to: challenge, username: username, password: password, randomBytes: randomBytes))
            } catch {
                fail(error as? RFBError ?? .authFailed("\(error)")); return false
            }
            state = .securityResult

        case .securityResult:
            guard let result = take(4) else { return false }
            if result.readUInt32() == 0 {
                send([1])   // ClientInit, shared=1: 다른 클라이언트(맥북) 세션을 끊지 않는다.
                state = .serverInit
            } else if minorVersion >= 8 {
                state = .authFailureReason
            } else {
                fail(.authFailed("")); return false
            }

        case .serverInit:
            guard let header = peek(24) else { return false }
            let nameLength = Int(header.dropFirst(20).readUInt32())
            guard let all = take(24 + nameLength) else { return false }
            let width = Int(all.readUInt16()), height = Int(all.dropFirst(2).readUInt16())
            serverName = String(decoding: all.dropFirst(24), as: UTF8.self)
            framebuffer = Framebuffer(width: width, height: height)
            emit(.connected(name: serverName, width: width, height: height))
            send(ClientMessage.setPixelFormat())
            send(ClientMessage.setEncodings([.raw, .copyRect, .desktopSize]))
            send(ClientMessage.framebufferUpdateRequest(incremental: false, x: 0, y: 0, width: width, height: height))
            state = .message

        case .message:
            guard let type = peek(1)?.first else { return false }
            switch type {
            case 0: state = .updateHeader
            case 1: state = .colorMapHeader
            case 2: head += 1; emit(.bell)
            case 3: state = .cutTextHeader
            default: fail(.unexpectedMessage(type)); return false
            }

        case .updateHeader:
            guard let header = take(4) else { return false }
            let count = Int(header.dropFirst(2).readUInt16())
            if count == 0 { finishUpdate() } else { state = .rectHeader(remaining: count) }

        case .rectHeader(let remaining):
            guard let h = take(12) else { return false }
            let rect = Framebuffer.Rect(
                x: Int(h.readUInt16()), y: Int(h.dropFirst(2).readUInt16()),
                width: Int(h.dropFirst(4).readUInt16()), height: Int(h.dropFirst(6).readUInt16()))
            let encoding = Int32(bitPattern: h.dropFirst(8).readUInt32())
            switch ClientMessage.Encoding(rawValue: encoding) {
            case .raw:
                let total = rect.width * rect.height * Framebuffer.bytesPerPixel
                if total == 0 { nextRect(remaining - 1) } else { state = .raw(rect, offset: 0, remaining: remaining) }
            case .copyRect:
                state = .copyRect(rect, remaining: remaining)
            case .desktopSize:
                framebuffer.resize(width: rect.width, height: rect.height)
                needsFullUpdate = true
                emit(.resized(width: rect.width, height: rect.height))
                nextRect(remaining - 1)
            case nil:
                fail(.unexpectedMessage(0)); return false
            }

        case .raw(let rect, let offset, let remaining):
            let total = rect.width * rect.height * Framebuffer.bytesPerPixel
            let count = min(available, total - offset)
            guard count > 0 else { return false }
            framebuffer.writeRaw(buffer[head..<head + count], rect: rect, offset: offset)
            head += count
            if offset + count == total { nextRect(remaining - 1) } else { state = .raw(rect, offset: offset + count, remaining: remaining) }

        case .copyRect(let rect, let remaining):
            guard let src = take(4) else { return false }
            framebuffer.copy(rect: rect, fromX: Int(src.readUInt16()), fromY: Int(src.dropFirst(2).readUInt16()))
            nextRect(remaining - 1)

        case .colorMapHeader:
            guard let header = take(6) else { return false }
            state = .skip(bytes: Int(header.dropFirst(4).readUInt16()) * 6)

        case .cutTextHeader:
            guard let header = take(8) else { return false }
            state = .skip(bytes: Int(header.dropFirst(4).readUInt32()))

        case .skip(let bytes):
            let count = min(available, bytes)
            head += count
            if count == bytes { state = .message } else { state = .skip(bytes: bytes - count); return false }

        case .failed:
            return false
        }
        return true
    }

    private func failed(_ error: RFBError) -> Bool {
        fail(error)
        return false
    }

    private func nextRect(_ remaining: Int) {
        if remaining > 0 { state = .rectHeader(remaining: remaining) } else { finishUpdate() }
    }

    private func finishUpdate() {
        state = .message
        emit(.framebufferUpdated)
        send(ClientMessage.framebufferUpdateRequest(
            incremental: !needsFullUpdate, x: 0, y: 0, width: framebuffer.width, height: framebuffer.height))
        needsFullUpdate = false
    }
}

extension Collection where Element == UInt8 {
    func readUInt16() -> UInt16 {
        var it = makeIterator()
        return UInt16(it.next()!) << 8 | UInt16(it.next()!)
    }

    func readUInt32() -> UInt32 {
        var it = makeIterator()
        var v: UInt32 = 0
        for _ in 0..<4 { v = v << 8 | UInt32(it.next()!) }
        return v
    }
}
