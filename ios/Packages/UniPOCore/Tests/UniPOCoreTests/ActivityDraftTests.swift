import Foundation
import XCTest
@testable import UniPOCore

final class ActivityDraftTests: XCTestCase {
    private let server = URL(string:"https://one.invalid/api/v1")!
    private let other = URL(string:"https://two.invalid/api/v1")!
    private var space: PrivateNotebook.Space { .init(owner:21,school:4,server:server) }

    private func permission(_ level: String = "SCHOOL", publish: Bool = true,
                            college: Int64? = nil, rewards: Int = 0) -> ActivityOrganizerProfile {
        .init(canPublish:publish,level:level,allowedScopes:level == "COLLEGE" ? ["COLLEGE","MAJOR"] : ["SCHOOL","COLLEGE","MAJOR"],
              collegeId:college,collegeName:nil,majorId:nil,majorName:nil,maxRewardXp:rewards,maxRewardCoins:rewards)
    }

    private func team(_ id: Int64, school: Int64 = 4, expires: String = "2099-06-08T12:00:00+08:00",
                      powers: [String] = ["PUBLISH"], college: Int64? = nil) -> StudentDuty {
        .init(id:id,name:"摄影协会",role:college == nil ? "CLUB_LEAD" : "COLLEGE_UNION",
              scopeType:college == nil ? "SCHOOL" : "COLLEGE",scopeId:college ?? school,schoolId:school,
              position:"活动部",leader:false,powers:powers,expiresAt:expires,needsAcceptance:false)
    }

    private func access(_ place: PrivateNotebook.Space? = nil, _ duty: StudentDuty? = nil) throws -> ActivityDraft.Permit {
        try XCTUnwrap(ActivityDraft.Permit(space:place ?? space,team:duty,profile:permission()))
    }

    private func sample(_ permit: ActivityDraft.Permit, title: String = "夜跑", jpeg: Data? = nil,
                        media: ActivityDraft.Media? = nil) -> ActivityDraft {
        var input = CreateActivityInput(now:Date(timeIntervalSince1970:1_800_100_000))
        input.title = title
        input.location = "图书馆前"
        input.description = "第一行\n第二行"
        input.notice = "带水"
        input.organizerName = "个人发起"
        input.category = "SPORTS"
        input.requireApproval = true
        input.waitlistEnabled = false
        input.audienceScope = "MAJOR"
        input.audienceMajorId = 9
        input.audienceEntryYear = 2026
        return .init(permit:permit,input:input,limitCapacity:true,capacityText:"005",jpeg:jpeg,media:media)
    }

