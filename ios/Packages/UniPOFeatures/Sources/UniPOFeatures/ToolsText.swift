import SwiftUI
import UniPOCore
import UniPOUI
import UniformTypeIdentifiers
import CoreText
import Compression

enum ToolWordFormat: String, CaseIterable {
    case pdf = "PDF", word = "Word", rtf = "RTF", plain = "TXT"
}

private enum ToolWordEngine {
    private static let sectionInk = UIColor(white: 0.22, alpha: 1)
    static func formatted(_ blocks: [(String, String)], heading: String = "") -> NSAttributedString {
        let value = NSMutableAttributedString(string: "")
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 8
        let ink = UIColor(white: 0.11, alpha: 1)
        func append(_ line: String, size: CGFloat, weight: UIFont.Weight, color: UIColor) {
            value.append(NSAttributedString(string: line + "\n", attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style
            ]))
        }
        if !heading.isEmpty { append(heading, size: 25, weight: .bold, color: ink) }
        for (title, text) in blocks where !text.isEmpty {
            if !title.isEmpty { append(title, size: 15, weight: .semibold, color: sectionInk) }
            append(text, size: 12, weight: .regular, color: ink)
        }
        // Only remove our last paragraph separator, preserving any line breaks entered by the student.
        if value.length > 0 { value.deleteCharacters(in: NSRange(location: value.length - 1, length: 1)) }
        return value
    }

    static func export(_ value: NSAttributedString, name: String, format: ToolWordFormat) throws -> ToolOutput {
        guard !value.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ToolIssue("请先填写内容") }
        guard value.length <= 150_000 else { throw ToolIssue("文档超过 15 万字符，请分段导出") }
        switch format {
        case .word:
            return ToolOutput(name: name + ".docx", data: try ToolDocuments.docx(value.string),
                              caption: "可编辑文字段落", previewText: value.string)
        case .plain:
            return ToolOutput(name: name + ".txt", data: Data(value.string.utf8), caption: "UTF-8")
        case .rtf:
            let data = try value.data(from: NSRange(location: 0, length: value.length),
                                      documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            return ToolOutput(name: name + ".rtf", data: data, caption: "文字预览", previewText: value.string)
        case .pdf:
            let page = CGRect(x: 0, y: 0, width: 595, height: 842)
            let bounds = page.insetBy(dx: 44, dy: 52)
            let setter = CTFramesetterCreateWithAttributedString(value as CFAttributedString)
            let path = CGPath(rect: bounds, transform: nil)
            var index = 0, count = 0
            let data = UIGraphicsPDFRenderer(bounds: page).pdfData { renderer in
                while index < value.length, count < 200, !Task.isCancelled {
                    let frame = CTFramesetterCreateFrame(setter, CFRange(location: index, length: 0), path, nil)
                    let length = CTFrameGetVisibleStringRange(frame).length
                    guard length > 0 else { break }
                    renderer.beginPage()
                    let ctx = renderer.cgContext
                    ctx.saveGState()
                    ctx.setFillColor(sectionInk.cgColor)
                    ctx.fill(CGRect(x: 44, y: 32, width: 48, height: 3))
                    ctx.textMatrix = .identity
                    ctx.translateBy(x: 0, y: page.height)
                    ctx.scaleBy(x: 1, y: -1)
                    CTFrameDraw(frame, ctx)
                    ctx.restoreGState()
                    count += 1
                    index += length
                }
            }
            try Task.checkCancellation()
            guard index == value.length else { throw ToolIssue("文档过长或无法分页，请分段导出") }
            return ToolOutput(name: name + ".pdf", data: data, caption: "A4 · \(count) 页")
        }
    }

    static func read(_ url: URL) throws -> String {
        if url.pathExtension.lowercased() == "pdf" {
            return try ToolPDFJob.extractAll(ToolPDFSource(url: url))
        }
        let data = try Data.toolInput(url, maxBytes: 4_000_000)
        let value: String
        switch url.pathExtension.lowercased() {
        case "rtf":
            value = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                           documentAttributes: nil).string
        case "docx":
            value = try ToolWordReader.text(from: data)
        default:
            guard let plain = String(data: data, encoding: .utf8) else { throw ToolIssue("请使用 UTF-8 编码的文本") }
            value = plain
        }
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.utf16.count <= 150_000 else {
            throw ToolIssue("没有可读文字，或正文超过 15 万字符")
        }
        return value
    }
}

/// Read the main Word document only. No writing to disk, relationships, links, macros or remote resources.
private final class ToolWordReader: NSObject, XMLParserDelegate {
    private var text = ""
    private var capturing = false

