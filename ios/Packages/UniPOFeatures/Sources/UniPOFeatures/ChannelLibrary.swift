import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import UniPOCore
import UniPOUI

struct ChannelReading: View {
    let text: String
    let title: String
    let formatted: Bool
    @State private var pages: [ChannelTextPage] = []

    // Preserve the file's own heading, including its literal markup in source mode.
    private var startsWithTitle: Bool {
        guard let line = pages.first?.reading.first else { return false }
        switch line {
        case .heading(_, let heading), .text(let heading):
            return heading.channelText == title.channelText
        default: return false
        }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if pages.isEmpty {
                UniBusy().frame(maxWidth: .infinity, minHeight: 60)
            } else if !startsWithTitle {
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 15)
            }
            ForEach(pages) { page in
                Group {
                    if formatted { formattedText(page.reading) }
                    else { Text(verbatim:page.raw) }
                }.lineSpacing(6).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
        }
        .foregroundStyle(UniColor.ink)
        .textSelection(.enabled)
        .task {
            let source = text
            let result = await Task.detached(priority:.userInitiated) { ChannelTextPage.pages(source) }.value
            guard !Task.isCancelled else { return }
            pages = result
        }
    }

    private func formattedText(_ lines: [ChannelTextPage.Line]) -> Text {
        var value = AttributedString()
        for (index,line) in lines.enumerated() {
            if index > 0 { value.append(AttributedString("\n")) }
            var segment: AttributedString
            switch line {
            case .heading(let level,let title):
                let font: Font = level == 1 ? .title2 : level == 2 ? .title3 : .headline
                segment = AttributedString(title)
                segment.font = font.bold()
            case .quote(let text):
                segment = AttributedString("┃ " + text)
                segment.foregroundColor = UniColor.link
            case .bullet(let text): segment = AttributedString("•  " + text)
            case .code(let text):
                segment = AttributedString(text)
                segment.font = Font.system(.footnote,design:.monospaced)
            case .text(let text): segment = AttributedString(text)
            }
            value.append(segment)
        }
        return Text(value)
    }
}

struct ChannelSaveButton: View {
    let file: ChannelFile
    @Environment(AuthStore.self) private var auth
    @State private var issue: String?

    var body: some View {
        let mark = CommunityMarks.shared.visible(file.saveMark,value:file.saveValue,revision:auth.authenticationRevision)
        Button {
            communityTap(file.saveMark,value:file.saveValue,auth:auth,issue:{ issue = $0 }) { on in
                let result = try await APIClient.shared.favoriteResource(file,enabled:on)
                guard result.id == file.id, result.circleId == file.circleId else { throw ToolIssue("文件状态已变更，请刷新。") }
                return result.saveValue
            }
        } label: {
            ReactionMark(symbol:mark.on ? "bookmark.fill" : "bookmark",size:17)
                .foregroundStyle(mark.on ? UniColor.link : UniColor.secondary)
                .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(TactileButton()).accessibilityLabel(mark.on ? "取消收藏文件" : "收藏文件")
            .accessibilityIdentifier("circle.file.save.\(file.id)")
            .channelAlert($issue)
    }
}

private extension AuthStore {
    @MainActor func contactForFile(_ file: ChannelFile) -> ChannelFileContact? {
        guard isAuthenticated, !resolvingCircleAccess, let school = profile?.schoolId, school > 0 else { return nil }
        return ChannelFileContact(file:file,viewer:profile?.id)
    }
}

private struct FileContactRequest: Identifiable {
    let id = UUID()
    let scope: String
    let target: ChannelFileContact
}

struct ResourceInquiryButton: View {
    let file: ChannelFile
    var inline = false
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var request: FileContactRequest?

