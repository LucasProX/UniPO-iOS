import Foundation

/// An editable projection of the signed-in student's profile. Omitted fields are never written back.
public struct MessageOptions: Decodable, Equatable, Sendable {
    public let id: Int64
    public var urgent, important, sameMajor, email: Bool
    public var hours: Int
    public private(set) var interests: [String]

    private enum CodingKeys: String, CodingKey {
        case id, preferUrgent, preferHighRisk, preferSameMajor, emailNotificationEnabled
        case remindBeforeHours, interestCategories
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(Int64.self, forKey: .id)
        urgent = try values.decodeIfPresent(Bool.self, forKey: .preferUrgent) ?? false
        important = try values.decodeIfPresent(Bool.self, forKey: .preferHighRisk) ?? false
        sameMajor = try values.decodeIfPresent(Bool.self, forKey: .preferSameMajor) ?? false
        email = try values.decodeIfPresent(Bool.self, forKey: .emailNotificationEnabled) ?? false
        hours = try values.decodeIfPresent(Int.self, forKey: .remindBeforeHours) ?? 24
        let raw = try values.decodeIfPresent(String.self, forKey: .interestCategories) ?? ""
        var seen = Set<String>()
        interests = raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public mutating func toggle(_ topic: String) {
        let value = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains(",") else { return }
        if let index = interests.firstIndex(of: value) { interests.remove(at: index) }
        else { interests.append(value) }
    }

    public func changes(from original: MessageOptions) -> [String: Any] {
        guard original.id == id else { return [:] }
        var fields = [String: Any]()
        if urgent != original.urgent { fields["preferUrgent"] = urgent }
        if important != original.important { fields["preferHighRisk"] = important }
        if sameMajor != original.sameMajor { fields["preferSameMajor"] = sameMajor }
        if email != original.email { fields["emailNotificationEnabled"] = email }
        if hours != original.hours { fields["remindBeforeHours"] = hours }
        if Set(interests) != Set(original.interests) {
            fields["interestCategories"] = interests.joined(separator: ",")
        }
        return fields
    }
}

public extension APIClient {
    func messageOptions() async throws -> MessageOptions {
        try await request(path: "users/me")
    }

    fileprivate func updateMessageOptions(_ draft: MessageOptions, from original: MessageOptions,
                                          accessToken: String) async throws -> MessageOptions {
        guard !Task.isCancelled, original.id == draft.id else { throw CancellationError() }
        let fields = draft.changes(from: original)
        if fields.isEmpty { return original }
        return try await request(path: "users/me/preferences", method: "PUT", body: fields,
                                 authorization: .explicit(accessToken))
    }
}

public extension AuthStore {
    /// Keep the request bound to the session that opened the form, even if the user switches
    /// accounts while the API actor is busy. Credentials never leave the core module here.
    func saveMessageOptions(_ draft: MessageOptions, from original: MessageOptions,
                            revision: UInt64) async throws -> MessageOptions {
        guard let session, !session.token.isEmpty, authenticationRevision == revision,
              original.id == session.user.id, draft.id == original.id else { throw CancellationError() }
        let result = try await APIClient.shared.updateMessageOptions(draft, from: original, accessToken: session.token)
        guard !Task.isCancelled, authenticationRevision == revision, profile?.id == result.id,
              result.id == original.id else { throw CancellationError() }
        return result
    }
}
