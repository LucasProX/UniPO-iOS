import SwiftUI
import UniPOCore
import UniPOUI

import PDFKit
import UniformTypeIdentifiers

/// Always derive the printed format from the verified MIME type. Search hits and
/// circle references may only carry a title; they get the unmarked page instead.
struct ChatFileGlyph: View {
    let mime: String?
    var height: CGFloat = 48

    private var format: String? {
        switch mime {
        case "application/pdf": return "PDF"
        case "text/markdown": return "MD"
        case "text/plain": return "TXT"
        default: return nil
        }
    }

    var body: some View {
        let w = height * 0.80, fold = height * 0.27, r = height * 0.12
        ZStack(alignment:.topLeading) {
            Path { p in
                p.move(to:CGPoint(x:r,y:0))
                p.addLine(to:CGPoint(x:w-fold,y:0))
                p.addLine(to:CGPoint(x:w,y:fold))
                p.addLine(to:CGPoint(x:w,y:height-r))
                p.addQuadCurve(to:CGPoint(x:w-r,y:height),control:CGPoint(x:w,y:height))
                p.addLine(to:CGPoint(x:r,y:height))
                p.addQuadCurve(to:CGPoint(x:0,y:height-r),control:CGPoint(x:0,y:height))
                p.addLine(to:CGPoint(x:0,y:r))
                p.addQuadCurve(to:CGPoint(x:r,y:0),control:.zero)
                p.closeSubpath()
            }.fill(UniColor.link.opacity(0.13))
            Path { p in
                p.move(to:CGPoint(x:w-fold,y:0))
                p.addLine(to:CGPoint(x:w,y:fold))
                p.addLine(to:CGPoint(x:w-fold+r,y:fold))
                p.addQuadCurve(to:CGPoint(x:w-fold,y:fold-r),control:CGPoint(x:w-fold,y:fold))
                p.closeSubpath()
            }.fill(UniColor.link.opacity(0.52))
            VStack(spacing:height * 0.09) {
                if let format {
                    Text(verbatim:format).font(.system(size:height * 0.225,weight:.bold,design:.rounded))
                } else {
                    Capsule().frame(width:w * 0.56,height:2)
                }
                Capsule().frame(width:w * 0.44,height:2).opacity(0.6)
            }
            .foregroundStyle(UniColor.link)
            .frame(width:w,height:height * 0.72)
            .offset(y:height * 0.25)
        }
        .frame(width:w,height:height)
        .accessibilityHidden(true)
    }
}

struct ChatFileLabel: View {
    let name: String
    let mime: String?
    let bytes: Int
    let source: String
    var photo = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:9))
            : AnyLayout(HStackLayout(spacing:12))
        layout {
            if photo {
                Image(systemName:"photo").font(.title2.weight(.medium))
                    .foregroundStyle(UniColor.link).frame(width:43,height:46)
                    .background(UniColor.link.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
                    .accessibilityHidden(true)
            } else {
                ChatFileGlyph(mime:mime,height:46)
            }
            VStack(alignment:.leading,spacing:6) {
                Text(verbatim:name).font(.subheadline.weight(.semibold))
                    .lineLimit(type.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                    .foregroundStyle(UniColor.ink).fixedSize(horizontal:false,vertical:true)
                Text(RoomDocumentCard.size(bytes) + " · " + source)
                    .font(.caption).foregroundStyle(UniColor.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !type.isAccessibilitySize {
                Image(systemName:"chevron.forward").font(.caption.weight(.medium))
                    .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal,14).padding(.vertical,13)
        .frame(maxWidth:type.isAccessibilitySize ? .infinity : 275,alignment:.leading)
        .background(UniColor.surface,in:RoundedRectangle(cornerRadius:15,style:.continuous))
        .contentShape(Rectangle()).accessibilityElement(children:.combine)
    }
}

struct RoomDocumentCard: View {
    let line: RoomLine

    static func size(_ value: Int) -> String {
        if value < 1_000 { return "\(max(value,0)) 字节" }
        return ByteCountFormatter.string(fromByteCount:Int64(value),countStyle:.file)
    }

    var body: some View {
        ChatFileLabel(name:line.fileName ?? "群文件",mime:line.contentType,bytes:line.sizeBytes,source:"群文件")
            .accessibilityHint("打开群文件")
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

private struct ChatTextFile: View {
    let document: ChatDocument
    let count: Int
    let bodyText: String
    @Environment(\.dynamicTypeSize) private var type

    private var attribution: String {
        switch document {
        case .room(let row): return row.author.name + " 发送的群文件"
        case .direct: return "私信文件"
        }
    }

    private var metadata: String {
        let stamp: String
        switch document {
        case .room(let row): stamp = MessageTimeline.label(row.sentAt)
        case .direct(let row): stamp = MessageTimeline.label(row.createdAt)
        }
        let format = document.mime == "text/markdown" ? "Markdown" : "纯文本"
        return [format,RoomDocumentCard.size(count),stamp].filter { !$0.isEmpty }.joined(separator:" · ")
    }

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:10))
            : AnyLayout(HStackLayout(spacing:15))
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                layout {
                    ChatFileGlyph(mime:document.mime,height:52)
                    VStack(alignment:.leading,spacing:6) {
                        Text(verbatim:attribution).font(.headline).foregroundStyle(UniColor.ink)
                        Text(verbatim:metadata).font(.subheadline).foregroundStyle(UniColor.secondary)
                    }
                }
                .accessibilityElement(children:.combine)
                .accessibilityIdentifier("chat.file.preview")
                Divider()
                // Keep untrusted Markdown literal, selectable and free of active links.
                Text(verbatim:bodyText).font(.body).lineSpacing(9)
                    .foregroundStyle(UniColor.inkSoft).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
            .frame(maxWidth:630,alignment:.leading).padding(.horizontal,22).padding(.vertical,24)
            .frame(maxWidth:.infinity)
        }
        .background(UniColor.surface)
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
            } else if let text, let line, let bytes {
                ChatTextFile(document:line,count:bytes.count,bodyText:text)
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