    static func text(from data: Data) throws -> String {
        let issue = ToolIssue("无法提取正文，请使用未加密的标准 DOCX，或改用 PDF、TXT")
        func uint(_ offset: Int, count: Int = 2) throws -> Int {
            guard offset >= 0, offset + count <= data.count else { throw issue }
            return (0..<count).reduce(0) { $0 | (Int(data[offset + $1]) << ($1 * 8)) }
        }
        let last = data.count - 22
        guard last >= 0 else { throw issue }
        var footer = last
        while footer >= max(0, last - 65535), try uint(footer, count: 4) != 0x06054b50 { footer -= 1 }
        guard footer >= max(0, last - 65535) else { throw issue }
        var cursor = try uint(footer + 16, count: 4)
        let entries = try uint(footer + 10)
        guard entries <= 2500 else { throw issue }
        for _ in 0..<entries {
            try Task.checkCancellation()
            guard try uint(cursor, count: 4) == 0x02014b50 else { throw issue }
            let nameLength = try uint(cursor + 28)
            let start = cursor + 46, end = start + nameLength
            guard end <= data.count else { throw issue }
            if String(decoding: data[start..<end], as: UTF8.self) == "word/document.xml" {
                let method = try uint(cursor + 10)
                let compressed = try uint(cursor + 20, count: 4), bytes = try uint(cursor + 24, count: 4)
                let header = try uint(cursor + 42, count: 4)
                let position = try header + 30 + uint(header + 26) + uint(header + 28)
                guard try uint(header, count: 4) == 0x04034b50, try uint(cursor + 8) & 1 == 0,
                      position + compressed <= data.count, compressed > 0, (1...8_000_000).contains(bytes) else { throw issue }
                let packed = data.subdata(in: position..<(position + compressed))
                var xml: Data
                if method == 0 {
                    guard bytes == compressed else { throw issue }
                    xml = packed
                } else if method == 8 {
                    xml = Data(count: bytes + 1)
                    let length = xml.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) in
                        packed.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
                            guard let dst = target.bindMemory(to: UInt8.self).baseAddress,
                                  let src = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                            return compression_decode_buffer(dst, bytes + 1, src, compressed, nil, COMPRESSION_ZLIB)
                        }
                    }
                    guard length == bytes else { throw issue }
                    xml.removeLast()
                } else { throw issue }
                guard let decoded = String(data: xml, encoding: .utf8), !decoded.contains("<!DOCTYPE") else { throw issue }
                let parser = XMLParser(data: xml)
                let reader = ToolWordReader()
                parser.shouldResolveExternalEntities = false
                parser.delegate = reader
                guard parser.parse() else { throw issue }
                return reader.text
            }
            cursor = try end + uint(cursor + 30) + uint(cursor + 32)
        }
        throw issue
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "w:t" { capturing = true }
        if elementName == "w:br" { text += "\n" }
        if elementName == "w:tab" { text += "\t" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturing { text += string }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "w:t" { capturing = false }
        if elementName == "w:p" { text += "\n" }
    }
}

private struct ToolTextFormatPicker: View {
    @Binding var format: ToolWordFormat
    var body: some View {
        UniChoiceBar("导出格式", selection: $format, values: ToolWordFormat.allCases) { $0.rawValue }
    }
}

/// Remember only this editor's in-memory copy. Previewing, copying text or
/// cancelling Files does not establish that the student saved a document.
private struct EditorExport<Value: Equatable> {
    var preview: (id: UUID, value: Value)?
    private var saved: Value?

    mutating func didSave(_ id: UUID) {
        guard let preview, preview.id == id else { return }
        saved = preview.value
        self.preview = nil
    }

    func needsExport(_ value: Value) -> Bool { value != saved }
}

struct ToolText: View {
    @State private var text: String
    @State private var exports = EditorExport<String>()
    @State private var format = ToolWordFormat.word
    @State private var importing = false
    @StateObject private var work = ToolWork()
    private let original: String
    let onEdit: ((String) -> Void)?

    init(initial: String = "", onEdit: ((String) -> Void)? = nil) {
        _text = State(initialValue: initial)
        original = initial
        self.onEdit = onEdit
    }

    // OCR and PDF corrections already update their originating page.
    private var changed: Bool {
        onEdit == nil && text != original && text.contains(where: { !$0.isWhitespace }) && exports.needsExport(text)
    }

