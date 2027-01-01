import Foundation

// The personal campus stores only JSON values. Every read recomputes the rights
// for the current viewer, including after another persona changed the record.
extension Dictionary where Key == String, Value == Any {
    func tdInt(_ name: String) -> Int64 { (self[name] as? NSNumber)?.int64Value ?? 0 }
    func tdText(_ name: String) -> String { self[name] as? String ?? "" }
    func tdTrim(_ name: String) -> String { tdText(name).trimmingCharacters(in: .whitespacesAndNewlines) }
    func tdBool(_ name: String) -> Bool { (self[name] as? NSNumber)?.boolValue ?? false }
    func tdList(_ name: String) -> [String] { self[name] as? [String] ?? [] }
    func tdDate(_ name: String) -> Date? { ActivityTime.parse(self[name] as? String) }
    func tdOnly(_ keys: [String]) -> TrialRow { filter { keys.contains($0.key) } }
    func tdPlus(_ other: TrialRow) -> TrialRow { merging(other) { _, new in new } }
    var tdID: Int64 { tdInt("id") }
}

extension TrialRequest {
    func tdPart(_ index: Int) -> String { parts.indices.contains(index) ? parts[index] : "" }
    func tdID(_ index: Int) -> Int64 { Int64(tdPart(index)) ?? 0 }
    var tdPaging: TrialRequest {
        guard method == "POST" else { return self }
        var options = query
        if let cursor = body["cursor"] as? String { options["cursor"] = cursor }
        if body.tdInt("limit") > 0 { options["limit"] = String(body.tdInt("limit")) }
        return TrialRequest(path, method, options.map { URLQueryItem(name: $0.key, value: $0.value) }, body)
    }
}

private extension CommunityRole {
    var trialScope: String {
        switch self {
        case .representative, .mentor: return "MAJOR"
        case .collegeCouncil: return "COLLEGE"
        default: return "SCHOOL"
        }
    }
    var trialSkills: [String] {
        switch self {
        case .club, .collegeCouncil, .representative: return ["activity.publish", "activity.manage_own"]
        case .council: return ["activity.publish", "activity.manage_own", "student.verify"]
        case .letter: return ["letter.review"]
        case .editor: return ["post.validity", "guide.manage"]
        case .mentor: return ["guide.manage"]
        case .school: return ["post.official", "post.validity", "activity.publish", "activity.manage", "guide.manage"]
        }
    }
}

private let studentRoles = ["CLUB_LEAD", "COLLEGE_UNION", "MAJOR_REP", "STUDENT_UNION"]
private let positionPowers = StudentPower.allCases.map(\.rawValue)
private let teamPublicKeys = ["id", "name", "role", "scope", "expiresAt"]

extension TrialCampus {
    /// Keep the verified term as the single source of both a grant and its organization.
    /// A second term with the same name receives a new ID and cannot inherit seats.
    func seedDuties() {
        guard state["trialTerms"] == nil else { return }
        let initial: [(Int64, Int64, CommunityRole, String)] = [
            (605, 2, .club, "校园动物保护协会"), (606, 3, .club, "篮球协会"),
            (607, 6, .club, "代码研习社"), (608, 7, .club, "吉他社"),
            (609, 5, .council, "青岚大学学生会"), (610, 9, .letter, "青岚校园信箱"),
            (611, 10, .collegeCouncil, "设计学院学生会"), (612, 11, .representative, "计科专业互助小组")
        ]
        let end = iso(180 * 86400)
        var terms: [TrialRow] = initial.map { id, user, role, name in
            trialTerm(user: user, role: role, organization: name, statement: role.rights).tdPlus([
                "grantId": id, "createdAt": iso(-28 * 86400), "status": "APPROVED",
                "decision": "本学期任职信息已核实", "expiresAt": end
            ])
        }
        let reading = trialTerm(user: 7, role: .representative, organization: "英语专业读书会",
                                statement: "计划每周组织一次原著共读，整理大家关心的选课和专四备考问题。")
        terms.insert(reading.tdPlus(["createdAt": iso(-21600)]), at: 0)
        state["trialTerms"] = terms
        state["trialPositions"] = [[
            "id": Int64(7601), "teamId": Int64(607), "title": "活动策划", "version": 1,
            "powers": ["PUBLISH", "ROSTER", "REVIEW", "DISQUALIFY"]
        ]] as [TrialRow]
        state["trialSeats"] = [[
            "id": Int64(7602), "teamId": Int64(607), "positionId": Int64(7601), "account": Int64(1),
            "state": "INVITED", "version": 1, "approved": [String](), "expiresAt": end,
            "createdAt": iso(-3600), "reason": "欢迎加入简历诊所，一起筹备活动、整理报名名单。"
        ]] as [TrialRow]
        seedTrialEvents()
        seedTrialLetters()
        seedTrialBulletins()
    }

