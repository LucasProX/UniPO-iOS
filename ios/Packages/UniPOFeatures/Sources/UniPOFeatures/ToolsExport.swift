import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import UniPOCore
import UniPOUI

struct ToolOutput: Identifiable {
    let id = UUID()
    let name: String
    let data: Data
    var caption = ""
    var previewText: String?
    var previewImage: Data?
    var type: UTType { UTType(filenameExtension: (name as NSString).pathExtension) ?? .data }
}

extension Data {
    var toolSize: String { ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file) }

    static func toolInput(_ url: URL, maxBytes: Int = 32_000_000) throws -> Data {
        guard url.isFileURL, maxBytes > 0 else { throw ToolIssue("请选择本地文件，或先减少已选材料") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= maxBytes else {
            throw ToolIssue("文件为空、无法读取或超过 \(maxBytes / 1_000_000) MB")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        data.reserveCapacity(size)
        while data.count < size {
            try Task.checkCancellation()
            guard let next = try handle.read(upToCount: Swift.min(size - data.count, 1_000_000)), !next.isEmpty else {
                throw ToolIssue("文件未下载完整，请确认文件可用后重新选择")
            }
            data.append(next)
        }
        if let extra = try handle.read(upToCount: 1), !extra.isEmpty { throw ToolIssue("文件已变更，请重新选择") }
        return data
    }
}

@MainActor
final class ToolWork: ObservableObject {
    @Published var running = false
    @Published var error: String?
    @Published var output: ToolOutput?
    private var task: Task<Void, Never>?

    func failed(_ issue: Error) {
        if issue is CancellationError || (issue as? CocoaError)?.code == .userCancelled { return }
        error = (issue as? ToolIssue)?.errorDescription ?? "操作失败，请确认文件可读、设备空间充足，然后重试。"
    }

    func run<T>(_ process: @escaping () async throws -> T, receive: @escaping (T) -> Void) {
        guard !running else { return }
        running = true
        error = nil
        task = Task {
            defer { running = false; task = nil }
            let worker = Task.detached(priority: .userInitiated) { try await process() }
            do {
                let value = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                                  onCancel: { worker.cancel() })
                try Task.checkCancellation()
                receive(value)
            } catch {
                if !Task.isCancelled { failed(error) }
            }
        }
    }

    func generate(_ process: @escaping () throws -> ToolOutput) {
        run({ try process() }) { self.output = $0 }
    }

    func cancel() { task?.cancel() }
}

/// The source artwork and privacy note stay above the picker. Configuration belongs after selection.
struct ToolIntake: View {
    let kind: ToolKind
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 16))
        return VStack(alignment: .leading, spacing: 14) {
            layout {
                ToolArtwork(kind: kind, size: 56)
                Text(kind.summary).uniFont(18, weight: .semibold)
                    .foregroundStyle(UniColor.ink).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Label("本机处理，保留原件", systemImage: "lock.shield")
                .uniFont(13).foregroundStyle(UniColor.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12).listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2))
    }
}

struct ToolPrimaryStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uniFont(16, weight: .semibold).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .foregroundStyle(enabled ? UniColor.actionInk : UniColor.secondary)
            .background(enabled ? UniColor.actionFill : UniColor.mist,
                        in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
            .scaleEffect(configuration.isPressed && !still ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(still ? nil : UniMotion.change, value: configuration.isPressed)
    }
}