    var body: some View {
        if let action = auth.contactForFile(file) {
            let inquiry = Button {
                guard request == nil, phase == .active else { return }
                request = FileContactRequest(scope:auth.circleAccessScope,target:action)
            } label: {
                HStack(spacing:8) {
                    if request != nil { UniBusy().controlSize(.small) }
                    Label(request == nil ? action.label : "正在核对文件…",systemImage:action.inbox == nil ? "bubble.left" : "bubble.left.and.bubble.right")
                        .font(.subheadline.weight(.medium))
                }.frame(maxWidth: inline ? nil : .infinity, minHeight: 44).contentShape(Rectangle())
            }
            Group {
                if inline { inquiry.buttonStyle(TactileButton()).foregroundStyle(UniColor.link) }
                else { inquiry.buttonStyle(UniAction()) }
            }
            .tint(UniColor.link)
            .accessibilityHint(action.inbox == nil ? "打开带有这份文件来源的私信草稿，确认后才发送" : "只看与这份文件有关的私信")
            .disabled(request != nil || phase != .active)
            .modifier(FileContactPresenter(file:file,request:$request))
        }
    }
}

/// Attach to the durable file row rather than the transient system menu.
/// Neither the original bytes nor a share URL enter the chat composer.
private struct FileContactPresenter: ViewModifier {
    let file: ChannelFile
    @Binding var request: FileContactRequest?
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var inbox: FileContactRequest?
    @State private var conversation: ConversationView?
    @State private var issue: String?

    func body(content: Content) -> some View {
        content
            .task(id:request?.id) {
                if let request { await prepare(request) }
            }
            .fullScreenCover(item:$conversation) { MessagesView(initialConversation:$0).environment(auth) }
            .fullScreenCover(item:$inbox) { checked in
                if checked.scope == auth.circleAccessScope, checked.target == auth.contactForFile(file),
                   let source = checked.target.inbox {
                    SchoolSheet {
                        SourceInbox(type:source.type,id:source.id)
                            .safeAreaInset(edge:.top,spacing:0) {
                                if phase == .active {
                                    Label(file.title,systemImage:"doc.text")
                                        .font(.subheadline.weight(.medium)).lineLimit(2)
                                        .frame(maxWidth:.infinity,alignment:.leading)
                                        .padding(.horizontal,18).padding(.vertical,10).background(UniColor.surface)
                                }
                            }
                    }.environment(auth)
                } else { CampusPageUnavailable("这份资料已不可用") }
            }
            .channelAlert($issue)
            .onChange(of:auth.circleAccessScope) { _,_ in clear() }
            .onChange(of:auth.contactForFile(file)) { _,_ in clear() }
            .onChange(of:phase) { _,next in if next == .background { clear() } }
            .onCampusBlock(auth) { _ in clear() }
            .onReceive(NotificationCenter.default.publisher(for:.channelsChanged)) { event in
                if event.object == nil || event.object as? Int64 == file.circleId { clear() }
            }
    }

    private func clear() {
        request = nil
        inbox = nil
        conversation = nil
        issue = nil
    }

