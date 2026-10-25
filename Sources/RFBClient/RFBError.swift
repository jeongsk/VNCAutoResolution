import Foundation

public enum RFBError: Error, Equatable, Sendable, LocalizedError {
    case unsupportedVersion(String)
    /// 서버가 제시한 보안 타입에 30(맥 계정 인증)이 없다.
    case unsupportedSecurity([UInt8])
    /// 보안 타입 협상 전에 서버가 연결을 거절했다.
    case serverRefused(String)
    case authFailed(String)
    case unexpectedMessage(UInt8)
    case connectionFailed(String)
    case closed

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let v): "지원하지 않는 서버 버전: \(v)"
        case .unsupportedSecurity(let types): "지원하지 않는 인증 방식 (서버: \(types.map(String.init).joined(separator: ", ")))"
        case .serverRefused(let reason): "서버가 연결을 거절함: \(reason)"
        case .authFailed(let reason): reason.isEmpty ? "인증 실패" : "인증 실패: \(reason)"
        case .unexpectedMessage(let type): "알 수 없는 서버 메시지 (\(type))"
        case .connectionFailed(let reason): "연결 실패: \(reason)"
        case .closed: "서버가 연결을 닫음"
        }
    }
}
