// Local-only counterpart of ExperienceGrowth, ExperienceTerms and ExperiencePins.
// The personal build injects this file into UniPOCore. It never calls a network client.
import Foundation

private enum TrialMilestones {
    private static func stage(_ id: Int, _ code: String, _ title: String, _ subtitle: String, _ order: Int,
                              _ boss: Bool, _ tasks: [TrialRow]) -> TrialRow {
        ["id": id, "code": code, "title": title, "subtitle": subtitle, "order": order, "boss": boss, "tasks": tasks]
    }

    private static func task(_ id: Int, _ title: String, _ description: String, _ xp: Int, _ due: String,
                             _ steps: [String], _ badge: String = "") -> TrialRow {
        ["id": id, "title": title, "description": description, "xp": xp, "dueHint": due, "steps": steps,
         "badgeCode": badge, "sourceType": "PLATFORM", "sourceName": "UniPO 编辑部整理", "version": 1]
    }

    private static func badge(_ code: String, _ title: String, _ description: String,
                              _ rarity: String, _ icon: String) -> TrialRow {
        ["code": code, "title": title, "description": description, "rarity": rarity, "icon": icon]
    }

    // Shared wording and stable task identifiers from Android's assets/guides.json.
    static func stages() -> [TrialRow] {
        [
            stage(1, "freshman-1", "大一上", "适应与探索", 1, false, [
                task(1, "完成报到", "带齐材料，找到自己的学院报到处。", 20, "入学报到当天",
                     ["查看录取通知书里的报到须知，准备好身份证、通知书和照片", "确认自己学院的报到地点与时间", "按须知完成缴费或绿色通道手续", "领取宿舍钥匙并入住"], "freshman-start"),
                task(2, "激活校园卡", "食堂、图书馆、门禁都靠它。", 15, "开学第 1 周",
                     ["按学校通知领取校园卡", "在官方渠道完成激活和首次充值", "试刷一次食堂、图书馆或门禁", "挂失方式记下来，丢卡第一时间处理"]),
                task(3, "确认本学期选课", "退改选截止前核对课表。", 20, "退改选截止前",
                     ["登录教务系统查看已选课程", "对照培养方案确认必修课没有漏选", "需要调整的在退改选时间窗内完成", "截图保存最终课表"]),
                task(4, "四级报名", "错过报名只能等下一次。", 30, "以学校教务通知的报名时间为准",
                     ["关注教务处或学院发布的报名通知", "确认报名资格和缴费方式", "在报名系统完成报名并缴费", "核对报名状态是否为「已缴费」"], "cet4-signup"),
            ]),
            stage(2, "freshman-2", "大一下", "四级 · 社团 · 转专业", 2, false, [
                task(5, "参加一次社团面试", "至少去一个感兴趣的组织看看。", 25, "社团招新期间（通常在开学后 2 至 4 周）",
                     ["看一遍社团招新信息，挑一到三个感兴趣的", "按要求报名或提交材料", "准时参加面试", "记录结果和下一步安排"], "club-interview"),
                task(6, "写一份期末复习计划", "把课程按难度排一遍。", 20, "期末考试前 4 周",
                     ["列出本学期所有考试科目和考试时间", "按难度和学分排优先级", "给每门课分配复习时间段", "每周回顾一次进度"]),
                task(7, "了解转专业政策", "看清门槛和时间窗。", 20, "以学校转专业通知为准",
                     ["查找学校当年的转专业实施办法", "确认目标专业的成绩和名额要求", "记下申请时间窗和所需材料", "需要的话找辅导员或学长学姐了解经验"]),
            ]),
            stage(3, "sophomore", "大二", "竞赛 · 实验室", 3, false, [
                task(8, "参加一次竞赛或实验室", "先报名，再谈结果。", 30, "大二学年内",
                     ["了解学院常见的竞赛和开放实验室", "选一个方向，找到报名入口或联系老师", "完成报名或进组", "记录参与内容，后面写进简历"]),
                task(9, "整理一份简历初稿", "把课程、项目、社团写进去。", 30, "大二下学期前",
                     ["选一个简洁的简历模板", "写清教育经历和主修课程", "补上项目、竞赛、社团和实践经历", "请老师或学长学姐帮忙看一遍"]),
            ]),
            stage(4, "junior", "大三", "实习 · 交换", 4, false, [
                task(10, "完成一次实习投递", "投出去比完美更重要。", 40, "大三学年内",
                     ["确定想去的行业和岗位类型", "根据岗位要求调整简历", "通过校招、招聘平台或内推投递", "记录投递进度，按时准备笔试和面试"]),
                task(11, "确定毕业方向", "求职 / 考研 / 考公，选一个主攻。", 30, "大三下学期前",
                     ["分别了解求职、考研和考公的时间线", "结合成绩、兴趣和家庭情况做比较", "和老师或已经上岸的学长学姐聊一次", "定下主攻方向和备选方案"]),
            ]),
            stage(5, "senior", "大四", "求职 / 考研 / 考公", 5, true, [
                task(12, "拿到一个 Offer 或录取", "最终 Boss 通关。", 100, "毕业前",
                     ["按主攻方向推进投递、复试或考试", "关注录用或录取结果", "确认签约、录取或报到手续", "记得把好消息分享给同学"], "final-boss"),
            ]),
        ]
    }

