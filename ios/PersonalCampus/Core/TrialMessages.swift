import Foundation

// Private conversations are indexed by a pair. A source belongs to an
// individual message, never to the relationship or a later unrelated draft.
extension TrialCampus {
    func seedTrialMessages() {
        func pair(_ id: Int64, _ a: Int64, _ b: Int64) -> TrialRow {
            ["id": id, "users": [a, b], "updatedAt": iso(-7200)]
        }
        state["trialThreads"] = [pair(881, 1, 2), pair(882, 1, 6), pair(883, 1, 3), pair(884, 2, 8)]
        state["trialDirect"] = starterDirectMessages()
        state["trialNotifications"] = [
            ["id": 894, "userId": 1, "actorId": 2, "title": "有人咨询了你的闲置", "body": "高数上下册，附错题笔记",
             "category": "SYSTEM", "type": "MARKET", "target": "unipo://market/802",
             "createdAt": iso(-420), "read": false],
            ["id": 895, "userId": 1, "title": "图书馆的三位监考员，选谁？", "body": "校园猫咪投票进行中。",
             "category": "SYSTEM", "type": "SYSTEM", "target": "unipo://entry/841", "createdAt": iso(-5400), "read": true]
        ] as [TrialRow]
    }

    private func starterDirectMessages() -> [TrialRow] {
        func line(_ id: Int64, _ chat: Int64, _ from: Int64, _ to: Int64, _ text: String,
                  _ minutes: Int, _ source: TrialRow? = nil, read: Bool = true, reply: Int64? = nil) -> TrialRow {
            var value: TrialRow = ["id": id, "conversationId": chat, "senderId": from, "receiverId": to,
                                   "content": text, "createdAt": iso(-Double(minutes) * 60), "read": read]
            value["source"] = source
            value["replyToId"] = reply
            return value
        }
        let book: TrialRow = ["type": "MARKET", "id": 802, "priceCents": 1800, "title": "高数上下册，附错题笔记"]
        return [
            line(893, 881, 2, 1, "好嘞 那明天下课一食堂门口见", 4, read: false),
            line(892, 881, 1, 2, "在，18 两本，笔记送你", 6, book, reply: 891),
            line(891, 881, 2, 1, "高数还在吗 错题本也一起出吗", 9, book),
            line(890, 882, 6, 1, "能，给你留一个。带电脑来直接改吧", 32),
            line(889, 882, 1, 6, "周六改简历还能报名吗？", 40, ["type": "POST", "id": 108]),
            line(888, 883, 3, 1, "晚上来东场吗 差一个", 84, read: false),
            line(887, 884, 8, 2, "刚看见你拍的那只猫了，还在那面墙上", 99)
        ]
    }

    func upgradeStudentMessages() {
        let previous: [Int64:String] = [
            872:"这周试试蓝调时刻的人像吧！", 875:"周六的路线整理好了。",
            876:"我带反光板，有人带三脚架吗？", 877:"那我带三脚架，咱们在湖边会合。",
            887:"你拍的那只橘猫今天又坐在同一个位置。", 888:"东场还差一位，晚上来投篮吗？",
            890:"带上简历来就好。把你在项目里改的那一部分标出来。",
            891:"你的高数还在吗？想连错题本一起收。", 892:"在的，书和笔记都带给你。", 893:"我下课就过去，北区一食堂门口见！"
        ]
        func update(_ table: String, _ samples: [TrialRow], identifying keys: [String]) {
            for sample in samples {
                guard let text = previous[sample.localID()] else { continue }
                change(table,id:sample.localID()) { old in
                    guard old.localText("content") == text, old["editedAt"] == nil, !old.localFlag("withdrawn"),
                          old.localText("kind") == sample.localText("kind"),
                          keys.allSatisfy({ old.localID($0) == sample.localID($0) }) else { return }
                    old["content"] = sample["content"]
                }
            }
        }
        update("trialLines", starterRoomLines().filter { isCampusSample($0.localID("authorId")) },
               identifying:["groupId","authorId","replyTo"])
        update("trialDirect", starterDirectMessages().filter {
            isCampusSample($0.localID("senderId")) && isCampusSample($0.localID("receiverId"))
        }, identifying:["conversationId","senderId","receiverId","replyToId"])
        guard isCampusSample(2) else { return }
        change("trialRooms",id:861) { room in
            var notice = room.trMap("notice")
            guard notice.localID("version") == 1, notice.localText("author") == "小满同学",
                  notice.localText("content") == "周六四点西门见，带手机就好。" else { return }
            notice["author"] = nil
            notice["authorId"] = 2
            room["notice"] = notice
        }
        change("trialNotifications",id:894) { item in
            guard item.localID("userId") == 1, ["MARKET", "MARKET_MEET"].contains(item.localText("type")),
                  item.localText("title") == "小满同学想和你面交" else { return }
            item["title"] = "有人咨询了你的闲置"
            item["actorId"] = 2
        }
    }

