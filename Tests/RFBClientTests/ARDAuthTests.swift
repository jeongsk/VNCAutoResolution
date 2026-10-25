import CryptoKit
import XCTest
@testable import RFBClient

/// 타입 30 응답을 서버 입장에서 풀어 본다: 서버 개인키로 공유 비밀을 구해 복호화하면 계정 이름·암호가 나와야 한다.
final class ARDAuthTests: XCTestCase {
    /// 1024비트 홀수 모듈러스(BigUIntTests의 마지막 벡터).
    static let prime = hex("cf0141301ff7f21216a591f4d1484c93bdb39a6227a1d40205f204ab5e5284e4f01aea92f3b3eb97a618d1431da5b627b1a470b67f5f96b68a473a6a5434b6b5f4ee9a0308b8d0a0711c718a9daaf919682204bbe0029715c54cb0e4bd1aa3f1fed0c435ff602bda6fd5ca040ad67e72b1a4a4f93b91e572ebe718df3b74e9fb")

    private let generator: [UInt8] = [0, 2]
    private let serverPrivate = [UInt8](repeating: 0x5a, count: 128)
    private let clientPrivate = [UInt8](repeating: 0x33, count: 128)

    private func challenge() -> ARDAuth.Challenge {
        let p = BigUInt(bigEndian: Self.prime)
        let serverPublic = BigUInt(bigEndian: generator).power(BigUInt(bigEndian: serverPrivate), modulus: p)
        return ARDAuth.Challenge(generator: generator, prime: Self.prime, serverPublicKey: serverPublic.bigEndianBytes(length: 128))
    }

    /// 서버 쪽 복호화. (계정 이름, 암호)
    private func serverDecrypts(_ response: [UInt8]) throws -> (String, String) {
        let p = BigUInt(bigEndian: Self.prime)
        let clientPublic = BigUInt(bigEndian: response[128...])
        let shared = clientPublic.power(BigUInt(bigEndian: serverPrivate), modulus: p).bigEndianBytes(length: 128)
        let key = Array(Insecure.MD5.hash(data: shared))
        let plain = try ARDAuth.aes128ECB(encrypt: false, key: key, Array(response[0..<128]))
        func field(_ offset: Int) -> String {
            String(decoding: plain[offset..<offset + 64].prefix { $0 != 0 }, as: UTF8.self)
        }
        return (field(0), field(64))
    }

    func testResponseLayoutAndServerCanDecrypt() throws {
        let response = try ARDAuth.response(
            to: challenge(), username: "anpigon", password: "비밀 pass!",
            privateKey: clientPrivate, randomBytes: { [UInt8](repeating: 0xee, count: $0) })

        XCTAssertEqual(response.count, 128 + 128)
        let expectedPublic = BigUInt(bigEndian: generator)
            .power(BigUInt(bigEndian: clientPrivate), modulus: BigUInt(bigEndian: Self.prime))
            .bigEndianBytes(length: 128)
        XCTAssertEqual(Array(response[128...]), expectedPublic, "암호문 뒤에 keyLen 길이의 클라이언트 공개키")

        let (user, pass) = try serverDecrypts(response)
        XCTAssertEqual(user, "anpigon")
        XCTAssertEqual(pass, "비밀 pass!")
    }

    func testLongCredentialsAreTruncatedAndTerminated() throws {
        let long = String(repeating: "a", count: 100)
        let response = try ARDAuth.response(
            to: challenge(), username: long, password: "p", privateKey: clientPrivate,
            randomBytes: { [UInt8](repeating: 0xee, count: $0) })
        let (user, pass) = try serverDecrypts(response)
        XCTAssertEqual(user, String(repeating: "a", count: 63))
        XCTAssertEqual(pass, "p")
    }

    func testRandomPrivateKeyStillDecrypts() throws {
        let response = try ARDAuth.response(to: challenge(), username: "u", password: "pw")
        let (user, pass) = try serverDecrypts(response)
        XCTAssertEqual(user, "u")
        XCTAssertEqual(pass, "pw")
    }
}
