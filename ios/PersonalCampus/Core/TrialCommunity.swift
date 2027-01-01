import Foundation

// This source is copied only into the personal, offline build. Persist IDs, never
// a rendered viewer's "mine", access rights or cached identity of another account.
extension Dictionary where Key == String, Value == Any {
    func trNum(_ key: String = "id") -> Int64 {
        (self[key] as? NSNumber)?.int64Value ?? Int64(self[key] as? String ?? "") ?? 0
    }
    func trText(_ key: String) -> String { self[key] as? String ?? "" }
    func trYes(_ key: String) -> Bool { self[key] as? Bool == true }
    func trIDs(_ key: String) -> [Int64] {
        (self[key] as? [NSNumber] ?? []).map(\.int64Value)
    }
    func trMap(_ key: String) -> TrialRow { self[key] as? TrialRow ?? [:] }
    mutating func trToggle(_ key: String, _ id: Int64, _ enabled: Bool) {
        var ids = trIDs(key).filter { $0 != id }
        if enabled { ids.append(id) }
        self[key] = ids
    }
    mutating func trCopy(_ source: TrialRow, _ keys: [String]) {
        for key in keys { self[key] = source[key] }
    }
    func trMatches(_ text: String, _ keys: [String]) -> Bool {
        text.isEmpty || keys.contains { trText($0).localizedCaseInsensitiveContains(text) }
    }
}

extension TrialRequest {
    func trPart(_ n: Int) -> String { parts.indices.contains(n) ? parts[n] : "" }
    func trID(_ n: Int) -> Int64 { Int64(trPart(n)) ?? 0 }
    func trQuery(_ key: String) -> Int64 { Int64(query[key] ?? "") ?? 0 }
    var trMode: String { query["mode"] ?? "all" }
    var trOn: Bool { query["enabled"] == "true" }
}

extension TrialCampus {
    func trFind(_ key: String, _ id: Int64) -> TrialRow? {
        rows(key).first { $0.trNum() == id }
    }
    func trPut(_ key: String, _ row: TrialRow) {
        var all = rows(key)
        if let index = all.firstIndex(where: { $0.trNum() == row.trNum() }) { all[index] = row }
        else { all.insert(row, at: 0) }
        state[key] = all
    }
    func trPersonID(_ uid: String) -> Int64 {
        rows("people").first { $0.trText("uid") == uid }?.trNum() ?? 0
    }
    func trCheck(_ value: Bool, _ reason: String = "这项内容暂不可用") throws {
        if !value { throw deny(reason) }
    }
    func trVersion(_ row: TrialRow, _ revision: Int64, _ key: String = "version") throws {
        try trCheck(row.trNum(key) == revision && revision > 0, "内容有更新，请刷新后再操作")
    }
    /// Private thumbnails are fetched from the same scoped media endpoint used
    /// by the native clients. A sample scene key is never a message attachment.
    func trMediaPath(_ id: Int64) -> String { "/api/media/\(id)/content" }

    func trPhotos(_ ids: [Int64]) -> [TrialRow] {
        ids.filter { $0 > 0 }.map { ["id": $0, "url": trMediaPath($0)] }
    }
    // A saved draft can outlive the account that picked its images. Do not
    // attach a different person's upload or change its original visibility.
    func trCheckPhotos(_ ids: [Int64], purpose: String, keeping existing: [Int64] = []) throws {
        try trCheck(Set(ids).count == ids.count, "请移除重复的照片")
        for id in ids where !existing.contains(id) {
            guard id > 0, let photo = trFind("photos", id), photo.trNum("owner") == who,
                  photo.trText("purpose") == purpose else { throw deny("请使用当前身份重新选择照片") }
        }
    }
    func trPhoto(_ id: Int64) -> String {
        if let name = TrialMedia.demoName(id) { return "sample:" + name }
        return "/api/media/\(id)/content"
    }
    func seedCommunity() {
        func item(_ id: Int64, _ seller: Int64, _ title: String, _ description: String,
                  _ category: String, _ price: Int, _ original: Int, _ image: Int64, _ location: String) -> TrialRow {
            let created = iso(-Double(id - 800) * 2100)
            return ["id": id, "sellerId": seller, "title": title, "description": description,
                    "category": category, "condition": id == 802 ? "轻微使用" : "几乎全新",
                    "priceCents": price, "originalPriceCents": original, "handover": "校内面交",
                    "location": location, "status": "LISTED", "version": 1, "imageIds": [image],
                    "createdAt": created, "updatedAt": created, "saved": [5, 8], "sequence": id]
        }
        state["trialItems"] = [
            item(801, 6, "14 英寸轻薄本 · 16G + 512G", "大三换了设备。带充电器，键盘和屏幕都正常，左侧有一处小磕碰。可以带上常用软件当面试。", "数码电子", 198000, 529900, 501, "图书馆一楼"),
            item(802, 1, "高数上下册，附错题笔记", "同济版，重点用铅笔轻轻划过。错题本按章节整理好了，一起送。", "教材书籍", 1800, 8600, 502, "北区一食堂"),
            item(803, 7, "41 寸民谣吉他，送琴包", "上学期在吉他社用了几次，刚换弦。可以在排练室试弹，变调夹和拨片一起给。", "其他", 28000, 69900, 503, "艺术楼排练室"),
            item(804, 3, "七号室外篮球，送给新生", "毕业前清柜子，球面有点磨，气很足。下课后在球场找我就行。", "运动户外", 0, 12900, 504, "东操场球场边")
        ] as [TrialRow]
        state["trialSeededFollowsAt"] = iso(-5 * 86400)
        state["trialMeetings"] = [TrialRow]()
        seedTrialCircles()
        seedTrialEntries()
        seedTrialRooms()
        seedTrialMessages()
    }

    func community(_ r: TrialRequest) throws -> Any? {
        if ["market", "circles", "groups", "campus"].contains(r.trPart(0)), r.body["expectedSchoolId"] != nil {
            try trCheck(person(who).trNum("schoolId") == r.body.trNum("expectedSchoolId"), "学校已改变，请重新打开编辑页")
        }
        switch r.trPart(0) {
        case "market": return try trialMarket(r)
        case "circles": return try trialCircles(r)
        case "groups": return try trialGroups(r)
        case "messages", "notifications": return try trialMessages(r)
        case "campus" where r.trPart(1) == "entries": return try trialEntries(r)
        case "campus" where r.trPart(1) == "year": return try trialYear(r)
        case "community" where r.trPart(1) == "flags": return try trialCommunityFlags(r)
        default: return nil
        }
    }

    func communityDownload(_ r: TrialRequest) throws -> (Data, String)? {
        guard r.method == "GET" else { return nil }
        let resource: TrialRow
        if r.parts.count == 5, r.trPart(0) == "circles", r.trPart(2) == "resources", r.trPart(4) == "download" {
            guard let circle = trialVisibleCircle(r.trID(1)),
                  let file = trFind("trialFiles", r.trID(3)), file.trNum("circleId") == circle.trNum(),
                  !blocked(file.trNum("authorId")) else { throw deny("该资料暂不可见") }
            resource = file
        } else if r.parts.count == 5, r.trPart(0) == "groups", r.trPart(2) == "messages", r.trPart(4) == "download" {
            resource = try trialRoomDownload(r)
        } else if r.parts.count == 6, r.trPart(0) == "messages", r.trPart(1) == "conversations",
                  r.trPart(3) == "messages", r.trPart(5) == "attachment" {
            resource = try trialDirectDownload(r)
        } else { return nil }
        guard let data = Data(base64Encoded: resource.trText("blob")), !data.isEmpty,
              data.count == Int(resource.trNum("sizeBytes")) else { throw deny("文件暂不可读取") }
        return (data, resource.trText("contentType"))
    }

    func trialUpload(_ body: TrialRow) throws -> TrialRow {
        guard let data = body["data"] as? Data, !data.isEmpty, data.count <= RoomFile.limit,
              !body.trText("fileName").isEmpty, !body.trText("contentType").isEmpty else {
            throw deny("请重新选择有效的文件")
        }
        let mime = body.trText("contentType")
        let file = try RoomFile(name: body.trText("fileName"), data: data, photo: mime == "image/jpeg")
        try trCheck(file.type == mime, "请检查文件内容和格式")
        return ["fileName": file.name, "contentType": file.type, "sizeBytes": data.count, "blob": data.base64EncodedString()]
    }
}

// MARK: - Circles

