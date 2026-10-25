# 스펙: 아이폰용 최소 VNC 뷰어

- 상태: ready-for-agent
- 작성일: 2026-10-25
- 이슈: #21

## Problem Statement

맥북이 없을 때도 아이폰으로 맥미니에 접속하고 싶다. 지금 이 저장소에는 macOS 앱만 있다. 또 호스트(맥미니)는 5900 포트로 들어온 연결이면 무엇이든 "접속 시 해상도"를 적용한다. 그래서 아이폰으로 접속해도 맥미니 해상도가 맥북용 목표 해상도로 바뀐다.

## Solution

1. **iOS 앱**: macOS 화면 공유에 직접 접속하는 최소 VNC 뷰어를 만든다. 목표는 "접속해서 보고, 누르고, 입력할 수 있다"까지다.
2. **호스트 동작 변경**: "접속 시 해상도"(목표 해상도)는 **페어링된 맥 피어가 세션 신호를 보내고 있을 때만** 적용한다. 아이폰은 피어 프로토콜을 쓰지 않으므로 아이폰 접속에는 해상도가 바뀌지 않는다.

### 실측 결과 (2026-10-25, macOS 27, 로컬 화면 공유)

- 서버 버전 문자열은 `RFB 003.889`다. 클라이언트는 `RFB 003.008`로 답한다(libvncclient와 같다).
- 서버가 제시한 보안 타입은 `[30, 33, 36, 31, 32, 2, 35]`이다. 30(Apple 인증, DH + AES)이 첫 번째다.

## User Stories

1. 아이폰 사용자로서, 맥미니의 주소와 맥 계정 이름·암호를 넣고 접속하고 싶다. 맥 쪽 화면 공유 설정은 바꾸지 않고 싶다.
2. 아이폰 사용자로서, 맥미니 화면을 보고 확대·이동하고 싶다.
3. 아이폰 사용자로서, 화면을 탭해 그 위치를 클릭하고 싶다.
4. 아이폰 사용자로서, 키보드로 글자와 Return·Backspace·Esc·Tab을 입력하고 싶다. 잠금 화면에서 암호를 넣으려면 꼭 필요하다.
5. 아이폰 사용자로서, 맥북이 이미 접속해 있어도 맥북 세션을 끊지 않고 함께 접속하고 싶다.
6. 아이폰 사용자로서, 접속에 실패하면 이유(인증 실패, 연결 실패 등)를 보고 싶다.
7. 아이폰 사용자로서, 지난번 주소와 계정 이름이 미리 채워져 있으면 좋겠다.
8. 맥미니 사용자로서, 아이폰으로 접속했을 때 해상도가 바뀌지 않길 원한다.
9. 맥미니 사용자로서, 맥북(이 앱 실행 중)으로 접속하면 지금처럼 해상도가 바뀌길 원한다. 피어 세션 신호가 VNC 접속보다 늦게 와도 마찬가지다.

## Implementation Decisions

### 호스트: 목표 해상도 게이트

- `ResolutionController`의 세션 목표 중 **목표 해상도 대체 경로만** 게이트한다. 조건은 "유효한 피어 세션 신호가 있음"(`InputSyncController.isPeerSessionActive`)이다.
  - 클라이언트 화면에 맞춘 모드와 가상 디스플레이는 맥 피어가 보낸 `display` 정보가 있어야 동작하므로 이미 맥 전용이다. 건드리지 않는다.
  - 메뉴의 "지금 적용"(`applyTargetNow`)은 사용자가 직접 누르는 것이므로 게이트하지 않는다.
- 게이트는 클로저로 주입하고 기본값은 `true`다. `ResolutionController` 단독 테스트는 바뀌지 않는다. `AppCore`가 `inputSync.isPeerSessionActive`에 연결한다.
- 피어 세션 신호가 바뀌면(`inputSync.onChange`) `resolution.sessionTargetChanged()`를 부른다.
  - VNC 접속을 먼저 감지하고 세션 신호가 나중에 오면, 그때 목표 해상도를 적용한다.
  - 세션 중에 신호가 사라지면(뷰어 종료, 유효시간 만료) 원래 해상도로 되돌린다.
- **기존 동작 변경**: 이 앱 없이 다른 맥이나 다른 VNC 앱으로 접속해도 이제 해상도가 바뀌지 않는다. README(한/영)에 적는다.
- 같은 시간에 맥 피어 세션 신호가 있으면서 아이폰도 접속한 경우는 구분하지 않는다(해상도가 바뀐다).

### RFB 클라이언트 (`RFBClient` 라이브러리 타깃)

- Foundation·CryptoKit·CommonCrypto만 쓰는 SwiftPM 라이브러리로 만든다. macOS에서 `swift test`로 검증하고, iOS 앱이 같은 코드를 쓴다.
  - `Package.swift`에 `.iOS(.v17)` 플랫폼과 `RFBClient` 라이브러리 제품을 추가한다.
