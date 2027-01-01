import Foundation

private let reviewWindow: TimeInterval = 15 * 60
private let reportOpenStates = ["PENDING", "IN_PROGRESS"]

extension TrialCampus {
    func seedTrialLetters() {
        let samples: [(Int64, String, String, String)] = [
            (6, "给深夜还亮着的那扇窗", "那晚我抱着电脑走出实验楼，抬头看见对面还有一盏灯。原来还有人和我一样，在为明天的答辩紧张。祝我们都顺利。", "祝福"),
            (2, "致帮我捡起一地画笔的你", "那天的台阶有点滑。谢谢你蹲在雨里，陪我把滚下去的画笔一支一支找回来。", "感谢"),
            (7, "致合唱团的老朋友", "回过头看，留在我手机里最多的是排练散场时的天空。下一场音乐会，我们还坐在一起吧。", "相遇")
        ]
        let letters: [TrialRow] = samples.enumerated().map { index, item in
            ["id": nextID(), "targetId": nextID(), "account": item.0, "title": item.1, "content": item.2,
             "tags": [LetterStamp.topic, item.3], "state": "waiting", "version": 1,
             "submittedAt": iso(TimeInterval(-2640 + index * 1020))]
        }
        state["trialLetters"] = letters
    }

    func queueLetter(id: Int64, body: TrialRow) {
        withdrawLetter(id: id)
        let envelope = body.tdOnly(["title","content","tags","images","anonymous"]).tdPlus([
            "id": nextID(), "targetId": id, "account": who, "submittedAt": iso(),
            "state": "waiting", "version": 1
        ])
        tdSave("trialLetters", envelope)
    }

    func withdrawLetter(id: Int64) {
        for item in rows("trialLetters") where item.tdInt("targetId") == id && item.tdInt("account") == who {
            guard ["waiting","held","escalated"].contains(item.tdText("state")) else { continue }
            tdSave("trialLetters", item.tdPlus(["state": "withdrawn", "version": item.tdInt("version") + 1]))
            for ticket in rows("trialCases") where ticket.tdInt("letterId") == item.tdID {
                tdSave("trialCases", ticket.tdPlus(["status": "RESOLVED", "resolution": "HANDLED",
                       "resolutionNote": "投稿已撤回", "handledAt": iso(), "version": ticket.tdInt("version") + 1]))
            }
        }
    }

    // The unclaimed queue never contains text, image references or sender identities.
    private func letterTray(_ item: TrialRow, now: Date) -> String? {
        guard item.tdInt("account") != who else { return nil }
        switch item.tdText("state") {
        case "waiting": return "waiting"
        case "held":
            if (item.tdDate("holdUntil") ?? .distantPast) <= now { return "waiting" }
            return item.tdInt("reviewer") == who ? "held" : nil
        case "done":
            guard item.tdInt("reviewer") == who,
                  (item.tdDate("decidedAt") ?? .distantPast) >= now.addingTimeInterval(-30 * 86400) else { return nil }
            return "done"
        default: return nil
        }
    }

    private func settleLetter(_ letter: TrialRow, approve: Bool, reason: String) {
        let owner = letter.tdInt("account"), post = letter.tdInt("targetId")
        let result = approve ? "APPROVED" : "REMOVED"
        tdSave("trialLetters", letter.tdPlus(["state": "done", "reviewer": who, "result": result,
               "decidedAt": iso(), "version": letter.tdInt("version") + 1]))
        if approve {
            publishLetter(title: letter.tdText("title"), text: letter.tdText("content"), owner: owner, id: post)
            notify(owner, title: "来信已刊登", text: "现在可以在表白墙查看这封信了。")
        } else {
            change("posts", id: post) { $0["status"] = "hidden" }
            addAppeal(caseID: letter.tdID, type: "POST", target: post, author: owner,
                      text: letter.tdText("content"), letter: letter.tdID)
            notify(owner, title: "来信未刊登", text: reason + "。可修改后重新投稿，或在安全中心申请独立复核。")
        }
    }

