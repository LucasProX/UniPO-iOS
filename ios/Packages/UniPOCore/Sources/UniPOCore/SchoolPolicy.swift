import Foundation

/// The server sends policy data, never a request to examine a draft.
public struct SchoolWordList: Codable, Hashable, Sendable {
    public let schoolId: Int64
    public let version: Int64
    public let terms: [String]
    public let canEdit: Bool
    public let updatedAt: String?

    public static let defaults = [
        "代考包过", "出售四六级答案", "有偿替考", "代刷校园跑", "有偿代签到", "代办假学生证",
        "出售学生信息", "收购实名校园卡", "高价回收银行卡", "出租收款码跑分", "刷单垫付返佣", "裸聊敲诈",
        "有偿人肉搜索", "出售开房记录", "出售同学隐私照", "招募网络水军",
        "代开假实习证明", "博彩包赔", "色情视频出售", "迷药出售"
    ]

    public static func canonical(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping.trimmingCharacters(in:.whitespacesAndNewlines)
            .lowercased(with: Locale(identifier:"en_US_POSIX"))
    }

    public static func validated(_ input: [String]) throws -> [String] {
        guard input.count <= 500 else { throw ToolIssue("词库最多 500 条。") }
        var seen = Set<String>()
        return try input.map { source in
            // Reject controls on the input so trimming cannot silently remove an edge newline.
            guard source.utf16.count <= 128,
                  !source.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
                          || $0.properties.generalCategory == .format
                  }) else { throw ToolIssue("词条过长或包含换行、控制字符。") }
            let value = canonical(source)
            guard !value.isEmpty, value.utf16.count <= 32 else {
                throw ToolIssue("每条限 1 到 32 字。")
            }
            guard seen.insert(value).inserted else { throw ToolIssue("已有相同词条，请检查。") }
            return value
        }
    }

    /// Match the submitted fields independently, so the end of a title cannot join the start of a body.
    public static func match(in fields: [String], terms: [String]) -> String? {
        for field in fields where !field.isEmpty {
            // Keep normal spaces and field boundaries, discard invisible format marks.
            let text = String(canonical(field).unicodeScalars.filter { $0.properties.generalCategory != .format })
            if let hit = terms.first(where: { !$0.isEmpty && text.contains($0) }) { return hit }
        }
        return nil
    }
}

struct SchoolPolicyState {
    let revision: UInt64
    let school: Int64
    var list: SchoolWordList?
    var requiredVersion: Int64 = 0
}

extension APIClient {
    private func accept(_ incoming: SchoolWordList, revision: UInt64, school: Int64) throws -> SchoolWordList {
        guard try policyRevision(revision) == revision, incoming.schoolId == school, incoming.version >= 0,
              schoolPolicy?.revision == revision, schoolPolicy?.school == school else { throw CancellationError() }
        let words = try SchoolWordList.validated(incoming.terms)
        guard incoming.version >= (schoolPolicy?.requiredVersion ?? 0) else {
            throw ToolIssue("学校词库正在同步，请稍后重试。")
        }
        if let current = schoolPolicy?.list, incoming.version < current.version {
            throw ToolIssue("学校词库已更新，请重新打开。")
        }
        let value = SchoolWordList(schoolId:school, version:incoming.version, terms:words,
                                   canEdit:incoming.canEdit, updatedAt:incoming.updatedAt)
        schoolPolicy?.list = value
        return value
    }

    @discardableResult
    public func schoolWordList(school: Int64, expectedRevision: UInt64,
                               requiredVersion: Int64? = nil) async throws -> SchoolWordList {
        guard school > 0, try policyRevision(expectedRevision) == expectedRevision else { throw CancellationError() }
        if schoolPolicy?.revision != expectedRevision || schoolPolicy?.school != school {
            schoolPolicy = SchoolPolicyState(revision:expectedRevision, school:school)
        }
        if let version = requiredVersion, version > 0 {
            let previous = schoolPolicy?.requiredVersion ?? 0
            schoolPolicy?.requiredVersion = max(previous, version)
        }
        let value: SchoolWordList = try await request(path:"school/word-list", expectedRevision:expectedRevision)
        return try accept(value, revision:expectedRevision, school:school)
    }

