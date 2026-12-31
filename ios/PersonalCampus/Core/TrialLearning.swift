// Local-only academic guides and study journal for the Qinglan personal build.
import Foundation

private enum TrialStudyData {
    static let catalog = load("StudyTracks")
    static let guides = load("StudyGuides")

    private static func load(_ name: String) -> Data? {
        if let url = Bundle.main.url(forResource: name, withExtension: "json") {
            return try? Data(contentsOf: url)
        }
        #if !os(iOS)
        // The CLI contract checks run either at repository root or in Packages/UniPOCore.
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for directory in ["ios/UniPO/Resources", "../../UniPO/Resources", "UniPO/Resources"] {
            let path = cwd.appendingPathComponent(directory).appendingPathComponent(name + ".json")
            if let data = try? Data(contentsOf: path) { return data }
        }
        #endif
        return nil
    }

    static func read(_ data: Data?) throws -> TrialRow {
        guard let data, let result = try JSONSerialization.jsonObject(with: data) as? TrialRow else {
            throw APIError.server(code: "EXPERIENCE", message: "本机缺少成长指南，请检查体验包资源", status: 400)
        }
        return result
    }
}

private extension Dictionary where Key == String, Value == Any {
    func studyTrim(_ key: String) -> String { localText(key).trimmingCharacters(in: .whitespacesAndNewlines) }
    func studyDate(_ key: String) -> Date? { ActivityTime.parse(self[key] as? String) }
}

extension TrialCampus {
    func seedTrialLearning() {
        let student = person(1)
        let school = student.localID("schoolId")
        let now = Date()
        let today = StudyClock.day(now)
        let focus: TrialRow = ["version": 1, "focus": "software", "weeklyMinutes": 120, "weekdayMask": 127, "timeBand": "EVENING"]
        state["studyPreferences:1"] = focus
        let examples: [(Int, Int, String)] = [
            (6, 25, "把课表里最常用的三项写下来，先做一页查教室的小工具。"),
            (2, 35, "从课程列表筛出当天的课，处理了周末没有课的情况。"),
            (0, 20, "请室友试了一遍，发现教学楼和教室号之间需要留一点空隙。")
        ]
        let records: [TrialRow] = examples.map { ago, minutes, note in
            let date = now.addingTimeInterval(-Double(ago) * 86_400)
            return ["id": nextID(), "version": 1, "step": "software-1", "day": StudyClock.day(date),
                    "minutes": minutes, "note": note, "updatedAt": ActivityTime.iso(date)]
        }
        state["studyRecords:1"] = records
        let practice: TrialRow = ["id": "software-1", "version": 1, "state": "ACTIVE", "durationMinutes": 30,
                                  "intention": "把查教室的工具给室友试用", "updatedAt": iso()]
        state["studyProgress:1"] = [practice]

        // Fictional examples are labelled inline. They have no external school URL.
        var cet: TrialRow = ["id": nextID(), "topic": "cet4", "schoolId": school, "scope": "SCHOOL",
                             "eligibility": "INELIGIBLE", "priority": "LOW", "reviewedAt": iso(-7200),
                             "sourceName": "青岚大学 · 体验校园模拟通知", "sourceUrl": "",
                             "excerpt": "体验示例：本轮仅向大二及以上同学开放。实际资格请查看所在学校的当期通知。",
                             "expiresAt": iso(28 * 86_400), "version": 1]
        cet["entryYear"] = student["entryYear"]
        let competition: TrialRow = ["id": nextID(), "topic": "competition", "schoolId": school, "scope": "SCHOOL",
                                     "eligibility": "ELIGIBLE", "priority": "HIGH", "reviewedAt": iso(-3600),
                                     "sourceName": "青岚大学 · 体验校园模拟通知", "sourceUrl": "",
                                     "excerpt": "体验示例：校园小工具设计赛面向全校开放，可单人提交一份问题说明和一张原型图。",
                                     "deadlineAt": iso(4 * 86_400), "expiresAt": iso(7 * 86_400), "version": 1]
        state["studyRules"] = [competition, cet]
        let watches: [TrialRow] = [1, 2, 3, 6, 11].map { id in
            ["owner": id, "schoolId": school, "topic": "competition", "ruleId": competition.localID(),
             "unread": id == 1, "lastNoticeAt": iso(-3600)]
        }
        state["studyWatches"] = watches

        // Link the live stream's question and experience, without inserting duplicates into the feed.
        var links = [TrialRow]()
        for post in rows("posts") where [Int64(110), Int64(108)].contains(post.localID()) && !post.localText("guide").isEmpty {
            let id = post.localID(), author = post.localID("authorId")
            let year = TrialSemester(now, entryYear: person(author).localID("entryYear")).year ?? 1
            links.append(["id": id, "owner": author, "schoolId": school, "majorId": person(author).localID("majorId"),
                          "topic": post.localText("guide"), "kind": id == 110 ? "QUESTION" : "EXPERIENCE",
                          "studyYear": year, "happened": String(today.prefix(7)) + "-01"])
        }
        state["studyStories"] = links
    }

