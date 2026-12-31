import Foundation

public struct GuideStage {
    public let year: Int
    public let heading: String
    public let preview: Bool
    public let picks: [PathwayTopic]
    public var keys: Set<String> { Set(picks.map(\.id)) }
}

public extension PathwayMap {
    /// Previewing a different year never changes the profile used for school rules.
    func stageGuide(year:Int,now:Date = Date()) -> GuideStage? {
        let heading:String
        switch year {
        case 1: heading = "选课报考先看条件"
        case 2: heading = "用实践找到方向"
        case 3: heading = "准备实习或升学"
        case 4: heading = "核对毕业条件与去向"
        default: return nil
        }
        let preview = studyYear != year
        let available = topics.filter { topic in
            guard topic.startYear <= year, year <= topic.endYear,
                  topic.plan?.state != "DONE", topic.plan?.state != "SKIPPED" else { return false }
            if preview { return true }
            if let rule = topic.rule, rule.usable(at:now) && rule.eligibility == "INELIGIBLE" { return false }
            return topic.plan?.state == "PLANNED" || topic.effectivePriority(at:now) != "LOW"
        }
        let rows = Dictionary(available.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        let program = major ?? ""
        let computing = program.isComputingProgram
        var ids = [String]()
        if !preview {
            if let next = applicableDeadlines(now:now).first(where:{ topic in
                guard rows[topic.id] != nil, let due = topic.eligibleDeadline(now) else { return false }
                return due.timeIntervalSince(now) <= 7 * 86400
            }) { ids.append(next.id) }
            let planned = available.filter { $0.plan?.state == "PLANNED" }.map { topic in
                (topic.id, topic.plan?.remindAt.flatMap(BulletinDraft.parse) ?? Date.distantFuture)
            }
            ids += planned.sorted { $0.1 < $1.1 }.map { $0.0 }
            ids += available.filter { $0.explicitSchoolPriority(at:now) == "HIGH" }.map(\.id)
        }
        if year == 1 {
            if !preview && rows["arrival"]?.effectivePriority(at:now) == "HIGH" { ids.append("arrival") }
            ids += ["cet4","curriculum"]
        }
        if year == 4 { ids.append("graduation") }
        if directions.contains(.teach) || program.isTeachingProgram { ids.append(year == 1 ? "mandarin" : "teacher") }
        for direction in directions {
            switch direction {
            case .postgraduate: ids.append(year == 1 ? "cet6" : "grad")
            case .research: ids.append(year < 3 ? "research" : "recommend")
            case .abroad: ids.append("abroad")
            case .publicService: ids.append(year == 1 ? "industry" : "public")
            case .work:
                switch year {
                case 1: ids.append(computing ? "coding" : "resources")
                case 2: ids.append("resume")
                case 3: ids.append("internship")
                default: ids.append("career")
                }
            case .teach,.explore: break
            }
        }
        if computing && year <= 2 { ids.append(year == 1 ? "coding" : "technical") }
        switch year {
        case 1: ids += ["resources","clubs"]
        case 2: ids += ["competition","innovation","resume","internship","research"]
        case 3: ids += ["internship","grad","resume","career","research"]
        default: ids += ["career","interview","resume","grad"]
        }
        if !preview { ids += available.filter { $0.effectivePriority(at:now) == "HIGH" }.map(\.id) }
        ids += available.map(\.id)
        var used = Set<String>()
        let picks = ids.filter { used.insert($0).inserted }.compactMap { rows[$0] }
        guard !picks.isEmpty else { return nil }
        return GuideStage(year:year,heading:heading,preview:preview,picks:Array(picks.prefix(3)))
    }
}

public extension PathwayTopic {
    func explicitSchoolPriority(at now: Date) -> String? {
        guard let rule, rule.usable(at: now) else { return nil }
        if rule.eligibility == "INELIGIBLE" { return "LOW" }
        return ["HIGH", "LOW"].contains(rule.priority) ? rule.priority : nil
    }

    func effectivePriority(at now: Date) -> String {
        if rule?.usable(at: now) == false { return "NORMAL" }
        return explicitSchoolPriority(at: now) ?? priority
    }

    /// Fall back to the catalog whenever the rule used to rank this topic expires.
    func stageReason(preview:Bool,now:Date = Date()) -> String {
        if preview || rule?.usable(at:now) == false || reason.isEmpty { return value }
        return reason
    }

    func stageStep(preview:Bool,now:Date = Date()) -> String? {
        if !preview, rule?.usable(at:now) != false, let plan, plan.state == "PLANNED", plan.sourceAlert == nil, !plan.sourceChanged,
           let note = plan.stepNote, !note.isEmpty { return note }
        return steps.first
    }
}

public extension PathwayRule {
    /// The application period can close before the original notice expires.
    func guideDeadlinePassed(at now: Date) -> Bool {
        guard id > 0, let deadline = deadlineAt.flatMap(BulletinDraft.parse) else { return false }
        return deadline <= now
    }
}

/// Previewing another year can open general steps, never a personal qualification check.
public enum GuideAction: Equatable, Sendable {
    case check, source, steps, plan
}

public extension PathwayTopic {
    /// The server ranks for the student's actual profile. Only their own progress is valid across years.
    func guidePriority(preview: Bool) -> String? {
        if preview, !["PLANNED", "DONE", "SKIPPED"].contains(plan?.state ?? "") { return nil }
        return priorityTitle
    }

    func guideSummary(preview: Bool, planned: Bool, now: Date) -> String {
        if preview { return value }
        if planned, nextGuideAction(preview: false, now: now) == .plan,
           let note = plan?.stepNote { return note }
        return stageReason(preview: false, now: now)
    }

    func nextGuideAction(preview: Bool, now: Date) -> GuideAction {
        if preview { return .steps }
        let fresh = rule?.usable(at: now) == true
        if fresh, hasUpdate(at: now) || plan?.sourceChanged == true || rule?.eligibility == "INELIGIBLE" {
            return .source
        }
        if needsLocalCheck, !fresh || rule?.eligibility != "ELIGIBLE" { return .check }
        if rule?.usable(at: now) != false, let plan, plan.state == "PLANNED",
           plan.sourceAlert == nil, !plan.sourceChanged,
           let step = plan.stepNote, !step.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .plan
        }
        return .steps
    }
}