private struct ToolFlow: ViewModifier {
    @ObservedObject var work: ToolWork
    let onSaved: ((UUID) -> Void)?

    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.interactively)
            .disabled(work.running)
            .overlay {
                if work.running {
                    VStack(spacing: 8) {
                        UniBusy().accessibilityHidden(true)
                        Text("正在处理…").uniFont(16, weight: .semibold)
                        Text("仅在设备上处理").uniFont(13).foregroundStyle(UniColor.secondary)
                        Button("取消") { work.cancel() }.frame(minWidth: 96, minHeight: 44)
                    }
                    .padding(22).background(UniColor.surface, in: RoundedRectangle(cornerRadius: UniRadius.card))
                    .accessibilityElement(children: .contain)
                }
            }
            .fullScreenCover(item: $work.output) { output in
                ToolResult(output: output, onSaved: onSaved).id(output.id)
            }
            .uniAlert("操作未完成", isPresented: Binding(get: { work.error != nil },
                                                 set: { if !$0 { work.error = nil } })) {
                Button("知道了") { work.error = nil }
            } message: { Text(work.error ?? "") }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            .onDisappear { work.cancel() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                if work.running {
                    work.cancel()
                    work.error = "设备内存不足，请减少页数或图片尺寸后重试"
                }
            }
    }
}

extension View {
    func toolFlow(_ work: ToolWork, onSaved: ((UUID) -> Void)? = nil) -> some View {
        modifier(ToolFlow(work: work, onSaved: onSaved))
    }
}

