import CoreGraphics
import Foundation
import Observation
import RFBClient

/// 접속 하나의 상태. `RFBConnection` 이벤트를 받아 화면 이미지로 바꾼다.
@MainActor @Observable
final class ViewerModel {
    enum Phase: Equatable {
        case idle
        case connecting
        case connected(name: String)
        case failed(String)
    }

    private(set) var phase = Phase.idle
    private(set) var image: CGImage?
    /// 화면 크기가 바뀔 때마다 늘어난다. 뷰가 확대 배율을 다시 맞추는 신호다.
    private(set) var sizeGeneration = 0

    private var connection: RFBConnection?

    var isActive: Bool {
        switch phase {
        case .connecting, .connected: true
        case .idle, .failed: false
        }
    }

    func connect(host: String, port: UInt16, username: String, password: String) {
        disconnect()
        phase = .connecting
        image = nil
        let connection = RFBConnection(host: host, port: port, username: username, password: password)
        connection.onEvent = { [weak self] event, framebuffer in
            self?.handle(event, framebuffer)
        }
        self.connection = connection
        connection.start()
    }

    func disconnect() {
        connection?.onEvent = nil
        connection?.cancel()
        connection = nil
        if isActive { phase = .idle }
    }

    /// 화면 좌표(프레임버퍼 픽셀)를 탭했다: 그 위치로 옮겨 왼쪽 버튼을 눌렀다 뗀다.
    func click(x: Int, y: Int) {
        connection?.sendPointer(buttons: 0, x: x, y: y)
        connection?.sendPointer(buttons: 1, x: x, y: y)
        connection?.sendPointer(buttons: 0, x: x, y: y)
    }

    func type(_ text: String) {
        for scalar in text.unicodeScalars { connection?.sendKey(Keysym.forCharacter(scalar)) }
    }

    func press(_ keysym: UInt32) { connection?.sendKey(keysym) }

    // MARK: 내부

    private func handle(_ event: RFBEvent, _ framebuffer: Framebuffer?) {
        switch event {
        case .connected(let name, _, _):
            phase = .connected(name: name)
            sizeGeneration += 1
        case .framebufferUpdated:
            if let framebuffer { image = Self.makeImage(framebuffer) }
        case .resized:
            sizeGeneration += 1
        case .bell:
            break
        case .failed(let error):
            connection = nil
            phase = .failed(error.localizedDescription)
        }
    }

    /// B,G,R,X 픽셀 → CGImage.
    static func makeImage(_ fb: Framebuffer) -> CGImage? {
        guard fb.width > 0, fb.height > 0,
              let provider = CGDataProvider(data: Data(fb.pixels) as CFData) else { return nil }
        return CGImage(
            width: fb.width, height: fb.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: fb.bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
