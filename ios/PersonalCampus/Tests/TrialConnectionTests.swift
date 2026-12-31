import Foundation
import XCTest
@testable import UniPOCore

private final class SchoolProbeStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.path == "/api/v1/options/schools",
              request.httpMethod == "GET", request.httpBody == nil,
              request.value(forHTTPHeaderField:"Cookie") == nil,
              request.value(forHTTPHeaderField:"Authorization") == nil else {
            client?.urlProtocol(self,didFailWithError:URLError(.userAuthenticationRequired))
            return
        }
        var status = 200
        var responseURL = url
        var json = #"{"code":"OK","message":"ok","data":[{"id":5,"name":"测试大学"}]}"#
        switch url.host {
        case "connected.school.cn": break
        case "disconnected.school.cn":
            client?.urlProtocol(self,didFailWithError:URLError(.notConnectedToInternet))
            return
        case "unavailable.school.cn": status = 503
        case "moved.school.cn": responseURL = URL(string:"https://different.school.cn/api/v1/options/schools")!
        case "portal.school.cn": json = "<html>sign in</html>"
        case "empty.school.cn": json = #"{"code":"OK","message":"ok","data":[]}"#
        case "invalid.school.cn": json = #"{"code":"OK","message":"ok","data":[{"id":1,"name":" "}]}"#
        default:
            client?.urlProtocol(self,didFailWithError:URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url:responseURL,statusCode:status,httpVersion:"HTTP/1.1",
                                       headerFields:["Content-Type":"application/json"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class TrialConnectionTests: XCTestCase {
    private func media(_ id:Int64, query:String = "") throws -> URL {
        try XCTUnwrap(URL(string:TrialEnvironment.localURL.absoluteString + "/media/\(id)/content" + query))
    }

    func testCircleDiscoveryUsesJPEGWhileOrdinarySampleKeepsWebP() throws {
        let campus = TrialCampus(directory:nil)
        let visitor = try campus.activate(99)
        let groups:CommunityPage<CampusCircle> = try campus.perform(TrialRequest("circles"),token:visitor.token)
        XCTAssertFalse(groups.items.isEmpty)
        for group in groups.items {
            let cover = try XCTUnwrap(group.coverPhoto)
            let url = try media(cover.media,query:"?circle=\(cover.circle)&size=360")
            XCTAssertThrowsError(try campus.download(url,token:nil))
            XCTAssertEqual(try campus.download(media(cover.media),token:visitor.token).1,"image/webp")
            #if canImport(ImageIO)
            let (data,mime) = try campus.download(url,token:visitor.token)
            XCTAssertEqual(mime,"image/jpeg")
            XCTAssertEqual(try CircleCover.jpeg(data),data)
            #else
            XCTAssertThrowsError(try campus.download(url,token:visitor.token))
            #endif
        }
        for query in ["?circle=812","?circle=811&circle=812","?circle=811&size=42","?circle="] {
            XCTAssertThrowsError(try campus.download(media(501,query:query),token:visitor.token))
        }
        XCTAssertThrowsError(try TrialMedia.coverJPEG(Data("invalid".utf8),pixels:360))
    }

    func testUploadedCoverBoundToCurrentCircleSchoolOwnerAndSession() throws {
        let campus = TrialCampus(directory:nil)
        let owner = try campus.activate(6)
        #if canImport(ImageIO)
        let jpeg = try TrialMedia.coverJPEG(TrialMedia.scene("book").0,pixels:360)
        #else
        // No system image codec here. Exercise header validation and access only.
        let jpeg = Data([255,216,255,224,0,2,255,217])
        #endif
        let upload = TrialRequest("media","POST",[URLQueryItem(name:"purpose",value:"circle_cover")],["data":jpeg])
        let id = try campus.uploadPhoto(upload).localID()
        let url = try media(id,query:"?circle=811")
        let thumb = try media(id,query:"?circle=811&size=720")
        XCTAssertThrowsError(try campus.download(url,token:owner.token))
        let source:CampusCircle = try campus.perform(TrialRequest("circles/811"),token:owner.token)
        let edit = TrialRequest("circles/811","PUT",[],[
            "name":source.name,"category":source.category,"description":source.description,
            "announcement":source.announcement ?? "","uploadManagersOnly":source.uploadManagersOnly ?? false,
            "coverMediaId":id,"version":source.version
        ])
        let updated:CampusCircle = try campus.perform(edit,token:owner.token)
        XCTAssertEqual(updated.coverPhoto?.media,id)
        XCTAssertThrowsError(try campus.download(media(501,query:"?circle=811"),token:owner.token))
        XCTAssertThrowsError(try campus.download(media(id),token:owner.token))
        XCTAssertThrowsError(try campus.download(media(id,query:"?circle=812"),token:owner.token))
        XCTAssertEqual(try campus.download(thumb,token:owner.token).0,jpeg)
        let student = try campus.activate(99)
        XCTAssertThrowsError(try campus.download(url,token:owner.token))
        XCTAssertThrowsError(try campus.download(url,token:nil))
        XCTAssertEqual(try campus.download(url,token:student.token).0,jpeg)
        campus.state["blocks"] = [["from":6, "to":99]] as [TrialRow]
        XCTAssertThrowsError(try campus.download(thumb,token:student.token))
        campus.state["blocks"] = [TrialRow]()
        campus.change("people",id:99) { $0["schoolId"] = 2 }
        XCTAssertThrowsError(try campus.download(url,token:student.token))
        let returned = try campus.activate(6)
        XCTAssertThrowsError(try campus.download(url,token:owner.token))
        let transfer = TrialRequest("circles/811/owner/1","PUT")
        let moved:CampusCircle = try campus.perform(transfer,token:returned.token)
        XCTAssertNil(moved.coverPhoto)
        XCTAssertThrowsError(try campus.download(url,token:returned.token))
        let next = try campus.activate(1)
        XCTAssertThrowsError(try campus.download(thumb,token:next.token))
    }

    private func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SchoolProbeStub.self]
        config.httpAdditionalHeaders = ["Cookie":"local-fixture","Authorization":"test-only"]
        return config
    }
    func testServiceCheckIsReadOnlyAnonymousAndNeverSelectsItself() async throws {
        let old = TrialEnvironment.shared.url
        let test = try XCTUnwrap(TrialEnvironment.schoolURL("https://connected.school.cn"))
        let schools = try await TrialEnvironment.probe(test,configuration:configuration())
        XCTAssertEqual(schools.map(\.name),["测试大学"])
        XCTAssertEqual(TrialEnvironment.shared.url,old)
    }

    func testInvalidResponseRedirectOrOutageKeepsExistingCampus() async throws {
        let old = TrialEnvironment.shared.url
        for name in ["disconnected","moved","unavailable","empty","portal","invalid"] {
            let test = try XCTUnwrap(TrialEnvironment.schoolURL("https://\(name).school.cn"))
            do {
                _ = try await TrialEnvironment.probe(test,configuration:configuration())
                XCTFail("Unexpected successful connection to \(name)")
            } catch let failure as URLError {
                XCTAssertEqual(name,"disconnected")
                XCTAssertEqual(failure.code,.notConnectedToInternet)
            } catch { XCTAssertTrue(error is APIError) }
            XCTAssertEqual(TrialEnvironment.shared.url,old)
        }
    }
}
