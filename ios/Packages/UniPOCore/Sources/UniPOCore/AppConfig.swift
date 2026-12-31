import Foundation

public enum AppConfig {
    public static var isLocalDevelopment: Bool {
        ["localhost", "127.0.0.1", "::1", "[::1]"].contains(apiBaseURL.host ?? "")
    }

    public static var isTestEnvironment: Bool {
        #if DEBUG
        return isLocalDevelopment
        #else
        return false
        #endif
    }

    public static func credentialService(for baseURL: URL) -> String {
        "com.unipo.app.api." + baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// 正式包只接受 HTTPS 域名与固定版本前缀，禁止借助明文 IP 或本地兜底。
    static func releaseURL(_ raw: String?) -> URL? {
        guard let raw, let parts = URLComponents(string: raw),
              parts.scheme == "https", let host = parts.host?.lowercased(),
              host.contains("."), host.rangeOfCharacter(from: .letters) != nil,
              !host.contains(":"), !host.hasSuffix(".local"), !host.hasSuffix(".invalid"),
              !host.hasSuffix(".test"), !host.hasSuffix(".localhost"),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.percentEncodedPath == "/api/v1", parts.port == nil || parts.port == 443 else { return nil }
        return parts.url
    }

    static func permitsPasswordLogin(_ flag: String?, endpoint: String?) -> Bool {
        flag == "YES" && releaseURL(endpoint) != nil
    }

    /// 短信是默认登录方式。即使误传正式构建参数，也不在调试包收集密码。
    public static var passwordLoginAvailable: Bool {
        #if DEBUG
        return false
        #else
        return permitsPasswordLogin(Bundle.main.object(forInfoDictionaryKey: "UNIPO_PASSWORD_LOGIN") as? String,
                                    endpoint: Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String)
        #endif
    }

    public static var apiBaseURL: URL {
        #if DEBUG && UNIPO_PERSONAL
        return TrialEnvironment.shared.url
        #elseif DEBUG
        if let raw = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String,
           let url = URL(string: raw) {
            return url
        }
        return URL(string: "http://127.0.0.1:8080/api/v1")!
        #else
        let raw = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String
        // 真机 Release 在构建前检查地址。异常的包不能把凭据发送到测试环境。
        return releaseURL(raw) ?? URL(string: "https://configuration.invalid/api/v1")!
        #endif
    }

    /// 后端媒体地址可能是相对路径（/api/media/...），App 里统一补成绝对 URL。
    public static func absoluteURL(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        #if DEBUG && UNIPO_PERSONAL
        if TrialEnvironment.shared.offline && raw.hasPrefix("sample:") {
            return TrialMedia.sampleURL(String(raw.dropFirst(7)))
        }
        #endif
        var components = URLComponents()
        components.scheme = apiBaseURL.scheme
        components.host = apiBaseURL.host
        components.port = apiBaseURL.port
        guard let origin = components.url else { return nil }
        guard let url = URL(string: raw, relativeTo: origin)?.absoluteURL else { return nil }
        #if DEBUG && !UNIPO_PERSONAL
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        #else
        guard url.scheme?.lowercased() == "https" else { return nil }
        #endif
        return url
    }

    public static var realtimeURL: URL {
        var components = URLComponents(url: apiBaseURL.appendingPathComponent("realtime/ws"),
                                       resolvingAgainstBaseURL: false)
        components?.scheme = apiBaseURL.scheme == "https" ? "wss" : "ws"
        return components?.url ?? URL(string: "wss://configuration.invalid/api/v1/realtime/ws")!
    }

    public static let appGroup = "group.com.unipo.app"
}
