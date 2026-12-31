import Foundation

public struct CampusCredential: Decodable, Hashable, Sendable {
    public let role, roleLabel, organization, scope, expiresAt: String
    /// Workspace privileges and a displayed public identity are independent.
    public var publicIdentity: Bool {
        guard let kind = CommunityRole(rawValue:role), roleLabel == kind.title,
              !organization.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              !scope.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return false }
        switch kind {
        case .club, .council, .collegeCouncil, .representative, .school, .editor, .mentor: return true
        case .letter: return false
        }
    }
    public func active(at now: Date) -> Bool {
        guard publicIdentity, let expiry=ActivityTime.parse(expiresAt) else { return false }
        return expiry > now
    }
}

public struct StudentPlate: Decodable, Hashable, Sendable, Identifiable {
    public let uid: String
    public let level: Int?
    public let badge, badgeTitle: String?
    public let verified: CampusCredential?
    public var id: String { uid }
    public static func visibleUID(_ value: String) -> Bool {
        !value.isEmpty && value != "00000000" && value.count <= 64 &&
            value == value.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    public var visibleLevel: Int? {
        guard Self.visibleUID(uid), let level, (1...100).contains(level) else { return nil }
        return level
    }
    public var visiblePin: (art:String,title:String)? {
        guard Self.visibleUID(uid), let badge, let badgeTitle,
              ["DAWN","BUD","WEEK","TIDE","LUNA","PEAK","AURORA","ORBIT"].contains(badge),
              !badgeTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        return ("pin_" + badge.lowercased() + "_tiny",badgeTitle)
    }
    public func seal(on date: Date = Date()) -> CampusCredential? {
        guard Self.visibleUID(uid), let verified, verified.active(at: date) else { return nil }
        return verified
    }
    public static func batches(_ students: [String]) -> [[String]] {
        var seen=Set<String>()
        let valid=students.filter { visibleUID($0) && seen.insert($0).inserted }
        return stride(from:0, to:valid.count, by:50).map { Array(valid[$0..<min($0+50,valid.count)]) }
    }
}

public struct CheckPin: Decodable, Hashable, Identifiable, Sendable {
    public let code, title, metric: String
    public let required: Int
    public let earned: Bool
    public var id: String { code }
    public var art: String { "pin_"+code.lowercased() }
    public var rule: String { (metric=="STREAK" ? "连续" : "累计")+"\(required)天" }
    public func remaining(total: Int, streak: Int) -> Int {
        earned ? 0 : max(0,required-(metric=="STREAK" ? streak : total))
    }
}

public struct SocialPassport: Decodable, Sendable {
    public struct Day: Decodable, Identifiable, Sendable {
        public let date: String
        public let streak, xp: Int
        public var id: String { date }
    }
    public struct Choice: Decodable, Identifiable, Sendable {
        public let grantId: Int64
        public let identity: CampusCredential
        public var id: Int64 { grantId }
    }
    public let card: StudentPlate
    public let level, xp, nextLevelXp: Int
    public let today, month: String
    public let checkedInToday: Bool
    public let streak, totalDays, bestStreak: Int
    public let days: [Day]
    public let pins: [CheckPin]
    public let credentials: [Choice]
    public let selectedPin: String
    public let selectedGrant: Int64?
    public let showLevel: Bool
    public let version: Int
    public var ratio: Double {
        nextLevelXp > 0 ? min(1,max(0,Double(xp)/Double(nextLevelXp))) : 1
    }
    public var currentPin: CheckPin? { pins.first { $0.code == card.badge && $0.earned } }
    public var remainingXp: Int { max(0,nextLevelXp-xp) }

    /// Catalog order is decorative. A streak may have restarted and several pins can tie.
    public var nearestPins: [CheckPin] {
        let pending = pins.filter { !$0.earned && !$0.title.isEmpty && $0.remaining(total: totalDays, streak: streak) > 0 }
        guard let days = pending.map({ $0.remaining(total: totalDays, streak: streak) }).min() else { return [] }
        return pending.filter { $0.remaining(total: totalDays, streak: streak) == days }
    }

    public var goalMessage: String? {
        let goals = nearestPins
        guard let pin = goals.first else {
            return !pins.isEmpty && pins.allSatisfy(\.earned) ? "全部徽章已获得" : nil
        }
        let count = pin.remaining(total: totalDays, streak: streak)
        let whenReady: String
        if count == 1 { whenReady = checkedInToday ? "明天签到" : "今天签到" }
        else if goals.contains(where: { $0.metric == "STREAK" }) { whenReady = "再连续签到 \(count) 天" }
        else { whenReady = "再签到 \(count) 天" }
        return whenReady + "可获得" + goals.map { "「" + $0.title + "」" }.joined(separator: "、")
    }
    public var display: Display { Display(pin:selectedPin, grant:selectedGrant, showLevel:showLevel, version:version) }
    public struct Display: Sendable {
        public var pin: String
        public var grant: Int64?
        public var showLevel: Bool
        public let version: Int
        public var payload: [String:Any] {
            ["selectedPin":pin,"selectedGrant":grant.map { $0 as Any } ?? NSNull(),"showLevel":showLevel,"version":version]
        }
    }
}

public struct AttendanceMonth: Equatable, Sendable {
    public let title: String
    public let key: String
    public let days: [String]
    public let offset: Int
    public static func month(_ base: String, adding count:Int = 0) -> AttendanceMonth? {
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=ActivityTime.zone
        let parts=base.split(separator:"-")
        guard parts.count == 2, let y=Int(parts[0]), let m=Int(parts[1]),
              y>=2000, (1...12).contains(m),
              let first=calendar.date(from:DateComponents(year:y,month:m,day:1,hour:12)),
              let anchor=calendar.date(byAdding:.month, value:count, to:first),
              let range=calendar.range(of:.day,in:.month,for:anchor) else { return nil }
        let year=calendar.component(.year,from:anchor), month=calendar.component(.month,from:anchor)
        guard year>=2000 else { return nil }
        let prefix=String(format:"%04d-%02d",year,month)
        return AttendanceMonth(title:"\(year)年\(month)月",key:prefix,
            days:range.map { prefix+String(format:"-%02d",$0) },
            offset:(calendar.component(.weekday,from:anchor)+5)%7)
    }
}

public struct AttendanceReward: Decodable {
    public let profile: UserProfile
    public let xpGained, streak: Int
    public let checkedInToday: Bool
}

public extension APIClient {
    func socialPassport(month:String? = nil) async throws -> SocialPassport {
        try await request(path:"social/passport",query:month.map { [URLQueryItem(name:"month",value:$0)] } ?? [])
    }
    func saveDisplay(_ display:SocialPassport.Display) async throws -> SocialPassport {
        try await request(path:"social/passport",method:"PUT",body:display.payload)
    }
    func dailyCheck() async throws -> AttendanceReward {
        try await request(path:"users/me/check-in",method:"POST")
    }
    func nameplates(_ uids:[String]) async throws -> [String:StudentPlate] {
        struct Cards: Decodable { let items: [StudentPlate] }
        var result=[String:StudentPlate]()
        for batch in StudentPlate.batches(uids) {
            try Task.checkCancellation()
            let response:Cards=try await request(path:"social/cards",method:"POST",body:["uids":batch])
            for card in response.items where batch.contains(card.uid) { result[card.uid]=card }
        }
        return result
    }
}