    func notify(_ user: Int64, title: String, text: String) {
        notify(user, title: title, text: text, target: nil)
    }
    func notify(_ user: Int64, title: String, text: String, target: String?) {
        guard user > 0, !person(user).isEmpty else { return }
        var notice: TrialRow = ["id": nextID(), "userId": user, "category": "SYSTEM", "type": "SYSTEM",
                                "title": title, "body": text, "createdAt": iso(), "read": false]
        if let target, let url = URL(string: target), CampusLink(url: url) != nil { notice["target"] = target }
        trPut("trialNotifications", notice)
    }

    private func trialNotices(_ r: TrialRequest) throws -> Any {
        var records = rows("trialNotifications")
        let all = r.trPart(1) == "read-all"
        if r.method == "POST" && (all || r.trPart(2) == "read") {
            for index in records.indices where records[index].trNum("userId") == who && mayOpenTrialReportHint(records[index]) {
                if all || records[index].trNum() == r.trID(1) { records[index]["read"] = true }
            }
            state["trialNotifications"] = records
        }
        let mine = records.filter { $0.trNum("userId") == who && mayOpenTrialReportHint($0) }.map { row -> TrialRow in
            var view = row
            let actor = view.removeValue(forKey:"actorId") as? NSNumber
            if row.trNum() == 894, row.trNum("userId") == 1, ["MARKET", "MARKET_MEET"].contains(row.trText("type")) {
                view["type"] = "MARKET"
                view["title"] = "有人咨询了你的闲置"
                view["target"] = nil
                view["body"] = "打开闲置咨询，查看相关私信。"
                if let item = trFind("trialItems",802), item.trNum("sellerId") == who, trMarketReadable(item) {
                    view["target"] = "unipo://market/802"
                    view["body"] = item["title"]
                }
                if let actor, let buyer = trialVisibleStudent(actor.int64Value) {
                    view["title"] = buyer.trText("nickname") + " 咨询了你的闲置"
                }
            } else {
                let destination = URL(string:row.trText("target")).flatMap { CampusLink(url:$0) }
                var itemID: Int64?
                if case .meetings(let id)? = destination { itemID = id }
                if row.trText("type") == "MARKET_MEET" || itemID != nil {
                    if case .market(let id)? = destination { itemID = id }
                    view["type"] = "MARKET"
                    view["title"] = "闲置状态更新"
                    if let itemID, let item = trFind("trialItems",itemID), trMarketReadable(item) {
                        view["target"] = "unipo://market/\(itemID)"
                        view["body"] = "打开物品，查看当前状态。"
                    } else {
                        view["target"] = nil
                        view["body"] = "原物品已不可见，可以查看相关私信。"
                    }
                }
            }
            return view
        }
        let unread = mine.filter { !$0.trYes("read") }
        if r.parts.count > 1 { return unread.count }
        var result = page(r.query["onlyUnread"] == "true" ? unread : mine, r)
        result["unreadCount"] = unread.count
        return result
    }