    func duties(_ r: TrialRequest) throws -> Any? {
        switch r.tdPart(0) {
        case "school" where r.path == "school/word-list": return try trialSchoolWords(r)
        case "users" where r.path == "users/me/capabilities" && r.method == "GET": return access(who)
        case "governance":
            switch r.tdPart(1) {
            case "applications": return try identityRequests(r)
            case "teams": return try trialTeams(r)
            case "letters": return try trialLetterDesk(r)
            case "appeals": return try trialAppeals(r)
            default: return nil
            }
        case "activities": return try trialEvents(r)
        case "bulletins": return try trialBulletins(r)
        case "admin" where r.tdPart(1) == "report-cases": return try trialReports(r)
        case "users", "posts":
            if r.path == "users/me/reports" || r.parts.last == "report" { return try trialReports(r) }
            return nil
        default: return nil
        }
    }

    func tdSave(_ key: String, _ row: TrialRow) {
        var list = rows(key)
        if let index = list.firstIndex(where: { $0.tdID == row.tdID }) { list[index] = row }
        else { list.insert(row, at: 0) }
        state[key] = list
    }

    func tdAccount(_ uid: String) -> Int64? {
        let value = uid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return rows("people").first { $0.tdText("publicUid").uppercased() == value && !value.isEmpty }?.tdID
    }

    func tdSchool(_ body: TrialRow) throws {
        guard person(who).tdInt("schoolId") == 1,
              body["expectedSchoolId"] == nil || body.tdInt("expectedSchoolId") == 1 else {
            throw deny("学校已变化，请重新打开编辑页")
        }
    }

