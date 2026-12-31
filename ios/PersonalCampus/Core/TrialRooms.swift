import Foundation

extension TrialCampus {
    private func trChat(_ room: TrialRow, _ r: TrialRequest) throws -> Any {
        let action = r.trPart(2), target = r.trID(3), option = r.trPart(4), b = r.body
        let id = room.trNum(), lines = trRoomLines(room), staff = trRole(room, who).staff
        if action == "reports" {
            try trCheck(staff, "需要群管理权限")
            let tickets = rows("trialRoomReports").filter { $0.trNum("groupId") == id }
            if r.method == "GET" {
                let list = tickets.compactMap { ticket -> TrialRow? in
                    guard let line = lines.first(where: { $0.trNum() == ticket.trNum("messageId") }) else { return nil }
                    var result = ticket
                    result["message"] = trLine(room, line)
                    return result
                }
                return page(list, r)
            }
            guard let ticket = tickets.first(where: { $0.trNum() == target }) else { throw deny("反馈已处理") }
            if b.trText("action") == "REMOVE", let line = lines.first(where: { $0.trNum() == ticket.trNum("messageId") }) {
                trRecall(line)
            }
            state["trialRoomReports"] = rows("trialRoomReports").filter { $0.trNum() != target }
            return true
        }
        if action == "search" || (action == "messages" && r.method == "GET" && target == 0) {
            let type = r.query["kind"] ?? b.trText("kind"), text = b.trText("text")
            let list = lines.filter { row in
                guard row.trMatches(text, ["content", "fileName"]) else { return false }
                if row.trYes("withdrawn") { return type == "ALL" && text.isEmpty }
                switch type {
                case "MENTIONS": return row.trNum("mentionId") == who
                case "FILES": return row.trText("kind") == "FILE"
                case "PHOTOS": return row.trText("kind") == "IMAGE"
                case "POLLS": return row.trText("kind") == "POLL"
                case "MINE": return row.trNum("authorId") == who
                default: return true
                }
            }.map { trLine(room, $0) }
            return action == "search" ? trBodyPage(list, r) : page(list, r)
        }
        if target == 0 && r.method == "POST" && ["messages", "attachments", "polls"].contains(action) {
            try trCheck(trCanSend(room), "目前不能在本群发言")
            let key = b.trText("clientKey")
            if !key.isEmpty, let sent = lines.first(where: { $0.trNum("authorId") == who && $0.trText("clientKey") == key }) {
                return trLine(room, sent)
            }
            var row: TrialRow = ["id": nextID(), "authorId": who, "groupId": id, "kind": "TEXT",
                                 "sentAt": iso(), "content": b.trText("content"), "clientKey": key]
            if b.trNum("replyTo") > 0 {
                try trCheck(lines.contains { $0.trNum() == b.trNum("replyTo") && !$0.trYes("withdrawn") }, "引用内容已撤回")
                row["replyTo"] = b.trNum("replyTo")
            }
            if !b.trText("mentionUid").isEmpty {
                let user = trPersonID(b.trText("mentionUid"))
                try trCheck(trJoinedRoom(room, user) && trialVisibleStudent(user) != nil, "这位同学已不在群里")
                row["mentionId"] = user
            }
            if action == "attachments" {
                let file = try trialUpload(b)
                row.merge(file) { _, next in next }
                row["kind"] = file.trText("contentType") == "image/jpeg" ? "IMAGE" : "FILE"
            } else if action == "polls" {
                var poll = TrialRow()
                poll.trCopy(b, ["mode", "endsAt", "minutes", "options"])
                try trCheck((2...8).contains((poll["options"] as? [TrialRow] ?? []).count), "请设置 2 至 8 个选项")
                row["poll"] = poll
                row["kind"] = "POLL"
                row["content"] = b.trText("title")
            }
            trPut("trialLines", row)
            var latest = room
            latest["updatedAt"] = row["sentAt"]
            trPut("trialRooms", latest)
            return trLine(room, row)
        }
        guard let index = lines.firstIndex(where: { $0.trNum() == target && !$0.trYes("withdrawn") }) else { throw deny("消息已不可见") }
        var row = lines[index]
        if option == "context" {
            let start = max(0, index - 20), stop = min(lines.count, index + 21)
            let window = lines[start..<stop].reversed().map { trLine(room, $0) }
            return ["focus": target, "items": window, "earlier": stop < lines.count, "later": start > 0] as TrialRow
        }
        if r.method == "GET" { return trLine(room, row) }
        if r.method == "DELETE" {
            try trCheck(staff || row.trNum("authorId") == who, "不能撤回他人的发言")
            trRecall(row)
            return true
        }
        switch option {
        case "report":
            trPut("trialRoomReports", ["id": nextID(), "groupId": id, "messageId": target, "reason": b.trText("reason"), "createdAt": iso()])
            return true
        case "reaction":
            var reactions = row.trMap("emoji")
            reactions[String(who)] = b.trText("emoji").isEmpty ? nil : b.trText("emoji")
            row["emoji"] = reactions
        case "ballot", "end": row["poll"] = try trVote(room, row, r)
        default: throw deny("暂时不能修改这条消息")
        }
        trPut("trialLines", row)
        return trLine(room, row)
    }
    private func trRecall(_ line: TrialRow) {
        var stub: TrialRow = ["kind": "WITHDRAWN", "content": "", "withdrawn": true]
        stub.trCopy(line, ["id", "groupId", "authorId", "sentAt", "clientKey"])
        trPut("trialLines", stub)
    }
}