    func trialLearning(_ r: TrialRequest) throws -> Any? {
        if r.parts.count >= 2, r.parts[0] == "pathways", r.parts[1] == "journey" {
            return try trialJourney(r)
        }
        let source = try TrialStudyData.read(TrialStudyData.guides)
        guard let topics = source["topics"] as? [TrialRow] else { throw deny("指南暂时无法读取") }
        if r.parts.first == "admin" { return try editTrialGuides(r, topics: topics) }
        if r.path == "pathways", r.method == "GET" { return trialPathways(topics) }
        if r.path == "pathways/goal", r.method == "PUT" {
            let raw = r.body.localText("goal")
            let keys = raw.split(separator: ",").map(String.init)
            guard !keys.isEmpty, Set(keys).count == keys.count, keys.allSatisfy({ PathwayGoal(rawValue: $0) != nil }),
                  keys.count == 1 || !keys.contains("EXPLORE") else { throw deny("请重新选择成长方向") }
            state["studyGoal:\(who)"] = keys.joined(separator: ",")
            return trialPathways(topics)
        }
        guard r.parts.count >= 3 else { return nil }
        let slug = r.parts[1]
        if slug == "all", r.parts[2] == "stories", r.method == "GET" { return try trialStories(r, topic: nil) }
        guard let topic = topics.first(where: { $0.localText("id") == slug }) else { throw deny("这份成长指南暂不可用") }
        switch (r.parts[2], r.method) {
        case ("plan", "PUT") where r.parts.count == 3: try updateTrialPlan(topic, body: r.body)
        case ("watch", "PUT") where r.parts.count == 3: try changeTrialWatch(r, topic: slug)
        case ("watch", "POST") where r.parts.count == 4 && r.parts[3] == "read": try changeTrialWatch(r, topic: slug)
        case ("stories", _) where r.parts.count == 3: return try trialStories(r, topic: topic)
        case ("corrections", "POST") where r.parts.count == 3: return try suggestTrialCorrection(topic, body: r.body)
        default: return nil
        }
        return trialPathways(topics)
    }

    private func trialJourney(_ r: TrialRequest) throws -> Any? {
        let library = try TrialStudyData.read(TrialStudyData.catalog)
        if r.path == "pathways/journey/catalog", r.method == "GET" { return library }
        let tracks = library["tracks"] as? [TrialRow] ?? []
        let steps = tracks.flatMap { $0["steps"] as? [TrialRow] ?? [] }
        let prefsKey = "studyPreferences:\(who)"
        let prefs = state[prefsKey] as? TrialRow ?? ["version": 0, "weeklyMinutes": 120, "timeBand": "ANY", "weekdayMask": 127]
        let body = r.body
        if r.path == "pathways/journey/preferences", r.method == "PUT" {
            let focus = body.localText("focus")
            guard focus.isEmpty || tracks.contains(where: { $0.localText("id") == focus }),
                  (15...3360).contains(body.localID("weeklyMinutes")), (1...127).contains(body.localID("weekdayMask")),
                  StudyBand(rawValue: body.localText("timeBand")) != nil else { throw deny("请核对成长路线和每周计划") }
            if prefs.localText("focus") == focus, prefs.localText("timeBand") == body.localText("timeBand"),
               prefs.localID("weeklyMinutes") == body.localID("weeklyMinutes"),
               prefs.localID("weekdayMask") == body.localID("weekdayMask") { return prefs }
            try checkStudyVersion(body, prefs)
            var updated = body
            updated["version"] = prefs.localID("version") + 1
            state[prefsKey] = updated
            return updated
        }
        if r.parts.count == 4, r.parts[2] == "steps", r.method == "PUT" {
            let id = r.parts[3]
            guard steps.contains(where: { $0.localText("id") == id }) else { throw deny("没有这项练习") }
            return try changeTrialStep(id, form: body)
        }
        let records = rows("studyRecords:\(who)")
        let visible = records.filter { $0.localID("minutes") > 0 }.sorted { a, b in
            if a.localText("day") == b.localText("day") { return a.localID() > b.localID() }
            return a.localText("day") > b.localText("day")
        }
        if r.path == "pathways/journey/records", r.method == "GET" {
            let step = r.query["step"] ?? ""
            return page(visible.filter { step.isEmpty || $0.localText("step") == step }, r)
        }
        if r.parts.count == 5, r.parts[2] == "records" {
            guard steps.contains(where: { $0.localText("id") == r.parts[3] }) else { throw deny("没有这项练习") }
            return try trialJournal(r, records: records)
        }
        guard r.path == "pathways/journey", r.method == "GET" else { return nil }
        let now = Date()
        let first = StudyClock.day(now.addingTimeInterval(-83 * 86_400))
        let recentDays = visible.filter { $0.localText("day") >= first }
        let days = Dictionary(grouping: recentDays) { $0.localText("day") }
        let grouped = Dictionary(grouping: visible) { $0.localText("step") }
        let daily: [TrialRow] = days.keys.sorted().map { key in
            ["day": key, "minutes": (days[key] ?? []).reduce(Int64(0)) { $0 + $1.localID("minutes") }]
        }
        let totals: [TrialRow] = grouped.keys.sorted().map { key in
            let entries = grouped[key] ?? []
            let minutes = entries.reduce(Int64(0)) { $0 + $1.localID("minutes") }
            return ["id": key, "minutes": minutes, "days": entries.count, "lastDay": entries.first?.localText("day") ?? ""]
        }
        var work: TrialRow = ["preferences": prefs, "today": StudyClock.day(now), "days": daily, "totals": totals,
                              "progress": rows("studyProgress:\(who)"), "recent": Array(visible.prefix(5))]
        if let term = trialCurrentTerm.index, (0...7).contains(term) { work["term"] = term }
        return work
    }

