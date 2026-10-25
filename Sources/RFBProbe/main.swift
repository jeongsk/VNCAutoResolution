import Foundation
import RFBClient
import Security

// 개발용: RFBProbe <host> <user> [port]
// 암호는 미리 키체인에 넣어 둔다(출력하지 않는다):
//   security add-generic-password -s VNCAutoResolution-RFBProbe -a <user> -w
let args = CommandLine.arguments
guard args.count >= 3 else {
    print("사용법: RFBProbe <host> <user> [port]")
    exit(2)
}
let host = args[1], user = args[2]
let port = args.count > 3 ? UInt16(args[3]) ?? 5900 : 5900

func keychainPassword(account: String) -> String? {
    let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "VNCAutoResolution-RFBProbe",
        kSecAttrAccount as String: account,
        kSecReturnData as String: true,
    ]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
    return String(data: data, encoding: .utf8)
}

guard let password = keychainPassword(account: user) else {
    print("키체인에 암호가 없습니다: security add-generic-password -s VNCAutoResolution-RFBProbe -a \(user) -w")
    exit(2)
}

let started = Date()
let connection = RFBConnection(host: host, port: port, username: user, password: password)
var frames = 0
connection.onEvent = { event, framebuffer in
    let t = String(format: "%.2fs", Date().timeIntervalSince(started))
    switch event {
    case .connected(let name, let w, let h):
        print("[\(t)] 접속됨: \"\(name)\" \(w)×\(h)")
    case .framebufferUpdated:
        frames += 1
        if let fb = framebuffer {
            let lit = stride(from: 0, to: fb.pixels.count, by: 4).reduce(0) { $0 + (fb.pixels[$1] | fb.pixels[$1 + 1] | fb.pixels[$1 + 2] != 0 ? 1 : 0) }
            print("[\(t)] 업데이트 \(frames): \(fb.width)×\(fb.height), 검지 않은 픽셀 \(lit)")
        }
        if frames >= 3 { connection.cancel(); exit(0) }
    case .resized(let w, let h):
        print("[\(t)] 크기 변경: \(w)×\(h)")
    case .bell:
        print("[\(t)] bell")
    case .failed(let error):
        print("[\(t)] 실패: \(error.localizedDescription)")
        exit(1)
    }
}
connection.start()
DispatchQueue.main.asyncAfter(deadline: .now() + 30) { print("시간 초과"); exit(1) }
RunLoop.main.run()   // dispatchMain()은 메인 스레드를 끝내서 메인 액터 검사에 걸린다.