extension TrialCampus {
    private func trInviteAllowed(_ seat: TrialRow) -> Bool {
        guard !seat.trYes("removed") else { return false }
        guard seat["declinedUntil"] != nil else { return true }
        guard let until = ActivityTime.parse(seat.trText("declinedUntil")) else { return false }
        return until <= Date()
    }

    private func trBlockedPair(_ first: Int64, _ second: Int64) -> Bool {
        rows("blocks").contains {
            ($0.trNum("from") == first && $0.trNum("to") == second) ||
            ($0.trNum("from") == second && $0.trNum("to") == first)
        }
    }

    private func trRevokeInvitations(_ sponsor: Int64, in seats: inout TrialRow) {
        for key in Array(seats.keys) {
            let item = seats.trMap(key)
            guard item.trText("role") == "INVITED", item.trNum("sponsorId") == sponsor else { continue }
            seats[key] = ["role":"NONE", "version":item.trNum("version") + 1] as TrialRow
        }
    }

    private func trCandidates(_ room: TrialRow, _ r: TrialRequest) throws -> TrialRow {
        try trCheck(r.method == "POST" && trRole(room,who).staff, "需要群管理权限")
        let text = r.body.trText("text").trimmingCharacters(in:.whitespacesAndNewlines)
        try trCheck(text.utf16.count <= 40, "搜索内容最多 40 个字符")
        // An explicit campus ID is an exact lookup. For example, QY109 and
        // QY1099 are two different students even though one prefixes the other.
        let code = text.uppercased()
        let byID = (code.hasPrefix("QY10") && code.count > 4 && code.dropFirst(4).allSatisfy(\.isNumber)) ||
            (code.count == 8 && code.allSatisfy(\.isNumber))
        let list = rows("people").filter { person in
            let id = person.trNum()
            guard id != who, trialVisibleStudent(id) != nil else { return false }
            if text.isEmpty { return follows(who,id) }
            if byID { return person.trText("uid").uppercased() == code }
            return person.trMatches(text, ["nickname"])
        }.sorted { $0.trNum() > $1.trNum() }
        let users = list.map { member -> TrialRow in
            let id = member.trNum(), seat = trSeat(room,id), role = trRole(room,id)
            var view = TrialRow()
            view.trCopy(member, ["id", "uid", "nickname", "avatarUrl"])
            if role.active { view["state"] = "ACTIVE" }
            else if role != .none { view["state"] = role.rawValue }
            else {
                let eligible = trInviteAllowed(seat) && !trBlockedPair(id,room.trNum("ownerId"))
                view["state"] = eligible ? "READY" : "UNAVAILABLE"
            }
            return view
        }
        return trBodyPage(users, r)
    }