    func trBodyPage(_ items: [TrialRow], _ r: TrialRequest, limit: Int = 20) -> TrialRow {
        let size = min(50, max(1, Int(r.body.trNum("limit") == 0 ? Int64(limit) : r.body.trNum("limit"))))
        let start = max(0, min(items.count, Int(r.body.trNum("cursor")))), stop = min(start + size, items.count)
        var result: TrialRow = ["items": Array(items[start..<stop]), "limit": size, "hasMore": stop < items.count]
        if stop < items.count { result["nextCursor"] = String(stop) }
        return result
    }

    private func trialThreads() -> [TrialRow] {
        rows("trialThreads").filter { row in
            let ids = row.trIDs("users")
            return ids.contains(who) && ids.count == 2 && !blocked(trialPeer(row))
        }
    }
    private func trialPeer(_ thread: TrialRow) -> Int64 {
        thread.trIDs("users").first(where: { $0 != who }) ?? 0
    }
    private func trialThreadMessages(_ thread: TrialRow) -> [TrialRow] {
        let users = thread.trIDs("users")
        return rows("trialDirect").filter { $0.trNum("conversationId") == thread.trNum() &&
            users.contains($0.trNum("senderId")) && users.contains($0.trNum("receiverId")) }
    }

    /// Re-evaluate the listing and both memberships on every read. Retain the
    /// original price seen by the sender when the seller edits a live listing.
    private func trialSource(_ type: String, _ id: Int64, peer: Int64, draft: Bool,
                             snapshot: TrialRow? = nil) -> TrialRow? {
        var result: TrialRow = ["type": type, "id": id]
        switch type {
        case "MARKET":
            guard id > 0, peer != who, trialVisibleStudent(peer) != nil else { return nil }
            let listing = trFind("trialItems",id)
            if draft {
                guard let listing, trMarketCanAttach(listing,peer:peer) else { return nil }
                result["title"] = listing["title"]
                result["priceCents"] = listing["priceCents"]
            } else {
                // A historical title and price explain what was discussed.
                // Never reuse a photo URL or a location captured in a message.
                guard let snapshot, snapshot.trNum() == id, snapshot.trText("type") == type,
                      !snapshot.trText("title").isEmpty else { return nil }
                if let listing, ![who,peer].contains(listing.trNum("sellerId")) { return nil }
                result["title"] = snapshot["title"]
                result["priceCents"] = snapshot["priceCents"]
            }
            if let listing, let image = trMarketCover(listing) {
                result["thumbnailUrl"] = trMediaPath(image) + "?size=360"
                result["itemNote"] = [listing.trText("condition"),listing.trText("category")]
                    .filter { !$0.isEmpty }.joined(separator:" · ")
            }
        case "POST":
            guard id > 0, peer != who, let target = trialVisibleStudent(peer),
                  let post = trFind("posts", id), !post.localFlag("anonymous"), post.trText("status") == "published",
                  [who, peer].contains(post.trNum("authorId")) else { return nil }
            if post["schoolId"] != nil, post.trNum("schoolId") != target.trNum("schoolId") { return nil }
            for key in ["college", "major"] where post.trText("board") == key {
                let field = key + "Id"
                guard target.trNum(field) > 0, person(who).trNum(field) == target.trNum(field) else { return nil }
            }
            if draft, post.trNum("authorId") == who {
                // TrialReplies stores the active roster in order: GOING up to
                // capacity, then WAITING. Leaving removes the row. Both draft
                // creation and sending must recheck it, but past messages
                // retain their source while the post is visible to the pair.
                let wall = post.trMap("wall")
                guard wall.trText("kind") == "BUDDY", wall.trText("state") == "OPEN",
                      let member = trFind("wall-team:\(id)",peer),
                      member["state"] == nil || ["GOING","WAITING"].contains(member.trText("state"))
                else { return nil }
            }
            result["title"] = post.trText("title").isEmpty ? String(post.trText("content").prefix(64)) : post.trText("title")
            result["postKind"] = post.trMap("wall")["kind"] ?? post["lane"]
            result["thumbnailUrl"] = (post["images"] as? [String])?.first
        case "CIRCLE", "RESOURCE":
            let key = type == "CIRCLE" ? "trialTopics" : "trialFiles"
            guard let item = trFind(key, id), let group = trialVisibleCircle(item.trNum("circleId")),
                  group.trIDs("members").contains(peer),
                  draft ? item.trNum("authorId") == peer : [who, peer].contains(item.trNum("authorId")) else { return nil }
            result["circleId"] = group.trNum()
            result["circleName"] = group["name"]
            result["title"] = item.trText("title").isEmpty ? String(item.trText("content").prefix(64)) : item.trText("title")
        case "GROUP":
            guard let group = trFind("trialRooms", id), trJoinedRoom(group, who), trJoinedRoom(group, peer) else { return nil }
            result["title"] = group["title"]
        default: return nil
        }
        return result
    }

