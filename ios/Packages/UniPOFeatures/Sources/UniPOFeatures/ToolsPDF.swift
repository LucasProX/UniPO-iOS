import SwiftUI
import PDFKit
import UniPOCore
import UniPOUI
import UniformTypeIdentifiers

struct ToolPDFSource: Identifiable {
    let id = UUID()
    let data: Data
    let name: String
    let pages: Int

    init(url: URL) throws {
        let content = try Data.toolInput(url)
        let doc = try Self.document(content)
        guard (1...80).contains(doc.pageCount) else { throw ToolIssue("请使用 1 至 80 页的 PDF") }
        data = content
        pages = doc.pageCount
        name = url.lastPathComponent
    }

    static func document(_ data: Data) throws -> PDFDocument {
        guard let doc = PDFDocument(data: data) else { throw ToolIssue("文件损坏或不是 PDF") }
        guard !doc.isLocked, !doc.isEncrypted else { throw ToolIssue("不支持加密或受保护的 PDF，请导入可编辑的副本") }
        return doc
    }

    static func image(_ page: PDFPage, limit: CGFloat) throws -> UIImage {
        let box = page.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0, box.width <= 20_000, box.height <= 20_000,
              min(box.width, box.height) >= max(box.width, box.height) / 100 else {
            throw ToolIssue("此页尺寸异常，请检查原文件")
        }
        let landscape = !page.rotation.isMultiple(of: 180)
        let w = landscape ? box.height : box.width
        let h = landscape ? box.width : box.height
        let factor = limit / max(w, h)
        let size = CGSize(width: (w * factor).rounded(), height: (h * factor).rounded())
        guard let ref = page.pageRef else { throw ToolIssue("页面无法渲染") }
        return ToolImaging.render(size, opaque: true) { context in
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            context.concatenate(ref.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                         rotate: Int32(page.rotation - Int(ref.rotationAngle)), preserveAspectRatio: true))
            context.drawPDFPage(ref)
        }
    }
}

enum PDFOperation: String, CaseIterable {
    case organize = "保留原排版", compress = "压缩为图像 PDF", pictures = "转 JPG", text = "提取文字或转 Word"
}

struct ToolPDFJob {
    let sources: [ToolPDFSource]
    let operation: PDFOperation
    let range: String
    let rotation: Int
    let resolution: CGFloat
    let quality: Double
    let ink: [Int: [[CGPoint]]]