- 프로토콜 로직은 입출력과 분리한다(바이트를 넣으면 이벤트와 보낼 바이트가 나온다). 전송은 `NWConnection`을 쓰는 얇은 계층이다.
- 핸드셰이크
  - 서버 버전이 3.3이면 실패로 처리한다(이번 범위 아님). 3.7 이상(3.889 포함)이면 `RFB 003.008`로 답한다.
  - 보안 타입 30만 지원한다. 없으면 "지원하지 않는 인증 방식"으로 실패한다.
  - 타입 30: 서버가 generator(u16), keyLen(u16), prime(keyLen), 서버 공개키(keyLen)를 보낸다. 클라이언트는 DH 키쌍을 만들고 공유 비밀을 구한다. 그 비밀을 keyLen 길이로 앞에 0을 채운 뒤 MD5해서 AES-128 키로 쓴다. `{ username[64], password[64] }`를 각각 NUL로 끝내고 나머지를 난수로 채운다. 이것을 AES-128-ECB(패딩 없음)로 암호화한 128바이트를 보내고, 이어서 keyLen으로 채운 자기 공개키를 보낸다. (libvncclient `HandleARDAuth`와 같다)
  - 큰 수 연산(모듈러 거듭제곱)은 직접 구현한다. Foundation에 큰 정수가 없다.
  - SecurityResult가 실패면 3.8의 이유 문자열을 읽어 보여 준다.
  - ClientInit은 **shared=1**로 보낸다. 다른 클라이언트(맥북)의 세션을 끊지 않기 위해서다.
- 접속 후
  - SetPixelFormat: 32bpp, depth 24, little-endian, true color, R/G/B 시프트 16/8/0 (BGRA 메모리 배치).
  - SetEncodings: Raw(0), CopyRect(1), DesktopSize(-223).
  - 첫 요청은 전체(non-incremental), 이후 업데이트를 받을 때마다 incremental 요청을 보낸다.
  - 서버 메시지 0~3(FramebufferUpdate, SetColorMapEntries, Bell, ServerCutText)을 모두 해석한다. 1~3은 읽고 버린다. 모르는 메시지 타입이 오면 연결을 끊는다(스트림 위치를 알 수 없음).
- 입력
  - PointerEvent(버튼 마스크, x, y), KeyEvent(down, keysym).
  - 글자는 Latin-1 범위면 그 코드를, 그 밖은 `0x01000000 + 유니코드`를 keysym으로 쓴다. Return `0xff0d`, BackSpace `0xff08`, Tab `0xff09`, Escape `0xff1b`.

### iOS 앱 (`iOS/`)

- SwiftUI 앱, iOS 17 이상. XcodeGen의 `iOS/project.yml`로 프로젝트를 만든다. 생성된 `.xcodeproj`는 커밋하지 않는다.
- 접속 화면: 주소, 포트(기본 5900), 계정 이름, 암호. 주소·포트·계정 이름은 UserDefaults에 저장한다. 암호는 저장하지 않는다.
- 화면 보기: 프레임버퍼를 화면 비율에 맞춰 보여 준다. 핀치로 확대, 드래그로 이동한다.
  - 탭: 그 위치로 포인터를 옮기고 왼쪽 버튼을 눌렀다 뗀다.
  - 툴바: 키보드 표시, 접속 끊기.
- `Info.plist`에 `NSLocalNetworkUsageDescription`을 넣는다. 실제 기기에서는 이것이 없으면 LAN 연결이 막힌다.
- `DEVELOPMENT_TEAM`은 비워 둔다. 기기에 설치하려면 사용자가 Xcode에서 팀을 고른다.

## Testing Decisions

- 코어(`VNCAutoResolutionCoreTests`): AppCore 수준에서 다음을 검증한다.
  - 피어 세션 신호 없이 VNC 접속 → 해상도 명령 없음.
  - 신호가 먼저 오고 VNC 접속 → 목표 해상도 적용.
  - VNC 접속이 먼저고 신호가 나중 → 신호를 받을 때 적용.
  - 세션 중 신호 종료 → 원래 해상도 복원.
  - 기존 AppCore 해상도 테스트는 피어 세션 신호를 준비한 상태로 바꾼다.
- RFB(`RFBClientTests`): 바이트 배열로 검증한다.
  - 모듈러 거듭제곱(Python `pow()`로 만든 값과 비교).
  - 타입 30 응답의 길이·배치(키 채움, 128바이트 암호문, 공개키). 같은 키로 복호화하면 계정 이름·암호가 나오는지.
  - 핸드셰이크 순서(버전 → 보안 타입 → 결과 → ClientInit → ServerInit), 인증 실패 이유 문자열.
  - FramebufferUpdate의 Raw·CopyRect·DesktopSize, 조각나서 도착한 바이트, Bell·ServerCutText를 건너뛰는지.
- 실제 서버: 개발용 macOS 실행 타깃(`RFBProbe`)으로 접속해서 화면 크기와 첫 프레임 수신을 확인한다. 암호는 사용자가 키체인에 넣어 두고 probe가 읽는다. 암호를 출력하지 않는다.
- iOS 앱: 시뮬레이터 빌드가 성공하는지 확인한다. 실제 조작은 사용자가 기기에서 확인한다.

## Out of Scope (후속 작업)

- 피어 기능 전부: 한/영 입력 동기화, 클립보드 공유, 파일 전송, `display`(클라이언트 화면에 맞추기)
- Bonjour로 맥 찾기, 여러 접속 대상 저장, 암호 저장(키체인)
- 압축 인코딩(ZRLE, Tight 등). Raw만 쓰므로 원격(LTE, Tailscale)에서는 느리다.
- 오른쪽 클릭, 드래그, 스크롤, 트랙패드 모드, 수정 키(⌘·⌥·⌃) 조합
- 다른 인증 방식(VNC 암호, 타입 33·35·36 등)
- 화면 회전·멀티 디스플레이 선택