    func trialLetterDesk(_ r: TrialRequest) throws -> TrialRow {
        guard tdCan("letter.review") else { throw deny("你没有表白墙审核权限") }
        let now = Date()
        let letters = rows("trialLetters")
        let held = letters.filter { letterTray($0, now: now) == "held" }
        if r.method == "GET" && r.path == "governance/letters/summary" {
            var counts: TrialRow = [
                "waiting": letters.filter { letterTray($0, now: now) == "waiting" }.count, "held": held.count,
                "handled": letters.filter { letterTray($0, now: now) == "done" }.count
            ]
            counts["firstDeadline"] = held.map { $0.tdText("holdUntil") }.min()
            return counts
        }
        if r.method == "GET" && r.parts.count == 2 {
            let mode = r.query["mode"] ?? "waiting"
            let envelopes: [TrialRow] = letters.compactMap { item in
                guard letterTray(item, now: now) == mode else { return nil }
                var result = item.tdOnly(["id","version","submittedAt"])
                result["state"] = mode
                if mode == "held" { result = result.tdPlus(item.tdOnly(["holdUntil","title","content","tags","images"])) }
                if mode == "done" { result = result.tdPlus(item.tdOnly(["result","decidedAt"])) }
                return result
            }
            return page(envelopes, r).tdPlus(["leaseMinutes": 15])
        }
        guard r.method == "PUT", let item = letters.first(where: { $0.tdID == r.tdID(2) }),
              item.tdInt("version") == r.body.tdInt("version"), let tray = letterTray(item, now: now)
        else { throw deny("这封信已变化，请刷新后重试") }
        let action = r.body.tdText("action")
        var changed = item.tdPlus(["version": item.tdInt("version") + 1])
        if action == "CLAIM" {
            guard tray == "waiting" else { throw deny("这封信已被领取") }
            guard held.count < 3 else { throw deny("请先处理或交还手中的三封信") }
            changed["reviewer"] = who
            changed["state"] = "held"
            changed["holdUntil"] = iso(reviewWindow)
        } else {
            guard tray == "held" else { throw deny("领取已过期，请重新领取") }
            switch action {
            case "RELEASE", "ESCALATE":
                changed["reviewer"] = nil
                changed["holdUntil"] = nil
                changed["state"] = action == "RELEASE" ? "waiting" : "escalated"
                if action == "ESCALATE" {
                    let ticket: TrialRow = [
                        "id": nextID(), "letterId": item.tdID, "targetType": "POST", "targetId": item.tdInt("targetId"),
                        "authorId": item.tdInt("account"), "snapshot": item.tdText("content"),
                        "targetStatus": "pending", "status": "PENDING", "version": 1,
                        "firstReportedAt": iso(), "lastReportedAt": iso()
                    ]
                    tdSave("trialCases", ticket)
                    trialReviewHint(ticket)
                }
            case "APPROVE":
                settleLetter(item, approve: true, reason: "")
                return ["state": "APPROVED"]
            case "RETURN":
                guard let category = LetterReturn(rawValue: r.body.tdText("category")) else { throw deny("请选择退回原因") }
                settleLetter(item, approve: false, reason: category.detail)
                return ["state": "RETURNED"]
            default: throw deny("无法处理这封来信")
            }
        }
        tdSave("trialLetters", changed)
        return ["state": action]
    }

    private func addAppeal(caseID: Int64, type: String, target: Int64, author: Int64, text: String, letter: Int64 = 0) {
        tdSave("trialAppeals", [
            "id": caseID, "caseId": caseID, "account": author, "handler": who, "letterId": letter,
            "targetType": type, "targetId": target, "excerpt": String(text.prefix(150)),
            "status": "ELIGIBLE", "removedAt": iso()
        ])
    }

