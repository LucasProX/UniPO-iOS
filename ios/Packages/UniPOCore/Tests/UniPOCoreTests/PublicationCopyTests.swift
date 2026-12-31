import Foundation
import XCTest
@testable import UniPOCore

final class PublicationCopyTests: XCTestCase {
    private func item(_ extra:[String:Any]) throws -> CampusItem {
        var row:[String:Any] = [
            "id":47,"kind":"POLL","title":"周末去哪","category":"投票","body":CampusDraft.pollNote,
            "status":"REJECTED","points":0,"samples":0,"mine":true,"voted":false,"closed":false,
            "flagged":false,"reasons":[],"submittedAt":"2026-12-01T08:00:00+08:00"
        ]
        row.merge(extra) { _, new in new }
        return try JSONDecoder().decode(CampusItem.self,from:JSONSerialization.data(withJSONObject:row))
    }

    func testOnlyIndependentEntriesCanBeWithdrawnEvenWithLegacyFields() throws {
        for closed in [false,true] {
            for status in ["PENDING","LIVE"] {
                let basic:[String:Any] = ["kind":"ENTRY","category":"作品","parentId":1,"closed":closed,"status":status]
                func entry(_ values:[String:Any]) throws -> CampusItem {
                    try item(basic.merging(values) { _, new in new })
                }
                XCTAssertFalse(try entry(["bundledOption":true]).canWithdraw)
                XCTAssertFalse(try entry(["body":"","endsAt":"2026-12-07T11:00:00Z"]).canWithdraw)
                XCTAssertFalse(try entry(["body":""]).canWithdraw)
                XCTAssertTrue(try entry(["body":"单独参赛"]).canWithdraw)
                XCTAssertTrue(try entry(["body":"参赛","bundledOption":false]).canWithdraw)
                XCTAssertFalse(try entry(["body":"参赛","mine":false]).canWithdraw)
            }
        }
        let poll = try item(["status":"LIVE","voted":true,"choiceUnavailable":true])
        XCTAssertTrue(poll.canWithdraw)
        XCTAssertTrue(poll.choiceUnavailable == true && poll.voted)
        XCTAssertFalse(poll.canSortSubmissions)
        XCTAssertTrue(try item(["category":"摄影","status":"LIVE"]).canSortSubmissions)
        XCTAssertFalse(try item(["category":"摄影","status":"LIVE","closed":true]).canSortSubmissions)
    }

    func testResubmissionNeedsTheOwnerAndOnlyReusableImagesKeepTheirId() throws {
        let now = try XCTUnwrap(BulletinDraft.parse("2026-12-07T09:00:00Z"))
        let returned = try item(["options":["食堂","操场"],"imageId":919,"imageUrl":"ignored","endsAt":"2026-12-04T09:00:00Z"])
        let copy = try XCTUnwrap(PollCopy(resubmitting:returned,now:now))
        XCTAssertEqual(copy.form.imageId,919)
        XCTAssertEqual(copy.form.body,"")
        XCTAssertEqual(copy.choices,["食堂","操场"])
        XCTAssertEqual(copy.deadline,now.addingTimeInterval(7*86400))
        XCTAssertFalse(copy.needsPhoto)
        let legacy = try XCTUnwrap(PollCopy(resubmitting:item(["imageUrl":"unused","status":"WITHDRAWN"])))
        XCTAssertTrue(legacy.needsPhoto)
        XCTAssertNil(legacy.form.imageId)
        XCTAssertEqual(legacy.choices,["",""])
        XCTAssertNil(try PollCopy(resubmitting:item(["mine":false])))
        XCTAssertNil(try PollCopy(resubmitting:item(["status":"LIVE"])))
        XCTAssertNil(try PollCopy(resubmitting:item(["kind":"ENTRY"])))
    }

