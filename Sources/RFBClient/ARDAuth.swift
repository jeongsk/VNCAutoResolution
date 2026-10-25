import CommonCrypto
import CryptoKit
import Foundation

/// RFB 보안 타입 30(Apple Remote Desktop 인증). macOS 화면 공유에 맥 계정 이름·암호로 로그인한다.
/// 바이트 배치는 libvncclient `HandleARDAuth`와 같다.
///
/// 서버 → generator(u16) keyLen(u16) prime(keyLen) serverPublicKey(keyLen)
/// 클라이언트 → AES-128-ECB(MD5(sharedSecret), {user[64], pass[64]}) (128바이트) + clientPublicKey(keyLen)
public enum ARDAuth {
    public static let securityType: UInt8 = 30
    static let credentialFieldLength = 64

    /// 서버가 보낸 인증 재료.
    struct Challenge: Equatable {
        var generator: [UInt8]
        var prime: [UInt8]
        var serverPublicKey: [UInt8]
        var keyLength: Int { prime.count }
    }

    /// 서버로 보낼 응답(암호문 128바이트 + 클라이언트 공개키).
    /// `privateKey`는 테스트에서만 넘긴다. 없으면 keyLen 바이트 난수를 쓴다.
    static func response(
        to challenge: Challenge, username: String, password: String,
        privateKey: [UInt8]? = nil, randomBytes: (Int) -> [UInt8] = secureRandomBytes
    ) throws -> [UInt8] {
        let keyLength = challenge.keyLength
        let p = BigUInt(bigEndian: challenge.prime)
        let g = BigUInt(bigEndian: challenge.generator)
        let priv = BigUInt(bigEndian: privateKey ?? randomBytes(keyLength))

        let publicKey = g.power(priv, modulus: p).bigEndianBytes(length: keyLength)
        let shared = BigUInt(bigEndian: challenge.serverPublicKey).power(priv, modulus: p)
            .bigEndianBytes(length: keyLength)
        let key = Array(Insecure.MD5.hash(data: shared))

        var plain = randomBytes(credentialFieldLength * 2)
        put(username, into: &plain, at: 0)
        put(password, into: &plain, at: credentialFieldLength)
        return try aes128ECB(encrypt: true, key: key, plain) + publicKey
    }

    /// 문자열을 NUL로 끝내 64바이트 칸에 넣는다. 넘치면 잘라서 마지막 바이트를 NUL로 둔다.
    private static func put(_ text: String, into buffer: inout [UInt8], at offset: Int) {
        let bytes = Array(text.utf8.prefix(credentialFieldLength - 1)) + [0]
        buffer.replaceSubrange(offset..<offset + bytes.count, with: bytes)
    }

    static func aes128ECB(encrypt: Bool, key: [UInt8], _ input: [UInt8]) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: input.count)
        var moved = 0
        let status = CCCrypt(
            CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES128),
            CCOptions(kCCOptionECBMode), key, key.count, nil, input, input.count,
            &output, output.count, &moved)
        guard status == kCCSuccess, moved == input.count else { throw RFBError.authFailed("암호화 실패 (\(status))") }
        return output
    }

    static func secureRandomBytes(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }
}
