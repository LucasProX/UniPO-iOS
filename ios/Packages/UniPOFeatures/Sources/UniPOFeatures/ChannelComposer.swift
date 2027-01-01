import SwiftUI
import PhotosUI
import UniPOCore
import UniPOUI

/// Opening the draft and showing its preview require the same live access.
@MainActor
enum ChannelDraftAccess {
    static func checked(_ scope: DiscussionDraft.Scope, current: @MainActor () -> Bool) async throws -> (CampusCircle, ChannelTopic?) {
        let api = APIClient.shared
        guard current() else { throw CancellationError() }
        let membership = try await api.campusCircle(scope.circle)
        guard current() else { throw CancellationError() }
        guard membership.id == scope.circle, membership.joined else {
            throw ToolIssue("当前身份尚未加入这个兴趣圈。")
        }
        guard scope.parent > 0 else { return (membership,nil) }
        let topic = try await api.channelTopic(scope.circle, id:scope.parent)
        guard current() else { throw CancellationError() }
        guard topic.id == scope.parent, topic.circleId == scope.circle, topic.parentId == nil else {
            throw ToolIssue("该话题已不可见。")
        }
        guard topic.repliesLocked != true || membership.manages else {
            throw ToolIssue("话题已关闭回复。")
        }
        return (membership,topic)
    }
}

struct ChannelComposer: View {
    private let circle: Int64
    private let parentID: Int64?
    private let initialRoom, initialFile, initialReply: Int64?
    private let resuming: DiscussionDraft.Scope?
    private let standalone: Bool
    private let sent: (ChannelTopic) -> Void

    init(group: CampusCircle, room: ChannelSection? = nil, attachment: ChannelFile? = nil,
         parent: ChannelTopic? = nil, replying: ChannelTopic? = nil, standalone: Bool = false,
         sent: @escaping (ChannelTopic) -> Void) {
        circle = group.id
        parentID = parent?.id
        initialRoom = room?.circleId == group.id ? room?.id : nil
        initialFile = attachment?.circleId == group.id ? attachment?.id : nil
        initialReply = replying?.circleId == group.id && replying?.parentId == parent?.id ? replying?.id : nil
        self.standalone = standalone
        resuming = nil
        self.sent = sent
    }

    init(resuming scope: DiscussionDraft.Scope) {
        circle = scope.circle
        parentID = scope.parent > 0 ? scope.parent : nil
        initialRoom = nil
        initialFile = nil
        initialReply = nil
        resuming = scope
        standalone = true
        sent = { _ in }
    }

    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var draft = DiscussionDraft()
    @State private var editor: DiscussionStorage.Editor?
    @State private var stored: DiscussionDraft?
    @State private var sequence = 0
    @State private var abandon = false
    @State private var sections: [ChannelSection] = []
    @State private var recipient: ChannelTopic?
    @State private var alternateRecipient: ChannelTopic?
    private var labels: [String] { CampusLabels.split(draft.labelText ?? "") }
    @State private var file: ChannelFile?
    @State private var requested = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var issue: String?
    @State private var recovered = false
    @State private var ready = false
    @State private var canManage = false
    @State private var busy = false
    @State private var sendingPhotos = false
    @State private var finished = false
    @State private var discard = false
    @State private var storageWarning: String?
    @State private var draftScope: DiscussionDraft.Scope?
    @State private var draftIdentity: String?
    @State private var owner: TeamViewer?
    @State private var group: CampusCircle?
    @State private var parent: ChannelTopic?
    @State private var verified = false
    @State private var accessIssue: String?
    @State private var checkID = UUID()
    @State private var refresh = 0

    private var watch: String { "\(auth.circleAccessScope):\(phase == .active):\(requested):\(refresh)" }
    private var visible: Bool { phase == .active && verified && ready && currentDraft && !finished }

