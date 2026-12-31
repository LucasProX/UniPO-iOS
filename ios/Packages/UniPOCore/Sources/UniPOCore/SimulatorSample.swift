#if DEBUG && targetEnvironment(simulator)
import Foundation

/// The only consumer is the UI-test host, which has a separate bundle and no app entitlements.
/// A launch argument can choose a local scene, never an account, URL or file.
public enum SimulatorSample: String, CaseIterable {
    case feed, courses, ballot, guide, room, market, desk

    public static var requested: Bool { ProcessInfo.processInfo.arguments.contains("-UniPOSample") }

    /// Exercise the regular guest UI with canned HTTP reads, separate from the read-only gallery.
    public static var guestFixtures: Bool {
        !requested && Bundle.main.bundleIdentifier == "com.unipo.uitests.guest" &&
        AppConfig.apiBaseURL.absoluteString == "http://127.0.0.1:1/api/v1" &&
        ProcessInfo.processInfo.arguments.filter { $0 == "-UniPOGuestFixtures" }.count == 1
    }

    public static var current: Self? {
        let arguments = ProcessInfo.processInfo.arguments
        guard Bundle.main.bundleIdentifier == "com.unipo.uitests.guest",
              AppConfig.apiBaseURL.absoluteString == "http://127.0.0.1:1/api/v1",
              let index = arguments.firstIndex(of: "-UniPOSample"),
              index == arguments.lastIndex(of: "-UniPOSample"), arguments.indices.contains(index + 1)
        else { return nil }
        return Self(rawValue: arguments[index + 1])
    }
}

struct SampleCredentials: SessionCredentialStore {
    func load() throws -> SessionCredentials? { nil }
    func save(_ credentials: SessionCredentials) throws { throw URLError(.userAuthenticationRequired) }
    func clear() throws {}
}

/// No fallback to HTTP, including loopback. Unexpected requests fail locally.
final class RejectSampleRequests: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

