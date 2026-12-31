import Foundation

/// Matches a question to existing content on-device. Never produces a new eligibility rule.
public struct GuideQuestion: Equatable {
    public let topics: [String]
    public let intent: String
    public let route: String?
    public let year: Int
    public let asksToEnroll: Bool
    public let compare: Bool
    private let computing: Bool
    private let multipleYears: Bool
    private let entryYears: Set<Int>
    private let graduatingClass: Bool
    public var hasAnswer: Bool { route != nil || (!topics.isEmpty && (!intent.isEmpty || compare)) }
    private static let phrases = Dictionary(uniqueKeysWithValues: GuideTerms.phrases)
    private static func expression(_ key: String) -> NSRegularExpression? {
        guard let pattern = phrases[key]?.first else { return nil }
        return try? NSRegularExpression(pattern:pattern)
    }
    private static let cohortPattern = expression("cohort")
    private static let graduatingPattern = expression("graduatingClass")
    public static var examples: [String] { phrases["sample"] ?? [] }

    public init(_ text: String) {
        let raw = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            .precomposedStringWithCompatibilityMapping.lowercased()
        let q = raw.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)).joined()
        func has(_ group: String) -> Bool {
            (Self.phrases[group] ?? []).contains { q.contains($0) }
        }
        // Keep offsets comparable across subjects. Deleting one exam name
        // would move the next exam ahead of it in a comparison.
        let range = NSRange(q.startIndex..<q.endIndex,in:q)
        let masked = NSMutableString(string:q)
        var cohorts = Set<Int>()
        for hit in Self.cohortPattern?.matches(in:q,range:range) ?? [] {
            let digits = (q as NSString).substring(with:hit.range(at:1))
            if let value = Int(digits) { cohorts.insert(digits.utf16.count == 2 ? value + 2000 : value) }
            masked.replaceCharacters(in:hit.range,with:String(repeating:" ",count:hit.range.length))
        }
        entryYears = cohorts
        graduatingClass = Self.graduatingPattern?.firstMatch(in:q,range:range) != nil
        let clean = masked as String
        func hide(_ term:String, in source:String) -> String {
            source.replacingOccurrences(of:term,with:String(repeating:" ",count:term.utf16.count))
        }
        let english = (Self.phrases["otherExam"] ?? []).reduce(clean) { hide($1,in:$0) }
        var matches: [(String, Int)] = []
        for (id, words) in GuideTerms.subjects {
            let target: String
            switch id {
            case "cet4", "cet6": target = english
            case "grad": target = hide("免试研究生",in:clean)
            default: target = clean
            }
            if let at = words.compactMap({ target.range(of:$0)?.lowerBound }).min() {
                matches.append((id, target.distance(from:target.startIndex, to:at)))
            }
        }
        let ids = matches.sorted { $0.1 < $1.1 }.map(\.0)
        let paired = ids.count > 1 && (has("pair") || english.contains("四六级") || english.contains("46级") || english.contains("cet46"))
        compare = paired
        topics = !paired && ids.count > 1 ? ids.filter { $0 != "career" } : ids
        let years = (Self.phrases["grades"] ?? []).enumerated().filter { q.contains($0.element) }
        year = years.count == 1 ? years[0].offset + 1 : 0
        multipleYears = years.count > 1
        computing = q.isComputingProgram
        if ids.isEmpty && has("planning") {
            route = GuideTerms.routes.first { key, words in
                if key == "teaching" && q.contains("非师范") && !q.contains("当老师") { return false }
                return words.contains { q.contains($0) }
            }?.0
        } else {
            route = nil
        }
        asksToEnroll = has("qualify")
        let match = GuideTerms.intents.first { key, terms in
            (key != "compare" || paired) && terms.contains { q.contains($0) && !($0 == "哪个" && q.contains("哪个学期")) }
        }
        if ids.isEmpty && route == nil { intent = "" }
        else if let match {
            let policy = asksToEnroll && match.0 == "steps" && ids.contains { $0 == "grad" || PathwayTopic.schoolChecks.contains($0) }
            intent = policy ? "eligibility" : match.0
        }
        else if asksToEnroll { intent = "eligibility" }
        else if ["优先","先考","值得"].contains(where: { q.contains($0) }) { intent = "purpose" }
        else if raw.hasSuffix("?") || q.hasSuffix("吗") { intent = "advice" }
        else { intent = "" }
    }

    /// A graduation class is not an enrollment year. A broad query must not
    /// be personalized by simply picking the first grade in the sentence.
    public func yearNotice(_ profile: PathwayMap, topic: PathwayTopic? = nil) -> (String,String)? {
        if multipleYears || entryYears.count > 1 {
            return ("请分年级核对","各年级的条件和截止时间可能不同，请分开查看对应年级的本校通知。")
        }
        if graduatingClass {
            return ("请核对入学年份","毕业届别不能确定入学年份，请对照本校通知中的适用年级。")
        }
        if let cohort = entryYears.first, cohort != profile.entryYear || profile.draftYear == 0 {
            return ("请核对入学年份","问到的是\(cohort)级，当前资料无法确认这一届的报名条件。")
        }
        if year > 0, year != profile.studyYear || profile.draftYear == 0 {
            return ("请核对提问的年级","当前资料无法确认问题里的年级，请先查看对应年级的本校通知。")
        }
        let otherCohort = topic?.rule?.entryYear.map { $0 != profile.entryYear } == true
        if otherCohort || profile.topics.contains(where: { topic in
            guard topics.contains(topic.id), let cohort = topic.rule?.entryYear else { return false }
            return cohort != profile.entryYear
        }) {
            return ("请核对入学年份","这份本校资料面向其他年级，请查找适用于你的当期通知。")
        }
        return nil
    }

    public func asksPolicy(_ topic: PathwayTopic) -> Bool {
        intent == "eligibility" || (intent == "timing" && (topic.needsLocalCheck || asksToEnroll))
    }

    public func source(_ topic: PathwayTopic, profile: PathwayMap, now: Date) -> PathwayRule? {
        guard asksPolicy(topic), yearNotice(profile,topic:topic) == nil, let rule = topic.rule,
              rule.usable(at:now) else { return nil }
        return rule
    }

    /// A first step follows the general timeline. Neither is evidence of eligibility.
    public func timingAction(_ topic: PathwayTopic, profile: PathwayMap) -> (year: Int, text: String)? {
        let mine = yearNotice(profile,topic:topic) == nil
        guard intent == "timing", !asksToEnroll, !topic.needsLocalCheck, !compare, !multipleYears,
              !graduatingClass, entryYears.count <= 1, topics == [topic.id],
              let grade = year > 0 ? year : (mine ? profile.studyYear : nil), (1...4).contains(grade) else { return nil }
        let actions: [String]
        switch topic.id {
        case "internship" where computing || (mine && profile.major?.isComputingProgram == true):
            actions = [
                "用正在学的语言写一个课表查询工具。给出三组输入和输出，请同学照着说明运行。",
                "给课程项目加一项可测试的功能，记录一次排错过程，把代码和演示整理到简历里。",
                "对照三份技术实习和本学期课表，写下每周能到岗的天数、最早日期和一项技能缺口。",
                "核对实习结束、毕业设计和入职时间。整理一项能公开演示的贡献，准备说明技术取舍。"
            ]
        case "internship":
            actions = [
                "找两份感兴趣的实习，摘出一个真实任务，用课程作业试做。",
                "选一份课程作品，写清任务、你做的事和能展示的结果。",
                "对照三份岗位和课表，确认地点、每周到岗天数、持续时间和技能缺口。",
                "核对到岗、毕业设计和离校时间，把能够公开的工作成果整理进简历。"
            ]
        case "grad":
            actions = [
                "选一个感兴趣的研究方向，找一门相关基础课，记下先修要求。",
                "对照两所院校最新专业目录，列出共同科目和各自需要补的基础。",
                "做一次限时诊断，按课表试排四周复习时间，再根据错题调整。",
                "按目标院校和报考点的本期通知，核对报名、确认与复试材料，保留备选去向。"
            ]
        default: return nil
        }
        let step = actions[grade - 1]
        return step == topic.timing.trimmingCharacters(in: .whitespacesAndNewlines) ? nil : (grade, step)
    }

    public func answer(_ topic: PathwayTopic, profile: PathwayMap, now: Date = Date()) -> (String,String) {
        let notice = yearNotice(profile,topic:topic)
        if let notice, asksPolicy(topic) { return notice }
        let known = source(topic,profile:profile,now:now)
        if intent == "timing" && (topic.needsLocalCheck || asksToEnroll) {
            if let known {
                if known.eligibility == "INELIGIBLE" { return ("本期不符合条件", known.excerpt) }
                if let stamp = known.deadlineAt, let end = BulletinDraft.parse(stamp) {
                    return ("办理截止 " + BulletinDraft.campusStamp(end) + "（北京时间）", known.excerpt)
                }
                return ("报名时间", known.excerpt)
            }
            if topic.id == "grad" { return ("报名时间","核对本期研招公告、目标招生单位和报考点的时间安排。") }
            return ("报名时间", "还没有适用于你的本校时间表。" + topic.timing)
        }
        if intent == "eligibility" && (topic.needsLocalCheck || topic.rule != nil || (topic.id == "grad" && asksToEnroll)) {
            if let known {
                switch known.eligibility {
                case "ELIGIBLE": return ("本期资料显示符合条件",known.excerpt)
                case "INELIGIBLE": return ("本期资料显示不符合条件",known.excerpt)
                default: return ("需要向学校确认",known.excerpt)
                }
            }
            if topic.id == "grad" { return ("本期招生条件待核实","核对目标招生单位本期简章、专业目录和报考点公告。") }
            return (topic.rule == nil ? "本校报名资格待核实" : "旧规定已过期", topic.audience)
        }
        switch intent {
        case "timing": return ("什么时候开始", topic.timing)
        case "purpose": return ("有什么用", topic.value)
        case "eligibility": return ("适合谁", topic.audience)
        case "steps": return ("可以先做这一步", topic.steps.first ?? topic.value)
        default: return ("先看什么", topic.stageReason(preview: notice != nil, now: now))
        }
    }
}
