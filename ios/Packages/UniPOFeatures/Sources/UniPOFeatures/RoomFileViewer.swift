import SwiftUI
import UniPOCore
import UniPOUI

import PDFKit
import UniformTypeIdentifiers

struct RoomDocumentCard: View {
    let line: RoomLine
    @Environment(\.dynamicTypeSize) private var sizeCategory
    static func size(_ value: Int) -> String {
        if value < 1_000 { return "\(max(value,0)) 字节" }
        return ByteCountFormatter.string(fromByteCount:Int64(value),countStyle:.file)
    }
    private var format: String {
        switch line.contentType {
        case "application/pdf": return "PDF"
        case "text/markdown": return "MD"
        default: return "TXT"
        }
    }

    var body: some View {
        HStack(spacing:11) {
            if !sizeCategory.isAccessibilitySize {
                ZStack(alignment:.bottomLeading) {
                    Image(systemName:"doc.text").font(.system(size:34,weight:.light))
                        .foregroundStyle(UniColor.link.opacity(0.80))
                        .frame(width:38,height:42,alignment:.topTrailing)
                    Text(format).font(.system(size:9,weight:.bold,design:.rounded))
                        .foregroundStyle(.white).padding(.horizontal,4).padding(.vertical,2)
                        .background(UniColor.actionFill,in:RoundedRectangle(cornerRadius:4,style:.continuous))
                }.accessibilityHidden(true)
            }
            VStack(alignment:.leading,spacing:5) {
                Text(line.fileName ?? "群文件").font(.subheadline.weight(.semibold))
                    .lineLimit(sizeCategory.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                    .foregroundStyle(UniColor.ink).multilineTextAlignment(.leading)
                Text(Self.size(line.sizeBytes) + " · 群文件").font(.caption).foregroundStyle(UniColor.tertiary)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Image(systemName:"chevron.right").font(.caption.weight(.medium))
                .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
        }
        .padding(13).frame(maxWidth:sizeCategory.isAccessibilitySize ? .infinity : 268,alignment:.leading)
        .background(UniColor.surface,in:RoundedRectangle(cornerRadius:16,style:.continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children:.combine).accessibilityHint("打开群文件")
    }
}

struct RoomPhoto: View {
    let line: RoomLine
    var compact = false
    @Environment(AuthStore.self) private var auth
    @State private var thumb: UIImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let thumb {
                Image(uiImage:thumb).resizable().scaledToFill()
            } else if failed && compact {
                Image(systemName:"photo")
            } else if failed {
                Label("查看图片",systemImage:"photo")
            } else { UniBusy() }
        }
        .frame(width:compact ? 54 : 172,height:compact ? 54 : 168)
        .background(UniColor.paper)
        .clipShape(RoundedRectangle(cornerRadius:compact ? 11 : 17,style:.continuous))
        .accessibilityLabel("查看群聊图片")
        .task(id:"\(auth.authenticationRevision):\(line.id)") {
            thumb = nil
            failed = false
            let revision = auth.authenticationRevision
            do {
                let data = try await APIClient.shared.roomFileData(line)
                let small = try await Task.detached(priority:.utility) { try ToolImaging.decode(data,limit:516) }.value
                guard !Task.isCancelled, revision == auth.authenticationRevision else { return }
                thumb = small
            } catch { if !Task.isCancelled { failed = true } }
        }
        .onDisappear { thumb = nil }
    }
}

private struct RoomDownload: FileDocument {
    static var readableContentTypes: [UTType] { [.jpeg,.pdf,.plainText,UTType(filenameExtension:"md") ?? .text] }
    let bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:bytes) }
}

private struct RoomPDF: UIViewRepresentable {
    let bytes: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(data:bytes)
        view.autoScales = true
        return view
    }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}

private struct RoomZoom: UIViewRepresentable {
    let image: UIImage
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIScrollView {
        let view = UIScrollView()
        view.delegate = context.coordinator
        view.maximumZoomScale = 6
        let photo = context.coordinator.imageView
        photo.frame = view.bounds
        photo.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        photo.contentMode = .scaleAspectFit
        photo.image = image
        view.addSubview(photo)
        return view
    }
    func updateUIView(_ uiView: UIScrollView, context: Context) {}
}

private enum ChatDocument {
    case room(RoomLine)
    case direct(MessageView)

    var name: String {
        switch self {
        case .room(let row): return row.fileName ?? "群文件"
        case .direct(let row): return row.attachment?.name ?? "私信文件"
        }
    }
    var mime: String? {
        switch self {
        case .room(let row): return row.contentType
        case .direct(let row): return row.attachment?.contentType
        }
    }
    func data() async throws -> Data {
        switch self {
        case .room(let row): return try await APIClient.shared.roomFileData(row)
        case .direct(let row): return try await APIClient.shared.directFileBytes(row)
        }
    }
}

struct RoomFileViewer: View {
    private let group: Int64?
    private let direct: Int64?
    private let message: Int64

    init(group:Int64,message:Int64) { self.group = group; direct = nil; self.message = message }
    init(direct:Int64,message:Int64) { self.direct = direct; group = nil; self.message = message }
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var line: ChatDocument?
    @State private var removing: MessageView?
    @State private var recalling = false
    @State private var document: RoomDownload?
    @State private var contentType: UTType = .data
    @State private var bytes: Data?
    @State private var text: String?
    @State private var photo: UIImage?
    @State private var pdf = false
    @State private var exporting = false
    @State private var loading = false
    @State private var saved = false
    @State private var problem: String?
    @State private var request = UUID()

