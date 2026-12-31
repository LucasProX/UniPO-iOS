import XCTest
@testable import UniPOCore

final class CircleSavesTests: XCTestCase {
    private func row(_ kind:String = "TOPIC", id:Int = 81, circle:Int = 27, file:String = "") throws -> CircleSave {
        let body:[String:Any] = ["id":id,"kind":kind,"circleId":circle,"circleName":"光影研究所",
            "title":"摄影手记","summary":"焦距与构图","savedAt":"2026-12-30T14:16:33.122005+08:00",
            "fileName":file,"sizeBytes":52]
        return try JSONDecoder().decode(CircleSave.self,from:JSONSerialization.data(withJSONObject:body))
    }

    func testEqualIdsCanOnlyOpenOrRemoveTheirOwnKind() throws {
        let topic=try row()
        let file=try row("FILE",file:"手记.md")
        XCTAssertEqual(topic.link,.discussion(27,81))
        XCTAssertEqual(file.link,.resource(27,81))
        XCTAssertEqual(topic.removalPath,"circles/27/topics/81/favorite")
        XCTAssertEqual(file.removalPath,"circles/27/resources/81/favorite")
        XCTAssertFalse(topic.belongs(to:.file))
        XCTAssertFalse(file.belongs(to:.discussion))
        XCTAssertTrue(file.belongs(to:.file))
    }

    func testInvalidTargetsRefuseMutation() throws {
        XCTAssertNil(try row(id:0).link)
        XCTAssertNil(try row(circle:-1).removalPath)
        XCTAssertFalse(try row("FILE").belongs(to:.file))
        XCTAssertThrowsError(try row("GROUP"))
    }
}
