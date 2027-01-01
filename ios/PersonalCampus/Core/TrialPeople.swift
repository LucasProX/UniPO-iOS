import Foundation

extension TrialCampus {
    private var colleges: [(String,String)] {
        [("计算机学院","计算机科学与技术"),("设计学院","视觉传达设计"),("外国语学院","英语"),("经济学院","经济学")]
    }
    private var trialYear: Int {
        let c = ActivityTime.calendar
        return c.component(.year,from:Date()) - (c.component(.month,from:Date()) < 9 ? 1 : 0)
    }

    private var sampleStudents: [TrialRow] {
        let students: [(Int64,String,Int,Int,String)] = [
            (1,"zzy",1,1,"常年静音"),
            (2,"77",2,2,"收个二手闪光灯"),
            (3,"阿哲",1,1,"有事直接戳我"),
            (4,"青岚小站",3,3,"体验校园维护员 · 活动与内容审核"),
            (5,"我先吃了",4,2,""),
            (6,"周骏",1,3,"社团的事直接私信就行"),
            (7,"momo",3,2,""),
            (8,"小徐ovo",2,1,"头像是我家狗"),
            (9,"佳佳",3,2,"有时候消息刷不到 可以再发一次"),
            (10,"akira_",2,3,"24视传"),
            (11,"陈卓",1,2,""),
            (12,"🍊",4,1,""),
            (13,"小新没蜡笔",3,3,"出闲置 面交都行"),
            (14,"cc.",2,2,""),
            (15,"刘宇航",1,4,""),
            (16,"AAA专业修伞小王",3,2,"不会修伞"),
            (17,"睡了吗",4,3,""),
            (18,"404",2,1,"旱鸭子 学游泳中"),
            (99,"新同学",1,1,"")
        ]
        // A few people chose their own header. Others kept the campus default.
        // These only apply at first creation, never when restoring a profile.
        let covers: [Int64:String] = [5:"coffee", 6:"city", 9:"pink", 14:"paint", 16:"rain", 18:"ocean"]
        return students.map { id,name,college,year,bio in
            let school = colleges[college - 1], uid = "QY10\(id)"
            let photo = id == 4 ? "uni" : id == 99 ? "bud" : "pfp\(id)"
            var row: TrialRow = [
                "id":id,"uid":uid,"publicUid":uid,"nickname":name,"avatarUrl":"sample:" + photo,
                "schoolId":1,"school":"青岚大学","collegeId":college,"college":school.0,"majorId":college,
                "major":school.1,"grade":["","大一","大二","大三","大四"][year],
                "role":id == 4 ? "ADMIN":"USER","status":"active","level":id == 99 ? 1 : year+2,
                "levelTitle":id == 99 ? "初来乍到":"校园探索者","xp":id == 99 ? 0 : 165,
                "coins":id > 11 ? 0 : 32,"entryYear":trialYear + 1 - year,"onboardingCompleted":true,
                "bio":bio,"showGrade":true,"online":false,"createdAt":iso(-86400 * 132)
            ]
            if let cover = covers[id] { row["backgroundUrl"] = "sample:" + cover }
            return row
        }
    }

    func seedPeople() {
        state["people"] = sampleStudents
        state["follows"] = ["1:2","1:6","1:7","2:1","2:6","6:1","7:2","10:6","9:1","9:5"]
    }

    func isCampusSample(_ id: Int64) -> Bool {
        let user = person(id)
        return ((1...18).contains(id) || id == 99) &&
            user.localText("uid") == "QY10\(id)" && user.localText("publicUid") == "QY10\(id)" &&
            user.localID("schoolId") == 1 && user.localText("school") == "青岚大学" &&
            user.localText("role") == (id == 4 ? "ADMIN" : "USER") && user.localText("status") == "active"
    }