    func tdReason(_ value: String, limit: Int = 180) throws {
        guard !value.isEmpty, value.count <= limit else { throw deny("请填写 1 到 \(limit) 字的说明") }
        let compact = value.filter { !$0.isWhitespace }
        guard compact.range(of: #"(?i)[0-9]{11,}|[\w.-]+@[\w.-]+|https?://"#, options: .regularExpression) == nil
        else { throw deny("请勿填写证件号码、联系方式或外部链接") }
    }

    private func trialTerm(user: Int64, role: CommunityRole, organization: String, statement: String) -> TrialRow {
        let p = person(user)
        let key = role.trialScope.lowercased()
        return [
            "id": nextID(), "account": user, "applicantUid": p.tdText("publicUid"), "schoolId": p.tdInt("schoolId"),
            "role": role.rawValue, "roleLabel": role.title, "organization": organization,
            "scopeType": role.trialScope, "scopeId": p.tdInt(key + "Id"), "scope": p.tdText(key),
            "statement": statement, "status": "PENDING", "createdAt": iso()
        ]
    }

    private func termScopeValid(_ term: TrialRow) -> Bool {
        guard let role = CommunityRole(rawValue: term.tdText("role")), term.tdInt("account") > 0,
              term.tdText("scopeType") == role.trialScope else { return false }
        let owner = person(term.tdInt("account"))
        return term.tdInt("schoolId") == 1 && owner.tdInt("schoolId") == 1 &&
            term.tdInt("scopeId") > 0 && term.tdInt("scopeId") == owner.tdInt(role.trialScope.lowercased() + "Id")
    }

    private func activeTerm(_ term: TrialRow, now: Date) -> Bool {
        term.tdText("status") == "APPROVED" && term.tdInt("grantId") > 0 &&
            (term.tdDate("expiresAt") ?? .distantPast) > now && termScopeValid(term)
    }

    func tdGrants(_ user: Int64) -> [TrialRow] {
        let now = Date()
        return rows("trialTerms").compactMap { term in
            guard term.tdInt("account") == user, activeTerm(term, now: now) else { return nil }
            return term.tdOnly(["role","roleLabel","scopeType","scopeId","expiresAt","organization"]).tdPlus([
                "id": term.tdInt("grantId"), "active": true, "scopeName": term.tdText("scope")
            ])
        }
    }

    private func organizations() -> [TrialRow] {
        let now = Date()
        return rows("trialTerms").compactMap { term in
            guard studentRoles.contains(term.tdText("role")), activeTerm(term, now: now) else { return nil }
            return term.tdOnly(["role","scope","scopeType","scopeId","schoolId","expiresAt","account","roleLabel"]).tdPlus([
                "id": term.tdInt("grantId"), "name": term.tdText("organization")
            ])
        }
    }

    private func currentSeats() -> [TrialRow] {
        let now = Date()
        return rows("trialSeats").filter { seat in
            ["ACTIVE","INVITED"].contains(seat.tdText("state")) && (seat.tdDate("expiresAt") ?? .distantPast) > now
        }
    }

    private func appointment(_ seat: TrialRow, team: TrialRow) -> TrialRow? {
        guard let job = rows("trialPositions").first(where: {
            $0.tdID == seat.tdInt("positionId") && $0.tdInt("teamId") == team.tdID && !$0.tdBool("archived")
        }) else { return nil }
        let holder = person(seat.tdInt("account"))
        guard holder.tdInt("schoolId") == team.tdInt("schoolId") else { return nil }
        let offered = job.tdList("powers")
        let held = seat.tdText("state") == "ACTIVE" ? seat.tdList("approved") : []
        let powers = offered.filter { held.contains($0) }
        let leader = person(team.tdInt("account"))
        let fields = ["id","teamId","positionId","state","version","reason","createdAt","expiresAt"]
        var result = seat.tdOnly(fields).tdPlus(holder.tdOnly(["nickname","avatarUrl"]))
        result["uid"] = holder.tdText("publicUid")
        result["leaderName"] = leader.tdText("nickname")
        result["teamName"] = team.tdText("name")
        result["title"] = job.tdText("title")
        result["offered"] = offered
        result["powers"] = powers
        result["positionVersion"] = job.tdInt("version")
        result["needsAcceptance"] = offered != powers
        if (team.tdDate("expiresAt") ?? .distantPast) < (seat.tdDate("expiresAt") ?? .distantPast) {
            result["expiresAt"] = team.tdText("expiresAt")
        }
        return result
    }

    func access(_ user: Int64) -> TrialRow {
        let grants = tdGrants(user)
        var scopes = [String: Set<String>]()
        if user == 4 {
            let skills = CommunityRole.allCases.flatMap(\.trialSkills) + ["post.feature","post.moderate","report.handle"]
            for code in skills { scopes[code] = ["PLATFORM"] }
        } else {
            for grant in grants {
                let scope = grant.tdText("scopeType") + ":" + String(grant.tdInt("scopeId"))
                for code in CommunityRole(rawValue: grant.tdText("role"))?.trialSkills ?? [] {
                    scopes[code, default: []].insert(scope)
                }
            }
        }
        let skills: [TrialRow] = scopes.keys.sorted().map { ["capability": $0, "scopes": scopes[$0]?.sorted() ?? []] }
        var duties = [TrialRow](), invitations = 0
        let seats = currentSeats().filter { $0.tdInt("account") == user }
        for team in organizations() {
            var duty = team.tdOnly(teamPublicKeys + ["scopeType","scopeId","schoolId"])
            if team.tdInt("account") == user {
                duty["leader"] = true
                duty["position"] = team.tdText("roleLabel")
                duty["powers"] = positionPowers
                duty["needsAcceptance"] = false
            } else {
                guard let seat = seats.first(where: { $0.tdInt("teamId") == team.tdID }),
                      let entry = appointment(seat, team: team) else { continue }
                if entry.tdBool("needsAcceptance") { invitations += 1 }
                guard !entry.tdList("powers").isEmpty else { continue }
                duty["leader"] = false
                duty["position"] = entry.tdText("title")
                duty = duty.tdPlus(entry.tdOnly(["powers","needsAcceptance","expiresAt"]))
            }
            duties.append(duty)
        }
        return ["platformRole": user == 4 ? "ADMIN" : "USER", "capabilities": skills,
                "grants": grants, "teams": duties, "positionInvites": invitations]
    }

    func tdCan(_ code: String) -> Bool {
        who == 4 || tdGrants(who).contains {
            CommunityRole(rawValue: $0.tdText("role"))?.trialSkills.contains(code) == true
        }
    }

    private func termView(_ term: TrialRow) -> TrialRow {
        var view = term.tdOnly(["id","role","roleLabel","organization","scope","statement","status",
                                "decision","expiresAt","createdAt"])
        if term.tdText("status") == "APPROVED" && !activeTerm(term, now: Date()) { view["status"] = "EXPIRED" }
        if who == 4 { view = view.tdPlus(term.tdOnly(["method","reference"])) }
        if who == 4 || term.tdInt("account") != who { view["applicantUid"] = term["applicantUid"] }
        return view
    }

    private func identityRequests(_ r: TrialRequest) throws -> TrialRow {
        let terms = rows("trialTerms")
        let canReview = tdCan("student.verify")
        let f = r.body
        func reviewable(_ term: TrialRow) -> Bool {
            guard canReview, term.tdInt("account") != who else { return false }
            return who == 4 || ["CLUB_LEAD","COLLEGE_UNION","MAJOR_REP"].contains(term.tdText("role"))
        }
        if r.method == "GET" {
            let summary = r.path == "governance/applications/summary"
            let mode = r.query["mode"] ?? "mine"
            guard canReview || (mode == "mine" && !summary) else { throw deny("你没有核验这类身份的权限") }
            let mine = !summary && mode == "mine"
            let records = terms.filter { mine ? $0.tdInt("account") == who : reviewable($0) }.map(termView)
            let pending = records.filter { $0.tdText("status") == "PENDING" }
            let active = records.filter { $0.tdText("status") == "APPROVED" }
            let expiring = active.filter { ($0.tdDate("expiresAt") ?? .distantFuture).timeIntervalSinceNow <= 30 * 86400 }
            if summary { return ["pending": pending.count, "active": active.count, "expiring": expiring.count] }
            guard let selected = ["pending": pending, "active": active, "mine": records, "expiring": expiring][mode]
            else { throw deny("请选择有效的申请列表") }
            return page(selected, r).tdPlus(["canReview": canReview])
        }
        guard r.method == "POST" else { throw deny("无法处理这项申请") }
        if r.path == "governance/applications" {
            try tdSchool(f)
            guard let role = CommunityRole(rawValue: f.tdText("role")) else { throw deny("请选择有效的校园身份") }
            let organization = f.tdTrim("organization"), statement = f.tdTrim("statement")
            try tdReason(organization, limit: 80)
            try tdReason(statement, limit: 300)
            if studentRoles.contains(role.rawValue) {
                let compact = organization.filter { !$0.isWhitespace && !$0.isNewline && $0 != "\u{200B}" }
                guard !["校方","官方","教务处","学校办公室","校长办公室","平台管理员"].contains(where: { compact.contains($0) })
                else { throw deny("请填写学生组织名称，不可冒用校方或平台身份") }
            }
            guard !terms.contains(where: {
                $0.tdInt("account") == who && $0.tdText("role") == role.rawValue &&
                    ($0.tdText("status") == "PENDING" || activeTerm($0, now: Date()))
            }) else { throw deny("已有该身份或正在等待核验") }
            let term = trialTerm(user: who, role: role, organization: organization, statement: statement)
            guard termScopeValid(term) else { throw deny("请先完善学校、学院和专业") }
            tdSave("trialTerms", term)
            if who != 4 { notify(4, title: "收到新的身份申请", text: organization + " · " + role.title) }
            return termView(term)
        }
        guard r.tdPart(3) == "decide", var term = terms.first(where: { $0.tdID == r.tdID(2) })
        else { throw deny("未找到这份申请") }
        let cmd = f.tdText("action"), reason = f.tdTrim("reason")
        let target = term.tdInt("account"), own = target == who
        guard ["CANCEL","SURRENDER"].contains(cmd) ? own : reviewable(term) else { throw deny("你不能处理这份申请") }
        try tdReason(reason)
        let result: String
        switch (term.tdText("status"), cmd) {
        case ("APPROVED","REVOKE"), ("APPROVED","SURRENDER"):
            guard activeTerm(term, now: Date()) else { throw deny("授权已失效") }
            result = "REVOKED"
        case ("PENDING","CANCEL"): result = "CANCELLED"
        case ("PENDING","REJECT"): result = "REJECTED"
        case ("PENDING","APPROVE"):
            let method = f.tdText("method"), reference = f.tdTrim("reference")
            try tdReason(reference, limit: 100)
            guard termScopeValid(term) else { throw deny("申请人的学校、学院或专业已变化") }
            guard reference.count >= 4, ["OFFICIAL_CHANNEL","SIGNED_LETTER","IN_PERSON"].contains(method),
                  term.tdText("role") != "SCHOOL_AUTHORITY" || method != "IN_PERSON"
            else { throw deny("请核对凭据编号和核验方式。校方代表需要公开渠道或书面授权函。") }
            guard let expiry = f.tdDate("expiresAt"), expiry > Date(),
                  expiry <= (ActivityTime.calendar.date(byAdding: .year, value: 1, to: Date()) ?? Date())
            else { throw deny("到期日须在未来一年内") }
            if who != 4 {
                guard tdGrants(who).contains(where: {
                    $0.tdText("role") == "STUDENT_UNION" && ($0.tdDate("expiresAt") ?? .distantPast) >= expiry
                }) else { throw deny("授权不能超过核验人的任期") }
            }
            guard !tdGrants(target).contains(where: { $0.tdText("role") == term.tdText("role") })
            else { throw deny("该同学已获得同类身份") }
            term["grantId"] = nextID()
            term["expiresAt"] = f.tdText("expiresAt")
            term["reference"] = reference
            term["method"] = method
            result = "APPROVED"
        default: throw deny("申请状态已变化，请刷新")
        }
        term["status"] = result
        term["decision"] = reason
        term["decidedAt"] = iso()
        term["reviewer"] = who
        tdSave("trialTerms", term)
        if !own {
            let verb = result == "APPROVED" ? "已授权" : result == "REVOKED" ? "已撤销" : "未通过"
            notify(target, title: term.tdText("roleLabel") + verb, text: reason)
        }
        return termView(term)
    }
}

extension TrialCampus {
    private func teamChange(_ id: Int64, _ status: String) -> TrialRow {
        let receipt: TrialRow = ["id": id, "state": status]
        let entry = receipt.tdPlus(["actor": who, "at": iso()])
        state["trialTeamAudit"] = Array(([entry] + rows("trialTeamAudit")).prefix(500))
        return receipt
    }