    @MainActor func testOpeningOrRemovingReturnedAProtectsOrdinaryBAndArtworkC() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let notes = PrivateNotebook(folder:directory)
        let space = PrivateNotebook.Space(owner:31,school:21)
        var ordinary = PollCopy(source:nil,form:CampusDraft(kind:.poll),deadline:Date(),choices:["a","b"],needsPhoto:true)
        ordinary.form.title = "普通 B"
        let b = try PublicationCopy.poll(ordinary).save(space,previous:nil,in:notes)
        ordinary.form.category = "摄影"
        let c = try PublicationCopy.poll(ordinary).save(space,previous:nil,in:notes)
        let a = try XCTUnwrap(PollCopy(resubmitting:item(["options":["甲","乙"]])))
        XCTAssertNil(try PublicationCopy.restore(.resubmission(47),space:space,requested:nil,in:notes))
        XCTAssertEqual(try PublicationCopy.list(space,in:notes).count,2)
        let record = try PublicationCopy.poll(a).save(space,previous:nil,in:notes)
        XCTAssertEqual(try PublicationCopy.restore(.resubmission(47),space:space,requested:record,in:notes)?.value,.poll(a))
        XCTAssertThrowsError(try PublicationCopy.restore(.poll,space:space,requested:record,in:notes))
        XCTAssertThrowsError(try PublicationCopy.poll(a).save(space,previous:b,in:notes))
        try notes.remove(record,space:space,shelf:.publications)
        XCTAssertEqual(try PublicationCopy.restore(.poll,space:space,requested:b,in:notes)?.value,b.value)
        XCTAssertEqual(try PublicationCopy.restore(.works,space:space,requested:c,in:notes)?.value,c.value)
    }

    @MainActor func testBulletinDraftCannotFollowAnAccountAcrossSchoolsOrEraseANewerCopy() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let notes = PrivateNotebook(folder:directory)
        let a = PrivateNotebook.Space(owner:2,school:71)
        let b = PrivateNotebook.Space(owner:2,school:72)
        var form = BulletinDraft(schoolId:71)
        XCTAssertFalse(form.hasContent)
        form.sourceUrl = "https://school.example/new"
        XCTAssertTrue(form.hasContent)
        XCTAssertEqual(form.body["expectedSchoolId"] as? Int64,71)
        XCTAssertNoThrow(try form.verify(school:71,original:nil))
        XCTAssertThrowsError(try form.verify(school:72,original:nil))
        let value = PublicationCopy.bulletin(form,school:"甲大学")
        let original = try value.save(a,previous:nil,in:notes)
        XCTAssertThrowsError(try value.save(b,previous:nil,in:notes))
        XCTAssertThrowsError(try PublicationCopy.bulletin(BulletinDraft(),school:"未知").save(a,previous:nil,in:notes))
        for space in [b,.init(owner:3,school:71),.init(owner:2,school:71,server:URL(string:"https://other.invalid")!)] {
            XCTAssertTrue(try PublicationCopy.list(space,in:notes).isEmpty)
        }
        let second = try PublicationCopy.bulletin(BulletinDraft(schoolId:72),school:"乙大学").save(b,previous:nil,in:notes)
        form.title = "已被另一个页面修改"
        let changed = try PublicationCopy.bulletin(form,school:"甲大学").save(a,previous:original,in:notes)
        XCTAssertThrowsError(try PublicationCopy.restore(.bulletin,space:a,requested:original,in:notes))
        XCTAssertThrowsError(try notes.remove(original,space:a,shelf:.publications))
        try notes.remove(second,space:b,shelf:.publications)
        XCTAssertEqual(try PublicationCopy.restore(.bulletin,space:a,requested:changed,in:notes)?.value.title,form.title)
    }

    func testPublisherDefaultsNeverSelectAStudentOrganization() throws {
        let student = BulletinPublisher(grantId:6,kind:"STUDENT",name:"学生会")
        let school = BulletinPublisher(grantId:7,kind:"AUTHORITY",name:"教务处")
        let editor = BulletinPublisher(grantId:8,kind:"EDITOR",name:"校园编辑组")
        XCTAssertEqual(try BulletinPublisher.signature(official:false,publishers:[student],selected:nil).label,"编辑整理")
        XCTAssertEqual(try BulletinPublisher.signature(official:false,publishers:[student,editor],selected:nil),editor)
        XCTAssertEqual(try BulletinPublisher.signature(official:false,publishers:[student],selected:6).label,"学生组织 · 学生会")
        XCTAssertEqual(try BulletinPublisher.signature(official:true,publishers:[school],selected:7).label,"校方发布 · 教务处")
        XCTAssertThrowsError(try BulletinPublisher.signature(official:false,publishers:[school],selected:7))
        XCTAssertThrowsError(try BulletinPublisher.signature(official:true,publishers:[student],selected:6))
        XCTAssertThrowsError(try BulletinPublisher.signature(official:false,publishers:[editor],selected:6))
    }
}
