import Foundation

/// Only this app variant can select a school service. The offline namespace is deliberately
/// unroutable. It is also the namespace for local schedules, drafts and visit records.
public final class TrialEnvironment: @unchecked Sendable {
    public static let localURL = URL(string:"https://campus.unipo.invalid/api/v1")!
    public static let shared = TrialEnvironment()
    private static let chosen = "personal.selected.https.service.v1"
    private let lock = NSLock()
    private var current: URL

    private init() {
        current = UserDefaults.standard.string(forKey:Self.chosen).flatMap(Self.schoolURL) ?? Self.localURL
    }
    public var url: URL {
        lock.lock()
        defer { lock.unlock() }
        return current
    }
    public var offline: Bool { url == Self.localURL }
    public var identities: [TrialIdentity] { TrialCampus.shared.roster() }
    public static func schoolURL(_ text: String) -> URL? {
        var raw = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard raw.utf8.count <= 280, !raw.contains("\\"), !raw.contains("%"),
              !raw.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }) else { return nil }
        if raw.hasSuffix("/") { raw.removeLast() }
        if !raw.hasSuffix("/api/v1") { raw += "/api/v1" }
        guard let checked = AppConfig.releaseURL(raw), let host = checked.host?.lowercased(),
              !["example.com","example.org","example.net"].contains(where:{host == $0 || host.hasSuffix("."+$0)}),
              !host.hasSuffix(".example"), !host.hasSuffix(".internal"), !host.hasSuffix("."),
              host.split(separator:".",omittingEmptySubsequences:false).allSatisfy({ part in
                  (1...63).contains(part.count) && !part.hasPrefix("-") && !part.hasSuffix("-")
              }) else { return nil }
        return URL(string:"https://" + host + "/api/v1")
    }

    func use(_ server: URL?) {
        lock.lock()
        defer { lock.unlock() }
        if let server, let safe = Self.schoolURL(server.absoluteString), safe == server {
            UserDefaults.standard.set(safe.absoluteString, forKey:Self.chosen)
            current = safe
        } else {
            UserDefaults.standard.removeObject(forKey:Self.chosen)
            current = Self.localURL
        }
    }

    public static func probe(_ base: URL) async throws -> [SchoolOption] {
        try await probe(base,configuration:.ephemeral)
    }

    static func probe(_ base:URL, configuration config:URLSessionConfiguration) async throws -> [SchoolOption] {
        guard Self.schoolURL(base.absoluteString) == base else { throw APIError.invalidURL }
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = nil
        config.timeoutIntervalForRequest = 9
        config.timeoutIntervalForResource = 14
        let session = URLSession(configuration:config,delegate:FixedAPIEndpoint(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let url = base.appendingPathComponent("options/schools")
        var request = URLRequest(url:url)
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        let (body,response) = try await session.data(for:request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200,
              body.count <= 8 * 1_024 * 1_024,
              let envelope = try? JSONDecoder().decode(APIEnvelope<[SchoolOption]>.self,from:body),
              envelope.code == "OK", let schools = envelope.data, !schools.isEmpty,
              schools.allSatisfy({ $0.id > 0 && !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }) else {
            throw APIError.server(code:"SCHOOL",message:"未读取到学校列表。请确认这是 UniPO 校园服务地址。",status:400)
        }
        return schools
    }

    static func guardNetwork(_ url: URL, token: String?) throws {
        let base = shared.url
        guard base != localURL, url.scheme == "https", url.host == base.host, url.port == base.port,
              url.user == nil, url.password == nil, url.path.hasPrefix("/api/v1/"),
              token?.hasPrefix("qinglan.personal.") != true else { throw CancellationError() }
    }
}

/// A local identity is never serialized to, or restored from, the Keychain.
struct TrialCredentials: SessionCredentialStore {
    func load() throws -> SessionCredentials? {
        guard !TrialEnvironment.shared.offline else { return nil }
        return try KeychainSessionCredentialStore().load()
    }
    func save(_ credentials: SessionCredentials) throws {
        guard !TrialEnvironment.shared.offline, !credentials.accessToken.hasPrefix("qinglan.personal.") else {
            throw CancellationError()
        }
        try KeychainSessionCredentialStore().save(credentials)
    }
    func clear() throws {
        guard !TrialEnvironment.shared.offline else { return }
        try KeychainSessionCredentialStore().clear()
    }
}
