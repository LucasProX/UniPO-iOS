// Included by the isolated personal Debug build only. Never included in a Release target.
import Foundation

typealias TrialRow = [String: Any]

struct TrialRequest {
    let path: String
    let method: String
    let query: [String: String]
    let body: TrialRow
    let parts: [String]
    let submissionKey: String?

    init(_ path: String, _ method: String = "GET", _ query: [URLQueryItem] = [], _ body: TrialRow = [:], submissionKey: String? = nil) {
        self.submissionKey = submissionKey
        self.path = path
        self.method = method
        self.query = query.reduce(into: [:]) { $0[$1.name] = $1.value ?? "" }
        self.body = body
        parts = path.split(separator: "/").map(String.init)
    }
}

extension Dictionary where Key == String, Value == Any {
    func localID(_ key: String = "id") -> Int64 {
        if let number = self[key] as? NSNumber { return number.int64Value }
        return Int64(self[key] as? String ?? "") ?? 0
    }
    func localText(_ key: String) -> String { self[key] as? String ?? "" }
    func localFlag(_ key: String) -> Bool { self[key] as? Bool ?? false }
}

public struct TrialIdentity: Identifiable, Sendable {
    public let id: Int64
    public let name: String
    public let uid: String
    public let photo: String
    public let caption: String
    public let desk: String
    public let invitations: Int
    public var active: Bool { !desk.isEmpty }
}

/// One serial transaction per operation. No credentials, server account or network fallback.
/// Each session has a fresh local identifier, so an A-B-A switch also rejects stale requests.
final class TrialCampus: @unchecked Sendable {
    static let shared = TrialCampus(directory: FileManager.default.urls(for:.applicationSupportDirectory,
                                                    in:.userDomainMask).first?.appendingPathComponent("Qinglan.v1"))
    private let gate = NSRecursiveLock()
    let directory: URL?
    private var token = ""
    private var storageFailure = false
    var temporaryImages: [Int64:Data] = [:]
    var state = TrialRow()
    var who: Int64 { state.localID("who") }

    init(directory: URL?) {
        self.directory = directory
        do {
            if let directory {
                // fileExists can report false while data is protected. Only an
                // empty, readable campus directory qualifies as a first install.
                let manager = FileManager.default
                try manager.createDirectory(at:directory, withIntermediateDirectories:true)
                let contents = try manager.contentsOfDirectory(atPath:directory.path)
                if !contents.isEmpty {
                    try restoreCampus(from:directory)
                    return
                }
            }
            state = ["schema":1, "who": Int64(1), "lastID":Int64(100_000)]
            seedPeople()
            seedStream()
            seedCommunity()
            seedDuties()
            upgradeTrialPassports()
            seedStudies()
            addCampusMoments()
            seedTrialPolicy()
            state["trialClassmates1"] = true
            try save()
        } catch {
            // Never present fresh identities, posts or photos for an unreadable
            // installation, even if the default identity would not need a write.
            storageFailure = true
            state = [:]
            token = ""
        }
    }

    private func restoreCampus(from directory: URL) throws {
        let data = try Data(contentsOf:directory.appendingPathComponent("campus.json"))
        guard let saved = try JSONSerialization.jsonObject(with:data) as? TrialRow,
              saved.localID("schema") == 1, saved.localID("who") > 0,
              saved.localID("lastID") > 0, saved.localID("lastID") < Int64.max,
              let people = saved["people"] as? [TrialRow],
              saved["posts"] is [TrialRow], saved["comments"] is [TrialRow] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // Validate profiles before migrations can persist a partially decoded
        // store. Preserve the original rows, including fields unknown to this app.
        let profiles = try JSONDecoder().decode([UserProfile].self,from:JSONSerialization.data(withJSONObject:people))
        guard profiles.contains(where: { $0.id == saved.localID("who") }),
              Set(profiles.map(\.id)).count == profiles.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        state = saved
        storageFailure = false
        let classmates = !state.localFlag("trialClassmates1") && isCampusSample(who)
        if !state.localFlag("trialPassportHistory") || !state.localFlag("photoEdition2")
            || !state.localFlag("letterEdition1") || !state.localFlag("eveningBallot1")
            || !state.localFlag("schoolPolicy1") || classmates {
            let added = classmates ? upgradeTrialClassmates() : Set<Int64>()
            upgradeTrialPassports(adding:added)
            addCampusMoments()
            if classmates {
                upgradeStudentPosts(adding:added)
                upgradeStudentMessages()
                state["trialClassmates1"] = true
            }
            addTrialEveningPoll()
            seedTrialPolicy()
            // A failed atomic save leaves the prior file intact. The next write
            // or launch can safely retry without appending duplicates.
            try? save()
        }
    }