    private func trMembers(_ source: TrialRow, _ r: TrialRequest) throws -> Any {
        var room = source, seats = room.trMap("seats")
        let b = r.body, action = b.trText("action"), role = trRole(room, who)
        let management = r.trPart(2) != "membership"
        let target = management ? trPersonID(b.trText("uid")) : who
        let old = trRole(room, target)
        if management { try trCheck(role.active, "仅群成员能查看成员名单") }
        if r.trPart(2) == "candidates" { return try trCandidates(room, r) }
        if r.method == "GET" {
            try trCheck(management && role.active, "仅群成员能查看成员名单")
            let mode = r.query["mode"] ?? "active"
            try trCheck(["active","requests","invited","removed","seen","unseen"].contains(mode), "群成员分类无效")
            try trCheck(mode == "active" || role.staff, "需要群管理权限")
            let list = trRoomPeople(room).filter { user in
                let member = trRole(room, user)
                if trialVisibleStudent(user) == nil || !trRoomPerson(room, user).trMatches(r.query["q"] ?? "", ["nickname", "alias", "uid"]) { return false }
                if mode == "active" { return member.active }
                if mode == "invited" { return member == .invited }
                if mode == "requests" { return member == .applied }
                if mode == "removed" { return trSeat(room, user).trYes("removed") }
                return member.active && trRoomPerson(room, user).trYes("acknowledged") == (mode == "seen")
            }
            return page(list.map { trRoomPerson(room, $0) }, r)
        }
        try trCheck(r.method == "POST" && trialVisibleStudent(target) != nil &&
                    (!management || (target != who && role.staff)))
        var seat = trSeat(room, target)
        let version = seat.trNum("version")
        if ["CLOSE", "CANCEL_TRANSFER", "TAKE", "PASS"].contains(action) { try trVersion(room, b.trNum("version")) }
        else if action != "APPLY" && action != "INVITE" { try trVersion(seat, b.trNum("version")) }
        let staff = role.staff && management && old != .owner && (role == .owner || old != .admin)
        let ownerId = room.trNum("ownerId")
        let approval = room.trText("entryMode") == "APPROVAL"
        switch action {
        case "INVITE":
            try trCheck(staff && old == .none && trInviteAllowed(seat) &&
                        !trBlockedPair(target,ownerId), "当前无法邀请")
            seat = ["role": "INVITED", "sponsorId": who]
        case "APPLY":
            try trCheck(!management && old == .none && approval && trInviteAllowed(seat), "暂不能申请入群")
            seat = ["role": "APPLIED", "note": b.trText("note")]
            notify(room.trNum("ownerId"), title: "收到入群申请", text: room.trText("title"), target: "unipo://group/\(room.trNum())")
        case "APPROVE", "ACCEPT":
            if action == "APPROVE" {
                try trCheck(staff && old == .applied && approval && !trBlockedPair(target,ownerId))
            } else {
                let sponsor = seat.trNum("sponsorId")
                try trCheck(!management && old == .invited && trRole(room,sponsor).staff &&
                            trialVisibleStudent(sponsor) != nil, "邀请已失效")
            }
            let through = rows("trialLines").filter { $0.trNum("groupId") == room.trNum() }.map { $0.trNum() }.max() ?? 0
            seat = ["role": "MEMBER", "joinedAt": iso(), "visibleAfter": through, "readThrough": through]
        case "LEAVE", "DECLINE", "CANCEL", "REJECT", "REMOVE", "RETRACT":
            let leaving = action == "LEAVE" && role.active && role != .owner
            let pending = (action == "DECLINE" && old == .invited) || (action == "CANCEL" && old == .applied)
            let kick = staff && ((action == "REJECT" && old == .applied && approval) || (action == "REMOVE" && old.active))
            let retract = management && action == "RETRACT" && old == .invited && staff &&
                (role == .owner || seat.trNum("sponsorId") == who)
            try trCheck((!management && (leaving || pending)) || kick || retract)
            seat = ["role": "NONE", "removed": action == "REMOVE"]
            if action == "DECLINE" || action == "REJECT" { seat["declinedUntil"] = iso(86400) }
            if old.active { trRevokeInvitations(target, in:&seats) }
            if room.trNum("successorId") == target {
                room["successorId"] = nil
                room["version"] = room.trNum("version") + 1
            }
        case "UNBAN":
            try trCheck(management && role == .owner && old == .none && seat.trYes("removed"))
            // Restoring eligibility does not restore membership or any old permissions.
            seat = ["role":"NONE"]
        case "PROMOTE", "DEMOTE":
            try trCheck(management && role == .owner && old.active)
            if action == "DEMOTE" { trRevokeInvitations(target, in:&seats) }
            else { seat["mutedUntil"] = nil }
            seat["role"] = action == "PROMOTE" ? "ADMIN" : "MEMBER"
        case "MUTE":
            try trCheck(staff && old == .member && b["minutes"] != nil && (0...10080).contains(b.trNum("minutes")))
            seat["mutedUntil"] = b.trNum("minutes") > 0 ? iso(Double(b.trNum("minutes")) * 60) : nil
        case "TRANSFER", "CANCEL_TRANSFER", "TAKE", "PASS":
            if action == "TRANSFER" {
                try trCheck(role == .owner && management && old.active && room.trNum("successorId") == 0)
                room["successorId"] = target
            } else {
                try trCheck(!management && role.active && room.trNum("successorId") > 0 &&
                            (action == "CANCEL_TRANSFER" ? role == .owner : room.trNum("successorId") == who))
                if action == "TAKE" {
                    let key = String(room.trNum("ownerId"))
                    trRevokeInvitations(ownerId, in:&seats)
                    var prev = seats.trMap(key)
                    prev["role"] = "MEMBER"
                    prev["version"] = prev.trNum("version") + 1
                    seats[key] = prev
                    seat["role"] = "OWNER"
                    seat["mutedUntil"] = nil
                    room["ownerId"] = who
                }
                room["successorId"] = nil
            }
            room["version"] = room.trNum("version") + 1
        case "CLOSE":
            try trCheck(!management && role == .owner)
            state["trialRooms"] = rows("trialRooms").filter { $0.trNum() != room.trNum() }
            state["trialLines"] = rows("trialLines").filter { $0.trNum("groupId") != room.trNum() }
            return true
        default: throw deny("成员状态已发生变化")
        }
        seat["version"] = version + 1
        seats[String(target)] = seat
        room["seats"] = seats
        trPut("trialRooms", room)
        if target != who {
            let link = action == "INVITE" || trJoinedRoom(room, target) ? "unipo://group/\(room.trNum())" : nil
            notify(target, title: action == "INVITE" ? "收到群聊邀请" : "群成员身份有更新", text: room.trText("title"), target: link)
        }
        return true
    }

