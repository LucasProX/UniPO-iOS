import UIKit
import Vision
import ImageIO
import UniformTypeIdentifiers
import CoreImage
import PDFKit
import UniPOCore

struct ToolPhoto: Identifiable {
    let id = UUID()
    let bytes: Data
    let thumb: UIImage
    var turns = 0

    init(_ source: Data) throws {
        guard source.count <= 24_000_000 else { throw ToolIssue("单张图片请控制在 24 MB 内") }
        bytes = source
        thumb = try ToolImaging.decode(source, limit: 320)
    }

    func image(limit: Int = 2400, preview: Bool = false) throws -> UIImage {
        let image = preview ? thumb : try ToolImaging.decode(bytes, limit: limit)
        guard turns != 0 else { return image }
        let size = turns.isMultiple(of: 2) ? image.size : CGSize(width: image.size.height, height: image.size.width)
        return ToolImaging.render(size) { ctx in
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.rotate(by: CGFloat(turns) * .pi / 2)
            image.draw(at: CGPoint(x: -image.size.width / 2, y: -image.size.height / 2))
        }
    }
}

enum ToolPhotoFormat: String, CaseIterable {
    case jpeg = "JPG", png = "PNG", heic = "HEIC"
    var type: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        }
    }
}

enum ToolBackdrop: String, CaseIterable {
    case keep = "原背景", white = "白", blue = "蓝", red = "红"
    var color: CIColor {
        switch self {
        case .blue: return CIColor(red: 0.19, green: 0.54, blue: 0.87)
        case .red: return CIColor(red: 0.86, green: 0.12, blue: 0.14)
        default: return CIColor(red: 1, green: 1, blue: 1)
        }
    }
}