    private func checkStudyVersion(_ wanted: TrialRow, _ actual: TrialRow) throws {
        guard wanted.localID("version") == actual.localID("version") else { throw deny("记录已更新，请刷新后再保存") }
    }

    private func changeTrialStep(_ id: String, form: TrialRow) throws -> TrialRow {
        let key = "studyProgress:\(who)"
        let progress = rows(key)
        let previous = progress.first { $0.localText("id") == id } ?? [:]
        let duration = form.localID("durationMinutes")
        let status = form.localText("state")
        let start = form.studyDate("startsAt")
        let lead = form["remindBefore"] == nil ? -1 : form.localID("remindBefore")
        guard StudyState(rawValue: status) != nil, (15...180).contains(duration), (-1...1440).contains(lead),
              (start != nil && status == "ACTIVE") || (form["startsAt"] == nil && lead < 0) else {
            throw deny("请检查练习状态、时长和提醒设置")
        }
        var row: TrialRow = ["id": id, "state": status, "durationMinutes": duration]
        if status != "NONE" {
            for field in ["intention", "outcome"] where !form.studyTrim(field).isEmpty { row[field] = form.studyTrim(field) }
        }
        if let start {
            row["startsAt"] = ActivityTime.iso(start)
            if lead >= 0 { row["remindAt"] = ActivityTime.iso(start.addingTimeInterval(-Double(lead) * 60)) }
        }
        let fields = ["state", "intention", "outcome", "startsAt", "remindAt"]
        if previous.localID("durationMinutes") == duration, fields.allSatisfy({ previous.localText($0) == row.localText($0) }) {
            return previous
        }
        try checkStudyVersion(form, previous)
        if let start {
            let now = Date()
            let end = start.addingTimeInterval(Double(duration) * 60)
            let last = StudyClock.calendar.date(byAdding: .year, value: 5, to: now) ?? now
            guard start > now, start < last, (row.studyDate("remindAt") ?? start) > now else {
                throw deny("练习和提醒需要安排在未来五年内")
            }
            for item in progress where item.localText("id") != id && item.localText("state") == "ACTIVE" {
                guard let other = item.studyDate("startsAt") else { continue }
                let otherEnd = other.addingTimeInterval(Double(item.localID("durationMinutes")) * 60)
                if other < end && otherEnd > start { throw deny("这段时间已安排其他练习，请换个时间") }
            }
        }
        row["version"] = previous.localID("version") + 1
        row["updatedAt"] = iso()
        if status == "DONE" { row["completedAt"] = previous["completedAt"] ?? iso() }
        state[key] = [row] + progress.filter { $0.localText("id") != id }
        return row
    }

