import Foundation

public enum PathwayGoal: String, CaseIterable, Identifiable {
    case explore = "EXPLORE", work = "WORK", postgraduate = "POSTGRAD", research = "RESEARCH"
    case teach = "TEACH", publicService = "PUBLIC", abroad = "ABROAD"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .explore: return "还没想好"
        case .work: return "实习和就业"
        case .postgraduate: return "准备考研"
        case .research: return "科研与推免"
        case .teach: return "成为教师"
        case .publicService: return "公共部门"
        case .abroad: return "交换与留学"
        }
    }
}

public struct PathwayMap: Decodable {
    public let school: String
    public let college, major: String?
    public let entryYear, studyYear: Int?
    public let goal: String
    public let editor: Bool
    public let majorEditor: Bool?
    public let topics: [PathwayTopic]
    public internal(set) var watchAvailable: Bool? = nil

    /// A previewed year is for reading only. The server supplies the student's
    /// year when enrolled and leaves it unset before entry or after graduation.
    public var draftYear: Int {
        guard let entryYear, (1950...2200).contains(entryYear) else { return 0 }
        return StoryDraft.selectableYear(studyYear)
    }

    public var directions: [PathwayGoal] {
        let choices = goal.split(separator: ",").compactMap { PathwayGoal(rawValue: String($0)) }
        return choices.isEmpty ? [.explore] : choices
    }

    public func selecting(_ next: PathwayGoal) -> [PathwayGoal] {
        if next == .explore { return [.explore] }
        var choices = directions.filter { $0 != .explore && $0 != next }
        if !directions.contains(next) { choices.append(next) }
        return choices.isEmpty ? [.explore] : choices
    }

    /// 只有范围匹配、明确可办理且核验仍有效的本校规则才进入截止推荐。
    public func applicableDeadlines(now: Date) -> [PathwayTopic] {
        let items: [(PathwayTopic, Date)] = topics.compactMap { topic in
            guard topic.plan?.state != "DONE", topic.plan?.state != "SKIPPED",
                  let deadline = topic.eligibleDeadline(now) else { return nil }
            return (topic, deadline)
        }
        return items.sorted { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 < $1.1 }.map { $0.0 }
    }

    public func topics(for year: Int, now: Date = Date()) -> [PathwayTopic] {
        let preview = year != studyYear
        return topics.filter { $0.startYear <= year && year <= $0.endYear && $0.plan?.state != "SKIPPED" }
            .map { topic in
                let personal = topic.rule != nil || studyYear != nil
                let progress = topic.plan?.state == "PLANNED" || topic.plan?.state == "DONE"
                return (topic, preview && personal && !progress ? 2 : topic.rank(at: now))
            }
            .sorted { $0.1 < $1.1 }.map { $0.0 }
    }
}

public struct PathwayTopic: Decodable, Identifiable {
    public let id, title, groupName, value, audience, timing, tradeoff, reference, priority, reason: String
    public let steps: [String]
    public let startYear, endYear, version: Int
    public let sourceUrl: String?
    public let rule: PathwayRule?
    public let plan: PathwayPlan?
    public internal(set) var watch: PathwayWatch? = nil
    public var rank: Int { rank(at: Date()) }
    public func rank(at now: Date) -> Int {
        if plan?.state == "DONE" { return 5 }
        if plan?.state == "PLANNED" { return 0 }
        let priority = effectivePriority(at: now)
        return priority == "HIGH" ? 1 : priority == "LOW" ? 3 : 2
    }
    public var priorityTitle: String { priorityTitle(at: Date()) }
    public func priorityTitle(at now: Date) -> String {
        switch plan?.state {
        case "DONE": return "已完成"
        case "PLANNED": return "计划中"
        case "SKIPPED": return "暂不适用"
        default:
            let priority = effectivePriority(at: now)
            return priority == "HIGH" ? "优先了解" : priority == "LOW" ? "可以稍后" : "按需了解"
        }
    }
    public func matches(_ query: String, parsed: GuideQuestion? = nil) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let synonyms = ["cet4": "四六级 英语四级 CET4 CET-4", "cet6": "四六级 英语六级 CET6 CET-6",
                        "ncre": "计算机二级 计算机一级", "teacher": "教资", "recommend": "保研",
                        "coding": "计算机 软件开发 编程语言", "public": "考公 考编", "career": "就业 秋招 春招",
                        "arrival": "新生 一卡通 补卡 迎新", "industry": "行业资格 职业证书 软考",
                        "technical": "算法 程序设计 技术栈", "innovation": "数模 大创 创赛",
                        "resume": "求职简历 CV", "interview": "模拟面试 校招", "graduation": "毕业手续 档案"]
        let terms = [title, groupName, value, audience, timing, tradeoff, reference, synonyms[id] ?? ""] + steps
        return text.isEmpty || (parsed ?? GuideQuestion(text)).topics.contains(id) || terms.contains { $0.localizedCaseInsensitiveContains(text) }
    }
}

public struct PathwayRule: Decodable, Identifiable {
    public let id: Int64
    public let scope, eligibility, priority, sourceName, sourceUrl, excerpt, expiresAt, reviewedAt: String
    public let entryYear: Int?
    public let version: Int
    public let deadlineAt: String?
    public let active: Bool
    public var scopeTitle: String {
        let base = scope == "MAJOR" ? "本专业" : scope == "COLLEGE" ? "本学院" : "本校"
        return entryYear.map { "\(base) · \($0) 级" } ?? base
    }
    public var eligibilityTitle: String { eligibilityTitle(at: Date()) }
    public func eligibilityTitle(at now: Date) -> String {
        if guideDeadlinePassed(at: now) { return "本期办理已截止，等待新通知" }
        guard usable(at: now) else { return "已过期，请查最新通知" }
        switch eligibility {
        case "ELIGIBLE": return "范围匹配，个人资格以原文为准"
        case "INELIGIBLE": return "本期不符合条件"
        default: return "按原文核对个人条件"
        }
    }
}