    private func trialLineView(_ raw: TrialRow) -> TrialRow {
        var row = raw
        row["blob"] = nil
        let source = raw.trMap("source")
        if !source.isEmpty {
            let peer = raw.trNum("senderId") == who ? raw.trNum("receiverId") : raw.trNum("senderId")
            row["source"] = trialSource(source.trText("type"),source.trNum(),peer:peer,draft:false,snapshot:source)
        }
        return row
    }
    private func trialMessagePreview(_ row: TrialRow) -> String {
        let attachment = row.trMap("attachment")
        switch attachment.trText("kind") {
        case "IMAGE": return "[图片] " + row.trText("content")
        case "FILE": return "[文件] " + attachment.trText("name")
        case "REMOVED": return "[附件已收回]"
        default: return row.trText("content")
        }
    }
    private func trialThreadView(_ thread: TrialRow) -> TrialRow {
        let messages = trialThreadMessages(thread), id = thread.trNum()
        let unread = messages.filter { $0.trNum("receiverId") == who && !$0.trYes("read") }.count
        var view: TrialRow = ["id": id, "peer": author(trialPeer(thread)), "unreadCount": unread,
                              "updatedAt": thread.trText("updatedAt")]
        if let latest = messages.first {
            view["lastMessage"] = trialMessagePreview(latest)
            view["lastMessageAt"] = latest["createdAt"]
        }
        return view
    }
    private func trialMatches(_ line: TrialRow, _ filter: TrialRow) -> Bool {
        let kind = filter.trText("kind"), sourceType = filter.trText("sourceType")
        let attachment = line.trMap("attachment"), source = line.trMap("source")
        if kind != "" && kind != "ALL" && kind != attachment.trText("kind") { return false }
        if sourceType == "REFERENCE" {
            if source.isEmpty { return false }
        } else if !sourceType.isEmpty && sourceType != source.trText("type") { return false }
        if filter.trNum("sourceId") != 0 && filter.trNum("sourceId") != source.trNum() { return false }
        let text = filter.trText("text")
        return line.trMatches(text, ["content"]) || attachment.trMatches(text, ["name"]) || source.trMatches(text, ["title"])
    }
    private func trialDirectSearch(_ r: TrialRequest, _ threads: [TrialRow]) -> TrialRow {
        var hits = [TrialRow]()
        for thread in threads {
            let peer = author(trialPeer(thread))
            var hit: TrialRow = ["id": thread.trNum(), "title": peer.trText("nickname"), "uid": peer.trText("uid")]
            hit["avatarUrl"] = peer["avatarUrl"]
            if r.body.trText("sourceType").isEmpty && r.body.trText("kind") == "ALL" &&
                !r.body.trText("text").isEmpty && peer.trMatches(r.body.trText("text"), ["nickname", "uid"]) {
                hit["kind"] = "NAME"
                hit["excerpt"] = ""
            } else {
                let list = trialThreadMessages(thread).map(trialLineView)
                guard let line = list.first(where: { trialMatches($0, r.body) }) else { continue }
                let kind = line.trMap("attachment").trText("kind")
                hit["kind"] = ["IMAGE", "FILE"].contains(kind) ? kind : "TEXT"
                hit["excerpt"] = trialMessagePreview(line)
                hit["messageId"] = line.trNum()
                hit["matchedAt"] = line["createdAt"]
                hit["sourceType"] = line.trMap("source")["type"]
            }
            hits.append(hit)
        }
        return trBodyPage(hits, r, limit: 12)
    }

