import Foundation
import Observation

/// IDs can coincide across modules. A resource never resolves through the marks for a topic or a listing.
public enum CommunityMark: Hashable, Sendable {
    case listing(Int64)
    case topicHeart(Int64, Int64)
    case topicSave(Int64, Int64)
    case fileSave(Int64, Int64)
}

public extension MarketItem {
    var saveMark: CommunityMark { .listing(id) }
    var saveValue: PostSignalValue { .init(favorite, favoriteCount) }
}
public extension ChannelTopic {
    var heartMark: CommunityMark { .topicHeart(circleId, id) }
    var saveMark: CommunityMark { .topicSave(circleId, id) }
    var saveValue: PostSignalValue { .init(favorite == true, 0) }
    var heartValue: PostSignalValue { .init(liked == true, likeCount ?? 0) }
}
public extension ChannelFile {
    var saveMark: CommunityMark { .fileSave(circleId, id) }
    var saveValue: PostSignalValue { .init(favorite == true, 0) }
}

/// Only counters and choices survive a screen change. No title, sender, file or thumbnail is retained.
@MainActor @Observable
public final class CommunityMarks {
    public static let shared = CommunityMarks()
    private struct Key: Hashable {
        let identity: UInt64
        let mark: CommunityMark
    }
    private struct Row {
        var last: PostSignalValue
        var target: Bool
        var writing: Bool
        var changed: UInt64
    }
    @ObservationIgnored private var clock: UInt64 = 0
    private var rows: [Key:Row] = [:]
    public init() {}
    public func startRead() -> UInt64 {
        clock &+= 1
        return clock
    }

    public func accept(_ mark: CommunityMark, value: PostSignalValue, revision: UInt64, read: UInt64) {
        let key = Key(identity:revision, mark:mark)
        guard let old = rows[key], !old.writing, read > old.changed else { return }
        rows[key] = Row(last:value, target:value.on, writing:false, changed:read)
    }

    public func visible(_ mark: CommunityMark, value: PostSignalValue, revision: UInt64) -> PostSignalValue {
        guard let row = rows[Key(identity:revision, mark:mark)] else { return value }
        return row.last.set(row.target)
    }

    public func choose(_ mark: CommunityMark, value: PostSignalValue, revision: UInt64) -> Bool {
        let key = Key(identity:revision, mark:mark)
        let old = rows[key]
        let target = !(old?.target ?? value.on)
        rows[key] = Row(last:old?.last ?? value, target:target, writing:true, changed:startRead())
        return old?.writing != true
    }

    /// Exactly one writer per mark. Alternate taps update the destination even while awaiting HTTP.
    public func flush(_ mark: CommunityMark, revision: UInt64, current: () -> Bool,
                      write: (Bool) async throws -> PostSignalValue,
                      settled: (PostSignalValue) -> Void) async throws {
        let key = Key(identity:revision, mark:mark)
        var changed = false
        defer {
            if current(), var row = rows[key] {
                row.target = row.last.on
                row.writing = false
                row.changed = startRead()
                rows[key] = row
                if changed { settled(row.last) }
            } else { rows.removeValue(forKey:key) }
            if rows.count > 160 {
                let inactive = rows.filter { !$0.value.writing }.sorted { $0.value.changed < $1.value.changed }
                for entry in inactive.prefix(32) { rows.removeValue(forKey:entry.key) }
            }
        }
        while current(), let next = rows[key], next.last.on != next.target {
            try Task.checkCancellation()
            let result = try await write(next.target)
            guard current(), var latest = rows[key] else { return }
            guard result.on == next.target else { throw URLError(.cannotParseResponse) }
            latest.last = result
            rows[key] = latest
            changed = true
        }
    }
}
