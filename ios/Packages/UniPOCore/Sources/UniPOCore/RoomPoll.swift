import Foundation

public enum PollMode: String, CaseIterable, Decodable, Sendable {
    case one = "ONE", many = "MANY", time = "TIME"
    public var title: String {
        switch self {
        case .one: return "单选"
        case .many: return "多选"
        case .time: return "约时间"
        }
    }
}

private func invalidPoll(_ reason: String) -> APIError {
    .server(code:"POLL",message:reason,status:400)
}

public struct RoomPollOption: Identifiable, Hashable, Decodable, Sendable {
    public let number: Int
    public let label, startsAt: String?
    public let votes: Int
    public let selected: Bool
    public var id: Int { number }
    public var start: Date? { ActivityTime.parse(startsAt) }
    public func title(minutes: Int) -> String {
        guard let startsAt, let at = start else { return label ?? "" }
        return ActivityTime.range(startsAt, ActivityTime.iso(at.addingTimeInterval(Double(minutes)*60)))
    }
    public func conflicts(minutes: Int, with blocks: [StudyBlock]) -> Bool {
        guard let at = start else { return false }
        return blocks.contains { $0.overlaps(at,minutes:minutes) }
    }
}

public struct RoomPoll: Hashable, Decodable, Sendable {
    public let mode: PollMode
    public let endsAt: String
    public let minutes: Int
    public let closedAt: String?
    public let chosen: Int?
    public let voters, version: Int
    public let canEnd: Bool
    public let options: [RoomPollOption]
    public var selected: Set<Int> { Set(options.filter(\.selected).map(\.number)) }
    public var decision: RoomPollOption? { options.first { $0.number == chosen } }
    public func ended(at now: Date = Date()) -> Bool {
        closedAt != nil || (ActivityTime.parse(endsAt) ?? .distantPast) <= now
    }
    public func candidates(at now: Date = Date()) -> [RoomPollOption] {
        guard canEnd, mode == .time, closedAt == nil else { return [] }
        return options.filter { $0.votes > 0 && ($0.start ?? .distantPast) > now }
            .sorted { $0.votes != $1.votes ? $0.votes > $1.votes : $0.number < $1.number }
    }
    public func toggle(_ choice: Int, in current: Set<Int>) -> Set<Int> {
        guard options.contains(where: { $0.number == choice }) else { return current }
        if current.contains(choice) { return current.subtracting([choice]) }
        return mode == .one ? [choice] : current.union([choice])
    }

    /// A ballot never includes a time span, lesson, user ID or free/busy status.
    public func ballot(_ choices: Set<Int>) throws -> [String:Any] {
        guard mode != .one || choices.count <= 1, choices.isSubset(of:Set(options.map(\.number))),
              choices.allSatisfy({ (1...8).contains($0) }), version >= 0 else {
            throw invalidPoll("选项已经变化，请重新打开投票")
        }
        return ["choices":choices.sorted(),"version":version]
    }
}

/// Keep local edits while someone else votes. A change to my ballot on another device
/// or a closed poll invalidates those edits before the next submit.
public struct RoomSelection: Equatable {
    public private(set) var picks = Set<Int>()
    private var message: Int64?
    private var version: Int?
    public init() {}
    public mutating func accept(_ line: RoomLine, at now: Date = Date()) {
        guard !line.withdrawn, let poll = line.poll else { self = .init(); return }
        if message != line.id || version != poll.version || poll.ended(at:now) {
            picks = poll.selected
        }
        message = line.id
        version = poll.version
    }
    public mutating func toggle(_ choice: Int, line: RoomLine, at now: Date = Date()) {
        guard !line.withdrawn, let poll = line.poll, !poll.ended(at:now),
              message == line.id, version == poll.version else { return }
        picks = poll.toggle(choice,in:picks)
    }
}

