import Foundation

private let currentRegistrations = ["REGISTERED","WAITLISTED","PENDING"]
private let eventFields = ["title","description","notice","coverUrl","location","startsAt","endsAt","signupDeadline","capacity"]
private let eventCreationFields = eventFields + [
    "audienceScope","audienceCollegeId","audienceMajorId","audienceEntryYear","category","teamId",
    "waitlistEnabled","requireApproval","rewardXp","rewardCoins","organizerName"
]

private extension Dictionary where Key == String, Value == Any {
    func tdPowers(_ power: String) -> Bool {
        tdBool("canManage") || tdList("teamPowers").contains(power)
    }
    var tdBeforeStart: Bool { ["OPEN","CLOSED"].contains(tdText("phase")) }
    var tdUpcoming: Bool { tdBeforeStart || tdText("phase") == "ONGOING" }
    var tdChecked: Bool { !tdText("checkedInAt").isEmpty }
    var tdSeat: Bool { currentRegistrations.contains(tdText("status")) }
    var tdOrder: Date { tdDate("queuedAt") ?? .distantPast }
    func tdCovers(_ event: TrialRow) -> Bool {
        switch tdText("scopeType") {
        case "SCHOOL": return tdInt("scopeId") == 1
        case "COLLEGE": return event.tdInt("audienceCollegeId") == tdInt("scopeId") && event.tdText("audienceScope") != "SCHOOL"
        case "MAJOR": return event.tdInt("audienceMajorId") == tdInt("scopeId") && event.tdText("audienceScope") == "MAJOR"
        default: return false
        }
    }
}

extension TrialCampus {
    func seedTrialEvents() {
        func event(_ id: Int64, _ delay: TimeInterval, _ title: String, _ kind: String, _ site: String,
                   _ owner: Int64, _ name: String, _ capacity: Int, _ intro: String, team: Int64? = nil) -> TrialRow {
            var event: TrialRow = [
                "id": id, "version": 1, "title": title, "category": kind, "location": site, "organizerId": owner,
                "organizerName": name, "description": intro, "startsAt": iso(delay), "endsAt": iso(delay + 7200),
                "signupDeadline": iso(delay), "createdAt": iso(min(delay - 86400, -259200)), "capacity": capacity,
                "waitlistEnabled": true, "rewardXp": owner == 4 ? 10 : 0, "rewardCoins": owner == 4 ? 3 : 0,
                "requireApproval": id == 702, "audienceScope": "SCHOOL", "audienceLabel": "全校同学",
                "notice": "请提前十分钟到场。行程有变，请及时取消报名，把席位留给其他同学。"
            ]
            event["teamId"] = team
            return event
        }
        func time(_ days: Int, _ hour: Int) -> TimeInterval {
            let calendar = ActivityTime.calendar
            let day = calendar.startOfDay(for: Date()).addingTimeInterval(Double(days * 86400))
            return day.addingTimeInterval(Double(hour * 3600 + 1800)).timeIntervalSinceNow
        }
        var events = [
            event(701, time(1,14), "一起逛逛校园摄影展", "CULTURE", "艺术楼一层展厅", 4, "校摄影社", 12,
                  "从一张日落开始，聊聊我们眼里的校园。自由看展后，几位同学会带着自己的作品讲讲照片背后的故事。"),
            event(702, time(1,18), "简历诊所 · 让项目经历说话", "LECTURE", "图书馆 302", 6, "代码研习社", 4,
                  "不确定第一次实习什么时候准备？带上最想展示的一段经历，学长学姐会分组和你一起改。\n\n请隐去姓名、联系方式和身份证明。没有完整简历也可以来。", team: 607),
            event(703, time(2,16), "落日三对三 · 操场见", "SPORTS", "东区篮球场", 3, "篮球协会", 4,
                  "现场随机分队，打到日落。带好水和运动鞋，下雨将另行通知。", team: 606),
            event(704, time(4,14), "冬日猫屋修缮计划", "VOLUNTEER", "学生活动中心", 2, "校园动物保护协会", 16,
                  "检查废旧猫屋，给保温层做加固。现场分发手套和工具，不接触或追逐小动物。", team: 605),
            event(705, time(6,19), "木吉他不插电夜场", "CULTURE", "湖畔小剧场", 7, "吉他社", 60,
                  "每人一首歌，现场也可以报名上台。想安静听歌就坐到窗边吧。", team: 608),
            event(706, time(8,14), "校园设计挑战 · 24 小时创意赛", "COMPETITION", "创客空间", 10, "设计学院学生会", 30,
                  "今年的命题来自同学们的校园生活。先在线下组队，领取任务后再开始动手。", team: 611),
            event(707, time(-12,16), "新生读书会", "CULTURE", "一楼阅览室", 4, "图书馆志愿者协会", 22,
                  "和新同学分享一本最近读到的书。"),
            event(708, 15 * 60, "开放自习 · 带上你的第一个项目", "CLASS", "学习中心 203", 4, "青岚小站", 20,
                  "同学们带着各自的问题来，现场分组结伴自习。开场前后都可以向组织者领取签到码。")
        ]
        events[5] = events[5].tdPlus(["audienceScope": "COLLEGE", "audienceCollegeId": Int64(2), "audienceLabel": "设计学院"])
        state["trialEvents"] = events
        var registrations = [TrialRow]()
        func enroll(_ event: Int64, _ users: [Int64], _ status: String = "REGISTERED") {
            for user in users {
                var record: TrialRow = [
                    "id": Int64(7101 + registrations.count), "eventId": event, "userId": user, "status": status,
                    "eligibilityVersion": 1, "queuedAt": iso(-86400 + Double(registrations.count))
                ]
                if event == 707 {
                    record["queuedAt"] = iso(-14 * 86400)
                    record["checkedInAt"] = events[6]["startsAt"]
                    record["checkinMethod"] = "QR"
                    record["rewardXpGranted"] = 10
                    record["rewardCoinsGranted"] = 3
                }
                registrations.append(record)
            }
        }
        enroll(701,[1,2,3,6,7])
        enroll(702,[2,3])
        enroll(702,[10],"PENDING")
        enroll(703,[2,5,6,7])
        enroll(704,[8,3,1])
        enroll(705,[3,6,8])
        enroll(707,[1,2,5])
        enroll(708,[1,6,8])
        state["trialRegistrations"] = registrations
    }