enum ToolImaging {
    static func decode(_ data: Data, limit: Int) throws -> UIImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: max(1, min(4096, limit)),
                                       kCGImageSourceShouldCacheImmediately: true]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source), UTType(type as String)?.conforms(to: .image) == true,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ToolIssue("图片无法读取，可尝试 JPG、PNG、HEIC 或 WebP 静态图片")
        }
        return UIImage(cgImage: image)
    }

    static func render(_ size: CGSize, opaque: Bool = false, draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            if opaque { UIColor.white.setFill(); renderer.fill(CGRect(origin: .zero, size: size)) }
            draw(renderer.cgContext)
        }
    }

    static func encode(_ image: UIImage, format: ToolPhotoFormat, quality: Double, kilobytes: Int) throws -> Data {
        guard let cg = image.cgImage else { throw ToolIssue("无法生成图片") }
        func export(_ quality: Double) throws -> Data {
            let result = NSMutableData()
            guard let target = CGImageDestinationCreateWithData(result as CFMutableData, format.type.identifier as CFString, 1, nil) else {
                throw ToolIssue("当前设备不支持该格式，请改用 JPG 或 PNG")
            }
            let props = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
            CGImageDestinationAddImage(target, cg, props)
            guard CGImageDestinationFinalize(target) else { throw ToolIssue("编码失败，请降低尺寸或更换格式") }
            return result as Data
        }
        let data = try export(quality)
        let limit = kilobytes * 1024
        guard limit > 0, data.count > limit else { return data }
        guard format != .png else { throw ToolIssue("PNG 是无损格式，建议缩小尺寸或改用 JPG") }
        var lower = 0.05, upper = quality
        var best = try export(lower)
        guard best.count <= limit else { throw ToolIssue("目标体积过小，请放宽限制或缩小尺寸") }
        for _ in 0..<7 {
            try Task.checkCancellation()
            let test = (lower + upper) / 2
            let next = try autoreleasepool { try export(test) }
            if next.count <= limit { lower = test; best = next } else { upper = test }
        }
        return best
    }

    static func sheet(_ photo: ToolPhoto, backdrop: ToolBackdrop, size: CGSize,
                      zoom: Double, x: Double, y: Double, preview: Bool = false, alpha: Bool = false) throws -> UIImage {
        let input = try photo.image(limit: max(2048, Int(max(size.width, size.height))), preview: preview)
        let image = backdrop == .keep ? input : try removeBackground(input, color: backdrop.color)
        let ratio = max(size.width / image.size.width, size.height / image.size.height) * CGFloat(zoom)
        let width = image.size.width * ratio, height = image.size.height * ratio
        return render(size, opaque: !alpha) { _ in
            image.draw(in: CGRect(x: (size.width - width) * CGFloat(x), y: (size.height - height) * CGFloat(y),
                                  width: width, height: height))
        }
    }

    private static func removeBackground(_ image: UIImage, color: CIColor) throws -> UIImage {
        guard let original = image.cgImage else { throw ToolIssue("图片读取失败") }
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let face = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: original, options: [:]).perform([face, request])
        guard face.results?.count == 1, let buffer = request.results?.first?.pixelBuffer else {
            throw ToolIssue("需要一张单人正面照片，请确保五官清晰，或选择保留原背景")
        }
        let input = CIImage(cgImage: original)
        let raw = CIImage(cvPixelBuffer: buffer)
        let mask = raw.transformed(by: CGAffineTransform(scaleX: input.extent.width / raw.extent.width,
                                                        y: input.extent.height / raw.extent.height))
        let background = CIImage(color: color).cropped(to: input.extent)
        let merged = input.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: background
        ])
        guard let result = CIContext().createCGImage(merged, from: input.extent) else {
            throw ToolIssue("人像分离失败，请更换照片")
        }
        return UIImage(cgImage: result)
    }

    static func stitch(_ photos: [ToolPhoto], width: Int) throws -> UIImage {
        guard photos.count >= 2 else { throw ToolIssue("拼接长图至少需要两张照片") }
        let heights = photos.map { photo -> CGFloat in
            let size = photo.thumb.size
            let ratio = photo.turns.isMultiple(of: 2) ? size.height / size.width : size.width / size.height
            return max(1, (CGFloat(width) * ratio).rounded())
        }
        let height = heights.reduce(0, +)
        guard height <= 16_000, height * CGFloat(width) <= 12_000_000 else {
            throw ToolIssue("长图过大，请降低拼接宽度或减少图片数量")
        }
        var failure: Error?
        let result = render(CGSize(width: CGFloat(width), height: height), opaque: true) { _ in
            var y: CGFloat = 0
            for (photo, h) in zip(photos, heights) {
                do {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        try photo.image(limit: min(3200, max(width, Int(h)))).draw(in:
                            CGRect(x: 0, y: y, width: CGFloat(width), height: h))
                    }
                } catch { failure = error; break }
                y += h
            }
        }
        if let failure { throw failure }
        return result
    }

    static func recognize(_ image: UIImage) throws -> String {
        guard let cg = image.cgImage else { throw ToolIssue("未能读取图像") }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
    }

    static func photoPDF(_ photos: [ToolPhoto], quality: Double) throws -> ToolOutput {
        let sheet = CGRect(x: 0, y: 0, width: 595, height: 842)
        var failure: Error?
        var byteCount = 0
        let data = UIGraphicsPDFRenderer(bounds: sheet).pdfData { page in
            for photo in photos {
                do {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        let image = try photo.image()
                        let opaque = render(image.size, opaque: true) { _ in image.draw(at: .zero) }
                        guard let bytes = opaque.jpegData(compressionQuality: quality), let decoded = UIImage(data: bytes) else {
                            throw ToolIssue("有一页无法处理，请移除该图片后重试")
                        }
                        byteCount += bytes.count
                        guard byteCount <= 60_000_000 else { throw ToolIssue("生成内容超过 60 MB，请降低质量或分批导出") }
                        let size = image.size.width > image.size.height ? CGSize(width: 842, height: 595) : sheet.size
                        page.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
                        let ratio = min((size.width - 40) / image.size.width, (size.height - 40) / image.size.height)
                        let w = image.size.width * ratio, h = image.size.height * ratio
                        decoded.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
                    }
                } catch { failure = error; break }
            }
        }
        if let failure { throw failure }
        guard PDFDocument(data: data)?.pageCount == photos.count else { throw ToolIssue("未能生成完整材料，请减少图片后重试") }
        return ToolOutput(name: "材料.pdf", data: data, caption: "A4 · \(photos.count) 页")
    }
}
