import Foundation

extension TrialCampus {
    // Keep the same role boundary as the service: admin and club or delegated titles alone are insufficient.
    func trialSchoolWords(_ r: TrialRequest) throws -> TrialRow {
        try tdSchool(r.body)
        let school = person(who).tdInt("schoolId")
        let editor = tdGrants(who).contains { grant in
            grant.tdBool("active") && grant.tdText("scopeType") == "SCHOOL" && grant.tdInt("scopeId") == school &&
                ["SCHOOL_OPERATOR","SCHOOL_AUTHORITY","STUDENT_UNION"].contains(grant.tdText("role"))
        }
        let key = "schoolWords:\(school)"
        var list = state[key] as? TrialRow ?? ["schoolId":school,"version":0,"terms":SchoolWordList.defaults]
        if r.method == "PUT" {
            guard editor, r.body.tdInt("expectedSchoolId") == school, r.body["version"] is NSNumber,
                  r.body.tdInt("version") == list.tdInt("version"), let terms = r.body["terms"] as? [String]
            else { throw deny("请核对词库版本、学校与当前任职") }
            list["terms"] = try SchoolWordList.validated(terms)
            list["version"] = list.tdInt("version") + 1
            list["updatedAt"] = iso()
            state[key] = list
            recordTrialReview("SCHOOL_WORDS_UPDATE", subject:school, version:list.tdInt("version"))
        } else if r.method != "GET" { throw deny("不支持此操作") }
        list["canEdit"] = editor
        return list
    }

    func recordTrialReview(_ action:String, subject:Int64, version:Int64) {
        let record:TrialRow = ["action":action,"subject":subject,"version":version,"operator":who,"createdAt":iso()]
        state["trialReviewLog"] = [record] + Array(rows("trialReviewLog").prefix(499))
    }

    /// Four independent, unconfirmed reports on existing sample posts. Never repopulate an edited/deleted post.
    func seedTrialPolicy() {
        guard !state.localFlag("schoolPolicy1") else { return }
        state["schoolPolicy1"] = true
        let examples:[(Int64,Int64,Int64,ReportCategory,String)] = [
            (41901,102,3,.other,"图书馆临时改过开放时间，怕有人白跑，麻烦核对一下。"),
            (41902,108,11,.spam,"去过一次，有人收场后推付费改简历，想核对是不是社团活动。"),
            (41903,105,6,.harassment,"已说过今天来不了，对方还在催我，想请同学帮忙看看。"),
            (41904,123,8,.privacy,"可能是我丢的卡。麻烦核对一下，别把学号和姓名发到评论里。")
        ]
        for (id,target,account,category,detail) in examples {
            guard let post = trFind("posts",target), post.tdText("status") == "published",
                  post.tdInt("authorId") != account, !post.tdText("content").isEmpty,
                  !rows("trialCases").contains(where: { $0.tdID == id ||
                      ($0.tdText("targetType") == "POST" && $0.tdInt("targetId") == target) }),
                  !rows("trialReports").contains(where: { $0.tdID == id + 10 }) else { continue }
            let timestamp = iso(-TimeInterval((41905-id)*600))
            let excerpt = post.tdText("title") + "\n" + post.tdText("content")
            let ticket:TrialRow = ["id":id,"schoolId":1,"targetType":"POST","targetId":target,
                "authorId":post.tdInt("authorId"),"snapshot":excerpt,"targetStatus":"published",
                "status":"PENDING","version":0,"firstReportedAt":timestamp,"lastReportedAt":timestamp]
            var report:TrialRow = ["id":id + 10,"caseId":id,"account":account,"targetType":"POST",
                "category":category.rawValue,"categoryLabel":category.title,"detail":detail,"source":"USER",
                "status":"PENDING","createdAt":timestamp,"result":"已受理，等待处理","excerpt":excerpt]
            #if canImport(ImageIO)
            if id == 41902, let scene = try? TrialMedia.scene("laptop").0,
               let data = try? TrialMedia.coverJPEG(scene,pixels:900),
               let picture = try? saveTrialEvidenceFixture(data,account:account) {
                report["evidenceIds"] = [picture]
            }
            #endif
            tdSave("trialCases",ticket)
            tdSave("trialReports",report)
        }
    }

    func mayReviewTrialCase(_ ticket:TrialRow) -> Bool {
        let school = person(who).tdInt("schoolId")
        return school == 1 && (ticket["schoolId"] == nil || ticket.tdInt("schoolId") == school) &&
            tdCan("report.handle") && ticket.tdInt("authorId") != who &&
            !rows("trialReports").contains(where:{ $0.tdInt("caseId") == ticket.tdID && $0.tdInt("account") == who })
    }