    var body: some View {
        UniEditor {
            if onEdit == nil { ToolIntake(kind: .text) }
            Section {
                Button { importing = true } label: {
                    Label(text.isEmpty ? "导入文档" : "追加另一份文档", systemImage: "doc.badge.plus")
                }
                TextEditor(text: $text)
                    .frame(minHeight: 200)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("也可以在这里撰写或粘贴正文")
                                .uniFont(15).foregroundStyle(UniColor.tertiary)
                                .padding(.top, 8).padding(.leading, 5)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel("文档正文")
                if !text.isEmpty {
                    Button("复制全文") {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]],
                                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                    }
                }
            } footer: {
                Text("支持 PDF（32 MB 以内）、DOCX、RTF 和 UTF-8 文本（各 4 MB 以内）。一次最多导出 15 万字符。仅提取正文，不保留表格、图片或原版式。识别可能有误，请校对。")
            }
            Section {
                ToolTextFormatPicker(format: $format)
                Button("生成副本") {
                    let content = self.text, output = self.format
                    work.run({
                        try ToolWordEngine.export(ToolWordEngine.formatted([("", content)]), name: "文档", format: output)
                    }) { result in
                        if onEdit == nil { exports.preview = (result.id, content) }
                        work.output = result
                    }
                }.buttonStyle(ToolPrimaryStyle()).disabled(text.isEmpty)
            }
        }
        .onChange(of: text) { _, value in onEdit?(value) }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.pdf, .plainText, .rtf, UTType(filenameExtension: "docx") ?? .data]) { result in
            do {
                let url = try result.get()
                work.run({ try ToolWordEngine.read(url) }) { value in
                    let addition = (text.isEmpty ? "" : "\n\n") + value
                    guard text.utf16.count + addition.utf16.count <= 150_000 else {
                        work.error = "追加后超过单次导出上限，请先导出现有文字。"
                        return
                    }
                    text += addition
                }
            } catch { work.failed(error) }
        }
        .toolFlow(work) { exports.didSave($0) }
        .onChange(of: work.output?.id) { _, id in if id == nil { exports.preview = nil } }
        .uniConfirmEdits(changed, busy: changed && work.running, title: "离开文档编辑？",
                         message: "返回后不会保留编辑中的正文。需要副本可以先导出到文件。")
    }
}

struct ToolResume: View {
    init(project: String = "") {
        initialProject = project
        _projects = State(initialValue: project)
    }

    private let initialProject: String
    @State private var name = ""
    @State private var target = ""
    @State private var contact = ""
    @State private var education = ""
    @State private var experience = ""
    @State private var projects = ""
    @State private var skills = ""
    @State private var format = ToolWordFormat.pdf
    @State private var exports = EditorExport<[String]>()
    @StateObject private var work = ToolWork()

    private var fields: [String] { [name, target, contact, education, experience, projects, skills] }
    private var changed: Bool {
        let current = fields
        return current != ["", "", "", "", "", initialProject, ""] &&
            current.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) &&
            exports.needsExport(current)
    }

    var body: some View {
        UniEditor {
            Section("基本信息") {
                TextField("姓名", text: $name)
                TextField("应聘方向", text: $target)
                TextField("邮箱或电话", text: $contact).textInputAutocapitalization(.never)
            }
            Section("经历") {
                entry("教育经历", "学校、专业、起止年月、相关课程", $education)
                entry("实践经历", "岗位、职责与具体结果", $experience)
                entry("项目与作品", "目标、你的贡献、可验证成果", $projects)
                entry("技能与证书", "与岗位相关的技能或证书", $skills)
            }
            Section {
                ToolTextFormatPicker(format: $format)
                Button("生成简历") {
                    let snapshot = fields
                    let title = self.name
                    let blocks = [("", [target, contact].filter { !$0.isEmpty }.joined(separator: "  ·  ")),
                                  ("教育经历", education), ("实践经历", experience),
                                  ("项目与作品", projects), ("技能与证书", skills)]
                    let output = self.format
                    work.run({
                        let document = ToolWordEngine.formatted(blocks, heading: title)
                        return try ToolWordEngine.export(document, name: "个人简历", format: output)
                    }) { result in
                        exports.preview = (result.id, snapshot)
                        work.output = result
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } footer: {
                Text("空白段落将自动省略。PDF 保留排版，Word 导出可编辑文字。不会自动保存简历，退出前请导出。")
            }
        }
        .toolFlow(work) { exports.didSave($0) }
        .onChange(of: work.output?.id) { _, id in if id == nil { exports.preview = nil } }
        .uniConfirmEdits(changed, busy: changed && work.running, title: "离开简历编辑？",
                         message: "返回后不会保留填写的资料。需要简历可以先导出到文件。")
    }

    private func entry(_ label: String, _ hint: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).uniFont(15, weight: .semibold)
            TextField(hint, text: value, axis: .vertical).lineLimit(2...12)
        }
        .padding(.vertical, 5)
    }
}