    private func trialTeams(_ r: TrialRequest) throws -> TrialRow {
        let teams = organizations()
        let get = r.method == "GET"
        if get && r.parts.count == 2 { return page(teams.map { $0.tdOnly(teamPublicKeys) }, r) }
        let live = currentSeats()
        if r.tdPart(2) == "appointments" {
            if get {
                let entries: [TrialRow] = live.compactMap { seat in
                    guard seat.tdInt("account") == who,
                          let team = teams.first(where: { $0.tdID == seat.tdInt("teamId") }) else { return nil }
                    return appointment(seat, team: team)
                }
                return page(entries, r)
            }
            guard r.method == "POST", let seat = live.first(where: { $0.tdID == r.tdID(3) }),
                  let team = teams.first(where: { $0.tdID == seat.tdInt("teamId") }),
                  let entry = appointment(seat, team: team) else { throw deny("这份邀请或任职已经失效") }
            return try decideSeat(seat, team: team, entry: entry, form: r.body)
        }
        guard let team = teams.first(where: { $0.tdID == r.tdID(2) }), team.tdInt("account") == who
        else { throw deny("只有本届组织负责人可以管理成员和职位") }
        let positions = rows("trialPositions").filter { $0.tdInt("teamId") == team.tdID && !$0.tdBool("archived") }
        let seats = live.filter { $0.tdInt("teamId") == team.tdID }
        switch (r.method, r.tdPart(3)) {
        case ("GET","members"): return page(seats.compactMap { appointment($0, team: team) }, r)
        case ("GET","positions"):
            return page(positions.map { job in
                let members = seats.filter { $0.tdInt("positionId") == job.tdID }
                let active = members.filter { $0.tdText("state") == "ACTIVE" }.count
                return job.tdPlus(["members": active, "invited": members.count - active])
            }, r)
        case ("POST","positions"): return try changePosition(r, team: team, jobs: positions, seats: seats)
        case ("POST","invite"): return try inviteMember(r.body, team: team, jobs: positions, seats: seats)
        default: throw deny("这项组织操作不可用")
        }
    }