    static func badges() -> [TrialRow] {
        [
            badge("freshman-start", "初来乍到", "完成报到", "COMMON", "sparkles"),
            badge("cet4-signup", "四级报名", "完成四级报名", "RARE", "checkmark.seal.fill"),
            badge("club-interview", "社团面试", "参加一次社团面试", "RARE", "person.3.fill"),
            badge("library-regular", "图书馆常客", "连续自习 7 天（运营发放）", "EPIC", "books.vertical.fill"),
            badge("volunteer-2026", "2026 迎新志愿者", "参与 2026 迎新（限定）", "LIMITED", "heart.fill"),
            badge("final-boss", "毕业通关", "拿到 Offer 或录取", "LEGENDARY", "crown.fill"),
            badge("activity-1", "第一次到场", "参加 1 场校园活动", "COMMON", "figure.walk"),
            badge("activity-5", "活动常客", "累计参加 5 场校园活动", "RARE", "flag.checkered"),
            badge("activity-15", "校园活跃分子", "累计参加 15 场校园活动", "EPIC", "star.circle.fill"),
        ]
    }
}

/// Semester boundaries and study logs use the campus clock even when the phone travels.
struct TrialSemester {
    let start: Date
    let next: Date
    let index: Int?
    var key: String { StudyClock.day(start) }

    init(_ date: Date, entryYear: Int64) {
        let calendar = StudyClock.calendar
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let spring = (2...8).contains(month)
        let schoolYear = month < 9 ? year - 1 : year
        let components = DateComponents(year: spring ? year : schoolYear, month: spring ? 2 : 9, day: 1)
        let first = calendar.date(from: components) ?? calendar.startOfDay(for: date)
        start = first
        next = calendar.date(byAdding: .month, value: spring ? 7 : 5, to: first) ?? first
        index = (1950...2200).contains(entryYear) ? (schoolYear - Int(entryYear)) * 2 + (spring ? 1 : 0) : nil
    }

    var year: Int? {
        guard let index, (0...7).contains(index) else { return nil }
        return index / 2 + 1
    }

    var order: Int? {
        guard let index, (0...7).contains(index) else { return nil }
        return index < 2 ? index + 1 : index / 2 + 2
    }

    var label: String {
        if let index, let year {
            return ["", "大一", "大二", "大三", "大四"][year] + (index % 2 == 0 ? "上学期" : "下学期")
        }
        return String(key.prefix(4)) + (key.hasSuffix("09-01") ? " 年秋季学期" : " 年春季学期")
    }