    func run() throws -> ToolOutput {
        let docs = try sources.map { try ToolPDFSource.document($0.data) }
        let total = docs.reduce(0) { $0 + $1.pageCount }
        let indices = try ToolPages.order(range, count: total)
        let ordered = PDFDocument()
        var archive = ToolArchive()
        var compressedBytes = 0
        var firstPicture: Data?
        for (position, index) in indices.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                var remaining = index - 1
                guard let owner = docs.first(where: { doc in
                    if remaining < doc.pageCount { return true }
                    remaining -= doc.pageCount
                    return false
                }), let page = owner.page(at: remaining)?.copy() as? PDFPage else { throw ToolIssue("第 \(index) 页读取失败") }
                page.rotation = (page.rotation + rotation) % 360
                let strokes = ink[index] ?? []
                if operation == .organize, strokes.isEmpty {
                    ordered.insert(page, at: ordered.pageCount)
                    return
                }
                let image = try ToolPDFSource.image(page, limit: resolution)
                let raster = strokes.isEmpty ? image : ToolImaging.render(image.size, opaque: true) { ctx in
                    image.draw(at: .zero)
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)
                    ctx.setStrokeColor(UIColor.black.cgColor)
                    ctx.setLineWidth(max(1, image.size.width * 0.0035))
                    for stroke in strokes where stroke.count > 1 {
                        ctx.beginPath()
                        ctx.addLines(between: stroke.map { CGPoint(x: $0.x * image.size.width, y: $0.y * image.size.height) })
                        ctx.strokePath()
                    }
                }
                guard let jpeg = raster.jpegData(compressionQuality: quality) else { throw ToolIssue("第 \(index) 页转换失败") }
                compressedBytes += jpeg.count
                guard compressedBytes <= 60_000_000 else { throw ToolIssue("生成内容超出 60 MB，请减少页数或降低分辨率") }
                if operation == .pictures {
                    if firstPicture == nil { firstPicture = jpeg }
                    try archive.append(name: String(format: "page-%03d.jpg", position + 1), content: jpeg)
                } else {
                    let factor = max(page.bounds(for: .cropBox).width, page.bounds(for: .cropBox).height) /
                        max(image.size.width, image.size.height)
                    let rect = CGRect(x: 0, y: 0, width: image.size.width * factor, height: image.size.height * factor)
                    guard let picture = UIImage(data: jpeg) else { throw ToolIssue("第 \(index) 页无法生成图片") }
                    let one = UIGraphicsPDFRenderer(bounds: rect).pdfData { context in
                        context.beginPage()
                        picture.draw(in: rect)
                    }
                    guard let produced = PDFDocument(data: one), let output = produced.page(at: 0) else {
                        throw ToolIssue("第 \(index) 页写入失败")
                    }
                    ordered.insert(output, at: ordered.pageCount)
                }
            }
        }
        if operation == .pictures {
            if indices.count == 1, let image = firstPicture {
                return ToolOutput(name: "材料.jpg", data: image, caption: "第 \(indices[0]) 页")
            }
            return ToolOutput(name: "逐页图片.zip", data: archive.finish(), caption: "\(indices.count) 张 JPG · 首张预览", previewImage: firstPicture)
        }
        try Task.checkCancellation()
        guard let bytes = ordered.dataRepresentation(), !bytes.isEmpty,
              PDFDocument(data: bytes)?.pageCount == indices.count else { throw ToolIssue("无法生成完整 PDF，请换用其他材料") }
        let oldSize = sources.reduce(0) { $0 + $1.data.count }
        let before = ByteCountFormatter.string(fromByteCount: Int64(oldSize), countStyle: .file)
        let message = operation == .compress ? " · 原文件 \(before)" + (bytes.count >= oldSize ? " · 建议调低质量" : "") : ""
        return ToolOutput(name: ink.isEmpty ? "整理材料.pdf" : "手写签字副本.pdf", data: bytes,
                          caption: "\(indices.count) 页\(message)")
    }

    static func extractAll(_ source: ToolPDFSource) throws -> String {
        try ToolPDFJob(sources: [source], operation: .text, range: "", rotation: 0,
                       resolution: 2000, quality: 1, ink: [:]).extract()
    }

    func extract() throws -> String {
        let docs = try sources.map { try ToolPDFSource.document($0.data) }
        let pages = docs.flatMap { doc in (0..<doc.pageCount).map { doc.page(at: $0) } }
        let selected = try ToolPages.order(range, count: pages.count)
        var value = ""
        for index in selected {
            try Task.checkCancellation()
            let line: String = try autoreleasepool {
                guard let page = pages[index - 1] else { throw ToolIssue("第 \(index) 页无法读取") }
                let content = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !content.isEmpty { return content }
                return try ToolImaging.recognize(ToolPDFSource.image(page, limit: 2000))
            }
            if !value.isEmpty { value += "\n\n" }
            value += line
            guard value.utf16.count <= 150_000 else { throw ToolIssue("正文超过 15 万字符，请用 PDF 整理工具分段提取") }
        }
        guard !value.isEmpty else { throw ToolIssue("未识别出文字，请导入清晰的 PDF") }
        return value
    }
}

