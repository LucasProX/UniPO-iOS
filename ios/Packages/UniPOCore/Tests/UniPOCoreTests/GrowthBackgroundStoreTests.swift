import XCTest
@testable import UniPOCore

@MainActor
final class GrowthBackgroundStoreTests: XCTestCase {
    private func decode<T: Decodable>(_ value: Any) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: value))
    }

    private func profile() throws -> UserProfile {
        try decode(["id": 7, "publicUid": "u7", "nickname": "新生", "role": "USER", "level": 1,
                    "schoolId": 1, "entryYear": 2026])
    }

    private func loaders(saved: @escaping (Int64?, Int64?, Int64?, Int) -> Void = { _, _, _, _ in }) throws
        -> GrowthBackgroundStore.Loaders {
        let schools: [SchoolOption] = try decode([["id": 1, "name": "试点大学"], ["id": 2, "name": "第二大学"]])
        let colleges: [Int64: [CollegeOption]] = [
            1: try decode([["id": 10, "schoolId": 1, "name": "计算机学院"]]),
            2: try decode([["id": 20, "schoolId": 2, "name": "设计学院"]])
        ]
        let majors: [Int64: [MajorOption]] = [
            10: try decode([["id": 100, "schoolId": 1, "collegeId": 10, "name": "软件工程"]]),
            20: try decode([["id": 200, "schoolId": 2, "collegeId": 20, "name": "视觉传达"]])
        ]
        let profile = try profile()
        return .init(
            schools: { schools },
            colleges: { colleges[$0] ?? [] },
            majors: { school, college in college.flatMap { majors[$0] } ?? (school == 1 ? majors[10]! : majors[20]!) },
            save: { school, college, major, year in saved(school, college, major, year); return profile })
    }

    func testDefaultsToCurrentAcademicYearAndFirstSchool() async throws {
        let october = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 10, day: 23).date!
        let store = GrowthBackgroundStore(today: october, loaders: try loaders())
        XCTAssertEqual(store.entryYear, 2026)
        XCTAssertEqual(store.entryYears.first, 2027)
        await store.load()
        XCTAssertEqual(store.schoolID, 1)
        XCTAssertEqual(store.colleges.map(\.id), [10])
        XCTAssertEqual(store.majors.map(\.id), [100])

        let march = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2027, month: 3, day: 1).date!
        XCTAssertEqual(GrowthBackgroundStore(today: march, loaders: try loaders()).entryYear, 2026)
    }

    func testCampusAcademicYearChangesAtShanghaiMidnight() throws {
        let start = try XCTUnwrap(BulletinDraft.parse("2026-08-31T16:00:00Z"))
        let source = try loaders()
        XCTAssertEqual(GrowthBackgroundStore(today:start.addingTimeInterval(-1), loaders:source).entryYear,2025)
        XCTAssertEqual(GrowthBackgroundStore(today:start,loaders:source).entryYear,2026)
    }

    func testMyGradeRollsOverWithoutReplacingEnrollmentOrRevealingHiddenGrades() throws {
        let start = try XCTUnwrap(BulletinDraft.parse("2026-08-31T16:00:00Z"))
        func enrolled(_ year:Int,_ grade:String = "大一",shown:Bool = true) throws -> UserProfile {
            try decode(["id":7,"publicUid":"u7","nickname":"同学","role":"USER","level":1,
                        "schoolId":1,"entryYear":year,"grade":grade,"showGrade":shown])
        }
        XCTAssertEqual(try CampusStudyYear.ownerGrade(enrolled(2026),at:start.addingTimeInterval(-1)),"准大一")
        for (offset,grade) in ["大一","大二","大三","大四","已毕业"].enumerated() {
            let profile = try enrolled(2026-offset)
            XCTAssertEqual(CampusStudyYear.ownerGrade(profile,at:start),grade)
            XCTAssertEqual(GrowthBackgroundStore(profile:profile,today:start,loaders:try loaders()).entryYear,2026-offset)
        }
        XCTAssertNil(try CampusStudyYear.ownerGrade(enrolled(2025,shown:false),at:start))
        XCTAssertEqual(try CampusStudyYear.ownerGrade(enrolled(2025,"研二"),at:start),"研二")
    }

    func testMissingEnrollmentDoesNotShowARandomUndergraduateGrade() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-12-30T00:00:00Z"))
        func grade(_ stored:String) throws -> String? {
            let user:UserProfile = try decode(["id":7,"publicUid":"u7","nickname":"同学","role":"USER",
                "level":1,"schoolId":1,"grade":stored,"showGrade":true])
            return CampusStudyYear.ownerGrade(user,at:now)
        }
        for old in ["", "  ", "大一", "大二", "大四", "已毕业"] { XCTAssertNil(try grade(old)) }
        XCTAssertEqual(try grade(" 研二 "), "研二")
    }

    func testCollegeChangeClearsPriorMajorAndReloadsUnfilteredList() async throws {
        let store = GrowthBackgroundStore(loaders: try loaders())
        await store.load()
        store.selectMajor(100)
        await store.selectCollege(nil)
        XCTAssertNil(store.majorID)
        XCTAssertEqual(store.majors.map(\.id), [100])
        await store.selectCollege(10)
        XCTAssertNil(store.majorID)
        XCTAssertEqual(store.majors.map(\.name), ["软件工程"])
        XCTAssertTrue(store.canSave)
    }

    func testChangingSchoolClearsCollegeAndMajor() async throws {
        let store = GrowthBackgroundStore(loaders: try loaders())
        await store.load()
        await store.selectCollege(10)
        store.selectMajor(100)
        await store.selectSchool(2)
        XCTAssertNil(store.collegeID)
        XCTAssertNil(store.majorID)
        XCTAssertEqual(store.colleges.map(\.id), [20])
    }

    func testPickingMajorFillsItsCollegeAndSaveSendsSelection() async throws {
        var sent: (Int64?, Int64?, Int64?, Int)?
        let store = GrowthBackgroundStore(profile: try profile(), loaders: try loaders { sent = ($0, $1, $2, $3) })
        await store.load()
        store.selectMajor(100)
        XCTAssertEqual(store.collegeID, 10)
        store.entryYear = 2025
        let saved = await store.save()
        XCTAssertNotNil(saved)
        XCTAssertEqual(sent?.0, 1)
        XCTAssertEqual(sent?.1, 10)
        XCTAssertEqual(sent?.2, 100)
        XCTAssertEqual(sent?.3, 2025)
    }

    func testMissingSchoolNeverChoosesAnotherSchoolWithoutConsent() async throws {
        var sent = false
        var options = try loaders { _, _, _, _ in sent = true }
        let schools = try await options.schools()
        options.schools = { [schools[1]] }
        let store = GrowthBackgroundStore(profile: try profile(), loaders: options)
        XCTAssertFalse(store.canSave)
        await store.load()
        XCTAssertEqual(store.schoolID, 1)
        XCTAssertTrue(store.colleges.isEmpty)
        XCTAssertNotNil(store.selectionIssue)
        let result = await store.save()
        XCTAssertNil(result)
        XCTAssertFalse(sent)
        await store.selectSchool(99)
        XCTAssertEqual(store.schoolID, 1)
        await store.selectSchool(2)
        XCTAssertEqual(store.schoolName, "第二大学")
        XCTAssertTrue(store.canSave)
        XCTAssertNil(store.selectionIssue)
    }

    func testMissingMajorIsKeptUntilClearedOrRestored() async throws {
        let old: UserProfile = try decode(["id": 7, "publicUid": "u7", "nickname": "新生", "role": "USER",
                                           "level": 1, "schoolId": 1, "collegeId": 10, "majorId": 100, "entryYear": 2026])
        var source = try loaders()
        let list = source.majors
        var empty = true
        source.majors = { school, college in
            if empty { return [] }
            return try await list(school, college)
        }
        let store = GrowthBackgroundStore(profile: old, loaders: source)
        await store.load()
        XCTAssertEqual(store.majorID, 100)
        XCTAssertFalse(store.canSave)
        XCTAssertNotNil(store.selectionIssue)
        empty = false
        await store.load()
        XCTAssertEqual(store.majorName, "软件工程")
        XCTAssertTrue(store.canSave)
        empty = true
        await store.load()
        store.selectMajor(nil)
        XCTAssertNil(store.majorID)
        XCTAssertTrue(store.canSave)
    }

    func testOlderSchoolRequestDoesNotOverwriteNewerList() async throws {
        var source = try loaders()
        let schools = try await source.schools()
        var first: CheckedContinuation<[SchoolOption], Never>?
        var started = false
        source.schools = {
            if started { return [schools[1]] }
            started = true
            return await withCheckedContinuation { first = $0 }
        }
        let store = GrowthBackgroundStore(loaders: source)
        let slow = Task { await store.load() }
        while first == nil { await Task.yield() }
        XCTAssertFalse(store.canSave)
        await store.load()
        XCTAssertTrue(store.canSave)
        first?.resume(returning: [schools[0]])
        await slow.value
        XCTAssertEqual(store.schoolID, 2)
        XCTAssertEqual(store.schools.map(\.id), [2])
        XCTAssertEqual(store.colleges.map(\.id), [20])
        XCTAssertFalse(store.isLoading)
    }
}