    private func trPollView(_ room: TrialRow, _ row: TrialRow) -> TrialRow {
        var poll = row.trMap("poll")
        let ballots = poll.trMap("ballots"), mine = ballots.trMap(String(who)), values = ballots.values.compactMap { $0 as? TrialRow }
        var choices = poll["options"] as? [TrialRow] ?? []
        for i in choices.indices {
            let number = Int64(i + 1)
            choices[i]["number"] = number
            choices[i]["selected"] = mine.trIDs("choices").contains(number)
            choices[i]["votes"] = values.filter { $0.trIDs("choices").contains(number) }.count
        }
        poll["options"] = choices
        poll["voters"] = values.filter { !$0.trIDs("choices").isEmpty }.count
        poll["version"] = mine.trNum("version")
        poll["canEnd"] = poll["closedAt"] == nil && (row.trNum("authorId") == who || trRole(room, who).staff)
        poll["ballots"] = nil
        return poll
    }
    private func trVote(_ room: TrialRow, _ row: TrialRow, _ r: TrialRequest) throws -> TrialRow {
        var poll = row.trMap("poll")
        let view = trPollView(room, row)
        try trCheck(row.trText("kind") == "POLL" && poll["closedAt"] == nil, "投票已结束")
        if r.trPart(4) == "end" {
            try trCheck(view.trYes("canEnd"))
            poll["closedAt"] = iso()
            if r.body.trNum("chosen") != 0 {
                let choices = view["options"] as? [TrialRow] ?? []
                try trCheck(choices.contains { $0.trNum("number") == r.body.trNum("chosen") && $0.trNum("votes") > 0 &&
                    (ActivityTime.parse($0.trText("startsAt")) ?? .distantPast) > Date() })
                poll["chosen"] = r.body.trNum("chosen")
            }
        } else {
            let picks = r.body.trIDs("choices"), count = (poll["options"] as? [TrialRow] ?? []).count
            try trCheck((ActivityTime.parse(poll.trText("endsAt")) ?? .distantPast) > Date() &&
                        view.trNum("version") == r.body.trNum("version") && picks.allSatisfy { $0 > 0 && $0 <= Int64(count) } &&
                        (picks.count <= 1 || poll.trText("mode") != "ONE"), "投票已更新，请重新选择")
            var ballots = poll.trMap("ballots")
            ballots[String(who)] = ["version": view.trNum("version") + 1, "choices": picks] as TrialRow
            poll["ballots"] = ballots
        }
        return poll
    }
    func trialRoomDownload(_ r: TrialRequest) throws -> TrialRow {
        guard let room = trFind("trialRooms", r.trID(1)), trialVisibleStudent(room.trNum("ownerId")) != nil,
              let row = trRoomLines(room).first(where: { $0.trNum() == r.trID(3) && !$0.trYes("withdrawn") })
        else { throw deny("群聊文件已不可见") }
        return row
    }
    private func trSearchRooms(_ rooms: [TrialRow], _ r: TrialRequest) -> TrialRow {
        let text = r.body.trText("text"), kind = r.body.trText("kind")
        var hits = [TrialRow]()
        for room in rooms where trJoinedRoom(room, who) {
            var hit: TrialRow = ["id": room.trNum(), "title": room.trText("title"), "theme": room.trText("theme")]
            if kind == "ALL" && !text.isEmpty && room.trMatches(text, ["title"]) {
                hit["kind"] = "NAME"
                hit["excerpt"] = ""
            } else {
                guard let line = trRoomLines(room).first(where: { !$0.trYes("withdrawn") &&
                    (kind == "ALL" || kind == $0.trText("kind")) && $0.trMatches(text, ["content", "fileName"]) }) else { continue }
                hit["kind"] = line["kind"]
                hit["messageId"] = line["id"]
                hit["matchedAt"] = line["sentAt"]
                hit["excerpt"] = trPreview(line)
            }
            hits.append(hit)
        }
        return trBodyPage(hits, r, limit: 12)
    }
}