    func contains(_ raw: Any?) -> Bool {
        guard let date = ActivityTime.parse(raw as? String) else { return false }
        return date >= start && date < next
    }
}

extension TrialCampus {
    func seedStudies() {
        guard state["trialStudiesVersion"] == nil else { return }
        state["trialStudiesVersion"] = 1
        var entries = [TrialRow]()
        for user in rows("people") where user.localID() != 99 {
            let id = user.localID()
            let term = TrialSemester(Date(), entryYear: user.localID("entryYear"))
            var completed = [String: String]()
            let count = [2, 4, 5, 7, 8, 9, 10, 11][max(0, min(7, term.index ?? 0))]
            for index in 1...count {
                completed[String(index)] = iso(Double(index - count - 2) * 86_400)
            }
            state["trialChecked:\(id)"] = completed
            // Seeded profile balances already include past check-ins. Reconcile the history without paying twice.
            var balance = user.localID("coins")
            for event in trialParticipations(id).reversed() where event.localFlag("checkedIn") {
                let amount = event.localID("coinsGranted")
                guard amount > 0, amount <= balance else { continue }
                entries.append(["id": nextID(), "owner": id, "amount": amount, "balanceAfter": balance,
                                "sourceType": "ACTIVITY_CHECKIN", "sourceId": event.localID("activityId"),
                                "reason": "活动签到 · " + event.localText("title"), "createdAt": event.localText("checkedInAt")])
                balance -= amount
            }
            if balance > 0 {
                entries.append(["id": nextID(), "owner": id, "amount": balance, "balanceAfter": balance,
                                "sourceType": "WELCOME", "reason": "青岚体验校园 · 入学纪念", "createdAt": iso(-90 * 86_400)])
            }
        }
        state["trialLedger"] = entries
        let term = trialCurrentTerm
        let due = min(Date().addingTimeInterval(3 * 86_400), term.next.addingTimeInterval(-60))
        var note: TrialRow = ["id": nextID(), "owner": 1, "termStart": term.key, "completed": false,
                              "title": "找学长看一遍选课计划", "note": "带上培养方案，记下有先修要求的课程。",
                              "createdAt": iso(-3600)]
        if due > Date() { note["dueAt"] = ActivityTime.iso(due) }
        state["trialPersonal"] = [note]
        seedTrialLearning()
    }

    func studies(_ r: TrialRequest) throws -> Any? {
        switch r.parts.first {
        case "achievements": return try trialAchievements(r)
        case "growth": return try trialGrowth(r)
        case "wallet" where r.path == "wallet/me" && r.method == "GET":
            let entries = rows("trialLedger").filter { $0.localID("owner") == who }
            var result = page(entries, r)
            let items = result.removeValue(forKey: "items")
            result["entries"] = items
            result["balance"] = person(who).localID("coins")
            result["dailyCap"] = 100
            result["earnedToday"] = trialCoinsToday(who)
            return result
        case "pathways": return try trialLearning(r)
        case "admin" where r.parts.dropFirst().first == "pathways": return try trialLearning(r)
        default: return nil
        }
    }

    var trialCurrentTerm: TrialSemester { TrialSemester(Date(), entryYear: person(who).localID("entryYear")) }

    func trialNextXP(_ level: Int64) -> Int64 {
        level >= 100 ? 0 : 548 + (max(1, level) - 1) * 56
    }

    func trialAdjustXP(_ user: Int64, amount: Int64) {
        change("people", id: user) { row in
            var level = min(100, max(1, row.localID("level")))
            var xp = row.localID("xp") + amount
            while level > 1 && xp < 0 {
                level -= 1
                xp += trialNextXP(level)
            }
            while level < 100 && xp >= trialNextXP(level) {
                xp -= trialNextXP(level)
                level += 1
            }
            row["xp"] = max(0, xp)
            row["level"] = level
        }
    }

