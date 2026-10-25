import Foundation

/// Apple 인증(DH)에 필요한 만큼만 구현한 부호 없는 큰 정수. 모듈러 거듭제곱만 제공한다.
/// 32비트 limb를 작은 자리부터 저장하고, 곱셈은 몽고메리 곱(CIOS)으로 한다. 모듈러스는 홀수여야 한다(DH 소수).
struct BigUInt: Equatable {
    /// 작은 자리부터. 앞쪽(큰 자리)에 0 limb가 있을 수 있다.
    let limbs: [UInt32]

    init(limbs: [UInt32]) { self.limbs = limbs.isEmpty ? [0] : limbs }

    /// 빅엔디언 바이트로 만든다.
    init<C: Collection>(bigEndian bytes: C) where C.Element == UInt8 {
        var limbs = [UInt32](repeating: 0, count: max(1, (bytes.count + 3) / 4))
        for (i, byte) in bytes.reversed().enumerated() {
            limbs[i / 4] |= UInt32(byte) << (UInt32(i % 4) * 8)
        }
        self.init(limbs: limbs)
    }

    /// 빅엔디언 바이트. `length`보다 짧으면 앞에 0을 채운다. 길면 큰 자리를 버린다(호출하는 쪽이 모듈러스 길이로 부른다).
    func bigEndianBytes(length: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: length)
        for i in 0..<length {
            let limb = i / 4
            guard limb < limbs.count else { break }
            out[length - 1 - i] = UInt8(truncatingIfNeeded: limbs[limb] >> (UInt32(i % 4) * 8))
        }
        return out
    }

    /// `self ^ exponent mod modulus`. modulus는 홀수이고 self < modulus여야 한다.
    func power(_ exponent: BigUInt, modulus: BigUInt) -> BigUInt {
        let m = Self.trimmed(modulus.limbs)
        precondition(m[0] & 1 == 1, "모듈러스는 홀수여야 한다")
        let n = m.count
        let mPrime = Self.negativeInverse(m[0])
        let r2 = Self.rSquared(m)
        var one = [UInt32](repeating: 0, count: n)
        one[0] = 1

        let base = Self.montMul(Self.padded(limbs, n), r2, m, mPrime)
        var result = Self.montMul(one, r2, m, mPrime)   // R mod m (몽고메리 표현의 1)
        var bit = Self.bitCount(exponent.limbs)
        while bit > 0 {
            bit -= 1
            result = Self.montMul(result, result, m, mPrime)
            if (exponent.limbs[bit / 32] >> UInt32(bit % 32)) & 1 == 1 {
                result = Self.montMul(result, base, m, mPrime)
            }
        }
        return BigUInt(limbs: Self.montMul(result, one, m, mPrime))
    }

    // MARK: 내부

    private static func trimmed(_ l: [UInt32]) -> [UInt32] {
        var l = l
        while l.count > 1, l.last == 0 { l.removeLast() }
        return l
    }

    private static func padded(_ l: [UInt32], _ n: Int) -> [UInt32] {
        l.count >= n ? Array(l.prefix(n)) : l + [UInt32](repeating: 0, count: n - l.count)
    }

    private static func bitCount(_ l: [UInt32]) -> Int {
        guard let top = l.lastIndex(where: { $0 != 0 }) else { return 0 }
        return top * 32 + (32 - l[top].leadingZeroBitCount)
    }

    /// -m0^-1 mod 2^32 (뉴턴법, m0는 홀수).
    private static func negativeInverse(_ m0: UInt32) -> UInt32 {
        var inv: UInt32 = 1
        for _ in 0..<5 { inv = inv &* (2 &- m0 &* inv) }
        return 0 &- inv
    }

    /// R^2 mod m, R = 2^(32n). 1을 2·32n번 두 배로 만들며 m 이상이면 뺀다.
    private static func rSquared(_ m: [UInt32]) -> [UInt32] {
        let n = m.count
        var x = [UInt32](repeating: 0, count: n)
        x[0] = 1
        if n == 1, m[0] == 1 { return x }   // m = 1은 쓰지 않지만 무한 루프를 피한다.
        for _ in 0..<(2 * 32 * n) {
            var carry: UInt32 = 0
            for i in 0..<n {
                let v = x[i]
                x[i] = (v << 1) | carry
                carry = v >> 31
            }
            if carry == 1 || !less(x, m) { subtract(&x, m) }
        }
        return x
    }

    private static func less(_ a: [UInt32], _ b: [UInt32]) -> Bool {
        for i in stride(from: a.count - 1, through: 0, by: -1) where a[i] != b[i] {
            return a[i] < b[i]
        }
        return false
    }

    /// a -= b (같은 길이, 넘침은 버린다).
    private static func subtract(_ a: inout [UInt32], _ b: [UInt32]) {
        var borrow: UInt64 = 0
        for i in 0..<a.count {
            let d = UInt64(a[i]) &- UInt64(b[i]) &- borrow
            a[i] = UInt32(truncatingIfNeeded: d)
            borrow = (d >> 63) & 1
        }
    }

    /// 몽고메리 곱 a·b·R^-1 mod m (CIOS). a, b < m, 길이 n.
    private static func montMul(_ a: [UInt32], _ b: [UInt32], _ m: [UInt32], _ mPrime: UInt32) -> [UInt32] {
        let n = m.count
        var t = [UInt32](repeating: 0, count: n + 2)
        for i in 0..<n {
            var c: UInt64 = 0
            let bi = UInt64(b[i])
            for j in 0..<n {
                let s = UInt64(t[j]) + UInt64(a[j]) * bi + c
                t[j] = UInt32(truncatingIfNeeded: s)
                c = s >> 32
            }
            var s = UInt64(t[n]) + c
            t[n] = UInt32(truncatingIfNeeded: s)
            t[n + 1] = UInt32(s >> 32)

            let u = UInt64(t[0] &* mPrime)
            s = UInt64(t[0]) + u * UInt64(m[0])
            c = s >> 32
            for j in 1..<n {
                s = UInt64(t[j]) + u * UInt64(m[j]) + c
                t[j - 1] = UInt32(truncatingIfNeeded: s)
                c = s >> 32
            }
            s = UInt64(t[n]) + c
            t[n - 1] = UInt32(truncatingIfNeeded: s)
            t[n] = t[n + 1] + UInt32(s >> 32)
        }
        var result = Array(t[0..<n])
        if t[n] != 0 || !less(result, m) { subtract(&result, m) }
        return result
    }
}