    private func trialJournal(_ r: TrialRequest, records: [TrialRow]) throws -> Any? {
        let step = r.parts[3], day = r.parts[4]
        guard let date = StudyClock.date(day) else { throw deny("请核对练习日期") }
        let old = records.first { $0.localText("step") == step && $0.localText("day") == day }
            ?? ["id": 0, "version": 0, "day": day, "step": step, "minutes": 0, "note": ""]
        if r.method == "GET" { return old }
        guard r.method == "PUT" || r.method == "DELETE" else { return nil }
        let remove = r.method == "DELETE"
        let minutes = remove ? 0 : r.body.localID("minutes")
        let note = remove ? "" : r.body.studyTrim("note")
        if !remove {
            let today = StudyClock.calendar.startOfDay(for: Date())
            let first = StudyClock.calendar.date(byAdding: .year, value: -5, to: today) ?? today
            guard (first...today).contains(date), (1...720).contains(minutes), !note.isEmpty, note.utf16.count <= 600 else {
                throw deny("请填写过去五年内的练习记录和真实时长")
            }
            let rest = records.filter { $0.localText("day") == day && $0.localText("step") != step }
            guard rest.reduce(minutes, { $0 + $1.localID("minutes") }) <= 720 else { throw deny("每天最多记录 12 小时") }
        }
        if old.localID("minutes") == minutes, old.localText("note") == note {
            if remove { return true }
            return old
        }
        let version = remove ? Int64(r.query["version"] ?? "") : r.body.localID("version")
        guard version == old.localID("version") else { throw deny("练习记录已更新，请刷新后再保存") }
        var updated = old
        if old.localID() == 0 { updated["id"] = nextID() }
        updated["minutes"] = minutes
        updated["note"] = note
        updated["version"] = old.localID("version") + 1
        updated["updatedAt"] = iso()
        state["studyRecords:\(who)"] = [updated] + records.filter { $0.localID() != old.localID() }
        if remove { return true }
        return updated
    }
}

// MARK: - Guides, priorities and personal plans
extension TrialCampus {
    private var studyAccess: (school: Bool, major: Bool) {
        let grants = access(who)
        let permissions = grants["capabilities"] as? [TrialRow] ?? []
        let grant = permissions.first { $0.localText("capability") == "guide.manage" }
        let scopes = grant?["scopes"] as? [String] ?? []
        let user = person(who)
        let school = scopes.contains("PLATFORM") || scopes.contains("SCHOOL:\(user.localID("schoolId"))")
        return (school, school || scopes.contains("MAJOR:\(user.localID("majorId"))"))
    }

    private func checkGuideSchool(_ form: TrialRow) throws {
        let school = person(who).localID("schoolId")
        guard school > 0, form["expectedSchoolId"] == nil || form.localID("expectedSchoolId") == school else {
            throw deny("学校已切换，请重新确认投稿范围")
        }
    }

    private func studyRuleVisible(_ rule: TrialRow, for user: TrialRow) -> Bool {
        guard rule.localID("schoolId") == user.localID("schoolId") else { return false }
        let scope = rule.localText("scope")
        if scope == "SCHOOL" { return true }
        guard user.localID("collegeId") > 0, rule.localID("collegeId") == user.localID("collegeId") else { return false }
        if scope == "COLLEGE" { return true }
        return scope == "MAJOR" && user.localID("majorId") > 0 && rule.localID("majorId") == user.localID("majorId")
    }

    private func relevantStudyRules(_ slug: String, user: TrialRow) -> [TrialRow] {
        // Newest version wins for each scope and cohort, including when it has expired.
        var seen = Set<String>()
        return rows("studyRules").filter { row in
            guard row.localText("topic") == slug, studyRuleVisible(row, for: user) else { return false }
            return seen.insert(row.localText("scope") + ":" + String(row.localID("entryYear"))).inserted
        }
    }

    private func activeStudyRule(_ value: TrialRow) -> TrialRow {
        var row = value
        let now = Date()
        let active = (row.studyDate("expiresAt") ?? .distantPast) > now &&
            (row.studyDate("deadlineAt") ?? .distantFuture) > now
        row["active"] = active
        if !active {
            row["priority"] = "NORMAL"
            row["eligibility"] = "CHECK"
        }
        return row
    }

    private func trialRule(_ slug: String, user: TrialRow) -> TrialRow? {
        func score(_ item: TrialRow) -> Int {
            let area = ["SCHOOL", "COLLEGE", "MAJOR"].firstIndex(of: item.localText("scope")) ?? 0
            return area * 2 + (item.localID("entryYear") > 0 ? 1 : 0)
        }
        let year = user.localID("entryYear")
        let list = relevantStudyRules(slug, user: user).filter { $0.localID("entryYear") == 0 || $0.localID("entryYear") == year }
        return list.max(by: { score($0) < score($1) }).map(activeStudyRule)
    }