    private func eventRecords(_ id: Int64) -> [TrialRow] {
        rows("trialRegistrations").filter { $0.tdInt("eventId") == id }.sorted {
            if $0.tdOrder == $1.tdOrder { return $0.tdID < $1.tdID }
            return $0.tdOrder < $1.tdOrder
        }
    }

    private func eventDuty(_ id: Int64) -> TrialRow? {
        guard id > 0 else { return nil }
        return (access(who)["teams"] as? [TrialRow])?.first { $0.tdID == id }
    }

    private func organizerProfile(team: TrialRow?) -> TrialRow {
        let grants = tdGrants(who).filter { ["CLUB_LEAD","STUDENT_UNION","COLLEGE_UNION","MAJOR_REP","SCHOOL_AUTHORITY"].contains($0.tdText("role")) }
        let level: String
        let holder: TrialRow
        if let team {
            level = team.tdText("scopeType")
            let source = rows("trialTerms").first { $0.tdInt("grantId") == team.tdID }
            holder = person(source?.tdInt("account") ?? who)
        } else {
            let scopes = grants.map { $0.tdText("scopeType") }
            level = who == 4 ? "ADMIN" : ["SCHOOL","COLLEGE","MAJOR"].first(where: { scopes.contains($0) }) ?? ""
            holder = person(who)
        }
        let scopes: [String]
        switch level {
        case "ADMIN","SCHOOL": scopes = ["SCHOOL","COLLEGE","MAJOR"]
        case "COLLEGE": scopes = ["COLLEGE","MAJOR"]
        case "MAJOR": scopes = ["MAJOR"]
        default: scopes = []
        }
        let rewards = team == nil && tdCan("activity.manage")
        return ["level": level, "canPublish": !scopes.isEmpty, "allowedScopes": scopes,
                "collegeId": holder.tdInt("collegeId"), "collegeName": holder.tdText("college"),
                "majorId": holder.tdInt("majorId"), "majorName": holder.tdText("major"),
                "maxRewardXp": rewards ? 100 : 0, "maxRewardCoins": rewards ? 200 : 0]
    }

