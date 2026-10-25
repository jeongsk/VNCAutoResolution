// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VNCAutoResolution",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [
        // 아이폰 뷰어(iOS/)가 쓰는 RFB 클라이언트 (#21).
        .library(name: "RFBClient", targets: ["RFBClient"]),
    ],
    targets: [
        // 순수 앱 코어: Foundation만 사용한다. OS API는 Ports/ 의 프로토콜로만 접근한다.
        .target(name: "VNCAutoResolutionCore"),
        // 메뉴바 앱: SwiftUI UI + 실제 OS 어댑터(포트 구현).
        .executableTarget(
            name: "VNCAutoResolution",
            dependencies: ["VNCAutoResolutionCore"]
        ),
        // 입력 소스 전환 도우미: AppKit 없는 별도 프로세스에서 전환해야 유지된다 (#12).
        .executableTarget(name: "VNCInputSourceHelper"),
        // RFB(VNC) 클라이언트: macOS 화면 공유에 맥 계정(보안 타입 30)으로 접속한다.
        .target(name: "RFBClient"),
        // 개발용: 실제 서버에 접속해 첫 프레임을 받아 본다. 암호는 키체인에서 읽는다.
        .executableTarget(name: "RFBProbe", dependencies: ["RFBClient"]),
        .testTarget(
            name: "VNCAutoResolutionCoreTests",
            dependencies: ["VNCAutoResolutionCore"]
        ),
        .testTarget(name: "RFBClientTests", dependencies: ["RFBClient"]),
    ]
)