    /// Old profiles were mutable before there was an edit marker. Only replace
    /// the exact bundled trio. Never re-create a missing original identity.
    func upgradeTrialClassmates() -> Set<Int64> {
        let original: [Int64:(String,String,String)] = [
            1:("林屿","ocean","在写代码，也在收集日落。"),
            2:("小满同学","flower","周末拿相机散步，有空就去猫社。"),
            3:("十七号球衣","basket","周四晚上固定打球，新手友好。"),
            5:("椰青冰美式","coffee","不定期更新食堂探店。"),
            6:("阿遥","dog","一起做点有意思的小项目。"),
            7:("海风来信","lake","读书，旅行，听现场。"),
            8:("山茶今天早睡吗","grey","分享设计和猫。"),
            9:("南风","sunset","我喜欢写信，也喜欢收信。"),
            10:("向青","pink","一起逛展，聊设计。"),
            11:("陆川","forest","做一点小而有用的事。")
        ]
        var users = rows("people")
        var added = Set<Int64>()
        for sample in sampleStudents {
            let id = sample.localID(), uid = sample.localText("uid")
            if let i = users.firstIndex(where: { $0.localID() == id }) {
                let user = users[i]
                guard let (name,photo,bio) = original[id], isCampusSample(id),
                      user["nickname"] as? String == name, user["bio"] as? String == bio,
                      user["avatarUrl"] as? String == "sample:" + photo else { continue }
                users[i].trCopy(sample, ["nickname","bio","avatarUrl"])
            } else if (12...18).contains(id),
                      !users.contains(where: { $0.localText("uid").uppercased() == uid || $0.localText("publicUid").uppercased() == uid }) {
                users.append(sample)
                added.insert(id)
            }
        }
        state["people"] = users
        return added
    }

    /// Only untouched sample accounts get the same historic days as the Android tour.
    /// Never award XP again, reset someone's choices, or opt them into a later appointment.
    func upgradeTrialPassports(adding classmates: Set<Int64> = []) {
        let first = !state.localFlag("trialPassportHistory")
        guard first || !classmates.isEmpty else { return }
        let history: [Int64:Int] = [1:6,2:34,3:15,5:100,6:8,10:19]
        let calendar = ActivityTime.calendar
        let today = calendar.startOfDay(for:Date())
        for user in rows("people") where first || classmates.contains(user.localID()) {
            let id = user.localID()
            guard user.localText("uid") == "QY10\(id)", user.localID("schoolId") == 1,
                  user["selectedPin"] == nil, user["selectedGrant"] == nil, user["showLevel"] == nil,
                  user["displayVersion"] == nil, user["totalDays"] == nil, state["checks:\(id)"] == nil else { continue }
            let count = history[id] ?? 0
            let dates: [TrialRow] = (0..<count).compactMap { index in
                guard let day = calendar.date(byAdding:.day,value:index-count,to:today) else { return nil }
                return ["date":localDay(day),"streak":index+1,"xp":45+min(60,3*index)]
            }
            let initialGrant: Int64? = id == 5 ? 609 : id == 11 ? 612 : nil
            let selected = initialGrant.flatMap { grant in
                certification(id).first { $0.localID("grantId") == grant }?["grantId"]
            }
            state["checks:\(id)"] = dates
            change("people",id:id) { row in
                row["selectedPin"] = "AUTO"
                row["selectedGrant"] = selected ?? NSNull()
                row["showLevel"] = true
                row["totalDays"] = dates.count
                row["streak"] = dates.count
                row["bestStreak"] = dates.count
            }
        }
        state["trialPassportHistory"] = true
    }

    func follows(_ source: Int64, _ target: Int64) -> Bool {
        (state["follows"] as? [String] ?? []).contains("\(source):\(target)")
    }

    private func setFollow(_ source: Int64, _ target: Int64, _ active: Bool) {
        guard follows(source,target) != active else { return }
        state["followedAt:\(source):\(target)"] = active ? iso() : nil
        var all = (state["follows"] as? [String] ?? []).filter { $0 != "\(source):\(target)" }
        if active { all.append("\(source):\(target)") }
        state["follows"] = all
    }

    private func socialProfile(_ user: TrialRow) -> TrialRow {
        var row = author(user.localID())
        row["following"] = follows(who,user.localID())
        row["followedBy"] = follows(user.localID(),who)
        row["card"] = trialVisiblePlate(user.localID())
        return row
    }

    private func trialStats(_ id: Int64) -> TrialRow {
        let students = rows("people")
        // Apply one rule to all participants so a count cannot identify a letter writer.
        let counted = rows("posts").filter { who == id || !$0.localFlag("anonymous") }
        let posts = Set(counted.map { $0.localID() })
        return ["favorites":counted.filter { flag("saved:\($0.localID())",owner:id) }.count,
                "likedPosts":counted.filter { flag("liked:\($0.localID())",owner:id) }.count,
                "sharedPosts":0, "completed":0, "upcoming":0, "avoidedRisks":0,
                "comments":rows("comments").filter { $0.localID("authorId") == id && $0.localText("status") == "published"
                    && posts.contains($0.localID("postId")) }.count,
                "following":students.filter { follows(id,$0.localID()) }.count,
                "followers":students.filter { follows($0.localID(),id) }.count,
                "posts":rows("posts").filter { $0.localID("authorId") == id && !$0.localFlag("anonymous") && $0.localText("status") == "published" }.count]
    }