    private var scope: DiscussionDraft.Scope? {
        guard auth.isAuthenticated, !auth.resolvingCircleAccess,
              let owner = auth.profile?.id, let school = auth.profile?.schoolId else { return nil }
        let target = DiscussionDraft.Scope(server: AppConfig.apiBaseURL, owner: owner, school: school,
                                           circle: circle, parent: parentID)
        return resuming == nil || resuming == target ? target : nil
    }
    private var currentDraft: Bool {
        draftScope != nil && draftScope == scope && draftIdentity == auth.circleAccessScope
    }
    private var unsaved: Bool {
        ready && !finished && currentDraft && stored != (draft.empty ? nil : draft)
    }
    private var allowed: [ChannelSection] { sections.filter { canManage || !$0.announcementsOnly } }
    private var missingRoom: Bool {
        parentID == nil && draft.section != nil && !allowed.contains { $0.id == draft.section }
    }
    private var valid: Bool {
        !busy && visible && !missingRoom && editor != nil
            && draftScope?.matches(file:file,requested:draft.file) == true
            && !draft.body.channelText.isEmpty && (parentID != nil || !draft.title.channelText.isEmpty) && draft.wellFormed
            && CampusLabels.issue(labels) == nil && (draft.replyTo == nil || draft.replyTo == recipient?.id)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if phase != .active {
                    Color.clear
                } else if visible {
                    if recovered {
                        HStack {
                            Label("已恢复本机草稿", systemImage: "doc.badge.clock")
                            Spacer()
                            Button("清空", role: .destructive) { discard = true }
                        }.font(.footnote)
                    }
                    destination
                    if let alternateRecipient {
                        Button("改为回复 \(alternateRecipient.author.nickname)") {
                            recipient = alternateRecipient
                            draft.replyTo = alternateRecipient.id
                            self.alternateRecipient = nil
                        }.font(.subheadline.weight(.medium))
                        Text("保留了原草稿的回复对象。切换前请确认内容合适。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    if parentID == nil {
                        TextField("话题标题", text: $draft.title, axis: .vertical)
                            .font(.title3.weight(.semibold)).lineLimit(1...4)
                        UniWritingMeter("标题", text: draft.title, limit: 100, quiet: true)
                    }
                    TextField(parentID == nil ? "和圈内同学聊聊…" : "写下回复…", text: $draft.body, axis: .vertical)
                        .font(.body).lineLimit(4...16).frame(minHeight: 105, alignment: .topLeading)
                    if parentID == nil {
                        TextField("# 自定义标签（选填，空格分隔）", text: Binding(
                            get: { draft.labelText ?? "" }, set: { draft.labelText = $0 }
                        ), axis: .vertical).font(.subheadline).lineLimit(1...5).autocorrectionDisabled()
                        if let warning = CampusLabels.issue(labels) {
                            Text(warning).font(.caption).foregroundStyle(UniColor.danger)
                        }
                    }
                    tray
                    attached
                    HStack(spacing: 9) {
                        Text("仅圈内可见").font(.footnote).foregroundStyle(UniColor.secondary)
                        Spacer(minLength: 0)
                        UniWritingMeter("正文", text: draft.body, limit: 2400)
                    }
                    if let storageWarning { Text(storageWarning).font(.footnote).foregroundStyle(UniColor.danger) }
                    else { Text("未发送的文字和图片自动保存在这台设备上。").font(.footnote).foregroundStyle(.secondary) }
                } else if let accessIssue {
                    UniErrorState(accessIssue) { recheck() }
                } else { UniBusy("正在核对圈子权限…").frame(maxWidth: .infinity) }
            }.padding(18)
        }
        .disabled(busy).scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if visible && sendingPhotos {
                UniPhotoTransfer(ready: draft.pictures.filter { $0.uploaded != nil }.count,
                                 total: draft.pictures.count)
                    .padding(.horizontal, 18).padding(.vertical, 9).background(UniColor.surface)
            }
        }
        .background(UniColor.surface).tint(UniColor.link)
        .navigationTitle(parentID == nil ? "发话题" : "参与讨论").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if standalone || unsaved || busy {
                UniTopItem(placement:.cancellationAction) {
                    Button(standalone ? "关闭" : "返回") {
                        if unsaved { Task { await leave() } }
                        else { dismiss() }
                    }.disabled(busy)
                    .accessibilityIdentifier("circle.compose.close")
                }
            }
            UniTopItem(placement: .confirmationAction) {
                if busy { UniBusy() }
                else if visible { Button(parentID == nil ? "发布" : "回复") { Task { await send() } }.disabled(!valid) }
            }
        }
        .managesSchoolClose(standalone || busy || unsaved)
        .interactiveDismissDisabled(busy || unsaved)
        .uniBackProtected(busy || unsaved)
    }

    private var observedContent: some View {
        content
        .task(id: watch) { await restore() }
        .task(id: draft) {
            guard unsaved, !busy, let scope = draftScope else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled && !busy { await persist(scope) }
        }
        .onDisappear { verified = false; checkID = UUID(); flush() }
        .onChange(of: auth.circleAccessScope) { _,_ in
            requested = false
            if let owner, owner != TeamViewer(auth) {
                verified = false
                checkID = UUID()
                flush()
                dismiss()
            }
        }
        .onChange(of:phase) { _,next in
            if next != .active {
                verified = false
                checkID = UUID()
                discard = false
                abandon = false
            }
            if next == .background { requested = false; flush() }
            if next == .active && finished { dismiss() }
        }
        .onCampusBlock(auth) { _ in recheck() }
        .onReceive(NotificationCenter.default.publisher(for:.channelsChanged)) { event in
            if event.object == nil || (event.object as? Int64) == circle { recheck() }
            if let change = event.object as? ChannelStreamChange, case .deleted(let topic) = change,
               topic.circleId == circle, topic.id == parentID || topic.id == draft.replyTo { recheck() }
        }
        .onChange(of: photos) { _, values in
            if !values.isEmpty { Task { await importPhotos(values) } }
        }
    }

    @State private var publication: SentPublication?

    var body: some View {
        if let publication { PublicationLanding(receipt: publication, host: standalone ? .standalone : .pushed) }
        else { editorPage }
    }

    private var editorPage: some View {
        observedContent.fullScreenCover(isPresented: $requested) {
            SchoolSheet {
                if currentDraft, let owner {
                    FileChooser(circle:circle, viewer:owner) { value in
                        guard currentDraft, phase == .active, value.circleId == circle, value.id > 0 else { return }
                        file = value
                        draft.file = value.id
                        requested = false
                    }
                } else {
                    UniFeedback("身份已变化",systemImage:"lock",description:Text("请返回后重新打开文件列表。"))
                }
            }.environment(auth)
        }
        .uniConfirmationDialog("清除这条草稿？", isPresented: $discard, titleVisibility: .visible) {
            Button("清除本机草稿", role: .destructive) {
                draft = DiscussionDraft()
                recipient = nil
                alternateRecipient = nil
                recovered = false
                file = nil
            }
            Button("取消", role: .cancel) {}
        }
        .uniConfirmationDialog("当前修改未能保存",isPresented:$abandon,titleVisibility:.visible) {
            Button("放弃未保存的修改并返回",role:.destructive) { finished = true; dismiss() }
            Button("继续编辑",role:.cancel) {}
        } message: { Text(storageWarning ?? "请先检查草稿是否已保存。") }
        .uniAlert("未完成操作", isPresented: Binding(get: { issue != nil && visible },
                                     set: { if !$0 { issue = nil } })) {
            Button("知道了") {}
        } message: { Text(issue ?? "") }
    }

    @ViewBuilder
    private var destination: some View {
        if let parent {
            HStack(spacing: 10) {
                if let recipient {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("回复 \(recipient.author.nickname)", systemImage: "arrowshape.turn.up.left")
                            .font(.subheadline.weight(.medium))
                        Text(recipient.content).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                } else if draft.replyTo != nil {
                    Text("原回复已不可见，取消后可直接回复话题。").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Label(parent.title, systemImage: "arrowshape.turn.up.left").font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
                }
                if draft.replyTo != nil {
                    Spacer()
                    UniBarButton(.clear, title: "取消回复") { draft.replyTo = nil; recipient = nil }
                        .buttonStyle(TactileButton()).foregroundStyle(UniColor.secondary)
                }
            }
        } else {
            HStack {
                Text(group?.name ?? "兴趣圈").font(.headline).lineLimit(1)
                Spacer()
                UniMenu {
                    UniMenuOption("综合", systemImage: "bubble.left.and.bubble.right") { draft.section = nil }
                        .accessibilityAddTraits(draft.section == nil ? .isSelected : [])
                    ForEach(allowed) { value in
                        UniMenuOption(value.name, systemImage: value.announcementsOnly ? "megaphone" : "bubble.left.and.bubble.right") { draft.section = value.id }
                            .accessibilityAddTraits(draft.section == value.id ? .isSelected : [])
                    }
                } label: {
                    Label("频道 · " + (allowed.first { $0.id == draft.section }?.name ?? (missingRoom ? "重新选择频道" : "综合")),
                          systemImage: "bubble.left.and.bubble.right").font(.subheadline.weight(.medium))
                        .foregroundStyle(missingRoom ? UniColor.danger : (group?.accent ?? UniColor.link))
                }
            }
        }
    }

    private var tray: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 82, maximum: 115), spacing: 9)], spacing: 9) {
            ForEach(draft.pictures) { picture in
                UniMenu {
                    UniMenuOption("移到最前", systemImage: "arrow.up.to.line") {
                        guard currentDraft, ready, !busy else { return }
                        PhotoListEdit.cover.apply(to: &draft.pictures, id: picture.id)
                    }
                    UniMenuOption("移除图片", systemImage: "trash", role: .destructive) {
                        guard currentDraft, ready, !busy else { return }
                        PhotoListEdit.remove.apply(to: &draft.pictures, id: picture.id)
                    }
                } label: {
                    Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                        if let image = UIImage(data: picture.bytes) { Image(uiImage: image).resizable().scaledToFill() }
                    }.clipShape(RoundedRectangle(cornerRadius: 12))
                }.accessibilityLabel("管理图片")
            }
            if draft.pictures.count < 9 {
                PhotosPicker(selection: $photos, maxSelectionCount: 9 - draft.pictures.count,
                             selectionBehavior: .ordered, matching: .images) {
                    UniColor.paper.aspectRatio(1, contentMode: .fit)
                        .overlay {
                            VStack(spacing: 6) {
                                Image(systemName:"photo.badge.plus").font(.title2).foregroundStyle(UniColor.link)
                                Text("\(draft.pictures.count)/9").font(.caption.monospacedDigit())
                            }.foregroundStyle(.secondary)
                        }.clipShape(RoundedRectangle(cornerRadius: 12))
                }.accessibilityLabel("添加图片")
            }
        }
    }

    private var attached: some View {
        HStack(spacing: 9) {
            Button { requested = true } label: {
                if let file {
                    DraftFileLabel(file:file)
                } else {
                    Label(draft.file == nil ? "附上圈内文件" : "未能确认原文件，请重新选择或移除",
                          systemImage:draft.file == nil ? "paperclip" : "exclamationmark.triangle")
                        .foregroundStyle(draft.file == nil ? (group?.accent ?? UniColor.link) : UniColor.danger)
                        .font(.subheadline).multilineTextAlignment(.leading)
                        .frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                }
            }.buttonStyle(.plain)
            if draft.file != nil {
                UniBarButton(.clear, title: "移除文件") { draft.file = nil; file = nil }
                    .buttonStyle(TactileButton()).foregroundStyle(UniColor.secondary)
            }
        }.padding(.horizontal,13).padding(.vertical,8)
        .background(UniColor.paper,in:RoundedRectangle(cornerRadius:13,style:.continuous))
        .animation(still ? nil : UniMotion.change,value:draft.file)
    }

    private func recheck() {
        verified = false
        requested = false
        checkID = UUID()
        refresh += 1
    }

    /// Recheck the destination after another full-screen page or a background
    /// transition. The editing token and unsaved draft belong to this session,
    /// not to the temporary view hierarchy of the file picker.
    @MainActor private func restore() async {
        guard !Task.isCancelled, !finished, !requested, phase == .active else { return }
        let ticket = UUID()
        checkID = ticket
        verified = false
        accessIssue = nil
        let viewer = TeamViewer(auth)
        guard owner == nil || owner == viewer else { return }
        guard !auth.resolvingCircleAccess else { return }
        guard let scope, circle > 0 else {
            accessIssue = "登录身份或学校已变化，请返回草稿箱重新打开。"
            return
        }
        owner = viewer
        let identity = auth.circleAccessScope
        let snapshot = watch
        @MainActor func current() -> Bool {
            !Task.isCancelled && ticket == checkID && snapshot == watch && !finished &&
                viewer == TeamViewer(auth) && scope == self.scope && phase == .active
        }
        let reuse = ready && currentDraft && editor != nil
        do {
            let api = APIClient.shared
            let (membership,checkedParent) = try await ChannelDraftAccess.checked(scope,current:current)
            guard current() else { return }
            let rooms = try await api.sections(circle)
            guard current() else { return }
            guard rooms.allSatisfy({ $0.id > 0 && $0.circleId == circle }) else {
                throw ToolIssue("频道资料已变化，请重新加载。")
            }
            var alternateID = alternateRecipient?.id
            if !reuse {
                let (saved,writer) = try await DiscussionStorage.shared.begin(scope)
                guard current() else { return }
                guard resuming == nil || saved?.empty == false else {
                    throw ToolIssue("这份草稿已移除，请返回草稿箱刷新。")
                }
                ready = false
                draftIdentity = identity
                draftScope = scope
                editor = writer
                stored = saved
                recovered = saved != nil
                sequence = 0
                storageWarning = nil
                issue = nil
                draft = saved ?? DiscussionDraft()
                alternateID = nil
                if saved == nil {
                    if parentID == nil { draft.section = initialRoom }
                    draft.file = initialFile
                }
                if parentID != nil, let initialReply {
                    if let saved, !saved.empty, saved.replyTo != initialReply {
                        alternateID = initialReply
                    } else { draft.replyTo = initialReply }
                }
            }
            func checkedReply(_ key: Int64?) async -> ChannelTopic? {
                guard let key, key > 0, let parentID, current(),
                      let reply = try? await api.channelTopic(circle,id:key),
                      reply.id == key, reply.parentId == parentID, reply.circleId == circle else { return nil }
                return reply
            }
            let reply = await checkedReply(draft.replyTo)
            guard current() else { return }
            let alternate = await checkedReply(alternateID)
            guard current() else { return }
            var attachment: ChannelFile?
            if let key = draft.file, key > 0 {
                let result = try? await api.channelFile(circle:circle,file:key)
                guard current() else { return }
                if scope.matches(file:result,requested:key) { attachment = result }
            }
            group = membership
            parent = checkedParent
            sections = rooms
            canManage = membership.manages
            recipient = reply
            alternateRecipient = alternate
            file = attachment
            ready = true
            verified = true
        } catch {
            if current() { accessIssue = error.localizedDescription }
        }
    }

    private func importPhotos(_ values: [PhotosPickerItem]) async {
        guard !busy, currentDraft, ready, let scope = draftScope else { return }
        let identity = auth.circleAccessScope
        busy = true
        defer { busy = false; photos = [] }
        do {
            for item in values.prefix(9 - draft.pictures.count) {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw ToolIssue("读取图片失败") }
                let jpeg = try await Task.detached { try CampusJPEG.encode(data) }.value
                guard identity == auth.circleAccessScope, self.scope == scope, currentDraft, !Task.isCancelled else { return }
                if !draft.pictures.contains(where: { $0.bytes == jpeg }) { draft.pictures.append(.init(bytes: jpeg)) }
            }
            await persist(scope)
        } catch { if identity == auth.circleAccessScope && self.scope == scope { issue = error.localizedDescription } }
    }

    // Capture both the original editor and its revision before disappearance.
    // Changing schools must never write an old discussion into the new scope.
    private func flush() {
        guard ready, !finished, let editor, stored != (draft.empty ? nil : draft), draft.wellFormed else { return }
        sequence += 1
        let value = draft, order = sequence
        Task { try? await DiscussionStorage.shared.write(value,editor:editor,sequence:order) }
    }

    private func write(_ value: DiscussionDraft, using writer: DiscussionStorage.Editor) async throws {
        sequence += 1
        let order = sequence
        try await DiscussionStorage.shared.write(value,editor:writer,sequence:order)
        guard editor == writer, order == sequence else { return }
        stored = value.empty ? nil : value
        storageWarning = nil
    }

    private func leave() async {
        guard !busy, currentDraft, let scope = draftScope else { return }
        busy = true
        defer { busy = false }
        await persist(scope)
        guard currentDraft else { return }
        if unsaved { abandon = true } else { dismiss() }
    }

    private func persist(_ scope: DiscussionDraft.Scope) async {
        guard currentDraft, self.scope == scope, unsaved, let editor else { return }
        let identity = auth.circleAccessScope
        do {
            try await write(draft,using:editor)
        } catch {
            if currentDraft && identity == auth.circleAccessScope && !Task.isCancelled && !(error is CancellationError) {
                storageWarning = (error as? ToolIssue)?.localizedDescription ?? "草稿未能保存，请检查设备存储空间。"
            }
        }
    }

    private func send() async {
        guard valid, let scope = draftScope, let editor else { return }
        let identity = auth.circleAccessScope
        var pending = draft
        let revision = auth.authenticationRevision
        busy = true
        sendingPhotos = pending.pictures.contains { $0.uploaded == nil }
        defer { busy = false; sendingPhotos = false }
        do {
            try await write(pending,using:editor)
            guard visible, identity == auth.circleAccessScope, pending == draft else { return }
            for n in pending.pictures.indices where pending.pictures[n].uploaded == nil {
                guard visible, identity == auth.circleAccessScope, pending == draft else { return }
                let media = try await APIClient.shared.uploadImage(data:pending.pictures[n].bytes, purpose:"circle", expectedRevision:revision)
                guard currentDraft, identity == auth.circleAccessScope, pending == draft else { return }
                guard media.id > 0 else { throw URLError(.cannotParseResponse) }
                pending.pictures[n].uploaded = media.id
                draft = pending
            }
            try pending.prepare()
            draft = pending
            try await write(pending,using:editor)
            guard visible, identity == auth.circleAccessScope, pending == draft else { return }
            let topic = try await APIClient.shared.postTopic(circle, parent: parentID,
                title: pending.title.channelText, content: pending.body.channelText, section: pending.section, file: pending.file,
                images: pending.uploaded, key: pending.intent, labels: pending.labelText.map(CampusLabels.split), replyTo: pending.replyTo)
            guard scope.acknowledges(topic) else { throw ToolIssue("还未确认发布结果，已保留草稿，请稍后重试。") }
            if self.editor == editor { finished = true }
            try? await DiscussionStorage.shared.eraseSent(pending,editor:editor)
            guard currentDraft, identity == auth.circleAccessScope, self.editor == editor,
                  pending == draft, phase != .background else { return }
            ChannelStreamChange.published(topic).notify()
            sent(topic)
            if parentID == nil { publication = SentPublication(.discussion(circle,topic.id), in: auth) }
            else { dismiss() }
        } catch {
            if currentDraft && identity == auth.circleAccessScope {
                if let api = error as? APIError {
                    switch api {
                    case .unauthorized: recheck()
                    case .server(_,_,let status) where [401,403,404,409].contains(status): recheck()
                    default: break
                    }
                }
                issue = error.localizedDescription
                await persist(scope)
            }
        }
    }
}