    private func trialCoinsToday(_ user: Int64) -> Int64 {
        let today = StudyClock.day(Date())
        var total: Int64 = 0
        for item in rows("trialLedger") where item.localID("owner") == user {
            guard let date = ActivityTime.parse(item["createdAt"] as? String),
                  StudyClock.day(date) == today else { continue }
            total += item.localID("amount")
        }
        return max(0, total)
    }

    // Called once per accepted check-in or revocation in the same campus transaction.
    @discardableResult
    func trialActivityReward(_ user: Int64, event: Int64, xp: Int64, coins: Int64, reason: String) -> Int64 {
        let profile = person(user)
        guard !profile.isEmpty else { return 0 }
        if xp != 0 { trialAdjustXP(user, amount: xp) }
        let before = profile.localID("coins")
        let amount = coins > 0 ? min(coins, max(0, 100 - trialCoinsToday(user))) : max(-before, coins)
        guard amount != 0 else { return 0 }
        let entry: TrialRow = ["id": nextID(), "owner": user, "sourceId": event, "amount": amount,
                               "balanceAfter": before + amount, "reason": reason, "createdAt": iso(),
                               "sourceType": amount > 0 ? "ACTIVITY_CHECKIN" : "ACTIVITY_CHECKIN_REVOKE"]
        state["trialLedger"] = [entry] + rows("trialLedger")
        change("people", id: user) { $0["coins"] = before + amount }
        return amount
    }

    private func trialParticipations(_ user: Int64) -> [TrialRow] {
        let events = rows("trialEvents")
        let school = person(user).localID("schoolId")
        var result = [TrialRow]()
        for reg in rows("trialRegistrations") where reg.localID("userId") == user && reg.localText("status") != "CANCELLED" {
            guard let event = events.first(where: { $0.localID() == reg.localID("eventId") }),
                  event.localID("schoolId") == 0 || event.localID("schoolId") == school else { continue }
            let revoked = reg.localFlag("checkinRevoked") || !reg.localText("checkinRevokedAt").isEmpty
            let arrived = !reg.localText("checkedInAt").isEmpty && !revoked
            let cancelled = event.localFlag("cancelled") || event.localText("status") == "CANCELLED"
            var item: TrialRow = ["id": event.localID(), "activityId": event.localID(), "title": event.localText("title"),
                                  "category": event.localText("category"), "location": event.localText("location"),
                                  "startsAt": event.localText("startsAt"), "endsAt": event.localText("endsAt"),
                                  "activityStatus": cancelled ? "CANCELLED" : "PUBLISHED",
                                  "registrationStatus": reg.localText("status"), "checkedIn": arrived,
                                  "checkinRevoked": revoked, "xpGranted": arrived ? reg.localID("rewardXpGranted") : 0,
                                  "coinsGranted": arrived ? reg.localID("rewardCoinsGranted") : 0]
            let name = event.localText("organizerName")
            item["organizerName"] = name.isEmpty ? person(event.localID("organizerId")).localText("nickname") : name
            if arrived { item["checkedInAt"] = reg["checkedInAt"] }
            result.append(item)
        }
        return result.sorted { $0.localText("startsAt") < $1.localText("startsAt") }
    }

    func trialPublicGrowth(_ user: Int64) -> TrialRow {
        let profile = person(user)
        let levelVisible = user == who || (profile["showLevel"] as? Bool) != false
        let activities = trialParticipations(user).filter { $0.localFlag("checkedIn") }
        let achievements = trialScores(user, activities: activities)
        let earned = (achievements["badges"] as? [TrialRow] ?? []).filter { $0.localFlag("earned") }
        let recent = activities.reversed().prefix(6).map { row in
            row.filter { ["id", "title", "category", "startsAt"].contains($0.key) }
        }
        var publicView: TrialRow = ["level": levelVisible ? profile.localID("level") : 0,
                                    "xp": levelVisible ? profile.localID("xp") : 0,
                                    "attendedCount": activities.count, "recentActivities": recent, "badges": earned]
        if levelVisible { publicView["levelTitle"] = profile["levelTitle"] }
        if user == who || profile.localFlag("showGrade") { publicView["termLabel"] = achievements["termLabel"] }
        publicView["title"] = achievements["title"]
        return publicView
    }

