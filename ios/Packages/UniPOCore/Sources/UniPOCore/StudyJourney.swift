import Foundation

extension String {
    var studyProgram: String { filter { !$0.isWhitespace } }
    var isComputingProgram: Bool {
        let program = studyProgram
        return ["计算机","软件","数据科学","人工智能","网络工程","信息安全","物联网"].contains { program.contains($0) }
    }
    var isTeachingProgram: Bool {
        let program = studyProgram
        return program.contains("师范") && !program.contains("非师范")
    }
}

public struct StudyCatalog: Decodable {
    public let edition: Int
    public let tracks: [StudyTrack]
    public let choices: [StudyChoice]

    public func step(_ key: String) -> StudyStep? {
        tracks.lazy.flatMap(\.steps).first { $0.id == key }
    }

    public func ordered(major: String?, goals: [String], focus: String?) -> [StudyTrack] {
        let program = (major ?? "").studyProgram
        func rank(_ row: StudyTrack, related: Bool) -> Int {
            let match = row.goals.contains { goals.contains($0) }
            if row.id == focus { return 100 }
            if related && match { return 90 }
            if goals.contains("TEACH") && row.id == "teaching" { return 85 }
            if match && !goals.contains("EXPLORE") && row.majors.isEmpty { return 80 }
            if related { return 70 }
            if match && row.majors.isEmpty { return 60 }
            return match ? 50 : 0
        }
        let scored = tracks.map { row in
            let length = row.programMatch(program)
            return (track: row, rank: rank(row, related: length > 0), length: length)
        }
        return scored.sorted { lhs, rhs in
            lhs.rank == rhs.rank ? lhs.length > rhs.length : lhs.rank > rhs.rank
        }.map(\.track)
    }
}

public struct StudyTrack: Decodable, Identifiable {
    public let id, name, brief: String
    public let goals, majors: [String]
    public let steps: [StudyStep]

    /// Prefer a specific program like 工程管理 over its shorter match 管理.
    func programMatch(_ program: String) -> Int {
        if id == "teaching" && program.contains("非师范") { return 0 }
        return majors.filter { !$0.isEmpty && program.contains($0) }.map(\.count).max() ?? 0
    }
}

public struct StudyStep: Decodable, Identifiable {
    public let id, title, guide, task, proof: String
    public let minutes, term: Int
    public var trackID: String { String(id.prefix { $0 != "-" }) }
}

public struct StudyChoice: Decodable, Identifiable {
    public let id, question, test, fallback: String
    public let related: [String]
}

public enum StudyBand: String, Codable, CaseIterable, Identifiable {
    case any = "ANY", morning = "MORNING", afternoon = "AFTERNOON", evening = "EVENING"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .any: return "不限时段"
        case .morning: return "上午"
        case .afternoon: return "下午"
        case .evening: return "晚上"
        }
    }
}

public struct StudyPreferences: Decodable {
    public let version: Int
    public var focus: String?
    public var weeklyMinutes, weekdayMask: Int
    public var timeBand: StudyBand

    public init(version: Int = 0, focus: String? = nil, weeklyMinutes: Int = 120, weekdayMask: Int = 127, timeBand: StudyBand = .any) {
        self.version = version
        self.focus = focus
        self.weeklyMinutes = weeklyMinutes
        self.weekdayMask = weekdayMask
        self.timeBand = timeBand
    }
}

public enum StudyState: String, Decodable {
    case none = "NONE", active = "ACTIVE", skipped = "SKIPPED", done = "DONE"
    public var label: String {
        switch self {
        case .active: return "进行中"
        case .skipped: return "暂时跳过"
        case .done: return "已完成"
        case .none: return "未开始"
        }
    }
}

public struct StudyProgress: Decodable, Identifiable {
    public let id: String
    public let version, durationMinutes: Int
    public let state: StudyState
    public let intention, outcome, startsAt, remindAt, remindedAt, completedAt, updatedAt: String?

    public var scheduled: Date? {
        state == .active ? startsAt.flatMap(BulletinDraft.parse) : nil
    }
    public var obligation: StudyBlock? {
        scheduled.map { StudyBlock(id: "practice:" + id, title: intention ?? "成长练习", start: $0, minutes: durationMinutes) }
    }
    public var lead: Int? {
        guard let scheduled, let stamp = remindAt.flatMap(BulletinDraft.parse) else { return nil }
        return max(0, Int(scheduled.timeIntervalSince(stamp) / 60))
    }
}

public struct StudyRecord: Decodable, Identifiable {
    public let id: Int64
    public let step, day, note: String
    public let version, minutes: Int
    public let updatedAt: String?
}

public struct StudyPage: Decodable {
    public let items: [StudyRecord]
    public let nextCursor: String?
    public let hasMore: Bool
    public let limit: Int
}

public struct StudyTotal: Decodable, Identifiable {
    public let id: String
    public let minutes, days: Int
    public let lastDay: String
}

public struct StudyDaily: Decodable {
    public let day: String
    public let minutes: Int
}

public struct StudyWorkspace: Decodable {
    public let preferences: StudyPreferences
    public let term: Int?
    public let today: String
    public let progress: [StudyProgress]
    public let days: [StudyDaily]
    public let totals: [StudyTotal]
    public let recent: [StudyRecord]

    public func status(_ step: String) -> StudyProgress? { progress.first { $0.id == step } }

    public func next(in track: StudyTrack) -> StudyStep? {
        let available = track.steps.filter {
            let state = status($0.id)?.state
            return state != .done && state != .skipped
        }
        let inProgress = available.filter { status($0.id)?.state == .active }
        let nextSession = inProgress.min {
            (status($0.id)?.scheduled ?? .distantFuture) < (status($1.id)?.scheduled ?? .distantFuture)
        }
        return nextSession ?? available.first { $0.term >= (term ?? -1) } ?? available.first
    }

    public var thisWeek: [Int] {
        guard let date = StudyClock.date(today) else { return Array(repeating: 0, count: 7) }
        let index = StudyClock.weekday(date)
        return (0..<7).map { offset in
            let key = StudyClock.day(date.addingTimeInterval(Double(offset - index) * 86400))
            return days.first { $0.day == key }?.minutes ?? 0
        }
    }

    public var completed: [StudyProgress] {
        progress.filter { $0.state == .done }.sorted { ($0.completedAt ?? "") > ($1.completedAt ?? "") }
    }
}