struct ToolPDF: View {
    @Environment(\.dismiss) private var dismiss
    let signing: Bool
    @StateObject private var work = ToolWork()
    @State private var files = false
    @State private var sources = [ToolPDFSource]()
    @State private var range = ""
    @State private var rotation = 0
    @State private var operation = PDFOperation.organize
    @State private var quality = 0.65
    @State private var resolution: CGFloat = 1440
    @State private var page = 1
    @State private var ink = [Int: [[CGPoint]]]()
    @State private var text: String?
    @State private var extractedSelection: String?
    private var textSelection: String { sources.map { $0.id.uuidString }.joined(separator:"/") + ":" + range }
    @State private var editing = false
    @State private var replacingText = false
    @State private var removingSignedSource = false
    @State private var closingSignedSource = false

    private var count: Int { sources.reduce(0) { $0 + $1.pages } }
    private var total: Int { sources.reduce(0) { $0 + $1.data.count } }

    var body: some View {
        UniEditor {
            if sources.isEmpty { ToolIntake(kind: signing ? .sign : .pdf) }
            materials
            if signing, let source = sources.first {
                signingArea(source)
            } else if !sources.isEmpty {
                options
            }
            if !sources.isEmpty {
                if operation == .text, text != nil {
                    if extractedSelection != textSelection {
                        Text("文件、顺序或页码已变化。上次校对的文字仍保留，需要重新提取才能更新。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("继续编辑上次校对的文字") { editing = true }
                    Button("按当前页码重新提取") { replacingText = true }
                        .uniConfirmationDialog("重新提取成功后将替换上次校对的文字。", isPresented: $replacingText,
                                            titleVisibility: .visible) {
                            Button("重新提取", role: .destructive) { run() }
                        }
                } else {
                    Button(signing ? "预览签字副本" : operation == .text ? "提取并校对" : "生成并预览") { run() }
                        .buttonStyle(ToolPrimaryStyle())
                        .disabled(signing && ink.isEmpty)
                }
            } else if text != nil {
                Button("继续编辑上次校对的文字") { editing = true }
            }
        }
        .uniBackProtected(signing && !ink.isEmpty)
        .interactiveDismissDisabled(signing && !ink.isEmpty)
        .toolbar {
            if signing && !ink.isEmpty {
                UniTopItem(placement: .topBarLeading) {
                    Button { closingSignedSource = true } label: {
                        UniBarGlyph(.back).frame(width: 44, height: 44, alignment: .leading)
                    }
                    .accessibilityLabel("返回")
                    .uniConfirmationDialog("结束本次签名？", isPresented: $closingSignedSource, titleVisibility: .visible) {
                        Button("结束签名", role: .destructive) { dismiss() }
                    } message: {
                        Text("尚未另存的笔迹不会保留。原件和已经保存的副本不受影响。")
                    }
                }
            }
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.pdf], allowsMultipleSelection: !signing) { result in
            do {
                let urls = try result.get()
                let pages = count, size = total
                work.run({
                    var totalPages = pages, totalBytes = size
                    return try urls.map { url in
                        try Task.checkCancellation()
                        let input = try ToolPDFSource(url: url)
                        totalPages += input.pages
                        totalBytes += input.data.count
                        guard totalPages <= 80, totalBytes <= 48_000_000 else { throw ToolIssue("最多 80 页，材料总计不能超过 48 MB") }
                        return input
                    }
                }) { sources += $0; range = "" }
            } catch { work.failed(error) }
        }
        .fullScreenCover(isPresented: $editing) {
            NavigationStack {
                ToolText(initial: text ?? "", onEdit: { text = $0 }).navigationTitle("校对文字并导出")
                    .toolbar { UniTopItem(placement: .topBarLeading) { UniBarButton(.back) { editing = false } } }
            }
        }
        .toolFlow(work)
    }

    private var materials: some View {
        Section {
            if sources.isEmpty {
                Button { files = true } label: {
                    Label(signing ? "选择待签名 PDF" : "选择 PDF", systemImage: "folder")
                }.buttonStyle(ToolPrimaryStyle())
            } else if !signing {
                Button { files = true } label: { Label("继续添加 PDF", systemImage: "plus.circle") }
            }
            ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
                VStack(alignment: .leading, spacing: 5) {
                    Text(source.name).uniFont(15, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("\(source.pages) 页 · \(source.data.toolSize)")
                            .uniFont(13).foregroundStyle(UniColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if index > 0 {
                            Button { sources.swapAt(index, index - 1); range = "" } label: {
                                Image(systemName: "arrow.up").frame(width: 44, height: 44)
                            }.accessibilityLabel("上移文件")
                        }
                        Button {
                            if signing && !ink.isEmpty { removingSignedSource = true }
                            else { remove(source) }
                        } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }
                        .foregroundStyle(UniColor.danger).accessibilityLabel("移除文件")
                        .uniConfirmationDialog("移除这份文件并清除本次笔迹？", isPresented: $removingSignedSource,
                                            titleVisibility: .visible) {
                            Button("移除文件", role: .destructive) { remove(source) }
                        } message: { Text("原件和已另存的文件不受影响。") }
                    }
                    .buttonStyle(.borderless)
                }
            }
        } footer: {
            if sources.isEmpty {
                Text(signing
                     ? "选择一份未加密的 PDF，最多 80 页、32 MB。手写笔迹是图形标注，不能验证签署人身份。"
                     : "单份最多 32 MB，全部最多 48 MB、80 页。支持未加密的 PDF。")
            }
        }
    }

