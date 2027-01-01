import Foundation
import Observation

/// The mention is a single non-editable prefix. Only the UID is transmitted
/// separately. Typing or pasting another name never creates a recipient.
public struct RoomMentionText: Equatable, Sendable {
    public let uid: String
    public let prefix: String
    public init?(_ person: RoomPerson?) {
        guard let person, person.id > 0, person.role.active, StudentPlate.visibleUID(person.uid) else { return nil }
        uid = person.uid
        prefix = "@" + person.name + " "
    }
    public var length: Int { prefix.utf16.count }

    /// UIKit selection offsets are in UTF-16. Reject malformed ranges so a
    /// deletion can never split a surrogate or remove unrelated draft text.
    public func replacingPrefix(in body: String, range: NSRange, with replacement: String) -> String? {
        guard range.location >= 0, range.location < length, range.length >= 0,
              range.length <= length - range.location + body.utf16.count else { return nil }
        let count = max(0, range.location + range.length - length)
        guard let selected = Range(NSRange(location: 0, length: count), in: body) else { return nil }
        return body.replacingCharacters(in: selected, with: replacement)
    }
}

/// The same payload may be submitted again after losing its response. Editing any component
/// creates a new intent. Files, quoted text and other people's names stay out of local drafts.
@MainActor @Observable
public final class RoomWriting {
    public let id: Int64
    public private(set) var text = ""
    public private(set) var file: RoomFile?
    public private(set) var mention: RoomPerson?
    public private(set) var mentionFocus = 0
    public private(set) var quote: RoomLine?
    public private(set) var problem: String?
    private var missingFile = false
    private var missingQuote: Int64?
    private var missingRecipient: String?
    public var missingParts: [String] {
        [missingFile ? "附件" : nil, missingQuote == nil ? nil : "引用", missingRecipient == nil ? nil : "提醒的同学"]
            .compactMap { $0 }
    }
    public func acknowledgeRestoration() {
        guard !sending, !missingParts.isEmpty else { return }
        clearMissingParts()
        changed()
    }
    private func clearMissingParts() {
        missingFile = false
        missingQuote = nil
        missingRecipient = nil
    }
    public private(set) var sending = false
    public private(set) var key = UUID().uuidString
    private let notes: PrivateNotebook
    private var space: PrivateNotebook.Space?
    private var admission: String?
    private var record: PrivateNotebook.Entry<RoomDraft>?
    private var saving: Task<Void,Never>?
    private var lifetime = UUID()

    public init(id: Int64, store: PrivateNotebook? = nil) {
        self.id = id
        notes = store ?? .shared
    }

    public var valid: Bool {
        let value = text.trimmingCharacters(in:.whitespacesAndNewlines)
        return !sending && missingParts.isEmpty && admission != nil && value.utf16.count <= 1800 && (file != nil || !value.isEmpty)
    }
    public func open(_ detail: RoomDetail, space: PrivateNotebook.Space) {
        guard space.owner > 0, space.school > 0, detail.room.id == id, detail.joined,
              let joined = detail.me?.joinedAt, !joined.isEmpty else {
            close(purge:true)
            return
        }
        if self.space == space && admission == joined { return }
        close(purge:false)
        self.space = space
        admission = joined
        do {
            guard let saved = try RoomDraft.find(room:id,joinedAt:joined,space:space,in:notes) else { return }
            record = saved
            text = saved.value.text
            key = saved.value.retryKey()
            if saved.value.attached || saved.value.reference != nil || saved.value.recipient != nil {
                key = UUID().uuidString
                missingFile = saved.value.attached
                missingQuote = saved.value.reference
                missingRecipient = saved.value.recipient
            }
        } catch { problem = "暂时无法读取本机群聊草稿。" }
    }
    public func edit(_ text: String) {
        guard !sending, self.text != text else { return }
        self.text = text
        changed()
    }
    public func attach(_ file: RoomFile?) {
        guard !sending else { return }
        self.file = file
        if file != nil { missingFile = false }
        changed()
    }
    public func notify(_ person: RoomPerson?) {
        guard !sending, person == nil || RoomMentionText(person) != nil else { return }
        mention = person
        if person != nil { missingRecipient = nil; mentionFocus &+= 1 }
        changed()
    }
    public func reply(to line: RoomLine?) {
        guard !sending, line == nil || (line?.groupId == id && line?.withdrawn == false) else { return }
        quote = line
        if line != nil { missingQuote = nil }
        changed()
    }
    public func refreshQuote(_ lines: [RoomLine]) {
        guard !sending, let old = quote else { return }
        guard let fresh = lines.first(where: { $0.id == old.id && $0.groupId == id }), !fresh.withdrawn else {
            reply(to:nil)
            problem = "原消息不可见，已取消引用。"
            return
        }
        quote = fresh
    }
    public func clearProblem() { problem = nil }

    private func changed() {
        problem = nil
        key = UUID().uuidString
        saving?.cancel()
        saving = Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(260)) } catch { return }
            self?.flush()
        }
    }
    public func flush() {
        saving?.cancel()
        saving = nil
        guard let space, let admission else { return }
        do {
            if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                if let record { try notes.remove(record,space:space,shelf:.groups) }
                record = nil
            } else {
                let value = RoomDraft(room:id,joinedAt:admission,text:text,clientKey:key,attached:file != nil || missingFile,
                                      reference:quote?.id ?? missingQuote,recipient:mention?.uid ?? missingRecipient)
                if record?.value != value { record = try notes.save(value,space:space,shelf:.groups,previous:record) }
            }
        } catch { problem = "群聊草稿未保存，可能已在另一处修改。请先复制文字。" }
    }

    public func close(purge: Bool) {
        lifetime = UUID()
        saving?.cancel()
        saving = nil
        if purge, let space, let record { try? notes.remove(record,space:space,shelf:.groups) }
        clearMissingParts()
        space = nil; admission = nil; record = nil
        file = nil; quote = nil; mention = nil
        text = ""; key = UUID().uuidString; problem = nil; sending = false
    }

    public typealias Deliver = @MainActor (Int64, String, String, String?, Int64?, RoomFile?) async throws -> RoomLine
    public func send(to send: Deliver) async throws -> Bool {
        guard valid else { return false }
        flush()
        let stamp = lifetime
        sending = true
        defer { if stamp == lifetime { sending = false } }
        let line = try await send(id,text,key,mention?.uid,quote?.id,file)
        guard stamp == lifetime else { return false }
        guard line.groupId == id, line.mine, line.clientKey == key else { throw URLError(.badServerResponse) }
        file = nil; quote = nil; mention = nil
        text = ""; problem = nil; key = UUID().uuidString
        flush()
        return true
    }
}
