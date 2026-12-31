import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Circle covers carry the target circle as part of the authorization check.
/// They can never be converted to a general media ID by the feed or chat.
public struct CircleCover: Hashable, Sendable {
    public let circle: Int64
    public let media: Int64
    public static let limit = 5 * 1024 * 1024
    public static let aspect = 2.4

    public init?(_ path:String?,circle:Int64) {
        guard circle > 0, let path, path.utf8.count <= 96,
              path.range(of:#"^/api/(v1/)?media/[1-9][0-9]{0,18}/content\?circle=[1-9][0-9]{0,18}(&size=(360|720|1080))?\z"#,
                         options:.regularExpression) != nil,
              path.split(separator:"?").last?.split(separator:"&").first == Substring("circle=\(circle)"),
              let number = Int64(path.split(separator:"/").dropLast().last ?? ""), number > 0 else { return nil }
        self.circle = circle
        media = number
    }

    func requestURL(pixels:Int) throws -> URL {
        let base = AppConfig.apiBaseURL.appendingPathComponent("media/\(media)/content")
        guard MediaURL.sizes.contains(pixels), var parts = URLComponents(url:base,resolvingAgainstBaseURL:false) else {
            throw APIError.invalidURL
        }
        parts.queryItems = [URLQueryItem(name:"circle",value:String(circle)),URLQueryItem(name:"size",value:String(pixels))]
        guard let url = parts.url else { throw APIError.invalidURL }
        return url
    }

    public static func jpeg(_ data:Data) throws -> Data {
        guard data.count <= limit, data.count > 4, data.starts(with:[0xff,0xd8,0xff]) else {
            throw ToolIssue("封面需是 5 MB 以内的 JPEG 图片")
        }
        return data
    }

    public typealias Frame = BannerFrame
    public static func centerCrop(width:Double,height:Double) throws -> CGRect {
        try Frame(image:CGSize(width:width,height:height)).crop
    }

    public static func receipt(_ result:CampusCircle,requested:Int64?,clear:Bool) -> String? {
        if let requested, result.coverPhoto?.media != requested { return "圈子资料已保存，服务没有确认新封面。请稍后在圈子主页核对。" }
        if clear, result.cover?.isEmpty == false { return "圈子资料已保存，原封面仍在使用。请稍后再试。" }
        return nil
    }

    static func fields(original:CampusCircle?, media:Int64?,clear:Bool) throws -> [String:Any] {
        if let original, !original.mine || !original.joined || original.id <= 0 {
            throw ToolIssue("请由当前圈主修改兴趣圈资料")
        }
        if let media {
            guard !clear, media > 0 else { throw ToolIssue("请重新确认封面") }
            return ["coverMediaId":media]
        }
        if clear {
            guard original != nil else { throw ToolIssue("新圈子无需清除封面") }
            return ["clearCover":true]
        }
        return [:]
    }
}

public extension APIClient {
    func circleCover(_ cover:CircleCover,pixels:Int) async throws -> Data {
        let url = try cover.requestURL(pixels:pixels)
        let data = try await protectedBytes(url,limit:CircleCover.limit,type:"image/jpeg",exactURL:true)
        return try CircleCover.jpeg(data)
    }

    func uploadCircleCover(_ data:Data,expectedRevision:UInt64? = nil) async throws -> Int64 {
        let result = try await uploadImage(data:CircleCover.jpeg(data),filename:"circle.jpg",purpose:"circle_cover",
                                           expectedRevision:expectedRevision)
        guard result.id > 0 else { throw ToolIssue("封面未上传成功，请重试") }
        return result.id
    }
}