    private func remove(_ source: ToolPDFSource) {
        sources.removeAll { $0.id == source.id }
        range = ""
        page = 1
        ink = [:]
    }

    private func signingArea(_ source: ToolPDFSource) -> some View {
        // An editor always owns the page visible when it opened, even if the parent re-renders.
        let selected = page
        return Section {
            if count > 1 {
                UniCounter("页码", unit: "/ \(count) 页", value: $page, in: 1...count)
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(1...count, id: \.self) { index in
                                Button { page = index } label: {
                                    VStack(spacing: 4) {
                                        Text("\(index)").uniFont(14, weight: .semibold)
                                        Circle().fill(ink[index] == nil ? Color.clear : UniColor.jade)
                                            .frame(width: 5, height: 5)
                                    }
                                    .frame(minWidth: 44, minHeight: 48)
                                    .foregroundStyle(index == page ? UniColor.link : UniColor.ink)
                                    .background(index == page ? UniColor.blue.opacity(0.12) : UniColor.paper,
                                                in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                }
                                .accessibilityLabel("第 \(index) 页" + (ink[index] == nil ? "" : "，有笔迹"))
                                .accessibilityAddTraits(index == page ? .isSelected : [])
                                .buttonStyle(.borderless).id(index)
                            }
                        }
                    }
                    .onChange(of: page, initial: true) { _, value in reader.scrollTo(value, anchor: .center) }
                }
            }
            ToolSigningPage(source: source, page: selected, strokes: Binding(
                get: { ink[selected] ?? [] },
                set: { lines in
                    if lines.isEmpty { ink.removeValue(forKey: selected) }
                    else { ink[selected] = lines }
                }
            )).id("\(source.id)-\(selected)")
        } footer: {
            Text("已签 \(ink.count) 页。签字页会转为图片，可能丢失原批注、表单和可选文本。请先预览再另存。")
        }
    }

    @ViewBuilder
    private var options: some View {
        Section {
            UniSelectionField("操作", selection: $operation, values: PDFOperation.allCases, inline: true) { $0.rawValue }
            TextField("页码，留空使用全部 \(count) 页", text: $range)
            if operation != .text {
                UniSelectionField("统一顺时针旋转", selection: $rotation, values: [0, 90, 180, 270], inline: true) { "\($0)°" }
            }
            if operation == .compress || operation == .pictures {
                UniSelectionField("最长边", selection: $resolution, values: [960, 1440, 2048], inline: true) { "\(Int($0)) px" }
                LabeledContent("画质", value: "\(Int((quality * 100).rounded()))%")
                UniRangeControl(value: $quality, in: 0.15...0.95).accessibilityLabel("图片质量")
            }
        } header: { Text("按文件顺序连续编号，共 \(count) 页") }
        footer: {
            Text("合并时留空。拆分、删页或重排时填写要保留的页码，例如 3,1,5-7。重复操作可导出其他分段。")
            if operation == .compress || operation == .pictures {
                Text("图像转换会丢失可选文字、表单和批注。多张 JPG 将打包为 ZIP。")
            }
            if operation == .text { Text("扫描件自动使用本机识别。仅提取文字，不保留源版式。") }
        }
    }

    private func run() {
        let job = ToolPDFJob(sources: sources, operation: operation, range: range, rotation: rotation,
                             resolution: signing ? 2200 : resolution, quality: signing ? 0.92 : quality, ink: ink)
        if operation == .text {
            let selection = textSelection
            work.run({ try job.extract() }) { text = $0; extractedSelection = selection; editing = true }
        } else { work.generate { try job.run() } }
    }
}