    private func certification(_ id: Int64) -> [TrialRow] {
        tdGrants(id).compactMap { grant -> TrialRow? in
            let seal = CampusCredential(role:grant.localText("role"),roleLabel:grant.localText("roleLabel"),
                                        organization:grant.localText("organization"),scope:grant.localText("scopeName"),
                                        expiresAt:grant.localText("expiresAt"))
            guard grant.localID() > 0, seal.active(at:Date()) else { return nil }
            let credential: TrialRow = ["role":seal.role,"roleLabel":seal.roleLabel,
                "organization":seal.organization,"scope":seal.scope,"expiresAt":seal.expiresAt]
            return ["grantId":grant.localID(),"identity":credential]
        }
    }

    func trialVisibleStudent(_ id: Int64) -> TrialRow? {
        let viewer = person(who), target = person(id)
        guard id > 0, viewer.localID("schoolId") > 0, target.localID("schoolId") == viewer.localID("schoolId"),
              viewer.localText("status") == "active", target.localText("status") == "active", !blocked(id),
              StudentPlate.visibleUID(target.localText("uid")) else { return nil }
        return target
    }

    func trialVisiblePlate(_ id: Int64) -> TrialRow? {
        trialVisibleStudent(id).map(plate)
    }

    private func pinChoice(_ user: TrialRow) -> String {
        let code = user.localText("selectedPin")
        // A legacy blank was a hidden pin. Never reinterpret it as a request for automatic display.
        return code.isEmpty ? "NONE" : code
    }

    private func plate(_ user: TrialRow) -> TrialRow {
        var plate: TrialRow = ["uid":user.localText("uid")]
        if (user["showLevel"] as? Bool) != false { plate["level"] = user.localID("level") }
        let pin = pinChoice(user)
        if let badge = pins(user).last(where:{ $0.localFlag("earned") && (pin == "AUTO" || $0.localText("code") == pin) }) {
            plate["badge"] = badge["code"]
            plate["badgeTitle"] = badge["title"]
        }
        let selected = user.localID("selectedGrant")
        if selected > 0 {
            plate["verified"] = certification(user.localID()).first(where:{ $0.localID("grantId") == selected })?["identity"]
        }
        return plate
    }

    private func localDay(_ date: Date) -> String {
        let c = ActivityTime.calendar.dateComponents([.year,.month,.day],from:date)
        return String(format:"%04d-%02d-%02d", c.year ?? 2026,c.month ?? 1,c.day ?? 1)
    }

    private func pins(_ user: TrialRow) -> [TrialRow] {
        let catalog: [(String,String,String,Int64)] = [
            ("DAWN","初见","DAYS",1),("BUD","萌芽","DAYS",7),("WEEK","星火","STREAK",7),
            ("TIDE","潮汐","DAYS",30),("LUNA","满月","STREAK",30),("PEAK","山巅","DAYS",100),
            ("AURORA","极光","STREAK",90),("ORBIT","环日","DAYS",365)
        ]
        return catalog.map { code,name,metric,count in
            let reached = user.localID(metric == "STREAK" ? "bestStreak" : "totalDays")
            return ["code":code,"title":name,"metric":metric,"required":count,"earned":reached >= count]
        }
    }