    func save() throws {
        guard let directory else { return }
        guard !storageFailure, JSONSerialization.isValidJSONObject(state) else {
            throw deny("本地校园暂时无法保存，原有内容已保留")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject:state)
        #if os(iOS)
        var folder = directory
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? folder.setResourceValues(flags)
        try data.write(to: directory.appendingPathComponent("campus.json"), options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: directory.appendingPathComponent("campus.json"), options:.atomic)
        #endif
    }

    func activate(_ wanted: Int64? = nil) throws -> AuthSession {
        gate.lock()
        defer { gate.unlock() }
        if storageFailure {
            // A retry can reopen only the previous store. Never seed an empty
            // campus when an interrupted restore temporarily removes the file.
            token = ""
            do {
                guard let directory else { throw CocoaError(.fileReadCorruptFile) }
                try restoreCampus(from:directory)
            } catch {
                throw deny("暂时无法读取本机校园，请解锁设备后重试。原有资料已保留。")
            }
        }
        let selected = wanted ?? who
        guard let item = rows("people").first(where:{ $0.localID() == selected }) else { throw deny("没有找到这位体验同学") }
        let profile = try JSONDecoder().decode(UserProfile.self,from:JSONSerialization.data(withJSONObject:item))
        let original = state
        if selected != who {
            state["who"] = selected
            do { try save() } catch { state = original; throw error }
        }
        token = "qinglan.personal." + UUID().uuidString
        return AuthSession(token: token, refreshToken:"", expiresInSeconds:0, user:profile)
    }

    func end() {
        gate.lock()
        defer { gate.unlock() }
        token = ""
    }

    func download(_ url: URL, token supplied: String?) throws -> (Data,String) {
        gate.lock()
        defer { gate.unlock() }
        guard !storageFailure else { throw CancellationError() }
        guard url.host == TrialEnvironment.localURL.host, url.scheme == "https" else { throw URLError(.unsupportedURL) }
        if let supplied, supplied.isEmpty || supplied != token { throw CancellationError() }
        var route = url.path.split(separator: "/").map(String.init)
        guard route.first == "api" else { throw URLError(.badURL) }
        route.removeFirst()
        if route.first == "v1" { route.removeFirst() }
        if route.first == "sample", route.count == 2 { return try TrialMedia.scene(route[1]) }
        if route.first == "media", route.count == 3, route[2] == "content", let id = Int64(route[1]) {
            if let components = URLComponents(url:url,resolvingAgainstBaseURL:false),
               let query = components.percentEncodedQuery,
               let item = components.queryItems?.first(where:{ $0.name == "circle" }) {
                guard supplied != nil, let circle = Int64(item.value ?? ""),
                      let target = CircleCover(components.percentEncodedPath + "?" + query,circle:circle),
                      target.media == id, url.fragment == nil else { throw URLError(.badURL) }
                let size = components.queryItems?.first(where:{ $0.name == "size" })?.value
                return try trialCover(target,pixels:size.flatMap { Int($0) })
            }
            return try photo(id, authenticated: supplied != nil)
        }
        if supplied != nil, route.count == 5, route[0] == "admin", route[1] == "report-cases",
           route[3] == "evidence", let id = Int64(route[2]), let media = Int64(route[4]),
           url.query == nil, url.fragment == nil {
            let original = state
            do {
                let result = try trialReportEvidence(id,media:media)
                try save()
                return result
            } catch { state = original; throw error }
        }
        if supplied != nil, let result = try communityDownload(TrialRequest(route.joined(separator:"/"))) { return result }
        throw URLError(.fileDoesNotExist)
    }

    func roster() -> [TrialIdentity] {
        gate.lock()
        defer { gate.unlock() }
        guard !storageFailure else { return [] }
        return rows("people").map { row in
            let id = row.localID()
            let grants = access(id)
            let data = try? JSONSerialization.data(withJSONObject:grants)
            let permissions = data.flatMap { try? JSONDecoder().decode(Capabilities.self,from:$0) }
            let desk = permissions?.hasDesk == true ? permissions?.workTitle ?? "我的工作台" : ""
            return TrialIdentity(id:id, name:row.localText("nickname"), uid:row.localText("publicUid"),
                                 photo:row.localText("avatarUrl"), caption:row.localText("college") + " · " + row.localText("grade"),
                                 desk:desk,invitations:Int(grants.localID("positionInvites")))
        }
    }