    private func prepare(_ token: FileContactRequest) async {
        let target = token.target
        func current() -> Bool {
            !Task.isCancelled && token.id == request?.id && phase == .active &&
                token.scope == auth.circleAccessScope && auth.contactForFile(file) == target
        }
        defer { if token.id == request?.id { request = nil } }
        guard current() else { return }
        do {
            let fresh = try await APIClient.shared.channelFile(circle:target.circleID,file:target.fileID)
            guard current() else { return }
            guard auth.contactForFile(fresh) == target else {
                issue = "文件或上传者已变化，请重新打开文件。"
                return
            }
            guard let inquiry = target.inquiry else {
                inbox = token
                return
            }
            let draft = try await APIClient.shared.createConversation(peerUid:inquiry.authorUID,source:inquiry.source)
            guard current() else { return }
            conversation = try inquiry.verified(draft)
        } catch {
            guard current() else { return }
            issue = GroupTimeline.denied(error)
                ? "当前无法访问这份文件或联系上传者。"
                : (target.inbox != nil ? "暂时无法核对文件，请稍后重试。" : "暂时无法带上这份文件，未发送消息。请稍后重试。")
        }
    }
}

/// Keep the format legible even with colour differentiation disabled.
struct ChannelFileIcon: View {
    let fileExtension: String
    var small = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Canvas { context, size in
                let w = size.width, h = size.height, fold = w * 0.30
                var sheet = Path()
                sheet.move(to: CGPoint(x: 0, y: 0))
                sheet.addLine(to: CGPoint(x: w - fold, y: 0))
                sheet.addLine(to: CGPoint(x: w, y: fold))
                sheet.addLine(to: CGPoint(x: w, y: h))
                sheet.addLine(to: CGPoint(x: 0, y: h))
                sheet.closeSubpath()
                context.fill(sheet, with: .color(UniColor.link.opacity(0.09)))
                context.stroke(sheet, with: .color(UniColor.link.opacity(0.32)), lineWidth: 1)
                var corner = Path()
                corner.move(to: CGPoint(x: w - fold, y: 0))
                corner.addLine(to: CGPoint(x: w - fold, y: fold))
                corner.addLine(to: CGPoint(x: w, y: fold))
                corner.closeSubpath()
                context.fill(corner, with: .color(UniColor.link.opacity(0.32)))
                for (line, length) in [0.48, 0.76, 0.62].enumerated() {
                    let y = h * 0.23 + CGFloat(line) * 5
                    let rule = CGRect(x: 7, y: y, width: (w - 12) * CGFloat(length), height: 1.5)
                    context.fill(Path(roundedRect: rule, cornerRadius: 0.75), with: .color(UniColor.link.opacity(0.65)))
                }
            }
            Text(fileExtension.uppercased())
                .font(.system(size: small ? 10 : 11, weight: .bold, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.72)
                .foregroundStyle(UniColor.link).padding(.leading, 7).padding(.bottom, 6)
        }
        .frame(width: small ? 37 : 45, height: small ? 46 : 55)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .accessibilityHidden(true)
    }
}

private extension ChannelFile {
    var titleMatchesFileName: Bool {
        title.channelText == fileName || title.channelText == (fileName as NSString).deletingPathExtension
    }
}

