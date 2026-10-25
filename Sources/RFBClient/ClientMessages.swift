import Foundation

/// 클라이언트 → 서버 메시지 인코딩 (RFC 6143 7.5).
public enum ClientMessage {
    /// 32bpp, depth 24, little-endian, true color, R/G/B 시프트 16/8/0. 메모리 배치는 B,G,R,X.
    static let pixelFormat: [UInt8] = [32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]

    public enum Encoding: Int32 {
        case raw = 0
        case copyRect = 1
        case desktopSize = -223
    }

    static func setPixelFormat() -> [UInt8] { [0, 0, 0, 0] + pixelFormat }

    static func setEncodings(_ encodings: [Encoding]) -> [UInt8] {
        var out: [UInt8] = [2, 0]
        out.appendBE(UInt16(encodings.count))
        for e in encodings { out.appendBE(UInt32(bitPattern: e.rawValue)) }
        return out
    }

    static func framebufferUpdateRequest(incremental: Bool, x: Int, y: Int, width: Int, height: Int) -> [UInt8] {
        var out: [UInt8] = [3, incremental ? 1 : 0]
        for v in [x, y, width, height] { out.appendBE(UInt16(clamping: v)) }
        return out
    }

    /// `buttons`: 비트 0 = 왼쪽, 1 = 가운데, 2 = 오른쪽.
    public static func pointer(buttons: UInt8, x: Int, y: Int) -> [UInt8] {
        var out: [UInt8] = [5, buttons]
        out.appendBE(UInt16(clamping: max(0, x)))
        out.appendBE(UInt16(clamping: max(0, y)))
        return out
    }

    public static func key(_ keysym: UInt32, down: Bool) -> [UInt8] {
        var out: [UInt8] = [4, down ? 1 : 0, 0, 0]
        out.appendBE(keysym)
        return out
    }
}

/// X11 keysym.
public enum Keysym {
    public static let backSpace: UInt32 = 0xff08
    public static let tab: UInt32 = 0xff09
    public static let returnKey: UInt32 = 0xff0d
    public static let escape: UInt32 = 0xff1b

    /// 글자 하나의 keysym. 줄바꿈·탭은 특수 키로, Latin-1은 코드 그대로, 그 밖은 0x01000000 + 유니코드.
    public static func forCharacter(_ scalar: Unicode.Scalar) -> UInt32 {
        switch scalar {
        case "\n", "\r": return returnKey
        case "\t": return tab
        default:
            let v = scalar.value
            return (0x20...0x7e).contains(v) || (0xa0...0xff).contains(v) ? v : 0x0100_0000 + v
        }
    }
}

extension Array where Element == UInt8 {
    mutating func appendBE(_ v: UInt16) { append(UInt8(v >> 8)); append(UInt8(v & 0xff)) }
    mutating func appendBE(_ v: UInt32) { for s in stride(from: 24, through: 0, by: -8) { append(UInt8((v >> UInt32(s)) & 0xff)) } }
}