    private func trialScores(_ user: Int64, activities: [TrialRow]) -> TrialRow {
        let profile = person(user)
        let term = TrialSemester(Date(), entryYear: profile.localID("entryYear"))
        let stamps = state["trialChecked:\(user)"] as? [String: String] ?? [:]
        let attended = activities.compactMap { $0.localFlag("checkedIn") ? $0["checkedInAt"] as? String : nil }.sorted()
        let template = TrialMilestones.stages()
        let allTasks = template.flatMap { $0["tasks"] as? [TrialRow] ?? [] }
        let badges = TrialMilestones.badges().map { badge -> TrialRow in
            var row = badge
            let code = row.localText("code")
            var date: String?
            if code.hasPrefix("activity-"), let threshold = Int(code.dropFirst(9)), threshold > 0, attended.count >= threshold {
                date = attended[threshold - 1]
            } else if let task = allTasks.first(where: { $0.localText("badgeCode") == code }) {
                date = stamps[String(task.localID())]
            }
            row["earned"] = date != nil
            row["earnedAt"] = date
            return row
        }
        var stages = [TrialRow](), done = 0
        for var stage in template {
            let tasks = (stage["tasks"] as? [TrialRow] ?? []).map { task -> TrialRow in
                var row = task
                let stamp = stamps[String(task.localID())]
                row["stageCode"] = stage["code"]
                row["stageTitle"] = stage["title"]
                row["completed"] = stamp != nil
                row["completedAt"] = stamp
                if stamp != nil { row["completedVersion"] = task["version"] }
                row["updatedSinceCompletion"] = false
                row["badge"] = badges.first { $0.localText("code") == task.localText("badgeCode") }
                return row
            }
            let count = tasks.filter { $0.localFlag("completed") }.count
            done += count
            stage["tasks"] = tasks
            stage["completedCount"] = count
            stage["totalCount"] = tasks.count
            stages.append(stage)
        }
        let current = stages.first { Int($0.localID("order")) == term.order }
            ?? stages.first { $0.localID("completedCount") < $0.localID("totalCount") } ?? stages.last
        var result: TrialRow = ["level": profile.localID("level"), "xp": profile.localID("xp"), "completedTasks": done,
                                "totalTasks": allTasks.count, "stages": stages, "badges": badges,
                                "stageBasis": term.index == nil ? "PROGRESS" : "CALENDAR"]
        result["currentStageCode"] = current?["code"]
        result["entryYear"] = profile["entryYear"]
        if term.index != nil { result["termLabel"] = term.label }
        result["nextTask"] = (current?["tasks"] as? [TrialRow])?.first { !$0.localFlag("completed") }
        result["title"] = badges.first { $0.localFlag("earned") && $0.localText("code") == profile.localText("titleCode") }
        return result
    }