struct ChannelFileByline: View {
    let file: ChannelFile
    let byteCount: Int
    let caption: String
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 8) {
            layout {
                HStack(spacing: 10) {
                    if !type.isAccessibilitySize {
                        UniAvatar(url: file.author.avatarUrl, name: file.author.nickname, size: 38, shape: .circle)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.author.nickname).font(.subheadline.weight(.semibold))
                            .foregroundStyle(UniColor.ink)
                        Text(metadata).font(.caption).foregroundStyle(UniColor.secondary)
                            .accessibilityLabel(file.titleMatchesFileName ? file.fileName + "，" + metadata : metadata)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ResourceInquiryButton(file: file, inline: true).layoutPriority(1)
            }
            if !file.titleMatchesFileName {
                Text(file.fileName).font(.footnote).foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }

    private var metadata: String {
        [file.fileExtension.uppercased(), RoomDocumentCard.size(byteCount), caption, RelativeTime.text(from: file.createdAt)]
            .filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }
}

struct ChannelFileLink: View {
    let file: ChannelFile
    var small = false
    var showPreviewLabel = false
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var type
    @State private var request: UUID?
    @State private var output: ToolOutput?
    @State private var fetching = false
    @State private var issue: String?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Button { Task { await load() } } label: {
            HStack(spacing: 12) {
                ChannelFileIcon(fileExtension:file.fileExtension,small:small)
                VStack(alignment: .leading, spacing: 5) {
                    Text(file.title).font(small ? .subheadline.weight(.semibold) : .headline)
                        .lineLimit(type.isAccessibilitySize ? nil : 2)
                    let bytes = RoomDocumentCard.size(file.sizeBytes)
                    if file.titleMatchesFileName {
                        Text(file.fileExtension.uppercased() + "  ·  " + bytes)
                            .font(.caption).foregroundStyle(UniColor.tertiary)
                            .accessibilityLabel(file.fileName + "，" + bytes)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Text(file.fileName + "  ·  " + bytes).fixedSize()
                            VStack(alignment: .leading, spacing: 3) {
                                Text(file.fileName).lineLimit(type.isAccessibilitySize ? nil : 2).truncationMode(.middle)
                                Text(bytes).monospacedDigit()
                            }
                        }.font(.caption).foregroundStyle(UniColor.tertiary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if fetching { UniBusy().controlSize(.small) }
                else if showPreviewLabel && type < .xxLarge {
                    HStack(spacing: 4) {
                        Text("预览").font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }
                    .fixedSize().foregroundStyle(UniColor.link).accessibilityHidden(true)
                }
                else if !type.isAccessibilitySize {
                    Image(systemName:small ? "chevron.right" : "doc.text.magnifyingglass")
                        .foregroundStyle(small ? UniColor.secondary : UniColor.link).font(.subheadline)
                }
            }.multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.99)).disabled(fetching || scene != .active)
        .animation(still ? nil : UniMotion.feedback,value:fetching)
        .accessibilityIdentifier("circle.file.\(file.id)")
        .accessibilityHint("打开文件预览，可收藏或保存副本")
        .fullScreenCover(item: $output) { result in
            ToolResult(output:result,heading:"共享文件",channel:file)
                .environment(auth)
        }
        .onChange(of: auth.circleAccessScope) { _, _ in conceal() }
        .onChange(of: scene) { _, phase in if phase == .background { conceal() } }
        .onCampusBlock(auth) { _ in conceal() }
        .onReceive(NotificationCenter.default.publisher(for: .channelsChanged)) { event in
            if event.object == nil || event.object as? Int64 == file.circleId { conceal() }
        }
        .channelAlert($issue)
    }

    private func conceal() {
        request = nil
        output = nil
        fetching = false
        issue = nil
    }

    private func load() async {
        guard !fetching, scene == .active, !auth.resolvingCircleAccess else { return }
        let identity = auth.circleAccessScope
        let current = UUID()
        request = current
        fetching = true
        defer { if request == current { fetching = false; request = nil } }
        do {
            let data = try await APIClient.shared.resourceData(file)
            guard request == current, identity == auth.circleAccessScope, scene == .active else { return }
            let item = file
            let next = try await Task.detached(priority: .userInitiated) {
                var text: String?
                var caption = ""
                if item.fileExtension == "pdf" {
                    guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
                        throw ToolIssue("文件已加密或不完整，暂时无法预览")
                    }
                    caption = "\(pdf.pageCount) 页"
                } else {
                    guard let full = String(data: data, encoding: .utf8) else { throw ToolIssue("文件编码错误") }
                    text = full
                }
                return ToolOutput(name: item.fileName, data: data, caption: caption, previewText: text)
            }.value
            if request == current && identity == auth.circleAccessScope && scene == .active && !Task.isCancelled {
                output = next
            }
        } catch {
            if request == current && identity == auth.circleAccessScope && scene != .background && !Task.isCancelled {
                issue = (error as? LocalizedError)?.errorDescription ?? "下载失败，请确认文件仍然存在且你仍是圈内成员。"
            }
        }
    }
}

