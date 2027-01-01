import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import UniPOCore

final class MediaURLTests: XCTestCase {
    func testPublicImagesExcludeScopedMediaLocalFilesAndCredentials() throws {
        for raw in ["file:///tmp/a.png","data:image/jpeg;base64,AAAA","https://user@example.com/a.jpg",
                    "https://api.dicebear.com/8.x/initials/svg?seed=person%40example.invalid",
                    "https://API.DICEBEAR.COM/8.x/initials/svg?%73eed=old",
                    "https://example.com/api/media/2/content?circle=3&size=360",
                    "https://example.com/api/v1/media/2/content?room=4",
                    "https://example.com/api/media/2/content?market=7","https://example.com/api/media/2/content?%63ircle=4"] {
            XCTAssertFalse(MediaURL.isPublicPhoto(try XCTUnwrap(URL(string:raw))))
        }
        for raw in ["https://example.com/api/media/2/content?v=poster.jpg&size=720",
                    "https://images.example.com/campus/poster.jpg?variant=wide"] {
            XCTAssertTrue(MediaURL.isPublicPhoto(try XCTUnwrap(URL(string:raw))))
        }
    }

    func testDecodeBudgetDistinguishesTallOriginalsAndSmallThumbnailCells() {
        let cell = MediaURL.sized(media,pixels:180)
        XCTAssertEqual(MediaURL.previewLongEdge(width:4000,height:4000,for:cell),720)
        XCTAssertEqual(MediaURL.previewLongEdge(width:4000,height:4000,for:media),3000)
        XCTAssertEqual(MediaURL.previewLongEdge(width:1000,height:9000,for:media),9000)
        XCTAssertEqual(MediaURL.previewLongEdge(width:100,height:100_000,for:media),16_384)
        XCTAssertEqual(MediaURL.previewLongEdge(width:230,height:70,for:cell),230)
        XCTAssertNil(MediaURL.previewLongEdge(width:-1,height:70,for:cell))
        XCTAssertNil(MediaURL.previewLongEdge(width:230,height:0,for:cell))
    }

    func testVersionedPrivateDTOsRebuildLocalIDWithoutCopyingTheURL() {
        let path = "/api/media/218/content?v=ca14062d-9635-441f-8f74-1e0e20bc6845.jpg"
        XCTAssertEqual(MediaURL.localID(path),218)
        XCTAssertEqual(MediaURL.localID(path + "&size=720"),218)
        XCTAssertNil(MediaURL.localID(path + "&circle=33"))
        XCTAssertNil(MediaURL.localID("//untrusted" + path))
        XCTAssertNil(MediaURL.localID(path + "#fragment"))
        XCTAssertNil(MediaURL.localID(path + "&size=360&size=720"))
        XCTAssertNil(MediaURL.localID("/api/media/218/content?v=/other.jpg"))
    }

    func testCirclePhotoCanOnlyBeRebuiltWithItsExactPositiveScope() throws {
        let source = "/api/media/218/content?circle=33"
        XCTAssertNil(MediaURL.localID(source))
        let cover = try XCTUnwrap(CircleCover(source,circle:33))
        XCTAssertEqual(cover.media,218)
        XCTAssertEqual(cover.circle,33)
        XCTAssertEqual(CircleCover("/api/v1/media/218/content?circle=33&size=720",circle:33),cover)
        XCTAssertNil(CircleCover(source,circle:34))
        XCTAssertNil(CircleCover(source,circle:0))
        for path in ["/api/media/218/content","/api/media/218/content?size=360","https://example.org" + source,
                     "/api/media/218/content?circle=033","/api/media/0/content?circle=33",
                     "/api/media/9223372036854775808/content?circle=33",source + "&room=8",
                     source + "&circle=33",source + "#file",source + "&size=900",source + "\n"] {
            XCTAssertNil(CircleCover(path,circle:33))
        }
        let url = try cover.requestURL(pixels:360)
        XCTAssertEqual(url.host,AppConfig.apiBaseURL.host)
        XCTAssertTrue(url.path.hasSuffix("/media/218/content"))
        XCTAssertEqual(url.query,"circle=33&size=360")
        XCTAssertThrowsError(try cover.requestURL(pixels:380))
    }

    func testCircleCoverCropCentersWideAndTallImagesAndRejectsInvalidData() throws {
        for (w,h) in [(2400.0,600.0),(540,1920),(1440,600),(1100,1100)] {
            let bounds = try CircleCover.centerCrop(width:w,height:h)
            XCTAssertEqual(Double(bounds.midX),w/2,accuracy:0.0001)
            XCTAssertEqual(Double(bounds.midY),h/2,accuracy:0.0001)
            XCTAssertEqual(Double(bounds.width/bounds.height),CircleCover.aspect,accuracy:0.0001)
            XCTAssertTrue(bounds.minX >= 0 && bounds.minY >= 0 && bounds.maxX <= w && bounds.maxY <= h)
        }
        XCTAssertThrowsError(try CircleCover.centerCrop(width:.infinity,height:50))
        XCTAssertThrowsError(try CircleCover.centerCrop(width:640,height:0))
        XCTAssertThrowsError(try CircleCover.jpeg(Data([0x89,0x50,0x4e,0x47,0x0d,0x0a])))
        let jpeg = Data([0xff,0xd8,0xff,0xe0,0x01,0xff,0xd9])
        XCTAssertEqual(try CircleCover.jpeg(jpeg),jpeg)
        XCTAssertThrowsError(try CircleCover.jpeg(jpeg + Data(count:CircleCover.limit)))
    }