    func testPersonalTeamAndNewTermCannotSeeOneAnotherOrOtherServices() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = ActivityDraftStore(folder:root)
        let personal = try access(), first = try access(nil,team(41)), later = try access(nil,team(42))
        let fromElsewhere = [
            try access(.init(owner:22,school:4,server:server)),
            try access(.init(owner:21,school:5,server:server)),
            try access(.init(owner:21,school:4,server:other))
        ]
        let p = try await store.save(sample(personal),permit:personal,previous:nil)
        let t = try await store.save(sample(first,title:"社团活动"),permit:first,previous:nil)
        XCTAssertEqual(t.copy.input.organizerName,"")
        XCTAssertEqual(t.copy.input.teamId,41)
        let ids = try await store.candidates(space)
        XCTAssertEqual(ids,[0,41])
        for key in fromElsewhere + [later] {
            let value = try await store.read(key)
            XCTAssertNil(value)
            do { _ = try await store.save(p.copy,permit:key,previous:nil); XCTFail() }
            catch CocoaError.fileWriteNoPermission {}
            _ = try await store.save(sample(key),permit:key,previous:nil)
        }
        let current = try await store.read(personal), prior = try await store.read(first)
        XCTAssertEqual(current,p)
        XCTAssertEqual(prior,t)
        await store.erase(owner:21,server:server)
        let left = try await store.candidates(space)
        XCTAssertTrue(left.isEmpty)
        for index in [0,2] {
            let retained = try await store.read(fromElsewhere[index])
            XCTAssertNotNil(retained)
        }
        let sameUser = try await store.read(fromElsewhere[1])
        XCTAssertNil(sameUser)
    }

    @MainActor func testPublicationReceiptAndStaleDiscardCannotEraseAnotherWindowsChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = ActivityDraftStore(folder:root)
        let permit = try access()
        let first = try await ActivityDraftSession(permit:permit,store:store)
        let original = try await first.commit(sample(permit),whileValid:{ true })
        let version = try XCTUnwrap(original?.version)
        let other = try await ActivityDraftSession(permit:permit,expected:version,store:store)
        let next = try await other.commit(sample(permit,title:"下雨改期"),whileValid:{ true })
        let current = try XCTUnwrap(next?.version)
        XCTAssertNotEqual(version,current)
        let removed = try await store.published(permit,version:version)
        XCTAssertFalse(removed)
        do { _ = try await store.read(permit,expected:version); XCTFail() } catch CocoaError.fileWriteFileExists {}
        do { try await first.commit(nil,whileValid:{ true }); XCTFail() } catch CocoaError.fileWriteFileExists {}
        do { try await first.commit(sample(permit),whileValid:{ true }); XCTFail() } catch CocoaError.fileWriteFileExists {}
        do { try await other.commit(nil,whileValid:{ false }); XCTFail() } catch is CancellationError {}
        let kept = try await store.read(permit,expected:current)
        XCTAssertEqual(kept?.copy.input.title,"下雨改期")
        let ok = try await store.published(permit,version:current)
        XCTAssertTrue(ok)
        let empty = try await store.read(permit)
        XCTAssertNil(empty)
        do { try await other.commit(sample(permit),whileValid:{ true }); XCTFail() } catch CocoaError.fileWriteFileExists {}
    }

    @MainActor func testRelaunchRetainsDatesRawCapacityJPEGAndVersionedMediaWithoutAnotherUpload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = ActivityDraftStore(folder:root)
        let permit = try access()
        var image = Data([0xff,0xd8,0xff])
        image.append(Data(repeating:8,count:600_000))
        image.append(contentsOf:[0xff,0xd9])
        let media = try XCTUnwrap(ActivityDraft.Media(path:"/api/media/8321930123/content?v=1234-abcd.jpg",matching:8321930123))
        let local = try await store.save(sample(permit,jpeg:image),permit:permit,previous:nil)
        let first = ActivityCoverDraft(copy:local.copy)
        let source = try await first.resolve { bytes in XCTAssertEqual(bytes,image); return media.path }
        XCTAssertEqual(source,media.path)
        let saved = try await store.save(sample(permit,jpeg:image,media:media),permit:permit,previous:local.version)
        let fresh = ActivityDraftStore(folder:root)
        let snapshot = try await fresh.read(permit,expected:saved.version)
        XCTAssertEqual(snapshot,saved)
        let value = try XCTUnwrap(snapshot?.copy)
        XCTAssertEqual(value.capacityText,"005")
        XCTAssertEqual(value.input.organizerName,"个人发起")
        XCTAssertEqual(value.input.audienceMajorId,9)
        XCTAssertTrue(value.input.requireApproval)
        let restored = ActivityCoverDraft(copy:value)
        XCTAssertEqual(restored.jpeg,image)
        let path = try await restored.resolve { _ in XCTFail("不重复上传"); return "" }
        XCTAssertEqual(path,media.path)
        let remote = ActivityCoverDraft(copy:sample(permit,media:media))
        XCTAssertEqual(remote.displayedURL,media.path)
        let reuse = try await remote.resolve { _ in XCTFail(); return "" }
        XCTAssertEqual(reuse,media.path)
        remote.remove()
        let cleared = try await remote.resolve { _ in XCTFail(); return "" }
        XCTAssertNil(cleared)
        restored.replace(with:image)
        XCTAssertNil(restored.uploaded)
        try await fresh.discard(permit,version:saved.version)
        let none = try await fresh.read(permit)
        XCTAssertNil(none)
    }

    func testRevokedPowerWrongCollegeAndExpiredTermHideContent() async throws {
        XCTAssertNil(ActivityDraft.Permit(space:space,team:nil,profile:permission(publish:false)))
        XCTAssertNil(ActivityDraft.Permit(space:.init(owner:0,school:4),team:nil,profile:permission()))
        XCTAssertNil(ActivityDraft.Permit(space:.init(owner:1),team:nil,profile:permission()))
        for duty in [team(11,powers:["ROSTER"]),team(11,school:9),team(11,expires:"2022-01-15T07:00:00+08:00"),
                     team(11,expires:""),team(0),team(11,college:19)] {
            XCTAssertNil(ActivityDraft.Permit(space:space,team:duty,profile:permission()))
        }
        let college = team(11,college:19)
        XCTAssertNil(ActivityDraft.Permit(space:space,team:college,profile:permission("COLLEGE",college:15)))
        let permit = try XCTUnwrap(ActivityDraft.Permit(space:space,team:college,profile:permission("COLLEGE",college:19)))
        let expiry = try XCTUnwrap(ActivityTime.parse(college.expiresAt))
        XCTAssertFalse(permit.valid(at:expiry))
        XCTAssertFalse(permit.accepts(sample(permit),at:expiry))
        var input = CreateActivityInput()
        input.organizerName = "任意单位"
        input.rewardXp = 100
        let invalid = ActivityDraft(permit:permit,input:input,limitCapacity:false,capacityText:"",jpeg:nil,media:nil)
        XCTAssertFalse(permit.accepts(invalid))
        XCTAssertEqual(invalid.input.organizerName,"")
        XCTAssertEqual(invalid.input.rewardXp,0)
    }

    func testPersonalDraftKeepsTheOriginalScopeEvenForAnUnfinishedMajorSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = ActivityDraftStore(folder:root)
        func college(_ id: Int64) throws -> ActivityDraft.Permit {
            try XCTUnwrap(ActivityDraft.Permit(space:space,team:nil,profile:permission("COLLEGE",college:id)))
        }
        XCTAssertNil(ActivityDraft.Permit(space:space,team:nil,profile:permission("COLLEGE")))
        XCTAssertNil(ActivityDraft.Permit(space:space,team:nil,profile:permission("MAJOR")))
        let first = try college(15), second = try college(18)
        var input = CreateActivityInput()
        input.audienceScope = "MAJOR"
        input.title = "原学院迎新"
        let copy = ActivityDraft(permit:first,input:input,limitCapacity:false,capacityText:"",jpeg:nil,media:nil)
        let entry = try await store.save(copy,permit:first,previous:nil)
        XCTAssertFalse(second.accepts(copy))
        XCTAssertFalse(try access().accepts(copy))
        let hidden = try await store.read(second)
        XCTAssertNil(hidden)
        _ = try await store.save(sample(second),permit:second,previous:nil)
        let matching = try await store.read(first,expected:entry.version)
        XCTAssertEqual(matching?.copy.input.title,input.title)
        let ids = try await store.candidates(space)
        XCTAssertEqual(ids,[0])
    }

    func testRejectsForeignMediaMalformedBytesAndReplacedFiles() async throws {
        for path in ["https://other.invalid/api/media/20/content", "/api/media/20/content?token=1",
                     "/api/media/20/content?size=360", "/api/media/0/content", "/api/media/20/content?v=ok&other=1"] {
            XCTAssertNil(ActivityDraft.Media(path:path))
        }
        XCTAssertNil(ActivityDraft.Media(path:"/api/media/20/content",matching:19))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = ActivityDraftStore(folder:root)
        let personal = try access(), team = try access(nil,team(50))
        do { _ = try await store.save(sample(personal,jpeg:Data([1,2])),permit:personal,previous:nil); XCTFail() }
        catch CocoaError.fileWriteInvalidFileName {}
        _ = try await store.save(sample(personal),permit:personal,previous:nil)
        let from = await store.file(personal.slot), destination = await store.file(team.slot)
        try FileManager.default.copyItem(at:from,to:destination)
        do { _ = try await store.read(team); XCTFail() } catch CocoaError.fileReadCorruptFile {}
    }
}
