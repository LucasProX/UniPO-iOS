import Foundation

extension TrialCampus {
    func trialCard(_ url: String) -> TrialRow {
        var hidden: TrialRow = ["kind":"UNAVAILABLE","title":"内容暂不可见"]
        guard let uri = URL(string:url),let link = CampusLink(url:uri),link.attachmentURL == url else { return hidden }
        hidden["url"] = url
        switch link {
        case .post:
            return currentAttachment(url,on:0) ?? hidden
        case .guide(let id):
            return ["kind":"GUIDE","url":url,"title":id == "cet4" ? "大学英语四级" : "成长指南"]
        case .practice: return ["kind":"PRACTICE","url":url,"title":"成长练习"]
        default: return communityCard(url) ?? hidden
        }
    }

    func visibleComments(_ post: Int64) -> [TrialRow] {
        rows("comments").filter {
            $0.localID("postId") == post && $0.localText("status") == "published" && !blocked($0.localID("authorId"))
        }
    }

    private func commentView(_ item: TrialRow, rows: [TrialRow]) -> TrialRow {
        var comment = item
        let writer = trialPostAuthor(item.localID("authorId"),post:item.localID("postId"))
        comment["author"] = writer
        comment["authorId"] = writer.localID()
        comment["liked"] = flag("comment-heart:\(item.localID())")
        comment["replyCount"] = rows.filter { $0.localID("rootId") == item.localID() && $0.localID() != item.localID() }.count
        return comment
    }

    func discussion(_ id: Int64, post: TrialRow, r: TrialRequest) throws -> Any {
        let list = visibleComments(id)
        if r.method == "POST" {
            let text = r.body.localText("content").trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty else { throw deny("请输入回复内容") }
            let parent = r.body.localID("parentId")
            let target = list.first { $0.localID() == parent }
            guard parent == 0 || target != nil else { throw deny("原评论已不可见") }
            let receipt = r.submissionKey.flatMap { $0.isEmpty ? nil : "commentReceipt:\(who):\($0)" }
            if let receipt, let previous = state[receipt] as? NSNumber {
                guard let existing = list.first(where:{ $0.localID() == previous.int64Value }),
                      existing.localID("authorId") == who, existing.localID("parentId") == parent,
                      existing.localText("content") == text else { throw deny("这条评论已处理，请刷新后再试") }
                return commentView(existing,rows:list)
            }
            let next = nextID()
            let root = target?.localID("rootId") ?? next
            var item: TrialRow = ["id":next,"authorId":who,"rootId":root,"postId":id,"content":text,
                                  "likeCount":0,"createdAt":iso(),"status":"published"]
            if parent > 0 { item["parentId"] = parent }
            state["comments"] = rows("comments") + [item]
            trialAdjustXP(who,amount:4)
            if let receipt { state[receipt] = next }
            reaction(target?.localID("authorId") ?? trFind("posts",id)?.localID("authorId") ?? post.localID("authorId"),parent > 0 ? "REPLY":"COMMENT",post:id,comment:item)
            return commentView(item,rows:list)
        }
        if r.parts.last != "page" { return list.map { commentView($0,rows:list) } }
        let root = Int64(r.query["rootId"] ?? "")
        let chosen = list.filter { row -> Bool in
            if let root { return row.localID("rootId") == root && row.localID() != root }
            return row.localID("rootId") == row.localID()
        }
        let entries = chosen.map { item -> TrialRow in
            let comment = commentView(item,rows:list)
            let parent = item.localID("parentId")
            let replying = list.first { $0.localID() == parent }
            var view: TrialRow = ["id":item.localID(),"rootId":item.localID("rootId"),"comment":comment,
                                  "childCount":comment.localID("replyCount"),"missingParent":parent > 0 && replying == nil]
            if let replying, parent != item.localID("rootId") { view["replyToName"] = trialPostAuthor(replying.localID("authorId"),post:id)["nickname"] }
            return view
        }
        var result = page(entries,r)
        result["total"] = list.count
        if let anchor = Int64(r.query["anchorId"] ?? "") {
            result["anchorRootId"] = list.first(where:{ $0.localID() == anchor })?["rootId"]
        }
        return result
    }

    func commentAction(_ r: TrialRequest) throws -> Any {
        guard r.parts.count > 2, let id = Int64(r.parts[2]),
              let row = rows("comments").first(where:{ $0.localID() == id && $0.localText("status") == "published" }),
              !blocked(row.localID("authorId")), visiblePost(row.localID("postId")) != nil else { throw deny("原评论已不可见") }
        if r.parts.last == "like" {
            let key = "comment-heart:\(id)", value = r.method == "POST"
            if flag(key) != value {
                change("comments",id:id) { $0["likeCount"] = max(0,$0.localID("likeCount") + (value ? 1 : -1)) }
                setFlag(key,value)
                if value { reaction(row.localID("authorId"),"COMMENT_LIKE",post:row.localID("postId"),comment:row) }
            }
            return value
        }
        guard r.method == "DELETE", row.localID("authorId") == who else { throw deny("只能删除自己的评论") }
        change("comments",id:id) { $0["status"] = "deleted" }
        return true
    }