/// Intercept the entire isolated session. Unrecognised requests must never fall through to HTTP.
final class GuestFixtureRequests: URLProtocol {
    private typealias Row = [String: Any]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard SimulatorSample.guestFixtures, request.httpMethod == "GET",
              request.httpBody == nil, request.httpBodyStream == nil,
              request.value(forHTTPHeaderField: "Authorization") == nil,
              request.value(forHTTPHeaderField: "Cookie") == nil,
              let url = request.url, let rows = Self.items(for: url), let data = Self.envelope(rows),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": "application/json", "Cache-Control": "no-store"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func envelope(_ rows: [Row]) -> Data? {
        let page: Row = ["items": rows, "limit": 20, "hasMore": false]
        let response: Row = ["code": "OK", "message": "", "data": page]
        return try? JSONSerialization.data(withJSONObject: response)
    }

    private static func items(for url: URL) -> [Row]? {
        let base = AppConfig.apiBaseURL.absoluteString + "/"
        guard url.absoluteString.hasPrefix(base) else { return nil }
        let route = String(url.absoluteString.dropFirst(base.count))
        switch route {
        case "posts/stream?limit=20":
            return feed().map { item in ["id": "P:\(item.id)", "post": item.row] }
        case "posts/site?channel=ALL&limit=20":
            return feed().map { $0.row } + questions()
        case "posts/site?channel=QUESTION&limit=20":
            return questions()
        case "activities/page?limit=20&tab=recommend", "activities/page?limit=20&tab=week":
            return activities()
        default:
            // The guest test selects 讲座 and types C++. Keep URL encoding under test as well.
            for query in ["", "q=C&", "q=C%2B&", "q=C%2B%2B&"] {
                let prefix = "activities/page?category=LECTURE&limit=20&" + query + "tab="
                if route == prefix + "recommend" || route == prefix + "week" {
                    return activities().filter { ($0["category"] as? String) == "LECTURE" }
                }
            }
            return nil
        }
    }

    private static func post(_ id: Int, _ lane: CampusLane, _ author: String, _ title: String, _ content: String,
                             minutes: Int, likes: Int, replies: Int) -> Row {
        let person: Row = ["id": id, "uid": "guest-sample-\(id)", "nickname": author, "role": "USER", "level": id % 5 + 2]
        return ["id": id, "board": "school", "lane": lane.rawValue, "title": title, "content": content,
                "author": person, "status": "published", "likeCount": likes, "commentCount": replies,
                "favoriteCount": likes / 3, "publishedAt": ActivityTime.iso(Date().addingTimeInterval(-Double(minutes) * 60))]
    }

    private static func feed() -> [(id: Int, row: Row)] {
        var cat = post(201, .fun, "池小满", "图书馆门口的橘猫也来占座了",
                       "保安叔叔给它搬了把小凳子，它偏要坐在还书箱上。", minutes: 6, likes: 42, replies: 11)
        cat["labels"] = ["青岚猫猫图鉴"]
        var story = post(202, .daily, "陈屿", "第一份实习，我把课设写进了简历",
                         "面试官追问得最多的，是项目里哪一处是我改的、改完快了多少。", minutes: 24, likes: 87, replies: 19)
        story["guide"] = "internship"
        story["guideTitle"] = "第一次实习怎么准备"
        let books = post(203, .club, "阿禾", "带一本旧书来交换吧",
                         "周五下午三点，北门银杏道。扉页可以给下一位读者留一句话。", minutes: 37, likes: 26, replies: 7)
        let lunch = post(204, .daily, "七喜", "二食堂的栗子鸡又回来了",
                         "还是原来的窗口，今天还多送了一碗萝卜汤。", minutes: 58, likes: 15, replies: 4)
        return [(201, cat), (202, story), (203, books), (204, lunch)]
    }

    private static func questions() -> [Row] {
        let rows = [
            post(301, .question, "林一", "今晚能借个相机三脚架吗？",
                 "在礼堂拍社团合照，六点借、八点前送还，可以去宿舍楼下取。", minutes: 3, likes: 2, replies: 1),
            post(302, .question, "小麦", "大一能报名这次四级吗？",
                 "外院同学能选考点，我的报名页却是空的。有没有计算机学院的同学知道在哪看通知？", minutes: 21, likes: 12, replies: 8),
            post(303, .question, "江小北", "校园卡补办当天能拿到吗？",
                 "谢谢大家，已经在北区服务大厅补办好了，记得带身份证。", minutes: 49, likes: 5, replies: 3)
        ]
        return rows.map { row in
            var item = row
            let solved = (row["id"] as? Int) == 303
            item["wall"] = ["kind": "QUESTION", "state": solved ? "SOLVED" : "OPEN",
                            "capacity": 0, "joined": 0, "waiting": 0, "version": 1] as Row
            return item
        }
    }

    private static func activities() -> [Row] {
        let midnight = ActivityTime.calendar.startOfDay(for: Date())
        func event(_ id: Int, _ category: ActivityCategory, _ title: String, _ room: String,
                   _ team: String, _ hours: Int, _ count: Int, of capacity: Int) -> Row {
            let start = midnight.addingTimeInterval(Double(hours) * 3600)
            return ["id": id, "title": title, "category": category.rawValue, "description": title,
                    "location": room, "startsAt": ActivityTime.iso(start),
                    "endsAt": ActivityTime.iso(start.addingTimeInterval(5400)),
                    "signupDeadline": ActivityTime.iso(start.addingTimeInterval(-3600)),
                    "organizerName": team, "teamId": id, "audienceScope": "SCHOOL", "audienceLabel": "全校",
                    "capacity": capacity, "registeredCount": count, "waitlistCount": 0, "waitlistEnabled": true,
                    "rewardXp": 0, "rewardCoins": 0, "phase": "OPEN", "myStatus": "NONE", "eligible": false,
                    "recentAttendees": [], "checkedIn": false, "checkinOpen": false, "canManage": false,
                    "requireApproval": false, "checkinRevoked": false, "version": 1]
        }
        return [
            event(401, .culture, "晚风里的吉他音乐会", "南区 · 星河小剧场", "青岚吉他社 · 本机样例", 24 + 19, 83, of: 100),
            event(402, .lecture, "用 C++ 写一个小游戏", "格物楼 302", "编程协会", 48 + 14, 46, of: 60),
            event(403, .sports, "沿湖慢跑三公里", "东操场看台前集合", "校园跑团", 48 + 17, 17, of: 24)
        ]
    }
}
#endif