    private func trialCreateThread(_ body: TrialRow, _ threads: [TrialRow]) throws -> TrialRow {
        let peer = trPersonID(body.trText("peerUid"))
        try trCheck(peer > 0 && peer != who && !blocked(peer), "当前不能给这位同学发送私信")
        var source: TrialRow?
        if body.trNum("sourceId") > 0 {
            source = trialSource(body.trText("sourceType"), body.trNum("sourceId"), peer: peer, draft: true)
            try trCheck(source != nil, "咨询内容已变化，请刷新后再联系")
        }
        var chat: TrialRow
        if let previous = threads.first(where: { trialPeer($0) == peer }) { chat = previous }
        else {
            chat = ["id": nextID(), "users": [who, peer], "updatedAt": iso()]
            trPut("trialThreads", chat)
        }
        var result = trialThreadView(chat)
        result["draftSource"] = source
        return result
    }

    private func trialDirectSend(_ r: TrialRequest, _ thread: TrialRow) throws -> TrialRow {
        let body = r.body, key = body.trText("clientMessageId"), peer = trialPeer(thread)
        let history = trialThreadMessages(thread)
        if !key.isEmpty, let existing = history.first(where: { $0.trNum("senderId") == who && $0.trText("clientMessageId") == key }) {
            return trialLineView(existing)
        }
        let content = body.trText("content").trimmingCharacters(in: .whitespacesAndNewlines)
        let file = r.trPart(3) == "attachments"
        try trCheck(!content.isEmpty || file, "请填写消息内容")
        var line: TrialRow = ["id": nextID(), "conversationId": thread.trNum(), "senderId": who,
                              "receiverId": peer, "content": content, "read": false, "createdAt": iso()]
        if !key.isEmpty { line["clientMessageId"] = key }
        if body.trNum("replyToId") > 0 {
            guard let parent = history.first(where: {
                $0.trNum() == body.trNum("replyToId") &&
                    ($0.trMap("attachment").trText("kind") != "REMOVED" || !$0.trText("content").isEmpty)
            }) else { throw deny("引用消息已不可见") }
            // Keep the same lookup association as MessageService. Recheck the
            // viewer's access and thumbnail every time through trialLineView.
            line["replyToId"] = parent.trNum()
            line["source"] = parent["source"]
        } else if body.trNum("sourceId") > 0 {
            guard let source = trialSource(body.trText("sourceType"), body.trNum("sourceId"), peer: peer, draft: true)
            else { throw deny("引用内容已不可见，请重新确认") }
            if source.trText("type") == "MARKET", body["expectedSourcePriceCents"] != nil,
               source.trNum("priceCents") != body.trNum("expectedSourcePriceCents") {
                throw APIError.server(code: "SOURCE_PRICE_CHANGED", message: "商品价格已更新，请核对后重发", status: 409)
            }
            var snapshot = source
            if source.trText("type") == "MARKET" {
                snapshot["thumbnailUrl"] = nil
                snapshot["itemNote"] = nil
            }
            line["source"] = snapshot
        }
        if file {
            let upload = try trialUpload(body)
            let mime = upload.trText("contentType")
            let attachment: TrialRow = ["name": upload.trText("fileName"), "kind": mime == "image/jpeg" ? "IMAGE" : "FILE",
                                        "sizeBytes": upload.trNum("sizeBytes"), "contentType": mime]
            line["attachment"] = attachment
            line["blob"] = upload["blob"]
        }
        trPut("trialDirect", line)
        var updated = thread
        updated["updatedAt"] = line["createdAt"]
        trPut("trialThreads", updated)
        return trialLineView(line)
    }