    private func decideSeat(_ seat: TrialRow, team: TrialRow, entry: TrialRow, form: TrialRow) throws -> TrialRow {
        let command = form.tdText("action"), owner = team.tdInt("account"), holder = seat.tdInt("account")
        guard (command == "REVOKE" ? owner : holder) == who else { throw deny("无法替其他同学处理这份任职") }
        guard form.tdInt("version") == seat.tdInt("version"),
              form.tdInt("positionVersion") == entry.tdInt("positionVersion")
        else { throw deny("分工已变化，请重新查看后再确认") }
        var changed = seat
        let result: String, label: String
        switch command {
        case "ACCEPT" where entry.tdBool("needsAcceptance"):
            guard !blocked(owner) else { throw deny("目前不能接受这份邀请") }
            changed["approved"] = entry.tdList("offered")
            changed["acceptedAt"] = iso()
            result = "ACTIVE"
            label = "同学已确认接任"
        case "DECLINE" where seat.tdText("state") == "INVITED":
            result = "DECLINED"
            label = "同学婉拒了邀请"
        case "LEAVE" where seat.tdText("state") == "ACTIVE":
            result = "LEFT"
            label = "同学已离任"
        case "REVOKE":
            try tdReason(form.tdTrim("reason"), limit: 120)
            changed["endReason"] = form.tdTrim("reason")
            result = "REVOKED"
            label = seat.tdText("state") == "INVITED" ? "任职邀请已撤回" : "本次任职已结束"
        default: throw deny("任职信息已变化，请刷新后重试")
        }
        if result != "ACTIVE" { changed["endedAt"] = iso() }
        changed["state"] = result
        changed["version"] = seat.tdInt("version") + 1
        tdSave("trialSeats", changed)
        let description = command == "REVOKE" ? form.tdTrim("reason") : entry.tdText("nickname")
        notify(command == "REVOKE" ? holder : owner, title: label,
               text: team.tdText("name") + " · " + entry.tdText("title") + " · " + description)
        return teamChange(seat.tdID, result)
    }