    func trialAppeals(_ r: TrialRequest) throws -> TrialRow {
        try tdSchool([:])
        let review = tdCan("report.handle")
        let entries = rows("trialAppeals")
        func independent(_ appeal: TrialRow) -> Bool {
            review && appeal.tdInt("handler") != who && appeal.tdInt("account") != who &&
                !rows("trialReports").contains(where: { $0.tdInt("caseId") == appeal.tdInt("caseId") && $0.tdInt("account") == who }) &&
                appeal.tdText("status") == "PENDING"
        }
        func record(_ appeal: TrialRow) -> TrialRow {
            appeal.tdOnly(["caseId","targetType","excerpt","status","statement","decision","removedAt","submittedAt","reviewedAt"])
        }
        if r.method == "GET" {
            let queue = r.query["queue"] == "true"
            guard !queue || review else { throw deny("没有独立复核权限") }
            let visible = entries.filter { queue ? independent($0) : $0.tdInt("account") == who }
            return page(visible.map(record), r).tdPlus(["canReview": review])
        }
        guard r.method == "POST", var item = entries.first(where: { $0.tdID == r.tdID(2) })
        else { throw deny("未找到这份申诉") }
        if r.parts.count == 3 {
            guard item.tdInt("account") == who, item.tdText("status") == "ELIGIBLE" else { throw deny("此项暂时无法申诉") }
            let statement = r.body.tdTrim("statement")
            try tdReason(statement, limit: 500)
            item["statement"] = statement
            item["submittedAt"] = iso()
            item["status"] = "PENDING"
        } else {
            guard r.tdPart(3) == "decide", independent(item), ["RESTORE","UPHOLD"].contains(r.body.tdText("action"))
            else { throw deny("申诉须由另一位有权限的同学处理") }
            let reason = r.body.tdTrim("reason"), restore = r.body.tdText("action") == "RESTORE"
            try tdReason(reason, limit: 500)
            if restore {
                let key = item.tdText("targetType") == "POST" ? "posts" : "comments"
                let target = item.tdInt("targetId")
                let existing = rows(key).first { $0.tdID == target }
                guard existing == nil || existing?.tdText("status") == "hidden" else { throw deny("原内容已变化，请重新核对") }
                if let letter = rows("trialLetters").first(where: { $0.tdID == item.tdInt("letterId") }) {
                    settleLetter(letter, approve: true, reason: reason)
                } else {
                    guard existing != nil else { throw deny("原内容已删除，无法恢复") }
                    change(key, id: target) { $0["status"] = "published" }
                }
            }
            item["status"] = restore ? "RESTORED" : "UPHELD"
            item["decision"] = reason
            item["reviewedAt"] = iso()
            notify(item.tdInt("account"), title: restore ? "申诉通过，内容已恢复" : "申诉已复核，维持原处理", text: reason)
        }
        tdSave("trialAppeals", item)
        return record(item)
    }
}

extension TrialCampus {
    private func submitTrialReport(_ r: TrialRequest) throws -> Any {
        try tdSchool(r.body)
        guard r.parts.last == "report", (r.tdPart(0) == "users" ? r.parts.count == 3 :
                (r.tdPart(1) == "comments" ? r.parts.count == 4 : r.parts.count == 3)),
              r.body.tdText("detail").utf16.count <= 500 else { throw deny("请核对举报对象与说明字数") }
        let pictures = try validatedTrialEvidence(r.body)
        let type: String, target: Int64, owner: Int64, text: String
        guard let category = ReportCategory(rawValue: r.body.tdText("category")) else { throw deny("请选择举报原因") }
        if r.tdPart(0) == "users" {
            guard let user = tdAccount(r.tdPart(1)), r.tdPart(1) != "00000000",
                  person(user).tdInt("schoolId") == person(who).tdInt("schoolId") else { throw deny("未找到这位同学") }
            type = "USER"
            target = user
            owner = user
            text = person(user).tdText("nickname")
        } else {
            let comment = r.tdPart(1) == "comments"
            let key = comment ? "comments" : "posts"
            target = r.tdID(comment ? 2 : 1)
            guard let row = rows(key).first(where: { $0.tdID == target }), row.tdText("status") == "published",
                  visiblePost(comment ? row.tdInt("postId") : target) != nil else { throw deny("该内容已不可见") }
            type = comment ? "COMMENT" : "POST"
            owner = row.tdInt("authorId")
            text = String(((comment ? "" : row.tdText("title") + "\n") + row.tdText("content")).prefix(600))
        }
        guard owner > 0, owner != who, !blocked(owner) else { throw deny("无法举报这项内容") }
        let open = rows("trialCases").first {
            $0.tdText("targetType") == type && $0.tdInt("targetId") == target && reportOpenStates.contains($0.tdText("status"))
        }
        var ticket: TrialRow = open ?? [
            "id": nextID(), "targetType": type, "targetId": target, "authorId": owner, "snapshot": text,
            "targetStatus": type == "USER" ? "active" : type == "COMMENT" ? "visible" : "published",
            "firstReportedAt": iso(), "status": "PENDING", "version": 0, "schoolId": 1
        ]
        func receipt(_ row: TrialRow) -> Any {
            if type == "USER" { return row.tdID }
            return row.tdOnly(["id","status"])
        }
        let matching = Set(rows("trialCases").filter { $0.tdText("targetType") == type && $0.tdInt("targetId") == target }.map(\.tdID))
        if let prior = rows("trialReports").first(where: { matching.contains($0.tdInt("caseId")) && $0.tdInt("account") == who }) {
            return receipt(prior)
        }
        let linked = rows("trialReports").flatMap { ($0["evidenceIds"] as? [NSNumber] ?? []).map(\.int64Value) }
        guard Set(linked).isDisjoint(with:pictures) else { throw deny("请重新上传本次举报的证据图") }
        if ticket.tdInt("assignee") == who {
            for field in ["assignee","assigneeUid","assigneeNickname","claimedAt"] { ticket[field] = nil }
            ticket["status"] = "PENDING"
        }
        ticket["snapshot"] = text
        ticket["lastReportedAt"] = iso()
        if open != nil { ticket["version"] = ticket.tdInt("version") + 1 }
        tdSave("trialCases", ticket)
        let report: TrialRow = [
            "id": nextID(), "caseId": ticket.tdID, "account": who, "evidenceIds": pictures,
            "category": category.rawValue, "categoryLabel": category.title, "source": "USER", "targetType": type,
            "status": ticket.tdText("status"), "result": "已受理，等待审核", "createdAt": iso(), "excerpt": text,
            "detail": String(r.body.tdTrim("detail").prefix(500))
        ]
        tdSave("trialReports", report)
        trialReviewHint(ticket)
        return receipt(report)
    }

