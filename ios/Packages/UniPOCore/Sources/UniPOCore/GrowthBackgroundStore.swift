import Foundation
import Observation

/// The September rollover is shared by the onboarding default and the owner's
/// label. A profile without an enrollment year can still have a custom grade.
public enum CampusStudyYear {
    public static func start(at date:Date) -> Int {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = BulletinDraft.schoolZone
        return calendar.component(.year,from:date) - (calendar.component(.month,from:date) < 9 ? 1 : 0)
    }

    public static func ownerGrade(_ profile:UserProfile,at date:Date) -> String? {
        guard profile.showGrade != false else { return nil }
        let stored = profile.grade?.trimmingCharacters(in:.whitespacesAndNewlines)
        let stages = ["准大一","大一","大二","大三","大四","已毕业"]
        if let stored, !stored.isEmpty, !stages.contains(stored) { return stored }
        guard let entry = profile.entryYear, (1950...2200).contains(entry),
              profile.showGrade == true || stored?.isEmpty == false else { return nil }
        return stages[min(5,max(0,start(at:date)-entry+1))]
    }
}

/// 成长背景表单：学校 → 学院 → 专业逐级加载，入学年份决定服务端推算的当前阶段。
/// 选择上一级会清空下一级，迟到的旧级联响应不会覆盖新选择。
@Observable
@MainActor
public final class GrowthBackgroundStore {
    public struct Loaders {
        public var schools: () async throws -> [SchoolOption]
        public var colleges: (Int64) async throws -> [CollegeOption]
        public var majors: (Int64, Int64?) async throws -> [MajorOption]
        public var save: (Int64?, Int64?, Int64?, Int) async throws -> UserProfile

        public init(schools: @escaping () async throws -> [SchoolOption],
                    colleges: @escaping (Int64) async throws -> [CollegeOption],
                    majors: @escaping (Int64, Int64?) async throws -> [MajorOption],
                    save: @escaping (Int64?, Int64?, Int64?, Int) async throws -> UserProfile) {
            self.schools = schools
            self.colleges = colleges
            self.majors = majors
            self.save = save
        }

        public static let live = Loaders(
            schools: { try await APIClient.shared.schoolOptions() },
            colleges: { try await APIClient.shared.collegeOptions(schoolId: $0) },
            majors: { try await APIClient.shared.majorOptions(schoolId: $0, collegeId: $1) },
            save: { try await APIClient.shared.updateGrowthBackground(schoolId: $0, collegeId: $1, majorId: $2, entryYear: $3) }
        )
    }

    public private(set) var schools: [SchoolOption] = []
    public private(set) var colleges: [CollegeOption] = []
    public private(set) var majors: [MajorOption] = []
    public private(set) var schoolID: Int64?
    public private(set) var collegeID: Int64?
    public private(set) var majorID: Int64?
    public var entryYear: Int
    public private(set) var isLoading = false
    public private(set) var isSaving = false
    public private(set) var errorMessage: String?

    public let entryYears: [Int]
    private let loaders: Loaders
    private var cascade = 0

