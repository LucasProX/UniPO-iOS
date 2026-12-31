import Foundation
import Observation

public enum PostSignal: String, Sendable, Hashable {
    case heart, save
}

public struct PostSignalValue: Hashable, Sendable {
    public let on: Bool
    public let count: Int
    public init(_ on: Bool, _ count: Int) {
        self.on = on
        self.count = max(0,count)
    }
    public func set(_ state: Bool) -> Self {
        guard state != on else { return self }
        return Self(state, count + (state ? 1 : -1))
    }
}

public extension PostView {
    func metric(_ signal: PostSignal) -> PostSignalValue {
        switch signal {
        case .heart: return .init(liked == true,likeTotal)
        case .save: return .init(favorited == true,favoriteTotal)
        }
    }
    func applying(_ value: PostSignalValue, to signal: PostSignal) -> PostView {
        var changed = self
        switch signal {
        case .heart: changed.liked = value.on; changed.likeCount = value.count
        case .save: changed.favorited = value.on; changed.favoriteCount = value.count
        }
        return changed
    }
}

/// The first tap owns the network writer. Later taps change its goal, even across a sheet transition.
/// Acknowledgements contain only one counter so they cannot overwrite a concurrently edited post.
@Observable @MainActor public final class ImmediateReactions {
    public static let shared = ImmediateReactions()
    private struct Key: Hashable {
        let revision: UInt64
        let id: Int64
        let signal: PostSignal
    }
    private struct Choice {
        var confirmed: PostSignalValue
        var goal: Bool
        var visible: PostSignalValue { confirmed.set(goal) }
    }
    private var choices: [Key:Choice] = [:]

    public init() {}

    public func resolve(_ signal: PostSignal, for post: PostView, revision: UInt64) -> PostSignalValue {
        let key = Key(revision:revision,id:post.id,signal:signal)
        return choices[key]?.visible ?? post.metric(signal)
    }

    public func choose(_ signal: PostSignal, for post: PostView, revision: UInt64,
                       force: Bool? = nil) -> Bool {
        let key = Key(revision:revision,id:post.id,signal:signal)
        let previous = choices[key]
        let confirmed = previous?.confirmed ?? post.metric(signal)
        let current = previous?.goal ?? confirmed.on
        let goal = force ?? !current
        guard current != goal else { return false }
        choices[key] = Choice(confirmed:confirmed,goal:goal)
        return previous == nil
    }

    public func flush(_ signal: PostSignal, id: Int64, revision: UInt64,
                      current: () -> Bool, write: (Bool) async throws -> Void,
                      committed: (PostSignalValue) -> Void) async throws {
        let key = Key(revision:revision,id:id,signal:signal)
        defer { choices.removeValue(forKey:key) }
        while current(), let row = choices[key], row.confirmed.on != row.goal {
            try Task.checkCancellation()
            try await write(row.goal)
            guard current(), var latest = choices[key] else { return }
            latest.confirmed = latest.confirmed.set(row.goal)
            choices[key] = latest
            committed(latest.confirmed)
        }
    }
}
