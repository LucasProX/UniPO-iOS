import SwiftUI
import PhotosUI
import VisionKit
import AVFoundation
import UniformTypeIdentifiers
import UniPOCore
import UniPOUI

struct ToolPhotos: View {
    let kind: ToolKind
    @StateObject private var work = ToolWork()
    @State private var photos = [ToolPhoto]()
    @State private var picked = [PhotosPickerItem]()
    @State private var files = false
    @State private var camera = false
    @State private var format = ToolPhotoFormat.jpeg
    @State private var quality = 0.82
    @State private var limit = ""
    @State private var longEdge = "2048"
    @State private var crop = false
    @State private var cropWidth = "1080"
    @State private var cropHeight = "1080"
    @State private var width = 960
    @State private var spec = 0
    @State private var backdrop = ToolBackdrop.keep
    @State private var zoom = 1.0
    @State private var x = 0.5
    @State private var y = 0.5
    @State private var text: String?
    @State private var recognized: [String] = []
    private var photoSelection: [String] { photos.map { "\($0.id):\($0.turns)" } }
    @State private var showingText = false
    @State private var replacingText = false

    private let specs = ["一寸 295 × 413", "二寸 413 × 579", "小二寸 413 × 531", "小一寸 260 × 378", "方形 600 × 600"]
    private let sizes = [CGSize(width: 295, height: 413), CGSize(width: 413, height: 579),
                         CGSize(width: 413, height: 531), CGSize(width: 260, height: 378), CGSize(width: 600, height: 600)]
    private var maximum: Int { kind == .resize || kind == .portrait ? 1 : 20 }
    private var many: Bool { maximum > 1 }
    private var totalBytes: Int { photos.reduce(0) { $0 + $1.bytes.count } }
    private var cropSize: CGSize? {
        guard let width = Int(cropWidth), let height = Int(cropHeight),
              (1...4096).contains(width), (1...4096).contains(height),
              width * height <= 12_000_000, max(width, height) <= 12 * min(width, height) else { return nil }
        return CGSize(width: CGFloat(width), height: CGFloat(height))
    }

    var body: some View {
        UniEditor {
            if photos.isEmpty { ToolIntake(kind: kind) }
            Section {
                if photos.count < maximum {
                    if kind == .scan {
                        Button { scan() } label: { Label("拍照扫描", systemImage: "doc.viewfinder") }
                            .buttonStyle(ToolPrimaryStyle())
                    }
                    PhotosPicker(selection: $picked, maxSelectionCount: maximum - photos.count,
                                 selectionBehavior: .ordered, matching: .images) {
                        Label(photos.isEmpty ? "选择照片" : "继续添加照片", systemImage: "photo.on.rectangle")
                    }
                    Button { files = true } label: { Label("从文件导入", systemImage: "folder") }
                    if kind == .photosPDF {
                        Button { scan() } label: { Label("用相机扫描纸张", systemImage: "doc.viewfinder") }
                    }
                }
                if !photos.isEmpty { thumbnails }
            } header: { Text("原图 \(photos.count) / \(maximum)") }
            footer: { Text("单张最多 24 MB，总计 48 MB。仅处理静态首帧。\(many ? "点更多可旋转和调整顺序。" : "移除后可更换图片。")") }
            if photos.isEmpty {
                if text != nil {
                    Button("继续编辑识别结果") { showingText = true }
                }
            } else {
                settings
            }
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            let space = 48_000_000 - totalBytes
            work.run({
                var remaining = space
                var additions = [ToolPhoto]()
                for item in items {
                    try Task.checkCancellation()
                    guard let bytes = try await item.loadTransferable(type: Data.self), bytes.count <= remaining else {
                        throw ToolIssue("照片不可读或总大小超过 48 MB，请减少数量后重试")
                    }
                    additions.append(try ToolPhoto(bytes))
                    remaining -= bytes.count
                }
                return additions
            }) { photos += $0 }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.image], allowsMultipleSelection: many) { result in
            do {
                let urls = try result.get()
                guard urls.count <= maximum - photos.count else { throw ToolIssue("最多导入 \(maximum) 张") }
                let space = 48_000_000 - totalBytes
                work.run({
                    var remaining = space
                    return try urls.map { url in
                        try Task.checkCancellation()
                        let bytes = try Data.toolInput(url, maxBytes: min(remaining, 24_000_000))
                        remaining -= bytes.count
                        return try ToolPhoto(bytes)
                    }
                }) { photos += $0 }
            } catch { work.failed(error) }
        }
        .fullScreenCover(isPresented: $camera) {
            ToolScanner { result in
                camera = false
                do { try importScan(result.get()) }
                catch { work.failed(error) }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showingText) {
            NavigationStack {
                ToolText(initial: text ?? "", onEdit: { text = $0 })
                    .navigationTitle("校对识别结果").navigationBarTitleDisplayMode(.inline)
                    .toolbar { UniTopItem(placement: .topBarLeading) { UniBarButton(.back) { showingText = false } } }
            }
        }
        .toolFlow(work)
    }