extension TrialCampus {
    func seedTrialRooms() {
        func room(_ id: Int64, _ title: String, _ about: String, _ theme: String,
                  _ owner: Int64, _ participants: [Int64]) -> TrialRow {
            var seats = TrialRow()
            for user in participants {
                seats[String(user)] = ["role": owner == user ? "OWNER" : "MEMBER", "joinedAt": iso(-604800),
                                       "version": 1, "readThrough": 870] as TrialRow
            }
            return ["id": id, "title": title, "about": about, "theme": theme, "entryMode": "APPROVAL",
                    "seats": seats, "ownerId": owner, "version": 1, "updatedAt": iso(-Double(id - 860) * 600)]
        }
        var photo = room(861, "校园摄影小组", "周末一起散步，带上手机或相机。", "CAMERA", 2, [1, 2, 7, 8])
        var members = photo.trMap("seats")
        members["9"] = ["role": "APPLIED", "version": 1, "note": "想跟大家学拍人像。"] as TrialRow
        photo["seats"] = members
        photo["notice"] = ["content": "周六四点西门见，带手机就好。", "authorId": 2,
                           "publishedAt": iso(-7300), "version": 1] as TrialRow
        var programming = room(862, "代码研习社 · 课设互评", "每周三一起看看彼此的小项目。", "STUDY", 1, [1, 3, 6, 9])
        var seats = programming.trMap("seats")
        seats["5"] = ["role": "APPLIED", "version": 1, "note": "希望给课程作业加一个小工具。"] as TrialRow
        programming["seats"] = seats
        state["trialRooms"] = [photo, programming,
            room(863, "东场三对三", "每周四约球，不定期看球。", "SPORT", 3, [3, 7, 10])]
        state["trialLines"] = starterRoomLines()
    }

