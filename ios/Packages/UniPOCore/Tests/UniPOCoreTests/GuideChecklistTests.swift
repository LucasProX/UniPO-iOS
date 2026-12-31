import Foundation
import XCTest
@testable import UniPOCore

final class GuideChecklistTests:XCTestCase {
    private func resource<T:Decodable>(_ file:String) throws -> T {
        var url=URL(fileURLWithPath:#filePath)
        for _ in 0..<10 {
            url.deleteLastPathComponent()
            let source=url.appendingPathComponent("ios/UniPO/Resources/\(file).json")
            if FileManager.default.fileExists(atPath:source.path) {
                return try JSONDecoder().decode(T.self,from:Data(contentsOf:source))
            }
        }
        throw CocoaError(.fileNoSuchFile)
    }

    func testAllGuidesHaveThreeChecksAndDoNotGrantEligibility() throws {
        let map:PathwayMap = try resource("StudyGuides")
        let catalog:GuideChecklist = try resource("GuideChecks")
        XCTAssertEqual(map.topics.count,24)
        XCTAssertEqual(Set(map.topics.map(\.id)),Set(catalog.topics.keys))
        for topic in map.topics {
            let sheet=try XCTUnwrap(catalog.topics[topic.id])
            XCTAssertEqual(sheet.steps.count,3)
            XCTAssertEqual(Set(sheet.steps.map(\.label)).count,3)
            XCTAssertFalse(sheet.phrase.isEmpty)
            XCTAssertNil(sheet.proposedDraft(topic:topic.id,year:1,marks:[0,1,2]))
            XCTAssertNil(topic.rule)
        }
    }

    func testPublicTemplateNeverIncludesOptedInPrivateBackground() throws {
        let catalog:GuideChecklist = try resource("GuideChecks")
        let guide=try XCTUnwrap(catalog.topics["cet4"])
        let bg="2026级 计算机科学与技术"
        XCTAssertTrue(guide.question(checked:[0],classmates:false,background:bg).contains(bg))
        XCTAssertFalse(guide.question(checked:[0],classmates:true,background:bg).contains(bg))
        let draft=try XCTUnwrap(guide.proposedDraft(topic:"cet4",year:1,marks:[0]))
        XCTAssertTrue(draft.canPost)
        XCTAssertFalse(draft.content.contains(guide.steps[0].ask))
        XCTAssertTrue(draft.content.contains("1. "+guide.steps[1].ask))
        XCTAssertTrue(draft.content.contains("2. "+guide.steps[2].ask))
        XCTAssertTrue(guide.search(school:"青岚大学").hasPrefix("青岚大学 "))
    }

    func testDifferentMajorOrHalfYearCannotReuseCompletedList() throws {
        let map:PathwayMap = try resource("StudyGuides")
        let topic=try XCTUnwrap(map.topics.first)
        func context(_ date:String,_ major:Int64=3)->GuideProgress.Edition {
            .init(topic:topic,revision:1,college:2,major:major,entryYear:2026,now:BulletinDraft.parse(date)!)
        }
        let edition=context("2026-12-29T16:00:00Z")
        let progress=GuideProgress(edition:edition,checked:[-1,0,2,4])
        XCTAssertEqual(progress.marks(for:context("2027-01-31T15:59:00Z")),[0,2])
        XCTAssertEqual(progress.marks(for:context("2027-01-31T16:00:00Z")),[])
        XCTAssertEqual(progress.marks(for:context("2026-12-29T16:00:00Z",4)),[])
    }

    @MainActor func testPersonalMarksSupportClearAndRejectStaleUpdates() async throws {
        let base=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:base) }
        let notes=PrivateNotebook(folder:base)
        let space=PrivateNotebook.Space(owner:1,school:17)
        let other=PrivateNotebook.Space(owner:2,school:17)
        let map:PathwayMap = try resource("StudyGuides")
        let topic=try XCTUnwrap(map.topics.first)
        let edition=GuideProgress.Edition(topic:topic,revision:1,college:2,major:3,entryYear:2026,now:.now)
        let progress=GuideProgress(edition:edition,checked:[0,1])
        let initial=try XCTUnwrap(progress.save(in:space,notes:notes,previous:nil))
        XCTAssertNil(try GuideProgress.row(for:topic.id,in:other,notes:notes))
        XCTAssertThrowsError(try progress.save(in:space,notes:notes,previous:nil))
        let updated=try XCTUnwrap(progress.save(in:space,notes:notes,previous:initial))
        XCTAssertThrowsError(try progress.save(in:space,notes:notes,previous:initial))
        let clear=GuideProgress(edition:edition,checked:[])
        XCTAssertNil(try clear.save(in:space,notes:notes,previous:updated))
        XCTAssertNil(try GuideProgress.row(for:topic.id,in:space,notes:notes))
    }
}