    private func trialAchievements(_ r: TrialRequest) throws -> Any? {
        let activities = trialParticipations(who)
        let summary = trialScores(who, activities: activities)
        if r.path == "achievements/me", r.method == "GET" { return summary }
        if r.path == "achievements/title", r.method == "PUT" {
            let code = r.body.localText("badgeCode")
            let badges = summary["badges"] as? [TrialRow] ?? []
            let badge = badges.first { $0.localText("code") == code && $0.localFlag("earned") }
            guard code.isEmpty || badge != nil else { throw deny("先点亮这枚徽章，才能设为主页称号") }
            change("people", id: who) { row in
                row["titleCode"] = code
                row["title"] = badge
            }
            return trialScores(who, activities: activities)
        }
        guard r.parts.count >= 3, r.parts[1] == "tasks", let id = Int64(r.parts[2]) else { return nil }
        let stages = summary["stages"] as? [TrialRow] ?? []
        let tasks = stages.flatMap { $0["tasks"] as? [TrialRow] ?? [] }
        guard var task = tasks.first(where: { $0.localID() == id }) else { throw deny("没有找到这项成长任务") }
        if r.parts.count == 3, r.method == "GET" {
            let linked = rows("posts").filter { ($0["task"] as? TrialRow)?.localID() == id || $0.localID("taskId") == id }
            let posts = linked.compactMap { visiblePost($0.localID()) }.filter { $0.localText("status") == "published" }
            task["guides"] = posts.filter { !$0.localFlag("expired") }
            task["expiredGuideCount"] = posts.filter { $0.localFlag("expired") }.count
            return task
        }
        guard r.parts.count == 4, r.parts[3] == "complete", ["POST", "DELETE"].contains(r.method) else { return nil }
        let complete = r.method == "POST"
        guard complete != task.localFlag("completed") else { return summary }
        let key = "trialChecked:\(who)"
        var stamps = state[key] as? [String: String] ?? [:]
        stamps[String(id)] = complete ? iso() : nil
        state[key] = stamps
        trialAdjustXP(who, amount: complete ? task.localID("xp") : -task.localID("xp"))
        let updated = trialScores(who, activities: activities)
        if let old = summary["title"] as? TrialRow, updated["title"] == nil, !old.isEmpty {
            change("people", id: who) { row in row["titleCode"] = nil; row["title"] = nil }
        }
        return updated
    }

    private func trialPersonalTask(_ r: TrialRequest) throws -> TrialRow? {
        let current = trialCurrentTerm
        var list = rows("trialPersonal")
        if r.parts.count == 2, r.method == "POST" {
            let start = r.body["termStart"] as? String ?? current.key
            guard start == current.key || start == StudyClock.day(current.next) else { throw deny("只能为本学期和下学期添加任务") }
            var task: TrialRow = ["id": nextID(), "owner": who, "termStart": start, "completed": false, "createdAt": iso()]
            try fillTrialTask(&task, body: r.body)
            state["trialPersonal"] = [task] + list
            return task
        }
        guard r.parts.count >= 3, let id = Int64(r.parts[2]) else { return nil }
        guard let i = list.firstIndex(where: { $0.localID() == id && $0.localID("owner") == who }) else {
            throw deny("这项任务已删除或不属于当前账号")
        }
        var task = list[i]
        if r.parts.count == 4, r.parts[3] == "complete", ["POST", "DELETE"].contains(r.method) {
            let value = r.method == "POST"
            if task.localFlag("completed") != value {
                task["completed"] = value
                task["completedAt"] = value ? iso() : nil
            }
        } else if r.parts.count == 3, r.method == "PUT" {
            try fillTrialTask(&task, body: r.body)
        } else if r.parts.count == 3, r.method == "DELETE" {
            list.remove(at: i)
            state["trialPersonal"] = list
            return task
        } else { return nil }
        list[i] = task
        state["trialPersonal"] = list
        return task
    }

    private func fillTrialTask(_ task: inout TrialRow, body: TrialRow) throws {
        let due = ActivityTime.parse(body["dueAt"] as? String)
        let input = PersonalTaskInput(title: body.localText("title"), note: body.localText("note"), dueAt: due)
        guard input.isValid, body["dueAt"] == nil || due != nil else { throw deny("请核对任务标题、备注和日期") }
        let fields = input.body
        for key in ["title", "note", "dueAt"] { task[key] = fields[key] }
    }

