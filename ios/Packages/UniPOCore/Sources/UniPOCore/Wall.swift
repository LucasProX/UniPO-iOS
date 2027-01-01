import Foundation

/// Only these fields are accepted by the server. A local draft never carries a roster.
public struct WallInput: Codable, Equatable {
    public static let meetups = ["自习", "运动", "吃饭", "拍照", "活动", "拼组", "其他"]
    public static let items = ["校园卡", "钥匙", "数码", "书本", "衣物", "证件", "生活用品", "其他"]
    public var kind: String
    public var place: String
    public var category: String
    public var capacity: Int
    public var moment: Date
    public static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = ActivityTime.zone
        return c
    }
    public static func make(tag: String?, found: Bool = false, now: Date = Date()) -> WallInput? {
        let kind: String
        switch tag {
        case "找搭子": kind = "BUDDY"
        case "求助": kind = "QUESTION"
        case "失物招领": kind = found ? "FOUND" : "LOST"
        default: return nil
        }
        let meeting = kind == "BUDDY"
        let local = calendar.startOfDay(for: now)
        let when = meeting ? local.addingTimeInterval(43 * 3600) : now.addingTimeInterval(-900)
        return WallInput(kind: kind, place: "", category: meeting ? "自习" : "其他",
                         capacity: meeting ? 1 : 0, moment: when)
    }
    public static func exposesContact(_ value: String) -> Bool {
        let s = value.replacingOccurrences(of: #"[\s\p{Z}()-]"#, with: "", options: .regularExpression)
        let pattern = #"(?i)(?:\d{7,}|(?:宿舍|寝室|公寓|楼栋)\S{0,6}\d|(?:床位|房间|房号|手机号|微信号|学号|QQ号)[:：]?\w|https?://|@\S+\.)"#
        return s.range(of: pattern, options: .regularExpression) != nil
    }
    public static func privacyWarning(tags: [String], text: [String]) -> String? {
        let sensitive = tags.first == "找搭子" || tags.contains { tag in
            ["表白", "失物", "寻物", "招领"].contains { tag.contains($0) }
        }
        if sensitive && (text + tags).contains(where: exposesContact) {
            return "请勿公开学号、电话、寝室号或联系方式，在站内私信核对即可。"
        }
        return nil
    }
    public func issue(now: Date = Date()) -> String? {
        if kind == "QUESTION" { return nil }
        let location = place.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !location.isEmpty, location.utf16.count <= 48,
              location.rangeOfCharacter(from: .controlCharacters) == nil,
              !Self.exposesContact(place) else { return "请写校园公共地点，48 字以内，勿填写电话或寝室号。" }
        if kind == "BUDDY" {
            guard (1...20).contains(capacity), Self.meetups.contains(category) else { return "请选择邀约类型，可约 1 至 20 人。" }
            let start = Self.calendar.dateInterval(of: .minute, for: moment)?.start ?? moment
            guard start > now, moment <= now.addingTimeInterval(90 * 86400) else { return "请选择未来 90 天内的集合时间。" }
        } else if ["LOST", "FOUND"].contains(kind) {
            guard Self.items.contains(category) else { return "请选择物品分类。" }
            guard moment >= now.addingTimeInterval(-90 * 86400),
                  moment <= now.addingTimeInterval(300) else { return "请填写最近 90 天内的大致时间。" }
        } else { return "请选择互助类型。" }
        return nil
    }
    var body: [String: Any] {
        var data: [String: Any] = ["kind": kind]
        if kind == "QUESTION" { return data }
        data["category"] = category
        data["place"] = place.trimmingCharacters(in: .whitespacesAndNewlines)
        data["moment"] = ActivityTime.iso(moment)
        if kind == "BUDDY" { data["capacity"] = capacity }
        return data
    }
}

public struct WallCard: Codable, Hashable {
    public let kind: String
    public let category: String?
    public let place: String?
    public let moment: String?
    public let state: String
    public let capacity: Int
    public let joined: Int
    public let waiting: Int
    public let answerId: Int64?
    public let version: Int
    public var start: Date? { ActivityTime.parse(moment) }
    public var timestamp: String { moment.map(ActivityTime.short) ?? "" }
    public func state(at now: Date) -> String {
        guard kind == "BUDDY", ["OPEN", "FULL"].contains(state) else { return state }
        guard let start, start > now else { return "OVER" }
        return joined >= capacity ? "FULL" : "OPEN"
    }
    public var isItem: Bool { kind == "FOUND" || kind == "LOST" }
    public var active: Bool { ["OPEN", "FULL"].contains(state(at: Date())) }
    public func label(member: String? = nil, now: Date = Date()) -> String {
        let status = state(at: now)
        if isItem {
            if status == "OPEN" { return kind == "FOUND" ? "拾到" : "丢失" }
            return kind == "FOUND" ? "已领取" : "已归还"
        }
        if ["OPEN", "FULL"].contains(status), kind == "BUDDY" {
            if member == "GOING" { return "已加入" }
            if member == "WAITING" { return "候补中" }
            if member == "HOST", status == "FULL" { return "已约齐" }
        }
        switch status {
        case "SOLVED":
            return answerId == nil ? "已解决" : "已采纳"
        case "CLOSED": return "已结束"
        case "CANCELLED": return "已取消"
        case "FULL": return waiting < 30 ? "可候补" : "已满员"
        case "OVER": return "已过集合时间"
        default:
            switch kind {
            case "BUDDY": return "还缺 \(max(0, capacity - joined)) 人"
            default: return "待解答"
            }
        }
    }
}

public struct WallParticipant: Decodable, Identifiable {
    public let user: CampusPerson
    public let state: String
    public let joinedAt: String
    public var id: Int64 { user.id }
}
public struct WallTeam: Decodable {
    public let wall: WallCard
    public let membership: String
    public let position: Int?
    public let roster: [WallParticipant]
    public var onList: Bool { membership == "GOING" || membership == "WAITING" }
}
public struct TopicPreferences: Decodable {
    public let following: [String]
    public let muted: [String]
    public func preference(_ tag: String) -> String {
        if following.contains(tag) { return "FOLLOW" }
        return muted.contains(tag) ? "MUTE" : "CLEAR"
    }
}

public extension Notification.Name {
    static let unipoTopicPreferences = Notification.Name("unipo.topic-preferences")
    static let unipoMeetupChanged = Notification.Name("unipo.meetup-changed")
}
