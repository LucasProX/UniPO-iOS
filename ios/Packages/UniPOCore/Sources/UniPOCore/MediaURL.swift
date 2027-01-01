import Foundation

/// E04：给后端媒体地址挑缩小图档位。
///
/// 后端的 `size` 是「短边不超过多少像素」，客户端按格子的长边（点数 × 屏幕倍数）挑最近的一档，
/// 铺满也不会糊；比最大一档还大就用原图。只改写本服务的 `/api/media/{id}/content`，
/// 其他地址（对象存储直链、第三方图片）原样返回。
public enum MediaURL {
    public static let sizes = [360, 720, 1080]

    /// 允许略微放大：差一成以内肉眼看不出来，换来少下一档原图。
    static let tolerance = 1.1

    /// This pipeline is backed by a persistent URLCache and must never
    /// receive a scoped media URL, local file or URL with credentials.
    public static func isPublicPhoto(_ url: URL) -> Bool {
        guard let components = URLComponents(url:url,resolvingAgainstBaseURL:false),
              ["https","http"].contains(components.scheme?.lowercased() ?? ""),
              components.host?.isEmpty == false, components.user == nil, components.password == nil else { return false }
        #if !DEBUG
        guard components.scheme?.lowercased() == "https" else { return false }
        #endif
        // Legacy generated initials put the original nickname, sometimes the
        // entire login account, in the third-party URL even after a rename.
        if components.host?.lowercased() == "api.dicebear.com",
           components.queryItems?.contains(where: { $0.name.lowercased() == "seed" }) == true { return false }
        guard isServerMedia(url) else { return true }
        return (components.queryItems ?? []).allSatisfy { $0.name == "size" || $0.name == "v" }
    }

    /// The server can return the original file for a thumbnail request.
    /// Bound decoded pixels, not just compressed bytes. Retain extra length
    /// for tall posters, for which a square crop would lose small print.
    public static func previewLongEdge(width: Int, height: Int, for url: URL) -> Int? {
        guard width > 0, height > 0 else { return nil }
        let longest = max(width,height)
        var budget = 9_000_000.0
        if isServerMedia(url),
           let raw = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{ $0.name == "size" })?.value,
           let size = Int(raw), sizes.contains(size) {
            budget = Double(size * size) * 4
        }
        let factor = sqrt(budget / (Double(width) * Double(height)))
        return max(1,Int(min(16_384,Double(longest) * min(1,factor))))
    }

    public static func sized(_ url: URL, pixels: Double) -> URL {
        guard pixels > 0, isServerMedia(url),
              let size = sizes.first(where: { Double($0) * tolerance >= pixels }),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var items = (components.queryItems ?? []).filter { $0.name != "size" }
        items.append(URLQueryItem(name: "size", value: String(size)))
        components.queryItems = items
        return components.url ?? url
    }

    /// Private covers are fetched by ID from the configured API only, never by following the supplied address.
    public static func localID(_ path: String?) -> Int64? {
        // Market and scoped poll DTOs include a generated object version.
        // Never forward it, an origin, a circle identifier or any other query.
        guard let path, path.utf8.count <= 112,
              path.range(of: #"^/api/(v1/)?media/[1-9][0-9]{0,18}/content(?:\?size=(360|720|1080)|\?v=[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.jpg(?:&size=(360|720|1080))?)?\z"#,
                         options: .regularExpression) != nil else { return nil }
        return Int64(path.split(separator: "/").dropLast().last ?? "")
    }

    static func isServerMedia(_ url: URL) -> Bool {
        url.path.range(of: #"^/api(/v1)?/media/[0-9]+/content$"#, options: .regularExpression) != nil
    }
}
