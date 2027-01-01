import Foundation

/// A new vote, a call for submissions and each returned original have
/// separate slots. Approval, vote counts and moderation flags are never copied.
public struct PollCopy: Codable, Equatable {
    public let source: Int64?
    public var form: CampusDraft
    public var deadline: Date
    public var choices: [String]
    public var needsPhoto: Bool

    public init(source:Int64?,form:CampusDraft,deadline:Date,choices:[String],needsPhoto:Bool) {
        self.source = source
        self.form = form
        self.deadline = deadline
        self.choices = choices
        self.needsPhoto = needsPhoto
    }

    public init?(resubmitting entry: CampusItem, now: Date = Date()) {
        guard entry.canResubmitPoll, entry.id > 0 else { return nil }
        source = entry.id
        form = CampusDraft(kind:.poll)
        form.title = entry.title
        form.scope = entry.scope
        form.scopeId = entry.scopeId
        form.category = entry.category
        form.body = entry.category == "投票" && entry.body == CampusDraft.pollNote ? "" : entry.body
        form.subtitle = entry.subtitle
        form.imageId = entry.imageId.flatMap { $0 > 0 ? $0 : nil }
        needsPhoto = entry.imageUrl != nil && form.imageId == nil
        choices = entry.options ?? []
        if form.quickPoll && choices.count < 2 { choices += Array(repeating:"",count:2-choices.count) }
        deadline = entry.endsAt.flatMap(BulletinDraft.parse).flatMap {
            $0 > now ? $0 : nil
        } ?? now.addingTimeInterval(7*86400)
    }

    public var hasContent: Bool {
        needsPhoto || form.imageId != nil || ([form.title,form.body] + choices).contains {
            !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        }
    }
}

public enum PublicationCopy: Codable, Equatable {
    case poll(PollCopy)
    case bulletin(BulletinDraft, school: String)

    public enum Slot: Hashable {
        case poll, works, resubmission(Int64), bulletin, revision(String,Int)
        public var isNotice:Bool {
            switch self {
            case .bulletin, .revision: return true
            default: return false
            }
        }
    }
    public var slot: Slot {
        switch self {
        case .poll(let poll):
            if let id = poll.source { return .resubmission(id) }
            return poll.form.quickPoll ? .poll : .works
        case .bulletin(let form,_): return form.version == 0 ? .bulletin : .revision(form.id,form.version)
        }
    }
    public var title: String {
        switch self {
        case .poll(let value): return value.form.title.isEmpty ? "未命名投票" : value.form.title
        case .bulletin(let value,_): return value.title.isEmpty ? "未命名通知" : value.title
        }
    }
    public var detail: String {
        switch self {
        case .poll(let value):
            let options = value.choices.filter { !$0.isEmpty }.joined(separator:"、")
            return (value.source == nil ? "" : "重新投稿 · ") + (options.isEmpty ? value.form.body : options)
        case .bulletin(_,let school): return school
        }
    }
    public typealias Record = PrivateNotebook.Entry<PublicationCopy>

    @MainActor public static func list(_ space: PrivateNotebook.Space,in notes: PrivateNotebook) throws -> [Record] {
        guard space.owner > 0,space.school > 0 else { return [] }
        return try notes.ids(space:space,shelf:.publications).compactMap {
            try notes.read(Self.self,space:space,shelf:.publications,id:$0)
        }
    }
    @MainActor public func save(_ space: PrivateNotebook.Space,previous:Record?,in notes: PrivateNotebook) throws -> Record {
        guard space.owner > 0,space.school > 0 else { throw CocoaError(.fileWriteNoPermission) }
        switch self {
        case .bulletin(let draft,let school):
            guard draft.expectedSchoolId == space.school, !school.isEmpty, draft.version >= 0,
                  !draft.id.isEmpty else { throw CocoaError(.fileWriteNoPermission) }
        case .poll(let value):
            guard value.form.kind == .poll, value.form.parentId == nil, value.source.map({ $0 > 0 }) ?? true
            else { throw CocoaError(.fileWriteNoPermission) }
        }
        if let previous {
            guard previous.value.slot == slot else { throw CocoaError(.fileWriteFileExists) }
        } else if try Self.list(space,in:notes).contains(where:{ $0.value.slot == slot }) {
            throw CocoaError(.fileWriteFileExists)
        }
        return try notes.save(self,space:space,shelf:.publications,previous:previous)
    }

    @MainActor public static func restore(_ slot:Slot, space:PrivateNotebook.Space,
                                           requested:Record?, in notes:PrivateNotebook) throws -> Record? {
        let current = try list(space,in:notes).first { $0.value.slot == slot }
        if let requested {
            guard let current, current.id == requested.id, current.key == requested.key,
                  current.value.slot == requested.value.slot else { throw ToolIssue("草稿已更新，请返回草稿箱重新打开。") }
        }
        return current
    }
}
