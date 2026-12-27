import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public enum Usage: Equatable, Sendable {
    case appInstall
    case appStart
    case appUpdate
    case fragmentCreate(Kind)
    case sessionResume
    case crash(Crash)

    public enum Kind: String, Sendable {
        case note, open, run, launch

        init(_ action: ActionInfo) {
            switch action.kind {
            case .open: self = .open
            case .launch: self = .launch
            default: self = .run
            }
        }
    }

    public static func onLaunch(lastLaunched: Date?, openedByAnUpdater: Bool, updated: Bool) -> [Usage] {
        let isNew = lastLaunched == nil && !openedByAnUpdater
        return (isNew ? [.appInstall] : []) + [.appStart] + (updated ? [.appUpdate] : [])
    }

    static let endpoint = URL(string: "https://us.i.posthog.com/i/v1/analytics/events")!

    public func request(key: String, launch: UUID, version: String, system: String, at date: Date = .now)
        -> URLRequest
    {
        var happened = date
        var properties: [String: Any] = [
            "$app_version": version, "$os": "macOS", "$os_version": system, "$geoip_disable": true,
        ]
        switch self {
        case .appInstall, .appStart, .appUpdate, .sessionResume: break
        case .fragmentCreate(let kind): properties["kind"] = kind.rawValue
        case .crash(let crash):
            properties.merge(crash.properties) { $1 }
            happened = crash.time ?? date
        }
        let time = Usage.timestamp(date)
        let event: [String: Any] = [
            "event": name, "uuid": Usage.uuid(at: happened).uuidString.lowercased(),
            "distinct_id": launch.uuidString.lowercased(), "timestamp": Usage.timestamp(happened),
            "options": ["process_person_profile": false, "disable_skew_correction": true],
            "properties": properties,
        ]
        var request = URLRequest(url: Usage.endpoint)
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(
            withJSONObject: ["created_at": time, "batch": [event]], options: .sortedKeys)
        for (field, value) in [
            "Authorization": "Bearer \(key)", "Content-Type": "application/json", "User-Agent": "Fragments/\(version)",
            "PostHog-Sdk-Info": "fragments/\(version)", "PostHog-Request-Id": UUID().uuidString.lowercased(),
            "PostHog-Attempt": "1", "PostHog-Request-Timestamp": time,
        ] {
            request.setValue(value, forHTTPHeaderField: field)
        }
        return request
    }

    var name: String {
        switch self {
        case .appInstall: "app_install"
        case .appStart: "app_start"
        case .appUpdate: "app_update"
        case .fragmentCreate: "fragment_create"
        case .sessionResume: "session_resume"
        case .crash: "$exception"
        }
    }

    static func timestamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    static func uuid(at date: Date) -> UUID {
        var bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max) }
        let milliseconds = UInt64(date.timeIntervalSince1970 * 1000)
        for index in 0..<6 { bytes[index] = UInt8(truncatingIfNeeded: milliseconds >> (40 - 8 * index)) }
        bytes[6] = 0x70 | (bytes[6] & 0x0F)
        bytes[8] = 0x80 | (bytes[8] & 0x3F)
        return UUID(
            uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9],
                bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
            ))
    }
}
