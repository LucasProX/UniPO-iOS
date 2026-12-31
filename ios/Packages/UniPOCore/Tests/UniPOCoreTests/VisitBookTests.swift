import XCTest
import Foundation
@testable import UniPOCore

final class VisitBookTests: XCTestCase {
    func testHistoryReturnsToTheSameAreaAfterAnOlderItemBecomesTheNewest() throws {
        var book = VisitBook()
        for id in 1...61 { book.apply(.open(try XCTUnwrap(CampusVisit(.post(Int64(id)))))) }
        let opened = book.rows[54]
        let visible = Set(book.rows[53...56].map(\.url))
        let anchor = book.readingAnchor(scope:.post,visible:visible,opening:opened.url)
        XCTAssertEqual(anchor,book.rows[53].url)
        XCTAssertEqual(book.readingAnchor(scope:.all,visible:[opened.url],opening:opened.url),anchor)
        XCTAssertNil(book.readingAnchor(scope:.market,visible:visible))
        XCTAssertEqual(book.readingAnchor(scope:.all,visible:[opened.url]),opened.url)
        book.apply(.open(opened))
        XCTAssertEqual(book.rows.first?.url,opened.url)
        XCTAssertEqual(book.rows[54].url,anchor)
    }

    func testOnlyCanonicalPostListingOrDiscussionCanBeRecorded() throws {
        for rejected in [CampusLink.post(0),.market(-2),.group(3),.channel(2),.tool("schedule"),.entry(2),.guide("arrival"),.resource(2,8)] {
            XCTAssertNil(CampusVisit(rejected))
        }
        XCTAssertEqual(CampusVisit(.post(2))?.scope,.post)
        XCTAssertEqual(CampusVisit(.market(2))?.scope,.market)
        XCTAssertEqual(CampusVisit(.discussion(3,2))?.scope,.topic)
        var book = VisitBook()
        for id in 1...201 { book.apply(.open(try XCTUnwrap(CampusVisit(.post(Int64(id)))))) }
        XCTAssertEqual(book.rows.count,200)
        XCTAssertEqual(book.rows.last?.link,.post(2))
        book.apply(.open(try XCTUnwrap(CampusVisit(.post(33)))))
        XCTAssertEqual(book.rows.first?.link,.post(33))
        XCTAssertEqual(book.rows.count,200)
    }

    @MainActor func testReopenPauseAndIndependentSchoolsAndAccounts() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notes = PrivateNotebook(folder:dir)
        defer { try? FileManager.default.removeItem(at:dir) }
        let local = PrivateNotebook.Space(owner:31,school:21)
        let a = try XCTUnwrap(CampusVisit(.post(2)))
        let b = try XCTUnwrap(CampusVisit(.market(2)))
        let c = try XCTUnwrap(CampusVisit(.discussion(3,7)))
        for row in [a,b,c,a] { try VisitBook.access(local,.open(row),in:notes) }
        let stored = try VisitBook.access(local,in:PrivateNotebook(folder:dir))
        XCTAssertEqual(stored.rows,[a,c,b])
        XCTAssertEqual(stored.items(in:.topic),[c])
        for other in [PrivateNotebook.Space(owner:31,school:24),.init(owner:32,school:21),
                      .init(owner:31,school:21,server:URL(string:"https://other.invalid")!)] {
            XCTAssertTrue(try VisitBook.access(other,in:notes).rows.isEmpty)
        }
        XCTAssertThrowsError(try VisitBook.access(.init(owner:0,school:21),.open(a),in:notes))
        try VisitBook.access(local,.pause(true),in:notes)
        try VisitBook.access(local,.clear(.market),in:notes)
        XCTAssertEqual(try VisitBook.access(local,.open(b),in:notes).rows,[a,c])
        XCTAssertEqual(try VisitBook.access(local,.forget(a.url),in:notes).rows,[c])
        XCTAssertTrue(try VisitBook.access(local,.clear(.all),in:notes).paused)
        try VisitBook.access(local,.pause(false),in:notes)
        XCTAssertTrue(try notes.ids(space:local,shelf:.visits).isEmpty)
    }

    func testPreviewMustStayBoundToTheExactAddressAndType() throws {
        let a = try XCTUnwrap(CampusVisit(.post(2)))
        let b = try XCTUnwrap(CampusVisit(.market(2)))
        let c = try XCTUnwrap(CampusVisit(.discussion(4,2)))
        let data = Data(#"{"items":[{"kind":"POST","title":"下午","url":"unipo://post/2"},{"kind":"MARKET","title":"课本","priceCents":650,"url":"unipo://market/2"},{"kind":"UNAVAILABLE","title":"不可见"}]}"#.utf8)
        let cards = try JSONDecoder().decode(VisitCards.self,from:data)
        let checked = try cards.checked([a,b,c])
        XCTAssertEqual(checked[b.url]?.priceCents,650)
        XCTAssertNil(checked[c.url])
        XCTAssertThrowsError(try cards.checked([b,a,c]))
        XCTAssertThrowsError(try cards.checked([a,b,a]))
        XCTAssertThrowsError(try cards.checked([a,b]))
    }
}