    private func changePosition(_ r: TrialRequest, team: TrialRow, jobs: [TrialRow], seats: [TrialRow]) throws -> TrialRow {
        let f = r.body
        let previous = jobs.first { $0.tdID == r.tdID(4) }
        if r.parts.count > 4 {
            guard let job = previous, job.tdInt("version") == f.tdInt("version") else { throw deny("职位已变化，请刷新") }
            if f.tdText("action") == "ARCHIVE" {
                guard !seats.contains(where: { $0.tdInt("positionId") == job.tdID })
                else { throw deny("请先结束该职位的任职和邀请") }
                tdSave("trialPositions", job.tdPlus(["version": job.tdInt("version") + 1, "archived": true]))
                return teamChange(job.tdID, "ARCHIVED")
            }
            guard f.tdText("action") == "EDIT" else { throw deny("请选择有效的职位操作") }
        } else if jobs.count >= 20 { throw deny("每届最多设置 20 个职位，请先归档空缺职位") }
        let title = f.tdTrim("title")
        try tdReason(title, limit: 24)
        let compact = title.replacingOccurrences(of: #"[\s\p{Cf}]+"#, with: "", options: .regularExpression)
        let reserved = ["校方","官方","管理员","校长","审核员","教务处","认证","平台","会长","负责人"]
        guard !compact.isEmpty, !reserved.contains(where: { compact.contains($0) }) else {
            throw deny("请用具体分工命名，例如报名值班")
        }
        guard !jobs.contains(where: { $0.tdID != previous?.tdID && $0.tdText("title").lowercased() == title.lowercased() })
        else { throw deny("这个职位名称已被使用") }
        let requested = f.tdList("powers")
        let selected = positionPowers.filter { requested.contains($0) }
        guard !selected.isEmpty, selected.count == requested.count else { throw deny("请至少选择一项有效工作") }
        guard selected.contains("ROSTER") || (!selected.contains("REVIEW") && !selected.contains("DISQUALIFY"))
        else { throw deny("审核报名和取消资格需要同时开通名单权限") }
        let id = previous?.tdID ?? nextID()
        let version = (previous?.tdInt("version") ?? 0) + 1
        if let previous, previous.tdList("powers") != selected {
            // Persist the intersection even if a subsequent edit restores a power.
            // A previously withdrawn power always needs a fresh acceptance.
            var all = rows("trialSeats")
            for i in all.indices where all[i].tdInt("positionId") == id && all[i].tdInt("teamId") == team.tdID {
                guard seats.contains(where: { $0.tdID == all[i].tdID }) else { continue }
                let kept = selected.filter { all[i].tdList("approved").contains($0) }
                all[i]["approved"] = kept
                let newVersion = all[i].tdInt("version") + 1
                all[i]["version"] = newVersion
                let note = kept == selected ? "的工作范围已缩小。" : "的工作有变化，请确认新增权限。"
                notify(all[i].tdInt("account"), title: "职位权限已调整", text: team.tdText("name") + " · " + title + note)
            }
            state["trialSeats"] = all
        }
        tdSave("trialPositions", ["id": id, "teamId": team.tdID, "title": title, "version": version, "powers": selected])
        return teamChange(id, previous == nil ? "CREATED" : "UPDATED")
    }

    private func inviteMember(_ f: TrialRow, team: TrialRow, jobs: [TrialRow], seats: [TrialRow]) throws -> TrialRow {
        guard let user = tdAccount(f.tdTrim("userUid")), user != who, !blocked(user),
              person(user).tdInt("schoolId") == team.tdInt("schoolId")
        else { throw deny("请选择一位可邀请的本校同学") }
        guard let job = jobs.first(where: { $0.tdID == f.tdInt("positionId") }),
              job.tdInt("version") == f.tdInt("positionVersion") else { throw deny("职位已变化，请刷新后重试") }
        try tdReason(f.tdTrim("reason"), limit: 120)
        guard let end = f.tdDate("expiresAt"), let term = team.tdDate("expiresAt"), end > Date(), end <= term
        else { throw deny("任期须在组织负责人的任期内") }
        guard seats.count < 200, !seats.contains(where: { $0.tdInt("account") == user })
        else { throw deny("名额已满，或对方已在任或待接任") }
        let recentlyDeclined = rows("trialSeats").contains {
            $0.tdInt("account") == user && $0.tdInt("teamId") == team.tdID &&
                ["LEFT","DECLINED"].contains($0.tdText("state")) &&
                ($0.tdDate("endedAt") ?? Date.distantPast).timeIntervalSinceNow > -86400
        }
        guard !recentlyDeclined else { throw deny("请尊重对方的选择，24 小时后再邀请") }
        let id = nextID()
        tdSave("trialSeats", [
            "id": id, "account": user, "teamId": team.tdID, "positionId": job.tdID, "state": "INVITED",
            "version": 1, "reason": f.tdTrim("reason"), "expiresAt": f.tdText("expiresAt"),
            "createdAt": iso(), "approved": [String]()
        ])
        notify(user, title: "收到任职邀请", text: team.tdText("name") + " 邀请你担任「" + job.tdText("title") + "」。前往「我的」查看分工。")
        return teamChange(id, "INVITED")
    }
}

// A bulletin owns immutable editions. Each reader has independent progress and
// follow state, so a revised edition can ask previously finished readers to check again.
extension TrialCampus {
    private var bulletinDay: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = ActivityTime.zone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }

    private func seedTrialBulletins() {
        func notice(_ n: Int, _ hours: Int, _ title: String, _ source: String, _ audience: String,
                    _ steps: String, _ evidence: String, status: String = "ACTIVE") -> TrialRow {
            let key = String(format: "10000000-0000-4000-8000-%012d", n)
            let stamp = TimeInterval(hours < 0 ? -9 * 86400 : -86400 + n * 60)
            let publisher = n == 4 ? "考试中心" : n == 5 ? "青岚大学学生会" : "青岚校园报"
            let origin = n == 4 ? "AUTHORITY" : "EDITOR"
            let current: TrialRow = [
                "id": key, "title": title, "audience": audience, "instructions": steps, "sourceName": source,
                "evidence": evidence, "state": status, "origin": origin, "version": n == 4 ? 2 : 1,
                "publisherKind": n == 5 ? "STUDENT" : origin, "publisherName": publisher,
                "recordedAt": iso(stamp), "publishedOn": bulletinDay.string(from: Date().addingTimeInterval(stamp)),
                "importance": n == 4 ? "HIGH" : "NORMAL", "deadline": iso(Double(hours * 3600)),
                "changeNote": n == 4 ? "补充了信息核对入口和反馈方式" : "首次整理",
                "informational": status == "INFO", "sourceUrl": "https://campus.example.invalid/notice/\(n)"
            ]
            var versions = [current]
            if n == 4 { versions.append(current.tdPlus(["version": 1, "recordedAt": iso(stamp - 7200), "changeNote": "首次整理"])) }
            return ["key": key, "versions": versions, "followers": n == 4 ? [Int64(6)] : []]
        }
        state["trialBulletins"] = [
            notice(6, 6, "夜间返校班车加开，开放预约", "后勤服务中心", "从东校区返回主校区的同学",
                   "在校园交通服务中选择出发日期和上车点，预约成功后凭校园卡乘车。", "仅限加开班次，常规班车照常运行。"),
            notice(4, 36, "英语四级报名资格核对", "教务处 · 考试中心", "准备参加本轮四级考试的在校生",
                   "登录教务系统，打开「考试报名 → 资格查询」，核对学籍和报考校区。如有误，请在截止前联系学院教务办。",
                   "本轮只核对资格，正式报名另行公布。是否允许大一报考以本校当期安排为准。"),
            notice(3, 120, "期末周延长自习室开放时间", "图书馆", "全体在校生",
                   "在图书馆预约系统选择期末延时座位。离开前请签退。", "仅学习中心开放延时座位，其他阅览室按原时间闭馆。"),
            notice(5, 720, "夜间自习，哪些楼还开着？", "校园服务中心", "在校自习的同学",
                   "图书馆闭馆后，可前往东区学习中心。二楼有电源和饮水机。", "如遇检修，以楼内公告为准。", status: "INFO"),
            notice(2, 312, "春季实习双选会预约", "就业指导中心", "有实习、求职需求的同学",
                   "在就业服务系统查看岗位和企业，按场次预约。", "企业名单仍在更新，请留意就业指导中心原文。", status: "REVIEW"),
            notice(1, -120, "本学期普通话水平测试信息确认", "语言文字中心", "已提交本学期测试申请的同学",
                   "报名记录可在测试系统查看，错过确认的同学请留意下一期。", "确认截止后不再接受本批次资料更新。")
        ]
    }