    func reaction(_ target: Int64, _ type: String, post: Int64, comment: TrialRow? = nil) {
        guard target != who, !blocked(target) else { return }
        var event: TrialRow = ["id":nextID(),"type":type,"actorID":who,"target":target,"postId":post,"createdAt":iso(),"unread":true]
        event["commentId"] = comment?["id"]
        event["parentCommentId"] = comment?["parentId"]
        state["reactions"] = [event] + rows("reactions")
    }

    func reactions(_ r: TrialRequest) -> Any {
        if r.parts.last == "read" {
            let selected = Set((r.body["items"] as? [TrialRow] ?? []).map { $0.localID() })
            state["reactions"] = rows("reactions").map { item -> TrialRow in
                var row = item
                if item.localID("target") == who && selected.contains(item.localID()) { row["unread"] = false }
                return row
            }
        }
        let found = rows("reactions").compactMap { item -> TrialRow? in
            guard item.localID("target") == who, !blocked(item.localID("actorID")),
                  let post = visiblePost(item.localID("postId")) else { return nil }
            var row = item
            let writer = trialPostAuthor(item.localID("actorID"),post:post.localID())
            row["actor"] = writer
            row["actorID"] = writer.localID()
            row["post"] = post
            row["commentContent"] = visibleComments(post.localID()).first { $0.localID() == item.localID("commentId") }?["content"]
            return row
        }
        if r.parts.count == 2 { return found }
        return ["unread":found.filter { $0.localFlag("unread") }.count]
    }

    func wallAction(_ r: TrialRequest) throws -> Any? {
        if r.path == "wall/topics" {
            let key = "topics:\(who)"
            var preferences = state[key] as? [String:[String]] ?? ["following":[],"muted":[]]
            if r.method == "PUT" {
                let tag = r.body.localText("tag")
                preferences["following"]?.removeAll { $0 == tag }
                preferences["muted"]?.removeAll { $0 == tag }
                if r.body.localText("preference") == "FOLLOW" { preferences["following"]?.append(tag) }
                if r.body.localText("preference") == "MUTE" { preferences["muted"]?.append(tag) }
                state[key] = preferences
            }
            return preferences
        }
        if r.path == "wall" {
            let list = rows("posts").compactMap { row -> TrialRow? in
                guard let wall = row["wall"] as? TrialRow, let post = visiblePost(row.localID()) else { return nil }
                if let kind = r.query["kind"], !kind.isEmpty, wall.localText("kind") != kind { return nil }
                if let category = r.query["category"], !category.isEmpty, wall.localText("category") != category { return nil }
                if r.query["mode"] == "mine", row.localID("authorId") != who { return nil }
                if r.query["mode"] == "open", !["OPEN","FULL"].contains(wall.localText("state")) { return nil }
                return post
            }
            return page(list,r)
        }
        guard r.parts.count > 1, let id = Int64(r.parts[1]), let post = visiblePost(id),
              var wall = post["wall"] as? TrialRow else { return nil }
        let host = post.localID("authorId") == who
        if r.parts.last == "team" {
            let key = "wall-team:\(id)"
            var roster = rows(key)
            if r.method == "PUT" {
                guard !host, ["OPEN","FULL"].contains(wall.localText("state")) else { throw deny("本次招募已结束") }
                roster.removeAll { $0.localID() == who }
                if r.query["joined"] == "true" { roster.append(["id":who,"joinedAt":iso()]) }
                state[key] = roster
                let attending = min(Int64(roster.count),wall.localID("capacity"))
                wall["joined"] = attending
                wall["waiting"] = Int64(roster.count)-attending
                wall["version"] = wall.localID("version")+1
                change("posts",id:id) { $0["wall"] = wall }
            }
            var response: TrialRow = ["wall":wall,"membership":host ? "HOST":"NONE"]
            var list = [TrialRow]()
            for (index,participant) in roster.enumerated() {
                let going = Int64(index) < wall.localID("capacity")
                if participant.localID() == who {
                    response["membership"] = going ? "GOING":"WAITING"
                    if !going { response["position"] = Int64(index+1)-wall.localID("capacity") }
                }
                if host || participant.localID() == who {
                    list.append(["user":author(participant.localID()),"state":going ? "GOING":"WAITING","joinedAt":participant.localText("joinedAt")])
                }
            }
            response["roster"] = list
            return response
        }
        guard host, wall.localID("version") == r.body.localID("version") else { throw deny("请刷新后重新确认") }
        let action = r.body.localText("action")
        if ["FOUND","LOST"].contains(wall.localText("kind")) {
            let open = wall.localText("state") == "OPEN"
            guard (open && ["CLOSE","SOLVE"].contains(action)) || (!open && action == "REOPEN") else {
                throw deny("请刷新后重新确认失物状态")
            }
        }
        switch action {
        case "CANCEL": wall["state"] = "CANCELLED"
        case "CLOSE": wall["state"] = "CLOSED"
        case "REOPEN": wall["state"] = "OPEN"; wall["answerId"] = nil
        default: wall["state"] = "SOLVED"; wall["answerId"] = r.body["commentId"]
        }
        wall["version"] = wall.localID("version") + 1
        change("posts",id:id) { $0["wall"] = wall }
        return wall
    }
}