    func starterRoomLines() -> [TrialRow] {
        func line(_ id: Int64, _ group: Int64, _ user: Int64, _ text: String, _ more: TrialRow = [:]) -> TrialRow {
            var value: TrialRow = ["id": id, "groupId": group, "authorId": user, "content": text,
                                   "kind": "TEXT", "sentAt": iso(-Double(879 - id) * 300)]
            value.merge(more) { _, b in b }
            return value
        }
        let note = Data("校园摄影散步\n16:00 西门集合\n16:30 银杏道拍人像\n17:15 湖边等日落\n带上学生证和充电宝。".utf8)
        let poll: TrialRow = ["mode": "ONE", "minutes": 0, "endsAt": iso(86400),
                              "options": [["label": "小程序"], ["label": "数据可视化"], ["label": "小游戏"]],
                              "ballots": ["6": ["version": 1, "choices": [2]] as TrialRow]]
        return [
            line(877, 861, 2, "那我带三脚架，谁有手机夹", ["replyTo": 876, "emoji": ["7": "HEART"]]),
            line(876, 861, 1, "有人带架子吗 想拍个合照"),
            line(875, 861, 7, "你直接来银杏道吧，四点半到那儿", ["kind": "FILE", "fileName": "周六摄影路线.md",
                "contentType": "text/markdown", "sizeBytes": note.count, "blob": note.base64EncodedString()]),
            line(874, 862, 6, "下次互评想先看什么？", ["kind": "POLL", "poll": poll]),
            line(873, 862, 3, "我可以带投影转接头。"),
            line(872, 861, 8, "周六几点啊 我四点才下课")
        ]
    }