    var body: some View {
        Group {
            if phase == .background {
                Color(uiColor:.systemBackground)
            } else if let problem {
                UniErrorState(problem) { Task { await load() } }
            } else if let photo {
                RoomZoom(image:photo)
            } else if pdf, let bytes {
                RoomPDF(bytes:bytes)
            } else if let text {
                ScrollView {
                    Text(verbatim:text).frame(maxWidth:.infinity,alignment:.leading)
                        .textSelection(.enabled).lineSpacing(6).padding()
                }
            } else if line != nil && bytes != nil {
                UniFeedback("无法预览这份文件",systemImage:"doc.questionmark",description:Text("可以保存到文件后打开"))
            } else { UniBusy() }
        }
        .navigationTitle(line?.name ?? (direct == nil ? "群文件" : "私信附件")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopGroup(placement:.primaryAction) {
                if case .direct(let item) = line, item.senderId == auth.profile?.id {
                    Button("收回",role:.destructive) { removing = item }
                        .disabled(loading || recalling || exporting)
                }
                if bytes != nil {
                    Button(saved ? "已保存" : "保存到文件",systemImage:saved ? "checkmark" : "square.and.arrow.down") {
                        Task { await load(export:true) }
                    }.disabled(loading || recalling)
                }
            }
        }
        .fileExporter(isPresented:$exporting,document:document,contentType:contentType,defaultFilename:line?.name) { result in
            if case .success = result { saved = true }
            if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled { problem = error.localizedDescription }
            document = nil
        }
        .confirmationDialog("收回这份附件？",isPresented:Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }),
                            titleVisibility:.visible,presenting:removing) { item in
            Button("收回附件",role:.destructive) { Task { await retract(item) } }
        } message: { _ in
            Text("双方都无法再从会话中打开附件。文字说明和已另存的副本会保留。")
        }
        .task { await load() }
        .onChange(of:phase) { _,state in
            if state == .background && !exporting { reset() }
            if state == .active && !exporting && !loading { Task { await load(check:true) } }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if group != nil && phase == .active && !exporting && !loading { Task { await load(check:true) } }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusDirectReconnected)) { _ in
            if direct != nil && phase == .active && !exporting && !loading { Task { await load(check:true) } }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusFileWithdrawn)) { note in
            guard let event = note.object as? FileWithdrawal, event.conversation == direct, event.message == message else { return }
            reset()
            problem = "附件已收回"
        }
        .onChange(of:auth.authenticationRevision) { _,_ in reset(); dismiss() }
    }

    private func reset() {
        request = UUID()
        loading = false
        exporting = false
        removing = nil
        line = nil
        document = nil
        bytes = nil
        photo = nil
        text = nil
        pdf = false
        problem = nil
    }

    private func retract(_ item:MessageView) async {
        let revision = auth.authenticationRevision
        guard !recalling, item.senderId == auth.profile?.id, item.conversationId == direct, item.id == message else { return }
        recalling = true
        defer { recalling = false }
        do {
            try await APIClient.shared.retractDirectFile(item)
            guard revision == auth.authenticationRevision else { return }
            FileWithdrawal(conversation:item.conversationId,message:item.id).announce()
            NotificationCenter.default.post(name:.campusDirectChanged,object:nil)
            dismiss()
        } catch {
            if revision == auth.authenticationRevision {
                reset()
                problem = error.localizedDescription
            }
        }
    }

    private func authorized() async throws -> ChatDocument {
        if let direct {
            let item = try await APIClient.shared.directFileMessage(direct,message:message)
            return .direct(item)
        }
        guard let group else { throw ToolIssue("找不到文件") }
        let fresh = try await APIClient.shared.roomLine(group,message:message)
        guard fresh.attachment, fresh.groupId == group, fresh.id == message else { throw ToolIssue("附件已撤回或不可见") }
        return .room(fresh)
    }

    private func load(export: Bool = false, check: Bool = false) async {
        let revision = auth.authenticationRevision, key = UUID()
        request = key
        loading = true
        problem = nil
        defer { if request == key { loading = false } }
        do {
            let fresh = try await authorized()
            guard !Task.isCancelled, request == key, revision == auth.authenticationRevision else { return }
            if check, line != nil, bytes != nil { return }
            let data = try await fresh.data()
            guard !Task.isCancelled, request == key, revision == auth.authenticationRevision else { return }
            line = fresh
            bytes = data
            if export {
                contentType = UTType(filenameExtension:(fresh.name as NSString).pathExtension) ?? .plainText
                document = RoomDownload(bytes:data)
                exporting = true
            } else if fresh.mime == "image/jpeg" {
                photo = try ToolImaging.decode(data,limit:3200)
            } else if fresh.mime == "application/pdf" {
                if let doc = PDFDocument(data:data), !doc.isLocked, doc.pageCount > 0 { pdf = true }
            } else {
                let snippet = String(decoding:data.prefix(150_000),as:UTF8.self)
                text = snippet + (data.count > 150_000 ? "\n\n只预览了部分内容，保存文件可以查看全文。" : "")
            }
        } catch {
            if request == key && !Task.isCancelled && auth.authenticationRevision == revision {
                reset()
                problem = error.localizedDescription
            }
        }
    }
}