    private func trialReportView(_ ticket: TrialRow) -> TrialRow {
        var item = ticket
        let reports = rows("trialReports").filter { $0.tdInt("caseId") == ticket.tdID }
        let groups = Dictionary(grouping: reports) { $0.tdText("category") }
        var categories: [TrialRow] = groups.keys.sorted().map { code in
            ["category": code, "label": ReportCategory(rawValue: code)?.title ?? "其他问题", "count": groups[code]?.count ?? 0]
        }
        if item.tdInt("letterId") > 0 {
            categories.append(["category": "filter:letter", "label": "表白墙转交复核", "count": 1])
        } else if ticket.tdText("targetType") == "USER" {
            let owner = person(ticket.tdInt("authorId"))
            item["targetUserUid"] = owner["publicUid"]
            item["targetUserNickname"] = owner["nickname"]
        }
        item["reportCount"] = reports.count
        item["categories"] = categories
        item["severity"] = ReportSeverity.highest(categories.map { $0.tdText("category") }).rawValue
        if ticket.tdText("targetType") != "USER" {
            item["targetUserUid"] = nil
            item["targetUserNickname"] = nil
            let post = ticket.tdText("targetType") == "POST"
            if let original = trFind(post ? "posts" : "comments",ticket.tdInt("targetId")) {
                let status = original.tdText("status")
                if post { item["targetStatus"] = status == "hidden" ? "removed" : status }
                else { item["targetStatus"] = status == "published" ? "visible" : status }
            } else if ticket.tdInt("letterId") == 0 { item["targetStatus"] = "deleted" }
        }
        if ticket.tdText("targetType") == "POST",
           item.tdText("targetStatus") != "published" || ticket.tdInt("letterId") > 0 ||
            reports.isEmpty || reports.contains(where: { $0.tdText("source") != "USER" || $0.tdText("category").hasPrefix("filter:") }) {
            item["snapshot"] = nil
        }
        item["authorId"] = nil
        item["letterId"] = nil
        item["assignee"] = nil
        item["handledBy"] = nil
        return item
    }

    // A report about an older edition never grants access to a new manuscript.
    // Original trial letters may predate their PO; the current escalated envelope
    // is authoritative in that case and must still be tied to the same author.
    private func readableReportPost(_ ticket:TrialRow) -> TrialRow? {
        guard let post = trialReviewPost(ticket) else { return nil }
        let status = post.tdText("status")
        if status == "pending" {
            guard reportOpenStates.contains(ticket.tdText("status")),
                  ticket.tdText("targetStatus") == "pending",
                  (ticket.tdText("status") == "PENDING" ? ticket.tdInt("assignee") == 0 : ticket.tdInt("assignee") == who)
            else { return nil }
            if ticket.tdInt("letterId") > 0 || post.tdBool("anonymous") || post.tdText("lane") == "LETTER" {
                guard canReadEscalatedLetter(ticket,postID:ticket.tdInt("targetId"),owner:ticket.tdInt("authorId")),
                      let letter = trFind("trialLetters",ticket.tdInt("letterId")),
                      letter.tdText("title") == post.tdText("title"), letter.tdText("content") == post.tdText("content")
                else { return nil }
            }
        } else if status != "published" && post.tdBool("anonymous") { return nil }
        return post
    }