    public init(profile: UserProfile? = nil, today: Date = Date(), loaders: Loaders = .live) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = BulletinDraft.schoolZone
        let year = calendar.component(.year, from: today)
        entryYears = Array((year - 10)...(year + 1)).reversed()
        entryYear = profile?.entryYear ?? CampusStudyYear.start(at:today)
        schoolID = profile?.schoolId
        collegeID = profile?.collegeId
        majorID = profile?.majorId
        self.loaders = loaders
    }

    public var schoolName: String? { schools.first { $0.id == schoolID }?.name }
    public var collegeName: String? { colleges.first { $0.id == collegeID }?.name }
    public var majorName: String? { majors.first { $0.id == majorID }?.name }
    /// 原学校从可选列表暂时消失时，保留资料，不把它静默替换为第一所学校。
    public var selectionIssue: String? {
        guard !isLoading, errorMessage == nil else { return nil }
        if hasLoaded && schools.isEmpty { return "暂时没有可选学校，请稍后重试。" }
        if schoolID != nil && schoolName == nil && hasLoaded { return "原学校暂不可选。可以重试或手动选择学校。" }
        if collegeID != nil && collegeName == nil && hasLoaded { return "原学院暂不可选。请重选学院，或明确选择暂不填写。" }
        if majorID != nil && majorName == nil && hasLoaded { return "原专业暂不可选。请重选专业，或明确选择暂不填写。" }
        if !entryYears.contains(entryYear) { return "请重新核对入学年份。" }
        return nil
    }

    private var hasLoaded = false
    public var canSave: Bool {
        hasLoaded && !isLoading && !isSaving && schoolName != nil &&
        entryYears.contains(entryYear) && (collegeID == nil || collegeName != nil) &&
        (majorID == nil || majorName != nil)
    }

    /// 从学校到专业共用一个请求序号。任一旧回复都不能覆盖新选择或提前解除保存限制。
    private func beginLoading() -> Int {
        cascade += 1
        isLoading = true
        errorMessage = nil
        return cascade
    }

    private func endLoading(_ request: Int) {
        if request == cascade { isLoading = false }
    }

    public func load() async {
        guard !isSaving else { return }
        let request = beginLoading()
        defer { endLoading(request) }
        do {
            let result = try await loaders.schools()
            guard request == cascade else { return }
            schools = result
            hasLoaded = true
            if schoolID == nil { schoolID = schools.first?.id }
            colleges = []
            majors = []
            guard schoolName != nil else { return }
            await reloadChildren(request)
        } catch {
            guard request == cascade else { return }
            hasLoaded = false
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "学校列表加载失败，请重试"
        }
    }

    public func selectSchool(_ id: Int64) async {
        guard !isSaving, id != schoolID, schools.contains(where: { $0.id == id }) else { return }
        let request = beginLoading()
        defer { endLoading(request) }
        schoolID = id
        collegeID = nil
        majorID = nil
        colleges = []
        majors = []
        await reloadChildren(request)
    }

    public func selectCollege(_ id: Int64?) async {
        guard !isSaving, schoolName != nil, id != collegeID,
              id == nil || colleges.contains(where: { $0.id == id }) else { return }
        let request = beginLoading()
        defer { endLoading(request) }
        collegeID = id
        majorID = nil
        majors = []
        await reloadMajors(request)
    }

    public func selectMajor(_ id: Int64?) {
        guard !isSaving, !isLoading else { return }
        if let id {
            guard let major = majors.first(where: { $0.id == id }) else { return }
            if let college = major.collegeId {
                guard colleges.contains(where: { $0.id == college }) else { return }
                collegeID = college
                majors = majors.filter { $0.collegeId == college }
            }
        }
        majorID = id
    }

    /// 保存成功返回服务端资料；失败保留已选内容并给出可重试提示。
    public func save() async -> UserProfile? {
        guard canSave else { return nil }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            return try await loaders.save(schoolID, collegeID, majorID, entryYear)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "保存失败，请重试"
            return nil
        }
    }

    private func reloadChildren(_ request: Int) async {
        guard let schoolID else { return }
        do {
            let loaded = try await loaders.colleges(schoolID)
            guard request == cascade, schoolID == self.schoolID else { return }
            colleges = loaded.filter { $0.schoolId == schoolID }
            if collegeID != nil && collegeName == nil { return }
        } catch {
            guard request == cascade else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "学院列表加载失败，请重试"
            return
        }
        await reloadMajors(request)
    }

    private func reloadMajors(_ request: Int) async {
        guard let schoolID else { return }
        let collegeID = self.collegeID
        do {
            let loaded = try await loaders.majors(schoolID, collegeID)
            guard request == cascade, schoolID == self.schoolID, collegeID == self.collegeID else { return }
            majors = loaded.filter { $0.schoolId == schoolID && (collegeID == nil || $0.collegeId == collegeID) }
        } catch {
            guard request == cascade else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "专业列表加载失败，请重试"
        }
    }
}