    @ViewBuilder private var settings: some View {
        if kind == .portrait { portrait }
        if kind == .stitch {
            Section {
                UniCounter("拼接宽度", unit: "px", value: $width, in: 240...1920, step: 120)
            } footer: { Text("图片按上方顺序等宽拼接，最长 16,000 px，最多 1,200 万像素。") }
        }
        if kind == .resize {
            Section {
                UniChoiceBar("输出格式", selection: $format, values: ToolPhotoFormat.allCases) { $0.rawValue }
                Toggle("裁剪到指定尺寸", isOn: $crop)
                if crop {
                    HStack {
                        TextField("宽度", text: $cropWidth)
                        Text("×")
                        TextField("高度", text: $cropHeight)
                        Text("px")
                    }.keyboardType(.numberPad).textFieldStyle(UniInputStyle())
                    if let cropSize { framing(cropSize) }
                    else { Text("尺寸最大 4096 px，最多 1,200 万像素，长短边比例不超过 12。").foregroundStyle(UniColor.danger) }
                } else {
                    TextField("最长边（1–4096 px）", text: $longEdge).keyboardType(.numberPad)
                }
            } footer: { Text("默认等比缩小。指定尺寸时会放大或裁去边缘。PNG 可保留透明背景，其他格式用白色填充。") }
        }
        if format != .png {
            Section {
                LabeledContent("画质", value: "\(Int((quality * 100).rounded()))%")
                UniRangeControl(value: $quality, in: 0.15...1, step: 0.01).accessibilityLabel("画质")
                if kind != .scan && kind != .photosPDF {
                    TextField("目标上限 KB（可选）", text: $limit).keyboardType(.numberPad)
                }
            }
        }
        Section {
            if kind == .scan {
                if text != nil {
                    if recognized != photoSelection {
                        Text("图片或顺序已变化。上次校对的文字仍保留，需要重新识别才能更新。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("继续编辑上次校对的文字") { showingText = true }
                }
                Button {
                    if text == nil { recognize() } else { replacingText = true }
                } label: {
                    Label(text == nil ? "提取中英文文字" : "重新识别当前图片", systemImage: "text.viewfinder")
                }
                .uniConfirmationDialog("识别成功后将替换上次校对的文字。", isPresented: $replacingText,
                                    titleVisibility: .visible) {
                    Button("重新识别", role: .destructive) { recognize() }
                }
            }
            Button { generate() } label: {
                Label(kind == .scan || kind == .photosPDF ? "生成 PDF 并预览" : "生成图片并预览",
                      systemImage: "doc.badge.gearshape")
            }.buttonStyle(ToolPrimaryStyle())
        }
    }

    private var thumbnails: some View {
        ForEach(Array(photos.enumerated()), id: \.element.id) { index, item in
            HStack(spacing: 4) {
                Button {
                    work.generate {
                        let image = try item.image(limit: 1600)
                        guard let bytes = image.pngData() else { throw ToolIssue("未能预览，请更换照片") }
                        return ToolOutput(name: "预览图.png", data: bytes, caption: "第 \(index + 1) 张 · 预览尺寸")
                    }
                } label: {
                    Image(uiImage: item.thumb).resizable().scaledToFit()
                        .frame(width: 50, height: 50).rotationEffect(.degrees(Double(item.turns) * 90))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("放大查看第 \(index + 1) 张，\(item.bytes.toolSize)")
                VStack(alignment: .leading, spacing: 3) {
                    Text("第 \(index + 1) 张").uniFont(14, weight: .semibold)
                    Text(item.bytes.toolSize).uniFont(12).foregroundStyle(UniColor.secondary)
                }
                .padding(.leading, 6)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                UniMenu {
                    if many {
                        UniMenuOption("上移", systemImage: "arrow.up") {
                            guard !work.running else { return }
                            PhotoListEdit.earlier.apply(to: &photos, id: item.id)
                        }.disabled(index == 0)
                        UniMenuOption("下移", systemImage: "arrow.down") {
                            guard !work.running else { return }
                            PhotoListEdit.later.apply(to: &photos, id: item.id)
                        }.disabled(index + 1 == photos.count)
                    }
                    UniMenuOption("顺时针旋转", systemImage: "rotate.right") {
                        guard !work.running, let current = photos.firstIndex(where: { $0.id == item.id }) else { return }
                        photos[current].turns = (photos[current].turns + 1) % 4
                    }
                    UniMenuOption("移除", systemImage: "trash", role: .destructive) {
                        guard !work.running else { return }
                        PhotoListEdit.remove.apply(to: &photos, id: item.id)
                    }
                } label: {
                    UniBarGlyph(.more, size: 20).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("第 \(index + 1) 张图片操作")

            }
        }
    }

    private var portrait: some View {
        Section {
            UniSelectionField("尺寸（像素）", selection: $spec, values: Array(specs.indices), inline: true) { specs[$0] }
            UniChoiceBar("背景", selection: $backdrop, values: ToolBackdrop.allCases) { $0.rawValue }
            framing(sizes[spec])
        } footer: { Text("先调整构图，生成后检查头发边缘和背景。像素按常见 300 dpi 规格估算，请核对报名要求。") }
    }

    @ViewBuilder
    private func framing(_ target: CGSize) -> some View {
        if let photo = photos.first {
            let scale = min(220 / target.width, 260 / target.height)
            let frame = CGSize(width: (target.width * scale).rounded(), height: (target.height * scale).rounded())
            if let sample = try? ToolImaging.sheet(photo, backdrop: .keep, size: frame,
                                                   zoom: zoom, x: x, y: y, preview: true) {
                Image(uiImage: sample).resizable().scaledToFit().frame(width: frame.width)
                    .frame(maxWidth: .infinity).accessibilityLabel("构图预览")
            }
        }
        LabeledContent("放大") { UniRangeControl(value: $zoom, in: 1...3).accessibilityLabel("放大") }
        LabeledContent("左右") { UniRangeControl(value: $x).accessibilityLabel("左右位置") }
        LabeledContent("上下") { UniRangeControl(value: $y).accessibilityLabel("上下位置") }
    }

    private func scan() {
        guard VNDocumentCameraViewController.isSupported else {
            work.error = "当前设备不支持文档相机，请从相册或文件导入"
            return
        }
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { camera = true }
            else { work.error = "请在系统设置中允许相机，或直接导入已有照片" }
        }
    }

    private func importScan(_ scan: VNDocumentCameraScan) throws {
        let allowed = maximum - photos.count
        guard (1...max(1, allowed)).contains(scan.pageCount), allowed > 0 else {
            throw ToolIssue("本次最多再扫描 \(allowed) 页")
        }
        let budget = 48_000_000 - totalBytes
        let count = scan.pageCount
        work.run({
            var remaining = budget, pages = [ToolPhoto]()
            for index in 0..<count {
                try Task.checkCancellation()
                // Keep the camera's UIKit call on the main actor, and encode individual pages in the worker.
                let image = await MainActor.run { scan.imageOfPage(at: index) }
                let page = try autoreleasepool { () throws -> ToolPhoto in
                    guard let bytes = image.jpegData(compressionQuality: 0.92), bytes.count <= remaining else {
                        throw ToolIssue("扫描件过大，请分批扫描")
                    }
                    remaining -= bytes.count
                    return try ToolPhoto(bytes)
                }
                pages.append(page)
            }
            return pages
        }) { photos += $0 }
    }

    private func recognize() {
        let originals = photos, selection = photoSelection
        work.run({
            let lines = try originals.map { photo in
                try Task.checkCancellation()
                return try autoreleasepool { try ToolImaging.recognize(photo.image()) }
            }
            guard lines.contains(where: { !$0.isEmpty }) else { throw ToolIssue("没有识别到文字，请重新拍摄清晰的正面图") }
            let value = lines.joined(separator: "\n\n")
            guard value.utf16.count <= 150_000 else { throw ToolIssue("正文超过 15 万字符，请分批识别") }
            return value
        }) { text = $0; recognized = selection; showingText = true }
    }

    private func generate() {
        guard !photos.isEmpty else { return }
        let originals = photos, quality = self.quality, output = format
        let preset = sizes[spec], edge = Int(longEdge) ?? 0, width = self.width
        let rawLimit = self.limit.trimmingCharacters(in: .whitespaces)
        let limited = !rawLimit.isEmpty && format != .png
        let limit = limited ? Int(rawLimit) ?? -1 : 0
        let kind = self.kind, background = backdrop, zoom = self.zoom, x = self.x, y = self.y
        let exact = self.crop, frame = self.cropSize
        work.generate {
            guard !limited || (1...100_000).contains(limit) else { throw ToolIssue("目标体积请填写 1 至 100000 KB 或留空") }
            let result: UIImage
            switch kind {
            case .photosPDF, .scan: return try ToolImaging.photoPDF(originals, quality: quality)
            case .stitch: result = try ToolImaging.stitch(originals, width: width)
            case .portrait:
                result = try ToolImaging.sheet(originals[0], backdrop: background, size: preset, zoom: zoom, x: x, y: y)
            case .resize where exact:
                guard let frame else { throw ToolIssue("请调整裁剪尺寸") }
                result = try ToolImaging.sheet(originals[0], backdrop: .keep, size: frame, zoom: zoom, x: x, y: y, alpha: output == .png)
            default:
                guard (1...4096).contains(edge) else { throw ToolIssue("请填写 1 到 4096 之间的最长边像素") }
                let source = try originals[0].image(limit: edge)
                result = output == .png ? source : ToolImaging.render(source.size, opaque: true) { _ in source.draw(at: .zero) }
            }
            let bytes = try ToolImaging.encode(result, format: output, quality: quality, kilobytes: limit)
            return ToolOutput(name: "\(kind.info.name).\(output.rawValue.lowercased())", data: bytes,
                              caption: "\(Int(result.size.width)) × \(Int(result.size.height)) px")
        }
    }
}

private struct ToolScanner: UIViewControllerRepresentable {
    let finish: (Result<VNDocumentCameraScan, Error>) -> Void

    func makeCoordinator() -> Delegate { Delegate(self) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Delegate: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: ToolScanner
        init(_ parent: ToolScanner) { self.parent = parent }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.finish(.failure(CancellationError()))
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.finish(.failure(error))
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.finish(.success(scan))
        }
    }
}
