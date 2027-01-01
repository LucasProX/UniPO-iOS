import SwiftUI
import UniPOCore
import UniPOUI

struct PostDetailView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize

    /// 作者编辑后就地换成新内容（F13）。
    @State private var post: PostView

    @State private var discussion = PostDiscussion()
    @State private var showDiscussion = 0
    @State private var reading = ReplyViewport()
    @State private var verifiedFor: String?
    @State private var verifying: UUID?
    @State private var detailProblem: String?
    @State private var retryDetail = 0
    @State private var editor = PostReplyEditor()
    @State private var changingRecipient: RecipientChange?
    @State private var closeRequest: CommentExit?
    private struct CommentExit {
        let identity: String
        let draft: PostReplyEditor.ExitDraft
    }
    private struct RecipientChange: Identifiable {
        let id = UUID()
        let target: Int64?
        let intent: String
    }
    @State private var landed = false
    @State private var glow: Int64?
    let highlight: Int64?
    let startAtComments: Bool
    private var commentText: String { editor.content }
    @State private var liked: Bool
    @State private var favorited: Bool
    @State private var likeCount: Int
    @State private var favoriteCount: Int
    @State private var commentCount: Int
    @State private var isLoading = true
    @State private var isSending = false
    @State private var commentReceipt = 0
    @State private var errorMessage: String?
    @State private var copiedComment: SocialCopy?
    @State private var startedConversation: ConversationView?
    @State private var conversationOwnerID: Int64?
    @State private var chatRequest: ChatRequest?
    private struct ChatRequest {
        let id = UUID()
        let owner: String
        let userID: Int64
        let postID: Int64
        let author: String
        let wallVersion: Int?
        let peer: String
    }
    @State private var commentError: String?
    @State private var commentRequestID: UUID?
    private var commentIntentKey: String { editor.intent }
    @State private var commentsLoadID: UUID?
    @State private var commentListProblem: String?
    @State private var sentCommentID: Int64?
    @State private var wallAction: WallChoice?
    @State private var deciding = false
    @Environment(\.scenePhase) private var phase
    private var replyTarget: CommentView? { discussion.find(editor.parent)?.comment }
    private var recipientLabel: String {
        if isLoading { return "核对回复对象…" }
        if commentListProblem != nil { return "暂时无法核对回复对象，请重试" }
        return replyTarget.map { "回复 @" + $0.author.nickname } ?? "还未找到回复对象"
    }
    @State private var commentLikes: [Int64: (liked: Bool, count: Int)] = [:]
    @State private var likingComment: Int64?
    @State private var shareItem: ShareItem?
    @State private var reportTarget: ReportTarget?
    private let reviewCaseID: Int64?
    @State private var openReview: ReportCase?
    @State private var reviewSelection: PostReviewRoute?
    @State private var removedFromQueue = false
    @State private var confirmingDelete = false
    @State private var isDeleting = false
    @State private var viewing: ImageViewerTarget?
    @State private var isEditing = false
    @State private var deletingComment: CommentView?
    @FocusState private var commentFocused: Bool

    private let commentLimit = 1_000
    private var identityKey: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0):\(auth.isSessionRecoveryPending)"
    }

    private var currentDetail: Bool { verifiedFor == identityKey && !auth.isSessionRecoveryPending }
    // A saved draft is still an unsent comment. The normal swipe must
    // remain available on a read-only page or with an empty composer.
    private var protectsComment: Bool {
        isSending || (currentDetail && !isPending && editor.exitDraft != nil)
    }
    private var canRecord: Bool {
        currentDetail && post.status == "published" && auth.isAuthenticated && phase == .active
    }

    private let pushed: Bool
    private let returningFromPublication: Bool

    init(post: PostView, highlight: Int64? = nil, startAtComments: Bool = false, pushed: Bool = false,
         returningFromPublication: Bool = false, reviewCaseID: Int64? = nil) {
        self.reviewCaseID = reviewCaseID
        self.returningFromPublication = returningFromPublication
        self.pushed = pushed
        self.highlight = highlight
        self.startAtComments = startAtComments
        _post = State(initialValue: post)
        _liked = State(initialValue: post.liked ?? false)
        _favorited = State(initialValue: post.favorited ?? false)
        _likeCount = State(initialValue: post.likeTotal)
        _favoriteCount = State(initialValue: post.favoriteTotal)
        _commentCount = State(initialValue: post.commentTotal)
    }

    var body: some View {
        if pushed {
            presentation.toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
        } else {
            NavigationStack { presentation }
        }
    }

    private var presentation: some View {
        let request = chatRequest
        return observedDetail
            .task(id: request?.id) {
                if let request { await openChat(request) }
            }
            .onDisappear { chatRequest = nil }
            .fullScreenCover(item: $startedConversation) { conversation in
                MessagesView(initialConversation: conversation)
                    .environment(auth)

            }
            .fullScreenCover(item: $viewing) { target in
                PostImageViewer(urls:target.urls,index:target.index,restricted:target.restricted)
            }
            .fullScreenCover(isPresented: Binding(
                get: { auth.loginRequested },
                set: { auth.loginRequested = $0 }
            )) {
                LoginView()
                    .environment(auth)
            }
            .uniAlert("提示", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("知道了") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private var detailPage: some View {
        Group {
            if currentDetail { detailScroll }
            else if let detailProblem { UniErrorState(detailProblem) { retryDetail += 1 } }
            else { UniLoadingState("正在读取 PO…") }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if currentDetail && !isPending { commentComposer }
        }
        .navigationTitle(post.isLetter ? "校园来信" : "PO 详情")
        .navigationBarTitleDisplayMode(.inline)
        .uniBackProtected(pushed && protectsComment)
        .toolbar {
            if !pushed || protectsComment {
                UniTopItem(placement: .topBarLeading) {
                    UniBarButton(pushed || returningFromPublication ? .back : .close) {
                        guard !isSending else { return }
                        if protectsComment, let draft = editor.exitDraft {
                            commentFocused = false
                            closeRequest = CommentExit(identity: identityKey, draft: draft)
                        } else { dismiss() }
                    }
                    .accessibilityIdentifier(pushed ? "post.unsent.back" : "post.detail.close")
                    .disabled(isSending)
                }
            }
            UniTopItem(placement: .topBarTrailing) {
                UniMenu {
                    UniMenuOption("分享", systemImage: "square.and.arrow.up") {
                        shareItem = ShareItem(text: shareText)
                    }
                    if isMine {
                        UniMenuOption("编辑", systemImage: "square.and.pencil") { isEditing = true }
                        UniMenuOption("删除这条 PO", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    } else {
                        if let openReview, phase == .active { reviewerActions(openReview) }
                        UniMenuOption("举报这条 PO", systemImage: "exclamationmark.bubble") {
                            if auth.isAuthenticated { reportTarget = .post(id: post.id) } else { auth.requireLogin() }
                        }
                        if StudentPlate.visibleUID(post.author.uid) {
                            UniMenuOption("举报作者", systemImage: "person.crop.circle.badge.exclamationmark") {
                                if auth.isAuthenticated {
                                    reportTarget = .user(uid: post.author.uid, name: post.author.nickname)
                                } else { auth.requireLogin() }
                            }
                        }
                    }
                } label: {
                    UniBarGlyph(.more)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("更多操作")
                .disabled(isDeleting || !currentDetail || chatRequest != nil)
            }
        }
    }

    @ViewBuilder private func reviewerActions(_ item: ReportCase) -> some View {
        UniMenuOption(item.status == "PENDING" ? "查看举报并领取" : "查看举报证据",systemImage:"checkmark.shield") {
            reviewSelection = PostReviewRoute(item)
        }
        if item.status == "IN_PROGRESS", let holder = item.assigneeUid, holder == auth.profile?.publicUid {
            let choices = CaseAction.available(for:item)
            if choices.contains(.hideContent) {
                UniMenuOption("隐藏该帖",systemImage:"eye.slash") {
                    reviewSelection = PostReviewRoute(item,action:.hideContent)
                }
            }
            if choices.contains(.deleteContent) {
                UniMenuOption("删除该帖",systemImage:"trash",role:.destructive) {
                    reviewSelection = PostReviewRoute(item,action:.deleteContent)
                }
            }
        }
    }

    private func resolveCommentExit(_ request: CommentExit, keeping: Bool) {
        guard currentDetail, !isSending, phase == .active, request.identity == identityKey,
              editor.resolveExit(request.draft, keeping: keeping) else { return }
        dismiss()
    }

    private var commentExitDialog: some View {
        detailPage
            .interactiveDismissDisabled(protectsComment)
            .uniConfirmationDialog(closeRequest?.draft.isSaved == true ? "评论还没发送" : "本次输入尚未保存，仍然关闭？",
                isPresented: Binding(get: { closeRequest != nil }, set: { if !$0 { closeRequest = nil } }),
                titleVisibility: .visible, presenting: closeRequest) { request in
                if request.draft.isSaved {
                    Button("保留草稿并返回") { resolveCommentExit(request, keeping: true) }
                }
                Button("放弃本次输入", role: .destructive) {
                    resolveCommentExit(request, keeping: false)
                }
                Button("继续写", role: .cancel) {
                    guard phase == .active, currentDetail, !isSending,
                          request.identity == identityKey, editor.exitDraft == request.draft else { return }
                    commentFocused = true
                }
            }
    }

    private var detailDialogs: some View {
        commentExitDialog
            .fullScreenCover(item: $shareItem) { item in
                let identity = identityKey
                let postID = post.id
                CampusCardShare(link: .post(post.id), title: post.title, detail: item.text) {
                    Task { await recordShare(postID, identity: identity) }
                }
            }
            .fullScreenCover(item: $reportTarget) { target in
                ReportSheet(target: target)
            }
            .modifier(PostReportAccess(post:post.id,eligible:currentDetail && !isMine,
                                       requestedCase:reviewCaseID,available:$openReview,selection:$reviewSelection))
            .onChange(of:reviewSelection) { _,next in
                if removedFromQueue && next == nil { dismiss() }
            }
            .fullScreenCover(isPresented: $isEditing) {
                ComposeSheet(editing: post) { updated in post = updated }
                    .environment(auth)
            }
            .uniConfirmationDialog("保留文字并更换回复对象？",isPresented:Binding(
                get:{ changingRecipient != nil },set:{ if !$0 { changingRecipient = nil } }),
                titleVisibility:.visible,presenting:changingRecipient) { change in
                Button(change.target == nil ? "改为直接评论" : "更换回复对象") {
                    guard change.intent == editor.intent, currentDetail, !isSending,
                          change.target == nil || discussion.find(change.target) != nil else { return }
                    editor.reply(to:change.target)
                    commentFocused = true
                }
                Button("继续原回复",role:.cancel) {}
            } message: { change in
                if let id = change.target, let next = discussion.find(id)?.comment {
                    Text("将把已写内容改为回复 @\(next.author.nickname)，确认后仍需手动发送。")
                } else { Text("文字将保留在输入框中，确认后仍需手动发送。") }
            }
            .uniConfirmationDialog("删除这条评论？", isPresented: Binding(
                get: { deletingComment != nil }, set: { if !$0 { deletingComment = nil } }),
                                titleVisibility: .visible, presenting: deletingComment) { comment in
                Button("删除", role: .destructive) { Task { await deleteComment(comment) } }
                Button("取消", role: .cancel) {}
            }
            .uniConfirmationDialog("删除后无法恢复，评论与点赞也会一起隐藏。", isPresented: $confirmingDelete,
                                titleVisibility: .visible) {
                Button("删除", role: .destructive) { Task { await deletePost() } }
                Button("取消", role: .cancel) {}
            }
            .uniConfirmationDialog(wallAction?.label ?? "", isPresented: Binding(
                get: { wallAction != nil }, set: { if !$0 { wallAction = nil } }),
                                titleVisibility: .visible, presenting: wallAction) { choice in
                Button("确定") { Task { await decide(choice) } }
                Button("取消", role: .cancel) {}
            } message: { choice in Text(choice.message) }
    }

    private var verifiedDetail: some View {
        detailDialogs
            .campusVisit(.post(post.id), loaded: canRecord)
            .task(id: canRecord) {
                guard canRecord else { return }
                await APIClient.shared.acknowledgeStream(["P:\(post.id)"], opened: true, revision: auth.authenticationRevision)
            }
            .task(id: "\(identityKey):\(phase == .active):\(retryDetail)") {
                guard phase == .active, !auth.isSessionRecoveryPending else { return }
                let viewer = auth.profile.map { PrivateNotebook.Space(owner: $0.id, school: $0.schoolId ?? 0) }
                editor.bind(post: post.id, viewer: viewer, recovering: auth.isSessionRecoveryPending)
                await refreshWall()
                guard !Task.isCancelled, currentDetail else { return }
                await loadComments()
            }
            .onChange(of: phase) { _, next in
                if next != .active { chatRequest = nil }
                if next == .background { concealDetail() }
            }
            .onCampusBlock(auth) { change in
                concealDetail()
                if change.blocked && post.author.uid == change.uid { dismiss() }
                else { retryDetail += 1 }
            }
    }

    private var observedDetail: some View {
        verifiedDetail
            .onReceive(NotificationCenter.default.publisher(for: .channelsChanged)) { event in
                handleChannelChange(event)
            }
            .onReceive(NotificationCenter.default.publisher(for: .unipoPostDeleted)) { event in
                guard let id = event.object as? Int64 else { return }
                if id == post.id {
                    chatRequest = nil
                    guard !isDeleting else { return }
                    let canReturn = reviewCaseID != nil && !protectsComment
                    concealDetail()
                    if canReturn {
                        removedFromQueue = true
                        if reviewSelection == nil { dismiss() }
                    } else {
                        retryDetail += 1
                    }
                    return
                }
                guard post.attachment?.target == .post(id) else { return }
                concealDetail()
                retryDetail += 1
            }
            .onReceive(NotificationCenter.default.publisher(for: .marketChanged)) { event in
                guard let id = event.object as? Int64, post.attachment?.target == .market(id),
                      phase == .active, currentDetail else { return }
                Task { await refreshWall() }
            }
            .applyingPostMetrics(auth) { change in
                guard change.post == post.id else { return }
                post = change.apply(post)
                if change.signal == .heart { liked = change.value.on; likeCount = change.value.count }
                else { favorited = change.value.on; favoriteCount = change.value.count }
            }
            .onChange(of: identityKey) { _, _ in resetDetailIdentity() }
            .task {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-like-test") {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    toggleLike()
                }
                #endif
            }
    }

    private func resetDetailIdentity() {
        openReview = nil
        reviewSelection = nil
        chatRequest = nil
        changingRecipient = nil
        closeRequest = nil
        if let conversationOwnerID, auth.profile?.id != conversationOwnerID, !auth.isSessionRecoveryPending {
            startedConversation = nil
            self.conversationOwnerID = nil
        }
        wallAction = nil
        deciding = false
        verifiedFor = nil
        verifying = nil
        detailProblem = nil
        discussion.clear()
        reading.cancel()
        sentCommentID = nil
        glow = nil
        commentsLoadID = nil
        commentListProblem = nil
        isLoading = true
        commentRequestID = nil
        commentLikes = [:]
        likingComment = nil
        isSending = false
        errorMessage = nil
        commentError = nil
    }

    private func handleChannelChange(_ event: Notification) {
        guard let card = post.attachment else { return }
        let target = card.target
        if let change = event.object as? ChannelStreamChange {
            switch change {
            case .joined(let id) where target == CampusLink.channel(id):
                if phase == .active && currentDetail { Task { await refreshWall() } }
                return
            case .deleted(let topic) where topic.parentId == nil:
                guard case let .discussion(owner, id)? = target,
                      owner == topic.circleId, id == topic.id else { return }
            default: return
            }
        } else if let circle = event.object as? Int64 {
            switch target {
            case .resource(let owner, _), .discussion(let owner, _), .channel(let owner):
                guard circle == owner else { return }
            default: return
            }
        } else if event.object != nil || !card.privateCircle { return }
        concealDetail()
        retryDetail += 1
    }

    private var detailScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let openReview, phase == .active, reviewCaseID == openReview.id {
                        PostReviewStrip(item:openReview) {
                            commentFocused = false
                            reviewSelection = PostReviewRoute(openReview)
                        }
                    }
                    header
                    bodyContent
                    // 待审核的帖子还不能点赞、收藏、评论，只给作者看正文和审核提示。
                    if !isPending {
                        actions
                        commentsSection.id("po-discussion")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
                .background {
                    if #unavailable(iOS 18.0) {
                        GeometryReader { proxy in
                            Color.clear.preference(key: PostTopEdge.self, value: proxy.frame(in: .named("post.reading")).minY)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .coordinateSpace(name: "post.reading")
            .modifier(PostPullReturn(enabled: pushed && !protectsComment && !commentFocused && viewing == nil && reportTarget == nil))
            .background(UniColor.surface)
            .replyReading(proxy, viewport: $reading) {
                landed = true
                sentCommentID = nil
            }
            .task(id: isLoading) {
                guard !isLoading, commentListProblem == nil, !landed, !isPending else { return }
                guard let highlight else {
                    guard startAtComments else { return }
                    await Task.yield()
                    guard !Task.isCancelled, !landed else { return }
                    landed = true
                    if commentCount == 0 { commentFocused = true }
                    else { proxy.scrollTo("po-discussion", anchor: .top) }
                    return
                }
                if let root = discussion.anchorRoot, discussion.problem(root) != nil {
                    proxy.scrollTo(root,anchor:.top)
                    return
                }
                guard discussion.find(highlight) != nil else {
                    if errorMessage == nil { errorMessage = "原评论已不可见"; landed = true }
                    return
                }
                await Task.yield()
                guard !Task.isCancelled, !landed else { return }
                landed = true
                proxy.scrollTo(highlight, anchor: .top)
                glow = highlight
            }
            .onChange(of:showDiscussion) { _,_ in
                landed = true
                reading.cancel()
                sentCommentID = nil
                withAnimation(reduceMotion ? nil : UniMotion.change) {
                    proxy.scrollTo("po-discussion",anchor:.top)
                }
            }
            .task(id: isLoading ? nil : sentCommentID) {
                guard !isLoading, let id = sentCommentID, discussion.find(id) != nil else { return }
                await Task.yield()
                guard !Task.isCancelled, sentCommentID == id else { return }
                withAnimation(reduceMotion ? nil : UniMotion.change) {
                    proxy.scrollTo(id, anchor: .top)
                }
                glow = id
                sentCommentID = nil
            }
            .task(id: glow) {
                guard glow != nil else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !Task.isCancelled { glow = nil }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            UserProfileLink(uid: post.author.uid, name: post.author.nickname) {
                UniAvatar(url: post.author.avatarUrl, name: post.author.nickname, size: 42, shape: .circle)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(!StudentPlate.visibleUID(post.author.uid))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                PostStudentName(post:post).studentPlates([post.author.uid])
                Text(byline)
                    .uniFont(12).foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if typeSize >= .xxLarge && !post.isLetter { sourceMark }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if typeSize < .xxLarge && !post.isLetter {
                sourceMark.fixedSize(horizontal: true, vertical: false)
            }
            if !isMine && !isPending && StudentPlate.visibleUID(post.author.uid) {
                Button { startChat() } label: {
                    Group {
                        if chatRequest != nil { UniBusy() }
                        else { Image(systemName: "paperplane").font(.system(size: 18, weight: .medium)) }
                    }
                    .foregroundStyle(UniColor.link)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(preserveBusyLabel: true))
                .disabled(chatRequest != nil)
                .accessibilityLabel("私信作者")
                .accessibilityValue(chatRequest == nil ? "" : "正在打开私信")
            }
        }
        .padding(.top, 6).padding(.bottom, 11)
    }

    private var byline: String {
        var parts: [String] = []
        // MailHeading already prints the time next to its stamp.
        if post.isLetter { parts.append("表白墙") }
        else {
            let published = RelativeTime.text(from: post.publishedAt)
            parts.append(published.isEmpty ? RelativeTime.text(from: post.createdAt) : published)
            parts.append(["school": "全校", "college": "学院", "major": "专业"][post.board] ?? "校园")
        }
        // Only the post's own official flag attests to the publishing role.
        if post.official == true { parts.append("校园运营发布") }
        if post.editedAt != nil { parts.append("已编辑") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var sourceMark: some View { PostSourceMark(post:post) }

    /// 单图按原比例完整展示；多图用与卡片相同的宫格，格子是正方形。点任意一张全屏浏览。
    @ViewBuilder
    private func detailImages(_ images: [String], paired: Bool = false) -> some View {
        if images.count == 1, post.anonymous == true {
            Button { viewing = ImageViewerTarget(urls:images,index:0,restricted:true) } label: {
                CampusPrivateThumbnail(path:images[0],pixels:1080,fit:true) {
                    Label("来信配图",systemImage:"lock").foregroundStyle(.secondary)
                }.clipShape(RoundedRectangle(cornerRadius:UniRadius.tile,style:.continuous))
            }.buttonStyle(TactileButton(scale:0.99)).accessibilityLabel("查看图片")
        } else if images.count == 1, let url = AppConfig.absoluteURL(images[0]) {
            Button { viewing = ImageViewerTarget(urls:images,index:0,restricted:post.anonymous == true) } label: {
                // 按原比例展示，高度由图片决定，不能量格子；详情页宽度按 1080 像素一档取。
                RemoteImage(url: url, sizing: .pixels(1080)) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFit()
                    } else if case .failure = phase {
                        Label("点按重新打开图片",systemImage:"photo")
                            .font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth:.infinity,minHeight:120).background(UniColor.mist)
                    } else {
                        RoundedRectangle(cornerRadius: UniRadius.button).fill(UniColor.mist).frame(height: 220)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: paired ? 0 : UniRadius.tile, style: .continuous))
            }
            .buttonStyle(TactileButton(scale: 0.99))
            .accessibilityLabel("查看图片")
        } else {
            let layout = PostMediaGrid.layout(for: min(images.count, PostMediaGrid.maxCells))
            PostMediaGrid(urls: images, spacing: 3, cornerRadius: 13, restricted:post.anonymous == true) { index in
                viewing = ImageViewerTarget(urls:images,index:index,restricted:post.anonymous == true)
            }
            .aspectRatio(CGFloat(layout.columns) / CGFloat(layout.rows), contentMode: .fit)
            .frame(maxWidth: .infinity)
        }
    }

    private var bodyContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            publicationStatus
            if let wall = post.wall, wall.isItem {
                LostItemPanel(wall: wall, title: post.title, text: post.content) {
                    if !post.streamPhotoURLs.isEmpty { detailImages(post.streamPhotoURLs) }
                } actions: {
                    if !isPending { statusPanel(wall) }
                }
                linkedContent
            } else {
                if post.isLetter {
                    MailHeading(post: post, expanded: true)
                } else if !post.title.isEmpty && !post.content.hasPrefix(post.title) {
                    Text(verbatim: post.title).uniFont(19, weight: .semibold)
                        .foregroundStyle(UniColor.ink).lineSpacing(3)
                        .accessibilityAddTraits(.isHeader)
                }
                if !post.content.isEmpty {
                    Text(verbatim: post.content)
                        .uniFont(16).foregroundStyle(UniColor.inkSoft)
                        .lineSpacing(post.isLetter ? 8 : 5)
                        .textSelection(.enabled)
                }
                AuthorSignature(labels: post.authorLabels, compact: false)
                media
                linkedContent
                if let wall = post.wall, !isPending { statusPanel(wall) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var publicationStatus: some View {
        if isMine, post.anonymous == true {
            Label("匿名投递 · 只有你能看见署名",systemImage:"theatermasks")
                .font(.footnote.weight(.medium)).foregroundStyle(UniColor.secondary)
                .accessibilityIdentifier("letter.private.signature")
        }
        if isPending {
            Label("审核中，通过后其他同学才能看到这条 PO", systemImage: "hourglass")
                .accessibilityIdentifier("post.pending")
                .uniFont(13, weight: .semibold)
                .foregroundStyle(UniColor.gold)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(UniColor.gold.opacity(0.1), in: RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
        }
        if post.expired == true {
            Label("已过期，仅供回顾", systemImage: "clock.badge.exclamationmark")
                .font(.subheadline.bold()).foregroundStyle(UniColor.danger)
        } else if let verified = post.verifiedAt, !verified.isEmpty {
            Text("编辑核实于 \(verified)").font(.footnote.bold()).foregroundStyle(UniColor.link)
        }
    }

    // Tags, an author's nameplate and the post's prose are not rule metadata.
    private var needsSourceNote: Bool {
        guard !isPending, !post.isLetter, post.expired != true, post.official != true,
              post.verifiedAt?.isEmpty != false else { return false }
        if post.activeGuide != nil || post.task != nil || post.dontMiss == true { return true }
        if ActivityTime.parse(post.expiresAt) != nil || ActivityTime.parse(post.deadlineAt) != nil { return true }
        if let card = post.visibleAttachment, card.kind == "GUIDE", case .guide? = card.target { return true }
        return false
    }

    @ViewBuilder private var media: some View {
        let images = post.streamPhotoURLs
        if let caption = post.campusPhotoCaption {
            VStack(spacing: 0) {
                detailImages(images, paired: true)
                CampusAttachmentView(card: caption, compact: false, asCaption: true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .uniInsetCard(.peach, radius: 18)
        } else if !images.isEmpty { detailImages(images) }
    }

    @ViewBuilder private var linkedContent: some View {
        if post.hasVisibleLink { PostLinkChips(post: post) }
        PostGuideDoor(post: post)
        if post.campusPhotoCaption == nil, let attachment = post.visibleAttachment {
            CampusAttachmentView(card: attachment, compact: false, onCircleReturn: {
                guard currentDetail, phase == .active, post.visibleAttachment == attachment else { return }
                if attachment.requiresPreviewRefresh { post.attachment = nil }
                Task { await refreshWall() }
            })
        }
        if needsSourceNote {
            Text("同学分享 · 具体要求以原文为准")
                .uniFont(12).foregroundStyle(UniColor.secondary)
        }
    }

    private var actions: some View {
        let heart = ImmediateReactions.shared.resolve(.heart, for: post, revision: auth.authenticationRevision)
        let star = ImmediateReactions.shared.resolve(.save, for: post, revision: auth.authenticationRevision)
        return HStack(spacing: 0) {
            StreamMetric(symbol: "arrowshape.turn.up.right", title: "分享", count: post.shareCount ?? 0) {
                shareItem = ShareItem(text: shareText)
            }.disabled(isDeleting || !currentDetail)
            StreamMetric(symbol: "bubble.right", title: "评论", count: commentCount) {
                if commentCount == 0 { commentFocused = true }
                else { commentFocused = false; showDiscussion &+= 1 }
            }
            StreamMetric(symbol: star.on ? "bookmark.fill" : "bookmark", title: star.on ? "取消收藏" : "收藏",
                         count: star.count, tint: star.on ? UniColor.link : UniColor.tertiary) {
                toggleFavorite()
            }
            StreamMetric(symbol: heart.on ? "heart.fill" : "heart", title: heart.on ? "取消点赞" : "点赞",
                         count: heart.count, tint: heart.on ? UniColor.link : UniColor.tertiary) {
                toggleLike()
            }
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(UniColor.mist).frame(height: 0.8) }
    }

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("评论").uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
                Text("\(commentCount)").uniFont(14, weight: .medium, design: .rounded)
                    .monospacedDigit().foregroundStyle(UniColor.tertiary)
                    .contentTransition(reduceMotion ? .identity : .numericText(value: Double(commentCount)))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("评论 \(commentCount)")
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 15).padding(.bottom, 6)

            if let commentListProblem {
                UniErrorState(commentListProblem) { Task { await loadComments() } }
            } else if isLoading && discussion.roots.isEmpty {
                UniLoadingState("加载评论…")
            } else if discussion.roots.isEmpty && !discussion.hasMore() {
                Text("还没有评论，来说两句")
                    .uniFont(14).foregroundStyle(UniColor.secondary)
                    .padding(.vertical, 18)
            } else {
                ForEach(discussion.roots) { root in
                    commentRow(root, isReply: false)
                        .id(root.id).uniContextMenu { commentMenu(root.comment) }
                    if root.childCount > 0 { branch(root) }
                }
                pageControl(root: 0, remaining: 0)
            }
        }
    }

    // Keep all descendants at one depth. Only the server can supply the name
    // of a referenced comment, including when it belongs to another page.
    @ViewBuilder private func branch(_ root: PostCommentRow) -> some View {
        // A 28 pt avatar centered in its 44 pt target starts under the root text.
        let indent: CGFloat = typeSize.isAccessibilitySize ? 8 : 36
        let replies = discussion.rows(root.id)
        if discussion.expanded.contains(root.id) {
            ForEach(replies) { reply in
                commentRow(reply, isReply: true)
                    .replyOpening(first: reply.id == replies.first?.id, root: root.id, request: reading.pending)
                    .id(reply.id).uniContextMenu { commentMenu(reply.comment) }
                    .padding(.leading, indent)
                    .overlay(alignment: .leading) {
                        if !typeSize.isAccessibilitySize {
                            Rectangle().fill(UniColor.mist).frame(width: 1)
                                .padding(.leading, 17).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }
            pageControl(root: root.id, remaining: root.childCount - replies.count)
                .padding(.leading, indent + 44)
            if replies.count > 2 {
                BranchButton(count: root.childCount, expanded: true) { toggleBranch(root.id) }
                    .padding(.leading, indent + 44)
            } else if replies.isEmpty && !discussion.hasMore(root.id) {
                Text("回复已不可见").font(.footnote).foregroundStyle(UniColor.secondary)
                    .padding(.leading, indent + 44).padding(.bottom, 10)
            }
        }
    }

    @ViewBuilder private func pageControl(root: Int64, remaining: Int) -> some View {
        if discussion.loading(root) {
            UniBusy(root == 0 ? "正在读取评论…" : "正在读取回复…").font(.footnote).frame(minHeight:44)
        } else if let issue = discussion.problem(root) {
            VStack(alignment:.leading,spacing:4) {
                Text(issue).font(.footnote).foregroundStyle(.secondary)
                Button("重试") { Task { await loadMore(root) } }.frame(minHeight:44)
            }
        } else if discussion.hasMore(root) {
            let label = root == 0 ? "查看更多评论" : remaining > 0 ? "再看 \(min(20,remaining)) 条回复" : "查看更多回复"
            Button(label) { Task { await loadMore(root) } }
                .font(.footnote.weight(.semibold)).frame(minHeight:44).foregroundStyle(UniColor.blue)
        }
    }

    private func toggleBranch(_ root: Int64) {
        let closing = discussion.expanded.contains(root)
        landed = true
        sentCommentID = nil
        reading.request(root:root,opening:!closing)
        if closing {
            withAnimation(reduceMotion ? nil : UniMotion.change) { discussion.close(root) }
        } else {
            let scope = identityKey
            Task {
                guard scope == identityKey, currentDetail else { return }
                await discussion.open(root)
                guard scope == identityKey,currentDetail else { return }
                commentCount = discussion.total
            }
        }
    }

    private func loadMore(_ root: Int64) async {
        guard currentDetail else { return }
        let scope = identityKey
        await discussion.more(root)
        guard scope == identityKey,currentDetail,!Task.isCancelled else { return }
        commentCount = discussion.total
        if !landed, let highlight, discussion.find(highlight) != nil {
            landed = true
            sentCommentID = highlight
        }
    }

    /// 长按评论：复制；自己的可以删除（F13），别人的可以举报。
    @ViewBuilder
    private func commentMenu(_ comment: CommentView) -> some View {
        Button("复制", systemImage: "doc.on.doc") {
            copiedComment = SocialCopy.write(comment.content, item: comment.id)
        }
        if auth.isAuthenticated, comment.author.uid == auth.profile?.publicUid {
            Button("删除", systemImage: "trash", role: .destructive) { deletingComment = comment }
        }
        if comment.author.uid != auth.profile?.publicUid {
            Button("举报这条评论", systemImage: "exclamationmark.bubble") {
                if auth.isAuthenticated { reportTarget = .comment(id: comment.id) } else { auth.requireLogin() }
            }
        }
    }

    private func commentRow(_ row: PostCommentRow, isReply: Bool) -> some View {
        let author = row.comment.author
        return HStack(alignment: .top, spacing: 0) {
            UserProfileLink(uid: author.uid, name: author.nickname) {
                UniAvatar(url: author.avatarUrl, name: author.nickname, size: isReply ? 28 : 34, shape: .circle)
                    .frame(width: 44, height: 44, alignment: isReply ? .top : .topLeading)
                    .contentShape(Rectangle())
            }
            .disabled(!StudentPlate.visibleUID(author.uid))
            .accessibilityHidden(true)

            commentReading(row, isReply: isReply)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, isReply ? 6 : 10)
        .padding(.bottom, isReply ? 5 : 0)
        .background {
            if glow == row.id {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(UniColor.blue.opacity(0.09)).padding(.horizontal, -6)
            }
        }
    }

    @ViewBuilder
    private func commentReading(_ row: PostCommentRow, isReply: Bool) -> some View {
        let copy = VStack(alignment: .leading, spacing: 4) {
            commentByline(row)
            commentBody(row)
                .uniFont(isReply ? 14 : 15).foregroundStyle(UniColor.inkSoft)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            acceptance(row, isReply: isReply)
        }
        let stacked = VStack(alignment: .leading, spacing: 2) {
            copy
            commentActions(row, isReply: isReply)
        }
        if isReply, typeSize < .xxLarge, !row.comment.content.contains("\n") {
            // Only share a line if both the byline and the entire reply fit.
            // The fallback restores the complete reading width for longer text.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    copy.fixedSize(horizontal: true, vertical: true)
                    Spacer(minLength: 6)
                    replyButton(row, compact: true)
                    commentHeart(row.comment)
                }
                stacked
            }
        } else {
            stacked
        }
    }

    private func commentBody(_ row: PostCommentRow) -> Text {
        guard !row.missingParent, let name = row.replyToName, !name.isEmpty else {
            return Text(verbatim: row.comment.content)
        }
        var recipient = AttributedString("回复 @" + name + "：")
        recipient.swiftUI.foregroundColor = UniColor.secondary
        recipient.append(AttributedString(row.comment.content))
        return Text(recipient)
    }

    private func commentByline(_ row: PostCommentRow) -> some View {
        let author = row.comment.author
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                          : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 7))
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                UserProfileLink(uid: author.uid, name: author.nickname) {
                    Text(verbatim: author.nickname)
                        .uniFont(13, weight: .semibold).foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }.disabled(!StudentPlate.visibleUID(author.uid))
                if StudentPlate.visibleUID(author.uid) && author.uid == post.author.uid {
                    Text("作者").uniFont(11, weight: .semibold).foregroundStyle(UniColor.link)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(UniColor.link.opacity(0.09), in: RoundedRectangle(cornerRadius: 4))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            if row.missingParent {
                Text("原评论不可见").uniFont(12).foregroundStyle(UniColor.tertiary)
            }
            let time = RelativeTime.text(from: row.comment.createdAt)
            if !time.isEmpty {
                Text(time).uniFont(11).foregroundStyle(UniColor.tertiary)
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                    .copyCompletion($copiedComment, item: row.id)
            }
        }
    }

    @ViewBuilder private func acceptance(_ row: PostCommentRow, isReply: Bool) -> some View {
        let comment = row.comment
        if post.wall?.answerId == comment.id {
            Label("提问者采纳", systemImage: "checkmark.circle.fill")
                .font(.caption.bold()).foregroundStyle(ExchangeColor.green)
        } else if !isReply, !row.missingParent, (comment.parentId ?? 0) == 0, isMine,
                  post.wall?.kind == "QUESTION", let wall = post.wall, wall.active,
                  comment.author.uid != auth.profile?.publicUid {
            Button("采纳回答") { wallAction = WallChoice(action: "ACCEPT", version: wall.version, comment: comment.id) }
                .font(.caption.bold()).disabled(deciding).foregroundStyle(UniColor.link)
                .frame(minHeight: 44)
        }
    }

    private func replyButton(_ row: PostCommentRow, compact: Bool = false) -> some View {
        Button {
            guard auth.isAuthenticated else { auth.requireLogin(); return }
            selectRecipient(row.comment.id)
        } label: {
            Text("回复").uniFont(13, weight: .medium).foregroundStyle(UniColor.secondary)
                .frame(minWidth: 44, minHeight: 44, alignment: compact ? .center : .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton()).disabled(isSending)
        .accessibilityHint("回复 " + row.comment.author.nickname)
    }

    private func commentActions(_ row: PostCommentRow, isReply: Bool) -> some View {
        let canExpand = !isReply && row.childCount > 0
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                replyButton(row)
                if canExpand && typeSize < .xxLarge { disclosure(row) }
                Spacer(minLength: 0)
                commentHeart(row.comment)
            }
            if canExpand && typeSize >= .xxLarge { disclosure(row) }
        }
    }

    private func disclosure(_ root: PostCommentRow) -> some View {
        BranchButton(count: root.childCount, expanded: discussion.expanded.contains(root.id)) {
            toggleBranch(root.id)
        }.id(ReplyLanding.button(root.id))
    }

    private func commentHeart(_ comment: CommentView) -> some View {
        let state = commentLikes[comment.id] ?? (liked: comment.liked ?? false, count: comment.likeCount ?? 0)
        return ReactionButton(selected: state.liked) {
            Task { await toggleCommentLike(comment, current: state) }
        } label: { pulse in
            HStack(spacing: 4) {
                ReactionMark(symbol: state.liked ? "heart.fill" : "heart", size: 15, pulse: pulse)
                if state.count > 0 {
                    MetricDigits(count: state.count).uniFont(12, weight: .medium)
                }
            }
            .animation(reduceMotion ? nil : UniMotion.change, value: state.count > 0)
            .foregroundStyle(state.liked ? UniColor.heart : UniColor.tertiary)
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.92))
        .disabled(likingComment == comment.id)
        .accessibilityLabel(state.liked ? "取消点赞评论" : "点赞评论")
        .accessibilityValue(String(state.count))
    }

    private var commentComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            composerStatus
            HStack(alignment: .bottom, spacing: 8) {
                commentField
                sendButton
            }
            if let commentError {
                Text(commentError)
                    .uniFont(12, weight: .semibold)
                    .foregroundStyle(UniColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("comment.error")
            } else if commentOverLimit {
                Text("评论最多 \(commentLimit) 个字符，请精简后发送")
                    .uniFont(12, weight: .semibold)
                    .foregroundStyle(UniColor.danger)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(UniColor.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(UniColor.mist).frame(height: 0.7).allowsHitTesting(false) }
        .animation(reduceMotion ? nil : UniMotion.change, value: composerExpanded)
        .animation(reduceMotion ? nil : UniMotion.transition, value: editor.parent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comment.composer")
    }

    @ViewBuilder private var composerStatus: some View {
        if let message = editor.issue { Text(message).font(.caption).foregroundStyle(UniColor.gold) }
        if editor.parent != nil {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(recipientLabel)
                        .uniFont(13, weight: .medium)
                        .foregroundStyle(UniColor.link)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if commentLength >= commentLimit - 100 { commentCounter }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if replyTarget == nil && !isLoading {
                    Button("重新核对") {
                        landed = true
                        Task { await loadComments() }
                    }.font(.footnote).frame(minHeight: 44).buttonStyle(TactileButton())
                }
                Button { selectRecipient(nil) } label: {
                    UniBarGlyph(.clear).foregroundStyle(UniColor.tertiary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton()).disabled(isSending)
                .accessibilityLabel("取消回复")
            }
            .transition(reduceMotion ? .identity : .incomingDraft)
        } else if composerExpanded {
            HStack(spacing: 6) {
                Text("参与讨论").uniFont(12, weight: .medium).foregroundStyle(UniColor.secondary)
                Spacer()
                commentCounter
            }
            .transition(.opacity)
        }
    }

    private var commentCounter: some View {
        Text(String(commentLength) + "/" + String(commentLimit))
            .uniFont(12, weight: .medium, design: .rounded).monospacedDigit()
            .foregroundStyle(commentOverLimit ? UniColor.danger : UniColor.tertiary)
            .accessibilityLabel("评论长度 \(commentLength)，上限 \(commentLimit)")
    }

    private var commentField: some View {
        let prompt = editor.parent == nil ? "写下你的想法…" : "写下回复…"
        let edge = commentFocused ? UniColor.link : (contrast == .increased ? UniColor.secondary : Color.clear)
        return TextField("评论内容", text: Binding(get: { editor.content }, set: { editor.text($0) }),
                         prompt: Text(prompt).foregroundColor(UniColor.tertiary), axis: .vertical)
            .uniFont(15).foregroundStyle(UniColor.ink).tint(UniColor.link)
            .lineLimit(1...5)
            .focused($commentFocused)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(UniColor.paper, in: RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous)
                    .strokeBorder(edge, lineWidth: contrast == .increased ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
            .animation(reduceMotion ? nil : UniMotion.feedback, value: commentFocused)
            .disabled(isSending)
            .accessibilityLabel("评论内容")
            .accessibilityHint("最多 \(commentLimit) 个字符")
            .accessibilityIdentifier("comment.input")
            .onChange(of: commentText) { _, _ in commentError = nil }
    }

    private var sendButton: some View {
        Group {
            if !isSending && (commentError != nil || !auth.isAuthenticated) {
                Button {
                    Task { await sendComment() }
                } label: {
                    Text(commentError == nil ? "登录发送" : "重试")
                        .uniFont(14, weight: .semibold)
                        .foregroundStyle(canSendComment ? UniColor.link : UniColor.tertiary)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale: 0.95))
                .disabled(!canSendComment)
            } else {
                SocialSendButton(ready: canSendComment, sending: isSending, receipt: commentReceipt) {
                    Task { await sendComment() }
                }
            }
        }
        .animation(reduceMotion ? nil : UniMotion.feedback, value: canSendComment)
        .accessibilityLabel(isSending ? "正在发送评论" : (auth.isAuthenticated ? "发送评论" : "登录后发送评论"))
        .accessibilityIdentifier("comment.send")
    }

    private var trimmedComment: String {
        commentText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // The API's Java @Size constraint counts UTF-16 code units.
    private var commentLength: Int { trimmedComment.utf16.count }
    private var commentOverLimit: Bool { commentLength > commentLimit }
    private var composerExpanded: Bool { commentFocused || !commentText.isEmpty || commentError != nil }
    private var canSendComment: Bool {
        phase == .active && currentDetail && !isLoading && commentListProblem == nil && !isSending && !trimmedComment.isEmpty &&
        !commentOverLimit && (editor.parent == nil || replyTarget != nil)
    }

    @ViewBuilder
    private func statusPanel(_ wall: WallCard) -> some View {
        if wall.kind == "BUDDY" {
            MeetupTicket(post: post, card: wall, changed: updateStatus) { peer in
                startChat(peer: peer)
            }
            .disabled(chatRequest != nil)
        } else if wall.kind == "QUESTION" {
            AnswerStatus(wall: wall, mine: isMine,
                         accepted: discussion.find(wall.answerId)?.comment.author.nickname, busy: deciding) { action in
                if action == "WRITE" {
                    if auth.isAuthenticated { selectRecipient(nil) }
                    else { auth.requireLogin() }
                } else { wallAction = WallChoice(action: action, version: wall.version) }
            }
        } else {
            LostItemStatus(wall: wall, mine: isMine, busy: deciding) { action in
                if action == "CHAT" { startChat() }
                else { wallAction = WallChoice(action: action, version: wall.version) }
            }
            .disabled(chatRequest != nil)
        }
    }

    private func updateStatus(_ status: WallCard) {
        guard post.wall != status, (post.wall?.version ?? 0) <= status.version else { return }
        post.wall = status
        broadcastMetrics()
    }

    private func concealDetail() {
        chatRequest = nil
        changingRecipient = nil
        closeRequest = nil
        reading.cancel()
        verifiedFor = nil
        verifying = nil
        commentsLoadID = nil
        sentCommentID = nil
        glow = nil
        commentListProblem = nil
        isLoading = true
        commentRequestID = nil
        isSending = false
        discussion.clear()
        post.attachment = nil
        deletingComment = nil
        viewing = nil
    }

    private func refreshWall() async {
        let scope = identityKey
        let request = UUID()
        let previous = post
        verifying = request
        detailProblem = nil
        do {
            var fresh = try await APIClient.shared.post(id: previous.id)
            guard verifying == request, scope == identityKey, !Task.isCancelled else { return }
            guard fresh.id == previous.id, fresh.status == "published" || fresh.status == "pending" else {
                throw ToolIssue("这条 PO 已不可见")
            }
            // A local interaction or edit may have completed while this request was in flight.
            if post.editedAt != previous.editedAt {
                fresh = post
            } else {
                if (post.wall?.version ?? 0) > (fresh.wall?.version ?? 0) { fresh.wall = post.wall }
                if previous.likeCount != post.likeCount || previous.liked != post.liked {
                    fresh.likeCount = post.likeCount
                    fresh.liked = post.liked
                }
                if previous.favoriteCount != post.favoriteCount || previous.favorited != post.favorited {
                    fresh.favoriteCount = post.favoriteCount
                    fresh.favorited = post.favorited
                }
                if previous.commentCount != post.commentCount { fresh.commentCount = post.commentCount }
            }
            post = fresh
            liked = fresh.liked ?? false
            likeCount = fresh.likeTotal
            favorited = fresh.favorited ?? false
            favoriteCount = fresh.favoriteTotal
            commentCount = fresh.commentTotal
            verifiedFor = scope
            if previous != fresh { NotificationCenter.default.post(name: .unipoPostUpdated, object: fresh) }
        } catch {
            guard verifying == request, scope == identityKey, !Task.isCancelled else { return }
            chatRequest = nil
            verifiedFor = nil
            commentsLoadID = nil
            discussion.clear()
            detailProblem = error.localizedDescription
        }
    }

    private func decide(_ choice: WallChoice) async {
        guard isMine, !deciding else { return }
        let scope = identityKey
        deciding = true
        defer { if scope == identityKey { deciding = false } }
        do {
            let status = try await APIClient.shared.decideWall(post.id, action: choice.action,
                                                               version: choice.version, commentID: choice.comment)
            guard scope == identityKey else { return }
            updateStatus(status)
            if choice.action == "ACCEPT" { await loadComments() }
        } catch {
            guard scope == identityKey else { return }
            errorMessage = error.localizedDescription
            await refreshWall()
        }
    }

    // The author, lost item and meetup roster all open the same presentation.
    // Reserve it synchronously, before another button can enqueue a second request.
    private func startChat(peer: String? = nil) {
        guard chatRequest == nil, startedConversation == nil, currentDetail,
              phase == .active, post.status == "published" else { return }
        guard let userID = auth.profile?.id else {
            auth.requireLogin()
            return
        }
        let uid = peer ?? post.author.uid
        guard StudentPlate.visibleUID(uid) else { return }
        if uid == auth.profile?.publicUid {
            errorMessage = "这是你自己发的帖子"
            return
        }
        chatRequest = ChatRequest(owner: identityKey, userID: userID, postID: post.id,
                                  author: post.author.uid, wallVersion: post.wall?.version, peer: uid)
    }

    private func canOpenChat(_ request: ChatRequest) -> Bool {
        guard !Task.isCancelled, chatRequest?.id == request.id, startedConversation == nil,
              canRecord, identityKey == request.owner, auth.profile?.id == request.userID,
              post.id == request.postID, post.author.uid == request.author,
              post.wall?.version == request.wallVersion else { return false }
        return viewing == nil && shareItem == nil && reportTarget == nil && !isEditing &&
            !auth.loginRequested && closeRequest == nil && !confirmingDelete && changingRecipient == nil &&
            deletingComment == nil && wallAction == nil && errorMessage == nil
    }

    private func openChat(_ request: ChatRequest) async {
        defer { if chatRequest?.id == request.id { chatRequest = nil } }
        guard canOpenChat(request) else { return }
        let source = SourceIntent.post(request.postID)
        do {
            let conversation = try await APIClient.shared.createConversation(peerUid: request.peer, source: source)
            guard canOpenChat(request) else { return }
            guard conversation.id > 0, conversation.peer.uid == request.peer,
                  conversation.draftSource?.intent == source else {
                throw ToolIssue("私信对象或来源已变化，请重新打开这条 PO")
            }
            conversationOwnerID = request.userID
            startedConversation = conversation
        } catch {
            guard canOpenChat(request) else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "暂时无法发起私信，请稍后重试"
        }
    }

    private func loadComments() async {
        guard !isPending, currentDetail else { return }
        let userID = auth.profile?.id
        let revision = auth.authenticationRevision
        let requestID = UUID()
        commentsLoadID = requestID
        commentListProblem = nil
        isLoading = true
        defer { if commentsLoadID == requestID { isLoading = false; commentsLoadID = nil } }
        let target = (!landed ? highlight : nil) ?? editor.parent
        await discussion.refresh(post:post.id,anchor:target)
        guard isCurrentIdentity(userID:userID,revision:revision), currentDetail, commentsLoadID == requestID,
              !Task.isCancelled else { return }
        commentListProblem = discussion.problem()
        if commentListProblem == nil, commentCount != discussion.total {
            commentCount = discussion.total
            broadcastMetrics()
        }
    }

    private func selectRecipient(_ target:Int64?) {
        guard currentDetail, !isSending else { return }
        if editor.confirmRedirect(to:target) {
            changingRecipient = RecipientChange(target:target,intent:editor.intent)
        } else {
            editor.reply(to:target)
            commentFocused = true
        }
    }

    private func sendComment() async {
        guard !isSending else { return }
        guard let userID = auth.profile?.id else {
            auth.requireLogin()
            return
        }
        let revision = auth.authenticationRevision
        let text = trimmedComment
        guard canSendComment else { return }
        reading.cancel()
        let position = reading.generation
        // 点了发送就收起键盘：发送中输入框会被禁用，只改 FocusState 时 UIKit 的键盘可能留着。
        commentFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        // A retry of this draft owns the same intent across transport failures and
        // login recovery. Authentication changes never rotate its request key.
        let intentKey = commentIntentKey
        let parent = editor.parent
        let owner = PrivateNotebook.Space(owner:userID,school:auth.profile?.schoolId ?? 0)
        isSending = true
        let requestID = UUID()
        commentRequestID = requestID
        commentError = nil
        defer {
            if commentRequestID == requestID { isSending = false; commentRequestID = nil }
        }
        do {
            let created = try await APIClient.shared.addComment(postId: post.id, content: text,
                                                                parentId:parent,requestKey:intentKey,expectedRevision:revision)
            guard isCurrentIdentity(userID:userID,revision:revision), (auth.profile?.schoolId ?? 0) == owner.school else { return }
            let sameComposer = editor.intent == intentKey && editor.parent == parent
            guard editor.acknowledge(created,intent:intentKey,parent:parent,author:userID,viewer:owner) else {
                if commentRequestID == requestID { commentError = "未能核对评论回执，已保留输入，请刷新后重试。" }
                return
            }
            guard currentDetail, commentRequestID == requestID else { return }
            if sameComposer, phase == .active { commentReceipt &+= 1 }
            discussion.received(created,reveal:reading.generation == position)
            commentCount = discussion.total
            broadcastMetrics()
            if reading.generation == position {
                landed = true
                sentCommentID = created.id
            }
        } catch {
            guard isCurrentIdentity(userID: userID, revision: revision), commentRequestID == requestID else { return }
            commentError = (error as? LocalizedError)?.errorDescription ?? "评论未发送，请重试"
        }
    }

    private func broadcastMetrics() {
        var current = post
        current.likeCount = likeCount
        current.liked = liked
        current.favoriteCount = favoriteCount
        current.favorited = favorited
        current.commentCount = commentCount
        post = current
        NotificationCenter.default.post(name: .unipoPostUpdated, object: current)
    }

    @MainActor private func toggleLike() {
        errorMessage = nil
        campusReaction(.heart,on:post,using:auth) { errorMessage = $0 }
    }

    @MainActor private func toggleFavorite() {
        errorMessage = nil
        campusReaction(.save,on:post,using:auth) { errorMessage = $0 }
    }

    private var isMine: Bool { post.author.uid == auth.profile?.publicUid }
    private var isPending: Bool { post.status == "pending" }

    private var shareText: String {
        let summary = post.excerpt ?? String(post.content.prefix(80))
        return summary
    }

    private func recordShare(_ postID: Int64, identity: String) async {
        guard auth.isAuthenticated, identityKey == identity, postID == post.id else { return }
        let revision = auth.authenticationRevision
        guard let result = try? await APIClient.shared.sharePost(id: postID, expectedRevision: revision),
              currentDetail, identity == identityKey, postID == post.id else { return }
        post.shareCount = result.shareCount ?? ((post.shareCount ?? 0) + 1)
        broadcastMetrics()
    }

    private func deletePost() async {
        guard let userID = auth.profile?.id else { return }
        let revision = auth.authenticationRevision
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await APIClient.shared.deletePost(id: post.id)
            guard isCurrentIdentity(userID: userID, revision: revision) else { return }
            NotificationCenter.default.post(name: .unipoPostDeleted, object: post.id)
            dismiss()
        } catch {
            guard isCurrentIdentity(userID: userID, revision: revision) else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "删除失败，请重试"
        }
    }

    private func deleteComment(_ comment: CommentView) async {
        guard let userID = auth.profile?.id else { return }
        let revision = auth.authenticationRevision
        deletingComment = nil
        do {
            try await APIClient.shared.deleteComment(id: comment.id)
            guard isCurrentIdentity(userID: userID, revision: revision) else { return }
            discussion.clear()
            if reading.pending?.root == comment.id { reading.cancel() }
            if sentCommentID == comment.id { sentCommentID = nil }
            commentCount = max(0, commentCount - 1)
            if post.wall?.answerId == comment.id { await refreshWall() }
            guard isCurrentIdentity(userID: userID, revision: revision) else { return }
            broadcastMetrics()
            if editor.parent == comment.id && editor.content.isEmpty { editor.reply(to: nil) }
            await loadComments()
        } catch {
            guard isCurrentIdentity(userID: userID, revision: revision) else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "删除失败，请重试"
        }
    }

    private func toggleCommentLike(_ comment: CommentView, current: (liked: Bool, count: Int)) async {
        guard let userID = auth.profile?.id else { auth.requireLogin(); return }
        guard likingComment == nil else { return }
        let revision = auth.authenticationRevision
        likingComment = comment.id
        defer { if isCurrentIdentity(userID: userID, revision: revision) { likingComment = nil } }
        do {
            try await APIClient.shared.likeComment(id: comment.id, liked: current.liked)
            guard isCurrentIdentity(userID: userID, revision: revision) else { return }
            commentLikes[comment.id] = (!current.liked, max(0, current.count + (current.liked ? -1 : 1)))
        } catch {
            guard isCurrentIdentity(userID: userID, revision: revision) else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription
        }
    }

    private func isCurrentIdentity(userID: Int64?, revision: UInt64) -> Bool {
        auth.profile?.id == userID && auth.authenticationRevision == revision
    }

}

extension View {
    /// Register this on a persistent list ancestor, never on a reusable post row.
    /// A cancelled edge swipe must not refresh the list or drop a reply draft.
    @MainActor
    func postPage(_ selection: Binding<PostView?>, highlight: Int64? = nil,
                  comments: Bool = false, expansion: Namespace.ID? = nil, onReturn: (() -> Void)? = nil) -> some View {
        uniNavigationDestination(item: selection) { post in
            PostDetailView(post: post, highlight: highlight, startAtComments: comments, pushed: true)
                .expandPost(post.id, in: expansion)
        }
        .onChange(of: selection.wrappedValue?.id) { before, after in
            if before != nil && after == nil { onReturn?() }
        }
    }
}