extension TrialCampus {
    private func seedTrialCircles() {
        func circle(_ id: Int64, _ name: String, _ category: String, _ description: String,
                    _ note: String, _ cover: Int64, _ owner: Int64, _ members: [Int64]) -> TrialRow {
            ["id": id, "name": name, "category": category, "description": description, "announcement": note,
             "coverMediaId": cover, "ownerId": owner, "members": members, "uploadManagersOnly": false,
             "version": 1, "createdAt": iso(-Double(816 - id) * 604800)]
        }
        state["trialCircles"] = [
            circle(811, "代码研习社", "编程", "一起拆解课设、刷题和实习面试。", "周三晚七点，信息楼 204 做小项目互评。", 501, 6, [6, 1, 3, 9, 11]),
            circle(812, "路过的光 · 校园摄影", "摄影", "用手机也能记录身边的好风景。", "本周主题是蓝调时刻，每人带一张照片来。", 505, 2, [2, 1, 7, 8, 10, 11]),
            circle(813, "青岚猫猫观察站", "校园猫咪", "记录猫咪出没和健康状况，不追逐、不随意投喂。", "观察时尽量保持距离。", 506, 8, [8, 2, 5, 7]),
            circle(814, "东场约球", "篮球", "三人场和全场都有，第一次上场也欢迎。", "雨天改到体育馆。", 504, 3, [3, 6, 9]),
            circle(815, "翻完这一页", "共读", "交换旧书，每月选一本薄薄的书。", "下次见面带上想读的一段。", 510, 1, [1, 5, 7]),
            circle(816, "六弦和风", "音乐", "从第一个和弦开始，一起练到能上台。", "周五练琴房开放体验。", 503, 7, [7, 5])
        ]
        state["trialSections"] = [
            ["id": 817, "circleId": 811, "name": "算法练习", "description": "练习题、勘误与题解", "announcementsOnly": false, "version": 1],
            ["id": 818, "circleId": 812, "name": "本周作业", "description": "一张照片和拍摄时的故事", "announcementsOnly": false, "version": 1]
        ] as [TrialRow]
        func note(_ id: Int64, _ group: Int64, _ owner: Int64, _ title: String, _ text: String) -> TrialRow {
            let data = Data(("# " + title + "\n\n" + text + "\n").utf8)
            return ["id": id, "circleId": group, "authorId": owner, "title": title, "description": text,
                    "fileName": title + ".md", "contentType": "text/markdown", "sizeBytes": data.count,
                    "blob": data.base64EncodedString(), "createdAt": iso(-10800)]
        }
        state["trialFiles"] = [
            note(831, 811, 6, "二分查找练习清单", "1. 在有序数组里找到第一个不小于目标值的位置。\n2. 用同样的边界求最后一个等于目标值的位置。\n3. 用空数组、重复元素、目标值大于最大值三种输入检查答案。"),
            note(832, 812, 2, "拍晚霞的三个小提示", "1. 提前半小时到湖边看云层走向。\n2. 对准天空测光，保留亮部细节。\n3. 日落后再等一刻钟，试着拍蓝色的天和暖色的窗。")
        ]
        func topic(_ id: Int64, _ owner: Int64, _ group: Int64, _ title: String, _ content: String,
                   _ extras: TrialRow = [:]) -> TrialRow {
            var row: TrialRow = ["id": id, "circleId": group, "authorId": owner, "title": title,
                                 "content": content, "pinned": false, "createdAt": iso(-Double(831 - id) * 120)]
            row.merge(extras) { _, value in value }
            return row
        }
        state["trialTopics"] = [
            topic(827, 1, 811, "", "最后一题的空数组用例真救命，终于知道越界在哪了。", ["parentId": 821]),
            topic(826, 7, 816, "谁想试着当一次主唱？", "下周草地排练，曲目大家一起挑。", ["imageIds": [503]]),
            topic(825, 1, 815, "你愿意重读哪本书？", "这周在图书馆的漂流架留了一本散文集。", ["imageIds": [510]]),
            topic(824, 3, 814, "周四晚上缺一个后卫", "体育馆东门见，带深浅两件衣服。", ["imageIds": [504]]),
            topic(823, 8, 813, "今天值班的是小灰", "它最近总在图书馆窗台打瞌睡。", ["imageIds": [507], "likes": [2, 5]]),
            topic(822, 2, 812, "刚收好三脚架，天红了", "最后还是手机拍的……群里有人问怎么拍才不会白成一片，我把步骤写下面了", ["sectionId": 818, "fileId": 832, "imageIds": [505], "labels": ["傍晚散步"], "likes": [7, 8]]),
            topic(821, 6, 811, "二分查找总是差一位？", "先写清楚哪个边界能取到，再用这三道小题试一遍。", ["fileId": 831, "sectionId": 817, "pinned": true, "labels": ["刷题记录"], "likes": [3, 9]])
        ]
    }
    func trialVisibleCircle(_ id: Int64, viewer: Int64? = nil) -> TrialRow? {
        guard let row = trFind("trialCircles", id), !blocked(row.trNum("ownerId")),
              row.trIDs("members").contains(viewer ?? who) else { return nil }
        return row
    }
    private func trialCircleStaff(_ circle: TrialRow) -> Bool {
        circle.trNum("ownerId") == who || circle.trIDs("moderators").contains(who)
    }
    private func trialCircleRows(_ key: String, _ id: Int64) -> [TrialRow] {
        rows(key).filter { $0.trNum("circleId") == id && !blocked($0.trNum("authorId")) }
    }
    func trialCircleView(_ circle: TrialRow) -> TrialRow {
        var view = circle
        let id = circle.trNum(), owner = circle.trNum("ownerId"), members = circle.trIDs("members")
        let joined = members.contains(who)
        view["owner"] = author(owner)
        view["memberCount"] = members.count
        view["topicCount"] = trialCircleRows("trialTopics", id).filter { $0.trNum("parentId") == 0 }.count
        view["resourceCount"] = trialCircleRows("trialFiles", id).count
        view["joined"] = joined
        view["mine"] = owner == who
        view["canManage"] = trialCircleStaff(circle)
        if !joined { view["announcement"] = nil }
        if circle.trNum("coverMediaId") > 0 {
            view["cover"] = "/api/media/\(circle.trNum("coverMediaId"))/content?circle=\(id)"
        }
        for key in ["members", "moderators", "joinedAt"] { view[key] = nil }
        return view
    }
    private func trialCircleMember(_ member: Int64, _ circle: TrialRow) -> TrialRow {
        let role = member == circle.trNum("ownerId") ? "OWNER" : (circle.trIDs("moderators").contains(member) ? "MODERATOR" : "MEMBER")
        let since = circle.trMap("joinedAt")[String(member)] ?? circle.trText("createdAt")
        return ["id": member, "user": author(member), "membership": role, "joinedAt": since]
    }
    private func trialAuthored(_ row: TrialRow, _ circle: TrialRow) -> TrialRow {
        var value = row
        let authorID = row.trNum("authorId")
        value["author"] = author(authorID)
        value["canDelete"] = who == authorID || trialCircleStaff(circle)
        value["favorite"] = row.trIDs("saved").contains(who)
        for key in ["blob", "saved", "likes", "savedAt"] { value[key] = nil }
        return value
    }
    func trialTopicView(_ row: TrialRow, _ circle: TrialRow) -> TrialRow {
        var value = trialAuthored(row, circle)
        let members = trialCircleRows("trialTopics", circle.trNum())
        let id = row.trNum(), parent = row.trNum("parentId")
        value["canManage"] = trialCircleStaff(circle)
        value["liked"] = row.trIDs("likes").contains(who)
        value["likeCount"] = row.trIDs("likes").count
        value["photos"] = trPhotos(row.trIDs("imageIds"))
        value["replies"] = members.filter { $0.trNum(parent == 0 ? "parentId" : "rootReplyId") == id }.count
        if let file = trFind("trialFiles", row.trNum("fileId")), file.trNum("circleId") == circle.trNum(),
           !blocked(file.trNum("authorId")) { value["file"] = trialAuthored(file, circle) }
        if let section = trFind("trialSections", row.trNum("sectionId")) { value["sectionName"] = section["name"] }
        if let target = members.first(where: { $0.trNum() == row.trNum("replyToId") }) {
            value["replyTo"] = author(target.trNum("authorId"))
        }
        return value
    }
    func communityStream() -> [TrialRow] {
        rows("trialTopics").compactMap { post -> TrialRow? in
            guard post.trNum("parentId") == 0, !blocked(post.trNum("authorId")),
                  let circle = trialVisibleCircle(post.trNum("circleId")) else { return nil }
            return ["id": "T:\(post.trNum())", "topic": trialTopicView(post, circle), "circleName": circle.trText("name")]
        }
    }
    private func trialSavedCircles(_ r: TrialRequest) -> TrialRow {
        let file = r.query["kind"] == "FILE"
        var results = [TrialRow]()
        for item in rows(file ? "trialFiles" : "trialTopics") {
            guard item.trIDs("saved").contains(who), item.trNum("parentId") == 0, !blocked(item.trNum("authorId")),
                  let group = trialVisibleCircle(item.trNum("circleId")) else { continue }
            var saved: TrialRow = ["id": item.trNum(), "kind": file ? "FILE" : "TOPIC", "circleId": group.trNum(),
                                   "circleName": group.trText("name"), "title": item.trText("title"),
                                   "summary": item.trText(file ? "description" : "content"),
                                   "sizeBytes": item.trNum("sizeBytes")]
            saved["savedAt"] = item.trMap("savedAt")[String(who)] ?? item.trText("createdAt")
            saved["fileName"] = item["fileName"]
            if let image = item.trIDs("imageIds").first { saved["thumbnail"] = trMediaPath(image) }
            results.append(saved)
        }
        return page(results.sorted { $0.trText("savedAt") > $1.trText("savedAt") }, r)
    }
    private func trialCircles(_ r: TrialRequest) throws -> Any {
        let b = r.body, id = r.trID(1), member = r.trID(3), action = r.trPart(2)
        if r.trPart(1) == "saved" { return trialSavedCircles(r) }
        if r.parts.count == 1 && r.method == "GET" {
            var list = rows("trialCircles").filter { group in
                if blocked(group.trNum("ownerId")) { return false }
                if r.trMode == "mine" && group.trNum("ownerId") != who { return false }
                if r.trMode == "joined" && !group.trIDs("members").contains(who) { return false }
                if let category = r.query["category"], group.trText("category") != category { return false }
                return group.trMatches(r.query["q"] ?? "", ["name", "description", "category"])
            }
            switch r.query["sort"] {
            case "members": list.sort { $0.trIDs("members").count > $1.trIDs("members").count }
            case "newest": list.sort { $0.trNum() > $1.trNum() }
            default: break
            }
            return page(list.map(trialCircleView), r)
        }
        let new = r.method == "POST" && r.parts.count == 1
        var circle: TrialRow
        if new {
            circle = ["id": nextID(), "ownerId": who, "members": [who], "createdAt": iso(), "version": 0]
        } else if let found = trFind("trialCircles", id), !blocked(found.trNum("ownerId")) { circle = found }
        else { throw deny("兴趣圈暂不可见") }
        let mine = circle.trNum("ownerId") == who, staff = trialCircleStaff(circle)
        let joined = circle.trIDs("members").contains(who)
        if action.isEmpty {
            if r.method == "GET" { return trialCircleView(circle) }
            try trCheck(mine, "只有圈主能修改兴趣圈")
            if r.method == "DELETE" {
                state["trialCircles"] = rows("trialCircles").filter { $0.trNum() != id }
                for key in ["trialFiles", "trialTopics", "trialSections"] {
                    state[key] = rows(key).filter { $0.trNum("circleId") != id }
                }
                return true
            }
            if !new { try trVersion(circle, b.trNum("version")) }
            try trCheck(!b.trText("name").isEmpty, "请填写兴趣圈名称")
            circle.trCopy(b, ["name", "description", "category", "announcement", "uploadManagersOnly"])
            if b.trNum("coverMediaId") > 0 {
                try trCheckPhotos([b.trNum("coverMediaId")], purpose: "circle_cover", keeping: [circle.trNum("coverMediaId")])
                circle["coverMediaId"] = b["coverMediaId"]
            }
            if b.trYes("clearCover") { circle["coverMediaId"] = nil }
            circle["version"] = circle.trNum("version") + 1
        } else if action == "membership" {
            let join = r.query["joined"] == "true"
            try trCheck(!mine || join, "圈主需先转让或解散兴趣圈")
            circle.trToggle("members", who, join)
            if !join { circle.trToggle("moderators", who, false) }
            if join && !joined {
                var since = circle.trMap("joinedAt")
                since[String(who)] = iso()
                circle["joinedAt"] = since
            }
        } else {
            try trCheck(joined, "加入兴趣圈后再查看内容")
            switch action {
            case "members", "owner":
                if r.method == "GET" {
                    return page(circle.trIDs("members").filter { !blocked($0) }.map { trialCircleMember($0, circle) }, r)
                }
                try trCheck(member != who && circle.trIDs("members").contains(member) && member != circle.trNum("ownerId"),
                            "成员身份已变化")
                if r.trPart(4) == "moderator" {
                    try trCheck(mine, "仅圈主可以调整管理员")
                    circle.trToggle("moderators", member, r.trOn)
                    trPut("trialCircles", circle)
                    return trialCircleMember(member, circle)
                }
                if action == "owner" {
                    try trCheck(mine && !blocked(member), "无法转让给这位同学")
                    circle["ownerId"] = member
                    circle["coverMediaId"] = nil
                    circle["version"] = circle.trNum("version") + 1
                    notify(member, title: "你已成为圈主", text: circle.trText("name"), target: "unipo://circle/\(id)")
                } else {
                    try trCheck(staff && (mine || !circle.trIDs("moderators").contains(member)), "无权调整这位成员")
                    circle.trToggle("members", member, false)
                }
                circle.trToggle("moderators", member, false)
            case "sections":
                if r.method == "GET" { return trialCircleRows("trialSections", id) }
                try trCheck(staff, "仅管理员可以修改频道")
                var section: TrialRow = ["circleId": id]
                if r.method == "POST" { section["id"] = nextID() }
                else {
                    guard let old = trFind("trialSections", member), old.trNum("circleId") == id else { throw deny("频道已移除") }
                    try trVersion(old, r.method == "DELETE" ? r.trQuery("version") : b.trNum("version"))
                    if r.method == "DELETE" {
                        state["trialSections"] = rows("trialSections").filter { $0.trNum() != member }
                        for var topic in trialCircleRows("trialTopics", id) where topic.trNum("sectionId") == member {
                            topic["sectionId"] = nil
                            trPut("trialTopics", topic)
                        }
                        return true
                    }
                    section = old
                }
                section.trCopy(b, ["name", "description", "announcementsOnly"])
                section["version"] = section.trNum("version") + 1
                trPut("trialSections", section)
                return section
            case "topics", "resources": return try trialCircleContent(r, circle)
            default: throw deny("该频道暂不可用")
            }
        }
        trPut("trialCircles", circle)
        return trialCircleView(circle)
    }
}

