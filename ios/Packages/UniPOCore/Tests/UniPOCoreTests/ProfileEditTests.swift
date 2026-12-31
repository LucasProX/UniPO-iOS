import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import UniPOCore

final class ProfileEditTests: XCTestCase {
    private func profile() -> UserProfile {
        UserProfile(id: 1, publicUid: "u1", nickname: "同学", avatarUrl: nil, role: "USER", level: 1, levelTitle: nil,
                    xp: nil, bio: "原简介", college: nil, major: nil, grade: "大二", online: nil,
                    gender: "female", birthYear: 2006, zodiac: "白羊", mbti: nil,
                    showGender: false, showAge: nil, showGrade: true)
    }

    func testUnchangedEditSendsNothing() {
        let original = ProfileEdit(profile: profile())
        var edit = original
        edit.nickname = " 同学 "
        edit.bio = "原简介\n"
        XCTAssertTrue(edit.changes(from: original).isEmpty)
        XCTAssertFalse(original.showGender)
        XCTAssertTrue(original.showAge, "未设置的展示开关按默认展示处理")
    }

    func testOnlyChangedFieldsAreSent() {
        let original = ProfileEdit(profile: profile())
        var edit = original
        edit.nickname = "新名字"
        edit.zodiac = ""
        edit.mbti = "ENFP"
        edit.showGender = true
        let body = edit.changes(from: original)
        XCTAssertEqual(Set(body.keys), ["nickname", "zodiac", "mbti", "showGender"])
        XCTAssertEqual(body["zodiac"] as? String, "")
        XCTAssertEqual(body["showGender"] as? Bool, true)
    }

    func testValidation() {
        var edit = ProfileEdit(profile: profile())
        edit.nickname = "  "
        XCTAssertEqual(edit.validationMessage, "昵称不能为空")
        edit.nickname = String(repeating: "名", count: 41)
        XCTAssertNotNil(edit.validationMessage)
        edit.nickname = "名字"
        edit.bio = String(repeating: "字", count: 301)
        XCTAssertEqual(edit.validationMessage, "简介最多 300 个字")
        edit.bio = ""
        XCTAssertNil(edit.validationMessage)
    }

    func testBirthYearsStopTenYearsBeforeNow() {
        let now = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 10, day: 24))!
        let years = ProfileEdit.birthYears(now: now, calendar: Calendar(identifier: .gregorian))
        XCTAssertEqual(years.first, 2016)
        XCTAssertEqual(years.last, 1950)
    }

    func testProfileBannerKeepsExactAspectWithoutInflatingOddOrPortraitPhotos() throws {
        let portrait = try BannerFrame(image:CGSize(width:903,height:2147),format:.profile)
        XCTAssertEqual(portrait.crop,CGRect(x:0,y:847.75,width:903,height:451.5))
        XCTAssertEqual(try portrait.outputSize(),CGSize(width:902,height:451))
        let panoramic = try BannerFrame(image:CGSize(width:4000,height:1170),format:.profile)
        XCTAssertEqual(panoramic.crop,CGRect(x:830,y:0,width:2340,height:1170))
        XCTAssertEqual(try panoramic.outputSize(),CGSize(width:2048,height:1024))
        XCTAssertEqual(try BannerFrame(image:panoramic.image,format:.circle).outputSize(),CGSize(width:1728,height:720))
        XCTAssertThrowsError(try BannerFrame(image:CGSize(width:2,height:1),format:.profile).moved(scale:4).outputSize())
    }

    func testProfileBannerCropMatchesPreviewRotationAndFinalEncodingAtBothEdges() throws {
        let start = try BannerFrame(image:CGSize(width:1823,height:2160),format:.profile)
        for point in [-2.5,0.0,0.37,1.1] {
            let frame = start.moved(by:CGSize(width:point,height:-point),scale:3.2)
            XCTAssertEqual(frame.crop.width,frame.crop.height * 2,accuracy:0.00001)
            for width in [CGFloat(312),CGFloat(680),try frame.outputSize().width] {
                let rect = frame.drawRect(width:width)
                XCTAssertLessThanOrEqual(rect.minX,0)
                XCTAssertLessThanOrEqual(rect.minY,0)
                XCTAssertGreaterThanOrEqual(rect.maxX + 0.00001,width)
                XCTAssertGreaterThanOrEqual(rect.maxY + 0.00001,width/2)
                XCTAssertEqual(-rect.minX/rect.width,frame.crop.minX/frame.image.width,accuracy:0.00001)
                XCTAssertEqual(-rect.minY/rect.height,frame.crop.minY/frame.image.height,accuracy:0.00001)
            }
        }
    }

    func testBackgroundUnchangedDefaultReplacementRetryAndUndoCannotOverlap() throws {
        var draft = ProfileBackgroundEdit.unchanged
        XCTAssertNil(try draft.field())
        let bytes = Data([1,2])
        draft = .replacement(bytes)
        XCTAssertThrowsError(try draft.field())
        XCTAssertFalse(draft.confirmed(by:nil))
        let url = "/api/media/88/content?v=some-file.jpg"
        try draft.uploaded(UploadResponse(id:88,url:url,objectKey:nil,contentType:"image/jpeg",sizeBytes:2))
        XCTAssertNil(draft.needsUpload)
        XCTAssertEqual(try draft.field(),url)
        XCTAssertFalse(draft.confirmed(by:"/api/media/1/content"))
        XCTAssertTrue(draft.confirmed(by:url))
        draft = .useDefault
        XCTAssertNil(draft.needsUpload)
        XCTAssertEqual(try draft.field(),"")
        XCTAssertTrue(draft.confirmed(by:nil))
        XCTAssertTrue(draft.confirmed(by:""))
        XCTAssertFalse(draft.confirmed(by:url))
        draft = .unchanged
        XCTAssertNil(try draft.field())
        XCTAssertTrue(draft.confirmed(by:url))
    }

    func testBackgroundUploadSupportsPublicStorageButCannotUsePrivateMediaScopes() throws {
        let bytes = Data([3,4])
        var draft = ProfileBackgroundEdit.replacement(bytes)
        let objectKey = "background/1/photo.jpg"
        func result(_ url:String) -> UploadResponse {
            UploadResponse(id:99,url:url,objectKey:objectKey,contentType:"image/jpeg",sizeBytes:2)
        }
        for bad in ["/api/media/99/content?circle=45","/api/media/98/content?v=x.jpg","",
                    "/api/media/99/content?v=x.jpg&room=43","https://example.org/room/1/photo.jpg",
                    "//external.example.org/api/media/99/content"] {
            XCTAssertThrowsError(try draft.uploaded(result(bad)))
            XCTAssertEqual(draft.needsUpload,bytes)
        }
        let url = "https://assets.example.org/bucket/" + objectKey
        try draft.uploaded(result(url))
        XCTAssertTrue(draft.confirmed(by:url))
        XCTAssertEqual(try draft.field(),url)
    }
}
