#if DEBUG && targetEnvironment(simulator)
import Foundation
import UniPOCore

/// Only synthetic, in-memory input to production model decoders. Never installs an auth session.
enum CampusSampleData {
    private typealias Row = [String: Any]
    private static func decode<Value: Decodable>(_ row: Row) throws -> Value {
        try JSONDecoder().decode(Value.self, from: JSONSerialization.data(withJSONObject: row))
    }
    private static func stamp(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    private static func person(_ index: Int) -> Row {
        ["id": index, "uid": "campus-sample-\(index)", "nickname": ["小悠", "夏木", "山岚", "阿川"][index - 1],
         "role": "USER", "level": index + 2]
    }

    static func feed(now: Date) throws -> [PostView] {
        let rows = [
            ("school", "ITEM", "捡到一把深蓝色的伞", "北图二楼靠窗的位置，已交给一楼服务台。"),
            ("major", "QUESTION", "大二要开始投实习吗？", "刚做完第一个课程项目，想听听学长学姐的经验。"),
            ("school", "BUDDY", "周末沿湖散步，顺便拍照", "周六四点从西门出发，带手机就好。"),
            ("college", "CLUB", "旧书摊周五见", "下午两点在银杏路摆摊，欢迎带书来交换。")
        ]
        return try rows.enumerated().map { index, fields in
            var row: Row = ["id": 100 + index, "board": fields.0, "lane": fields.1, "title": fields.2,
                            "content": fields.3, "author": person(index + 1), "status": "published",
                            "likeCount": 7 + index * 3, "commentCount": 2 + index, "favoriteCount": index,
                            "publishedAt": stamp(now.addingTimeInterval(-Double(7 + index * 15) * 60))]
            if index == 1 { row["guide"] = "internship"; row["guideTitle"] = "第一次实习怎么准备" }
            if index == 2 { row["labels"] = ["傍晚的光"] }
            return try decode(row)
        }
    }

    static func courses() throws -> (CampusTerm, Date) {
        let term = CampusTerm(id: "autumn", name: "秋季学期", start: "2026-09-07", length: 16, courses: [
            CampusCourse(id: "nets", name: "计算机网络系统设计实践基础", place: "实验楼 201", day: 1, first: 1, last: 1, color: 3),
            CampusCourse(id: "history", name: "中国近现代史纲要", place: "明德 302", day: 1, first: 2, last: 3, color: 1),
            CampusCourse(id: "calculus", name: "高等数学", place: "理学 106", day: 2, first: 1, last: 2, color: 2),
            CampusCourse(id: "art", name: "中国近代史", place: "明德 303", day: 2, first: 3, last: 4, color: 5),
            CampusCourse(id: "physics", name: "大学物理实验", place: "理学 503", day: 3, first: 2, last: 3, color: 4),
            CampusCourse(id: "english", name: "大学英语听说", place: "文科楼 202", day: 3, first: 5, last: 6, color: 0)
        ])
        try term.validate()
        guard let now = BulletinDraft.parse("2026-11-03T10:20:00+08:00"), term.week(now) == 9 else {
            throw ToolIssue("样例课表周次不符")
        }
        return (term, now)
    }

    static func ballots(now: Date) throws -> [CampusItem] {
        let rounds: [(String, [String], [Int]?)] = [
            ("哪只猫最会找地方晒太阳？", ["北图的小橘", "琴房的芝麻", "操场的奶盖"], nil),
            ("晚会返场，最想再听哪首？", ["晚风吹过操场", "梧桐路", "落日飞行"], [58, 58, 17]),
            ("周末去哪儿写生？", ["湖心亭", "银杏路"], [0, 0])
        ]
        return try rounds.enumerated().map { index, round in
            let choices: [Row] = round.1.enumerated().map { option, name in
                var item: Row = ["id": 20 + option, "title": name]
                item["points"] = round.2?[option]
                return item
            }
            let end = now.addingTimeInterval(index == 0 ? 90000 : -Double(index) * 86400)
            return try decode(["id": 10 + index, "kind": "POLL", "category": "投票", "title": round.0,
                               "body": CampusDraft.pollNote, "endsAt": stamp(end), "status": "LIVE",
                               "points": round.2?.reduce(0,+) ?? 62, "samples": 0, "mine": false,
                               "voted": false, "closed": round.2 != nil, "flagged": false, "reasons": [],
                               "submittedAt": stamp(now.addingTimeInterval(-259200)), "choicePreview": choices])
        }
    }

    static func guide(data: Data) throws -> (GuideStage, PathwayTopic, GuideQuestion, PathwayMap) {
        let profile = try JSONDecoder().decode(PathwayMap.self, from: data)
        let query = GuideQuestion("大三计算机实习什么时候开始")
        guard let topic = profile.topics.first(where: { $0.id == "internship" }),
              query.timingAction(topic, profile: profile)?.year == 3,
              let stage = profile.stageGuide(year: 3) else { throw ToolIssue("成长样例缺少时间线") }
        return (stage, topic, query, profile)
    }

    static func room(now: Date) throws -> (RoomDetail, [RoomLine]) {
        let room: Row = ["id": 17, "title": "校园摄影小组", "theme": "CAMERA", "entryMode": "APPROVAL",
                         "memberCount": 28, "role": "MEMBER", "favorite": true, "quiet": false,
                         "unread": 0, "mentioned": false, "noticePending": false, "pendingRequests": 0,
                         "updatedAt": stamp(now), "version": 1, "membershipVersion": 1]
        let detail: RoomDetail = try decode(["room": room, "muteAll": false, "canSend": false,
                                             "transferOffered": false, "pendingReports": 0])
        let phrases = ["明天四点在北图门口集合，去拍银杏。", "我带反光板，有人带三脚架吗？", "我来带！", ""]
        let lines: [RoomLine] = try phrases.enumerated().map { index, text in
            var author = person([2, 1, 3, 2][index])
            author["role"] = index == 0 || index == 3 ? "OWNER" : "MEMBER"
            author["acknowledged"] = true
            author["version"] = 1
            var line: Row = ["id": 40 + index, "groupId": 17, "author": author, "kind": "TEXT", "content": text,
                             "sizeBytes": 0, "replyMissing": false, "mentionsMe": false, "reactions": [],
                             "mine": index == 1, "canRecall": false, "canRemove": false, "withdrawn": false,
                             "sentAt": stamp(now.addingTimeInterval(Double(index - 5) * 60))]
            if index == 0 { line["reactions"] = [["emoji":"LIKE", "count":6, "mine":true] as Row] }
            if index == 2 { line["reply"] = ["id":41, "author":"小悠", "summary":phrases[1]] as Row }
            if index == 3 {
                line["kind"] = "FILE"
                line["fileName"] = "银杏路取景点.pdf"
                line["contentType"] = "application/pdf"
                line["sizeBytes"] = 346112
            }
            return try decode(line)
        }
        return (detail, lines)
    }

    static let artwork: [Int64: String] = [-1:"scene_library", -2:"scene_guitar", -3:"scene_paint", -4:"scene_lake"]
    static func market(now: Date) throws -> [MarketItem] {
        let goods = [("图书馆纪念版藏书票", 800, 1800), ("入门民谣吉他，含琴包", 16800, 35900),
                     ("水彩入门套装", 3200, 8900), ("校园湖畔明信片一套", 1200, 2500)]
        return try goods.enumerated().map { index, item in
            let photo: Row = ["id": -(index + 1), "url": ""]
            return try decode(["id": 80 + index, "seller": person(index + 1), "title": item.0, "description": "",
                               "category": "文具手作", "condition": index == 1 ? "轻微使用" : "几乎全新",
                               "priceCents": item.1, "originalPriceCents": item.2, "handover": "校内面交",
                               "location": index == 1 ? "琴房" : "北图门口", "status": index == 2 ? "RESERVED" : "LISTED",
                               "version": 1, "photos": [photo], "favoriteCount": index, "favorite": false,
                               "mine": false, "createdAt": stamp(now), "updatedAt": stamp(now)])
        }
    }

    static func desks(now: Date) throws -> [(Capabilities, DeskLoads)] {
        func access(_ role: String, _ label: String, _ code: String) throws -> Capabilities {
            let grant: Row = ["id": 74, "role": role, "roleLabel": label, "active": true]
            let scope: Row = ["capability": code, "scopes": ["SCHOOL:900"]]
            return try decode(["platformRole":"USER", "grants":[grant], "capabilities":[scope]])
        }
        let letters: LetterLoad = try decode(["waiting":6, "held":0, "handled":3])
        let event: Row = ["id":24, "title":"校园摄影展", "startsAt":stamp(now.addingTimeInterval(86400)),
                          "endsAt":stamp(now.addingTimeInterval(93000)), "registered":26,
                          "waiting":0, "pending":4, "checkinOpen":false]
        let events: OrganizerLoad = try decode(["upcoming":1, "pending":4, "items":[event]])
        return [
            (try decode(["platformRole":"USER", "capabilities":[]]), DeskLoads()),
            (try access("LETTER_REVIEWER","来信审核员","letter.review"), DeskLoads(letters: letters)),
            (try access("CLUB_LEAD","摄影社社长","activity.publish"), DeskLoads(events: events)),
            (try access("STUDENT_UNION","校学生会","activity.publish"), DeskLoads(events: try decode(["upcoming":0,"pending":0,"items":[]])))
        ]
    }
}
#endif