    private func displayEvent(_ event: TrialRow) -> TrialRow {
        let now = Date()
        let start = event.tdDate("startsAt") ?? .distantPast
        let end = event.tdDate("endsAt") ?? .distantPast
        let deadline = event.tdDate("signupDeadline") ?? start
        let cancelled = event.tdBool("cancelled")
        let phase: String
        if cancelled { phase = "CANCELLED" }
        else if now >= end { phase = "ENDED" }
        else if now >= start { phase = "ONGOING" }
        else { phase = now >= deadline ? "CLOSED" : "OPEN" }
        let records = eventRecords(event.tdID)
        let mine = records.first { $0.tdInt("userId") == who } ?? TrialRow()
        let registered = records.filter { $0.tdText("status") == "REGISTERED" }
        let waiting = records.filter { $0.tdText("status") == "WAITLISTED" }
        let owner = event.tdInt("organizerId")
        let viewer = person(who)
        let eligible = [("audienceCollegeId","collegeId"), ("audienceMajorId","majorId"), ("audienceEntryYear","entryYear")]
            .allSatisfy { event.tdInt($0.0) == 0 || event.tdInt($0.0) == viewer.tdInt($0.1) }
        var manage = tdCan("activity.manage")
        var powers = [String]()
        if event.tdInt("teamId") > 0 {
            if let team = eventDuty(event.tdInt("teamId")), team.tdCovers(event) {
                manage = manage || team.tdBool("leader")
                powers = team.tdList("powers")
            }
        } else if owner == who && tdCan("activity.manage_own") {
            manage = manage || tdGrants(who).contains {
                ["CLUB_LEAD","STUDENT_UNION","COLLEGE_UNION","MAJOR_REP"].contains($0.tdText("role")) && $0.tdCovers(event)
            }
        }
        var view = event
        view["phase"] = phase
        view["eligible"] = eligible
        if !eligible { view["ineligibleReason"] = "本场活动限定学院、专业或入学年" }
        view["canManage"] = manage
        view["teamPowers"] = powers
        view["myStatus"] = mine["status"] ?? "NONE"
        view["checkedIn"] = mine.tdChecked
        view["checkedInAt"] = mine["checkedInAt"]
        view["checkinRevoked"] = mine["checkinRevokedAt"] != nil
        view["disqualifiedReason"] = mine["disqualifiedReason"]
        view["checkinOpen"] = !cancelled && now >= start.addingTimeInterval(-1800) && now < end
        view["registeredCount"] = registered.count
        view["waitlistCount"] = waiting.count
        view["myWaitlistPosition"] = waiting.firstIndex(where: { $0.tdInt("userId") == who }).map { $0 + 1 }
        view["organizer"] = author(owner).tdOnly(["id","uid","nickname","avatarUrl","role"])
        let recent = registered.reversed().filter { !blocked($0.tdInt("userId")) }
        view["recentAttendees"] = recent.prefix(5).map { author($0.tdInt("userId")).tdOnly(["uid","nickname","avatarUrl"]) }
        return view
    }

    func trialEventLink(_ id: Int64) -> TrialRow? {
        rows("trialEvents").first { $0.tdID == id }.map(displayEvent)
    }

    private func trialOrganizerLoad() throws -> TrialRow {
        guard tdCan("activity.publish") else { throw deny("你没有活动发布权限") }
        var tasks = [TrialRow]()
        for event in rows("trialEvents") {
            guard event.tdInt("organizerId") == who, let start = event.tdDate("startsAt"),
                  start.timeIntervalSinceNow < 30 * 86400 else { continue }
            let view = displayEvent(event)
            guard view.tdBool("canManage"), view.tdUpcoming else { continue }
            let pending = eventRecords(event.tdID).filter { $0.tdText("status") == "PENDING" }.count
            tasks.append(view.tdOnly(["id","title","startsAt","endsAt","checkinOpen"]).tdPlus([
                "pending": pending, "registered": view.tdInt("registeredCount"), "waiting": view.tdInt("waitlistCount")
            ]))
        }
        func priority(_ entry: TrialRow) -> Int { entry.tdBool("checkinOpen") ? 0 : entry.tdInt("pending") > 0 ? 1 : 2 }
        tasks.sort { lhs, rhs in
            if priority(lhs) != priority(rhs) { return priority(lhs) < priority(rhs) }
            return lhs.tdText("startsAt") < rhs.tdText("startsAt")
        }
        let pending = tasks.reduce(Int64(0)) { $0 + $1.tdInt("pending") }
        return ["upcoming": tasks.count, "pending": pending, "items": Array(tasks.prefix(5))]
    }