    private func guideRecommendation(_ topic: TrialRow, rule: TrialRow?, student: TrialRow, goals: Set<String>,
                                     year: Int) -> (String, String) {
        let slug = topic.localText("id")
        let major = student.localText("major")
        let reason = topic.localText("reason")
        if let rule, rule.localFlag("active") {
            if rule.localText("eligibility") == "INELIGIBLE" { return ("LOW", "当前校内资料显示本期不适用，请核对原文。") }
            if ["LOW", "HIGH"].contains(rule.localText("priority")) {
                return (rule.localText("priority"), "这条本校通知适用于你的范围，请先看原文和办理时间。")
            }
        }
        if year > 0 && (year < Int(topic.localID("startYear")) || year > Int(topic.localID("endYear"))) {
            return ("LOW", "可以先了解流程，按自己的进度安排时间。")
        }
        if major.isComputingProgram {
            if slug == "coding" { return ("HIGH", "从专业课里选一个实际问题，先做出能运行的作品。") }
            if slug == "technical" && year >= 2 { return ("HIGH", "用一个小项目验证数据结构课里学到的方法。") }
            if slug == "ncre" { return ("LOW", "先看培养方案有没有硬性要求，再比较考证和做项目的收益。") }
        }
        if major.isTeachingProgram && ["teacher", "mandarin"].contains(slug) {
            return ("HIGH", "你的专业涉及师范培养，可以先核对任教与认定条件。")
        }
        let related = Set(topic.localText("goals").split(separator: " ").map(String.init))
        if !related.isDisjoint(with: goals) || slug == "curriculum" || (year == 4 && slug == "graduation") ||
            (goals.contains("EXPLORE") && slug == "resources") { return ("HIGH", reason) }
        return ("NORMAL", reason)
    }

    private func trialPathways(_ topics: [TrialRow]) -> TrialRow {
        let student = person(who)
        let goal = state["studyGoal:\(who)"] as? String ?? "EXPLORE"
        let goals = Set(goal.split(separator: ",").map(String.init))
        let year = trialCurrentTerm.year
        let roles = studyAccess
        let watches = rows("studyWatches").filter {
            $0.localID("owner") == who && $0.localID("schoolId") == student.localID("schoolId")
        }
        let prepared = topics.map { item -> TrialRow in
            var topic = item
            let slug = item.localText("id")
            let rule = trialRule(slug, user: student)
            topic["rule"] = rule
            let ranking = guideRecommendation(item, rule: rule, student: student, goals: goals, year: year ?? 0)
            topic["priority"] = ranking.0
            topic["reason"] = ranking.1
            if var plan = state["studyPlan:\(who):\(slug)"] as? TrialRow {
                plan["sourceChanged"] = plan.localID("ruleId") != (rule?.localID() ?? 0) || rule?.localFlag("active") == false
                let source = plan.localID("storyId")
                if source > 0 {
                    if let post = studySource(source, topic: slug) {
                        plan["storyTitle"] = post["title"]
                        plan["storyState"] = plan.localText("storyStamp") == storyStamp(post) ? "ACTIVE" : "UPDATED"
                    } else {
                        plan["storyId"] = nil
                        plan["storyState"] = "UNAVAILABLE"
                    }
                }
                plan["storyStamp"] = nil
                topic["plan"] = plan
            }
            if let watch = watches.first(where: { $0.localText("topic") == slug }) {
                let fresh = rule?.localFlag("active") == true && rule?.localID() == watch.localID("ruleId")
                var rendered: TrialRow = ["unread": fresh && watch.localFlag("unread")]
                if fresh { rendered["lastNoticeAt"] = watch["lastNoticeAt"] }
                topic["watch"] = rendered
            }
            return topic
        }
        var result: TrialRow = ["school": student.localText("school"), "goal": goal, "topics": prepared,
                                "editor": roles.school, "majorEditor": roles.major, "watchAvailable": true]
        for key in ["entryYear", "major", "college"] { result[key] = student[key] }
        result["studyYear"] = year
        return result
    }

    private func studySource(_ id: Int64, topic: String) -> TrialRow? {
        let school = person(who).localID("schoolId")
        guard rows("studyStories").contains(where: {
            $0.localID() == id && $0.localText("topic") == topic && $0.localText("kind") == "EXPERIENCE" &&
                $0.localID("schoolId") == school
        }), let post = visiblePost(id), post.localText("status") == "published", !post.localFlag("expired") else { return nil }
        return post
    }