    func trialReports(_ r: TrialRequest) throws -> Any {
        let before = Int64(r.query["beforeId"] ?? "") ?? Int64.max
        func batch(_ entries: [TrialRow]) -> TrialRow {
            let available = entries.filter { $0.tdID < before }.sorted { $0.tdID > $1.tdID }
            var response: TrialRow = ["items": Array(available.prefix(20))]
            if available.count > 20 { response["nextBeforeId"] = available[19].tdID }
            return response
        }
        if r.path == "users/me/reports" && r.method == "GET" {
            let own = rows("trialReports").filter { $0.tdInt("account") == who }
            return batch(own.map { $0.tdOnly(["id","targetType","excerpt","category","categoryLabel","status","result","createdAt","handledAt"]) })
        }
        if r.tdPart(0) != "admin" && r.method == "POST" { return try submitTrialReport(r) }
        guard tdCan("report.handle") else { throw deny("当前没有处理举报的权限") }
        try tdSchool([:])
        let cases = rows("trialCases").filter { mayReviewTrialCase($0) }
        if r.method == "GET" && r.parts.count == 2 {
            let severity = r.query["severity"]?.uppercased()
            if let severity, ReportSeverity(rawValue:severity) == nil { throw deny("举报优先级无效") }
            let post = Int64(r.query["postId"] ?? "")
            if r.query["postId"] != nil, (post ?? 0) <= 0 { throw deny("请选择有效的 PO") }
            let selected = cases.filter { item in
                if let post, item.tdText("targetType") != "POST" || item.tdInt("targetId") != post { return false }
                if let severity, trialReportView(item).tdText("severity") != severity { return false }
                if r.query["status"]?.uppercased() == "MINE" {
                    return item.tdInt("handledBy") == who && !item.tdText("handledAt").isEmpty &&
                        ["RESOLVED","REJECTED"].contains(item.tdText("status"))
                }
                if let status = r.query["status"], status.lowercased() != "open" { return item.tdText("status") == status }
                return reportOpenStates.contains(item.tdText("status"))
            }
            return batch(selected.map(trialReportView))
        }
        guard var ticket = cases.first(where: { $0.tdID == r.tdID(2) }) else { throw deny("未找到这张处理单") }
        let reports = rows("trialReports").filter { $0.tdInt("caseId") == ticket.tdID }
        if r.method == "GET", r.parts.count == 3 {
            let fields = ["id","source","category","categoryLabel","detail","evidenceIds","createdAt"]
            let entries = reports.map { report -> TrialRow in
                var copy = report.tdOnly(fields)
                if report.tdText("source") != "USER" {
                    copy["detail"] = nil
                    copy["evidenceIds"] = nil
                }
                return copy
            }
            var detail:TrialRow = ["kase":trialReportView(ticket),"reports":entries]
            detail["post"] = readableReportPost(ticket)
            recordTrialReview("REPORT_VIEW",subject:ticket.tdID,version:ticket.tdInt("version"))
            return detail
        }
        guard r.method == "POST", r.parts.count == 4, r.body["version"] is NSNumber,
              ticket.tdInt("version") == r.body.tdInt("version"),
              reportOpenStates.contains(ticket.tdText("status")) else { throw deny("处理单已变化，请刷新") }
        let pending = ticket.tdText("status") == "PENDING"
        guard (pending ? ticket.tdInt("assignee") == 0 : ticket.tdInt("assignee") == who) else { throw deny("这张处理单已被领取") }
        let outcome: String
        if r.tdPart(3) == "claim" && pending {
            ticket["assignee"] = who
            ticket["assigneeUid"] = person(who)["publicUid"]
            ticket["assigneeNickname"] = person(who)["nickname"]
            ticket["claimedAt"] = iso()
            ticket["status"] = "IN_PROGRESS"
            outcome = "正在审核"
        } else if r.tdPart(3) == "resolve" {
            let reason = r.body.tdTrim("reason")
            try tdReason(reason, limit: 500)
            let command = r.body.tdText("action")
            guard reason.utf16.count <= 500 else { throw deny("处理理由最多 500 字") }
            let pendingPost = ticket.tdText("targetType") == "POST" && trialReportView(ticket).tdText("targetStatus") == "pending"
            if pendingPost {
                guard ["APPROVE_CONTENT","REMOVE_CONTENT","HIDE_CONTENT","DELETE_CONTENT"].contains(command),
                      readableReportPost(ticket)?.tdText("status") == "pending"
                else { throw deny("请核对待审原文并选择通过、隐藏或删除") }
            }
            if ticket.tdInt("letterId") > 0 {
                guard pendingPost, let letter = trFind("trialLetters",ticket.tdInt("letterId")),
                      letter.tdText("state") == "escalated"
                else { throw deny("转交的来信需要先核对原文") }
                if command == "DELETE_CONTENT" {
                    tdSave("trialLetters",letter.tdPlus(["state":"done","reviewer":who,"result":"DELETED",
                        "decidedAt":iso(),"version":letter.tdInt("version")+1]))
                    change("posts",id:ticket.tdInt("targetId")) { $0["status"] = "deleted" }
                    notify(ticket.tdInt("authorId"),title:"来信已删除",text:"经校内审核，这封来信不再展示。")
                } else {
                    settleLetter(letter, approve: command == "APPROVE_CONTENT", reason:"经校内审核，这封来信暂不刊登")
                }
            } else if pendingPost && command == "APPROVE_CONTENT" {
                let now = iso()
                change("posts",id:ticket.tdInt("targetId")) { $0["status"] = "published"; $0["publishedAt"] = now }
                notify(ticket.tdInt("authorId"),title:"PO 已通过审核",text:"现在可以查看这条 PO。")
            } else if ["HIDE_CONTENT","REMOVE_CONTENT","DELETE_CONTENT"].contains(command) {
                let kind = ticket.tdText("targetType"), target = ticket.tdInt("targetId")
                let key = kind == "POST" ? "posts" : "comments"
                let delete = command == "DELETE_CONTENT"
                guard kind != "USER", !delete || kind == "POST", let original = trFind(key,target),
                      original.tdInt("authorId") == ticket.tdInt("authorId"),
                      (delete ? ["published","pending","hidden"] : ["published","pending"]).contains(original.tdText("status"))
                else { throw deny("原内容已变化，请重新核对") }
                change(key,id:target) { $0["status"] = delete ? "deleted" : "hidden" }
                let author = ticket.tdInt("authorId")
                if delete { notify(author,title:"PO 已删除",text:"经校内审核，这条 PO 已停止展示。") }
                else {
                    addAppeal(caseID: ticket.tdID,type:kind,target:target,author:author,text:ticket.tdText("snapshot"))
                    notify(author,title:"内容已下架",text:"如有异议，可在身份申请与申诉中申请独立复核。")
                }
            }
            switch command {
            case "DELETE_CONTENT":
                ticket["resolution"] = "DELETED"
                ticket["targetStatus"] = "deleted"
                outcome = "内容已删除"
            case "REMOVE_CONTENT","HIDE_CONTENT":
                ticket["resolution"] = "REMOVED"
                ticket["targetStatus"] = ticket.tdText("targetType") == "POST" ? "removed" : "hidden"
                outcome = "内容已下架"
            case "APPROVE_CONTENT" where pendingPost:
                ticket["resolution"] = "APPROVED"
                ticket["targetStatus"] = "published"
                outcome = "已通过审核"
            case "NO_VIOLATION": ticket["resolution"] = command; outcome = "未发现违规"
            case "HANDLED": ticket["resolution"] = command; outcome = "已处理"
            default: throw deny("请选择可用的处理方式")
            }
            ticket["resolutionNote"] = reason
            ticket["status"] = command == "NO_VIOLATION" ? "REJECTED" : "RESOLVED"
            ticket["handledBy"] = who
            ticket["handledAt"] = iso()
        } else { throw deny("请刷新处理单") }
        ticket["version"] = ticket.tdInt("version") + 1
        tdSave("trialCases", ticket)
        let action = r.tdPart(3) == "claim" ? "REPORT_CLAIM" : "REPORT_" + r.body.tdText("action")
        recordTrialReview(action,subject:ticket.tdID,version:ticket.tdInt("version"))
        for report in reports {
            var copy = report.tdPlus(ticket.tdOnly(["status","handledAt"]))
            copy["result"] = outcome
            tdSave("trialReports", copy)
            if ticket["handledAt"] != nil { notify(report.tdInt("account"), title: "举报处理结果", text: outcome) }
        }
        return trialReportView(ticket)
    }
}
