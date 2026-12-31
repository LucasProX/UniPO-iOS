import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import UniPOCore

final class PhotoViewportTests: XCTestCase {
    private let portrait = CGSize(width:400,height:800)
    private let wide = CGSize(width:1200,height:600)
    private let middle = CGPoint(x:200,y:400)

    func testShortEdgesStayCenteredAndInfiniteDragsCannotLoseTheImage() {
        let original = PhotoViewport()
        let zoom = original.scaled(by:2,at:middle,image:wide,in:portrait)
        let left = zoom.moved(by:CGSize(width:9000,height:9000),image:wide,in:portrait)
        XCTAssertEqual(left.offset,CGSize(width:200,height:0))
        let right = left.moved(by:CGSize(width:-9000,height:-9000),image:wide,in:portrait)
        XCTAssertEqual(right.offset,CGSize(width:-200,height:0))
        XCTAssertEqual(right.scaled(by:0.25,at:middle,image:wide,in:portrait),original)
        XCTAssertEqual(right.moved(by:CGSize(width:CGFloat.infinity,height:2),image:wide,in:portrait),right)
        XCTAssertEqual(right.scaled(by:.nan,at:middle,image:wide,in:portrait),right)
        XCTAssertEqual(right.fitted(image:.zero,in:portrait),original)
    }

    func testPinchPreservesThePointUnderTheFingersAndRepeatedTapResets() {
        let point = CGPoint(x:125,y:270)
        let zoom = PhotoViewport().scaled(by:2,at:point,image:portrait,in:portrait)
        XCTAssertEqual(zoom.offset,CGSize(width:75,height:130))
        let next = zoom.scaled(by:1.5,at:point,image:portrait,in:portrait)
        XCTAssertEqual(next.offset,CGSize(width:150,height:260))
        XCTAssertEqual(next.toggled(at:point,image:portrait,in:portrait),PhotoViewport())
    }

    func testLongNoticeCanFitTheWidthAndRotationRechecksBothEdges() {
        let notice = CGSize(width:500,height:6000)
        let zoom = PhotoViewport().toggled(at:CGPoint(x:40,y:0),image:notice,in:portrait)
        XCTAssertEqual(zoom.zoom,6,accuracy:0.001)
        XCTAssertEqual(zoom.offset.width,0,accuracy:0.001)
        XCTAssertEqual(zoom.offset.height,2000,accuracy:0.001)
        let landscape = zoom.fitted(image:notice,in:CGSize(width:800,height:400))
        XCTAssertEqual(landscape.offset.height,1000,accuracy:0.001)
        let giant = zoom.scaled(by:120,at:middle,image:CGSize(width:200,height:16000),in:portrait)
        XCTAssertEqual(giant.zoom,12)
    }
}