    private func eventList(_ r: TrialRequest, team: TrialRow?) throws -> TrialRow {
        let search = ActivityFilters(r.query["q"] ?? "")
        if let problem = search.problem { throw deny(problem) }
        let query = search.text.lowercased()
        let history = r.query["state"] == "history"
        let category = r.query["category"] ?? ""
        let fields = ["title","location","organizerName","description","audienceLabel","notice"]
        var items = [TrialRow]()
        for event in rows("trialEvents") {
            guard category.isEmpty || category == event.tdText("category"),
                  query.isEmpty || fields.contains(where: { event.tdText($0).lowercased().contains(query) }) else { continue }
            let view = displayEvent(event)
            switch r.tdPart(1) {
            case "organized":
                if let team {
                    guard event.tdInt("teamId") == team.tdID, team.tdCovers(event) else { continue }
                } else if !view.tdBool("canManage") { continue }
            case "team":
                guard view.tdUpcoming, r.tdID(2) > 0, event.tdInt("teamId") == r.tdID(2) else { continue }
            case "mine":
                guard currentRegistrations.contains(view.tdText("myStatus")), history != view.tdUpcoming else { continue }
            default:
                guard view.tdUpcoming else { continue }
                if r.query["tab"] == "week", (view.tdDate("startsAt") ?? .distantFuture).timeIntervalSinceNow >= 7 * 86400 { continue }
            }
            items.append(view)
        }
        items.sort { lhs, rhs in
            let a = lhs.tdText("startsAt"), b = rhs.tdText("startsAt")
            if a == b { return lhs.tdID < rhs.tdID }
            return history ? a > b : a < b
        }
        return page(items, r)
    }

    func trialEvents(_ r: TrialRequest) throws -> TrialRow {
        let team: TrialRow?
        if r.path == "activities" && r.body["teamId"] != nil {
            guard let right = eventDuty(r.body.tdInt("teamId")), right.tdList("powers").contains("PUBLISH")
            else { throw deny("任职已结束或没有发布权限") }
            team = right
        } else if ["organized","organizer-profile"].contains(r.tdPart(1)), let requested = r.query["teamId"] {
            guard let id = Int64(requested), let right = eventDuty(id),
                  r.tdPart(1) == "organized" || right.tdList("powers").contains("PUBLISH")
            else { throw deny("任职已结束或没有组织权限") }
            team = right
        } else { team = nil }
        if r.method == "GET" {
            switch r.tdPart(1) {
            case "organizer-profile": return organizerProfile(team: team)
            case "organizer-tasks": return try trialOrganizerLoad()
            case "page","organized","team","mine": return try eventList(r, team: team)
            default: break
            }
        }
        if r.path == "activities" && r.method == "POST" { return try createTrialEvent(r.body, team: team) }
        guard let event = rows("trialEvents").first(where: { $0.tdID == r.tdID(1) }) else { throw deny("活动不存在") }
        let view = displayEvent(event)
        switch (r.method, r.tdPart(2)) {
        case ("GET",""): return view
        case ("POST","cancel"), ("PUT",""): return try editTrialEvent(event, view: view, r: r)
        case ("GET","checkin-code"), ("POST","checkin"): return try eventCheckin(event, view: view, r: r)
        case (_,"registrations"): return try eventRegistrations(event, view: view, r: r)
        default: throw deny("暂不支持这项活动操作")
        }
    }