private struct DraftFileLabel: View {
    let file: ChannelFile
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing:12) {
            ChannelFileIcon(fileExtension:file.fileExtension,small:true)
            VStack(alignment:.leading,spacing:4) {
                Text(file.title).font(.subheadline.weight(.semibold)).lineLimit(size.isAccessibilitySize ? nil : 2)
                Text(file.fileName).font(.caption).lineLimit(size.isAccessibilitySize ? nil : 1).truncationMode(.middle).foregroundStyle(.secondary)
                Text(file.author.nickname + " · " + RoomDocumentCard.size(Int(file.sizeBytes)))
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
    }
}

private struct FileChooser: View {
    let circle: Int64
    let viewer: TeamViewer
    let choose: (ChannelFile) -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var search = ""
    @State private var mine = false
    @State private var list = CommunityList<ChannelFile>()
    @State private var version = 0
    private var active: Bool {
        phase == .active && viewer == TeamViewer(auth) && auth.isAuthenticated && !auth.resolvingCircleAccess
    }
    private var key: String { "\(auth.circleAccessScope)·\(active)·\(version)·\(mine)·\(search)" }

    var body: some View {
        VStack {
            CommunitySearchField(query: $search, placeholder: "搜索圈内文件").padding(.horizontal, 16)
            UniChoiceBar("范围",selection:$mine,[(false,"全部文件"),(true,"已收藏")])
                .padding(.horizontal,16)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(list.rows) { file in
                        Button { choose(file) } label: {
                            HStack(spacing: 12) {
                                DraftFileLabel(file:file)
                                Image(systemName: "plus.circle").foregroundStyle(UniColor.link)
                            }.padding(.vertical, 14).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider()
                    }
                    CommunityFooter(page: list, empty: "没有相关文件", icon: "folder") { await load(more: $0) }
                }.padding(.horizontal, 17)
            }
        }
        .background(UniColor.surface).tint(UniColor.link)
        .navigationTitle("附上圈内文件").navigationBarTitleDisplayMode(.inline)
        .disabled(!active)
        .accessibilityHidden(!active)
        .opacity(active ? 1 : 0)
        .onCampusBlock(auth) { _ in list.clear(); version += 1 }
        .task(id: key) {
            guard !Task.isCancelled else { return }
            list.clear()
            guard active else { return }
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(220)) }
            if !Task.isCancelled { await load() }
        }
        .refreshable { await load() }
    }

    private func load(more: Bool = false) async {
        guard active, !Task.isCancelled else { return }
        let request = key, text = search.channelText, mode = mine ? "saved" : "all"
        await list.reload(more:more) { cursor in
            guard text.utf16.count <= 60 else { throw ToolIssue("搜索词最多 60 字") }
            let result = try await APIClient.shared.channelResources(circle, search:text, mode:mode, cursor:cursor)
            guard request == key, !Task.isCancelled else { throw CancellationError() }
            guard result.items.allSatisfy({ $0.id > 0 && $0.circleId == circle }) else {
                throw ToolIssue("文件所属圈子已变化，请重试")
            }
            return result
        }
    }
}