extension TrialCampus {
    private func trialCircleContent(_ r: TrialRequest, _ circle: TrialRow) throws -> Any {
        let file = r.trPart(2) == "resources", key = file ? "trialFiles" : "trialTopics"
        let id = circle.trNum(), target = r.trID(3), action = r.trPart(4), b = r.body
        let parent = r.trQuery("parentId"), staff = trialCircleStaff(circle)
        let entries = trialCircleRows(key, id)
        if r.parts.count == 3 && r.method == "GET" {
            var selected = entries.filter { row in
                if r.trMode == "mine" && row.trNum("authorId") != who { return false }
                if r.trMode == "saved" && !row.trIDs("saved").contains(who) { return false }
                if !row.trMatches(r.query["q"] ?? "", ["title", "description", "fileName", "content"]) { return false }
                if file {
                    if r.query["format"] == "pdf" { return row.trText("contentType") == "application/pdf" }
                    if r.query["format"] == "notes" { return row.trText("contentType") != "application/pdf" }
                    return true
                }
                if row.trNum("parentId") != parent { return false }
                let section = r.trQuery("sectionId")
                if section > 0 && row.trNum("sectionId") != section { return false }
                if r.query["layer"] == "primary" { return row.trNum("rootReplyId") == 0 }
                if r.query["layer"] == "children" { return row.trNum("rootReplyId") == r.trQuery("rootReplyId") }
                return true
            }
            if !file && parent == 0 {
                selected.sort { $0.trYes("pinned") != $1.trYes("pinned") ? $0.trYes("pinned") : $0.trNum() > $1.trNum() }
            } else if parent != 0 { selected.sort { $0.trNum() < $1.trNum() } }
            return page(selected.map { file ? trialAuthored($0, circle) : trialTopicView($0, circle) }, r)
        }
        var item: TrialRow
        if r.method == "POST" && r.parts.count == 3 {
            item = ["id": nextID(), "authorId": who, "circleId": id, "createdAt": iso(), "title": b.trText("title")]
            if file {
                try trCheck(staff || !circle.trYes("uploadManagersOnly"), "该圈仅管理员能上传资料")
                let uploaded = try trialUpload(b)
                guard let data = b["data"] as? Data,
                      try ChannelDocument.validate(name: b.trText("fileName"), bytes: data) == b.trText("contentType")
                else { throw deny("资料格式不符") }
                item.merge(uploaded) { _, value in value }
                item["description"] = b.trText("description")
            } else {
                item["content"] = b.trText("content")
                item["pinned"] = false
                try trCheckPhotos(b.trIDs("imageIds"), purpose: "circle")
                item.trCopy(b, ["labels", "imageIds"])
                if b.trNum("fileId") > 0 {
                    let allowed = trialCircleRows("trialFiles", id).contains { $0.trNum() == b.trNum("fileId") }
                    try trCheck(allowed, "资料已不可见")
                    item["fileId"] = b.trNum("fileId")
                }
                if parent != 0 {
                    guard let original = entries.first(where: { $0.trNum() == parent && $0.trNum("parentId") == 0 }),
                          !original.trYes("repliesLocked") else { throw deny("这篇讨论暂不能回复") }
                    item["parentId"] = parent
                    var recipient = original.trNum("authorId")
                    if b.trNum("replyToId") > 0 {
                        guard let reply = entries.first(where: { $0.trNum() == b.trNum("replyToId") && $0.trNum("parentId") == parent })
                        else { throw deny("这条回复已不可见") }
                        item["replyToId"] = reply.trNum()
                        item["rootReplyId"] = reply.trNum("rootReplyId") > 0 ? reply.trNum("rootReplyId") : reply.trNum()
                        recipient = reply.trNum("authorId")
                    }
                    if recipient != who && circle.trIDs("members").contains(recipient) {
                        notify(recipient, title: "有人回复了你的讨论", text: circle.trText("name"),
                               target: "unipo://circle/\(id)/topic/\(parent)")
                    }
                } else if b.trNum("sectionId") > 0 {
                    guard let section = trFind("trialSections", b.trNum("sectionId")), section.trNum("circleId") == id,
                          staff || !section.trYes("announcementsOnly") else { throw deny("该分区仅管理员能发布内容") }
                    item["sectionId"] = section.trNum()
                }
            }
            trPut(key, item)
        } else {
            guard let record = entries.first(where: { $0.trNum() == target }) else { throw deny("内容已移除") }
            item = record
            if r.method == "DELETE" {
                try trCheck(staff || item.trNum("authorId") == who, "只能删除自己发布的内容")
                trialRemoveContent(key, target)
                return true
            }
            if r.method == "PUT" {
                switch action {
                case "favorite":
                    item.trToggle("saved", who, r.trOn)
                    var times = item.trMap("savedAt")
                    times[String(who)] = r.trOn ? iso() : nil
                    item["savedAt"] = times
                case "like": item.trToggle("likes", who, r.trOn)
                case "pin", "lock":
                    try trCheck(staff && item.trNum("parentId") == 0, "只有管理员能调整讨论状态")
                    item[action == "pin" ? "pinned" : "repliesLocked"] = r.trOn
                default: throw deny("暂不支持此操作")
                }
                trPut(key, item)
            }
        }
        return file ? trialAuthored(item, circle) : trialTopicView(item, circle)
    }
    private func trialRemoveContent(_ key: String, _ id: Int64) {
        state[key] = rows(key).filter { $0.trNum() != id && $0.trNum("parentId") != id }
        if key == "trialTopics" {
            for var row in rows(key) where row.trNum("replyToId") == id || row.trNum("rootReplyId") == id {
                if row.trNum("replyToId") == id { row["replyToId"] = nil }
                if row.trNum("rootReplyId") == id { row["rootReplyId"] = nil }
                trPut(key, row)
            }
        } else if key == "trialCircles" {
            for list in ["trialFiles", "trialTopics", "trialSections"] {
                state[list] = rows(list).filter { $0.trNum("circleId") != id }
            }
        }
    }
    private func trialCommunityFlags(_ r: TrialRequest) throws -> Any {
        let mine = r.query["mine"] != "false"
        let reviewer = tdCan("report.handle")
        let flags = rows("trialFlags").filter { mine ? $0.trNum("userId") == who : reviewer && $0.trText("status") == "OPEN" }
        let objectKeys = ["MARKET": "trialItems", "CIRCLE": "trialCircles", "TOPIC": "trialTopics", "RESOURCE": "trialFiles"]
        if r.parts.count == 2 { return page(flags, r) }
        if ["actions", "appeals"].contains(r.trPart(2)) { return page([], r) }
        if r.method == "POST", let store = objectKeys[r.trPart(2)], trFind(store, r.trID(3)) != nil {
            let flag: TrialRow = ["id": nextID(), "userId": who, "kind": r.trPart(2), "objectId": r.trID(3),
                                  "status": "OPEN", "createdAt": iso(), "reason": r.body.trText("reason")]
            trPut("trialFlags", flag)
            notify(4, title: "有新的社区反馈", text: flag.trText("reason"))
            return flag
        }
        guard var flag = trFind("trialFlags", r.trID(2)), let key = objectKeys[flag.trText("kind")] else { throw deny("找不到这条记录") }
        if r.trPart(3) == "receipt" {
            try trCheck(flag.trNum("userId") == who)
            return ["report": flag]
        }
        try trCheck(reviewer, "需要校园审核权限")
        let id = flag.trNum("objectId")
        if r.method == "PUT" {
            try trCheck(flag.trText("status") == "OPEN", "反馈已处理")
            if r.body.trYes("remove") {
                trialRemoveContent(key, id)
            }
            flag["status"] = r.body.trYes("remove") ? "REMOVED" : "DISMISSED"
            flag["decision"] = r.body.trText("reason")
            flag["decidedAt"] = iso()
            trPut("trialFlags", flag)
            notify(flag.trNum("userId"), title: "你的反馈已有回复", text: r.body.trText("reason"))
            return flag
        }
        let row = trFind(key, id) ?? [:]
        let text = ["title", "name", "content", "description"].map { row.trText($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return ["flag": flag, "active": !row.isEmpty, "text": text] as TrialRow
    }
}

// MARK: - Campus voting and student submissions

extension TrialCampus {
    /// Use the same local timestamps and term boundaries as the study archive.
    /// Replies count distinct classmates rather than individual comments.
    private func trialYear(_ r: TrialRequest) throws -> TrialRow {
        let calendar = ActivityTime.calendar, year = Int(r.trID(2))
        guard r.method == "GET", year >= 2020, year <= calendar.component(.year, from: Date()),
              let january = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else {
            throw deny("请选择有效的回顾年份")
        }
        let months: (Int, Int)
        switch r.query["term"] ?? "year" {
        case "year": months = (0, 12)
        case "spring": months = (1, 8)
        case "autumn": months = (8, 13)
        default: throw deny("请选择有效学期")
        }
        guard let start = calendar.date(byAdding: .month, value: months.0, to: january),
              let end = calendar.date(byAdding: .month, value: months.1, to: january) else { throw deny("无法读取学期") }
        func during(_ stamp: String) -> Bool {
            guard let time = ActivityTime.parse(stamp) else { return false }
            return time >= start && time < end
        }
        let attended = rows("trialRegistrations").filter {
            $0.trNum("userId") == who && during($0.trText("checkedInAt"))
        }.count
        let mutual = rows("people").filter { peer in
            let other = peer.trNum()
            guard other != who, !blocked(other), follows(who, other), follows(other, who) else { return false }
            let seed = state.trText("trialSeededFollowsAt")
            let sent = state["followedAt:\(who):\(other)"] as? String ?? seed
            let received = state["followedAt:\(other):\(who)"] as? String ?? seed
            return during(max(sent, received))
        }.count
        let progress = try studies(TrialRequest("achievements/me")) as? TrialRow ?? [:]
        let badges = (progress["badges"] as? [TrialRow] ?? []).filter { during($0.trText("earnedAt")) }.count
        let tasks = (state["trialChecked:\(who)"] as? [String: String] ?? [:]).values.filter(during).count
        let personal = rows("trialPersonal").filter { $0.trNum("owner") == who && during($0.trText("completedAt")) }.count
        let visible = rows("posts").filter { $0.trText("status") == "published" }
        let posts = visible.filter { $0.trNum("authorId") == who && during($0.trText("publishedAt")) }.count
        let stories = rows("trialEntries").filter {
            $0.trText("kind") == "STORY" && $0.trText("status") == "LIVE" && $0.trNum("authorId") == who &&
                during($0.trText("publishedAt")) && trFind("trialEntries", $0.trNum("parentId"))?.trText("status") == "LIVE"
        }.count
        let authors = rows("comments").compactMap { reply -> Int64? in
            guard reply.trNum("authorId") == who, during(reply.trText("createdAt")),
                  !["hidden", "deleted"].contains(reply.trText("status")),
                  let post = visible.first(where: { $0.trNum() == reply.trNum("postId") }),
                  post.trNum("authorId") != who else { return nil }
            return post.trNum("authorId")
        }
        return ["year": year, "attended": attended, "mutual": mutual, "completed": tasks + personal,
                "stories": posts + stories, "badges": badges, "replies": Set(authors).count]
    }

    private func seedTrialEntries() {
        var entries = [TrialRow]()
        func entry(_ id: Int64, _ kind: String, _ category: String, _ title: String, _ text: String,
                   _ owner: Int64, _ extra: TrialRow = [:]) {
            var row: TrialRow = ["id": id, "kind": kind, "title": title, "category": category, "body": text,
                                 "authorId": owner, "status": "LIVE", "points": 0, "samples": 0,
                                 "submittedAt": iso(-259200), "publishedAt": iso(-172800)]
            row.merge(extra) { _, value in value }
            entries.append(row)
        }
        func poll(_ id: Int64, _ title: String, _ text: String, _ delay: Double,
                  _ options: [String], _ scores: [Int], _ images: [Int] = []) {
            let end = iso(delay)
            entry(id, "POLL", "投票", title, text, 4, ["points": scores.reduce(0, +), "endsAt": end,
                                                        "options": options, "samples": options.count])
            for (offset, name) in options.enumerated() {
                var option: TrialRow = ["parentId": id, "points": scores[offset], "endsAt": end, "bundledOption": true]
                if images.indices.contains(offset) { option["imageId"] = images[offset] }
                entry(id * 10 + Int64(offset + 1), "ENTRY", "作品", name, "", 4, option)
            }
        }
        poll(841, "谁是图书馆的最佳监考员？", "三位老师都已就位，今天你给谁投票？", 259200,
             ["门口值班的大橘", "窗边打盹的小灰", "翻书包的奶糖"], [38, 27, 31], [506, 507, 508])
        poll(843, "周末一起去哪里放松？", CampusDraft.pollNote, 86400,
             ["湖边看日落", "操场夜跑", "草地音乐会", "旧书交换"], [12, 5, 23, 8])
        poll(842, "期末周最想加开的夜宵档", "一人选一样，看看哪些呼声最高。", -3600,
             ["砂锅米线", "鸡蛋灌饼", "红豆小圆子", "酸辣粉"], [56, 27, 42, 33])
        entry(844, "CAT", "在校", "年糕", "总爱把尾巴绕在脚边，晒太阳的时候就别打扰它啦。", 8,
              ["imageId": 506, "points": 35])
        entry(845, "CAT", "在校", "小灰", "喜欢窗台和翻书的声音。", 2, ["imageId": 507, "points": 26])
        entry(846, "DISH", "新生推荐", "番茄牛肉面", "汤底浓，想吃溏心蛋可以单加。", 5,
              ["subtitle": "二食堂一楼 · 面档", "priceCents": 1000, "waitMinutes": 4, "imageId": 509])
        entry(847, "PLACE", "打印", "北区自助打印点", "图书馆大厅右转，支持双面黑白打印。", 4,
              ["subtitle": "工作日 8:00 至 21:00"])
        entry(848, "STORY", "故事", "年糕的第一张校历照片", "学生摄影社把它选作了九月的封面。", 2,
              ["parentId": 844, "imageId": 506])
        entry(849, "POLL", "投票", "春季校园市集，先逛哪个摊？", CampusDraft.pollNote, 7,
              ["status": "PENDING", "options": ["手作", "旧书"], "endsAt": iso(432000)])
        for (id, title) in [(8491, "手作"), (8492, "旧书")] {
            entry(Int64(id), "ENTRY", "作品", title, "", 7,
                  ["parentId": 849, "status": "BUNDLED", "bundledOption": true, "endsAt": iso(432000)])
        }
        state["trialEntries"] = entries
        addTrialEveningPoll()
    }

    /// A closed two-option poll for local preview. Derive every displayed
    /// count from the same fictional ballots used for “我投过” and “我的选择”.
    func addTrialEveningPoll() {
        guard !state.localFlag("eveningBallot1") else { return }
        state["eveningBallot1"] = true
        guard var entries = state["trialEntries"] as? [TrialRow],
              entries.contains(where: { $0.trNum() == 841 && $0.trText("kind") == "POLL" }),
              !entries.contains(where: { [840, 8401, 8402].contains($0.trNum()) || $0.trNum("parentId") == 840 }),
              isCampusSample(4) else { return }
        let voters: [(Int64, Int64)] = [
            (2,8401), (3,8402), (5,8401), (6,8401), (7,8402), (8,8401), (9,8402), (10,8401)
        ]
        guard voters.allSatisfy({ isCampusSample($0.0) }) else { return }
        let votes = Dictionary(uniqueKeysWithValues: voters.map { (String($0.0), $0.1) })
        let choices: [(Int64, String)] = [(8401, "草地电影"), (8402, "树下音乐会")]
        let stamp: TrialRow = ["authorId":4, "status":"LIVE", "submittedAt":iso(-432000),
                               "publishedAt":iso(-345600), "endsAt":iso(-86400)]
        var topic = stamp
        topic.merge(["id":840, "kind":"POLL", "category":"投票", "title":"校运会结束后，去哪儿放松？",
                     "body":"跑完接力，想和大家在操场边再待一会儿。", "votes":votes,
                     "options":choices.map { $0.1 }, "samples":choices.count, "points":votes.count]) { _, new in new }
        entries.append(topic)
        for (id, title) in choices {
            var option = stamp
            let count = votes.values.filter { $0 == id }.count
            option.merge(["id":id, "parentId":840, "kind":"ENTRY", "category":"作品", "title":title,
                          "body":"", "bundledOption":true, "points":count, "samples":0]) { _, new in new }
            entries.append(option)
        }
        state["trialEntries"] = entries
    }

    private func trialClosed(_ row: TrialRow) -> Bool {
        row["endsAt"] != nil && (ActivityTime.parse(row.trText("endsAt")) ?? .distantPast) <= Date()
    }
    private func trialAudience(_ row: TrialRow) -> Bool {
        let me = person(who)
        let school = me.trNum("schoolId")
        guard school > 0, row["schoolId"] == nil || row.trNum("schoolId") == school else { return false }
        switch row.trText("scope") {
        case "", "SCHOOL": return row["scopeId"] == nil || row.trNum("scopeId") == school
        case "COLLEGE": return row.trNum("scopeId") > 0 && row.trNum("scopeId") == me.trNum("collegeId")
        case "MAJOR": return row.trNum("scopeId") > 0 && row.trNum("scopeId") == me.trNum("majorId")
        default: return false
        }
    }

    private func trialLiveEntry(_ row: TrialRow) -> Bool {
        guard row.trText("status") == "LIVE", !blocked(row.trNum("authorId")), trialAudience(row) else { return false }
        if row.trNum("parentId") == 0 { return true }
        guard let parent = trFind("trialEntries",row.trNum("parentId")) else { return false }
        return parent.trText("status") == "LIVE" && trialAudience(parent) && !blocked(parent.trNum("authorId")) &&
            parent.trText("scope") == row.trText("scope") && parent.trNum("scopeId") == row.trNum("scopeId")
    }

    func trialEntryView(_ entry: TrialRow) -> TrialRow {
        let id = entry.trNum()
        var row = entry
        let parent = trFind("trialEntries", entry.trNum("parentId"))
        let ballot = parent ?? entry
        let choice = ballot.trMap("votes").trNum(String(who))
        let poll = entry.trText("kind") == "POLL"
        let closed = trialClosed(ballot)
        let mine = entry.trNum("authorId") == who
        let reviewer = !mine && tdCan("report.handle")
        row["mine"] = mine
        row["voted"] = poll ? choice != 0 : choice == id
        row["closed"] = closed
        row["flagged"] = reviewer && !entry.trIDs("flags").isEmpty
        row["reasons"] = reviewer ? (entry["reasons"] ?? [String]()) : [String]()
        if !mine && !reviewer { row["decision"] = nil }
        if entry.trNum("imageId") > 0 { row["imageUrl"] = trPhoto(entry.trNum("imageId")) }
        if poll {
            let options = rows("trialEntries").filter {
                $0.trNum("parentId") == id && $0.trText("status") == "LIVE" && !blocked($0.trNum("authorId"))
            }
            row["choiceUnavailable"] = choice != 0 && !options.contains { $0.trNum() == choice }
            row["choicePreview"] = options.filter { $0.trYes("bundledOption") }.map { option -> TrialRow in
                var short: TrialRow = ["id": option.trNum(), "title": option.trText("title")]
                if closed { short["points"] = option.trNum("points") }
                return short
            }
        }
        if ballot.trText("category") == "投票" && !closed && choice == 0 && !poll { row["points"] = 0 }
        for key in ["votes", "flags", "authorId"] { row[key] = nil }
        return row
    }
    private func trialEntries(_ r: TrialRequest) throws -> Any {
        let b = r.body, id = r.trID(2), canReview = tdCan("report.handle")
        let me = person(who), school = me.trNum("schoolId")
        let entries = rows("trialEntries").filter {
            !blocked($0.trNum("authorId")) && ($0["schoolId"] == nil || $0.trNum("schoolId") == school)
        }
        if r.parts.count == 2 && r.method == "GET" {
            let mode = r.trMode, parent = r.trQuery("parentId")
            try trCheck(mode != "queue" || canReview, "需要校园审核权限")
            if parent > 0 {
                guard let owner = entries.first(where: { $0.trNum() == parent }),
                      trialLiveEntry(owner) || owner.trNum("authorId") == who || canReview else { throw deny("内容不可见") }
            }
            var list = entries.filter { row -> Bool in
                let status = row.trText("status")
                if mode == "mine" { return row.trNum("authorId") == who && !row.trYes("bundledOption") }
                if mode == "queue" {
                    return row.trNum("authorId") != who && (status == "PENDING" || (status == "LIVE" && !row.trIDs("flags").isEmpty))
                }
                guard row.trText("kind") == r.query["kind"], row.trNum("parentId") == parent else { return false }
                if parent == 0 && !trialAudience(row) { return false }
                if parent > 0 {
                    guard let main = trFind("trialEntries",parent), main.trText("scope") == row.trText("scope"),
                          main.trNum("scopeId") == row.trNum("scopeId") else { return false }
                    if status == "BUNDLED" { return main.trText("status") == "PENDING" && (canReview || main.trNum("authorId") == who) }
                    if main.trText("status") != "LIVE" { return false }
                }
                guard status == "LIVE", row.trMatches(r.query["q"] ?? "", ["title", "category", "subtitle", "body"]) else { return false }
                if let category = r.query["tag"], category != row.trText("category") { return false }
                switch mode {
                case "open": return !trialClosed(row)
                case "closed": return trialClosed(row)
                case "participated": return row.trMap("votes").trNum(String(who)) != 0
                case "budget": return row["priceCents"] != nil && row.trNum("priceCents") <= 1000
                case "quick": return row["waitMinutes"] != nil && row.trNum("waitMinutes") <= 5
                case "new": return row.trText("category") == "本周新品"
                default: return true
                }
            }
            if mode == "top" { list.sort { $0.trNum("points") > $1.trNum("points") } }
            var result = page(list.map(trialEntryView), r)
            result["canReview"] = canReview
            return result
        }
        let restrictedRoute = r.path == "campus/entries/scoped-poll"
        if (r.parts.count == 2 || restrictedRoute) && r.method == "POST" {
            guard school > 0, b["expectedSchoolId"] == nil || b.trNum("expectedSchoolId") == school else {
                throw deny("学校已变化，请重新确认")
            }
            if restrictedRoute {
                guard b.trText("kind") == "POLL", b.trNum("expectedSchoolId") == school,
                      ["COLLEGE","MAJOR"].contains(b.trText("scope")) else { throw deny("请核对投票范围") }
            }
            var scope = b.trText("scope"), target = b.trNum("scopeId")
            if !scope.isEmpty || target != 0 {
                guard b.trText("kind") == "POLL", !scope.isEmpty, target > 0, trialAudience(b),
                      scope == "SCHOOL" || restrictedRoute else { throw deny("发布范围已变化，请重新确认") }
            }
            let kind = b.trText("kind"), options = b["options"] as? [String] ?? []
            guard let type = CampusKind(rawValue: kind), type.isPublicBoard == (b.trNum("parentId") == 0),
                  type.categories.contains(b.trText("category")), !b.trText("title").isEmpty else { throw deny("请核对投稿主题和分类") }
            if type == .review { try trCheck((1...5).contains(b.trNum("rating")), "请给菜品打分") }
            if kind == "POLL" {
                try trCheck((ActivityTime.parse(b.trText("endsAt")) ?? .distantPast) > Date(), "请重新设置截止时间")
                try trCheck(CampusDraft.validChoices(options) || (options.isEmpty && b.trText("category") != "投票"), "请检查投票选项")
            }
            if b.trNum("parentId") > 0 {
                guard let main = trFind("trialEntries", b.trNum("parentId")), trialLiveEntry(main),
                      main.trText("category") != "投票", !trialClosed(main), !blocked(main.trNum("authorId")),
                      CampusKind(rawValue: main.trText("kind"))?.child?.rawValue == kind else { throw deny("原内容已不可投稿") }
                scope = main.trText("scope")
                target = main.trNum("scopeId")
            }
            let restricted = scope == "MAJOR" || scope == "COLLEGE"
            if b.trNum("imageId") > 0 { try trCheckPhotos([b.trNum("imageId")], purpose: restricted ? "poll_photo" : "campus") }
            let created = nextID(), stamp = iso()
            var row: TrialRow = ["id": created, "authorId": who, "status": "PENDING", "points": 0, "samples": 0, "submittedAt": stamp]
            row.trCopy(b, ["kind", "category", "title", "subtitle", "body", "parentId", "imageId", "latitude",
                           "longitude", "priceCents", "waitMinutes", "rating", "endsAt", "options"])
            row["schoolId"] = school
            if !scope.isEmpty { row["scope"] = scope; row["scopeId"] = target }
            trPut("trialEntries", row)
            for option in options {
                var choice: TrialRow = ["id": nextID(), "parentId": created, "authorId": who, "kind": "ENTRY",
                                        "category": "作品", "title": option, "body": "", "points": 0, "samples": 0,
                                        "status": "BUNDLED", "bundledOption": true, "submittedAt": stamp, "endsAt": b.trText("endsAt")]
                choice.trCopy(row,["schoolId","scope","scopeId"])
                trPut("trialEntries", choice)
            }
            if who != 4 { notify(4, title: "有一份新的校园投稿", text: b.trText("title"), target: "unipo://entry/\(created)") }
            return trialEntryView(row)
        }
        guard var row = entries.first(where: { $0.trNum() == id }) else { throw deny("找不到这条校园内容") }
        let owner = row.trNum("authorId"), live = row.trText("status") == "LIVE"
        try trCheck(trialLiveEntry(row) || owner == who || canReview)
        if r.method == "GET" { return trialEntryView(row) }
        switch r.trPart(3) {
        case "vote":
            try trCheck(trialLiveEntry(row) && ["CAT", "ENTRY"].contains(row.trText("kind")))
            var ballot = trFind("trialEntries", row.trNum("parentId")) ?? row
            try trCheck(ballot.trText("status") == "LIVE" && !blocked(ballot.trNum("authorId")), "主题已下架")
            var votes = ballot.trMap("votes")
            if votes.trNum(String(who)) == id { return trialEntryView(row) }
            try trCheck(!trialClosed(ballot), "投票已结束")
            try trCheck(votes.trNum(String(who)) == 0, "你已经投过票了")
            votes[String(who)] = id
            ballot["votes"] = votes
            ballot["points"] = ballot.trNum("points") + 1
            trPut("trialEntries", ballot)
            if ballot.trNum() == id { row = ballot }
            else { row["points"] = row.trNum("points") + 1 }
        case "flag":
            try trCheck(trialLiveEntry(row) && owner != who && ["位置或隐私", "信息有误", "不当内容", "其他"].contains(b.trText("reason")),
                        "请核对举报内容和原因")
            if row.trIDs("flags").contains(who) { return true }
            row.trToggle("flags", who, true)
            row["reasons"] = (row["reasons"] as? [String] ?? []) + [b.trText("reason")]
            trPut("trialEntries", row)
            if owner != 4 { notify(4, title: "有校园内容需要核实", text: row.trText("title"), target: "unipo://entry/\(id)") }
            return true
        case "review":
            let action = b.trText("action")
            let authorWithdraws = action == "WITHDRAW" && owner == who && !row.trYes("bundledOption")
            let pending = row.trText("status") == "PENDING"
            try trCheck((authorWithdraws && (live || pending)) ||
                        (canReview && owner != who && ((pending && ["APPROVE", "REJECT"].contains(action)) ||
                            (live && (action == "REMOVE" || (action == "KEEP" && !row.trIDs("flags").isEmpty))))),
                        "处理权限或投稿状态已变化")
            if action == "APPROVE" { try trCheck(!trialClosed(row), "该投票已经结束") }
            let status = ["APPROVE": "LIVE", "KEEP": "LIVE", "WITHDRAW": "WITHDRAWN", "REJECT": "REJECTED"][action] ?? "REMOVED"
            if var parent = trFind("trialEntries", row.trNum("parentId")) {
                if action == "APPROVE" {
                    try trCheck(parent.trText("status") == "LIVE" && !trialClosed(parent), "原主题已结束或下架")
                }
                let change: Int64 = action == "APPROVE" ? 1 : (live && action != "KEEP" ? -1 : 0)
                if row.trText("kind") == "REVIEW" && change != 0 {
                    parent["points"] = max(0, parent.trNum("points") + change * row.trNum("rating"))
                    parent["samples"] = max(0, parent.trNum("samples") + change)
                    trPut("trialEntries", parent)
                } else if row.trText("kind") == "ENTRY" && change < 0 {
                    parent["points"] = max(0, parent.trNum("points") - row.trNum("points"))
                    trPut("trialEntries", parent)
                }
            }
            for reporter in row.trIDs("flags") {
                notify(reporter, title: "你反馈的校园内容已复核", text: status == "LIVE" ? "经复核保留原内容" : "该内容已下架")
            }
            row["status"] = status
            row["decision"] = b.trText("reason")
            row["reasons"] = [String]()
            row["flags"] = [Int64]()
            if action == "APPROVE" { row["publishedAt"] = iso() }
            for var child in rows("trialEntries") where child.trNum("parentId") == id {
                if child.trText("status") == "BUNDLED" || (status != "LIVE" && ["LIVE", "PENDING"].contains(child.trText("status"))) {
                    child["status"] = status
                    if status == "LIVE" { child["publishedAt"] = iso() }
                    trPut("trialEntries", child)
                }
            }
            if owner != who {
                notify(owner, title: action == "APPROVE" ? "你的投稿已发布" : "投稿有处理结果", text: row.trText("title"),
                       target: "unipo://entry/\(id)")
            }
        default: throw deny("暂不支持此操作")
        }
        trPut("trialEntries", row)
        return trialEntryView(row)
    }
}

extension TrialCampus {
    func communityCard(_ url: String) -> TrialRow? {
        guard let value = URL(string: url), let target = CampusLink(url: value), target.attachmentURL == url else { return nil }
        var card: TrialRow = ["url": url]
        switch target {
        case .market(let id):
            guard let item = trFind("trialItems", id), trMarketVisibleSeller(item),
                  ["LISTED", "RESERVED"].contains(item.trText("status")) else { return nil }
            card["kind"] = "MARKET"
            card["title"] = item["title"]
            card["detail"] = [item.trText("condition"), item.trText("handover")].joined(separator: " · ")
            card["priceCents"] = item["priceCents"]
            card["state"] = item["status"]
            if let first = trMarketCover(item) { card["coverUrl"] = trMediaPath(first) }
        case .channel(let id):
            guard let group = trFind("trialCircles", id), !blocked(group.trNum("ownerId")) else { return nil }
            card["kind"] = "CIRCLE"
            card["title"] = group["name"]
            card["detail"] = "\(group.trIDs("members").count) 位成员 · " + group.trText("category")
            if !group.trIDs("members").contains(who) { card["state"] = "JOIN" }
        case .discussion(let id, let topic), .resource(let id, let topic):
            let file: Bool
            if case .resource = target { file = true } else { file = false }
            guard let group = trialVisibleCircle(id), let row = trFind(file ? "trialFiles" : "trialTopics", topic),
                  row.trNum("circleId") == id, row.trNum("parentId") == 0, !blocked(row.trNum("authorId")) else { return nil }
            card["kind"] = file ? "FILE" : "TOPIC"
            card["title"] = row.trText("title").isEmpty ? String(row.trText("content").prefix(50)) : row.trText("title")
            card["detail"] = group["name"]
            card["fileName"] = row["fileName"]
            if let image = row.trIDs("imageIds").first { card["coverUrl"] = trMediaPath(image) }
        case .entry(let id):
            guard let row = trFind("trialEntries", id), trialLiveEntry(row),
                  row.trNum("parentId") == 0 else { return nil }
            card["kind"] = row["kind"]
            card["title"] = row["title"]
            card["detail"] = row["category"]
            if row.trText("kind") == "POLL" {
                card["state"] = trialClosed(row) ? "CLOSED" : "OPEN"
                if let date = ActivityTime.parse(row.trText("endsAt")) {
                    let df = DateFormatter()
                    df.locale = Locale(identifier: "zh_CN")
                    df.timeZone = ActivityTime.zone
                    df.dateFormat = "M月d日 HH:mm 截止"
                    card["excerpt"] = df.string(from: date)
                }
            } else {
                card["state"] = "LIVE"
                card["excerpt"] = row["subtitle"] ?? row["body"]
            }
            if row.trNum("imageId") > 0 { card["coverUrl"] = trPhoto(row.trNum("imageId")) }
        default: return nil
        }
        return card
    }
}

extension TrialCampus {
    func trialMayViewPhoto(_ id: Int64, purpose: String) -> Bool {
        guard id > 0 else { return false }
        switch purpose {
        case "market":
            return rows("trialItems").contains { item in
                guard trMarketVisibleSeller(item), item.trText("status") != "DELETED",
                      item.trIDs("imageIds").contains(id) else { return false }
                let owner = item.trNum("sellerId")
                return (owner == who || trMarketCoverAllowed(item)) && trMarketImage(id, owner:owner)
            }
        case "circle":
            return rows("trialTopics").contains { topic in
                topic.trIDs("imageIds").contains(id) && !blocked(topic.trNum("authorId")) &&
                    trialVisibleCircle(topic.trNum("circleId")) != nil
            }
        case "room":
            return rows("trialRooms").contains { room in
                room.trText("avatarUrl") == trPhoto(id) && !blocked(room.trNum("ownerId")) &&
                    (room.trText("entryMode") == "APPROVAL" || trJoinedRoom(room, who) ||
                        room.trMap("seats").trMap(String(who)).trText("role") == "INVITED")
            }
        case "campus","poll_photo":
            return rows("trialEntries").contains { entry in
                let scoped = ["MAJOR","COLLEGE"].contains(entry.trText("scope"))
                guard entry.trNum("imageId") == id, (purpose == "poll_photo") == scoped,
                      !blocked(entry.trNum("authorId")),
                      entry["schoolId"] == nil || entry.trNum("schoolId") == person(who).trNum("schoolId") else { return false }
                return trialLiveEntry(entry) || tdCan("report.handle")
            }
        default: return false
        }
    }
}

// MARK: - Marketplace

extension TrialCampus {
    /// Older fixtures predate schoolId. They were created in the original trial school.
    private func trMarketVisibleSeller(_ item: TrialRow) -> Bool {
        let school: Int64 = item["schoolId"] == nil ? 1 : item.trNum("schoolId")
        guard item.trNum() > 0, school > 0, let seller = trialVisibleStudent(item.trNum("sellerId")) else { return false }
        return seller.trNum("schoolId") == school
    }

    private func trMarketImage(_ image: Int64, owner: Int64) -> Bool {
        // The four original photos belong only to their seeded sellers. Never
        // treat a different demo scene or a circle/private upload as a product.
        if (501...504).contains(image) {
            let sellers: [Int64] = [6,1,7,3]
            return sellers[Int(image - 501)] == owner
        }
        guard image > 0, let upload = trFind("photos", image) else { return false }
        return upload.trNum("owner") == owner && upload.trText("purpose") == "market"
    }

    private func trMarketParticipation(_ item: TrialRow, buyer: Int64) -> [TrialRow] {
        guard buyer > 0, buyer != item.trNum("sellerId") else { return [] }
        return rows("trialMeetings").filter { row in
            row.trNum("itemId") == item.trNum() && row.trNum("sellerId") == item.trNum("sellerId") &&
            row.trNum("buyerId") == buyer && ["REQUESTED","ACCEPTED","COMPLETED"].contains(row.trText("status"))
        }
    }

    func trMarketReadable(_ item: TrialRow) -> Bool {
        guard trMarketVisibleSeller(item), item.trText("status") != "DELETED" else { return false }
        if item.trNum("sellerId") == who { return true }
        let status = item.trText("status")
        if ["LISTED","RESERVED"].contains(status) { return true }
        if !["OFFLINE","SOLD"].contains(status) { return false }
        if item.trIDs("saved").contains(who) { return true }
        return status == "SOLD" && !trMarketParticipation(item, buyer:who).isEmpty
    }

    // A saved, offline description does not grant photo access. A sold cover
    // needs a completed purchase, ownership or a current favorite.
    private func trMarketCoverAllowed(_ item: TrialRow) -> Bool {
        let status = item.trText("status")
        if ["LISTED","RESERVED"].contains(status) { return true }
        guard status == "SOLD" else { return false }
        if item.trNum("sellerId") == who || item.trIDs("saved").contains(who) { return true }
        return trMarketParticipation(item,buyer:who).contains { $0.trText("status") == "COMPLETED" }
    }

    func trMarketCover(_ item: TrialRow) -> Int64? {
        guard trMarketVisibleSeller(item), trMarketCoverAllowed(item),
              let first = item.trIDs("imageIds").first, trMarketImage(first,owner:item.trNum("sellerId"))
        else { return nil }
        return first
    }

    /// Check a fresh draft and its eventual send separately. A seller cannot
    /// attach an unsolicited listing to an unrelated student's conversation.
    func trMarketCanAttach(_ item: TrialRow, peer: Int64) -> Bool {
        guard peer != who, trialVisibleStudent(peer) != nil, trMarketVisibleSeller(item) else { return false }
        let seller = item.trNum("sellerId")
        guard seller == who || seller == peer else { return false }
        let status = item.trText("status")
        if seller == peer && status == "LISTED" { return true }
        let history = trMarketParticipation(item,buyer:seller == who ? peer : who)
        let state = history.max { $0.trNum() < $1.trNum() }?.trText("status")
        switch status {
        case "LISTED": return state == "REQUESTED" || state == "ACCEPTED"
        case "RESERVED": return state == "ACCEPTED"
        case "SOLD": return state == "COMPLETED"
        default: return false
        }
    }

    private func trMarketCanDelete(_ item: TrialRow) -> Bool {
        let status = item.trText("status")
        guard who == item.trNum("sellerId"), trMarketVisibleSeller(item) else { return false }
        if status == "LISTED" || status == "OFFLINE" { return true }
        guard status == "SOLD" else { return false }
        // A buyer disappearing from the visible roster is not a receipt.
        return !rows("trialMeetings").contains { row in
            row.trNum("itemId") == item.trNum() && row.trText("status") == "COMPLETED" &&
                ActivityTime.parse(row.trText("receivedAt")) == nil
        }
    }

    /// Close only still-live rows when the seller changes the listing. Never
    /// manufacture an offer, a buyer's receipt, an appointment or a reminder.
    private func trSettleMarketHistory(_ item: TrialRow, target: String) throws {
        var records = rows("trialMeetings")
        let related = records.indices.filter { records[$0].trNum("itemId") == item.trNum() }
        guard !related.isEmpty || item.trText("status") == "RESERVED" else { return }
        let stamp = iso()
        if item.trText("status") == "RESERVED" {
            let confirmed = related.filter { records[$0].trText("status") == "ACCEPTED" }
            guard confirmed.count == 1, let index = confirmed.first,
                  records[index].trNum("sellerId") == item.trNum("sellerId"),
                  records[index].trNum("buyerId") > 0, records[index].trNum("buyerId") != item.trNum("sellerId")
            else { throw deny("这件物品的旧记录不完整，请核对后再操作") }
            records[index]["status"] = target == "SOLD" ? "COMPLETED" : "CANCELLED"
            records[index]["updatedAt"] = stamp
        }
        for index in related where records[index].trText("status") == "REQUESTED" {
            records[index]["status"] = "CANCELLED"
            records[index]["updatedAt"] = stamp
        }
        state["trialMeetings"] = records
    }

    func trialItemView(_ row: TrialRow) -> TrialRow {
        var value = row
        let saved = row.trIDs("saved")
        value["favorite"] = saved.contains(who)
        value["favoriteCount"] = saved.count
        value["mine"] = row.trNum("sellerId") == who
        value["canDelete"] = trMarketCanDelete(row)
        value["seller"] = person(row.trNum("sellerId"))
        value["photos"] = trPhotos(row.trIDs("imageIds").filter { trMarketImage($0,owner:row.trNum("sellerId")) })
        value["saved"] = nil
        return value
    }

    private func trialMeetView(_ row: TrialRow) -> TrialRow {
        let selling = row.trNum("sellerId") == who
        var result = row
        result["buyer"] = person(row.trNum("buyerId"))
        result["seller"] = person(row.trNum("sellerId"))
        result["selling"] = selling
        result["myThanks"] = row[selling ? "sellerThanks" : "buyerThanks"]
        result["peerThanks"] = row[selling ? "buyerThanks" : "sellerThanks"]
        return result
    }
    private func trialMeetingList() -> [TrialRow] {
        rows("trialMeetings").filter { row in
            let buyer = row.trNum("buyerId"), seller = row.trNum("sellerId")
            guard buyer != seller, buyer == who || seller == who, trialVisibleStudent(buyer) != nil,
                  let item = trFind("trialItems",row.trNum("itemId")), item.trNum("sellerId") == seller,
                  trMarketVisibleSeller(item) else { return false }
            let status = item.trText("status")
            return !["DELETED","REMOVED"].contains(status) ||
                ["CANCELLED","DECLINED"].contains(row.trText("status")) ||
                (status == "DELETED" && row.trText("status") == "COMPLETED")
        }.sorted { $0.trNum() > $1.trNum() }
    }
    private func trMeetMode(_ row: TrialRow, _ mode: String) -> Bool {
        let selling = row.trNum("sellerId") == who, status = row.trText("status")
        switch mode {
        case "reply": return status == "REQUESTED" && selling != row.trYes("proposedBySeller")
        case "handover": return status == "ACCEPTED"
        case "active": return status == "REQUESTED" || status == "ACCEPTED"
        case "receive": return !selling && status == "COMPLETED" && row["receivedAt"] == nil
        case "sell": return selling
        case "buy": return !selling
        default: return true
        }
    }
    private func trialMarket(_ r: TrialRequest) throws -> Any {
        guard trialVisibleStudent(who) != nil else { throw deny("请切换回当前学校后查看闲置") }
        let items = rows("trialItems").filter {
            trMarketVisibleSeller($0) && $0.trText("status") != "DELETED" &&
                ($0.trText("status") != "REMOVED" || $0.trNum("sellerId") == who)
        }
        let missing = APIError.server(code:"NOT_FOUND", message:"这件闲置已不可见", status:404)
        let q = r.query, b = r.body
        switch r.trPart(1) {
        case "summary":
            func count(_ status: String) -> Int {
                items.filter { $0.trNum("sellerId") == who && $0.trText("status") == status }.count
            }
            return ["listed": count("LISTED"), "reserved": count("RESERVED"), "offline": count("OFFLINE"),
                    "sold": count("SOLD"), "favorites": items.filter {
                        $0.trText("status") != "REMOVED" && $0.trIDs("saved").contains(who)
                    }.count,
                    "needsReply": 0, "toMeet": 0, "toReceive": 0]
        case "meetings":
            if r.method == "GET" {
                let list = trialMeetingList().filter { (r.trQuery("itemId") == 0 || $0.trNum("itemId") == r.trQuery("itemId")) &&
                    trMeetMode($0, r.trMode) }
                return page(list.map(trialMeetView), r)
            }
            throw deny("当前仅支持通过商品私信联系")
        case "watches": return try trialWatches(r, items)
        case "items": break
        default: throw deny("找不到闲置")
        }
        if r.parts.count == 2, r.method == "GET" {
            var list = items.filter { row in
                let owner = row.trNum("sellerId"), status = row.trText("status")
                if r.trMode == "mine" { if owner != who { return false } }
                else if r.trMode == "favorites" {
                    if status == "REMOVED" || !row.trIDs("saved").contains(who) { return false }
                }
                else if !["LISTED", "RESERVED"].contains(status) { return false }
                if let seller = q["sellerId"], String(owner) != seller { return false }
                for key in ["category", "condition", "status"] {
                    if let value = q[key], !value.isEmpty, row.trText(key) != value { return false }
                }
                if q["maxCents"] != nil && row.trNum("priceCents") > r.trQuery("maxCents") { return false }
                return row.trMatches(q["q"] ?? "", ["title", "description", "location"])
            }
            switch q["sort"] {
            case "low": list.sort { $0.trNum("priceCents") < $1.trNum("priceCents") }
            case "high": list.sort { $0.trNum("priceCents") > $1.trNum("priceCents") }
            default: list.sort { $0.trText("updatedAt") > $1.trText("updatedAt") }
            }
            return page(list.map(trialItemView), r)
        }
        let new = r.parts.count == 2 && r.method == "POST"
        var item: TrialRow
        if new {
            item = ["id":nextID(), "sellerId":who, "schoolId":person(who).trNum("schoolId"),
                    "createdAt":iso(), "status":"LISTED", "version":0]
        } else if let record = items.first(where: { $0.trNum() == r.trID(2) }) { item = record }
        else { throw missing }
        let seller = item.trNum("sellerId"), status = item.trText("status")
        if r.method == "GET" {
            guard r.parts.count == 3, trMarketReadable(item) else { throw missing }
            return trialItemView(item)
        }
        if r.trPart(3) == "favorite" {
            guard trMarketReadable(item) else { throw missing }
            try trCheck(seller != who && (!r.trOn || ["LISTED", "RESERVED"].contains(status)), "这件物品暂时不能收藏")
            item.trToggle("saved", who, r.trOn)
            trPut("trialItems", item)
            return trialItemView(item)
        }
        if r.trPart(3) == "meetings" { throw deny("当前仅支持通过商品私信联系") }
        try trCheck(seller == who, "仅卖家可以修改商品")
        if !new { try trVersion(item, r.method == "DELETE" ? r.trQuery("version") : b.trNum("version")) }
        if r.method == "DELETE" {
            try trCheck(trMarketCanDelete(item), "这件物品的旧记录尚未完成，暂时无法删除")
            try trSettleMarketHistory(item, target:"DELETED")
            // Keep the historical item key so completed receipts still resolve.
            item["status"] = "DELETED"
            item["updatedAt"] = iso()
            item["version"] = item.trNum("version") + 1
            trPut("trialItems",item)
            return true
        }
        if r.trPart(3) == "status" {
            let target = b.trText("status")
            try trCheck(["LISTED","OFFLINE","SOLD"].contains(target) && status != "REMOVED", "请选择有效的商品状态")
            if target == status { return trialItemView(item) }
            try trCheck(["LISTED","OFFLINE","RESERVED"].contains(status), "已售物品不能重新上架")
            try trSettleMarketHistory(item, target:target)
            item["status"] = target
            if target == "LISTED" { item["arrival"] = "RELIST" }
        } else {
            try trCheck(["LISTED", "OFFLINE"].contains(status), "当前状态不能修改商品")
            try trCheck(!b.trText("title").isEmpty && (0...10_000_000).contains(b.trNum("priceCents")), "请核对商品名称和金额")
            try trCheckPhotos(b.trIDs("imageIds"), purpose: "market", keeping: item.trIDs("imageIds"))
            if !new { try trSettleMarketHistory(item, target:status) }
            if !new && b.trNum("priceCents") < item.trNum("priceCents") {
                item["arrival"] = "DROP"
                item["previousCents"] = item["priceCents"]
            } else { item["arrival"] = "NEW" }
            item.trCopy(b, ["title", "description", "category", "condition", "priceCents", "originalPriceCents",
                            "handover", "location", "imageIds"])
        }
        item["sequence"] = nextID()
        item["updatedAt"] = iso()
        item["version"] = item.trNum("version") + 1
        trPut("trialItems", item)
        return trialItemView(item)
    }

    private func trialWatches(_ r: TrialRequest, _ items: [TrialRow]) throws -> Any {
        let mine = rows("trialWatches").filter { $0.trNum("ownerId") == who }
        func hits(_ watch: TrialRow) -> [TrialRow] {
            items.filter { item in
                guard item.trNum("sellerId") != who, item.trText("status") == "LISTED" else { return false }
                if watch.trNum("itemId") != 0 && item.trNum() != watch.trNum("itemId") { return false }
                if watch["maxCents"] != nil && item.trNum("priceCents") > watch.trNum("maxCents") { return false }
                for key in ["category", "condition"] where !watch.trText(key).isEmpty {
                    if watch.trText(key) != item.trText(key) { return false }
                }
                return item.trMatches(watch.trText("q"), ["title", "description"])
            }.map { item in
                var hit: TrialRow = ["item": trialItemView(item), "kind": item["arrival"] ?? "NEW",
                                     "sequence": item.trNum("sequence"), "unread": item.trNum("sequence") > watch.trNum("seen")]
                hit["previousCents"] = item["previousCents"]
                return hit
            }
        }
        func view(_ watch: TrialRow) -> TrialRow {
            var row = watch
            let list = hits(row)
            row["unread"] = list.filter { $0.trYes("unread") }.count
            row["through"] = list.map { $0.trNum("sequence") }.max() ?? 0
            row["itemTitle"] = items.first {
                $0.trNum() == watch.trNum("itemId") && $0.trNum("sellerId") != who && $0.trText("status") == "LISTED"
            }?["title"]
            return row
        }
        if r.parts.count == 2 {
            if r.method == "GET" { return ["items": mine.map(view), "capacity": 12] as TrialRow }
            try trCheck(mine.count < 12, "最多保留 12 个找物提醒")
            if let target = r.body["itemId"], !(target is NSNull) {
                try trCheck(items.contains {
                    $0.trNum() == r.body.trNum("itemId") && $0.trNum("sellerId") != who && $0.trText("status") == "LISTED"
                }, "物品已不可见，暂时不能添加降价提醒")
            }
            var row: TrialRow = ["id": nextID(), "ownerId": who, "seen": items.map { $0.trNum("sequence") }.max() ?? 0]
            for key in ["q", "category", "condition"] { row[key] = r.body.trText(key) }
            row.trCopy(r.body, ["itemId", "maxCents"])
            trPut("trialWatches", row)
            return view(row)
        }
        guard var watch = mine.first(where: { $0.trNum() == r.trID(2) }) else { throw deny("提醒已移除") }
        if r.trPart(3) == "matches" { return page(hits(watch), r) }
        if r.trPart(3) == "seen" {
            watch["seen"] = max(watch.trNum("seen"), r.body.trNum("through"))
            trPut("trialWatches", watch)
        } else if r.method == "DELETE" {
            state["trialWatches"] = rows("trialWatches").filter { $0.trNum() != watch.trNum() }
        } else { throw deny("请重新选择提醒") }
        return true
    }
}