public struct PathwayPlan: Decodable {
    public let version: Int
    public let favorite, sourceChanged: Bool
    public let state: String
    public let stepNote, remindAt, remindedAt, completedAt: String?
    public let storyId: Int64?
    public let storyState, storyTitle: String?

    public var sourceAlert: String? {
        switch storyState {
        case "UNAVAILABLE": return "原经验已不可见，你的计划会保留。"
        case "RECHECK": return "请重新核对这篇经验。"
        case "UPDATED": return "作者修改了这篇经验，请核对新内容。"
        default: return nil
        }
    }
}

public struct PathwayStory: Decodable, Identifiable {
    public let id: Int64
    public let topic, kind, happened: String
    public let studyYear: Int
    public let sameMajor: Bool
    public let termLabel: String?
    public let post: PostView

    public static func excerpts(_ content: String) -> [String] {
        content.components(separatedBy: .newlines).compactMap {
            let line = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return line.isEmpty ? nil : line
        }
    }
}

public struct PathwayTimeline: Decodable {
    public let items: [PathwayStory]
    public let nextCursor: String?
}

public struct PathwayCorrection: Decodable, Identifiable {
    public let id: Int64
    public let topic, detail, sentAt: String
    public let guideVersion: Int
    public let ruleId: Int64?
}

public struct PathwayCorrectionPage: Decodable {
    public let items: [PathwayCorrection]
    public let nextCursor: Int64?
}

public extension APIClient {
    func pathways() async throws -> PathwayMap {
        try await request(path: "pathways")
    }

    func changePathwayGoal(_ goals: [PathwayGoal]) async throws -> PathwayMap {
        try await request(path: "pathways/goal", method: "PUT", body: ["goal": goals.map(\.rawValue).joined(separator: ",")])
    }

    func updatePathway(_ topic: PathwayTopic, action: String, step: String? = nil,
                       story: Int64? = nil, reminder: Date? = nil) async throws -> PathwayMap {
        var body: [String: Any] = ["action": action, "version": topic.plan?.version ?? 0]
        body["stepNote"] = step
        body["storyId"] = story
        body["remindAt"] = reminder.map { ISO8601DateFormatter().string(from: $0) }
        return try await request(path: "pathways/\(topic.id)/plan", method: "PUT", body: body)
    }

    func pathwayStories(topic: String, sameMajor: Bool, cursor: String?, mode: StorySelection = .all, year: Int? = nil) async throws -> PathwayTimeline {
        let query = mode.query(sameMajor: sameMajor, year: year, cursor: cursor)
        return try await request(path: "pathways/\(topic)/stories", query: query)
    }

    func sharePathwayStory(topic: String, key: UUID, question: Bool, studyYear: Int, happened: Date,
                           title: String, content: String, expectedSchoolId: Int64,
                           expectedRevision: UInt64? = nil) async throws -> PathwayStory {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-01"
        let body: [String: Any] = ["requestKey": key.uuidString, "kind": question ? "QUESTION" : "EXPERIENCE",
            "studyYear": studyYear, "happened": formatter.string(from: happened), "title": title, "content": content]
        let fence = try await checkPublication([title,content],school:expectedSchoolId,revision:expectedRevision)
        return try await createInSchool("pathways/\(topic)/stories",body:body,
                                        expectedSchoolId:expectedSchoolId,expectedRevision:fence)
    }

    func suggestPathwayCorrection(topic: PathwayTopic, detail: String, expectedSchoolId: Int64,
                                  expectedRevision: UInt64? = nil) async throws -> Bool {
        var body: [String: Any] = ["detail": detail]
        body["ruleId"] = topic.rule?.id
        return try await createInSchool("pathways/\(topic.id)/corrections",body:body,
                                        expectedSchoolId:expectedSchoolId,expectedRevision:expectedRevision)
    }

    func pathwayCorrections(cursor: Int64?) async throws -> PathwayCorrectionPage {
        let query = cursor.map { [URLQueryItem(name: "cursor", value: String($0))] } ?? []
        return try await request(path: "admin/pathways/corrections", query: query)
    }

    func resolvePathwayCorrection(id: Int64, resolution: String) async throws -> Bool {
        try await request(path: "admin/pathways/corrections/\(id)/resolve", method: "POST", body: ["resolution": resolution])
    }

    func editablePathwayRules(topic: String) async throws -> [PathwayRule] {
        try await request(path: "admin/pathways/\(topic)/rules")
    }

    func publishPathwayRule(topic: String, scope: String, year: Int?, version: Int, eligibility: String,
                            priority: String, source: String, url: String, excerpt: String,
                            deadline: Date?, expires: Date) async throws -> PathwayRule {
        let formatter = ISO8601DateFormatter()
        var body: [String: Any] = ["scope": scope, "version": version, "eligibility": eligibility,
            "priority": priority, "sourceName": source, "sourceUrl": url, "excerpt": excerpt,
            "expiresAt": formatter.string(from: expires)]
        body["entryYear"] = year
        body["deadlineAt"] = deadline.map { formatter.string(from: $0) }
        return try await request(path: "admin/pathways/\(topic)/rules", method: "POST", body: body)
    }
}
