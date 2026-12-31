import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import UniPOCore

final class PortraitFrameTests: XCTestCase {
    func testUnitZoomRetainsLongAxisOnWideAndPortraitPhotos() {
        let move = CGSize(width:1000,height:-1000)
        XCTAssertEqual(PortraitFrame.clamp(move,image:.init(width:1600,height:900),side:360,zoom:1),
                       CGSize(width:140,height:0))
        XCTAssertEqual(PortraitFrame.clamp(move,image:.init(width:900,height:1600),side:360,zoom:1),
                       CGSize(width:0,height:-140))
        XCTAssertEqual(PortraitFrame.clamp(move,image:.init(width:90,height:90),side:360,zoom:1),.zero)
    }

    func testZoomAndInvalidGeometry() {
        let move = CGSize(width:-1000,height:1000)
        XCTAssertEqual(PortraitFrame.clamp(move,image:.init(width:1500,height:750),side:200,zoom:2.5),
                       CGSize(width:-400,height:150))
        XCTAssertEqual(PortraitFrame.clamp(move,image:.zero,side:200,zoom:2), .zero)
        XCTAssertEqual(PortraitFrame.clamp(move,image:.init(width:50,height:99),side:0,zoom:1), .zero)
    }
}
