import Foundation

/// 해상도 적용·복원 로직. VNC 클라이언트 목록 변화를 받아 디스플레이 포트에 명령을 내린다.
/// 상태: 대기 / 세션 중(적용됨) / 세션 중(적용 대기·재시도). 시작 시 복원과 실패 재시도도 여기서 처리한다.
public final class ResolutionController {
    public private(set) var clients: [String] = []
    public private(set) var options: [ResolutionOption] = []
    public private(set) var currentID: String?
    public private(set) var lastMessage: String = ""
    public private(set) var lastMessageAt: Date?

    /// 순간적인 끊김에 해상도가 왔다 갔다 하지 않도록, 연속으로 이만큼 비어 있어야 해제로 본다.
    public let disconnectThreshold: Int
    private var missedPolls = 0

    /// 선택할 수 있는 해상도가 이 개수보다 적으면 더미 플러그·가상 디스플레이 안내를 띄운다.
    /// (실제 모니터는 보통 수십 개, 더미 플러그나 모니터 없는 맥미니는 한두 개뿐이다.)
    public static let fewOptionsThreshold = 4
    /// 적용 실패 후 재시도 간격(초)과, 최초 시도 이후 재시도 최대 횟수.
    public let retryInterval: TimeInterval
    public let maxRetryAttempts: Int
    /// 가상 디스플레이가 사라진 뒤 해상도를 바꾸기 전에 기다리는 시간(초).
    /// 화면 구성이 바뀌면 macOS가 그 구성에 기억해 둔 모드를 다시 적용해 방금 바꾼 해상도를 덮어쓴다(#13 확인 중 발견).
    public let settleDelay: TimeInterval

    private enum PendingAction { case apply, restore }
    private var pending: PendingAction?
    private var retryCount = 0
    private var nextRetryAt = Date.distantPast
    /// 실패 재시도가 아니라 화면 구성이 자리 잡기를 기다린 첫 시도일 때 성공 메시지.
    private var deferredReason: String?
    /// 앱 시작 후 첫 폴링을 이미 처리했는지. (시작 시 복원 판단용)
    private var started = false

    /// 가상 디스플레이(#9)가 있는 동안 true를 돌려준다. true인 동안은 적용·복원·재시도·디스플레이 변경 반영을 모두 하지 않는다.
    /// (세션 상태 추적과 디바운스는 계속 한다. 가상 디스플레이 컨트롤러가 이 세션 판단을 그대로 쓴다.)
    var isSuspended: () -> Bool = { false }
    /// 새 세션이 시작됐을 때, 목표 해상도를 적용하기 전에 불린다. 가상 디스플레이가 먼저 자리를 잡을 기회를 준다.
    var onSessionStart: (() -> Void)?
    /// 세션 중 목표 해상도 대신 적용할 해상도 ID. (클라이언트 화면에 맞춘 실제 화면 모드, `ClientModeMatcher`) 없으면 nil.
    var clientMatchID: () -> String? = { nil }
    /// 목표 해상도(대체 경로)를 세션에 적용해도 되는지. AppCore가 "맥 피어 세션 신호가 있음"으로 연결한다(#21).
    /// 아이폰처럼 이 앱 없이 들어온 접속에는 목표 해상도를 적용하지 않기 위해서다.
    var targetAllowed: () -> Bool = { true }

    private let display: DisplayControlling
    private let settings: SettingsStoring
    private let clock: Clock

    public init(
        display: DisplayControlling,
        settings: SettingsStoring,
        clock: Clock,
        disconnectThreshold: Int = 2,
        retryInterval: TimeInterval = 10,
        maxRetryAttempts: Int = 6,
        settleDelay: TimeInterval = 3
    ) {
        self.display = display
        self.settings = settings
        self.clock = clock
        self.disconnectThreshold = disconnectThreshold
        self.retryInterval = retryInterval
        self.maxRetryAttempts = maxRetryAttempts
        self.settleDelay = settleDelay
        refreshDisplay()
    }

    // MARK: 상태

    public var isConnected: Bool { !clients.isEmpty }
    public var hasOriginal: Bool { settings.originalResolutionID != nil }
    /// 선택 가능한 해상도가 적어 안내가 필요한지.
    public var hasFewOptions: Bool { options.count < Self.fewOptionsThreshold }
    /// 적용(또는 복원) 재시도 대기 중인지.
    public var isRetrying: Bool { pending != nil }