    func testOnlyOwnerCanSetOrClearCircleImageAndOmissionPreservesExistingOne() throws {
        func circle(_ owner:Bool) throws -> CampusCircle {
            let raw:[String:Any] = ["id":12,"name":"音乐","category":"","description":"一起听歌",
                "owner":["id":9,"uid":"u9","nickname":"小夏"],"joined":true,"mine":owner,
                "canManage":true,"memberCount":2,"topicCount":1,"resourceCount":3,"version":4,
                "createdAt":"2026-12-07T09:00:00Z"]
            return try JSONDecoder().decode(CampusCircle.self,from:JSONSerialization.data(withJSONObject:raw))
        }
        var owner = try circle(true)
        XCTAssertNil(owner.coverPhoto)
        XCTAssertNotNil(CircleCover.receipt(owner,requested:77,clear:false))
        XCTAssertNil(CircleCover.receipt(owner,requested:nil,clear:true))
        owner.cover = "/api/media/77/content?circle=12"
        XCTAssertEqual(owner.coverPhoto?.media,77)
        XCTAssertNil(CircleCover.receipt(owner,requested:77,clear:false))
        XCTAssertNotNil(CircleCover.receipt(owner,requested:78,clear:false))
        XCTAssertNotNil(CircleCover.receipt(owner,requested:nil,clear:true))
        XCTAssertTrue(try CircleCover.fields(original:owner,media:nil,clear:false).isEmpty)
        XCTAssertEqual(try CircleCover.fields(original:owner,media:nil,clear:true)["clearCover"] as? Bool,true)
        XCTAssertEqual(try CircleCover.fields(original:nil,media:23,clear:false)["coverMediaId"] as? Int64,23)
        XCTAssertThrowsError(try CircleCover.fields(original:owner,media:23,clear:true))
        XCTAssertThrowsError(try CircleCover.fields(original:owner,media:-7,clear:false))
        XCTAssertThrowsError(try CircleCover.fields(original:nil,media:nil,clear:true))
        XCTAssertThrowsError(try CircleCover.fields(original:circle(false),media:23,clear:false))
    }

    func testCircleFramingClampsPanAndZoomAndRetainsTheSamePixelsAfterRotation() throws {
        let image = CGSize(width:1500,height:1000)
        let start = try CircleCover.Frame(image:image)
        XCTAssertEqual(start.crop,CGRect(x:0,y:187.5,width:1500,height:625))
        let center = start.moved(by:CGSize(width:0.25,height:-0.5),scale:2)
        XCTAssertEqual(center.crop,CGRect(x:187.5,y:500,width:750,height:312.5))
        let portrait = center.drawRect(width:300)
        let landscape = center.drawRect(width:600)
        XCTAssertEqual(landscape.minX,portrait.minX*2)
        XCTAssertEqual(landscape.minY,portrait.minY*2)
        XCTAssertEqual(landscape.width,portrait.width*2)
        XCTAssertEqual(landscape.height,portrait.height*2)
        let right = center.moved(by:CGSize(width:-40,height:-40),scale:7)
        XCTAssertEqual(right.zoom,4)
        XCTAssertEqual(right.crop.maxX,image.width)
        XCTAssertEqual(right.crop.maxY,image.height)
        let left = right.moved(by:CGSize(width:90,height:90),scale:0.01)
        XCTAssertEqual(left.zoom,1)
        XCTAssertEqual(left.crop.origin,.zero)
        XCTAssertEqual(start.moved(scale:.infinity),start)
        XCTAssertEqual(start.moved(by:CGSize(width:CGFloat.nan,height:0)),start)
    }

    private let media = URL(string: "http://192.0.2.10:18081/api/media/42/content?v=abc.jpg")!

    func testPicksTheSmallestSizeThatCoversTheCell() {
        XCTAssertEqual(MediaURL.sized(media, pixels: 156).query, "v=abc.jpg&size=360")
        XCTAssertEqual(MediaURL.sized(media, pixels: 540).query, "v=abc.jpg&size=720")
        XCTAssertEqual(MediaURL.sized(media, pixels: 1080).query, "v=abc.jpg&size=1080")
        XCTAssertEqual(MediaURL.sized(media, pixels: 1180).query, "v=abc.jpg&size=1080")
    }

    func testLargerThanTheBiggestSizeUsesTheOriginal() {
        XCTAssertEqual(MediaURL.sized(media, pixels: 1320), media)
        XCTAssertEqual(MediaURL.sized(media, pixels: 0), media)
    }

    func testOnlyRewritesOwnMediaAndReplacesAnExistingSize() {
        let direct = URL(string: "http://minio.local/bucket/post/1/a.jpg")!
        XCTAssertEqual(MediaURL.sized(direct, pixels: 300), direct)
        let other = URL(string: "https://example.com/api/media/abc/content")!
        XCTAssertEqual(MediaURL.sized(other, pixels: 300), other)
        let v1 = URL(string: "http://h/api/v1/media/7/content?size=1080&v=x")!
        XCTAssertEqual(MediaURL.sized(v1, pixels: 100).query, "v=x&size=360")
    }
}