    func mayOpenTrialReportHint(_ notification:TrialRow) -> Bool {
        guard notification.tdText("type") == "REPORT_REVIEW" else { return true }
        guard let url = URL(string:notification.tdText("target")), case .reportCase(let id)? = CampusLink(url:url),
              let ticket = trFind("trialCases",id) else { return false }
        return ["PENDING","IN_PROGRESS"].contains(ticket.tdText("status")) && mayReviewTrialCase(ticket)
    }

    func trialReviewHint(_ ticket: TrialRow) {
        let reviewer:Int64 = 4
        guard ticket.tdInt("authorId") != reviewer, person(reviewer).tdInt("schoolId") == 1,
              !rows("trialReports").contains(where:{ $0.tdInt("caseId")==ticket.tdID && $0.tdInt("account")==reviewer })
        else { return }
        let notice:TrialRow = ["id":nextID(),"userId":reviewer,"category":"SYSTEM","type":"REPORT_REVIEW",
            "title":"有新的校内举报待核查","body":"请核对原文和证据，再作处理。","createdAt":iso(),"read":false,
            "target":"unipo://report-case/\(ticket.tdID)"]
        tdSave("trialNotifications",notice)
    }

    func validatedTrialEvidence(_ body:TrialRow) throws -> [Int64] {
        guard let supplied = body["evidenceIds"] else { return [] }
        guard let values = supplied as? [NSNumber], values.count <= 3 else { throw deny("最多选择 3 张证据图") }
        let ids = values.map(\.int64Value)
        guard Set(ids).count == ids.count else { throw deny("请勿重复添加同一张图") }
        for id in ids {
            guard id > 0, let row = trFind("photos",id), row.tdInt("owner") == who,
                  row.tdText("purpose") == "report_evidence",row.tdText("contentType") == "image/jpeg",
                  (1...5*1024*1024).contains(row.tdInt("sizeBytes")) else { throw deny("请重新上传证据图") }
        }
        return ids
    }

    // A report about a previous revision is not a lease on the next unpublished letter.
    // Escalation shares only this envelope. A claim also ends other reviewers' access.
    func canReadEscalatedLetter(_ ticket:TrialRow, postID:Int64, owner:Int64) -> Bool {
        let state = ticket.tdText("status")
        guard ticket.tdText("targetType") == "POST", ticket.tdInt("targetId") == postID,
              ticket.tdInt("authorId") == owner, mayReviewTrialCase(ticket),
              state == "PENDING" || (state == "IN_PROGRESS" && ticket.tdInt("assignee") == who),
              let letter = trFind("trialLetters",ticket.tdInt("letterId")),
              letter.tdText("state") == "escalated", letter.tdInt("targetId") == postID,
              letter.tdInt("account") == owner else { return false }
        return true
    }

    func trialReviewPost(_ ticket:TrialRow) -> TrialRow? {
        guard ticket.tdText("targetType") == "POST", mayReviewTrialCase(ticket) else { return nil }
        let id = ticket.tdInt("targetId")
        if let row = trFind("posts",id), row.tdInt("authorId") == ticket.tdInt("authorId"),
           ["published","pending","hidden","removed"].contains(row.tdText("status")) {
            if row.tdText("status") == "pending", row.localFlag("anonymous") || row.tdText("lane") == "LETTER" {
                guard canReadEscalatedLetter(ticket,postID:id,owner:row.tdInt("authorId")) else { return nil }
            }
            var post = presentPost(row)
            post["authorId"] = nil
            post["status"] = row.tdText("status") == "hidden" ? "removed" : row.tdText("status")
            return post
        }
        // Handed-off letters seeded before a post record existed are always read anonymously.
        guard trFind("posts",id) == nil,
              canReadEscalatedLetter(ticket,postID:id,owner:ticket.tdInt("authorId")),
              let letter = trFind("trialLetters",ticket.tdInt("letterId")) else { return nil }
        let hidden:TrialRow = ["id":0,"uid":"00000000","nickname":"匿名同学","level":0]
        return letter.tdOnly(["title","content","images","tags"]).tdPlus([
            "id":id,"author":hidden,"anonymous":true,"status":"pending","board":"school",
            "sourceType":"student","lane":"LETTER","createdAt":letter.tdText("submittedAt")])
    }
}
