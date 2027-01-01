import SwiftUI
import PhotosUI
import UIKit
import UniPOCore
import UniPOUI

struct ComposeSheet: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var tagLineHeight: CGFloat = 22
    /// 从活动（签到后）或主线任务进入时带上的关联；用户可以去掉。
    var initialLink: PostLink? = nil
    var initialTitle: String = ""
    var resume: ComposeDraftStore.Selection? = nil
    var firstBoard: ComposeBoard? = nil
    /// 从标签页进入时预填的标签（F09）。
    var initialTags: [String] = []
    var initialWallType: String? = nil
    var initialStamp: LetterStamp? = nil
    var initialAttachment: CampusLink? = nil
    /// 编辑已有的帖子（F13）：预填内容，板块不能改，保存后把新内容交给调用方。
    var editing: PostView? = nil
    var onSaved: (PostView) -> Void = { _ in }
    @State private var link: PostLink?
    @State private var linkInitialized = false
    @State private var pickingLink = false
    @State private var attachmentURL: String?
    @State private var preview: CampusAttachment?
    @State private var cardIssue: String?
    @State private var retryCard = 0
    @State private var detached = false
    /// 打开时恢复了上次没发出去的草稿（F14）。
    @State private var restoredDraft = false

    @State private var board = "school"
    @State private var title = ""
    @State private var content = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var anonymous = false
    @State private var switchingLetter = false
    @State private var heldForReview = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var imageURLs: [String] = []
    @State private var tags: [String] = []
    @State private var wall: WallInput?
    @State private var tagDraft = ""
    @State private var confirmingLetter = false
    @State private var legacySubmissionTags: [String]?
    @State private var isUploading = false
    @State private var uploadRequestID: UUID?
    @State private var batchTotal = 0
    @State private var batchReady = 0
    @State private var submitRequestID: UUID?
    @State private var submissionKey = UUID().uuidString
    @State private var submittedDraft: ComposeDraft?
    @State private var draftOwner: Int64?
    @State private var draftSchool: Int64?
    @State private var boundDraftScope: String?
    @State private var intendedTarget: Int64?
    @State private var changingStudy = false
    @State private var originalInput: ComposeDraft?
    @State private var lastSaved: ComposeDraft?
    @State private var draftRevision: ComposeDraftStore.Revision?
    @State private var draftFailure: String?
    @State private var resumeIssue: String?
    @State private var preservedDifferentDraft = false
    @State private var separateCopy = false
    @State private var confirmExit = false
    @State private var confirmClear = false
    @State private var completed = false
    @Environment(\.scenePhase) private var scene

    private var identityKey: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    private let maxImages = 9
    private let template = "遇到的问题：\n\n我的做法：\n\n结果怎么样：\n\n适合谁参考："

    private var usesDraft: Bool { editing == nil }
    private var needsExitConfirmation: Bool {
        isUploading || draftFailure != nil || (editing != nil && originalInput != nil && (originalInput != draft || detached))
    }
    private var destination: ComposeBoard? { ComposeBoard(rawValue:board) }
    private var target: Int64? { destination?.target(auth.profile) }
    private var needsTargetConfirmation: Bool {
        editing == nil && intendedTarget != target
    }
    private var draftScope: String {
        if let boundDraftScope { return boundDraftScope }
        if let resume { return resume.scope }
        if let firstBoard { return firstBoard.firstPostScope(auth.profile, lane:CampusLane.legacy(initialTags.first) ?? .daily) }
        let source: String
        switch initialLink {
        case .activity(let ref): source = "activity-\(ref.id)"
        case .task(let ref): source = "task-\(ref.id)"
        case nil: source = "post"
        }
        let fields = [source, initialTitle] + initialTags + [initialAttachment?.attachmentURL].compactMap { $0 }
        return "\(auth.profile?.schoolId ?? 0)." + fields.map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
    }

    private var draft: ComposeDraft {
        var value = ComposeDraft(board: board, title: title, content: content, tags: tags, images: imageURLs, link: link, wall: wall, attachmentUrl: attachmentURL, labelText: tagDraft)
        value.boardTarget = intendedTarget
        value.anonymous = isLetter && anonymous ? true : nil
        return value
    }

    private var keepsOriginalCard: Bool { editing?.attachment != nil && !detached }

    private var canPublish: Bool {
        !completed && resumeIssue == nil && !letterNeedsSchool && !auth.isSessionRecoveryPending &&
        (!isItem || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
        scene == .active && draftFailure == nil && (editing != nil || (target != nil && !needsTargetConfirmation)) &&
        draftOwner == auth.profile?.id && draftSchool == auth.profile?.schoolId &&
        !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !WritingLimit(publishedTitle, limit: 120).over && !WritingLimit(content, limit: 5000).over &&
        (keepsOriginalCard || attachmentURL == nil || (preview?.url == attachmentURL && cardIssue == nil))
    }

    private var isLetter: Bool { tags.first == LetterStamp.topic }
    private var letterNeedsSchool: Bool {
        usesDraft && isLetter && (destination != .school || needsTargetConfirmation)
    }
    private var stamp: LetterStamp {
        tags.dropFirst().first.flatMap(LetterStamp.init(rawValue:)) ?? initialStamp ?? .heart
    }

    private func setStamp(_ choice: LetterStamp) {
        tags = [LetterStamp.topic, choice.rawValue]
    }

    private var publishedTitle: String {
        if isLetter { return LetterStamp.heading(for: title) }
        let custom = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        let first = content.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).first ?? ""
        return String(first.prefix(32))
    }

    private var isItem: Bool { editing?.wall?.isItem == true || ["LOST","FOUND"].contains(wall?.kind ?? "") }
    private var mainTopics: [String] {
        CampusLane.choices.map(\.title).filter { !["失物招领","表白墙","求助","找搭子"].contains($0) }
    }
    private var labels: [String] { CampusLabels.split(tagDraft) }

    private func values(for raw: [String]) -> (lane: [String], text: String) {
        if raw.contains(LetterStamp.topic) {
            let mood = raw.compactMap(LetterStamp.init(rawValue:)).first ?? initialStamp ?? .heart
            let words = raw.filter { $0 != LetterStamp.topic && LetterStamp(rawValue: $0) == nil }
            return ([LetterStamp.topic, mood.rawValue], words.joined(separator: " "))
        }
        let lane = CampusLane.legacy(raw.first)
        return ([(lane ?? .daily).title], raw.dropFirst(lane == nil ? 0 : 1).joined(separator: " "))
    }

    private func changeTopic(_ tag: String) {
        guard tag != tags.first, mainTopics.contains(tag) else { return }
        tags = [tag]
        wall = WallInput.make(tag: tag, found: initialWallType == "FOUND")
    }

    @ViewBuilder private var wallFields: some View {
        if let prior = editing?.wall {
            Label(prior.label(), systemImage: "lock.fill").font(.footnote).foregroundStyle(.secondary)
        } else if editing == nil, link == nil {
            if !isLetter && wall == nil && !initialTags.contains("表白墙") {
                StripPicker(labels: mainTopics, selected: tags.first ?? "日常", inset: 0, revealOnOpen:true, pick: changeTopic)
            }
            if let value = wall {
                WallComposer(input: Binding(get: { wall ?? value }, set: { wall = $0 }))
            }
        }
    }

    @State private var publication: SentPublication?

    var body: some View {
        if let publication { PublicationLanding(receipt: publication) }
        else { editorPage }
    }

    private var editorPage: some View {
        NavigationStack {
            Group {
                if scene == .background || (linkInitialized && (draftOwner != auth.profile?.id || draftSchool != auth.profile?.schoolId)) {
                    UniColor.paper.ignoresSafeArea()
                } else if let resumeIssue {
                    UniFeedback("无法继续编辑这份草稿",systemImage:"doc.text.magnifyingglass",
                                description:Text(resumeIssue))
                } else if auth.isAuthenticated {
                    editor.disabled(isSubmitting || heldForReview)
                } else {
                    signedOut
                }
            }
            .navigationTitle(isLetter ? "校园来信" : (isItem ? "失物招领" : (editing == nil ? "发一条校园 PO" : "编辑 PO")))
            .onAppear {
                guard !linkInitialized else { return }
                linkInitialized = true
                draftOwner = auth.profile?.id
                draftSchool = auth.profile?.schoolId
                boundDraftScope = draftScope
                if let editing {
                    board = editing.board
                    title = editing.title
                    content = editing.content
                    anonymous = editing.anonymous == true
                    tags = editing.isLetter ? [LetterStamp.topic, editing.stamp.rawValue] : [editing.campusLane.title]
                    tagDraft = editing.authorLabels.joined(separator: " ")
                    imageURLs = editing.images?.filter { !$0.isEmpty } ?? []
                    link = editing.link
                    attachmentURL = editing.attachment?.editPreviewURL
                    originalInput = draft
                    return
                }
                link = initialLink
                board = firstBoard?.rawValue ?? "school"
                intendedTarget = target
                attachmentURL = initialAttachment?.attachmentURL
                if title.isEmpty { title = initialTitle }
                if tags.isEmpty {
                    let start = values(for: initialTags)
                    tags = start.lane
                    tagDraft = start.text
                }
                if link == nil { wall = WallInput.make(tag: tags.first, found: initialWallType == "FOUND") }
                originalInput = draft
                lastSaved = draft
                guard let owner = draftOwner, let school = draftSchool else {
                    if resume != nil { resumeIssue = "学校或账号已变化，请返回草稿箱重新查看。" }
                    return
                }
                do {
                    let opening: ComposeDraftStore.Opening
                    if let resume {
                        opening = try ComposeDraftStore.shared.open(resume,owner:owner,school:school)
                    } else {
                        opening = try ComposeDraftStore.shared.openEntry(owner:owner,school:school,scope:draftScope,
                            firstBoard:firstBoard,target:intendedTarget,letter:isLetter)
                    }
                    boundDraftScope = opening.scope
                    preservedDifferentDraft = opening.preservedDifferentDraft
                    guard let (saved,revision) = opening.saved else { return }
                    draftRevision = revision
                    board = saved.board
                    intendedTarget = saved.boardTarget ?? (board == "school" ? school : nil)
                    title = saved.title
                    content = saved.content
                    let prior = values(for: saved.tags)
                    tags = prior.lane
                    anonymous = saved.anonymous == true
                    tagDraft = saved.labelText ?? prior.text
                    imageURLs = saved.images
                    link = saved.link
                    attachmentURL = saved.attachmentUrl
                    wall = link == nil ? saved.wall ?? WallInput.make(tag: tags.first, found: initialWallType == "FOUND") : nil
                    if let key = saved.submissionKey {
                        submissionKey = key
                        submittedDraft = draft
                        if saved.labelText == nil { legacySubmissionTags = saved.tags }
                    }
                    restoredDraft = true
                    lastSaved = draft
                } catch {
                    if resume != nil { resumeIssue = error.localizedDescription }
                    else { draftFailure = error.localizedDescription }
                }
            }
            .onChange(of: draft) { _, value in persist(value) }
            .onChange(of: scene) { _, phase in
                if phase == .background { persist(draft); preview = nil; confirmingLetter = false }
            }
            .onDisappear { persist(draft) }
            .onChange(of: tags.first) { _, current in
                guard editing == nil, link == nil else { return }
                let expected = WallInput.make(tag: current, found: wall?.kind == "FOUND")
                if expected?.kind != wall?.kind { wall = expected }
            }
            .uniAlert("切换署名需要重新选图", isPresented:$switchingLetter) {
                Button("保留原方式",role:.cancel) { }
                Button("移除配图并切换") {
                    guard !isUploading, !isSubmitting, editing == nil, isLetter,
                          draftOwner == auth.profile?.id, draftSchool == auth.profile?.schoolId else { return }
                    imageURLs = []
                    pickerItems = []
                    anonymous.toggle()
                }
            } message: {
                Text("匿名图片和普通照片分开保存。这次会移除已选配图，正文不受影响。")
            }
            .uniAlert(anonymous ? "匿名投递这封信？" : "以「\(auth.profile?.nickname ?? "")」署名投递？", isPresented: $confirmingLetter) {
                Button("取消", role: .cancel) { }
                Button("确认投递") { Task { await submit() } }
            } message: {
                Text(anonymous ? "同学和审核员都看不到你的账号。请检查正文和照片中是否留下了姓名、证件或联系方式。"
                     : "审核通过后，本校同学可以看到你的昵称、文字和配图，并能向你发私信。请确认没有暴露他人身份或私人行踪。")
            }
            .fullScreenCover(isPresented: $pickingLink,onDismiss:closeOnSchoolChange) {
                CampusAttachmentPicker(currentID: editing?.id, pick: { value in
                    guard draftOwner == auth.profile?.id, draftSchool == auth.profile?.schoolId else { return }
                    link = nil
                    attachmentURL = value.attachmentURL
                    detached = true
                    pickingLink = false
                }, chooseLink: { value in
                    guard draftOwner == auth.profile?.id, draftSchool == auth.profile?.schoolId else { return }
                    link = value
                    attachmentURL = nil
                    detached = true
                    pickingLink = false
                }, includeTasks: wall == nil && editing?.wall == nil)
                .environment(auth)
            }
            .fullScreenCover(isPresented: $changingStudy,onDismiss:closeOnSchoolChange) {
                GrowthBackgroundSheet(profile: auth.profile) {}.environment(auth)
            }
            .task(id: "\(attachmentURL ?? ""):\(retryCard):\(identityKey):\(scene == .active)") {
                await verifyAttachment()
            }
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                let key = identityKey
                Task { if key == identityKey { await upload(items) } }
            }
            .onChange(of: identityKey) { _, _ in
                if draftOwner != auth.profile?.id || draftSchool != auth.profile?.schoolId {
                    if changingStudy || pickingLink {
                        changingStudy = false
                        pickingLink = false
                    } else { dismiss() }
                }
                uploadRequestID = nil
                batchReady = 0
                batchTotal = 0
                pickerItems = []
                submitRequestID = nil
                isUploading = false
                isSubmitting = false
                errorMessage = nil
            }
            .task(id: auth.isAuthenticated) {
                if let page = CampusEditorSession(auth) {
                    _ = try? await APIClient.shared.schoolWordList(school:page.space.school,expectedRevision:page.revision)
                }
                #if DEBUG
                if auth.isAuthenticated,
                   ProcessInfo.processInfo.arguments.contains("-upload-image"),
                   imageURLs.isEmpty {
                    await uploadGeneratedImage()
                }
                #endif
            }
            .interactiveDismissDisabled(isSubmitting || needsExitConfirmation)
            .uniConfirmationDialog(isUploading ? "停止添加照片并退出？" : "放弃未保存的修改？",
                                isPresented:$confirmExit,titleVisibility:.visible) {
                Button("退出",role:.destructive) {
                    uploadRequestID = nil
                    dismiss()
                }
                Button("继续编辑",role:.cancel) {}
            } message: {
                Text(usesDraft ? "已保存的草稿仍会保留，尚未保存的改动会丢失。" : "原 PO 不会改变。")
            }
            .uniConfirmationDialog("清空这份草稿？",isPresented:$confirmClear,titleVisibility:.visible) {
                Button("清空",role:.destructive) { clearDraft() }
                Button("继续编辑",role:.cancel) {}
            } message: {
                Text(leaveAfterClear ? "清空后将退出编辑，其他草稿会保留。" : "仅清空当前草稿，可以继续在这里写。")
            }
            .navigationBarTitleDisplayMode(.inline)
            .uniAlert("已提交审核", isPresented: $heldForReview) {
                Button("好的") { dismiss() }
            } message: {
                Text(editing == nil
                     ? "这条 PO 里有需要人工确认的内容，审核通过后会出现在信息流。你可以在「我的 → 作品」里看到它。"
                     : "修改后的内容需要人工确认，审核通过前只有你自己看得到这条 PO。")
            }
            .toolbar {
                UniTopItem(placement: .topBarLeading) {
                    Button(usesDraft && draftRevision != nil && !needsExitConfirmation ? "存草稿退出" : "取消") {
                        persist(draft)
                        if needsExitConfirmation { confirmExit = true } else { dismiss() }
                    }.disabled(isSubmitting)
                    .accessibilityIdentifier("compose.editor.exit")
                }
                UniTopItem(placement: .topBarTrailing) {
                    Button {
                        if tags.contains(LetterStamp.topic) { confirmingLetter = true } else { Task { await submit() } }
                    } label: {
                        if isSubmitting {
                            UniBusy()
                        } else {
                            Text(editing == nil ? (isLetter ? "投递" : "发布") : "保存").fontWeight(.semibold)
                        }
                    }
                    .tint(canPublish ? UniColor.link : UniColor.tertiary)
                    .disabled(!auth.isAuthenticated || !canPublish || isSubmitting || isUploading)
                    .accessibilityIdentifier("compose.editor.submit")
                }
            }
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let draftFailure {
                    Text(draftFailure).font(.footnote).foregroundStyle(UniColor.danger)
                    Button("另存当前草稿") {
                        if let destination { changeDestination(destination,forceCopy:true) }
                    }.frame(minHeight:44)
                }
                if preservedDifferentDraft {
                    Label("原入口中有一份类型或范围不同的旧稿，已保留在草稿箱。",systemImage:"tray")
                        .font(.footnote).foregroundStyle(UniColor.secondary)
                }
                if separateCopy {
                    Label("已另存一份，原稿仍在草稿箱。",systemImage:"doc.on.doc")
                        .font(.footnote).foregroundStyle(UniColor.secondary)
                }
                if restoredDraft {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.text").uniFont(12, weight: .semibold)
                        Text(isLetter ? "已恢复校园来信草稿" : "已恢复\(destination?.title ?? "校园") PO 草稿")
                            .uniFont(12, weight: .semibold)
                        Spacer(minLength: 4)
                        Button("清空") { confirmClear = true }.disabled(isUploading || draftFailure != nil)
                            .uniFont(12, weight: .semibold)
                            .frame(minHeight: 32)
                    }
                    .foregroundStyle(UniColor.secondary)
                    .padding(.horizontal, 12)
                    .background(UniColor.paper, in: Capsule())
                }
                if let link {
                    HStack(spacing: 8) {
                        Image(systemName: link.icon)
                            .uniFont(12, weight: .semibold)
                        Text("\(link.label) · \(link.ref.title)")
                            .uniFont(12, weight: .semibold)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            self.link = nil
                        } label: {
                            UniBarGlyph(.close, size: 16)
                                .frame(width: 44, height: 32).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("取消关联")
                    }
                    .foregroundStyle(UniColor.blue)
                    .padding(.leading, 12)
                    .background(UniColor.blue.opacity(0.08), in: Capsule())
                }
                if letterNeedsSchool {
                    Button { changeDestination(.school,forceCopy:true) } label: {
                        Label("原稿范围与校园来信不符，另存为本校来信",systemImage:"doc.on.doc")
                            .font(.subheadline).frame(minHeight:44)
                    }
                } else if !isLetter && !isItem { boardChoice }

                wallFields

                if isLetter {
                    LetterPaper(title: $title, content: $content,
                                stamp: Binding(get: { stamp }, set: { setStamp($0) }),
                                author: anonymous ? "匿名同学" : auth.profile?.nickname ?? "")
                    if editing == nil {
                        Toggle(isOn:Binding(get:{ anonymous }, set:{ value in
                            guard value != anonymous, !isUploading, !isSubmitting else { return }
                            if imageURLs.isEmpty { anonymous = value }
                            else { switchingLetter = true }
                        })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("匿名投递", systemImage: "theatermasks").font(.subheadline.weight(.semibold))
                                Text("对同学和审核员隐藏身份，信下回复也匿名。")
                                    .font(.caption).foregroundStyle(UniColor.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .tint(UniColor.actionFill).padding(14)
                        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .disabled(attachmentURL != nil || link != nil || isUploading || isSubmitting)
                        .accessibilityIdentifier("letter.anonymous")
                    }
                } else {
                    postBody
                }

                attachmentPreview
                if isUploading {
                    UniPhotoTransfer(ready: batchReady, total: batchTotal)
                        .padding(.horizontal, 3)
                }
                if !imageURLs.isEmpty || isUploading { imageStrip }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote).foregroundStyle(UniColor.danger)
                }

                writingTools
                if !isItem { UniInsetRule(); tagEditor }
            }
            .padding(.horizontal, 18).padding(.top, 9).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(UniColor.surface)
    }

    private var postBody: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField("PO 标题", text: $title,
                      prompt: Text(isItem ? "写下物品名称和特征" : "加一个标题（选填）").foregroundColor(UniColor.tertiary), axis: .vertical)
                .uniFont(20, weight: .bold).lineLimit(1...3)
                .frame(minHeight: 44)
                .accessibilityLabel(isItem ? "物品标题（必填）" : "PO 标题（选填）")
                .accessibilityIdentifier("compose.post.title")
            UniWritingMeter("标题", text: publishedTitle, limit: 120, quiet: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
            UniInsetRule()
            ZStack(alignment: .topLeading) {
                if content.isEmpty {
                    Text(WallInput.prompt(tags.first)).uniFont(16)
                        .foregroundStyle(UniColor.tertiary)
                        .padding(.vertical, 8).padding(.horizontal, 5).allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $content).uniFont(16)
                    .frame(minHeight: wall == nil ? 174 : 112)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("PO 正文")
                    .accessibilityHint(WallInput.prompt(tags.first))
                    .accessibilityIdentifier("compose.post.body")
            }
            UniWritingMeter("正文", text: content, limit: 5000)
                .accessibilityIdentifier("compose.post.budget")
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    // Keep insertion controls together, at the end of the writing area.
    // The original upload queue still owns every selection and its identity.
    private var writingTools: some View {
        let stack = typeSize >= .xLarge
        let layout = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                           : AnyLayout(HStackLayout(spacing: 9))
        return layout {
            if imageURLs.isEmpty && !isUploading {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: maxImages,
                             selectionBehavior: .ordered, matching: .images) {
                    toolLabel("照片", "photo")
                }
                .accessibilityLabel("添加图片，最多 \(maxImages) 张")
                .accessibilityIdentifier("compose.photos")
            }
            if !isItem, link == nil, !isLetter || attachmentURL != nil || keepsOriginalCard {
                Button { pickingLink = true } label: {
                    toolLabel(attachmentURL == nil && !keepsOriginalCard ? "站内卡片" : "更换卡片",
                              "rectangle.on.rectangle")
                }
                .accessibilityLabel(attachmentURL == nil && !keepsOriginalCard ? "添加站内卡片" : "更换卡片")
                .accessibilityHint("选择闲置、投票、圈内资料、成长指南、活动或任务")
                .accessibilityIdentifier("compose.card")
            }
            if content.isEmpty, wall == nil, !isLetter {
                Button { content = template } label: { toolLabel("经验模板", "text.badge.plus") }
                    .accessibilityHint("插入问题、做法、结果和适合的人")
            }
        }
        .buttonStyle(TactileButton())
    }

    private func toolLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(UniColor.link).accessibilityHidden(true)
            Text(title).foregroundStyle(UniColor.inkSoft)
        }
        .font(.footnote.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10).padding(.vertical, 8).frame(minHeight: 36)
        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .frame(minHeight: 44).contentShape(Rectangle())
    }

    @ViewBuilder private var boardChoice: some View {
        if editing == nil {
            UniChoiceBar("发布板块", selection: Binding(get: { board }, set: { value in
                if let next = ComposeBoard(rawValue:value), value != board { changeDestination(next) }
            }), values: ComposeBoard.allCases.map(\.rawValue)) { ComposeBoard(rawValue:$0)?.title ?? $0 }
            if let destination {
                if target == nil {
                    Button { persist(draft); if draftFailure == nil { changingStudy = true } } label: {
                        Label("先补充\(destination.title)资料，已写内容会保留",systemImage:"person.crop.circle.badge.plus")
                            .font(.subheadline).frame(minHeight:44)
                    }
                } else if needsTargetConfirmation {
                    Button { changeDestination(destination) } label: {
                        Label("资料已变化，改发到\(destination.name(auth.profile))", systemImage:"arrow.triangle.2.circlepath")
                            .font(.subheadline).frame(minHeight:44)
                    }
                } else if destination != .school {
                    Text("发到\(destination.name(auth.profile))，也可能出现在全校推荐和搜索里。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else if let destination {
            Label(destination.title + " PO", systemImage:"lock.fill").font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var attachmentPreview: some View {
        if attachmentURL != nil || keepsOriginalCard {
            HStack {
                if let preview, preview.url == attachmentURL {
                    CampusAttachmentView(card: preview, compact: false, onCircleReturn: { retryCard += 1 })
                } else if attachmentURL == nil, keepsOriginalCard, let missing = editing?.attachment {
                    if missing.state == "JOIN" || missing.kind == "UNAVAILABLE" {
                        CampusAttachmentView(card: missing, compact: false)
                    } else {
                        Label("原卡片暂不可见", systemImage: "link").font(.subheadline)
                    }
                } else if let cardIssue {
                    Text(keepsOriginalCard ? "暂时无法预览原卡片" : cardIssue).font(.footnote).foregroundStyle(UniColor.gold)
                    Button("重试") { retryCard += 1 }
                } else {
                    UniBusy("正在核对卡片…").frame(maxWidth: .infinity, alignment: .leading)
                }
                Button { attachmentURL = nil; detached = true } label: {
                    UniBarGlyph(.clear).foregroundStyle(UniColor.secondary).frame(width: 36, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("移除卡片")
            }
            if keepsOriginalCard && (attachmentURL == nil || cardIssue != nil) {
                Text("仅修改正文会保留原卡片。也可以将它移除或更换。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if preview?.privateCircle == true {
                Text("只有圈内成员可查看卡片详情。请勿在正文或配图中公开圈内资料。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func verifyAttachment() async {
        preview = nil
        cardIssue = nil
        guard scene == .active, let url = attachmentURL else { return }
        let revision = auth.authenticationRevision
        do {
            let result = try await APIClient.shared.attachment(url: url)
            guard revision == auth.authenticationRevision, !Task.isCancelled, url == attachmentURL else { return }
            if result.url == url && result.target != nil { preview = result }
            else { cardIssue = "卡片已失效，请移除或重试" }
        } catch {
            if revision == auth.authenticationRevision && !Task.isCancelled && url == attachmentURL {
                cardIssue = error.localizedDescription
            }
        }
    }

    private var imageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(imageURLs, id: \.self) { url in
                    Group {
                        if isLetter && anonymous {
                            CampusPrivateThumbnail(path:url,pixels:360) {
                                UniColor.mist.overlay(Image(systemName:"lock").foregroundStyle(.secondary))
                            }
                        } else {
                            RemoteImage(url:AppConfig.absoluteURL(url)) { phase in
                                if case .success(let image) = phase { image.resizable().scaledToFill() }
                                else { UniColor.mist }
                            }
                        }
                    }
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button {
                            imageURLs.removeAll { $0 == url }
                        } label: {
                            UniBarGlyph(.mediaClose, size: 20)
                                .frame(width: 32, height: 32).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除这张图片")
                    }
                }
                if isUploading {
                    UniBusy()
                        .frame(width: 76, height: 76)
                        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
                }
                if imageURLs.count < maxImages {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: maxImages - imageURLs.count,
                                 selectionBehavior: .ordered, matching: .images) {
                        VStack(spacing: 4) {
                            Image(systemName: "photo.badge.plus").uniFont(20, weight: .semibold)
                            Text("\(imageURLs.count)/\(maxImages)").uniFont(10, weight: .semibold)
                        }
                        .foregroundStyle(UniColor.blue)
                        .frame(width: 76, height: 76)
                        .background(UniColor.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
                    }
                    .disabled(isUploading)
                    .accessibilityLabel("添加图片，最多 \(maxImages) 张")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var tagEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "number").font(.subheadline).foregroundStyle(UniColor.tertiary)
                    .frame(height: tagLineHeight)
                    .accessibilityHidden(true)
                TextField("标签（选填）", text: $tagDraft,
                          prompt: Text("加标签，用空格分开（选填）").foregroundColor(UniColor.tertiary), axis: .vertical)
                    .lineLimit(1...5).font(.subheadline).autocorrectionDisabled()
                    .frame(minHeight: tagLineHeight, alignment: .leading)
                    .accessibilityHint("用空格分开多个标签")
            }
            .frame(minHeight: 44, alignment: .leading)
            if let warning = CampusLabels.issue(labels) {
                Text(warning).font(.caption).foregroundStyle(UniColor.danger)
            }
        }
    }

    private var signedOut: some View {
        VStack(spacing: 16) {
            Text(auth.isSessionRecoveryPending ? "正在确认登录状态" : "登录后才能发 PO")
                .uniFont(20, weight: .bold)
            if auth.isRestoring {
                UniBusy().tint(UniColor.blue)
            } else if auth.isSessionRecoveryPending {
                Text(auth.recoveryError ?? "请稍后重试")
                    .uniFont(13).foregroundStyle(UniColor.secondary)
                Button("重试") { Task { await auth.restore() } }
                    .buttonStyle(UniPrimaryButtonStyle()).padding(.horizontal, 40)
            } else {
                Text("登录后可以发帖、评论、关注同学。")
                    .uniFont(13)
                    .foregroundStyle(UniColor.secondary)
                Button("去登录") {
                    dismiss()
                    auth.requireLogin()
                }
                    .buttonStyle(UniPrimaryButtonStyle())
                    .padding(.horizontal, 40)
            }
        }
    }

    #if DEBUG
    private func uploadGeneratedImage() async {
        guard let userID = auth.profile?.id, !isUploading else { return }
        let revision = auth.authenticationRevision
        let requestID = UUID()
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400))
        let image = renderer.image { context in
            UIColor(white: 0.14, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            let text = "UniPO" as NSString
            text.draw(at: CGPoint(x: 40, y: 170), withAttributes: [
                .font: UIFont.systemFont(ofSize: 56, weight: .bold),
                .foregroundColor: UIColor.white
            ])
        }
        guard !anonymous, let data = image.pngData() else { return }
        batchReady = 0
        batchTotal = 1
        uploadRequestID = requestID
        isUploading = true
        defer {
            if uploadRequestID == requestID { isUploading = false; uploadRequestID = nil }
        }
        do {
            let result = try await APIClient.shared.uploadImage(data: data, filename: "test.png", mimeType: "image/png", expectedRevision: revision)
            guard isCurrentIdentity(userID: userID, revision: revision), uploadRequestID == requestID else { return }
            imageURLs.append(result.url)
            batchReady = 1
        } catch {
            guard isCurrentIdentity(userID: userID, revision: revision), uploadRequestID == requestID else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "图片上传失败"
        }
    }
    #endif

    /// 逐张上传，保持选择顺序。相册原图可能是 HEIC，统一转成最长边 2048 的 JPEG，
    /// 既能通过服务端文件头校验，也避免撞 5MB 上限。
    private func upload(_ items: [PhotosPickerItem]) async {
        guard let userID = auth.profile?.id, !isUploading else { return }
        let revision = auth.authenticationRevision
        let requestID = UUID()
        uploadRequestID = requestID
        batchReady = 0
        let privateLetter = isLetter && anonymous
        batchTotal = min(items.count, max(0, maxImages - imageURLs.count))
        isUploading = true
        errorMessage = nil
        defer {
            if uploadRequestID == requestID {
                isUploading = false
                uploadRequestID = nil
                pickerItems = []
            }
        }
        var failed = 0
        for item in items.prefix(batchTotal) {
            guard !Task.isCancelled, uploadRequestID == requestID, imageURLs.count < maxImages else { break }
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let jpeg = Self.normalizedJPEG(data) else { failed += 1; continue }
                guard isCurrentIdentity(userID: userID, revision: revision), uploadRequestID == requestID else { return }
                let result = try await APIClient.shared.uploadImage(data:jpeg,
                    purpose:privateLetter ? "letter_photo" : "post",expectedRevision:revision)
                guard privateLetter == (isLetter && anonymous) else { return }
                if privateLetter, result.url != "/api/media/\(result.id)/content" {
                    throw ToolIssue("匿名配图地址未确认，请重新选择。")
                }
                guard isCurrentIdentity(userID: userID, revision: revision), uploadRequestID == requestID else { return }
                if !imageURLs.contains(result.url) { imageURLs.append(result.url) }
                batchReady += 1
            } catch {
                guard isCurrentIdentity(userID: userID, revision: revision), uploadRequestID == requestID else { return }
                failed += 1
            }
        }
        guard !Task.isCancelled, uploadRequestID == requestID,
              isCurrentIdentity(userID: userID, revision: revision) else { return }
        if failed > 0 { errorMessage = "有 \(failed) 张图片上传失败，可以重新添加" }
    }

    private static func normalizedJPEG(_ data: Data, maxSide: CGFloat = 2048) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxSide ? maxSide / longest : 1
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.jpegData(compressionQuality: 0.85)
    }

    private func submit() async {
        guard let userID = auth.profile?.id, canPublish, !isSubmitting, !isUploading else { return }
        let revision = auth.authenticationRevision
        let requestID = UUID()
        submitRequestID = requestID
        isSubmitting = true
        errorMessage = nil
        defer {
            if submitRequestID == requestID { isSubmitting = false; submitRequestID = nil }
        }
        let submittedLabels = labels
        if let issue = wall?.issue() ?? CampusLabels.issue(submittedLabels) ??
            WallInput.privacyWarning(tags: tags, text: [title, content] + submittedLabels) {
            errorMessage = issue
            return
        }
        guard publishedTitle.utf16.count <= 120, content.utf16.count <= 5000 else {
            errorMessage = "标题最多 120 字，正文最多 5000 字，部分表情会占两个字符。"
            return
        }
        do {
            if let editing {
                let updated = try await APIClient.shared.updatePost(
                    id: editing.id,
                    title: publishedTitle,
                    content: content.trimmingCharacters(in: .whitespacesAndNewlines),
                    tags: tags,
                    images: imageURLs,
                    link: link, attachmentUrl: CampusAttachment.editValue(changed:detached,selection:attachmentURL),
                    labels: submittedLabels, expectedRevision: revision
                )
                guard isCurrentIdentity(userID: userID, revision: revision), submitRequestID == requestID else { return }
                onSaved(updated)
                NotificationCenter.default.post(name: .unipoPostUpdated, object: updated)
                if updated.status == "pending" && editing.status != "pending" { heldForReview = true } else { dismiss() }
                return
            }
            guard let address = destination?.destination(auth.profile), address.scopeId == draft.boardTarget else {
                errorMessage = "资料已变化，请检查发布板块。"
                return
            }
            if submittedDraft != draft {
                legacySubmissionTags = nil
                submissionKey = UUID().uuidString
                submittedDraft = draft
            }
            var sending = draft
            sending.submissionKey = submissionKey
            if let legacySubmissionTags { sending.tags = legacySubmissionTags; sending.labelText = nil }
            let scope = draftScope
            let revisionToClear: ComposeDraftStore.Revision?
            do {
                revisionToClear = try ComposeDraftStore.shared.replace(sending,owner:userID,school:address.schoolId,
                    scope:scope,previous:draftRevision)
                draftRevision = revisionToClear
                lastSaved = draft
            } catch { draftFailure = error.localizedDescription; return }
            let created = try await APIClient.shared.createPost(
                title: publishedTitle,
                content: content.trimmingCharacters(in: .whitespacesAndNewlines),
                board: board,
                tags: legacySubmissionTags ?? tags,
                images: imageURLs,
                link: link, wall: wall, attachmentUrl: attachmentURL, requestKey: submissionKey,
                labels: legacySubmissionTags == nil ? submittedLabels : nil, destination:address,
                anonymous: isLetter && anonymous, expectedRevision: revision
            )
            guard isCurrentIdentity(userID: userID, revision: revision), submitRequestID == requestID else { return }
            guard created.id > 0, created.author.id == userID,
                  !isLetter || !anonymous || created.anonymous == true else {
                throw ToolIssue("回执与本次投稿不符，请先查看我的 PO。")
            }
            completed = true
            // If another editor has already written the next post, leave it untouched.
            _ = try? ComposeDraftStore.shared.replace(nil,owner:userID,school:address.schoolId,
                                                     scope:scope,previous:revisionToClear)
            NotificationCenter.default.post(name: .unipoPostPublished, object: created)
            if created.wall?.kind == "BUDDY" { NotificationCenter.default.post(name: .unipoMeetupChanged, object: nil) }
            publication = SentPublication(post: created, in: auth)
        } catch {
            guard isCurrentIdentity(userID: userID, revision: revision), submitRequestID == requestID else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "发布失败"
        }
    }

    private func closeOnSchoolChange() {
        if draftOwner != auth.profile?.id || draftSchool != auth.profile?.schoolId { dismiss() }
    }

    private func persist(_ value:ComposeDraft) {
        guard usesDraft, linkInitialized, !completed, resumeIssue == nil, !isSubmitting, lastSaved != value,
              let owner = draftOwner, let school = draftSchool, auth.profile?.id == owner,
              auth.profile?.schoolId == school, draftFailure == nil else { return }
        var saved = value
        if submittedDraft == value {
            saved.submissionKey = submissionKey
            if let legacySubmissionTags { saved.tags = legacySubmissionTags; saved.labelText = nil }
        }
        do {
            draftRevision = try ComposeDraftStore.shared.replace(originalInput == value ? nil : saved,
                owner:owner,school:school,scope:draftScope,previous:draftRevision)
            lastSaved = value
        } catch { draftFailure = error.localizedDescription }
    }

    private func changeDestination(_ next:ComposeBoard,forceCopy:Bool = false) {
        guard usesDraft, !completed, !isSubmitting, let owner = draftOwner, let school = draftSchool,
              auth.profile?.id == owner, auth.profile?.schoolId == school else { return }
        let target = next.target(auth.profile)
        if !forceCopy { persist(draft); if draftFailure != nil { return } }
        if draftRevision != nil || forceCopy {
            do {
                let copy = try ComposeDraftStore.shared.copy(draft,owner:owner,school:school,board:next,target:target)
                boundDraftScope = copy.0
                draftRevision = copy.1
                draftFailure = nil
                separateCopy = true
                restoredDraft = true
                submittedDraft = nil
                legacySubmissionTags = nil
                submissionKey = UUID().uuidString
            } catch { draftFailure = error.localizedDescription; return }
        } else if firstBoard != nil || resume != nil {
            boundDraftScope = "\(school).copy.\(UUID().uuidString)"
        }
        board = next.rawValue
        intendedTarget = target
        originalInput?.board = board
        originalInput?.boardTarget = target
        lastSaved = draft
    }

    // The draft box and copied drafts have no fresh-entry defaults. Reusing
    // their storage key for an empty school PO would silently change its kind.
    private var leaveAfterClear: Bool { resume != nil || separateCopy }

    private func clearDraft() {
        guard usesDraft, !completed, !isSubmitting, !isUploading, scene == .active,
              resumeIssue == nil, draftFailure == nil,
              let owner = draftOwner, let school = draftSchool, auth.profile?.id == owner,
              auth.profile?.schoolId == school else { return }
        do {
            try ComposeDraftStore.shared.replace(nil,owner:owner,school:school,scope:draftScope,previous:draftRevision)
        } catch { draftFailure = error.localizedDescription; return }
        draftRevision = nil
        if leaveAfterClear {
            completed = true
            dismiss()
            return
        }
        separateCopy = false
        board = firstBoard?.rawValue ?? "school"
        intendedTarget = target
        title = initialTitle
        content = ""
        imageURLs = []
        restoredDraft = false
        submittedDraft = nil
        submissionKey = UUID().uuidString
        confirmingLetter = false
        anonymous = false
        errorMessage = nil
        let start = values(for: initialTags)
        tags = start.lane
        tagDraft = start.text
        legacySubmissionTags = nil
        attachmentURL = initialAttachment?.attachmentURL
        link = initialLink
        wall = link == nil ? WallInput.make(tag:tags.first, found:initialWallType == "FOUND") : nil
        originalInput = draft
        lastSaved = draft
    }

    private func isCurrentIdentity(userID: Int64, revision: UInt64) -> Bool {
        auth.profile?.id == userID && auth.authenticationRevision == revision && auth.profile?.schoolId == draftSchool
    }
}

extension PostLink {
    var icon: String {
        switch self {
        case .activity: return "flag.2.crossed"
        case .task: return "map"
        }
    }
}