    private func checkEventForm(_ event: TrialRow) throws {
        guard !event.tdTrim("title").isEmpty, !event.tdTrim("location").isEmpty, !event.tdTrim("description").isEmpty,
              ActivityCategory(rawValue: event.tdText("category")) != nil else { throw deny("请补充活动名称、分类、地点和介绍") }
        if let problem = ActivityTextLimits.problem(title: event.tdText("title"), location: event.tdText("location"),
            description: event.tdText("description"), notice: event.tdText("notice"), organizer: event.tdText("organizerName")) {
            throw deny(problem)
        }
        guard let start = event.tdDate("startsAt"), let end = event.tdDate("endsAt"),
              let deadline = event.tdDate("signupDeadline"), start > Date(), end > start, deadline <= start else {
            throw deny("请核对活动时间和报名截止时间")
        }
        if event["capacity"] != nil && event.tdInt("capacity") <= 0 { throw deny("活动名额至少为一人") }
    }

    private func createTrialEvent(_ form: TrialRow, team: TrialRow?) throws -> TrialRow {
        try tdSchool(form)
        let profile = organizerProfile(team: team)
        let scope = form.tdText("audienceScope")
        guard profile.tdBool("canPublish"), profile.tdList("allowedScopes").contains(scope)
        else { throw deny("没有这个范围的活动发布权限") }
        guard (0...profile.tdInt("maxRewardXp")).contains(form.tdInt("rewardXp")),
              (0...profile.tdInt("maxRewardCoins")).contains(form.tdInt("rewardCoins")) else {
            throw deny("奖励超过当前身份的上限")
        }
        var event = form.tdOnly(eventCreationFields)
        // The native form sends only the selected major. Recover its parent
        // before checking the organization leader's college, not the author's.
        if scope == "MAJOR" {
            guard let faculty = rows("people").first(where: { $0.tdInt("majorId") == form.tdInt("audienceMajorId") }),
                  form["audienceCollegeId"] == nil || form.tdInt("audienceCollegeId") == faculty.tdInt("collegeId")
            else { throw deny("专业与所属学院不一致") }
            event["audienceCollegeId"] = faculty.tdInt("collegeId")
        }
        guard team?.tdCovers(event) != false else { throw deny("超出组织可发布的范围") }
        var audience = "全校同学"
        if scope != "SCHOOL" {
            let college = event.tdInt("audienceCollegeId"), major = event.tdInt("audienceMajorId")
            guard college > 0, let sample = rows("people").first(where: { $0.tdInt("collegeId") == college }),
                  ["SCHOOL","ADMIN"].contains(profile.tdText("level")) || college == profile.tdInt("collegeId")
            else { throw deny("只能在授权的学院范围内发布活动") }
            if scope == "MAJOR" {
                guard major == sample.tdInt("majorId"), profile.tdText("level") != "MAJOR" || major == profile.tdInt("majorId")
                else { throw deny("专业须属于所选学院及授权范围") }
                audience = sample.tdText("major")
            } else {
                event["audienceMajorId"] = nil
                audience = sample.tdText("college")
            }
        } else {
            event["audienceCollegeId"] = nil
            event["audienceMajorId"] = nil
        }
        if form.tdInt("audienceEntryYear") > 0 { audience += " · \(form.tdInt("audienceEntryYear")) 级" }
        event["audienceLabel"] = audience
        event["organizerId"] = who
        event["organizerName"] = team?.tdText("name") ?? (form.tdTrim("organizerName").isEmpty ? person(who).tdText("nickname") : form.tdTrim("organizerName"))
        event["version"] = 1
        event["createdAt"] = iso()
        event["waitlistEnabled"] = form.tdBool("waitlistEnabled")
        event["requireApproval"] = form.tdBool("requireApproval")
        event["rewardXp"] = form.tdInt("rewardXp")
        event["rewardCoins"] = form.tdInt("rewardCoins")
        try checkEventForm(event)
        event["id"] = nextID()
        tdSave("trialEvents", event)
        return displayEvent(event)
    }