    func trialDirectDownload(_ r: TrialRequest) throws -> TrialRow {
        guard let thread = trialThreads().first(where: { $0.trNum() == r.trID(2) }),
              let line = trialThreadMessages(thread).first(where: { $0.trNum() == r.trID(4) }),
              line["blob"] != nil else { throw deny("私信附件已不可见") }
        var file = line.trMap("attachment")
        file["blob"] = line["blob"]
        return file
    }
    func trialMessages(_ r: TrialRequest) throws -> Any {
        if r.trPart(0) == "notifications" { return try trialNotices(r) }
        let threads = trialThreads()
        if r.trPart(1) == "unread-count" { return threads.reduce(0) { $0 + trialThreadView($1).trNum("unreadCount") } }
        try trCheck(r.trPart(1) == "conversations", "找不到会话")
        let target = r.trPart(2), body = r.body
        if target == "search" { return trialDirectSearch(r, threads) }
        if target.isEmpty && r.method == "POST" { return try trialCreateThread(body, threads) }
        if ["", "page", "by-source"].contains(target) {
            var list = [TrialRow]()
            for thread in threads {
                var view = trialThreadView(thread)
                guard view["lastMessage"] != nil else { continue }
                if target == "by-source" {
                    let filter: TrialRow = ["sourceType": r.query["sourceType"] ?? "", "sourceId": r.trQuery("sourceId")]
                    guard let match = trialThreadMessages(thread).map(trialLineView).first(where: { trialMatches($0, filter) }) else { continue }
                    view["matchedMessage"] = match
                }
                list.append(view)
            }
            list.sort { $0.trText("lastMessageAt") > $1.trText("lastMessageAt") }
            if target.isEmpty { return list }
            return page(list, r)
        }
        guard let thread = threads.first(where: { $0.trNum() == r.trID(2) }) else { throw deny("会话不可见") }
        let raw = trialThreadMessages(thread)
        switch r.trPart(3) {
        case "": return trialThreadView(thread)
        case "read":
            let ids = Set(body.trIDs("messageIds"))
            for var row in raw where row.trNum("receiverId") == who && ids.contains(row.trNum()) {
                row["read"] = true
                trPut("trialDirect", row)
            }
            return true
        case "history":
            let history = raw.map(trialLineView)
            if r.trPart(4) == "search" {
                return trBodyPage(history.filter { trialMatches($0, body) }, r, limit: 30)
            }
            guard let index = history.firstIndex(where: { $0.trNum() == r.trID(4) }) else { throw deny("找不到这条消息") }
            return Array(history[max(0, index - 20)..<min(history.count, index + 21)].reversed())
        case "attachments":
            if r.trPart(4) == "removed" {
                let ids = Set(body.trIDs("messageIds"))
                return raw.filter { ids.contains($0.trNum()) && $0.trMap("attachment").trText("kind") == "REMOVED" }
                    .map { $0.trNum() }
            }
            return try trialDirectSend(r, thread)
        case "messages":
            if r.method == "DELETE" && r.trPart(5) == "attachment" {
                guard var message = raw.first(where: { $0.trNum() == r.trID(4) && $0.trNum("senderId") == who }),
                      message["attachment"] != nil else { throw deny("只能收回自己的附件") }
                message["blob"] = nil
                message["attachment"] = ["kind": "REMOVED"]
                trPut("trialDirect", message)
                return true
            }
            if r.method == "POST" { return try trialDirectSend(r, thread) }
            let messages = raw.map(trialLineView)
            if r.trPart(4).isEmpty { return Array(messages.reversed()) }
            let after = r.trQuery("afterId")
            if after > 0 { return page(Array(messages.filter { $0.trNum() > after }.reversed()), r) }
            return page(messages, r)
        default: throw deny("找不到私信内容")
        }
    }
}