    public func saveSchoolWordList(_ list: SchoolWordList, terms: [String],
                                   expectedRevision: UInt64) async throws -> SchoolWordList {
        guard try policyRevision(expectedRevision) == expectedRevision, list.canEdit,
              schoolPolicy?.revision == expectedRevision, schoolPolicy?.school == list.schoolId,
              schoolPolicy?.list?.canEdit == true, schoolPolicy?.list?.version == list.version,
              (schoolPolicy?.requiredVersion ?? 0) <= list.version else {
            throw ToolIssue("词库或任期发生了变化，请重新查看。")
        }
        let normalized = try SchoolWordList.validated(terms)
        let value: SchoolWordList = try await request(path:"school/word-list", method:"PUT",
            body:["expectedSchoolId":list.schoolId,"version":list.version,"terms":normalized],
            expectedRevision:expectedRevision)
        guard value.version > list.version, value.terms == normalized else { throw ToolIssue("请重新核对词库版本。") }
        return try accept(value, revision:expectedRevision, school:list.schoolId)
    }

    /// Initial sync is driven by the foreground session, not by what the user types.
    /// Once a newer version is known we must never submit using the older list.
    @discardableResult
    public func checkPublication(_ fields: [String], school: Int64? = nil, revision expected: UInt64? = nil) async throws -> UInt64? {
        if let school, school <= 0 { throw ToolIssue("请重新核对起草学校。") }
        let current = try policyRevision(expected)
        var terms = SchoolWordList.defaults
        if let revision = current {
            #if DEBUG && UNIPO_PERSONAL
            if TrialEnvironment.shared.offline {
                let value: SchoolWordList = try await request(path:"school/word-list",expectedRevision:revision)
                if let school, school != value.schoolId { throw ToolIssue("学校已变化，请重新打开编辑页。") }
                if schoolPolicy?.revision != revision || schoolPolicy?.school != value.schoolId {
                    schoolPolicy = SchoolPolicyState(revision:revision,school:value.schoolId)
                }
                _ = try accept(value,revision:revision,school:value.schoolId)
            }
            #endif
            if let policy = schoolPolicy, policy.revision == revision {
                if let school, policy.school != school { throw ToolIssue("学校已变化，请重新打开编辑页。") }
                if policy.requiredVersion > (policy.list?.version ?? 0) {
                    do {
                        _ = try await schoolWordList(school:policy.school,expectedRevision:revision)
                    } catch is CancellationError { throw CancellationError() }
                    catch { throw ToolIssue("学校词库有更新，连网同步后再发布。内容仍在本机。") }
                }
                guard try policyRevision(revision) == revision, let latest = schoolPolicy,
                      latest.school == policy.school, latest.revision == revision else { throw CancellationError() }
                terms = latest.list?.terms ?? terms
            }
        }
        if let word = SchoolWordList.match(in:fields,terms:terms) {
            throw ToolIssue("内容含有本校限制词「\(word)」，请修改后再发。")
        }
        return current
    }

    public func reportEvidence(caseID: Int64, mediaID: Int64, expectedRevision: UInt64) async throws -> Data {
        guard caseID > 0, mediaID > 0, try policyRevision(expectedRevision) == expectedRevision
        else { throw CancellationError() }
        let path = "admin/report-cases/\(caseID)/evidence/\(mediaID)"
        let data = try await protectedBytes(AppConfig.apiBaseURL.appendingPathComponent(path),
                                            limit:5*1024*1024, type:"image/jpeg", exactURL:true)
        guard try policyRevision(expectedRevision) == expectedRevision, data.starts(with:[0xff,0xd8,0xff])
        else { throw URLError(.cannotDecodeContentData) }
        return data
    }
}