    // A stable content-change marker avoids storing a second copy of someone else's private text.
    private func storyStamp(_ post: TrialRow) -> String {
        let text = post.localText("title") + "\u{0}" + post.localText("content")
        return String(text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 })
    }

    private func updateTrialPlan(_ topic: TrialRow, body: TrialRow) throws {
        let slug = topic.localText("id")
        let key = "studyPlan:\(who):\(slug)"
        let action = body.localText("action")
        let rule = trialRule(slug, user: person(who))
        var plan = state[key] as? TrialRow ?? ["version": 0, "favorite": false, "state": "NONE"]
        try checkStudyVersion(body, plan)
        let done = plan.localText("state") == "DONE"
        if done && ["PLAN", "SKIP", "CLEAR"].contains(action) { throw deny("请先撤回完成记录") }
        switch action {
        case "SAVE", "UNSAVE": plan["favorite"] = action == "SAVE"
        case "PLAN":
            let reminder = body.studyDate("remindAt")
            let now = Date()
            if body["remindAt"] != nil {
                guard let reminder, reminder > now, reminder <= (StudyClock.calendar.date(byAdding: .year, value: 5, to: now) ?? now)
                else { throw deny("请把提醒设在未来五年内") }
            }
            let source = body.localID("storyId")
            if source > 0 {
                guard let post = studySource(source, topic: slug) else { throw deny("这篇经验已不可见，请重新选择") }
                plan["storyId"] = source
                plan["storyStamp"] = storyStamp(post)
            } else {
                plan["storyId"] = nil
                plan["storyStamp"] = nil
            }
            let note = body.studyTrim("stepNote")
            plan["stepNote"] = note.isEmpty ? (topic["steps"] as? [String])?.first : note
            plan["state"] = "PLANNED"
            plan["remindAt"] = reminder.map(ActivityTime.iso)
            plan["remindedAt"] = nil
        case "DONE":
            plan["state"] = "DONE"
            if !done { plan["completedAt"] = iso() }
            plan["remindAt"] = nil
        case "UNDO":
            guard done else { throw deny("请刷新计划后再撤回") }
            plan["state"] = "PLANNED"
            plan["completedAt"] = nil
        case "CLEAR", "SKIP":
            plan["state"] = action == "CLEAR" ? "NONE" : "SKIPPED"
            for field in ["stepNote", "remindAt", "remindedAt", "storyId", "storyStamp"] { plan[field] = nil }
        default: throw deny("请重新选择计划操作")
        }
        if plan.localID("version") == 0 || ["PLAN", "DONE"].contains(action) { plan["ruleId"] = rule?.localID() ?? 0 }
        plan["version"] = plan.localID("version") + 1
        state[key] = plan
    }

    private func changeTrialWatch(_ r: TrialRequest, topic: String) throws {
        let student = person(who)
        let requested = r.body.localID("ruleId")
        let school = student.localID("schoolId")
        var list = rows("studyWatches")
        let existing = list.firstIndex {
            $0.localText("topic") == topic && $0.localID("owner") == who && $0.localID("schoolId") == school
        }
        if r.method == "PUT" {
            guard r.body["enabled"] != nil else { throw deny("请选择是否关注") }
            if !r.body.localFlag("enabled") {
                if let existing { list.remove(at: existing) }
            } else {
                guard requested == (trialRule(topic, user: student)?.localID() ?? 0) else { throw deny("本校资料已更新，请先刷新") }
                if existing == nil {
                    list.append(["owner": who, "schoolId": school, "topic": topic, "ruleId": requested, "unread": false])
                }
            }
        } else if let existing, requested > 0, list[existing].localID("ruleId") == requested {
            list[existing]["unread"] = false
        }
        state["studyWatches"] = list
    }
}

// MARK: - Student questions, shared experiences and school editing
extension TrialCampus {
    private func storyView(_ record: TrialRow) -> TrialRow? {
        let viewer = person(who)
        guard record.localID("schoolId") == viewer.localID("schoolId"), let post = visiblePost(record.localID()),
              post.localText("status") == "published" else { return nil }
        let same = viewer.localID("majorId") > 0 && record.localID("majorId") == viewer.localID("majorId")
        var result = record.filter { ["id", "kind", "topic", "happened", "studyYear"].contains($0.key) }
        result["post"] = post
        result["sameMajor"] = same
        if let date = StudyClock.date(record.localText("happened")) {
            let spring = (2...8).contains(StudyClock.calendar.component(.month, from: date))
            let year = Int(record.localID("studyYear"))
            if (1...4).contains(year) {
                result["termLabel"] = ["", "大一", "大二", "大三", "大四"][year] + (spring ? "下学期" : "上学期")
            }
        }
        return result
    }

    private func trialStories(_ r: TrialRequest, topic: TrialRow?) throws -> TrialRow? {
        if r.method == "POST", let topic { return try publishTrialStory(r.body, topic: topic) }
        guard r.method == "GET" else { return nil }
        let slug = r.parts[1]
        let same = r.query["sameMajor"] == "true"
        if same && person(who).localID("majorId") == 0 { throw deny("请先选择专业") }
        let year = Int64(r.query["year"] ?? "0") ?? 0
        guard r.query["year"] == nil || (1...4).contains(year),
              let mode = StorySelection(rawValue: r.query["mode"] ?? "all") else { throw deny("请重新选择筛选条件") }
        let stories = rows("studyStories").sorted { a, b in
            if a.localText("happened") == b.localText("happened") { return a.localID() > b.localID() }
            return a.localText("happened") > b.localText("happened")
        }
        let selected = stories.compactMap { record -> TrialRow? in
            guard slug == "all" || slug == record.localText("topic"),
                  year == 0 || year == record.localID("studyYear"), let item = storyView(record),
                  !same || item.localFlag("sameMajor"), let post = item["post"] as? TrialRow else { return nil }
            let question = record.localText("kind") == "QUESTION"
            let status = (post["wall"] as? TrialRow)?.localText("state")
            switch mode {
            case .all: return item
            case .mine: return record.localID("owner") == who ? item : nil
            case .experience: return !question ? item : nil
            case .questions: return question ? item : nil
            case .open: return question && status == "OPEN" ? item : nil
            case .solved: return question && status == "SOLVED" ? item : nil
            case .saved: return post.localFlag("favorited") ? item : nil
            }
        }
        return page(selected, r)
    }