private struct ToolSigningPage: View {
    let source: ToolPDFSource
    let page: Int
    @Binding var strokes: [[CGPoint]]
    @State private var image: UIImage?
    @State private var editing = false
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 12) {
            if let image {
                Button { editing = true } label: {
                    ToolSigningPaper(image: image, strokes: strokes)
                        .frame(maxHeight: 280).frame(maxWidth: .infinity)
                        .padding(9).background(UniColor.paper, in: RoundedRectangle(cornerRadius: UniRadius.control))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("第 \(page) 页，放大签名")
                Button { editing = true } label: {
                    Label(strokes.isEmpty ? "本页签名" : "编辑签名", systemImage: "signature")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .fullScreenCover(isPresented: $editing) {
                    ToolSigningEditor(image: image, page: page, original: strokes) { strokes = $0 }
                }
            } else if failed {
                Text("暂时无法预览这一页").foregroundStyle(UniColor.secondary)
                Button("重新加载") { attempt += 1 }
            } else { UniBusy("加载签字页…") }
        }
        .task(id: attempt) {
            let input = source, index = page - 1
            failed = false
            do {
                let raster = try await Task.detached {
                    let doc = try ToolPDFSource.document(input.data)
                    guard let selected = doc.page(at: index) else { throw ToolIssue("页面读取失败") }
                    return try ToolPDFSource.image(selected, limit: 1800)
                }.value
                if !Task.isCancelled { image = raster }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

/// Preview, pen and export use the same normalized coordinates and line width.
private struct ToolSigningPaper: View {
    let image: UIImage
    let strokes: [[CGPoint]]

    var body: some View {
        Image(uiImage: image).resizable().scaledToFit()
            .overlay {
                Canvas { context, size in
                    for stroke in strokes where stroke.count > 1 {
                        var path = Path()
                        path.addLines(stroke.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
                        context.stroke(path, with: .color(.black),
                                       style: StrokeStyle(lineWidth: size.width * 0.0035, lineCap: .round, lineJoin: .round))
                    }
                }
            }
    }
}

private struct ToolSigningEditor: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    let page: Int
    let original: [[CGPoint]]
    let commit: ([[CGPoint]]) -> Void
    @State private var strokes: [[CGPoint]]
    @State private var redo = [[CGPoint]]()
    @State private var drawing = [CGPoint]()
    @State private var moving = false
    @State private var magnification: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var clearing = false
    @State private var discarding = false

    init(image: UIImage, page: Int, original: [[CGPoint]], commit: @escaping ([[CGPoint]]) -> Void) {
        self.image = image
        self.page = page
        self.original = original
        self.commit = commit
        _strokes = State(initialValue: original)
    }

    private var scale: CGFloat { max(1, min(6, magnification * pinch)) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { proxy in
                    let width = max(1, proxy.size.width - 22), height = max(1, proxy.size.height - 22)
                    let factor = min(width / image.size.width, height / image.size.height) * scale
                    let size = CGSize(width: image.size.width * factor, height: image.size.height * factor)
                    ScrollView([.horizontal, .vertical]) {
                        ToolSigningPaper(image: image, strokes: strokes + [drawing])
                            .frame(width: size.width, height: size.height)
                            .overlay {
                                if !moving {
                                    Color.clear.contentShape(Rectangle()).highPriorityGesture(write(in: size))
                                }
                            }
                            .accessibilityLabel("第 \(page) 页签字区域")
                            .accessibilityHint(moving ? "可拖动或缩放" : "在纸上直接书写")
                            .accessibilityAddTraits(.allowsDirectInteraction)
                            .padding(11)
                            .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                    }
                    .scrollDisabled(!moving)
                    .simultaneousGesture(magnify, including: moving ? .all : .subviews)
                    .background(UniColor.paper)
                }
                controls
            }
            .navigationTitle("第 \(page) 页").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) {
                    Button("取消") { if strokes == original { dismiss() } else { discarding = true } }
                        .uniConfirmationDialog("放弃本次笔迹？", isPresented: $discarding, titleVisibility: .visible) {
                            Button("放弃", role: .destructive) { dismiss() }
                        }
                }
                UniTopItem(placement: .confirmationAction) {
                    Button("完成") { commit(strokes); dismiss() }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private var controls: some View {
        VStack(spacing: 0) {
            penBar
            Text(moving ? "双指缩放，拖到签名栏后点笔尖书写" : "在纸上签名，点手形按钮移动或放大")
                .uniFont(12).foregroundStyle(UniColor.secondary).multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.bottom, 7)
        }
    }

    private var penBar: some View {
        HStack(spacing: 0) {
            Button { moving.toggle() } label: {
                Image(systemName: moving ? "pencil.tip" : "hand.draw").frame(width: 44, height: 44)
            }
            .accessibilityLabel(moving ? "切回手写" : "移动与缩放")
            Button {
                magnification = magnification < 1.8 ? 2 : magnification < 3.8 ? 4 : 1
                moving = magnification > 1
            } label: {
                Text("\(Int(magnification.rounded()))×")
                    .uniFont(14, weight: .semibold).frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("调整倍率")
            Spacer(minLength: 0)
            Button {
                if let line = strokes.popLast() { redo.append(line) }
            } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                .disabled(strokes.isEmpty).accessibilityLabel("撤销一笔")
            Button {
                if let line = redo.popLast() { strokes.append(line) }
            } label: { Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44) }
                .disabled(redo.isEmpty).accessibilityLabel("重做一笔")
            Button(role: .destructive) { clearing = true } label: {
                Image(systemName: "eraser").frame(width: 44, height: 44)
            }
            .disabled(strokes.isEmpty).accessibilityLabel("清空本页")
            .uniConfirmationDialog("清空第 \(page) 页的全部笔迹？", isPresented: $clearing, titleVisibility: .visible) {
                Button("清空本页", role: .destructive) { strokes = []; redo = [] }
            }
        }
        .padding(.horizontal, 16)
    }

    private var magnify: some Gesture {
        MagnificationGesture()
            .updating($pinch) { value, state, _ in state = value }
            .onEnded { value in magnification = max(1, min(6, magnification * value)) }
    }

    private func write(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { event in
                let x = min(1, max(0, event.location.x / max(1, size.width)))
                let y = min(1, max(0, event.location.y / max(1, size.height)))
                drawing.append(CGPoint(x: x, y: y))
            }
            .onEnded { _ in
                if drawing.count > 1 { strokes.append(drawing); redo = [] }
                drawing = []
            }
    }
}
