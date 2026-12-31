import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The crop stays in orientation-corrected source pixels even when the device
/// rotates or the preview and export sizes differ.
public struct BannerFrame: Equatable, Sendable {
    public enum Format: Sendable {
        case profile, circle
        public var aspect: CGFloat { self == .profile ? 2 : 2.4 }
        fileprivate var units: CGSize {
            self == .profile ? CGSize(width:2,height:1) : CGSize(width:12,height:5)
        }
        fileprivate var maximumWidth: CGFloat { self == .profile ? 2048 : 1728 }
    }

    public let image: CGSize
    public let format: Format
    public private(set) var crop: CGRect
    public private(set) var zoom: CGFloat = 1
    private let initial: CGRect

    public init(image: CGSize, format: Format = .circle) throws {
        guard image.width.isFinite, image.height.isFinite, image.width >= format.aspect,
              image.height >= 1, image.width <= 4096, image.height <= 4096 else {
            throw ToolIssue("无法读取照片尺寸")
        }
        self.image = image
        self.format = format
        let width = min(image.width,image.height*format.aspect)
        let height = min(image.height,image.width/format.aspect)
        initial = CGRect(x:(image.width-width)/2,y:(image.height-height)/2,width:width,height:height)
        crop = initial
    }

    /// Exact integral multiples avoid a one-pixel stripe when exporting odd sizes.
    public func outputSize() throws -> CGSize {
        let unit = format.units
        let count = (min(format.maximumWidth,crop.width)/unit.width).rounded(.down)
        guard count > 0 else { throw ToolIssue("照片太小，请缩小取景或换一张清晰的原图") }
        return CGSize(width:count*unit.width,height:count*unit.height)
    }

    public func moved(by pan: CGSize = .zero, scale: CGFloat = 1) -> Self {
        guard pan.width.isFinite, pan.height.isFinite, scale.isFinite, scale > 0 else { return self }
        var result = self
        result.zoom = max(1,min(4,zoom*scale))
        let width = initial.width/result.zoom, height = initial.height/result.zoom
        let x = crop.midX - (pan.width+0.5)*width
        let y = crop.midY - (pan.height+0.5)*height
        result.crop = CGRect(x:max(0,min(image.width-width,x)),y:max(0,min(image.height-height,y)),
                             width:width,height:height)
        return result
    }

    public func drawRect(width: CGFloat) -> CGRect {
        let ratio = width/crop.width
        return CGRect(x:-crop.minX*ratio,y:-crop.minY*ratio,width:image.width*ratio,height:image.height*ratio)
    }
}

/// Cancelling a crop never modifies this value. Photo bytes and a confirmed
/// upload belong to the current edit only. A retry can reuse that upload.
public enum ProfileBackgroundEdit: Equatable, Sendable {
    case unchanged
    case useDefault
    case replacement(Data, uploaded: String? = nil)

    public var needsUpload: Data? {
        if case .replacement(let data,nil) = self { return data }
        return nil
    }

    public mutating func uploaded(_ result: UploadResponse) throws {
        guard let data = needsUpload, result.id > 0, Self.matchesUpload(result) else {
            throw ToolIssue("背景图片上传未确认，请重试")
        }
        self = .replacement(data,uploaded:result.url)
    }

    public func field() throws -> String? {
        switch self {
        case .unchanged: return nil
        case .useDefault: return ""
        case .replacement(_,let url):
            guard let url, !url.isEmpty else { throw ToolIssue("请先上传背景图片") }
            return url
        }
    }

    public func confirmed(by url: String?) -> Bool {
        switch self {
        case .unchanged: return true
        case .useDefault: return url?.isEmpty != false
        case .replacement(_,let upload):
            guard let upload, !upload.isEmpty else { return false }
            return url == upload
        }
    }

    private static func matchesUpload(_ result: UploadResponse) -> Bool {
        guard !result.url.isEmpty, result.url.utf8.count <= 500,
              let parts = URLComponents(string:result.url), parts.fragment == nil,
              parts.user == nil, parts.password == nil else { return false }
        if parts.scheme == nil {
            guard parts.host == nil, MediaURL.localID(parts.percentEncodedPath) == result.id else { return false }
            guard let query = parts.queryItems else { return true }
            return query.count == 1 && query[0].name == "v" && query[0].value?.isEmpty == false
        }
        // Public object storage returns a full URL with the uploaded object key.
        guard ["https","http"].contains(parts.scheme?.lowercased() ?? ""), parts.host?.isEmpty == false,
              let key = result.objectKey, key.hasPrefix("background/"), !key.contains(".."),
              parts.query == nil else { return false }
        return parts.path.hasSuffix("/" + key)
    }
}
