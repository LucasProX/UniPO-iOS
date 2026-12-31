import Foundation

/// A notification tap must still refer to a class that exists at that instant.
/// Keep the title, teacher, notes and location out of the notification payload.
public struct LessonTicket: Equatable, Sendable {
    public let owner, school: Int64
    public let lesson: String
    public let start: Int64
    public let lead: Int

    public init(owner:Int64?,school:Int64?,lesson:CampusLesson) {
        self.owner = owner ?? 0
        self.school = school ?? 0
        self.lesson = lesson.id
        start = Int64(lesson.start.timeIntervalSince1970)
        lead = lesson.course.lead
    }

    fileprivate init?(owner:Int64,identifier:String,info:[AnyHashable:Any]) {
        guard let schoolString = info["school"] as? String, let school = Int64(schoolString),
              school >= 0, String(school) == schoolString, let key = info["lesson"] as? String,
              !key.isEmpty, key.utf8.count <= 84, identifier == "unipo.course." + key,
              let time = info["starts"] as? String, let start = Int64(time), String(start) == time,
              let raw = info["lead"] as? String, let lead = Int(raw), (0...1440).contains(lead),
              String(lead) == raw else { return nil }
        self.owner = owner
        self.school = school
        lesson = key
        self.start = start
        self.lead = lead
    }

    public var payload: [String:String] {
        ["courseOwner":String(owner),"localDestination":"schedule","school":String(school),
         "lesson":lesson,"starts":String(start),"lead":String(lead)]
    }

    public func current(owner:Int64?,school:Int64?,term:CampusTerm?) -> Bool {
        guard self.owner == (owner ?? 0), self.school == (school ?? 0), lead >= 0 else { return false }
        return term?.lessons().contains {
            $0.id == lesson && Int64($0.start.timeIntervalSince1970) == start && $0.course.lead == lead
        } == true
    }
}

/// This opaque local key reveals no event, guide, title or location.
public struct DiaryTicket: Equatable, Sendable {
    public let owner, school, second: Int64
    public let id: UUID

    public init(file:AgendaReminderFile,fire:AgendaReminders.Fire) {
        owner = file.owner
        school = file.school
        id = fire.id
        second = Int64(fire.at.timeIntervalSince1970)
    }

    fileprivate init?(owner:Int64,identifier:String,info:[AnyHashable:Any]) {
        guard owner > 0, let raw = info["school"] as? String, let school = Int64(raw), school > 0, String(school) == raw,
              let key = info["diary"] as? String, let id = UUID(uuidString:key), id.uuidString == key,
              identifier == "unipo.course.diary." + key, let at = info["fire"] as? String,
              let second = Int64(at), String(second) == at else { return nil }
        self.owner = owner
        self.school = school
        self.id = id
        self.second = second
    }

    public var payload: [String:String] {
        ["courseOwner":String(owner),"school":String(school),"localDestination":"calendar",
         "diary":id.uuidString,"fire":String(second)]
    }

    public func current(file:AgendaReminderFile) -> Bool {
        guard file.owner == owner, file.school == school, let current = try? file.load() else { return false }
        return current.resolves(id,at:second)
    }
}

/// Keep only the destination of a tapped notification. Never retain the APNs payload or message.
public enum LaunchNotice: Equatable, Sendable {
    case course(owner: Int64, destination: String)
    case lesson(LessonTicket)
    case diary(DiaryTicket)
    case conversation(Int64)

    public init?(identifier: String, info: [AnyHashable: Any]) {
        if identifier.hasPrefix("unipo.course.") {
            guard let raw = info["courseOwner"] as? String, let owner = Int64(raw),
                  owner >= 0, String(owner) == raw else { return nil }
            let destination = (info["localDestination"] ?? "schedule") as? String
            guard let destination, ["calendar", "countdown", "jobs", "schedule"].contains(destination) else { return nil }
            if identifier.hasPrefix("unipo.course.diary.") || info["diary"] != nil || info["fire"] != nil {
                guard destination == "calendar", let ticket = DiaryTicket(owner:owner,identifier:identifier,info:info) else { return nil }
                self = .diary(ticket)
            } else if info["lesson"] != nil || info["starts"] != nil || info["lead"] != nil {
                guard destination == "schedule", let ticket = LessonTicket(owner:owner,identifier:identifier,info:info) else { return nil }
                self = .lesson(ticket)
            } else { self = .course(owner: owner, destination: destination) }
        } else {
            let data = info["data"] as? [String: Any]
            guard let raw = (data?["conversationId"] ?? info["conversationId"]) as? String,
                  let id = Int64(raw), id > 0, String(id) == raw else { return nil }
            self = .conversation(id)
        }
    }

    fileprivate func accepts(_ user: Int64?) -> Bool {
        switch self {
        case .course(let owner, _): return (user ?? 0) == owner
        case .lesson(let ticket): return (user ?? 0) == ticket.owner
        case .diary(let ticket): return user == ticket.owner
        case .conversation: return (user ?? 0) > 0
        }
    }
}

/// A cold start can deliver the notification before SwiftUI subscribes, or before identity recovery
/// completes. Keep the latest tap in memory until the single-scene phone UI is able to present it.
@MainActor public final class LaunchNoticeInbox {
    public static let shared = LaunchNoticeInbox()
    private let center: NotificationCenter
    private var waiting: (notice: LaunchNotice, viewer: Int64?)?

    init(center: NotificationCenter = .default) { self.center = center }

    public func receive(_ notice: LaunchNotice, viewer: Int64?, recovering: Bool) {
        guard recovering || notice.accepts(viewer) else { return }
        waiting = (notice, viewer)
        switch notice {
        case .conversation(let id):
            center.post(name: .unipoOpenConversation, object: id)
        case .course(let owner, let target):
            center.post(name: .unipoOpenCourse, object: String(owner), userInfo: ["localDestination": target])
        case .lesson(let ticket):
            center.post(name:.unipoOpenCourse,object:String(ticket.owner),userInfo:["localDestination":"schedule"])
        case .diary(let ticket):
            center.post(name:.unipoOpenCourse,object:String(ticket.owner),userInfo:["localDestination":"calendar"])
        }
    }

    public func take(viewer: Int64?, recovering: Bool, ready: Bool) -> LaunchNotice? {
        guard let entry = waiting, !recovering else { return nil }
        guard (entry.viewer == nil || entry.viewer == viewer), entry.notice.accepts(viewer) else {
            waiting = nil
            return nil
        }
        guard ready else {
            // An identity can finish restoring before an existing sheet has closed.
            waiting = (entry.notice, viewer)
            return nil
        }
        waiting = nil
        return entry.notice
    }

    public func discard() { waiting = nil }
}
