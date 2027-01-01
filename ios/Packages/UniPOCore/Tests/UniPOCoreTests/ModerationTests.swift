import XCTest
@testable import UniPOCore

final class ModerationTests: XCTestCase {
    func testLocalPolicyNormalizesBeforeMatchingButDoesNotJoinTitleAndBody() throws {
        let words = try SchoolWordList.validated(["　ＡＢｃ１２　","代考包过"])
        XCTAssertEqual(words, ["abc12","代考包过"])
        XCTAssertEqual(SchoolWordList.match(in:["招募ａBC１2"], terms:words), "abc12")
        XCTAssertNil(SchoolWordList.match(in:["代考","包过"],terms:words))
        XCTAssertEqual(SchoolWordList.match(in:["校园代考\u{200B}包过"],terms:words), "代考包过")
        XCTAssertEqual(SchoolWordList.match(in:["代开假实习证明"],terms:SchoolWordList.defaults), "代开假实习证明")
        XCTAssertNil(SchoolWordList.match(in:["实习证明如何领取", "网络安全教育"],terms:SchoolWordList.defaults))
        XCTAssertNil(SchoolWordList.match(in:["四六级报名", "校园跑打卡", "学生证补办"],terms:SchoolWordList.defaults))
        XCTAssertEqual(SchoolWordList.match(in:["警惕代刷校园跑"],terms:SchoolWordList.defaults), "代刷校园跑")
        XCTAssertThrowsError(try SchoolWordList.validated(["ＡB", "ab"]))
        XCTAssertThrowsError(try SchoolWordList.validated(["a\u{200B}b"]))
        for illegal in ["a\nb", "\t词", "词\n", "\u{2028}词", "词\u{2029}", "\u{E0001}词",
                        String(repeating:" ",count:128) + "词"] {
            XCTAssertThrowsError(try SchoolWordList.validated([illegal]))
        }
        XCTAssertEqual(try SchoolWordList.validated([String(repeating:" ",count:127) + "词"]), ["词"])
        XCTAssertThrowsError(try SchoolWordList.validated([String(repeating:"👋",count:17)]))
        XCTAssertThrowsError(try SchoolWordList.validated((0...500).map { String($0) }))
        XCTAssertEqual(try SchoolWordList.validated([]), [])
    }

    func testSeverityAndReviewLinkDoNotTurnCasesIntoPublicCards() throws {
        XCTAssertEqual(ReportSeverity.highest(["other"]),.gray)
        XCTAssertEqual(ReportSeverity.highest(["other","outsider"]),.blue)
        XCTAssertEqual(ReportSeverity.highest(["spam","fraud"]),.orange)
        XCTAssertEqual(ReportSeverity.highest(["privacy","fraud","spam","other"]),.red)
        var item = try kase(type:"POST", targetStatus:"published", categories:["privacy"])
        item.severity = "RED"
        XCTAssertEqual(item.reviewExcerpt,"来自历史版本的内容")
        XCTAssertNil(try kase(type:"POST",targetStatus:"published",categories:["filter:letter"]).reviewExcerpt)
        XCTAssertEqual(CaseAction.available(for:item), [.hideContent,.deleteContent,.noViolation,.handled])
        var deleted = try kase(type:"POST",targetStatus:"deleted",categories:["spam"])
        deleted.severity = "BLUE"
        XCTAssertNil(deleted.reviewExcerpt)
        XCTAssertEqual(CaseAction.available(for:deleted), [.noViolation,.handled])
        let link = try XCTUnwrap(CampusLink(url:URL(string:"unipo://report-case/7")!))
        XCTAssertEqual(link,.reportCase(7))
        XCTAssertNil(link.sharePath)
        XCTAssertNil(link.shareKind)
    }

    private func kase(type: String, targetStatus: String?, categories: [String]) throws -> ReportCase {
        let json: [String: Any] = [
            "id": 1, "targetType": type, "targetId": 2, "targetStatus": targetStatus as Any, "status": "PENDING",
            "reportCount": categories.count, "version": 0,
            "snapshot": "来自历史版本的内容",
            "categories": categories.map { ["category": $0, "label": $0, "count": 1] },
        ]
        let data = try JSONSerialization.data(withJSONObject: json.compactMapValues { $0 is NSNull ? nil : $0 })
        return try JSONDecoder().decode(ReportCase.self, from: data)
    }

    func testActionsDependOnTarget() throws {
        let pending = try kase(type: "POST", targetStatus: "pending", categories: ["filter:contact_lure"])
        XCTAssertEqual(CaseAction.available(for: pending), [.approveContent, .removeContent])
        XCTAssertNil(pending.reviewExcerpt)
        var updated = pending
        updated.severity = "ORANGE"
        XCTAssertEqual(CaseAction.available(for:updated), [.approveContent,.hideContent,.deleteContent])
        XCTAssertTrue(pending.isSystemOnly)
        XCTAssertEqual(pending.targetLabel, "待审核 PO")

        let user = try kase(type: "USER", targetStatus: "active", categories: ["spam"])
        XCTAssertEqual(CaseAction.available(for: user), [.noViolation, .handled])
        XCTAssertFalse(user.isSystemOnly)

        let comment = try kase(type: "COMMENT", targetStatus: "visible", categories: ["harassment"])
        XCTAssertEqual(CaseAction.removeContent.title(for: comment), "隐藏评论")
        XCTAssertEqual(comment.targetStatusLabel, "正常显示")
    }

    func testCapabilities() throws {
        let data = Data(#"{"platformRole":"USER","grants":[],"capabilities":[{"capability":"report.handle","scopes":["SCHOOL:1"]}]}"#.utf8)
        let caps = try JSONDecoder().decode(Capabilities.self, from: data)
        XCTAssertTrue(caps.canHandleReports)
        XCTAssertFalse(caps.has("activity.publish"))
    }
}