    private func bulletinPermissions() -> TrialRow {
        let edit = tdCan("post.validity")
        let grants = tdGrants(who)
        let official = grants.contains { $0.tdText("role") == "SCHOOL_AUTHORITY" }
        let publishers: [TrialRow] = grants.compactMap { grant in
            guard edit else { return nil }
            let kind: String
            switch grant.tdText("role") {
            case "SCHOOL_AUTHORITY": kind = "AUTHORITY"
            case "SCHOOL_EDITOR": kind = "EDITOR"
            case "STUDENT_UNION","CLUB_LEAD": kind = "STUDENT"
            default: return nil
            }
            guard (kind == "AUTHORITY") == official else { return nil }
            return ["grantId": grant.tdID, "kind": kind, "name": grant.tdText("organization")]
        }
        return ["canEdit": edit, "authority": official, "publishers": publishers]
    }

    private func bulletinReaders(_ record: TrialRow) -> [Int64] {
        (record["followers"] as? [NSNumber] ?? []).map(\.int64Value)
    }

    private func bulletinItem(_ record: TrialRow, edit: Bool) throws -> TrialRow {
        guard var item = (record["versions"] as? [TrialRow])?.first else { throw deny("未找到通知") }
        let status = item.tdText("state")
        if ["ACTIVE","INFO"].contains(status), (item.tdDate("deadline") ?? .distantPast) <= Date() {
            item["state"] = status == "INFO" ? "REVIEW" : "EXPIRED"
        }
        if status == "WITHDRAWN" && !edit {
            item["title"] = "已撤回的通知"
            for key in ["audience","instructions","evidence","sourceName","sourceUrl","publisherName"] { item[key] = "" }
        }
        let reports = (record["reports"] as? [TrialRow] ?? []).filter { $0.tdInt("version") == item.tdInt("version") }
        let progress = (record["progress"] as? [TrialRow] ?? []).first { $0.tdInt("account") == who } ?? TrialRow()
        item["following"] = bulletinReaders(record).contains(who)
        item["reported"] = reports.contains { $0.tdInt("account") == who }
        item["feedbackCount"] = edit ? reports.count : 0
        item["progressRevision"] = progress.tdInt("revision")
        return item.tdPlus(progress.tdOnly(["completedVersion","completedAt"]))
    }

    private func bulletinList(_ r: TrialRequest, rights: TrialRow) throws -> TrialRow {
        let edit = rights.tdBool("canEdit")
        guard let shelf = BulletinShelf(rawValue: r.query["shelf"] ?? "ALL"), shelf != .feedback || edit
        else { throw deny("当前不能查看这个通知分类") }
        let search = r.body.tdTrim("text")
        let now = Date()
        var items = [SchoolBulletin](), lookup = [String:TrialRow]()
        for record in rows("trialBulletins") {
            let row = try bulletinItem(record, edit: edit)
            let item = try JSONDecoder().decode(SchoolBulletin.self, from: JSONSerialization.data(withJSONObject: row))
            if !search.isEmpty && ((!edit && item.state == "WITHDRAWN") || !item.matches(search)) { continue }
            items.append(item)
            lookup[item.id] = row
        }
        items.sort {
            if shelf == .due && $0.deadline != $1.deadline { return $0.deadline < $1.deadline }
            if $0.recordedAt == $1.recordedAt { return $0.id > $1.id }
            return $0.recordedAt > $1.recordedAt
        }
        let visible = shelf.readingOrder(items, at: now, searching: !search.isEmpty).compactMap { lookup[$0.item.id] }
        return page(visible, r.tdPaging).tdPlus(rights)
    }