    private func passport(_ r: TrialRequest) throws -> TrialRow {
        var user = person(who)
        let today = localDay(Date())
        let key = "checks:\(who)"
        let days = rows(key)
        let month = r.query["month"] ?? String(today.prefix(7))
        let attended = days.contains { $0.localText("date") == today }
        let yesterday = localDay(Date().addingTimeInterval(-86_400))
        let ongoing = attended || days.last?.localText("date") == yesterday
        let current = ongoing ? days.last?.localID("streak") ?? 0 : 0
        if r.path == "users/me/check-in" {
            var gain: Int64 = 0
            if !attended {
                let level = user.localID("level")
                let base: Int64 = level <= 30 ? 45 : level <= 60 ? 55 : level <= 85 ? 65 : 75
                gain = base + min(60,current*3)
                let streak = current + 1
                state[key] = days + [["date":today,"xp":gain,"streak":streak]]
                change("people",id:who) { row in
                    row["totalDays"] = days.count + 1
                    row["streak"] = streak
                    row["bestStreak"] = max(streak,row.localID("bestStreak"))
                }
                trialAdjustXP(who, amount:gain)
                user = person(who)
            }
            return ["profile":user,"xpGained":gain,"streak":user.localID("streak"),"checkedInToday":true]
        }
        let version = max(1,user.localID("displayVersion"))
        let choices = certification(who)
        if r.method == "PUT" {
            guard r.body.localID("version") == version else { throw deny("名片已变化，请刷新后重试") }
            let code = r.body.localText("selectedPin"), grant = r.body.localID("selectedGrant")
            guard code == "NONE" || code == "AUTO" || pins(user).contains(where:{ $0.localText("code") == code && $0.localFlag("earned") }),
                  grant == 0 || choices.contains(where: { $0.localID("grantId") == grant }) else { throw deny("该徽章或身份暂不可用") }
            change("people",id:who) { row in
                row["selectedPin"] = code
                row["selectedGrant"] = r.body["selectedGrant"] ?? NSNull()
                row["showLevel"] = r.body.localFlag("showLevel")
                row["displayVersion"] = version + 1
            }
            user = person(who)
        }
        var result: TrialRow = ["card":plate(user),"level":user.localID("level"),"xp":user.localID("xp"),
                                "nextLevelXp":trialNextXP(user.localID("level")),"today":today,"month":month,
                                "checkedInToday":attended,"streak":current,"totalDays":days.count,
                                "bestStreak":user.localID("bestStreak"),"days":days.filter { $0.localText("date").hasPrefix(month) },
                                "pins":pins(user),"credentials":choices,"selectedPin":pinChoice(user),
                                "showLevel":user["showLevel"] as? Bool ?? true,"version":max(1,user.localID("displayVersion"))]
        result["selectedGrant"] = choices.first(where:{ $0.localID("grantId") == user.localID("selectedGrant") })?["grantId"]
        return result
    }

