import Foundation

public extension DiscussionDraft.Scope {
    /// A draft stores only the resource identifier. A restored file must have
    /// fresh, matching metadata before the composer may attach it again.
    func matches(file: ChannelFile?, requested: Int64?) -> Bool {
        guard let requested else { return file == nil }
        guard requested > 0, circle > 0, let file else { return false }
        return file.id == requested && file.circleId == circle
    }

    /// Never erase a local draft on a response addressed to a different
    /// student, circle or discussion, including a reply to the wrong root.
    func acknowledges(_ topic: ChannelTopic) -> Bool {
        guard topic.id > 0, owner > 0, topic.author.id == owner, circle > 0, topic.circleId == circle else {
            return false
        }
        return parent == 0 ? topic.parentId == nil : parent > 0 && topic.parentId == parent
    }
}

public extension DiscussionStorage {
    /// Another window may already have saved a new draft in this scope.
    /// Compare and delete on the storage actor without a suspension point.
    func eraseSent(_ sent: DiscussionDraft, scope: DiscussionDraft.Scope) throws {
        guard try read(scope) == sent else { return }
        try erase(scope)
    }
}