    private func trSeat(_ room: TrialRow, _ id: Int64) -> TrialRow { room.trMap("seats").trMap(String(id)) }
    private func trRole(_ room: TrialRow, _ id: Int64) -> RoomRole {
        RoomRole(rawValue: trSeat(room, id).trText("role")) ?? .none
    }
    func trJoinedRoom(_ room: TrialRow, _ id: Int64) -> Bool { trRole(room, id).active }
    private func trRoomPeople(_ room: TrialRow) -> [Int64] {
        room.trMap("seats").keys.compactMap { Int64($0) }.sorted()
    }
    private func trRoomPerson(_ room: TrialRow, _ id: Int64, roster: Bool = true) -> TrialRow {
        let seat = trSeat(room, id), notice = room.trMap("notice").trNum("version")
        let viewer = trRole(room,who), member = trRole(room,id)
        let privateInfo = roster && (id == who || viewer.staff)
        var view = author(id)
        if viewer.active && member.active { view["card"] = trialVisiblePlate(id) }
        view["alias"] = seat["alias"]
        if roster { view["joinedAt"] = seat["joinedAt"] }
        if privateInfo { view.trCopy(seat, ["mutedUntil","note"]) }
        view["role"] = member.rawValue
        view["version"] = privateInfo ? seat.trNum("version") : 0
        view["canRetract"] = roster && viewer.staff && member == .invited &&
            (viewer == .owner || seat.trNum("sponsorId") == who)
        view["acknowledged"] = privateInfo && notice > 0 && seat.trNum("readNotice") >= notice
        return view
    }
    private func trRoomLines(_ room: TrialRow) -> [TrialRow] {
        guard trJoinedRoom(room, who) else { return [] }
        let first = trSeat(room, who).trNum("visibleAfter")
        return rows("trialLines").filter { $0.trNum("groupId") == room.trNum() &&
            $0.trNum() > first && trialVisibleStudent($0.trNum("authorId")) != nil }
    }
    private func trPreview(_ row: TrialRow) -> String {
        switch row.trText("kind") {
        case "POLL": return "[群投票] " + row.trText("content")
        case "IMAGE": return "[图片]"
        case "FILE": return "[文件] " + row.trText("fileName")
        case "WITHDRAWN": return "消息已撤回"
        default: return row.trText("content")
        }
    }
    private func trCanSend(_ room: TrialRow) -> Bool {
        let role = trRole(room, who)
        let until = ActivityTime.parse(trSeat(room, who).trText("mutedUntil")) ?? .distantPast
        return role.active && (!room.trYes("muteAll") || role.staff) && until <= Date()
    }
    private func trRoomCard(_ room: TrialRow) -> TrialRow {
        let role = trRole(room, who), me = trSeat(room, who), ids = trRoomPeople(room), lines = trRoomLines(room)
        let unread = lines.filter { $0.trNum() > me.trNum("readThrough") && !$0.trYes("withdrawn") && $0.trNum("authorId") != who }
        var view: TrialRow = ["id": room.trNum(), "role": role.rawValue, "membershipVersion": me.trNum("version"),
                              "favorite": me.trYes("favorite"), "quiet": me.trYes("quiet"), "unread": unread.count]
        view.trCopy(room, ["title", "theme", "about", "entryMode", "version", "updatedAt", "avatarUrl"])
        view["memberCount"] = ids.filter { trJoinedRoom(room, $0) }.count
        view["pendingRequests"] = role.staff ? ids.filter {
            trRole(room, $0) == .applied && trialVisibleStudent($0) != nil
        }.count : 0
        view["mentioned"] = unread.contains { $0.trNum("mentionId") == who }
        view["noticePending"] = role.active && room.trMap("notice").trNum("version") > me.trNum("readNotice")
        view["joinedAt"] = me["joinedAt"]
        if let line = lines.first { view["preview"] = trPreview(line) }
        return view
    }
    private func trDetail(_ room: TrialRow) -> TrialRow {
        let me = trSeat(room, who), role = trRole(room, who)
        var view: TrialRow = ["room": trRoomCard(room), "muteAll": room.trYes("muteAll"), "canSend": trCanSend(room),
                              "transferOffered": room.trNum("successorId") == who, "pendingReports": 0]
        guard role.active else { return view }
        let lines = trRoomLines(room)
        view["me"] = trRoomPerson(room, who)
        let successor = room.trNum("successorId")
        if successor > 0, trJoinedRoom(room,successor) {
            view["successor"] = trialVisibleStudent(successor)?["nickname"]
        }
        var notice = room.trMap("notice")
        if !notice.isEmpty {
            if let writer = notice.removeValue(forKey:"authorId") as? NSNumber {
                notice["author"] = trialVisibleStudent(writer.int64Value)?["nickname"] ?? "群成员"
            }
            let version = notice.trNum("version")
            notice["acknowledged"] = me.trNum("readNotice") >= version
            notice["acknowledgedCount"] = trRoomPeople(room).filter { trJoinedRoom(room, $0) && trSeat(room, $0).trNum("readNotice") >= version }.count
            view["notice"] = notice
        }
        let unread = lines.filter { !$0.trYes("withdrawn") && $0.trNum() > me.trNum("readThrough") && $0.trNum("authorId") != who }
        view["unreadStart"] = unread.last?["id"]
        view["mentionTarget"] = unread.first { $0.trNum("mentionId") == who }?["id"]
        if let pin = lines.first(where: { $0.trNum() == room.trNum("pin") && !$0.trYes("withdrawn") }) {
            view["pinned"] = trLine(room, pin)
        }
        if role.staff { view["pendingReports"] = rows("trialRoomReports").filter { $0.trNum("groupId") == room.trNum() }.count }
        return view
    }
    private func trLine(_ room: TrialRow, _ row: TrialRow) -> TrialRow {
        let user = row.trNum("authorId"), mine = who == user, gone = row.trYes("withdrawn")
        var view: TrialRow = ["author": trRoomPerson(room, user, roster:false), "mine": mine, "withdrawn": gone,
                              "replyMissing": false, "mentionsMe": false,
                              "sizeBytes": row.trNum("sizeBytes"), "canRecall": mine && !gone,
                              "canRemove": trRole(room, who).staff && !gone]
        view.trCopy(row, ["id", "groupId", "kind", "content", "sentAt", "contentType", "fileName"])
        if mine { view["clientKey"] = row["clientKey"] }
        if !gone, row.trNum("replyTo") > 0 {
            if let quote = trRoomLines(room).first(where: { $0.trNum() == row.trNum("replyTo") && !$0.trYes("withdrawn") }) {
                let writer = quote.trNum("authorId"), alias = trSeat(room,writer).trText("alias")
                view["reply"] = ["id": quote.trNum(), "author": alias.isEmpty ? author(writer).trText("nickname") : alias,
                                 "summary": trPreview(quote)] as TrialRow
            } else { view["replyMissing"] = true }
        }
        let target = row.trNum("mentionId")
        if !gone, target > 0, let mentioned = trialVisibleStudent(target) {
            let alias = trSeat(room,target).trText("alias")
            view["mentionUid"] = mentioned["uid"]
            view["mentionName"] = alias.isEmpty ? mentioned.trText("nickname") : alias
            view["mentionsMe"] = target == who
        }
        let emojis = row.trMap("emoji")
        var reactions = [TrialRow]()
        for emoji in RoomEmoji.choices {
            let n = emojis.values.filter { ($0 as? String) == emoji }.count
            if n > 0 { reactions.append(["emoji": emoji, "count": n, "mine": emojis.trText(String(who)) == emoji]) }
        }
        view["reactions"] = reactions
        if row.trText("kind") == "POLL" { view["poll"] = trPollView(room, row) }
        return view
    }