    private func editTrialEvent(_ event: TrialRow, view: TrialRow, r: TrialRequest) throws -> TrialRow {
        guard view.tdBool("canManage") else { throw deny("你没有修改或取消这场活动的权限") }
        guard view.tdUpcoming, r.body.tdInt("version") == event.tdInt("version") else { throw deny("活动已变更或结束，请刷新") }
        var edited = event
        let cancel = r.tdPart(2) == "cancel"
        if cancel {
            let reason = r.body.tdTrim("reason")
            try tdReason(reason, limit: 200)
            edited["cancelled"] = true
            edited["cancelReason"] = reason
        } else {
            guard view.tdBeforeStart else { throw deny("活动开始后不能修改") }
            edited = edited.tdPlus(r.body.tdOnly(eventFields))
            if r.body.tdBool("clearCapacity") { edited["capacity"] = nil }
            if edited.tdText("coverUrl").isEmpty { edited["coverUrl"] = nil }
            try checkEventForm(edited)
            guard edited["capacity"] == nil || edited.tdInt("capacity") >= view.tdInt("registeredCount")
            else { throw deny("名额不可少于已报名人数") }
        }
        edited["version"] = event.tdInt("version") + 1
        tdSave("trialEvents", edited)
        if !cancel { promoteWaiting(edited) }
        if cancel || ["startsAt","endsAt","location"].contains(where: { event.tdText($0) != edited.tdText($0) }) {
            for row in eventRecords(event.tdID) where row.tdSeat {
                notify(row.tdInt("userId"), title: cancel ? "活动已取消" : "活动时间或地点有变化", text: edited.tdText("title"))
            }
        }
        return displayEvent(edited)
    }

    private func promoteWaiting(_ event: TrialRow) {
        guard !event.tdBool("cancelled"), (event.tdDate("startsAt") ?? .distantPast) > Date() else { return }
        let records = eventRecords(event.tdID)
        var slots = event["capacity"] == nil ? Int64.max : event.tdInt("capacity") - Int64(records.filter { $0.tdText("status") == "REGISTERED" }.count)
        for row in records where row.tdText("status") == "WAITLISTED" {
            guard slots > 0 else { break }
            let user = row.tdInt("userId")
            guard person(user).tdInt("schoolId") == 1 else { continue }
            tdSave("trialRegistrations", row.tdPlus(["status":"REGISTERED", "eligibilityVersion":row.tdInt("eligibilityVersion") + 1]))
            notify(user, title: "候补成功，请按时参加", text: event.tdText("title"))
            slots -= 1
        }
    }

    private func rosterEntry(_ row: TrialRow) -> TrialRow {
        let profile = person(row.tdInt("userId"))
        let available = profile.tdInt("schoolId") == 1 && profile.tdText("status") == "active"
        var item: TrialRow = [
            "registrationId": row.tdID, "profileAvailable": available, "status": row.tdText("status"),
            "mine": row.tdInt("userId") == who, "eligibilityVersion": row.tdInt("eligibilityVersion"),
            "rewardXpGranted": row.tdInt("rewardXpGranted"), "rewardCoinsGranted": row.tdInt("rewardCoinsGranted"),
            "revocable": available && (row.tdDate("checkedInAt") ?? .distantPast).timeIntervalSinceNow > -86400
        ]
        if available {
            item = item.tdPlus(profile.tdOnly(["uid","nickname","avatarUrl","college","major","grade"]))
            item = item.tdPlus(row.tdOnly(["queuedAt","checkedInAt","checkinMethod","checkinRevokedAt","revokeReason"]))
        }
        return item
    }