struct ChannelFileCard: View {
    let file: ChannelFile
    let attach: () -> Void
    let deleted: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var size
    @State private var report = false
    @State private var attaching = false
    @State private var remove = false
    @State private var contact: FileContactRequest?
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ChannelFileLink(file: file, showPreviewLabel: true)
            if let text = file.description, !text.channelText.isEmpty {
                Text(text).font(.subheadline).foregroundStyle(UniColor.secondary).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack(spacing: 4) {
                UserProfileLink(uid: file.author.uid, name: file.author.nickname) {
                    HStack(spacing: 7) {
                        if !size.isAccessibilitySize {
                            UniAvatar(url: file.author.avatarUrl, name: file.author.nickname, size: 25, shape: .circle)
                        }
                        Text(file.author.nickname).font(.footnote.weight(.medium))
                            .foregroundStyle(UniColor.inkSoft).lineLimit(size.isAccessibilitySize ? nil : 1)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                if !size.isAccessibilitySize {
                    Text("· " + RelativeTime.text(from: file.createdAt))
                        .foregroundStyle(UniColor.tertiary).lineLimit(1)
                }
                Spacer(minLength: 0)
                ChannelSaveButton(file:file)
                UniMenu {
                    if let action = auth.contactForFile(file) {
                        UniMenuOption(action.label, systemImage:"bubble.left.and.bubble.right") {
                            contact = FileContactRequest(scope:auth.circleAccessScope,target:action)
                        }.disabled(contact != nil)
                    }
                    UniMenuOption("附到新话题", systemImage: "paperclip") { attach() }
                    UniMenuOption("附到校园 PO", systemImage: "square.and.pencil") { attaching = true }
                    if auth.profile?.id != file.author.id {
                        UniMenuOption("举报文件", systemImage: "flag") { report = true }
                    }
                    if file.canDelete {
                        UniMenuOption("移除文件", systemImage: "trash", role: .destructive) { remove = true }
                    }
                } label: {
                    Image(systemName:"ellipsis").frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel("文件选项")
            }.font(.caption)
            if size.isAccessibilitySize {
                Text(RelativeTime.text(from: file.createdAt)).font(.footnote).foregroundStyle(UniColor.secondary)
            }
            Divider()
        }
        .modifier(FileContactPresenter(file:file,request:$contact))
        .fullScreenCover(isPresented: $report) { FlagForm(kind: .resource, id: file.id).environment(auth) }
        .fullScreenCover(isPresented: $attaching) {
            ComposeSheet(initialAttachment: .resource(file.circleId, file.id)).environment(auth)
        }
        .confirmationDialog("话题里的附件也会失效，已另存的副本仍会保留。", isPresented: $remove, titleVisibility: .visible) {
            Button("移除文件", role: .destructive) { Task { await erase() } }
            Button("取消", role: .cancel) {}
        }.channelAlert($issue)
    }

    private func erase() async {
        let revision = auth.authenticationRevision
        do {
            try await APIClient.shared.deleteResource(file)
            if revision == auth.authenticationRevision {
                deleted()
                NotificationCenter.default.post(name: .channelsChanged, object: nil)
            }
        } catch { if revision == auth.authenticationRevision { issue = error.localizedDescription } }
    }
}

struct ChannelUpload: View {
    let group: CampusCircle
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var scope: String?
    @State private var discard = false
    @State private var markdown = false
    @State private var fileName = ""
    @State private var data: Data?
    @State private var title = ""
    @State private var summary = ""
    @State private var note = ""
    @State private var choose = false
    @State private var busy = false
    @State private var issue: String?
    private var changed: Bool {
        data != nil || !title.channelText.isEmpty || !summary.channelText.isEmpty || !note.channelText.isEmpty
    }
    private var valid: Bool {
        !busy && phase == .active && scope == auth.circleAccessScope && group.joined && group.mayShare &&
            (1...100).contains(title.channelText.utf16.count) && summary.utf16.count <= 500
            && (markdown ? !note.channelText.isEmpty && note.utf16.count <= 16000 : data != nil)
    }

    var body: some View {
        UniEditor {
            UniChoiceBar("来源", selection:$markdown, [(false,"从设备选择"), (true,"直接写笔记")])
            if !markdown {
                Section {
                    Button {
                        choose = true
                    } label: {
                        VStack(spacing: 9) {
                            Image(systemName: data == nil ? "doc.badge.plus" : "doc.text.fill").font(.title)
                            Text(data == nil ? "选择一份文件" : fileName)
                            if let data { Text(data.toolSize + " · 轻点更换").font(.footnote).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity).padding(.vertical, 18)
                    }
                } footer: { Text("PDF、UTF-8 文本或 Markdown 笔记。每份最多 5 MB，个人共 50 MB。") }
            }
            Section {
                TextField("文件标题", text: $title)
                if markdown {
                    TextField("笔记内容，将保存为 Markdown 文件", text: $note, axis: .vertical).lineLimit(7...22)
                    Text("\(note.utf16.count)/16000").font(.caption.monospacedDigit())
                        .foregroundStyle(note.utf16.count > 16000 ? UniColor.danger : UniColor.secondary)
                }
                TextField("说明、适用范围与来源（可选）", text: $summary, axis: .vertical).lineLimit(2...6)
            } footer: {
                Text("标题 \(title.utf16.count)/100，说明 \(summary.utf16.count)/500。请仅分享有权分发的资料，文件可被其他成员保存。")
            }
            Button { Task { await publish() } } label: {
                if busy { UniBusy() } else { Label("分享到 \(group.name)", systemImage: "arrow.up.doc") }
            }.disabled(!valid)
        }.navigationTitle("共享文件").navigationBarTitleDisplayMode(.inline)
            .onAppear { if scope == nil { scope = auth.circleAccessScope } }
            .onChange(of:auth.circleAccessScope) { _,_ in data = nil; note = ""; dismiss() }
            .overlay { if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
            .toolbar {
                UniTopItem(placement:.cancellationAction) {
                    Button("取消") { if changed { discard = true } else { dismiss() } }.disabled(busy)
                }
            }
            .confirmationDialog("放弃这份资料？",isPresented:$discard,titleVisibility:.visible) {
                Button("放弃",role:.destructive) { dismiss() }
                Button("继续编辑",role:.cancel) {}
            } message: { Text("已填写的标题、说明和笔记不会保存。设备上的原文件不变。") }
            .disabled(busy).interactiveDismissDisabled(busy || changed)
            .fileImporter(isPresented: $choose, allowedContentTypes: [.plainText, .pdf, UTType(filenameExtension: "md") ?? .text]) { result in
                switch result {
                case .success(let url): Task { await read(url) }
                case .failure(let error): if (error as? CocoaError)?.code != .userCancelled { issue = error.localizedDescription }
                }
            }.channelAlert($issue)
    }

    private func read(_ url: URL) async {
        guard !busy, scope == auth.circleAccessScope else { return }
        busy = true
        defer { busy = false }
        do {
            guard ["pdf", "txt", "md"].contains(url.pathExtension.lowercased()) else {
                throw ToolIssue("仅支持 PDF、TXT 或 MD")
            }
            let bytes = try await Task.detached {
                let data = try Data.toolInput(url,maxBytes:RoomFile.limit)
                _ = try ChannelDocument.validate(name:url.lastPathComponent,bytes:data)
                return data
            }.value
            guard scope == auth.circleAccessScope, !Task.isCancelled, phase != .background else { return }
            if title.isEmpty || title == (fileName as NSString).deletingPathExtension {
                title = url.deletingPathExtension().lastPathComponent
            }
            fileName = url.lastPathComponent
            data = bytes
        } catch { issue = error.localizedDescription }
    }

    private func publish() async {
        guard valid else { return }
        busy = true
        defer { busy = false }
        let identity = auth.circleAccessScope
        do {
            let current = try await APIClient.shared.campusCircle(group.id)
            guard identity == auth.circleAccessScope, phase == .active, !Task.isCancelled else { return }
            guard current.id == group.id && current.joined && current.mayShare else {
                throw ToolIssue("当前已无上传权限，请返回圈子重新确认。")
            }
            let file = markdown ? ChannelDocument.noteName(title.channelText) : fileName
            guard let bytes = markdown ? Data(note.utf8) : data else { return }
            let saved = try await APIClient.shared.uploadResource(circle:group.id,title:title.channelText,
                                                  description:summary.channelText,name:file,data:bytes)
            if identity == auth.circleAccessScope, saved.author.id == auth.profile?.id {
                NotificationCenter.default.post(name: .channelsChanged, object: nil)
                dismiss()
            }
        } catch { if identity == auth.circleAccessScope { issue = error.localizedDescription } }
    }
}