    private func publishTrialStory(_ form: TrialRow, topic: TrialRow) throws -> TrialRow {
        try checkGuideSchool(form)
        let slug = topic.localText("id")
        let title = form.studyTrim("title"), text = form.studyTrim("content")
        let kind = form.localText("kind")
        let question = kind == "QUESTION"
        let year = form.localID("studyYear")
        let request = form.localText("requestKey")
        let today = StudyClock.day(Date())
        let month = String((question ? today : form.localText("happened")).prefix(7)) + "-01"
        guard !request.isEmpty, ["QUESTION", "EXPERIENCE"].contains(kind), (1...4).contains(year),
              (1...100).contains(title.utf16.count), (1...4000).contains(text.utf16.count),
              StudyClock.date(month) != nil, month >= "1980-01-01", month <= today else {
            throw deny("请核对标题、正文、年级和经历月份")
        }
        let signature = storyStamp(["title": title, "content": text])
        let records = rows("studyStories")
        if let previous = records.first(where: { $0.localID("owner") == who && $0.localText("requestKey") == request }) {
            guard previous.localText("stamp") == signature, previous.localText("kind") == kind,
                  previous.localText("topic") == slug, previous.localID("studyYear") == year,
                  question || previous.localText("happened") == month, let view = storyView(previous) else {
                throw deny("这次投稿已经处理，请返回列表核对")
            }
            return view
        }
        var payload: TrialRow = ["title": title, "content": text, "board": "school", "guide": slug,
                                 "guideTitle": topic.localText("title"), "tags": [question ? "求助" : "日常"]]
        if question { payload["wall"] = ["kind": "QUESTION"] }
        let post = try trialPublish(payload, actor: who)
        let student = person(who)
        let record: TrialRow = ["id": post.localID(), "owner": who, "topic": slug, "kind": kind,
                                "majorId": student.localID("majorId"), "schoolId": student.localID("schoolId"),
                                "studyYear": year, "happened": month, "requestKey": request, "stamp": signature]
        state["studyStories"] = [record] + records
        guard let view = storyView(record) else { throw deny("投稿未成功，请重新核对可见范围") }
        return view
    }

    private func suggestTrialCorrection(_ topic: TrialRow, body: TrialRow) throws -> Bool {
        try checkGuideSchool(body)
        let student = person(who)
        let slug = topic.localText("id")
        let text = body.studyTrim("detail")
        guard !text.isEmpty else { throw deny("请说明需要修订的地方") }
        let rule = trialRule(slug, user: student)
        guard (rule?.localID() ?? 0) == body.localID("ruleId") else { throw deny("校内资料已修改，请刷新后再反馈") }
        let issues = rows("studyIssues")
        guard !issues.contains(where: {
            $0.localID("owner") == who && $0.localText("topic") == slug &&
                $0.localID("schoolId") == student.localID("schoolId") && $0["resolvedAt"] == nil
        }) else { throw deny("这个问题已提交，请等待处理") }
        var issue: TrialRow = ["id": nextID(), "owner": who, "topic": slug, "schoolId": student.localID("schoolId"),
                               "guideVersion": topic.localID("version"), "sentAt": iso(), "detail": text]
        issue["ruleId"] = rule?.localID()
        state["studyIssues"] = [issue] + issues
        return true
    }

    private func trialGuideIssues(_ r: TrialRequest) throws -> Any? {
        let school = person(who).localID("schoolId")
        let issues = rows("studyIssues").filter {
            $0.localID("schoolId") == school && $0.localID("owner") != who && $0["resolvedAt"] == nil
        }
        if r.method == "GET", r.parts.count == 3 {
            // Unlike the other guide APIs, this cursor is a numeric issue ID.
            let cursor = Int64(r.query["cursor"] ?? "") ?? Int64.max
            let filtered = issues.filter { $0.localID() < cursor }
            let selected = Array(filtered.prefix(20))
            var output: TrialRow = ["items": selected]
            if selected.count < filtered.count { output["nextCursor"] = selected.last?.localID() }
            return output
        }
        guard r.method == "POST", r.parts.count == 5, r.parts[4] == "resolve" else { return nil }
        let note = r.body.studyTrim("resolution")
        guard !note.isEmpty, let id = Int64(r.parts[3]), let issue = issues.first(where: { $0.localID() == id }) else {
            throw deny("请填写回复，或刷新后重新选择待处理的反馈")
        }
        let time = iso()
        change("studyIssues", id: id) { value in
            value["resolution"] = note
            value["resolvedAt"] = time
        }
        notify(issue.localID("owner"), title: "指南纠错已有回复", text: note)
        return true
    }