    private func eventRegistrations(_ event: TrialRow, view: TrialRow, r: TrialRequest) throws -> TrialRow {
        let records = eventRecords(event.tdID)
        let active = records.filter(\.tdSeat)
        let mine = records.first { $0.tdInt("userId") == who }
        let full = event.tdInt("capacity") > 0 && view.tdInt("registeredCount") >= event.tdInt("capacity")
        let version = "eligibilityVersion"
        if r.method == "GET" || (r.method == "POST" && r.tdPart(3) == "search") {
            guard view.tdPowers("ROSTER") else { throw deny("当前没有查看这场活动名单的权限") }
            let search = ActivityFilters(r.body.tdText("text"))
            if let problem = search.problem { throw deny(problem) }
            let term = search.text.lowercased()
            let filter = (r.query["filter"] ?? "all").uppercased()
            let selected = active.filter { filter == "ALL" || $0.tdText("status") == filter || (filter == "CHECKED_IN" && $0.tdChecked) }
            let visible = selected.map(rosterEntry).filter {
                term.isEmpty || $0.tdText("uid").lowercased().contains(term) || $0.tdText("nickname").lowercased().contains(term)
            }
            var result = page(visible, r.tdPaging)
            result = result.tdPlus(view.tdOnly(["registeredCount","waitlistCount","canManage","teamPowers"]))
            result["beforeStart"] = view.tdBeforeStart
            result["checkedInCount"] = active.filter(\.tdChecked).count
            result["pendingCount"] = active.filter { $0.tdText("status") == "PENDING" }.count
            return result
        }
        if r.method == "DELETE" && r.tdPart(3) == "me" {
            guard let mine, mine.tdSeat else { return view }
            guard view.tdBeforeStart, !mine.tdChecked, mine["checkinRevokedAt"] == nil else { throw deny("无法退出本场活动") }
            tdSave("trialRegistrations", mine.tdPlus(["status":"CANCELLED", version:mine.tdInt(version) + 1]))
            promoteWaiting(event)
            return displayEvent(event)
        }
        guard r.method == "POST" else { throw deny("无法执行这项报名操作") }
        if r.parts.count == 3 {
            guard view.tdText("phase") == "OPEN", view.tdBool("eligible") else { throw deny("当前无法报名这场活动") }
            if let mine, mine.tdSeat { return view }
            guard mine == nil || mine?.tdText("status") == "CANCELLED" else { throw deny("本场报名资格已结束") }
            let status: String
            if event.tdBool("requireApproval") { status = "PENDING" }
            else if !full { status = "REGISTERED" }
            else if event.tdBool("waitlistEnabled") { status = "WAITLISTED" }
            else { throw deny("活动已满员") }
            let id = mine?.tdID ?? nextID()
            tdSave("trialRegistrations", ["id": id, "eventId": event.tdID, "userId": who, "queuedAt": iso(),
                                           version: (mine?.tdInt(version) ?? 0) + 1, "status": status])
            if status == "PENDING" { notify(event.tdInt("organizerId"), title: "收到新的报名申请", text: event.tdText("title")) }
            return displayEvent(event)
        }
        guard var entry = active.first(where: { $0.tdID == r.tdID(3) }), entry.tdInt("userId") != who,
              person(entry.tdInt("userId")).tdInt("schoolId") == 1 else { throw deny("不能操作自己的报名或失效报名") }
        if let requestVersion = r.query[version], Int64(requestVersion) != entry.tdInt(version) {
            throw deny("报名状态已变化，请刷新名单")
        }
        let action = r.tdPart(4)
        let account = entry.tdInt("userId")
        let label: String
        var detail = event.tdText("title")
        switch action {
        case "approve","reject":
            guard view.tdPowers("ROSTER"), view.tdPowers("REVIEW"), view.tdBeforeStart, entry.tdText("status") == "PENDING"
            else { throw deny("当前没有权限或报名已处理") }
            if action == "reject" { entry["status"] = "REJECTED"; label = "报名未通过" }
            else if !full { entry["status"] = "REGISTERED"; label = "报名已通过" }
            else if event.tdBool("waitlistEnabled") { entry["status"] = "WAITLISTED"; label = "已加入候补" }
            else { throw deny("活动已满员") }
            entry["queuedAt"] = iso()
        case "disqualify":
            guard view.tdPowers("ROSTER"), view.tdPowers("DISQUALIFY"), view.tdBeforeStart,
                  r.body.tdInt(version) == entry.tdInt(version), !entry.tdChecked, entry["checkinRevokedAt"] == nil,
                  ["REGISTERED","WAITLISTED"].contains(entry.tdText("status")) else { throw deny("当前不能取消该同学的资格") }
            let reason = r.body.tdTrim("reason")
            try tdReason(reason, limit: 160)
            entry["status"] = "DISQUALIFIED"
            entry["disqualifiedReason"] = reason
            label = "报名资格已取消"
            detail += " · " + reason
        case "checkin":
            guard view.tdBool("canManage") else { throw deny("没有补签权限") }
            if entry.tdChecked { return rosterEntry(entry) }
            try markCheckin(&entry, event: event, method: "MANUAL")
            label = "组织者已为你补签"
        case "revoke-checkin":
            guard view.tdBool("canManage"), rosterEntry(entry).tdBool("revocable") else { throw deny("没有可撤销的签到记录") }
            try tdReason(r.body.tdTrim("reason"), limit: 200)
            _ = trialActivityReward(account, event: event.tdID, xp: -entry.tdInt("rewardXpGranted"),
                                    coins: -entry.tdInt("rewardCoinsGranted"), reason: "撤销签到 · " + detail)
            entry["rewardXpGranted"] = 0
            entry["rewardCoinsGranted"] = 0
            entry["checkedInAt"] = nil
            entry["checkinRevokedAt"] = iso()
            entry["revokeReason"] = r.body.tdTrim("reason")
            label = "本次签到已撤销"
            detail += " · " + r.body.tdTrim("reason")
        default: throw deny("请选择有效的名单操作")
        }
        entry[version] = entry.tdInt(version) + 1
        tdSave("trialRegistrations", entry)
        if action == "disqualify" { promoteWaiting(event) }
        notify(account, title: label, text: detail)
        return rosterEntry(entry)
    }