    func perform<T: Decodable>(_ request: TrialRequest, token supplied: String?, as type: T.Type = T.self) throws -> T {
        gate.lock()
        defer { gate.unlock() }
        try Task.checkCancellation()
        guard !storageFailure, !token.isEmpty, token == supplied else { throw CancellationError() }
        let original = state
        do {
            let value = try route(request)
            guard JSONSerialization.isValidJSONObject([value]) else { throw deny("本地内容格式有误") }
            let data = try JSONSerialization.data(withJSONObject:value, options:.fragmentsAllowed)
            let result = try JSONDecoder().decode(type, from:data)
            try Task.checkCancellation()
            if request.method != "GET" || (request.path.hasPrefix("admin/report-cases/") && request.parts.count == 3) {
                try save()
            }
            return result
        } catch {
            state = original
            if let error = error as? DecodingError {
                #if DEBUG
                print("UniPO local response: \(request.method) \(request.path), \(type), \(error)")
                #endif
                throw APIError.decoding(error)
            }
            throw error
        }
    }

    func route(_ request: TrialRequest) throws -> Any {
        if let result = try duties(request) { return result }
        if let result = try community(request) { return result }
        if let result = try stream(request) { return result }
        if let result = try studies(request) { return result }
        if let result = try people(request) { return result }
        switch request.path {
        case "media/upload": return try uploadPhoto(request)
        case "push/tokens/current-session", "auth/logout": return TrialRow()
        default:
            #if DEBUG
            print("UniPO local route unavailable: \(request.method) \(request.path)")
            #endif
            throw deny("这项功能需要连接校园服务。在「我的 → 体验校园」中可以切换。")
        }
    }

    func deny(_ reason: String) -> APIError { .server(code:"EXPERIENCE",message:reason,status:400) }
    func rows(_ key: String) -> [TrialRow] { state[key] as? [TrialRow] ?? [] }
    func nextID() -> Int64 {
        let next = state.localID("lastID") + 1
        state["lastID"] = next
        return next
    }
    func page(_ rows: [TrialRow], _ r: TrialRequest) -> TrialRow {
        let limit = max(1,min(100,Int(r.query["limit"] ?? "20") ?? 20))
        let start = max(0,min(rows.count, Int(r.query["cursor"] ?? "0") ?? 0))
        let stop = min(start + limit,rows.count)
        var result: TrialRow = ["items":Array(rows[start..<stop]),"limit":limit,"hasMore":stop < rows.count]
        if stop < rows.count { result["nextCursor"] = String(stop) }
        return result
    }
    func iso(_ seconds: TimeInterval = 0) -> String { ActivityTime.iso(Date().addingTimeInterval(seconds)) }
    func person(_ id: Int64) -> TrialRow { rows("people").first { $0.localID() == id } ?? [:] }
    func author(_ id: Int64) -> TrialRow {
        let user = person(id)
        var view = user.filter { ["id","uid","publicUid","nickname","role","level","levelTitle","avatarUrl","school",
                                  "college","major","grade","online"].contains($0.key) }
        // AuthorView is public even when reading one's own post. The real DTO uses 0
        // for its non-optional level, and omits the associated title and hidden grade.
        if (user["showLevel"] as? Bool) == false {
            view["level"] = 0
            view["levelTitle"] = nil
        }
        if !user.localFlag("showGrade") { view["grade"] = nil }
        return view
    }
    func blocked(_ user: Int64) -> Bool {
        rows("blocks").contains { ($0.localID("from") == who && $0.localID("to") == user)
            || ($0.localID("to") == who && $0.localID("from") == user) }
    }
    func change(_ key: String, id: Int64, _ apply: (inout TrialRow) -> Void) {
        var list = rows(key)
        guard let i = list.firstIndex(where:{ $0.localID() == id }) else { return }
        apply(&list[i])
        state[key] = list
    }
    func flag(_ key: String, owner: Int64? = nil) -> Bool { state.localFlag("\(key):\(owner ?? who)") }
    func setFlag(_ key: String, _ value: Bool) { state["\(key):\(who)"] = value }
}
