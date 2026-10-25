import Foundation

/// 서버 화면의 로컬 사본. 픽셀은 B,G,R,X 순서 4바이트(`ClientMessage.pixelFormat`).
public struct Framebuffer: Sendable, Equatable {
    public private(set) var width: Int
    public private(set) var height: Int
    public private(set) var pixels: [UInt8]

    public static let bytesPerPixel = 4
    public var bytesPerRow: Int { width * Self.bytesPerPixel }

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * Self.bytesPerPixel)
    }

    mutating func resize(width: Int, height: Int) { self = Framebuffer(width: width, height: height) }

    /// 사각형(rect) 안에서 `offset`바이트 위치부터 Raw 픽셀 바이트를 쓴다. 화면 밖 부분은 버린다.
    mutating func writeRaw(_ bytes: ArraySlice<UInt8>, rect: Rect, offset: Int) {
        let rowBytes = rect.width * Self.bytesPerPixel
        guard rowBytes > 0 else { return }
        var src = bytes.startIndex
        var position = offset
        while src < bytes.endIndex {
            let row = position / rowBytes
            let col = position % rowBytes
            let count = Swift.min(rowBytes - col, bytes.endIndex - src)
            let y = rect.y + row
            let xByte = rect.x * Self.bytesPerPixel + col
            if y < height, xByte < bytesPerRow {
                let visible = Swift.min(count, bytesPerRow - xByte)
                let dst = y * bytesPerRow + xByte
                pixels.replaceSubrange(dst..<dst + visible, with: bytes[src..<src + visible])
            }
            src += count
            position += count
        }
    }

    /// CopyRect: (srcX, srcY)의 같은 크기 사각형을 rect 위치로 복사한다. 겹치는 경우를 위해 사본에서 읽는다.
    mutating func copy(rect: Rect, fromX srcX: Int, fromY srcY: Int) {
        let w = Swift.min(rect.width, width - rect.x, width - srcX)
        guard w > 0 else { return }
        let rowLength = w * Self.bytesPerPixel
        let source = pixels
        for row in 0..<rect.height {
            let sy = srcY + row, dy = rect.y + row
            guard sy < height, dy < height else { break }
            let s = sy * bytesPerRow + srcX * Self.bytesPerPixel
            let d = dy * bytesPerRow + rect.x * Self.bytesPerPixel
            pixels.replaceSubrange(d..<d + rowLength, with: source[s..<s + rowLength])
        }
    }

    public struct Rect: Equatable, Sendable {
        public var x: Int, y: Int, width: Int, height: Int
    }
}