    private func trialGrowth(_ r: TrialRequest) throws -> Any? {
        if r.parts.dropFirst().first == "tasks" { return try trialPersonalTask(r) }
        guard r.method == "GET", ["growth/term-plan", "growth/archive"].contains(r.path) else { return nil }
        let actual = trialCurrentTerm
        let year = person(who).localID("entryYear")
        let items = rows("trialPersonal").filter { $0.localID("owner") == who }
        let registrations = trialParticipations(who)
        let scores = trialScores(who, activities: registrations)
        let badges = (scores["badges"] as? [TrialRow] ?? []).filter { $0.localFlag("earned") }
        let stages = scores["stages"] as? [TrialRow] ?? []
        let archived = r.path == "growth/archive"
        func plan(_ term: TrialSemester) -> TrialRow {
            let stage = stages.first { Int($0.localID("order")) == term.order }
            let personal = items.filter { $0.localText("termStart") == term.key }
            let completed = personal.filter { $0.localFlag("completed") }.count
            let events = registrations.filter { term.contains($0["startsAt"]) }
            let checked = events.filter { $0.localFlag("checkedIn") }
            let points = checked.reduce(Int64(0)) { $0 + $1.localID("xpGranted") }
            let coins = checked.reduce(Int64(0)) { $0 + $1.localID("coinsGranted") }
            var data: TrialRow = ["termStart": term.key, "termLabel": term.label, "current": term.key == actual.key,
                                  "activityXp": points, "activityCoins": coins]
            if archived {
                data["activities"] = checked
                data["badges"] = badges.filter { term.contains($0["earnedAt"]) }
                let tasks = stages.flatMap { $0["tasks"] as? [TrialRow] ?? [] }
                data["officialCompleted"] = tasks.filter { term.contains($0["completedAt"]) }.count
                data["personalCompleted"] = completed
                return data
            }
            let planned = events.filter {
                $0.localFlag("checkedIn") || ($0.localText("activityStatus") == "PUBLISHED" &&
                    !["REJECTED", "DISQUALIFIED"].contains($0.localText("registrationStatus")) && !$0.localFlag("checkinRevoked"))
            }.count
            let total = Int(stage?.localID("totalCount") ?? 0) + personal.count + planned
            let done = Int(stage?.localID("completedCount") ?? 0) + completed + checked.count
            let summary: TrialRow = ["total": total, "done": done, "attended": checked.count,
                                     "activityXp": points, "activityCoins": coins]
            data["summary"] = summary
            data["activities"] = events
            data["termEnd"] = StudyClock.day(term.next.addingTimeInterval(-1))
            data["termIndex"] = term.index
            data["canAddTasks"] = term.start >= actual.start && term.start <= actual.next
            if (term.index ?? 0) > 0 || term.start > actual.start {
                data["previousTermStart"] = TrialSemester(term.start.addingTimeInterval(-1), entryYear: year).key
            }
            if term.start <= actual.start { data["nextTermStart"] = StudyClock.day(term.next) }
            data["officialStage"] = stage
            data["personalTasks"] = personal
            return data
        }
        if archived {
            var terms = [TrialRow]()
            var term = actual
            for _ in 0..<12 {
                terms.append(plan(term))
                guard (term.index ?? 0) > 0 else { break }
                term = TrialSemester(term.start.addingTimeInterval(-1), entryYear: year)
            }
            let count = registrations.filter { $0.localFlag("checkedIn") }.count
            return ["attendedTotal": count, "badgeTotal": badges.count, "terms": terms] as TrialRow
        }
        guard let key = r.query["termStart"] else { return plan(actual) }
        guard let day = StudyClock.date(key) else { throw deny("学期日期有误") }
        let term = TrialSemester(day, entryYear: year)
        guard term.key == key, day <= actual.next else { throw deny("请选择有效学期") }
        return plan(term)
    }
}

/// The data-only example is written through the same per-account shelf as a manual timetable.
/// The marker intentionally survives clearing that shelf, so the sample cannot return by surprise.
public enum TrialTimetable {
    public static func firstVisitKey(owner: Int64?, endpoint: URL) -> String? {
        guard endpoint == TrialEnvironment.localURL, let owner, owner > 0, owner != 99 else { return nil }
        return "unipo.qinglan.didOpenTimetable.\(owner)"
    }