    private func markCheckin(_ entry: inout TrialRow, event: TrialRow, method: String) throws {
        guard entry.tdText("status") == "REGISTERED", !event.tdBool("cancelled"), entry["checkinRevokedAt"] == nil,
              let start = event.tdDate("startsAt"), let end = event.tdDate("endsAt"),
              Date() >= start.addingTimeInterval(-1800), Date() < end.addingTimeInterval(method == "MANUAL" ? 86400 : 0)
        else { throw deny("当前报名状态或时间不允许签到") }
        let reward = trialActivityReward(entry.tdInt("userId"), event: event.tdID, xp: event.tdInt("rewardXp"),
                                         coins: event.tdInt("rewardCoins"), reason: "活动签到 · " + event.tdText("title"))
        entry["rewardCoinsGranted"] = reward
        entry["rewardXpGranted"] = event.tdInt("rewardXp")
        entry["checkedInAt"] = iso()
        entry["checkinMethod"] = method
    }

    // These short-lived classroom samples are confined to this fictional, offline campus.
    private func eventCheckin(_ event: TrialRow, view: TrialRow, r: TrialRequest) throws -> TrialRow {
        let seconds = Int64(Date().timeIntervalSince1970)
        let stamp = seconds / 30
        func token(_ period: Int64) -> String { String(format: "%012lld%010lld", event.tdID, period) }
        func code(_ period: Int64) -> String { String(1000 + ((event.tdID % 9000) * 891 + period * 313) % 9000) }
        let open = view.tdBool("checkinOpen")
        if r.method == "GET" {
            guard view.tdPowers("CHECKIN"), let start = event.tdDate("startsAt") else { throw deny("当前没有出示签到码的权限") }
            let payload = "unipo://checkin?activity=\(event.tdID)&token=\(token(stamp))"
            let attended = eventRecords(event.tdID).filter(\.tdChecked).count
            return [
                "windowOpen": open, "windowOpensAt": ActivityTime.iso(start.addingTimeInterval(-1800)),
                "windowClosesAt": event.tdText("endsAt"), "qrPayload": open ? payload : "", "code": open ? code(stamp) : "",
                "refreshAfterSeconds": 30 - seconds % 30, "registeredCount": view.tdInt("registeredCount"), "checkedInCount": attended
            ]
        }
        guard open, var entry = eventRecords(event.tdID).first(where: { $0.tdInt("userId") == who })
        else { throw deny("请在签到时间内使用已报名的身份") }
        guard [stamp, stamp - 1].contains(where: { r.body.tdText("code") == code($0) || r.body.tdText("token") == token($0) })
        else { throw deny("签到码无效或已过期") }
        let already = entry.tdChecked
        if !already {
            try markCheckin(&entry, event: event, method: r.body.tdText("code").isEmpty ? "QR" : "CODE")
            entry["eligibilityVersion"] = entry.tdInt("eligibilityVersion") + 1
            tdSave("trialRegistrations", entry)
        }
        return ["activity": displayEvent(event), "alreadyCheckedIn": already,
                "rewardXp": already ? 0 : entry.tdInt("rewardXpGranted"), "rewardCoins": already ? 0 : entry.tdInt("rewardCoinsGranted")]
    }
}