    private func trialDemand(schoolScope: Bool) -> [TrialRow] {
        let editor = person(who)
        var followers = [String: Set<Int64>]()
        for watch in rows("studyWatches") where watch.localID("schoolId") == editor.localID("schoolId") {
            let student = person(watch.localID("owner"))
            guard student.localID("schoolId") == editor.localID("schoolId"),
                  schoolScope || (editor.localID("majorId") > 0 && student.localID("majorId") == editor.localID("majorId")) else { continue }
            followers[watch.localText("topic"), default: []].insert(student.localID())
        }
        return followers.keys.sorted().compactMap { slug -> TrialRow? in
            let count = followers[slug]?.count ?? 0
            guard let threshold = [100, 50, 20, 10, 5].first(where: { count >= $0 }) else { return nil }
            return ["topic": slug, "scope": schoolScope ? "SCHOOL" : "MAJOR", "minimum": threshold]
        }
    }

    private func editTrialGuides(_ r: TrialRequest, topics: [TrialRow]) throws -> Any? {
        guard r.parts.count >= 3 else { return nil }
        let roles = studyAccess
        if r.parts[2] == "corrections" {
            guard roles.school else { throw deny("需要校级指南编辑权限") }
            return try trialGuideIssues(r)
        }
        guard roles.major else { throw deny("当前身份没有指南编辑权限") }
        if r.path == "admin/pathways/demand", r.method == "GET" { return trialDemand(schoolScope: roles.school) }
        guard r.parts.count == 4, r.parts[3] == "rules" else { return nil }
        let slug = r.parts[2]
        guard let topic = topics.first(where: { $0.localText("id") == slug }) else { throw deny("未找到这篇指南") }
        let editor = person(who)
        let previous = relevantStudyRules(slug, user: editor).filter { roles.school || $0.localText("scope") == "MAJOR" }
        if r.method == "GET" { return previous.map(activeStudyRule) }
        guard r.method == "POST" else { return nil }
        let body = r.body
        let scope = body.localText("scope")
        let year = body.localID("entryYear")
        let now = Date()
        let current = Int64(StudyClock.calendar.component(.year, from: now))
        guard ["SCHOOL", "COLLEGE", "MAJOR"].contains(scope), roles.school || scope == "MAJOR",
              scope == "SCHOOL" || editor.localID("collegeId") > 0, scope != "MAJOR" || editor.localID("majorId") > 0,
              year == 0 || ((current - 10)...(current + 1)).contains(year) else { throw deny("请核对授权范围和入学年份") }
        guard ["HIGH", "NORMAL", "LOW"].contains(body.localText("priority")),
              ["ELIGIBLE", "INELIGIBLE", "CHECK"].contains(body.localText("eligibility")),
              (1...100).contains(body.studyTrim("sourceName").count), (1...1200).contains(body.studyTrim("excerpt").count),
              body.studyTrim("sourceUrl").count <= 512, BulletinDraft.source(body.studyTrim("sourceUrl")) != nil,
              (body.studyDate("expiresAt") ?? .distantPast) > now,
              body["deadlineAt"] == nil || (body.studyDate("deadlineAt") ?? .distantPast) > now else {
            throw deny("请核对资格、优先级、原文链接和复核日期")
        }
        let old = previous.first { $0.localText("scope") == scope && $0.localID("entryYear") == year } ?? [:]
        try checkStudyVersion(body, old)
        var updated = body.filter {
            ["scope", "eligibility", "priority", "entryYear", "deadlineAt", "expiresAt"].contains($0.key)
        }
        for key in ["sourceName", "sourceUrl", "excerpt"] { updated[key] = body.studyTrim(key) }
        updated["id"] = nextID()
        updated["version"] = old.localID("version") + 1
        updated["topic"] = slug
        updated["reviewedAt"] = iso()
        for key in ["schoolId", "collegeId", "majorId"] { updated[key] = editor[key] }
        state["studyRules"] = [updated] + rows("studyRules")
        var watches = rows("studyWatches")
        for index in watches.indices where watches[index].localText("topic") == slug {
            let owner = watches[index].localID("owner")
            guard watches[index].localID("schoolId") == editor.localID("schoolId"),
                  trialRule(slug, user: person(owner))?.localID() == updated.localID() else { continue }
            watches[index]["unread"] = true
            watches[index]["ruleId"] = updated.localID()
            watches[index]["lastNoticeAt"] = updated["reviewedAt"]
            notify(owner, title: "本校资料更新 · " + topic.localText("title"), text: "你关注的指南有了新的校内依据，请核对适用范围和时间。")
        }
        state["studyWatches"] = watches
        return activeStudyRule(updated)
    }
}
