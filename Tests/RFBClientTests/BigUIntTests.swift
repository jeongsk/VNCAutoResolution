import XCTest
@testable import RFBClient

final class BigUIntTests: XCTestCase {
    /// (밑, 지수, 모듈러스, 결과) 16진수. Python `pow(b, e, m)`으로 만들었다.
    private let vectors: [(String, String, String, String)] = [
        ("3580d0e0", "584a485c", "551d1083", "23dbfaac"),
        ("7aa6540d48007596", "374cb756d7e11b1b", "a28f5b376b0404f3", "41053aae4787f90c"),
        ("5e039d74ed00d0722dc9d4d0203c6e3096870d6796814d31e8", "c0cb33444b25199d6011bb55f86d9deeee95da5109eeca8c28", "ae8330550ff69542b8cecf8a1779827b7acaea0518fd5e5ee3", "952cd4fc5838abd5304542349e17c070712f59e37595f07971"),
        ("2e21ff3574b51d91cf15f575f1fe14693552243099983ff1a28061f786886cdedd70d40a044d53240664f82817be9f2b80e2e287485f7cf388d34971e7eb78fadd066184d4f1dcd00731ad196bd70140422281994fd6a9a56161a409befae5c267edaa1e586986e64aa670718279910377991d0d386e461b191a1999b218d0bb", "b74ba47db7d4ea0228b0894617e00db8d588ee3806deb3b14405383662f7c6f97c0513a4feae034151654acd62c25387805e50077389d071f45aa8b65d7f17ea4abfadfd68dba816892bb303e3371d01256a28b4ec54b3b3575aec6a3379f0ee6354951fd3b7750f8f16dc8b79f075e68f6438551f5ab5ad122842b4bad1612a", "cf0141301ff7f21216a591f4d1484c93bdb39a6227a1d40205f204ab5e5284e4f01aea92f3b3eb97a618d1431da5b627b1a470b67f5f96b68a473a6a5434b6b5f4ee9a0308b8d0a0711c718a9daaf919682204bbe0029715c54cb0e4bd1aa3f1fed0c435ff602bda6fd5ca040ad67e72b1a4a4f93b91e572ebe718df3b74e9fb", "180a1ed5ce7793e4ab246dca978178618ca21e19a1a4e24ee07b978046c71bd9c72eb8a59660c8df4ce6a14b1155e3db69ee715fe80b04d539e7c0246634525ef74824865ca0bfaeb8b1df9d9bd158a88c39b61e87e6852579e4eaca0dedffca052f3c91d224927683c02dc89be7e59120fb761e93f0d6c6fef514c28b38e650"),
    ]

    func testPowerMatchesPython() {
        for (b, e, m, r) in vectors {
            let result = BigUInt(bigEndian: hex(b)).power(BigUInt(bigEndian: hex(e)), modulus: BigUInt(bigEndian: hex(m)))
            XCTAssertEqual(result.bigEndianBytes(length: r.count / 2), hex(r), "modulus \(m.prefix(8))…")
        }
    }

    func testSmallValues() {
        let r = BigUInt(limbs: [3]).power(BigUInt(limbs: [5]), modulus: BigUInt(limbs: [7]))
        XCTAssertEqual(r.limbs, [5])   // 243 mod 7
        let zeroExp = BigUInt(limbs: [3]).power(BigUInt(limbs: [0]), modulus: BigUInt(limbs: [7]))
        XCTAssertEqual(zeroExp.limbs, [1])
    }

    func testBytesRoundTripWithPadding() {
        let n = BigUInt(bigEndian: [0x01, 0x02, 0x03])
        XCTAssertEqual(n.bigEndianBytes(length: 5), [0, 0, 1, 2, 3])
    }
}

func hex(_ s: String) -> [UInt8] {
    var out: [UInt8] = []
    var i = s.startIndex
    while i < s.endIndex {
        let j = s.index(i, offsetBy: 2)
        out.append(UInt8(s[i..<j], radix: 16)!)
        i = j
    }
    return out
}