    func trialGroups(_ r: TrialRequest) throws -> Any {
        let b = r.body, action = r.trPart(2), id = r.trID(1)
        let rooms = rows("trialRooms").filter {
            trialVisibleStudent($0.trNum("ownerId")) != nil && !trSeat($0,who).trYes("removed")
        }
        if r.trPart(1) == "unread" {
            let cards = rooms.filter { trJoinedRoom($0, who) }.map(trRoomCard)
            let unread = cards.filter { !$0.trYes("quiet") }.reduce(Int64(0)) { $0 + $1.trNum("unread") }
            let pending = cards.reduce(Int64(0)) { $0 + $1.trNum("pendingRequests") }
            return ["unread": unread, "invitations": Int64(rooms.filter { trRole($0, who) == .invited }.count), "applications": pending]
        }
        if r.trPart(1) == "search" { return trSearchRooms(rooms, r) }
        if r.parts.count == 1 && r.method == "GET" {
            let q = r.query["q"] ?? ""
            let list = rooms.filter { row in
                guard row.trMatches(q, ["title", "about"]) || String(row.trNum()) == q else { return false }
                let role = trRole(row, who)
                switch r.trMode {
                case "invited": return role == .invited
                case "applied": return role == .applied
                case "discover": return role == .none && row.trText("entryMode") == "APPROVAL"
                default: return role.active
                }
            }
            return page(list.map(trRoomCard).sorted { $0.trText("updatedAt") > $1.trText("updatedAt") }, r)
        }
        let new = r.parts.count == 1 && r.method == "POST"
        var room: TrialRow
        if new {
            let seat: TrialRow = ["role": "OWNER", "joinedAt": iso(), "version": 1]
            room = ["id": nextID(), "ownerId": who, "seats": [String(who): seat], "version": 0, "updatedAt": iso()]
        } else if let found = rooms.first(where: { $0.trNum() == id }) { room = found }
        else { throw deny("群聊已不可见") }
        let role = trRole(room, who)
        try trCheck(role != .none || room.trText("entryMode") == "APPROVAL", "群聊仅限邀请")
        if action.isEmpty && r.method == "GET" { return trDetail(room) }
        if action == "thread" {
            var result = page(trRoomLines(room).map { trLine(room, $0) }, r)
            result["detail"] = trDetail(room)
            return result
        }
        if action == "membership" || action == "members" || action == "candidates" {
            return try trMembers(room, r)
        }
        try trCheck(role.active, "加入群聊后才能继续")
        if action == "read" || action == "preferences" {
            var seats = room.trMap("seats"), me = trSeat(room, who)
            if action == "read" {
                me["readThrough"] = max(me.trNum("readThrough"), b.trNum("through"))
                if b.trNum("noticeVersion") == room.trMap("notice").trNum("version") { me["readNotice"] = b.trNum("noticeVersion") }
            } else {
                try trVersion(me, b.trNum("version"))
                me.trCopy(b, ["alias", "quiet", "favorite"])
                me["version"] = me.trNum("version") + 1
            }
            seats[String(who)] = me
            room["seats"] = seats
            trPut("trialRooms", room)
            if action == "read" { return true }
            return trDetail(room)
        }
        if ["", "announcement", "pin"].contains(action) {
            try trCheck(role.staff, "需要群管理权限")
            if !new { try trVersion(room, b.trNum("version")) }
            if action.isEmpty {
                room.trCopy(b, ["title", "about", "theme", "entryMode", "muteAll"])
                if b.trNum("avatarMediaId") > 0 {
                    let imageID = b.trNum("avatarMediaId")
                    if room.trText("avatarUrl") != trPhoto(imageID) {
                        try trCheckPhotos([imageID], purpose: "room")
                        room["avatarUrl"] = trPhoto(imageID)
                    }
                }
                if b.trYes("clearAvatar") { room["avatarUrl"] = nil }
            } else if action == "announcement" {
                let notice: TrialRow = ["content": b.trText("content"), "version": room.trNum("version") + 1,
                                        "authorId": who, "publishedAt": iso()]
                room["notice"] = b.trText("content").isEmpty ? nil : notice
            } else { room["pin"] = b["messageId"] }
            room["version"] = room.trNum("version") + 1
            trPut("trialRooms", room)
            return trDetail(room)
        }
        return try trChat(room, r)
    }
}
