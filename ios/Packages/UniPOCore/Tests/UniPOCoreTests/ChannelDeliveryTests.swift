import Foundation
import XCTest
@testable import UniPOCore

final class ChannelDeliveryTests: XCTestCase {
    func testMessageAndNoticeOnlyAllowOpeningExistingScreens() throws {
        func route(_ input: String) -> CampusLink? {
            URL(string: input).flatMap(CampusLink.init(url:))
        }
        let notice = Data(#"{"id":11,"title":"有人回复","body":"讨论","category":"SYSTEM","type":"CIRCLE","read":false,"target":"unipo://circle/36/topic/18"}"#.utf8)
        var decoded = try JSONDecoder().decode(AppNotification.self, from: notice)
        XCTAssertEqual(decoded.destination, .discussion(36, 18))
        decoded.target = "unipo://market/4/meetings"
        XCTAssertEqual(decoded.destination, .meetings(4))
        decoded.target = "https://evil.invalid/example"
        XCTAssertNil(decoded.destination)
        for input in ["unipo://market/04/meetings", "unipo://market/1/meetings/accept", "unipo://market/4/meetings?confirm=1", "unipo://market/1/meetings/", "unipo://circle/5//topic/3", "unipo://market/1%20/meetings"] {
            XCTAssertNil(route(input), input)
        }
    }

    func testFileAndPhotosCanCoexistOnATopic() throws {
        let stamp = "2026-12-02T12:00:00+08:00"
        let owner: [String: Any] = ["id": 2, "uid": "xyz", "nickname": "青松"]
        let file: [String: Any] = ["id": 19, "circleId": 18, "author": owner, "title": "备考", "fileName": "路线.PDF",
            "contentType": "application/pdf", "sizeBytes": 59, "canDelete": false, "createdAt": stamp, "favorite": true]
        var base: [String: Any] = ["id": 24, "circleId": 18, "author": owner, "title": "自习", "content": "参考资料",
            "pinned": false, "replies": 5, "canDelete": false, "createdAt": stamp]
        func load() throws -> ChannelTopic {
            try JSONDecoder().decode(ChannelTopic.self, from: JSONSerialization.data(withJSONObject: base))
        }
        let legacy = try load()
        XCTAssertNil(legacy.photos)
        XCTAssertNil(legacy.file)
        XCTAssertNil(legacy.sectionId)
        base.merge(["sectionId": 72, "sectionName": "考试", "repliesLocked": true, "likeCount": 3,
                    "liked": true, "favorite": false, "file": file, "photos": [["id": 6, "url": "/api/v1/media/6"]]]) { _, b in b }
        let topic = try load()
        XCTAssertEqual(topic.file?.fileExtension, "pdf")
        XCTAssertEqual(topic.file?.favorite, true)
        XCTAssertEqual(topic.favorite, false)
        XCTAssertEqual(topic.photos?.first?.id, 6)
        XCTAssertEqual(topic.sectionId, 72)
        XCTAssertEqual(topic.repliesLocked, true)
        let section = try JSONDecoder().decode(ChannelSection.self, from: Data(#"{"id":72,"circleId":18,"name":"考试","description":"","announcementsOnly":true,"version":3}"#.utf8))
        XCTAssertEqual(topic.sectionName, section.name)
        XCTAssertTrue(section.announcementsOnly)
    }

    func testSearchKeyRespectsServerLengthAndCharacterBoundaries() {
        let long = String(repeating: "课", count: 59)
        XCTAssertEqual(CommunityText.searchKey(long + "🧑🏾‍🎓今日"), long)
        XCTAssertEqual(CommunityText.searchKey(long + "表长"), long + "表")
        XCTAssertEqual(CommunityText.searchKey("🏃‍♂️校运会"), "🏃‍♂️校运会")
    }

    @MainActor
    func testRevocationInvalidatesInFlightContent() async {
        let page = CommunityList<CampusPerson>()
        await page.reload { _ in
            page.clear()
            return try JSONDecoder().decode(CommunityPage<CampusPerson>.self,
                from: Data(#"{"items":[{"id":8,"uid":"ea","nickname":"私密成员"}],"hasMore":true,"nextCursor":"next","limit":1}"#.utf8))
        }
        XCTAssertFalse(page.fetched)
        XCTAssertFalse(page.loading)
        XCTAssertNil(page.cursor)
        XCTAssertTrue(page.rows.isEmpty)
    }
}