    func people(_ r: TrialRequest) throws -> Any? {
        switch r.path {
        case "school-calendar":
            return ["schoolId":1,"schoolName":"青岚大学","version":1,"theme":"青岚大学校历","events":[]] as TrialRow
        case "options/schools": return [["id":1,"name":"青岚大学","code":"QY","city":"青岚"]] as [TrialRow]
        case "options/colleges": return colleges.enumerated().map { ["id":$0.offset+1,"schoolId":1,"name":$0.element.0] as TrialRow }
        case "options/majors":
            return colleges.enumerated().filter { r.query["collegeId"] == nil || r.query["collegeId"] == String($0.offset+1) }
                .map { ["id":$0.offset+1,"schoolId":1,"collegeId":$0.offset+1,"name":$0.element.1] as TrialRow }
        case "auth/me": return person(who)
        case "users/me", "users/me/growth-background", "users/me/onboarding", "users/me/preferences":
            if r.method == "DELETE" { throw deny("体验身份属于本机校园，无法注销。可在体验校园切换身份。") }
            if r.method == "PUT" {
                let allowed = ["nickname","avatarUrl","backgroundUrl","bio","gender","birthYear","zodiac","mbti","showAge","showGender","showGrade",
                               "preferUrgent","preferHighRisk","preferSameMajor","emailNotificationEnabled","remindBeforeHours","interestCategories",
                               "entryYear","collegeId","majorId"]
                if let name = r.body["nickname"] as? String, name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    throw deny("昵称不能为空")
                }
                change("people",id:who) { row in
                    for (key,value) in r.body where allowed.contains(key) { row[key] = value }
                    if r.body["collegeId"] != nil, (1...colleges.count).contains(Int(row.localID("collegeId"))) {
                        let index = Int(row.localID("collegeId")) - 1
                        row["college"] = colleges[index].0
                        row["major"] = colleges[index].1
                        row["majorId"] = index+1
                    }
                    if row.localID("entryYear") > 0 {
                        let year = trialYear + 1 - Int(row.localID("entryYear"))
                        row["grade"] = (1...4).contains(year) ? ["","大一","大二","大三","大四"][year] : "在校生"
                    }
                }
            }
            return person(who)
        case "users/me/stats": return trialStats(who)
        case "users/me/blocks":
            return rows("blocks").filter { $0.localID("from") == who }.map { author($0.localID("to")) }
        case "users/me/followers/new-count": return ["count":0]
        case "users/me/followers/seen": return true
        case "users/search":
            let q = r.query["q"] ?? ""
            return rows("people").filter { row in
                !blocked(row.localID()) && (q.isEmpty || row.localText("nickname").localizedCaseInsensitiveContains(q)
                    || row.localText("uid").localizedCaseInsensitiveContains(q))
            }.map(socialProfile)
        case "users/me/check-in", "social/passport": return try passport(r)
        case "social/cards":
            let uids = r.body["uids"] as? [String] ?? []
            guard r.method == "POST", (1...50).contains(uids.count) else { throw deny("每次可查看 1 至 50 位同学") }
            return ["items":rows("people").filter { uids.contains($0.localText("uid")) }.compactMap { trialVisiblePlate($0.localID()) }]
        case "social/introductions":
            let code = UUID().uuidString.replacingOccurrences(of:"-",with:"")
            state["intro:\(code)"] = ["id":who,"until":Date().timeIntervalSince1970 + 300] as TrialRow
            return ["code":code,"expiresAt":iso(300),"lifetimeSeconds":300] as TrialRow
        case "social/introductions/resolve":
            guard let item = state["intro:\(r.body.localText("code"))"] as? TrialRow,
                  (item["until"] as? Double ?? 0) > Date().timeIntervalSince1970,
                  let card = trialVisiblePlate(item.localID()) else {
                throw deny("名片已过期，体验名片只能在本机使用")
            }
            return ["card":card]
        case "social/introductions/revoke":
            let key = "intro:\(r.body.localText("code"))"
            if (state[key] as? TrialRow)?.localID() == who { state.removeValue(forKey:key) }
            return true
        case "feedback": throw deny("体验校园不会发送反馈，请先连接校园服务。")
        case "legal/privacy", "legal/terms":
            return ["kind":r.parts[1],"title":"本机体验说明","version":"5.0","effectiveDate":"2026-12-31",
                    "content":"青岚大学为虚构校园。体验身份、示例内容与本机操作均在这台设备上共享，请勿填写真实隐私信息。连入校园服务前，请核对所属机构和域名。"]
        default: break
        }
        if r.path.hasPrefix("social/contacts/") {
            let text = r.body.localText("text")
            let students = rows("people").filter { row -> Bool in
                let target = row.localID()
                guard target != who, !blocked(target), text.isEmpty || row.localText("nickname").contains(text)
                        || row.localText("uid").localizedCaseInsensitiveContains(text) else { return false }
                switch r.parts.last {
                case "following": return follows(who,target)
                case "followers": return follows(target,who)
                default: return follows(who,target) && follows(target,who)
                }
            }
            return page(students.map(socialProfile),r)
        }
        if r.path.hasPrefix("users/me/followers/"), let uid = r.parts.last,
           let user = rows("people").first(where: { $0.localText("uid") == uid }) {
            setFollow(user.localID(),who,false)
            return true
        }
        guard r.parts.count >= 2, r.parts[0] == "users",
              let user = rows("people").first(where:{ $0.localText("uid") == r.parts[1] }) else { return nil }
        let id = user.localID()
        let action = r.parts.count > 2 ? r.parts[2] : ""
        let outgoing = rows("blocks").contains { $0.localID("from") == who && $0.localID("to") == id }
        let incoming = rows("blocks").contains { $0.localID("from") == id && $0.localID("to") == who }
        switch action {
        case "follow":
            guard r.parts.count == 3, r.method == "POST" || r.method == "DELETE",
                  id != who, !blocked(id) else { throw deny("暂时不能关注该同学") }
            setFollow(who,id,r.method == "POST")
            // The endpoint acknowledges the write. Read the relationship on the profile.
            return true
        case "block":
            guard id != who else { throw deny("不能屏蔽自己") }
            var entries = rows("blocks").filter { !($0.localID("from") == who && $0.localID("to") == id) }
            if r.method == "POST" {
                entries.append(["from":who,"to":id])
                setFollow(id,who,false)
                setFollow(who,id,false)
            }
            state["blocks"] = entries
            return ["blocked":r.method == "POST","blockedBy":incoming]
        case "following","followers":
            return rows("people").filter { !blocked($0.localID()) &&
                (action == "followers" ? follows($0.localID(),id) : follows(id,$0.localID())) }.map(socialProfile)
        case "growth":
            return trialPublicGrowth(id)
        case "":
            var profile = author(id)
            let mine = who == id
            let showGrade = user.localFlag("showGrade")
            profile["showGrade"] = showGrade
            if mine {
                // The owner can still edit their own private values.
                profile["grade"] = user["grade"]
                profile["level"] = user["level"]
                profile["levelTitle"] = user["levelTitle"]
            }
            if !blocked(id) {
                profile["bio"] = user["bio"]
                profile["backgroundUrl"] = user["backgroundUrl"]
                profile["xp"] = mine ? user.localID("xp") : 0
                if mine || showGrade { profile["entryYear"] = user["entryYear"] }
            }
            return ["profile":profile,"stats":trialStats(id),"mine":who == id,"following":follows(who,id),
                    "followedBy":follows(id,who),"blocked":outgoing,"blockedBy":incoming] as TrialRow
        default: return nil
        }
    }
}