struct ToolResult: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    let output: ToolOutput
    var heading = "导出预览"
    var channel: ChannelFile? = nil
    var onSaved: ((UUID) -> Void)? = nil
    @State private var raw = false
    @State private var path: URL?
    @State private var shareFailure = false
    @State private var shareAttempt = UUID()
    @State private var exporting = false
    @State private var receipt: ToolSaveReceipt = .idle

    var body: some View {
        NavigationStack {
            content
            .navigationTitle(heading).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let channel {
                    UniTopGroup(placement:.topBarLeading) {
                        if channel.fileExtension == "md" {
                            Button(raw ? "阅读" : "原文") { raw.toggle() }
                                .accessibilityHint(raw ? "查看排版后的笔记" : "查看 Markdown 原文")
                        }
                        ChannelSaveButton(file:channel)
                    }
                }
                UniTopItem(placement:.confirmationAction) { Button("完成") { dismiss() } }
            }
            .overlay { if channel != nil && phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
            .fileExporter(isPresented: $exporting, document: ToolFile(data: output.data),
                          contentType: output.type, defaultFilename: output.name) { result in
                let outcome = ToolSaveReceipt(result)
                receipt = outcome
                if case .saved = outcome { onSaved?(output.id) }
            }
            .task(id:shareAttempt) {
                shareFailure = false
                do {
                    let value = output
                    let url = try await Task.detached { try Self.makeShareCopy(value) }.value
                    if Task.isCancelled { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                    else { path = url }
                } catch { if !Task.isCancelled { shareFailure = true } }
            }
            .onDisappear {
                if let path { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
                path = nil
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let channel, let text = output.previewText {
            // Keep export and contact within reach even for a multi-megabyte note.
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    details
                    Divider()
                    ChannelReading(text: text, title: channel.title, formatted: channel.fileExtension == "md" && !raw)
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
            .background(UniColor.surface)
        } else {
            GeometryReader { proxy in
                if proxy.size.width >= 560 && proxy.size.width > proxy.size.height {
                    HStack(spacing: 16) {
                        preview
                        ScrollView {
                            details
                        }
                        .frame(width: min(340, proxy.size.width * 0.46))
                    }
                } else {
                    VStack(spacing: 12) {
                        preview
                        ViewThatFits(in: .vertical) {
                            details.fixedSize(horizontal: false, vertical: true)
                            ScrollView { details }
                        }
                        .frame(maxHeight: proxy.size.height * 0.55)
                    }
                }
            }
            .padding(16)
            .background(UniColor.paper)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let channel {
                if output.previewText == nil {
                    Text(channel.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(UniColor.ink).textSelection(.enabled)
                }
                ChannelFileByline(file: channel, byteCount: output.data.count, caption: output.caption)
            } else {
                Text(output.name).uniFont(18, weight: .bold).textSelection(.enabled)
                    .foregroundStyle(UniColor.ink)
                Text(output.data.toolSize + (output.caption.isEmpty ? "" : " · \(output.caption)"))
                    .uniFont(14).foregroundStyle(UniColor.secondary)
            }
            if case .saved(let name) = receipt {
                Label(name.isEmpty ? "已保存副本" : "已保存副本「\(name)」", systemImage: "checkmark.circle.fill")
                    .uniFont(14, weight: .medium).foregroundStyle(UniColor.link).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true)
            } else if receipt == .failed {
                Label("未能保存。预览仍在，可以更换目标位置后重试。",systemImage:"exclamationmark.circle")
                    .uniFont(14).foregroundStyle(UniColor.danger)
            }
            let actions = channel != nil && type < .xxLarge && !shareFailure
                ? AnyLayout(HStackLayout(spacing: 10))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 11))
            actions {
                Button {
                    receipt = .idle
                    exporting = true
                } label: {
                    Label(receipt == .failed ? "重新保存" : "保存到文件", systemImage: "folder")
                }.buttonStyle(ToolPrimaryStyle()).disabled(exporting)
                if let path {
                    ShareLink(item: path) { Label("分享副本", systemImage: "square.and.arrow.up") }
                        .buttonStyle(UniGhostButtonStyle())
                } else if shareFailure {
                    Button { shareAttempt = UUID() } label: { Label("重新准备分享副本",systemImage:"arrow.clockwise") }
                        .buttonStyle(UniGhostButtonStyle())
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var preview: some View {
        Group {
            if output.type.conforms(to: .pdf) {
                ToolPDFPreview(data: output.data)
            } else if output.type.conforms(to: .image) || output.previewImage != nil {
                ToolImagePreview(data: output.previewImage ?? output.data, firstPage: output.previewImage != nil)
            } else if let value = output.previewText ?? (output.type.conforms(to: .plainText) ? String(data: output.data, encoding: .utf8) : nil) {
                ScrollView {
                    Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(13)
                }
            } else {
                Image(systemName: "doc.fill").uniFont(44).foregroundStyle(UniColor.blue).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(UniColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: UniRadius.tile, style: .continuous))
    }

    private nonisolated static func makeShareCopy(_ output: ToolOutput) throws -> URL {
        guard output.name == (output.name as NSString).lastPathComponent,
              !["", ".", ".."].contains(output.name) else { throw ToolIssue("导出文件名无效") }
        let fs = FileManager.default
        let folder = fs.temporaryDirectory.appending(path: "UniPO-ToolOutput")
        // A cancelled preview may finish after it was presented again. Each attempt owns only its copy.
        let current = folder.appending(path: UUID().uuidString)
        try fs.createDirectory(at: current, withIntermediateDirectories: true)
        // Also remove abandoned exports after an interrupted process.
        for old in (try? fs.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            guard UUID(uuidString: old.lastPathComponent) != nil, old != current,
                  let created = try? old.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created.timeIntervalSinceNow < -3600 else { continue }
            try? fs.removeItem(at: old)
        }
        let url = current.appending(path: output.name)
        do {
            try output.data.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch {
            try? fs.removeItem(at: current)
            throw error
        }
    }
}

private struct ToolFile: FileDocument {
    static var readableContentTypes: [UTType] {
        ["pdf", "jpg", "png", "heic", "docx", "rtf", "txt", "md", "zip", "ics"].compactMap { UTType(filenameExtension: $0) }
    }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct ToolImagePreview: View {
    let data: Data
    let firstPage: Bool
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .accessibilityLabel(firstPage ? "第一个导出页面" : "导出图片预览")
            } else if failed {
                Text("暂时无法预览，请保存后打开").uniFont(14).foregroundStyle(UniColor.secondary)
            } else { UniBusy("正在加载预览") }
        }
        .task {
            let bytes = data
            let value = await Task.detached { try? ToolImaging.decode(bytes, limit: 1800) }.value
            guard !Task.isCancelled else { return }
            image = value
            failed = value == nil
        }
    }
}

private struct ToolPDFPreview: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(data: data)
        view.autoScales = true
        return view
    }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}