/// An immutable preview owns the retry key. Revising its contents creates a different preview.
public struct NewRoomPoll: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let mode: PollMode
    public let end: Date
    public let minutes: Int
    public let labels: [String]
    public let times: [Date]

    public static func minute(_ value: Date) -> Date {
        Date(timeIntervalSince1970:floor(value.timeIntervalSince1970/60)*60)
    }
    public init(title: String, mode: PollMode, end: Date, minutes: Int = 60,
                labels: [String] = [], times: [Date] = [], now: Date = Date()) throws {
        func clean(_ input: String, limit: Int, message: String) throws -> String {
            let text = input.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty, text.utf16.count <= limit, !text.unicodeScalars.contains(where:{
                CharacterSet.controlCharacters.contains($0) || (0x202a...0x202e).contains($0.value)
                    || (0x2066...0x2069).contains($0.value)
            }) else { throw invalidPoll(message) }
            return text
        }
        self.title = try clean(title,limit:80,message:"请填写 1 到 80 个字的单行主题")
        self.mode = mode
        self.end = Self.minute(end)
        guard self.end.timeIntervalSince(now) >= 60, self.end.timeIntervalSince(now) <= 30*86400 else {
            throw invalidPoll("请选择 1 分钟到 30 天内的截止时间")
        }
        guard (2...8).contains(mode == .time ? times.count : labels.count) else {
            throw invalidPoll("请提供 2 到 8 个选项")
        }
        if mode == .time {
            let starts = times.map(Self.minute).sorted()
            guard (15...240).contains(minutes), minutes.isMultiple(of:5) else { throw invalidPoll("时长应为 15 到 240 分钟，每次调整 5 分钟") }
            guard Set(starts).count == starts.count else { throw invalidPoll("候选时间不能重复") }
            guard let first = starts.first, let last = starts.last, first >= self.end,
                  last.timeIntervalSince(now) <= 45*86400 else {
                throw invalidPoll("请选择未来 45 天内的时段，在第一个时段前截止")
            }
            self.minutes = minutes
            self.labels = []
            self.times = starts
        } else {
            let names = try labels.map { try clean($0,limit:50,message:"每个选项请填写 1 到 50 个字") }
            guard Set(names.map { $0.lowercased() }).count == names.count else { throw invalidPoll("选项不能重复") }
            self.minutes = 0
            self.labels = names
            self.times = []
        }
        id = UUID().uuidString
    }
    public var options: [String] {
        mode == .time ? times.map {
            ActivityTime.range(ActivityTime.iso($0),ActivityTime.iso($0.addingTimeInterval(Double(minutes)*60)))
        } : labels
    }
    public var body: [String:Any] {
        let rows = mode == .time ? times.map { ["startsAt":ActivityTime.iso($0)] } : labels.map { ["label":$0] }
        return ["clientKey":id, "title":title, "mode":mode.rawValue, "endsAt":ActivityTime.iso(end),
                "minutes":minutes, "options":rows]
    }
}

extension APIClient {
    public func createRoomPoll(group: Int64, draft: NewRoomPoll) async throws -> RoomLine {
        try await request(path:"groups/\(group)/polls",method:"POST",body:draft.body)
    }
    public func submitRoomBallot(_ line: RoomLine, picks: Set<Int>) async throws -> RoomLine {
        guard !line.withdrawn, let poll = line.poll else { throw invalidPoll("投票已不可见") }
        return try await request(path:line.path + "/ballot",method:"PUT",body:try poll.ballot(picks))
    }
    public func endRoomPoll(_ line: RoomLine, chosen: Int?) async throws -> RoomLine {
        guard !line.withdrawn, let poll = line.poll, poll.canEnd else { throw invalidPoll("当前无法结束投票") }
        var body = [String:Any]()
        if let chosen {
            guard poll.candidates().contains(where:{ $0.number == chosen }) else {
                throw invalidPoll("请选择有票且未开始的时间")
            }
            body["chosen"] = chosen
        }
        return try await request(path:line.path + "/end",method:"PUT",body:body)
    }
}