    public static func initial(owner: Int64?, endpoint: URL, students: [TrialIdentity],
                               now: Date = Date()) throws -> CampusSchedule? {
        guard firstVisitKey(owner: owner, endpoint: endpoint) != nil,
              let student = students.first(where: { $0.id == owner }) else { return nil }
        let semester = TrialSemester(now, entryYear: 0)
        let autumn = semester.key.hasSuffix("09-01")
        let first = CampusTerm.monday(of: semester.start)
        let year = String(semester.key.prefix(4))
        let session = autumn ? "秋季学期" : "春季学期"
        let prefix = "qinglan-\(student.id)-\(semester.key)"
        var term = CampusTerm(id: prefix, name: "青岚大学 · \(year) \(session)", start: StudyClock.day(first))
        // A first visit in the vacation period still opens this week's short practice schedule.
        let practice = term.week(now) > term.length
        if practice {
            let start = term.monday(term.length + 1)
            term.start = StudyClock.day(start)
            term.name = "青岚大学 · " + (autumn ? "寒假实践" : "暑期实践")
            term.length = max(1, term.week(semester.next.addingTimeInterval(-1)))
        }
        let full = Array(1...term.length)
        let odd = full.filter { !$0.isMultiple(of: 2) }
        let even = full.filter { $0.isMultiple(of: 2) }
        let program: (String, String, String, String)
        if student.caption.contains("设计学院") {
            program = ("视觉传达设计基础", "数字摄影与图像处理", "字体设计", "工作室 206")
        } else if student.caption.contains("外国语学院") {
            program = ("综合英语精读", "英汉翻译理论与实践", "英语语音", "外语楼 203")
        } else if student.caption.contains("经济学院") {
            program = ("微观经济学", "统计学原理与数据分析", "金融学", "经管楼 408")
        } else if student.caption.contains("大三") {
            program = ("计算机网络", "计算机网络系统设计实践", "操作系统", "实验楼 305")
        } else if student.caption.contains("大二") {
            program = ("数据结构", "数据库原理与应用实践", "离散数学", "实验楼 207")
        } else {
            program = ("程序设计基础", "计算机科学与技术导论", "高等数学", "实验楼 201")
        }
        func course(_ day: Int, _ first: Int, _ name: String, _ room: String, _ teacher: String, _ color: Int,
                    _ weeks: [Int], _ note: String = "") -> CampusCourse {
            CampusCourse(id: "\(prefix)-\(day)-\(first)-\(weeks.first ?? 0)", name: name, place: room,
                         day: day, first: first, last: first + 1, color: color, weeks: weeks,
                         teacher: teacher, notes: note)
        }
        term.courses = [
            course(1, 1, "中国近现代史纲要", "明德 302", "林老师", 1, full, "课前阅读本周专题，带上课堂讨论提纲。"),
            course(1, 5, program.0, program.3, "周老师", 3, full),
            course(2, 1, program.2, "博学 206", "杨老师", 2, full),
            course(2, 3, "大学英语视听说", "文科楼 202", "叶老师", 0, full),
            course(3, 1, program.1, program.3, "陈老师", 4, full, "带上小组方案和上次练习的修改记录。"),
            course(3, 5, "大学体育", "东区球馆", "许老师", 6, full, "羽毛球课，请穿室内运动鞋。"),
            course(4, 3, program.0, program.3, "周老师", 3, odd, "单周课堂讨论。"),
            course(4, 5, "校园摄影实践", "艺术楼 108", "叶老师", 5, full),
            course(5, 1, "大学生职业发展与就业指导", "知行 301", "方老师", 7, full),
            course(5, 3, program.2, "博学 206", "杨老师", 2, full)
        ]
        if !even.isEmpty {
            term.courses.append(course(4, 3, "创新创业实践", "创客空间", "吴老师", 0, even, "双周小组展示。"))
        }
        let result = CampusSchedule(term)
        try result.validate()
        return result
    }
}
