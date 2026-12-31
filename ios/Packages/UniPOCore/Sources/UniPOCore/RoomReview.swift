import Foundation

public extension CampusRoom {
    var hasPendingApplications: Bool { discoverable && role.staff && pendingRequests > 0 }
}

public extension RoomDetail {
    func canOpenApplications(viewer: Int64?) -> Bool {
        guard let viewer, viewer > 0, let member = me, member.id == viewer else { return false }
        return canManage && room.discoverable
    }

    func canOpenProfileEditor(viewer: Int64?) -> Bool {
        guard let viewer, viewer > 0, let member = me, member.id == viewer else { return false }
        return joined && room.role == .owner
    }

    /// Only the version shown when the editor opened may be submitted. A refresh
    /// can change unread counts without changing the owner's editable profile.
    func permitsProfileEdit(from original: CampusRoom, viewer: Int64?) -> Bool {
        guard canOpenProfileEditor(viewer: viewer),
              original.role == .owner, room.id == original.id, room.id > 0,
              room.joinedAt == original.joinedAt, room.version == original.version else { return false }
        return room.entryMode == original.entryMode && room.avatarUrl == original.avatarUrl
            && room.title == original.title && room.about == original.about && room.theme == original.theme
    }

    func canReviewApplication(_ person: RoomPerson, viewer: Int64?) -> Bool {
        guard let viewer, canOpenApplications(viewer: viewer) else { return false }
        return person.role == .applied && person.version > 0 && person.id > 0 && person.id != viewer
            && !person.uid.isEmpty
    }
}

public extension RoomPerson {
    /// GroupDirectoryService.members uses a shorter limit than the group directory itself.
    static func rosterQuery(_ raw: String) throws -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf16.count <= 48 else { throw ToolIssue("昵称或 UID 最多 48 字") }
        guard !text.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0) || (0x202A...0x202E).contains($0.value)
                || (0x2066...0x2069).contains($0.value)
        }) else { throw ToolIssue("请用单行昵称或 UID 搜索") }
        return text
    }
}

/// Reuse the roster's identity and membership invalidation without opening a chat,
/// downloading its message history or advancing a read receipt.
private struct RoomReviewSource: GroupReading {
    let fetch: @Sendable (Int64) async throws -> RoomDetail
    func groupThread(_ id: Int64, cursor: String?) async throws -> GroupThreadPage {
        guard cursor == nil, id > 0 else { throw URLError(.badURL) }
        let detail = try await fetch(id)
        return GroupThreadPage(detail: detail, items: [], nextCursor: nil, hasMore: false, limit: 1)
    }
    func groupSeen(_ id: Int64, through: Int64?, notice: Int?) async throws {
        throw URLError(.unsupportedURL)
    }
}

public extension GroupTimeline {
    static func forReview(_ id: Int64,
                          fetch: @escaping @Sendable (Int64) async throws -> RoomDetail = {
                              try await APIClient.shared.groupDetail($0)
                          }) -> GroupTimeline {
        GroupTimeline(id: id, source: RoomReviewSource(fetch: fetch))
    }
}