    public var enabled: Bool {
        get { settings.autoChangeEnabled }
        set { settings.autoChangeEnabled = newValue }
    }

    public var targetID: String {
        get { settings.targetResolutionID }
        set { settings.targetResolutionID = newValue }
    }

    /// 세션 중에 적용할 해상도. 클라이언트에 맞춘 모드가 있으면 그것, 없으면 (켜져 있을 때) 목표 해상도.
    private var sessionTargetID: String? {
        if let id = clientMatchID() { return id }
        return enabled && !targetID.isEmpty && targetAllowed() ? targetID : nil
    }

    // MARK: 이벤트

    /// 폴링 결과(현재 VNC 클라이언트 목록)를 처리한다.
    public func handle(clients found: [String]) {
        // 시작 시 복원: 저장된 원래 해상도가 있는데 세션이 없으면 바로 되돌리고 저장값을 지운다.
        // (가상 디스플레이는 앱 시작 직후에는 없으므로 보통 여기서 멈추지 않는다.)
        if !started {
            started = true
            if found.isEmpty && hasOriginal && !isSuspended() {
                restoreOriginal(reason: "시작 시 원래 해상도 복원")
            }
        }
        if !found.isEmpty {
            missedPolls = 0
            let wasConnected = isConnected
            clients = found
            if !wasConnected { onConnect() }
        } else if isConnected {
            missedPolls += 1
            if missedPolls >= disconnectThreshold {
                clients = []
                onDisconnect()
            }
        }
        guard !isSuspended() else { return }
        processRetry()
        refreshDisplay()
    }

    /// 디스플레이 구성이 바뀌었을 때(모니터·더미 플러그 연결/해제) 앱 어댑터가 호출한다. 해상도 목록을 다시 읽는다.
    /// 가상 디스플레이가 있는 동안은 무시한다. (화면 구성이 우리 가상 디스플레이 때문에 바뀐 것이다)
    public func displayConfigurationChanged() {
        guard !isSuspended() else { return }
        refreshDisplay()
    }

    /// 가상 디스플레이를 만들기 직전에 부른다. 이미 적용해 둔 목표 해상도가 있으면 원래대로 되돌리고 재시도를 멈춘다.
    func yieldToVirtualDisplay() {
        pending = nil
        restoreOriginal(reason: "가상 디스플레이로 전환 → 원래 해상도 복원")
    }

    /// 가상 디스플레이가 사라진 직후에 부른다. 목록을 다시 읽고, 세션이 아직 이어지고 있으면 목표 해상도로 대체한다.
    /// 세션이 끝났는데 복원하지 못한 원래 해상도가 남아 있으면 복원한다.
    /// 바로 바꾸면 화면 구성 변경이 끝나며 macOS가 덮어쓰므로 `settleDelay` 뒤에 한다.
    func virtualDisplayRemoved() {
        guard !isSuspended() else { return }
        refreshDisplay()
        if isConnected, sessionTargetID != nil {
            scheduleRetry(.apply, after: settleDelay, deferredReason: "가상 디스플레이 제거 → 해상도 변경")
        } else if !isConnected, hasOriginal {
            scheduleRetry(.restore, after: settleDelay, deferredReason: "접속 해제 → 원래 해상도 복원")
        }
    }

    public func refreshDisplay() {
        let newOptions = display.availableOptions()
        if newOptions != options { options = newOptions }
        let id = display.currentOption()?.id
        if id != currentID { currentID = id }
    }

    /// 세션 중 적용할 해상도가 바뀌었을 수 있을 때(클라이언트 화면 정보·맞추기 설정 변경) 부른다.
    /// 새 해상도를 적용하고, 적용할 것이 없어졌으면 원래 해상도로 되돌린다.
    func sessionTargetChanged() {
        guard !isSuspended(), isConnected else { return }
        if sessionTargetID != nil {
            applyTargetForSession()
        } else if hasOriginal {
            restoreOriginal(reason: "맞출 해상도 없음 → 원래 해상도 복원")
        }
    }

    // MARK: 사용자 조작

