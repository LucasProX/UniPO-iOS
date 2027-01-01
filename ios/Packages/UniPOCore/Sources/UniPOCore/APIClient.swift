import Foundation

public enum APIError: LocalizedError {
    case invalidURL
    case transport(Error)
    case decoding(Error)
    case unauthorized(String)
    case server(code: String, message: String, status: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "请求地址不正确"
        case .transport(let error):
            let error = error as NSError
            if error.domain == NSURLErrorDomain, error.code == NSURLErrorAppTransportSecurityRequiresSecureConnection {
                return "系统阻止了当前连接，请稍后重试"
            }
            return "网络连接失败，请检查网络后重试"
        case .decoding: return "数据解析失败"
        case .unauthorized(let message): return message.isEmpty ? "登录已过期，请重新登录" : message
        case .server(_, let message, _): return message
        }
    }
}

/// A 307 or 308 can replay the original body, including SMS codes and
/// passwords. The API has a fixed, versioned endpoint, so it needs no redirect.
final class FixedAPIEndpoint: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public actor APIClient {
    public static let shared = APIClient()

    nonisolated private let tokenState = AuthTokenState()
    var schoolPolicy: SchoolPolicyState?

    func policyRevision(_ expected: UInt64?) throws -> UInt64? {
        let snapshot = tokenState.snapshot()
        try checkRevision(expected, snapshot:snapshot)
        guard !Task.isCancelled else { throw CancellationError() }
        return snapshot.token?.isEmpty == false ? snapshot.revision : nil
    }
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
            return
        }
        // App 只走 Bearer：绝对不能自动存/带 Cookie。
        // 否则登录响应里的 unipo_sid 会被 URLSession 存下来，下一次写请求就变成
        // 「Cookie 认证 + 没有 CSRF 头」，后端直接 403（请求校验失败）。
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorSample.current != nil || SimulatorSample.guestFixtures {
            if SimulatorSample.guestFixtures {
                config.protocolClasses = [GuestFixtureRequests.self]
            } else {
                config.protocolClasses = [RejectSampleRequests.self]
            }
            config.urlCredentialStorage = nil
            config.urlCache = nil
        }
        #endif
        self.session = URLSession(configuration: config, delegate: FixedAPIEndpoint(), delegateQueue: nil)
    }

    func setAccessToken(_ token: String?) {
        tokenState.setForTesting(token)
    }

    #if DEBUG && UNIPO_PERSONAL
    nonisolated func selectLocalStudent(_ token: String, revision: UInt64) {
        tokenState.set(token,revision:revision)
    }
    #endif

    nonisolated func advanceAuthenticationRevision(_ revision: UInt64, clearToken: Bool) {
        tokenState.advance(to: revision, clearToken: clearToken)
    }

    nonisolated func setUnauthorizedHandler(_ handler: @escaping @Sendable (UInt64) async -> Void) {
        tokenState.setUnauthorizedHandler(handler)
    }

    func setAccessToken(_ token: String?, revision: UInt64) {
        tokenState.set(token, revision: revision)
    }

    public func login(email: String, password: String) async throws -> AuthSession {
        try await request(
            path: "auth/login",
            method: "POST",
            body: ["email": email, "password": password]
        )
    }

    public func refresh(refreshToken: String) async throws -> AuthSession {
        try await request(
            path: "auth/refresh",
            method: "POST",
            body: ["refreshToken": refreshToken]
        )
    }

    public func requestSmsCode(phone: String) async throws -> SmsCodeResponse {
        try await request(path: "auth/sms-code", method: "POST", body: ["phone": phone])
    }

    public func smsLogin(phone: String, code: String, nickname: String? = nil) async throws -> AuthSession {
        var body: [String: Any] = ["phone": phone, "code": code]
        if let nickname = nickname?.trimmingCharacters(in: .whitespacesAndNewlines), !nickname.isEmpty {
            body["nickname"] = nickname
        }
        return try await request(path: "auth/sms-login", method: "POST", body: body)
    }

    public func completeOnboarding(_ input: OnboardingInput) async throws -> UserProfile {
        var body: [String: Any] = [
            "nickname": input.nickname,
            "showGender": input.showGender,
            "showAge": input.showAge,
            "showGrade": input.showGrade
        ]
        if let gender = input.gender { body["gender"] = gender }
        if let birthYear = input.birthYear { body["birthYear"] = birthYear }
        if let grade = input.grade { body["grade"] = grade }
        if let zodiac = input.zodiac { body["zodiac"] = zodiac }
        if let mbti = input.mbti { body["mbti"] = mbti }
        if let signature = input.signature { body["signature"] = signature }
        if let avatarUrl = input.avatarUrl { body["avatarUrl"] = avatarUrl }
        return try await request(path: "users/me/onboarding", method: "PUT", body: body)
    }

    public func me() async throws -> UserProfile {
        try await request(path: "auth/me")
    }

    func me(accessToken: String) async throws -> UserProfile {
        try await request(path: "auth/me", authorization: .explicit(accessToken))
    }

    public func feed(tab: String = "recommend", cursor: String? = nil, limit: Int = 20) async throws -> PostPage {
        var query = [URLQueryItem(name: "tab", value: tab), URLQueryItem(name: "limit", value: String(limit))]
        if let cursor, !cursor.isEmpty {
            query.append(URLQueryItem(name: "cursor", value: cursor))
        }
        return try await request(path: "posts/page", query: query)
    }

    /// 关注的人发的帖子，按发布时间倒序；需要登录。
    public func followingFeed(cursor: String? = nil, limit: Int = 20) async throws -> PostPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor, !cursor.isEmpty { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await request(path: "posts/following", query: query)
    }

    /// Dwell reports belong to the exact visible authenticated session.
    public func acknowledgeStream(_ items: [String], opened: Bool = false, revision: UInt64) async {
        let current = tokenState.snapshot()
        guard !items.isEmpty, !Task.isCancelled, current.revision == revision, let token = current.token, !token.isEmpty else { return }
        let _: Bool? = try? await request(path: "posts/stream/seen", method: "POST",
                                          body: ["items": Array(items.prefix(50)), "opened": opened],
                                          authorization: .explicit(token))
    }

    /// 只搜索标题和正文，作者标签仅供展示。
    public func searchPosts(query text: String, cursor: String? = nil, limit: Int = 20) async throws -> PostPage {
        var query = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "limit", value: String(limit))]
        if let cursor, !cursor.isEmpty { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        query.append(URLQueryItem(name: "channel", value: "SEARCH"))
        return try await request(path: "posts/site", query: query)
    }

    /// 标签页的帖子流（F09），按发布时间倒序；name 带不带 # 都行。
    public func tagPosts(name: String, cursor: String? = nil, limit: Int = 20) async throws -> PostPage {
        var query = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "limit", value: String(limit))]
        if let cursor, !cursor.isEmpty { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await request(path: "posts/tag", query: query)
    }

    public func tagSummary(name: String) async throws -> TagSummary {
        try await request(path: "posts/tag/summary", query: [URLQueryItem(name: "name", value: name)])
    }

    /// 按昵称或 UID 找人；需要登录。
    public func searchUsers(query text: String) async throws -> [FollowUserView] {
        try await request(path: "users/search", query: [URLQueryItem(name: "q", value: text)])
    }

    public func createPost(title: String, content: String, board: String = "school",
                           tags: [String] = [], images: [String] = [], link: PostLink? = nil, wall: WallInput? = nil,
                           attachmentUrl: String? = nil, requestKey: String = UUID().uuidString,
                           labels: [String]? = nil, destination: PostDestination? = nil, anonymous: Bool = false,
                           expectedRevision: UInt64? = nil) async throws -> PostView {
        var body: [String: Any] = [
            "board": board,
            "title": title,
            "content": content,
            "tags": tags,
            "images": images
        ]
        switch link {
        case .activity(let ref): body["activityId"] = ref.id
        case .task(let ref): body["taskId"] = ref.id
        case nil: break
        }
        if let wall { body["wall"] = wall.body }
        if let destination { body["destination"] = destination.body }
        if let attachmentUrl { body["attachmentUrl"] = attachmentUrl }
        if let labels { body["labels"] = labels }
        if anonymous { body["anonymous"] = true }
        // An older service must reject an anonymous post, never ignore a field and sign it.
        let route = anonymous ? "posts/letters/anonymous" : "posts"
        let fence = try await checkPublication([title,content] + tags + (labels ?? []),
                                               school:destination?.schoolId,revision:expectedRevision)
        return try await request(path: route, method: "POST", body: body, headers: ["Idempotency-Key": requestKey],
                                 expectedRevision:fence)
    }

    /// 作者编辑自己的帖子（F13）：板块和发布时间不变，图片、标签整体替换，link 为空表示去掉关联。
    public func updatePost(id: Int64, title: String, content: String, tags: [String], images: [String],
                           link: PostLink?, attachmentUrl: String? = nil, labels: [String]? = nil,
                           expectedRevision: UInt64? = nil) async throws -> PostView {
        var body: [String: Any] = ["title": title, "content": content, "tags": tags, "images": images]
        switch link {
        case .activity(let ref): body["activityId"] = ref.id
        case .task(let ref): body["taskId"] = ref.id
        case nil: break
        }
        if let attachmentUrl { body["attachmentUrl"] = attachmentUrl }
        if let labels { body["labels"] = labels }
        let fence = try await checkPublication([title,content] + tags + (labels ?? []),revision:expectedRevision)
        return try await request(path: "posts/\(id)", method: "PUT", body: body, expectedRevision:fence)
    }

    public func post(id: Int64) async throws -> PostView {
        try await request(path: "posts/\(id)")
    }

    /// 关联到活动或主线任务的帖子，最新在前。
    public func linkedPosts(activityID: Int64? = nil, taskID: Int64? = nil, limit: Int = 20) async throws -> [PostView] {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let activityID { query.append(URLQueryItem(name: "activityId", value: String(activityID))) }
        if let taskID { query.append(URLQueryItem(name: "taskId", value: String(taskID))) }
        return try await request(path: "posts/linked", query: query)
    }

    public func publicGrowth(uid: String) async throws -> PublicGrowth {
        try await request(path: "users/\(uid)/growth")
    }

    public func comments(postId: Int64) async throws -> [CommentView] {
        try await request(path: "posts/\(postId)/comments")
    }

    public func addComment(postId: Int64, content: String, parentId: Int64? = nil,
                           requestKey: String = UUID().uuidString, expectedRevision: UInt64? = nil) async throws -> CommentView {
        var body: [String: Any] = ["content": content]
        if let parentId { body["parentId"] = parentId }
        let fence = try await checkPublication([content],revision:expectedRevision)
        return try await request(path: "posts/\(postId)/comments", method: "POST", body: body,
                                 headers: ["Idempotency-Key": requestKey], expectedRevision:fence)
    }

    @discardableResult
    public func likePost(id: Int64, liked: Bool) async throws -> Bool {
        try await request(path: "posts/\(id)/like", method: liked ? "DELETE" : "POST")
    }

    @discardableResult
    public func favoritePost(id: Int64, favorited: Bool) async throws -> Bool {
        try await request(path: "posts/\(id)/favorite", method: favorited ? "DELETE" : "POST")
    }

    public func conversations() async throws -> [ConversationView] {
        try await request(path: "messages/conversations")
    }

    public func messages(conversationId: Int64) async throws -> [MessageView] {
        try await request(path: "messages/conversations/\(conversationId)/messages")
    }

    public func conversationPage(cursor: String? = nil, limit: Int = 20) async throws -> ConversationPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await request(path: "messages/conversations/page", query: query)
    }

    public func conversation(id: Int64) async throws -> ConversationView {
        try await request(path: "messages/conversations/\(id)")
    }

    public func messagePage(conversationId: Int64, cursor: String? = nil, afterId: Int64? = nil,
                            limit: Int = 40) async throws -> MessagePage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let afterId { query.append(URLQueryItem(name: "afterId", value: String(afterId))) }
        query.append(URLQueryItem(name: "markRead", value: "false"))
        return try await request(path: "messages/conversations/\(conversationId)/messages/page", query: query)
    }

    func confirmDirectRead(conversationId: Int64, ids: [Int64]) async throws -> Bool {
        try await request(path: "messages/conversations/\(conversationId)/read",
                          method: "POST", body: ["messageIds": ids])
    }

    public func sendMessage(conversationId: Int64, content: String,
                            clientMessageId: String = UUID().uuidString,
                            expectedRevision: UInt64? = nil) async throws -> MessageView {
        try await request(
            path: "messages/conversations/\(conversationId)/messages",
            method: "POST",
            body: ["content": content, "clientMessageId": clientMessageId],
            expectedRevision: expectedRevision
        )
    }

    public func createConversation(peerUid: String) async throws -> ConversationView {
        try await request(path: "messages/conversations", method: "POST", body: ["peerUid": peerUid])
    }

    @discardableResult
    public func registerPushToken(_ token: String) async throws -> Bool {
        try await request(
            path: "push/tokens",
            method: "POST",
            body: ["token": token, "platform": "ios", "environment": PushTokenStore.environment]
        )
    }

    public func disableDevicePush() async throws -> Bool {
        try await request(path: "push/tokens/current-session", method: "DELETE")
    }

    public func userStats() async throws -> UserStatsView {
        try await request(path: "users/me/stats")
    }

    public func myPosts() async throws -> [PostView] {
        try await request(path: "users/me/posts")
    }

    public func likedPosts() async throws -> [PostView] {
        try await request(path: "users/me/likes")
    }

    public func favoritePosts() async throws -> [PostView] {
        try await request(path: "users/me/post-favorites")
    }

    public func updateAvatar(url: String) async throws -> UserProfile {
        try await request(path: "users/me", method: "PUT", body: ["avatarUrl": url])
    }

    public func updateBackground(url: String) async throws -> UserProfile {
        try await request(path: "users/me", method: "PUT", body: ["backgroundUrl": url])
    }

    /// 编辑资料：只传改动过的字段（见 `ProfileEdit.changes`）。
    public func updateProfile(_ changes: [String: Any]) async throws -> UserProfile {
        try await request(path: "users/me", method: "PUT", body: changes)
    }

    public func blockedUsers() async throws -> [BlockedUser] {
        try await request(path: "users/me/blocks")
    }

    public func submitFeedback(category: FeedbackCategory, content: String,
                               appVersion: String?, device: String?) async throws -> Int64 {
        var body: [String: Any] = ["category": category.rawValue, "content": content]
        if let appVersion { body["appVersion"] = appVersion }
        if let device { body["device"] = device }
        return try await request(path: "feedback", method: "POST", body: body)
    }

    /// kind：terms / privacy。
    public func legalDocument(kind: String) async throws -> LegalDocument {
        try await request(path: "legal/" + kind)
    }

    public func publicProfile(uid: String) async throws -> PublicUserProfile {
        try await request(path: userPath(uid))
    }

    public func publicPosts(uid: String) async throws -> [PostView] {
        try await request(path: userPath(uid) + "/posts")
    }

    @discardableResult
    public func setFollowing(uid: String, following: Bool) async throws -> Bool {
        try await request(path: userPath(uid) + "/follow", method: following ? "POST" : "DELETE")
    }

    @discardableResult
    public func setBlocked(uid: String, blocked: Bool) async throws -> BlockStatusView {
        try await request(path: userPath(uid) + "/block", method: blocked ? "POST" : "DELETE")
    }

    private func userPath(_ uid: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return "users/" + (uid.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }

    public func unreadCount() async throws -> Int {
        try await request(path: "messages/unread-count")
    }

    @discardableResult
    public func deleteAccount() async throws -> Bool {
        try await request(path: "users/me", method: "DELETE")
    }

    /// 选主页称号（F15）；传 nil 取消。只能选已获得的徽章。
    public func setTitle(badgeCode: String?) async throws -> AchievementView {
        try await request(path: "achievements/title", method: "PUT", body: ["badgeCode": badgeCode ?? ""])
    }

    public func achievements() async throws -> AchievementView {
        try await request(path: "achievements/me")
    }

    public func taskDetail(id: Int64) async throws -> AchievementTaskDetail {
        try await request(path: "achievements/tasks/\(id)")
    }

    public func completeTask(id: Int64) async throws -> AchievementView {
        try await request(path: "achievements/tasks/\(id)/complete", method: "POST")
    }

    public func undoTask(id: Int64) async throws -> AchievementView {
        try await request(path: "achievements/tasks/\(id)/complete", method: "DELETE")
    }

    // MARK: 成长清单与档案

    public func termPlan(termStart: String?) async throws -> TermPlan {
        var query: [URLQueryItem] = []
        if let termStart { query.append(URLQueryItem(name: "termStart", value: termStart)) }
        return try await request(path: "growth/term-plan", query: query)
    }

    public func growthArchive() async throws -> GrowthArchive {
        try await request(path: "growth/archive")
    }

    @discardableResult
    public func createPersonalTask(_ input: PersonalTaskInput) async throws -> PersonalTask {
        try await request(path: "growth/tasks", method: "POST", body: input.body)
    }

    @discardableResult
    public func updatePersonalTask(id: Int64, _ input: PersonalTaskInput) async throws -> PersonalTask {
        var body = input.body
        body.removeValue(forKey: "termStart")
        return try await request(path: "growth/tasks/\(id)", method: "PUT", body: body)
    }

    @discardableResult
    public func setPersonalTaskCompleted(id: Int64, completed: Bool) async throws -> PersonalTask {
        try await request(path: "growth/tasks/\(id)/complete", method: completed ? "POST" : "DELETE")
    }

    @discardableResult
    public func deletePersonalTask(id: Int64) async throws -> PersonalTask {
        try await request(path: "growth/tasks/\(id)", method: "DELETE")
    }

    // MARK: 成长背景

    public func schoolOptions() async throws -> [SchoolOption] {
        try await request(path: "options/schools")
    }

    public func collegeOptions(schoolId: Int64) async throws -> [CollegeOption] {
        try await request(path: "options/colleges", query: [URLQueryItem(name: "schoolId", value: String(schoolId))])
    }

    public func majorOptions(schoolId: Int64, collegeId: Int64?) async throws -> [MajorOption] {
        var query = [URLQueryItem(name: "schoolId", value: String(schoolId))]
        if let collegeId { query.append(URLQueryItem(name: "collegeId", value: String(collegeId))) }
        return try await request(path: "options/majors", query: query)
    }

    public func updateGrowthBackground(schoolId: Int64?, collegeId: Int64?, majorId: Int64?,
                                       entryYear: Int) async throws -> UserProfile {
        var body: [String: Any] = ["entryYear": entryYear]
        if let schoolId { body["schoolId"] = schoolId }
        if let collegeId { body["collegeId"] = collegeId }
        if let majorId { body["majorId"] = majorId }
        return try await request(path: "users/me/growth-background", method: "PUT", body: body)
    }

    // MARK: 校园活动

    public func activities(tab: String, cursor: String?, limit: Int = 20, q: String = "",
                           category: ActivityCategory? = nil) async throws -> ActivityPage {
        let text = try ActivityFilters(q).checkedText()
        return try await request(path: "activities/page", query: parameters([
            "tab":tab, "limit":String(limit), "q":text, "category":category?.rawValue
        ], cursor:cursor))
    }

    public func myActivities(state: String, cursor: String?, limit: Int = 20, q: String = "") async throws -> ActivityPage {
        let text = try ActivityFilters(q).checkedText()
        return try await request(path: "activities/mine", query: parameters([
            "state":state, "limit":String(limit), "q":text
        ], cursor:cursor))
    }

    public func activity(id: Int64) async throws -> ActivityView {
        try await request(path: "activities/\(id)")
    }

    public func registerActivity(id: Int64) async throws -> ActivityView {
        try await request(path: "activities/\(id)/registrations", method: "POST")
    }

    public func cancelActivityRegistration(id: Int64) async throws -> ActivityView {
        try await request(path: "activities/\(id)/registrations/me", method: "DELETE")
    }

    public func checkin(activityID: Int64, token: String? = nil, code: String? = nil) async throws -> ActivityCheckinResult {
        var body: [String: Any] = [:]
        if let token { body["token"] = token }
        if let code { body["code"] = code }
        return try await request(path: "activities/\(activityID)/checkin", method: "POST", body: body)
    }

    public func organizerCheckin(activityID: Int64) async throws -> ActivityOrganizerCheckin {
        try await request(path: "activities/\(activityID)/checkin-code")
    }

    public func wallet(cursor: String? = nil) async throws -> WalletView {
        var query: [URLQueryItem] = []
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await request(path: "wallet/me", query: query)
    }

    public func organizedActivities(cursor: String?, q: String = "") async throws -> ActivityPage {
        let text = try ActivityFilters(q).checkedText()
        return try await request(path: "activities/organized", query: parameters(["q":text],cursor:cursor))
    }

    public func activityRoster(id: Int64, filter: String, cursor: String? = nil,
                               text: String = "") async throws -> ActivityRosterPage {
        guard id > 0, ["all","pending","registered","waitlisted","checked_in"].contains(filter) else {
            throw APIError.invalidURL
        }
        let path = "activities/\(id)/registrations"
        if let keyword = try ActivityFilters(text).checkedText() {
            var body: [String:Any] = ["text":keyword, "limit":50]
            if let cursor, !cursor.isEmpty { body["cursor"] = cursor }
            return try await request(path:path + "/search", method:"POST", query:parameters(["filter":filter]),
                                     body:body, headers:["Cache-Control":"no-store"])
        }
        return try await request(path:path, query:parameters(["filter":filter,"limit":"50"],cursor:cursor),
                                 headers:["Cache-Control":"no-store"])
    }

    /// action：approve / reject / checkin / revoke-checkin（撤销需要 reason）。
    public func rosterAction(activityID: Int64, registrationID: Int64, action: String,
                             reason: String? = nil, eligibilityVersion: Int? = nil) async throws -> ActivityRosterEntry {
        guard activityID > 0, registrationID > 0, (eligibilityVersion ?? 1) > 0,
              ["approve","reject","checkin","revoke-checkin"].contains(action) else { throw APIError.invalidURL }
        let row: ActivityRosterEntry = try await request(
            path:"activities/\(activityID)/registrations/\(registrationID)/\(action)", method:"POST",
            query:parameters(["eligibilityVersion":eligibilityVersion.map(String.init)]),
            body:reason.map { ["reason":$0] })
        guard row.registrationId == registrationID else { throw URLError(.cannotParseResponse) }
        return row
    }

    public func updateActivity(id: Int64, _ input: UpdateActivityInput) async throws -> ActivityView {
        let fence = try await checkPublication([input.title,input.description,input.notice,input.location])
        return try await request(path: "activities/\(id)", method: "PUT", body:input.body,expectedRevision:fence)
    }

    public func cancelActivity(id: Int64, reason: String, version: Int? = nil) async throws -> ActivityView {
        try await request(path: "activities/\(id)/cancel", method: "POST",
                          body: CancelActivityInput(reason: reason, version: version).body)
    }

    public func notifications(cursor: String? = nil, onlyUnread: Bool = false) async throws -> AppNotificationPage {
        var query: [URLQueryItem] = []
        if onlyUnread { query.append(URLQueryItem(name: "onlyUnread", value: "true")) }
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await request(path: "notifications", query: query)
    }

    public func notificationUnreadCount() async throws -> Int {
        try await request(path: "notifications/unread-count")
    }

    @discardableResult
    public func readNotification(id: Int64) async throws -> Int {
        try await request(path: "notifications/\(id)/read", method: "POST")
    }

    @discardableResult
    public func readAllNotifications() async throws -> Int {
        try await request(path: "notifications/read-all", method: "POST")
    }

    public func activityOrganizerProfile() async throws -> ActivityOrganizerProfile {
        try await request(path: "activities/organizer-profile")
    }

    public func createActivity(_ input: CreateActivityInput, expectedSchoolId: Int64,
                               expectedRevision: UInt64? = nil) async throws -> ActivityView {
        let fence = try await checkPublication([input.title,input.description,input.notice,input.location,input.organizerName],
                                               school:expectedSchoolId,revision:expectedRevision)
        return try await createInSchool("activities",body:input.body,
                                        expectedSchoolId:expectedSchoolId,expectedRevision:fence)
    }

    // MARK: 互动与社交

    private struct ReactionUnread: Decodable { let unread: Int }

    public func interactionUnreadCount() async throws -> Int {
        let value: ReactionUnread = try await request(path: "posts/interaction-notices/unread")
        return value.unread
    }

    public func readInteractions(_ items: [InteractionNoticeView]) async throws -> Int {
        guard (1...50).contains(items.count) else { throw URLError(.badURL) }
        let batch: [[String: Any]] = items.map { ["type": $0.type, "id": $0.id] }
        let result: ReactionUnread = try await request(path: "posts/interaction-notices/read",
                                                       method: "POST", body: ["items": batch])
        return result.unread
    }

    public func interactionNotices() async throws -> [InteractionNoticeView] {
        try await request(path: "posts/interaction-notices")
    }

    @discardableResult
    public func likeComment(id: Int64, liked: Bool) async throws -> Bool {
        try await request(path: "posts/comments/\(id)/like", method: liked ? "DELETE" : "POST")
    }

    /// 删除自己的评论（F13）。
    @discardableResult
    public func deleteComment(id: Int64) async throws -> Bool {
        try await request(path: "posts/comments/\(id)", method: "DELETE")
    }

    @discardableResult
    public func deletePost(id: Int64) async throws -> Bool {
        try await request(path: "posts/\(id)", method: "DELETE")
    }

    public func sharePost(id: Int64, requestKey: String = UUID().uuidString,
                          expectedRevision: UInt64? = nil) async throws -> ShareResponse {
        try await request(path: "posts/\(id)/share", method: "POST", headers: ["Idempotency-Key": requestKey],
                          expectedRevision: expectedRevision)
    }

    @discardableResult
    public func capabilities() async throws -> Capabilities {
        try await request(path: "users/me/capabilities")
    }

    /// 审核员看到的处理单；status 为空看未结案的，也可传 RESOLVED / REJECTED。
    public func reportCases(status: String? = nil, beforeId: Int64? = nil, severity: ReportSeverity? = nil,
                            postId: Int64? = nil, expectedRevision: UInt64? = nil) async throws -> ReportCasePage {
        var query: [URLQueryItem] = []
        if let status { query.append(URLQueryItem(name: "status", value: status)) }
        if let beforeId { query.append(URLQueryItem(name: "beforeId", value: String(beforeId))) }
        if let severity { query.append(URLQueryItem(name:"severity",value:severity.rawValue)) }
        if let postId { query.append(URLQueryItem(name:"postId",value:String(postId))) }
        return try await request(path: "admin/report-cases", query: query,expectedRevision:expectedRevision)
    }

    public func reportCase(id: Int64, expectedRevision: UInt64? = nil) async throws -> ReportCaseDetail {
        let result: ReportCaseDetail = try await request(path: "admin/report-cases/\(id)",expectedRevision:expectedRevision)
        guard result.kase.id == id else { throw URLError(.cannotParseResponse) }
        return result
    }

    public func claimReportCase(id: Int64, version: Int, expectedRevision: UInt64? = nil) async throws -> ReportCase {
        try await request(path: "admin/report-cases/\(id)/claim", method: "POST", body: ["version": version],
                          expectedRevision:expectedRevision)
    }

    public func resolveReportCase(id: Int64, version: Int, action: CaseAction, reason: String,
                                  expectedRevision: UInt64? = nil) async throws -> ReportCase {
        try await request(path: "admin/report-cases/\(id)/resolve", method: "POST",
                          body: ["version": version, "action": action.rawValue, "reason": reason],
                          expectedRevision:expectedRevision)
    }

    /// 我提交过的举报和处理结果，按提交时间倒序；beforeId 为上一页的 nextBeforeId。
    public func myReports(beforeId: Int64? = nil) async throws -> MyReportPage {
        var query: [URLQueryItem] = []
        if let beforeId { query.append(URLQueryItem(name: "beforeId", value: String(beforeId))) }
        return try await request(path: "users/me/reports", query: query)
    }

    /// 举报帖子；同一个人重复举报返回原来的回执。看不到的帖子返回 404。
    public func reportPost(id: Int64, category: ReportCategory, detail: String?, evidenceIds: [Int64] = [],
                           expectedSchoolId: Int64? = nil, expectedRevision: UInt64? = nil) async throws -> ReportReceipt {
        try await sendReport("posts/\(id)/report", category, detail, evidenceIds, expectedSchoolId, expectedRevision)
    }

    public func reportComment(id: Int64, category: ReportCategory, detail: String?, evidenceIds: [Int64] = [],
                              expectedSchoolId: Int64? = nil, expectedRevision: UInt64? = nil) async throws -> ReportReceipt {
        try await sendReport("posts/comments/\(id)/report", category, detail, evidenceIds, expectedSchoolId, expectedRevision)
    }

    public func reportUser(uid: String, category: ReportCategory, detail: String?, evidenceIds: [Int64] = [],
                           expectedSchoolId: Int64? = nil, expectedRevision: UInt64? = nil) async throws -> Int64 {
        guard uid != "00000000" else { throw ToolIssue("匿名内容请直接举报 PO 或评论。") }
        return try await sendReport(userPath(uid) + "/report", category, detail, evidenceIds, expectedSchoolId, expectedRevision)
    }

    private func sendReport<T: Decodable>(_ path: String, _ category: ReportCategory, _ detail: String?,
                                          _ ids: [Int64], _ school: Int64?, _ revision: UInt64?) async throws -> T {
        guard ids.count <= 3, Set(ids).count == ids.count, ids.allSatisfy({$0 > 0}),
              (detail?.utf16.count ?? 0) <= 500 else { throw ToolIssue("请核对说明字数和证据图。") }
        var body: [String:Any] = ["category":category.rawValue]
        if let detail, !detail.isEmpty { body["detail"] = detail }
        if !ids.isEmpty { body["evidenceIds"] = ids }
        if let school { body["expectedSchoolId"] = school }
        return try await request(path:path,method:"POST",body:body,expectedRevision:revision)
    }

    public func followers(uid: String) async throws -> [FollowUserView] {
        try await request(path: userPath(uid) + "/followers")
    }

    public func following(uid: String) async throws -> [FollowUserView] {
        try await request(path: userPath(uid) + "/following")
    }

    public func uploadImage(data: Data, filename: String = "photo.jpg",
                            mimeType: String = "image/jpeg", purpose: String = "post",
                            expectedRevision: UInt64? = nil) async throws -> UploadResponse {
        guard !data.isEmpty, data.count <= 12 * 1024 * 1024, mimeType.hasPrefix("image/") else {
            throw APIError.server(code: "IMAGE", message: "请选择 12 MB 以内的图片", status: 400)
        }
        return try await multipart(path: "media/upload", fields: [:], query: [.init(name: "purpose", value: purpose)],
                                   filename: filename, type: mimeType, data: data, expectedRevision: expectedRevision)
    }

    public func uploadResource(circle: Int64, title: String, description: String,
                               name: String, data: Data) async throws -> ChannelFile {
        guard circle > 0 else { throw URLError(.badURL) }
        let type = try ChannelDocument.validate(name:name,bytes:data)
        let file: ChannelFile = try await multipart(path: "circles/\(circle)/resources",
                                   fields: ["title": title, "description": description], query: [],
                                   filename: name, type: type, data: data)
        guard file.circleId == circle, file.id > 0, file.contentType == type, file.sizeBytes == data.count
        else { throw URLError(.cannotParseResponse) }
        return file
    }

    func multipart<T: Decodable>(path: String, fields: [String: String], query: [URLQueryItem],
                                   filename: String, type: String, data: Data,
                                   expectedRevision: UInt64? = nil) async throws -> T {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "\"/:\\"))
        guard !filename.isEmpty, filename.utf16.count <= 160, !filename.contains(".."),
              filename.rangeOfCharacter(from: invalid) == nil, type.rangeOfCharacter(from: .controlCharacters) == nil,
              var components = URLComponents(string: AppConfig.apiBaseURL.absoluteString + "/" + path) else {
            throw APIError.server(code: "FILE_NAME", message: "请修改文件名并重试", status: 400)
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIError.invalidURL }
        let boundary = "UniPO-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let authentication = tokenState.snapshot()
        try checkRevision(expectedRevision, snapshot: authentication)
        #if DEBUG && UNIPO_PERSONAL
        if TrialEnvironment.shared.offline {
            var object: TrialRow = fields
            object["fileName"] = filename
            object["contentType"] = type
            object["data"] = data
            return try TrialCampus.shared.perform(TrialRequest(path,"POST",query,object),token:authentication.token)
        }
        try TrialEnvironment.guardNetwork(url,token:authentication.token)
        #endif
        request.setValue("ios", forHTTPHeaderField: "X-Client")
        if let accessToken = authentication.token, !accessToken.isEmpty {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        var body = Data()
        // Send user text inside the multipart body. Query strings end up in access logs.
        for (key, value) in fields.sorted(by: { $0.key < $1.key }) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n".utf8))
            body.append(Data("Content-Type: text/plain; charset=UTF-8\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(type)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        let (responseData, response): (Data, URLResponse)
        do { (responseData, response) = try await session.data(for: request) }
        catch { throw APIError.transport(error) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        await reportUnauthorized(status: status, authentication: authentication)
        guard authentication.revision == tokenState.snapshot().revision else { throw CancellationError() }
        return try decodeResponse(from: responseData, status: status)
    }

    /// Only build authenticated requests from server-issued numeric identifiers.
    /// Never attach a session token to a URL received from another user.
    public func communityPhoto(_ id: Int64, pixels: Int) async throws -> Data {
        let base = AppConfig.apiBaseURL.appendingPathComponent("media/\(id)/content")
        return try await protectedBytes(MediaURL.sized(base, pixels: Double(pixels)),
                                        limit: 12 * 1024 * 1024, type: "image/")
    }

    public func resourceData(_ file: ChannelFile) async throws -> Data {
        guard file.id > 0, file.circleId > 0, RoomFile.format(file.fileName) == file.contentType,
              (1...RoomFile.limit).contains(file.sizeBytes) else { throw URLError(.cannotParseResponse) }
        let base = AppConfig.apiBaseURL.appendingPathComponent("circles/\(file.circleId)/resources/\(file.id)/download")
        let data = try await protectedBytes(base,limit:file.sizeBytes,type:file.contentType,exactURL:true)
        guard data.count == file.sizeBytes, try ChannelDocument.validate(name:file.fileName,bytes:data) == file.contentType
        else { throw URLError(.cannotDecodeContentData) }
        return data
    }

    public func evidenceBytes(caseID: Int64, attachment: ReviewAttachment) async throws -> Data {
        guard caseID > 0, attachment.supported else { throw URLError(.unsupportedURL) }
        let base = AppConfig.apiBaseURL.appendingPathComponent("community/flags/\(caseID)/evidence/\(attachment.slot)")
        return try await protectedBytes(base, limit: 5 * 1024 * 1024, type: attachment.type)
    }

    func protectedBytes(_ url: URL, limit: Int, type: String, exactURL:Bool = false) async throws -> Data {
        let authentication = tokenState.snapshot()
        guard let token = authentication.token, !token.isEmpty else { throw APIError.unauthorized("请先登录") }
        #if DEBUG && UNIPO_PERSONAL
        if TrialEnvironment.shared.offline {
            let (bytes,mime) = try TrialCampus.shared.download(url,token:token)
            guard !bytes.isEmpty, bytes.count <= limit,
                  (type == "image/" ? mime.hasPrefix(type) : type == mime),
                  authentication.revision == tokenState.snapshot().revision else { throw URLError(.cannotDecodeContentData) }
            return bytes
        }
        try TrialEnvironment.guardNetwork(url,token:token)
        #endif
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("ios", forHTTPHeaderField: "X-Client")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse,
              http.url?.host == url.host, http.url?.scheme == url.scheme, http.url?.port == url.port,
              !exactURL || http.url == url else {
            throw URLError(.badServerResponse)
        }
        await reportUnauthorized(status: http.statusCode, authentication: authentication)
        guard authentication.revision == tokenState.snapshot().revision else { throw CancellationError() }
        guard http.statusCode == 200 else {
            _ = try decodeResponse(from: data, status: http.statusCode) as EmptyResponse
            throw URLError(.badServerResponse)
        }
        // Apple URL loading can infer a MIME type from the bytes. Require the
        // original HTTP declaration as well, including on repeated reads.
        guard !data.isEmpty, data.count <= limit,
              let header = http.value(forHTTPHeaderField: "Content-Type"),
              let declared = header.components(separatedBy: ";").first?.trimmingCharacters(in: .whitespaces).lowercased(),
              let mime = http.mimeType?.lowercased(), declared == mime,
              (type == "image/" ? mime.hasPrefix(type) && mime.count > type.count : mime == type) else {
            throw URLError(.cannotDecodeContentData)
        }
        return data
    }

    public func logout(refreshToken: String?) async {
        await logout(accessToken: tokenState.currentToken(), refreshToken: refreshToken)
    }

    public func logout(accessToken: String?, refreshToken: String?) async {
        _ = try? await request(
            path: "auth/logout",
            method: "POST",
            body: refreshToken.map { ["refreshToken": $0] },
            authorization: .explicit(accessToken)
        ) as EmptyResponse
    }

    enum Authorization {
        case current
        case explicit(String?)
    }

    /// Bind the decision to send to the same snapshot that supplies the
    /// Bearer token. A sheet can return after the next account has signed in.
    private func checkRevision(_ expected: UInt64?, snapshot: AuthTokenState.Snapshot) throws {
        guard let expected else { return }
        guard !Task.isCancelled, expected == snapshot.revision, snapshot.token?.isEmpty == false else {
            throw CancellationError()
        }
    }

    func request<T: Decodable>(
        path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: [String: Any]? = nil,
        headers: [String: String] = [:],
        authorization: Authorization = .current,
        expectedRevision: UInt64? = nil
    ) async throws -> T {
        guard var components = URLComponents(string: AppConfig.apiBaseURL.absoluteString + "/" + path) else {
            throw APIError.invalidURL
        }
        if !query.isEmpty {
            components.queryItems = query
            // Spring decodes a literal '+' as a space. Keep C++ and opaque
            // cursor values intact without modifying already escaped data.
            if path.hasPrefix("activities/") || path == "campus/entries" {
                components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
            }
        }
        guard let url = components.url else { throw APIError.invalidURL }

        var request = URLRequest(url: url)
        if headers["Cache-Control"] == "no-store" || path.hasPrefix("campus/entries") ||
            (path.hasPrefix("activities/") && query.contains(where: { $0.name == "q" })) {
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        }
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ios", forHTTPHeaderField: "X-Client")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        // 登录/刷新不能带旧 token：服务端过滤链看到过期 Bearer 会直接 403，
        // 表现就是「刚登录成功，再打开又是未登录」。
        let anonymousPaths: Set<String> = ["auth/login", "auth/refresh", "auth/sms-code", "auth/sms-login"]
        let authentication: AuthTokenState.Snapshot?
        let requestToken: String?
        switch authorization {
        case .current:
            let snapshot = tokenState.snapshot()
            try checkRevision(expectedRevision, snapshot: snapshot)
            authentication = anonymousPaths.contains(path) ? nil : snapshot
            requestToken = snapshot.token
        case .explicit(let token):
            guard expectedRevision == nil else { throw CancellationError() }
            authentication = nil
            requestToken = token
        }
        #if DEBUG && UNIPO_PERSONAL
        if TrialEnvironment.shared.offline {
            let response: T = try TrialCampus.shared.perform(TrialRequest(path,method,query,body ?? [:],submissionKey: headers["Idempotency-Key"]),token:requestToken)
            if let authentication, authentication.revision != tokenState.snapshot().revision { throw CancellationError() }
            return response
        }
        try TrialEnvironment.guardNetwork(url,token:requestToken)
        #endif
        if let requestToken, !requestToken.isEmpty, !anonymousPaths.contains(path) {
            request.setValue("Bearer \(requestToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.transport(error)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let authentication { await reportUnauthorized(status: status, authentication: authentication) }
        return try decodeResponse(from: data, status: status)
    }

    private func reportUnauthorized(status: Int, authentication: AuthTokenState.Snapshot) async {
        guard status == 401, let token = authentication.token, !token.isEmpty,
              let handler = tokenState.handler(for: authentication.revision) else { return }
        // The callback contains only the request's revision. Explicit candidates, login,
        // refresh and logout never enter this path, and writes are never replayed.
        await handler(authentication.revision)
    }

    private func decodeResponse<T: Decodable>(from data: Data, status: Int) throws -> T {
        if status == 401 {
            let message = (try? JSONDecoder().decode(APIEnvelope<EmptyResponse>.self, from: data))?.message ?? ""
            throw APIError.unauthorized(message)
        }
        guard (200..<300).contains(status) else {
            let envelope = try? JSONDecoder().decode(APIEnvelope<EmptyResponse>.self, from: data)
            let code = envelope?.code ?? "HTTP_ERROR"
            let serverMessage = envelope?.message ?? ""
            let message = serverMessage.isEmpty ? "请求失败，请稍后重试" : serverMessage
            throw APIError.server(code: code == "OK" ? "HTTP_ERROR" : code, message: message, status: status)
        }

        do {
            let envelope = try JSONDecoder().decode(APIEnvelope<T>.self, from: data)
            guard envelope.code == "OK", let payload = envelope.data else {
                throw APIError.server(code: envelope.code, message: envelope.message, status: status)
            }
            return payload
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.decoding(error)
        }
    }
}

public struct EmptyResponse: Codable {
    public init() {}
}