    private func newEdition(_ form: TrialRow, rights: TrialRow, key: String, version: Int64) throws -> TrialRow {
        try tdSchool(form)
        guard rights.tdBool("canEdit") else { throw deny("当前身份无法发布通知") }
        guard version == form.tdInt("version") else { throw deny("通知已有新版本，请先核对") }
        let fields = ["title","audience","instructions","evidence","sourceName","sourceUrl","changeNote"]
        let status = form.tdText("state")
        guard fields.allSatisfy({ !form.tdTrim($0).isEmpty }), BulletinDraft.source(form.tdText("sourceUrl")) != nil,
              ["ACTIVE","INFO","REVIEW","WITHDRAWN"].contains(status),
              ["NORMAL","HIGH"].contains(form.tdText("importance")) else { throw deny("请核对通知内容和 HTTPS 原文地址") }
        guard let date = bulletinDay.date(from: form.tdText("publishedOn")), date <= Date(),
              let due = form.tdDate("deadline"), !["ACTIVE","INFO"].contains(status) || due > Date()
        else { throw deny("请核对原文日期及办理或复核时间") }
        let publishers = rights["publishers"] as? [TrialRow] ?? []
        let kind = rights.tdBool("authority") ? "AUTHORITY" : "EDITOR"
        let signature: TrialRow?
        if form["publisherGrantId"] != nil {
            guard let current = publishers.first(where: { $0.tdInt("grantId") == form.tdInt("publisherGrantId") })
            else { throw deny("原署名已失效，请重新选择") }
            signature = current
        } else {
            let defaults = publishers.filter { $0.tdText("kind") == kind }
            signature = defaults.count == 1 ? defaults.first : nil
        }
        var edition = form.tdOnly(fields + ["publishedOn","deadline","state","importance"])
        edition["publisherKind"] = signature?.tdText("kind") ?? kind
        edition["publisherName"] = signature?["name"]
        return edition.tdPlus(["id": key, "version": version + 1, "recordedAt": iso(),
                               "origin": kind, "informational": status == "INFO"])
    }

    private func trialBulletins(_ r: TrialRequest) throws -> TrialRow {
        let rights = bulletinPermissions()
        let key = r.tdPart(1)
        if r.path == "bulletins" || r.path == "bulletins/search" { return try bulletinList(r, rights: rights) }
        let edit = rights.tdBool("canEdit")
        var records = rows("trialBulletins")
        let found = records.first { $0.tdText("key") == key }
        let writing = r.method == "PUT" && r.parts.count == 2
        guard found != nil || (writing && UUID(uuidString: key) != nil && r.body.tdInt("version") == 0)
        else { throw deny("未找到这份通知") }
        var record: TrialRow = found ?? ["key":key]
        var editions = record["versions"] as? [TrialRow] ?? []
        let version = editions.first?.tdInt("version") ?? 0
        let form = r.body
        if writing {
            let copy = try newEdition(form, rights: rights, key: key, version: version)
            editions.insert(copy, at: 0)
            record["versions"] = editions
            for user in bulletinReaders(record) where user != who {
                notify(user, title: "关注的校园通知有变更", text: copy.tdText("title") + " · " + copy.tdText("changeNote"))
            }
        } else {
            let old = try bulletinItem(record, edit: edit)
            switch (r.method, r.tdPart(2)) {
            case ("GET",""): break
            case ("PUT","follow"):
                let on = r.query["enabled"] == "true"
                guard !on || ["ACTIVE","INFO"].contains(old.tdText("state")) else { throw deny("只有有效通知可开启提醒") }
                var following = bulletinReaders(record).filter { $0 != who }
                if on { following.append(who) }
                record["followers"] = following
            case ("PUT","progress"):
                guard version == form.tdInt("version"), form["revision"] != nil,
                      old.tdInt("progressRevision") == form.tdInt("revision"),
                      !form.tdBool("completed") || old.tdText("state") == "ACTIVE" else { throw deny("请核对最新通知和个人办理状态") }
                var progress = (record["progress"] as? [TrialRow] ?? []).filter { $0.tdInt("account") != who }
                var next: TrialRow = ["account": who, "revision": form.tdInt("revision") + 1]
                if form.tdBool("completed") { next["completedVersion"] = version; next["completedAt"] = iso() }
                progress.append(next)
                record["progress"] = progress
            case ("POST","feedback"):
                guard version == form.tdInt("version"), old.tdText("state") != "WITHDRAWN" else {
                    throw APIError.server(code:"STATE_CONFLICT",message:"通知已更新或撤回，请重新核对",status:409)
                }
                guard !form.tdTrim("message").isEmpty,
                      form.tdText("message").utf16.count <= BulletinFeedbackDraft.limit else {
                    throw deny("请填写 400 字以内的反馈")
                }
                var feedback = (record["reports"] as? [TrialRow] ?? []).filter {
                    $0.tdInt("account") != who || $0.tdInt("version") != version
                }
                feedback.insert(["account": who, "message": form.tdTrim("message"), "version": version], at: 0)
                record["reports"] = feedback
            default: throw deny("这项通知操作不可用")
            }
        }
        if r.method != "GET" {
            records.removeAll { $0.tdText("key") == key }
            records.insert(record, at: 0)
            state["trialBulletins"] = records
        }
        let current = try bulletinItem(record, edit: edit)
        var historyKeys = ["version","changeNote","state","recordedAt","origin","publisherKind"]
        if edit || current.tdText("state") != "WITHDRAWN" { historyKeys.append("publisherName") }
        let reports = (record["reports"] as? [TrialRow] ?? []).filter { edit && $0.tdInt("version") == current.tdInt("version") }
        return rights.tdPlus(["current":current, "revisions":editions.map { $0.tdOnly(historyKeys) },
                              "feedback":reports.map { $0.tdText("message") }])
    }
}
