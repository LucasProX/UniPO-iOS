import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

public enum TrialMedia {
    static func sampleURL(_ key:String) -> URL? {
        guard valid(key) else { return nil }
        return TrialEnvironment.localURL.appendingPathComponent("sample").appendingPathComponent(key)
    }
    private static func valid(_ key:String) -> Bool {
        !key.isEmpty && key.utf8.count < 50 && key.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) }
    }
    // These IDs refer only to bundled fiction. Market item 802 keeps its
    // stable reference in messages; the book club uses a separate photograph.
    static func demoName(_ id: Int64) -> String? {
        let names = ["laptop", "book", "guitar", "basket", "sunset", "orange", "grey", "kitten", "food", "books"]
        guard (501...510).contains(id) else { return nil }
        return names[Int(id - 501)]
    }

    static func scene(_ key:String) throws -> (Data,String) {
        guard valid(key) else { throw URLError(.badURL) }
        let name = key == "bud" ? "paint" : key
        #if os(iOS)
        guard let url = Bundle.main.url(forResource:name,withExtension:"webp",subdirectory:"TrialScenes") else {
            throw URLError(.fileDoesNotExist)
        }
        #else
        let cwd = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let choices = ["ios/PersonalCampus/TrialScenes","PersonalCampus/TrialScenes","../../PersonalCampus/TrialScenes","../../TrialScenes","TrialScenes"]
        guard let url = choices.map({cwd.appendingPathComponent($0 + "/" + name + ".webp")})
            .first(where:{ FileManager.default.fileExists(atPath:$0.path) }) else { throw URLError(.fileDoesNotExist) }
        #endif
        return (try Data(contentsOf:url),"image/webp")
    }

    /// Only bundled, public sample scenes need conversion. Do not relabel a
    /// WebP as JPEG or relax the authenticated application's media validation.
    static func coverJPEG(_ webp:Data, pixels:Int?) throws -> Data {
        #if canImport(ImageIO)
        let options: [CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:pixels ?? 2160
        ]
        let buffer = NSMutableData()
        guard let source = CGImageSourceCreateWithData(webp as CFData,nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary),
              let export = CGImageDestinationCreateWithData(buffer as CFMutableData,"public.jpeg" as CFString,1,nil)
        else { throw URLError(.cannotDecodeContentData) }
        CGImageDestinationAddImage(export,picture,[kCGImageDestinationLossyCompressionQuality:0.88] as CFDictionary)
        guard CGImageDestinationFinalize(export) else { throw URLError(.cannotDecodeContentData) }
        return try CircleCover.jpeg(buffer as Data)
        #else
        throw URLError(.cannotDecodeContentData)
        #endif
    }
    public static func imageData(_ url: URL) throws -> Data {
        guard TrialEnvironment.shared.offline, MediaURL.isPublicPhoto(url) else { throw URLError(.badURL) }
        return try TrialCampus.shared.download(url,token:nil).0
    }
}

extension TrialCampus {
    func uploadPhoto(_ request:TrialRequest) throws -> TrialRow {
        let purpose = request.query["purpose"] ?? "post"
        guard request.method == "POST", let bytes = request.body["data"] as? Data,
              (8...12 * 1024 * 1024).contains(bytes.count),
              ["post","avatar","background","activity","market","room","campus","circle","circle_cover"].contains(purpose) else {
            throw deny("请选择 12 MB 以内的校园照片")
        }
        let mime: String
        if bytes.starts(with:[255,216,255]) { mime = "image/jpeg" }
        else if bytes.starts(with:[137,80,78,71,13,10,26,10]) { mime = "image/png" }
        else { throw deny("请选择 JPG 或 PNG 图片") }
        let id = nextID()
        if let directory {
            let folder = directory.appendingPathComponent("photos")
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let file = folder.appendingPathComponent(String(id))
            #if os(iOS)
            try bytes.write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            #else
            try bytes.write(to:file,options:.atomic)
            #endif
        } else { temporaryImages[id] = bytes }
        let item: TrialRow = ["id":id,"owner":who,"purpose":purpose,"url":"/api/media/\(id)/content",
                              "contentType":mime,"sizeBytes":bytes.count]
        state["photos"] = rows("photos") + [item]
        return item
    }

    /// Discovery exposes the cover before a student joins. Unlike a topic
    /// attachment, it must belong to this circle and its current owner.
    func trialCover(_ target:CircleCover, pixels:Int?) throws -> (Data,String) {
        guard let group = rows("trialCircles").first(where:{ $0.localID() == target.circle }),
              group.localID("coverMediaId") == target.media else { throw URLError(.fileDoesNotExist) }
        let owner = group.localID("ownerId")
        let school = person(who).localID("schoolId")
        guard school > 0, person(owner).localID("schoolId") == school, !blocked(owner) else {
            throw deny("兴趣圈暂不可见")
        }
        if let name = TrialMedia.demoName(target.media) {
            let scene = try TrialMedia.scene(name)
            return (try TrialMedia.coverJPEG(scene.0,pixels:pixels),"image/jpeg")
        }
        guard let item = rows("photos").first(where:{ $0.localID() == target.media }),
              item.localText("purpose") == "circle_cover", item.localID("owner") == owner,
              item.localText("contentType") == "image/jpeg" else { throw URLError(.fileDoesNotExist) }
        return (try CircleCover.jpeg(photoBytes(target.media)),"image/jpeg")
    }

    func photo(_ id:Int64, authenticated:Bool) throws -> (Data,String) {
        if let name = TrialMedia.demoName(id) {
            if (501...504).contains(id) {
                guard authenticated, trialMayViewPhoto(id,purpose:"market") else {
                    throw deny("这张商品照片已不可见")
                }
            }
            return try TrialMedia.scene(name)
        }
        guard let item = rows("photos").first(where:{$0.localID() == id}) else { throw URLError(.fileDoesNotExist) }
        let purpose = item.localText("purpose")
        guard purpose != "circle_cover" else { throw URLError(.fileDoesNotExist) }
        if !["post","avatar","background","activity"].contains(purpose) {
            guard authenticated, item.localID("owner") == who || trialMayViewPhoto(id,purpose:purpose) else {
                throw deny("切换身份后已无法查看这张图片")
            }
        }
        return (try photoBytes(id),item.localText("contentType"))
    }

    private func photoBytes(_ id:Int64) throws -> Data {
        if let directory {
            return try Data(contentsOf:directory.appendingPathComponent("photos").appendingPathComponent(String(id)))
        }
        guard let bytes = temporaryImages[id] else { throw URLError(.fileDoesNotExist) }
        return bytes
    }
}
