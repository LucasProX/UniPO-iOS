import Foundation

/// Each presentation owns one ticket. A delayed result may clean its original
/// version of a draft, but cannot route a later presentation, even in the same school.
public struct CampusEditorSession: Equatable, Sendable {
    private let page = UUID()
    public let revision: UInt64
    public let space: PrivateNotebook.Space

    @MainActor public init?(_ auth: AuthStore) {
        guard let user = auth.profile, user.id > 0, let school = user.schoolId, school > 0,
              user.onboardingCompleted != false else { return nil }
        revision = auth.authenticationRevision
        space = .init(owner: user.id, school: school)
    }

    @MainActor public func isActive(_ presented: Self?, in auth: AuthStore) -> Bool {
        self == presented && revision == auth.authenticationRevision &&
            space.owner == auth.profile?.id && space.school == auth.profile?.schoolId
    }
}

extension APIClient {
    /// Creation has no existing object to identify its audience. Include the
    /// editor's original school in the same request as the new content. A
    /// conflict belongs to the author, and is never retried without the guard.
    func createInSchool<Response: Decodable>(
        _ path: String, body: [String: Any], expectedSchoolId: Int64?,
        expectedRevision: UInt64?, headers: [String: String] = [:]
    ) async throws -> Response {
        guard let expectedSchoolId, expectedSchoolId > 0 else { throw ToolIssue("请重新核对起草学校。") }
        var fields = body
        fields["expectedSchoolId"] = expectedSchoolId
        return try await request(path:path,method:"POST",body:fields,headers:headers,expectedRevision:expectedRevision)
    }
}
