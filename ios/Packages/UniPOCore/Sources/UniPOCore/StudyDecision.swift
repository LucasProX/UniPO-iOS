import Foundation

public extension PathwayRule {
    func usable(at now: Date) -> Bool {
        guard active, id > 0, let expiry = BulletinDraft.parse(expiresAt), expiry > now else { return false }
        guard let deadlineAt else { return true }
        guard let end = BulletinDraft.parse(deadlineAt) else { return false }
        return end > now
    }
}

public extension PathwayTopic {
    var guideName: String {
        let names = [
            "arrival": "新生报到", "curriculum": "选课规划", "resources": "校园资源", "clubs": "社团活动",
            "cet4": "英语四级", "cet6": "英语六级", "mandarin": "普通话", "teacher": "教师资格",
            "ncre": "计算机等级", "industry": "行业证书", "coding": "编程入门", "technical": "技术基础",
            "innovation": "创新项目", "competition": "竞赛", "research": "科研", "internship": "找实习",
            "resume": "简历", "interview": "面试", "career": "求职", "grad": "考研", "recommend": "保研",
            "public": "公职考试", "abroad": "海外交流", "graduation": "毕业清单"
        ]
        return names[id] ?? title
    }

    func eligibleDeadline(_ now: Date) -> Date? {
        guard let rule, rule.usable(at: now), rule.eligibility == "ELIGIBLE",
              let end = rule.deadlineAt.flatMap(BulletinDraft.parse) else { return nil }
        return end
    }

    func priorityScore(_ now: Date) -> Int {
        if let rule, rule.usable(at: now), rule.eligibility == "INELIGIBLE" { return -5 }
        let priority = effectivePriority(at: now)
        return (eligibleDeadline(now) == nil ? 0 : 4) + (priority == "HIGH" ? 2 : priority == "LOW" ? 0 : 1)
    }
}

public struct StudyDecision {
    public let heading, detail: String

    public init(_ a: PathwayTopic, _ b: PathwayTopic, now: Date = Date()) {
        let pair = [a, b].sorted { $0.priorityScore(now) > $1.priorityScore(now) }
        let first = pair[0]
        let verify = pair.first { topic in
            guard ["cet4","cet6"].contains(topic.id) else { return false }
            guard let rule = topic.rule, rule.usable(at: now) else { return true }
            return !["ELIGIBLE", "INELIGIBLE"].contains(rule.eligibility)
        }
        if let deadline = pair.compactMap({ $0.eligibleDeadline(now) }).min(),
           let next = pair.first(where: { $0.eligibleDeadline(now) == deadline }) {
            heading = "先核对\(next.guideName)的截止时间"
            detail = "查看当期原文和适用范围，确认所需材料，再给自己留出办理时间。"
        } else if let verify {
            heading = "先核实\(verify.guideName)报考资格"
            detail = "查本校本轮通知，核对年级、专业和课程要求。没有适用原文前，先别把考试当成已确定的安排。"
        } else if first.priorityScore(now) < 0 {
            heading = "两项都受到本期资格限制"
            detail = "看看能先做哪些准备，并关注下一次通知。"
        } else if first.priorityScore(now) == pair[1].priorityScore(now) {
            heading = "先核对哪一项有硬性要求"
            detail = "如果学校和目标单位都没有硬性要求，可以先各做一次小尝试，再决定是否继续。"
        } else {
            heading = "可以先了解\(first.guideName)"
            detail = first.stageReason(preview: false, now: now)
        }
    }
}