    public func applyTargetNow() {
        guard !isSuspended() else { report("가상 디스플레이 사용 중 — 해상도를 바꾸지 않음"); return }
        guard !targetID.isEmpty else { return }
        saveOriginalIfNeeded()
        if display.apply(id: targetID) {
            pending = nil
            report("해상도 적용됨")
        } else {
            report("해상도 변경 실패 (잠긴 화면이거나 지원하지 않는 해상도일 수 있음)")
        }
        refreshDisplay()
    }

    public func restoreOriginal(reason: String = "원래 해상도 복원") {
        guard !isSuspended() else { report("가상 디스플레이 사용 중 — 해상도를 바꾸지 않음"); return }
        guard let original = settings.originalResolutionID else { return }
        if display.apply(id: original) {
            settings.originalResolutionID = nil
            pending = nil
            report(reason)
        } else {
            // 저장값은 남겨 둬서 수동 복원·재시도·다음 실행 때 다시 시도할 수 있게 한다.
            report("복원 실패 (잠긴 화면이거나 원래 해상도를 찾지 못함)")
            if !isConnected { scheduleRetry(.restore) }
        }
        refreshDisplay()
    }

    // MARK: 내부

    private func onConnect() {
        pending = nil
        onSessionStart?()
        applyTargetForSession()
    }

    /// 세션 중에 목표 해상도를 적용한다. 
    private func applyTargetForSession() {
        guard !isSuspended() else { return }
        guard let id = sessionTargetID else { return }
        if display.currentOption()?.id == id, hasOriginal { return }
        let matched = id == clientMatchID()
        saveOriginalIfNeeded()
        if display.apply(id: id) {
            pending = nil
            report(matched ? "클라이언트 화면에 맞춤 → 해상도 변경" : "접속 감지 → 해상도 변경")
        } else {
            report("해상도 변경 실패 (잠긴 화면이거나 지원하지 않는 해상도일 수 있음) — \(Int(retryInterval))초 뒤 재시도")
            scheduleRetry(.apply)
        }
    }

    private func onDisconnect() {
        pending = nil
        // 가상 디스플레이가 있으면 건드리지 않는다. 가상 디스플레이가 사라지면 `virtualDisplayRemoved()`가 복원한다.
        guard !isSuspended() else { return }
        restoreOriginal(reason: "접속 해제 → 원래 해상도 복원")
    }

    private func scheduleRetry(_ action: PendingAction, after delay: TimeInterval? = nil, deferredReason: String? = nil) {
        pending = action
        retryCount = 0
        nextRetryAt = clock.now.addingTimeInterval(delay ?? retryInterval)
        self.deferredReason = deferredReason
    }

    /// 재시도 시각이 됐으면 해상도 목록을 다시 읽고 한 번 더 시도한다. 최대 횟수를 넘으면 멈춘다.
    private func processRetry() {
        guard let action = pending, clock.now >= nextRetryAt else { return }
        // 상황이 바뀌어 더는 의미 없는 재시도는 버린다.
        switch action {
        case .apply where !(isConnected && sessionTargetID != nil): pending = nil; return
        case .restore where isConnected || !hasOriginal: pending = nil; return
        default: break
        }

        let deferred = deferredReason
        deferredReason = nil
        if deferred == nil { retryCount += 1 }
        refreshDisplay()
        let (id, name): (String, String) = action == .apply
            ? (sessionTargetID ?? "", "해상도 변경") : (settings.originalResolutionID ?? "", "원래 해상도 복원")
        if action == .apply { saveOriginalIfNeeded() }
        if display.apply(id: id) {
            pending = nil
            if action == .restore { settings.originalResolutionID = nil }
            report(deferred ?? "\(name) 성공 (재시도 \(retryCount)회)")
        } else if retryCount >= maxRetryAttempts {
            pending = nil
            report("\(name) 실패 — 재시도 \(retryCount)회 후 중단")
        } else {
            nextRetryAt = clock.now.addingTimeInterval(retryInterval)
            report("\(name) 실패 — 재시도 \(retryCount)/\(maxRetryAttempts)")
        }
    }

    private func saveOriginalIfNeeded() {
        if settings.originalResolutionID == nil {
            settings.originalResolutionID = display.currentOption()?.id
        }
    }

    private func report(_ message: String) {
        lastMessage = message
        lastMessageAt = clock.now
    }
}
