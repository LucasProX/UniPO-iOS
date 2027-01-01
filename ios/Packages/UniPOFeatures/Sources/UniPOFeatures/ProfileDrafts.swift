import SwiftUI
import UniPOCore
import UniPOUI

private struct SavedDraft: Identifiable {
    enum Source: Hashable {
        case post(String,ComposeDraftStore.Revision)
        case legacyPost(ComposeDraftStore.Revision)
        case comment(Int64, UUID, UUID)
        case experience(String,Bool,UUID,UUID)
        case sale(String)
        case activity(UUID)
        case message(Int64,UUID,UUID)
        case channel(DiscussionDraft.Scope,UUID)
        case publication(PublicationCopy.Slot,UUID,UUID)
    }
    let id: Source
    let title, detail: String
    let images: Int
    var file = false
    var board: ComposeBoard?
    var activity: ActivityDraft.Permit?

    var badge: (label:String,symbol:String) {
        switch id {
        case .experience(_, let question, _, _): return (question ? "专业提问" : "同学经验", "books.vertical")
        case .comment: return ("PO 评论", "text.bubble")
        case .post: return ((board?.title ?? "校园") + " PO", "square.and.pencil")
        case .legacyPost: return ("旧版 PO", "doc.badge.clock")
        case .message: return ("私信","paperplane")
        case .sale: return ("闲置", "bag")
        case .activity: return (activity?.team == nil ? "个人活动" : "组织活动", "calendar")
        case .publication(let slot,_,_):
            switch slot {
            case .poll: return ("校园投票","chart.bar")
            case .works: return ("作品征集","photo.stack")
            case .resubmission: return ("重新投稿","doc.on.doc")
            case .bulletin: return ("本校通知","megaphone")
            case .revision(_,let version): return ("修订第 \(version) 版","doc.badge.clock")
            }
        case .channel(let scope,_):
            return scope.parent == 0 ? ("圈子话题","bubble.left.and.bubble.right") : ("圈子回复", "arrowshape.turn.up.left")
        }
    }
}

struct ProfileDrafts: View {
    var messagesOnly = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var rows = [SavedDraft]()
    @State private var editor: SavedDraft?
    @State private var removal: SavedDraft?
    @State private var issue: String?
    @State private var loading = true
    @State private var current = UUID()
    @State private var activityRequest = UUID()
    @State private var activityIssue = false
    @State private var loadedFor = ""
    private var identity: String { "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)" }

    var body: some View {
        List {
            if let issue {
                Button(issue + "  重试") { Task { await load() } }.font(.subheadline)
            }
            if activityIssue {
                Button("暂时无法核对活动草稿，点此重试") { Task { await load() } }.font(.subheadline)
            }
            if !loading && rows.isEmpty && issue == nil && !activityIssue {
                UniFeedback("没有未发出的草稿",systemImage:"doc.text",
                                       description:Text(messagesOnly ? "没有本机私信草稿。" : "校园 PO、活动、投票、通知、闲置、圈子和私信都会在这里汇总。"))
            }
            ForEach(loadedFor == identity && phase == .active ? rows : []) { draft in
                draftRow(draft)
                    .listRowInsets(EdgeInsets(top:0,leading:18,bottom:0,trailing:18))
                    .listRowSeparator(.hidden)
                    .listRowBackground(UniColor.surface)
                    .swipeActions(allowsFullSwipe:false) {
                        Button("删除",role:.destructive) { removal = draft }
                    }
            }
            if loading {
                UniBusy().frame(maxWidth:.infinity,minHeight:48).listRowSeparator(.hidden)
            }
            Label("仅保存在本机，按账号和学校分别显示。退出登录会清除校园 PO 草稿。",systemImage:"lock")
                .font(.footnote).lineSpacing(3).foregroundStyle(UniColor.tertiary)
                .padding(.vertical,6).listRowSeparator(.hidden)
                .listRowBackground(UniColor.surface)
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .background(UniColor.surface)
        .tint(UniColor.link)
        .navigationTitle(messagesOnly ? "私信草稿" : "草稿箱").navigationBarTitleDisplayMode(.inline)
        .task(id:identity + (phase == .active ? ":visible" : ":hidden")) {
            guard phase == .active else { return }
            await load()
            while !Task.isCancelled, !messagesOnly, phase == .active {
                let nextEnd = rows.compactMap { ActivityTime.parse($0.activity?.team?.expiresAt) }.min()
                let seconds = max(1, min(30, nextEnd?.timeIntervalSinceNow ?? 30))
                do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
                if !loading, editor == nil { await activityRows() }
            }
        }
        .onChange(of:identity) { _,_ in clear(hideEditor:true) }
        .onChange(of:phase) { _,value in
            if value != .active {
                activityRequest = UUID()
                rows.removeAll { $0.activity != nil }
                if removal?.activity != nil { removal = nil }
            }
            if value == .background {
                let sensitive:Bool
                switch editor?.id {
                case .publication?, .legacyPost?: sensitive = true
                default: sensitive = false
                }
                clear(hideEditor:sensitive)
            }
        }
        .refreshable { await load() }
        .fullScreenCover(item:$editor,onDismiss:{ Task { await load() } }) { draft in
            Group {
                switch draft.id {
                case .message(let dialog,let id,_): MessagesView(initialConversationId:dialog,draftID:id)
                case .experience(let slug,let question,_,_): ReopenStory(slug:slug,question:question)
                case .post(let scope,let revision):
                    ComposeSheet(resume:.init(scope:scope,revision:revision))
                case .legacyPost(let revision):
                    RecoverLegacyPost(revision:revision,preferred:draft.board,owner:loadedFor)
                case .comment(let post,_,_): CampusDestination.link(.post(post)).destination
                case .sale(let version):
                    NavigationStack { MarketEditor(ownSheet:true, requestedVersion:version) }
                case .activity(let version):
                    if let access = draft.activity, auth.profile?.id == access.slot.space.owner,
                       auth.profile?.schoolId == access.slot.space.school {
                        CreateActivityView(profile:access.profile,team:access.team,requestedDraft:version)
                    } else { CampusPageUnavailable("当前身份无法继续编辑这项活动") }
                case .channel(let scope,_):
                    SchoolSheet(showsClose:false) { ChannelComposer(resuming:scope) }
                case .publication(let slot,let id,let key):
                    if let user = auth.profile, let school = user.schoolId, loadedFor == identity {
                        ReopenPublication(slot:slot,id:id,key:key,space:.init(owner:user.id,school:school))
                    } else { CampusPageUnavailable("当前身份无法查看这份草稿") }
                }
            }.environment(auth)
        }
        .uniConfirmationDialog("从这台设备删除该草稿？",isPresented:Binding(get:{ removal != nil },set:{ if !$0 { removal = nil } }),
                            titleVisibility:.visible,presenting:removal) { record in
            Button("删除草稿",role:.destructive) { Task { await remove(record) } }
            Button("取消",role:.cancel) {}
        }
    }

    private func draftRow(_ draft:SavedDraft) -> some View {
        let badge = draft.badge
        return Button { editor = draft } label: {
            VStack(spacing:0) {
                HStack(alignment:.top,spacing:13) {
                    if !size.isAccessibilitySize {
                        Image(systemName:badge.symbol).font(.body.weight(.medium))
                            .foregroundStyle(UniColor.link)
                            .frame(width:37,height:37)
                            .background(UniColor.link.opacity(0.08),in:RoundedRectangle(cornerRadius:11,style:.continuous))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment:.leading,spacing:6) {
                        HStack(spacing:8) {
                            Text(badge.label).font(.footnote.weight(.medium)).foregroundStyle(UniColor.link)
                            Spacer(minLength:0)
                            Image(systemName:"chevron.forward").font(.caption2.weight(.semibold))
                                .foregroundStyle(UniColor.tertiary)
                        }
                        if case .channel(let scope,_) = draft.id {
                            ChannelDraftPreview(scope:scope,draft:draft)
                        } else { draft.preview }
                    }
                    .frame(maxWidth:.infinity,alignment:.leading)
                }
                .padding(.vertical,14)
                UniColor.mist.frame(height:0.5).padding(.leading,size.isAccessibilitySize ? 0 : 50)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.987))
        .multilineTextAlignment(.leading)
        .accessibilityHint("继续编辑草稿")
        .accessibilityAction(named:"删除草稿") { removal = draft }
    }

    private func clear(hideEditor:Bool) {
        current = UUID()
        activityRequest = UUID()
        activityIssue = false
        rows = []; issue = nil; removal = nil; loading = true
        if hideEditor { editor = nil }
        loadedFor = ""
    }

    private func load() async {
        guard phase == .active else { return }
        guard let profile = auth.profile else { rows = []; loading = false; return }
        let owner = profile.id
        let school = profile.schoolId ?? 0
        let revision = auth.authenticationRevision
        let id = UUID()
        current = id
        activityRequest = UUID()
        rows.removeAll { $0.activity != nil }
        activityIssue = false
        loading = true
        issue = nil
        var result = ComposeDraftStore.shared.entries(owner:owner,school:school).map {
            SavedDraft(id:.post($0.id,$0.revision),title:$0.title,detail:$0.detail,images:$0.images,board:$0.board)
        }
        var failures = [String]()
        if !messagesOnly, school > 0, let legacy = ComposeDraftStore.shared.legacy(owner:owner) {
            result.insert(SavedDraft(id:.legacyPost(legacy.revision),title:"有一份旧版 PO 草稿",
                detail:"原稿没有记录学校。核对学校和发布范围后继续编辑。",images:0,board:legacy.board),at:0)
        }
        if messagesOnly { result = [] }
        do {
            let items = try DialogDraft.list(.init(owner:owner,school:school),in:.shared)
            result += items.map {
                let source = $0.value.isReply ? " · 引用回复" : $0.value.visibleSource.map { " · " + $0.label } ?? ""
                return SavedDraft(id:.message($0.value.conversation,$0.id,$0.key), title:$0.value.peer + source,
                                  detail:String($0.value.text.prefix(96)),images:0)
            }
        } catch { failures.append("私信") }
        if !messagesOnly {
            do {
                let drafts = try ReplyDraft.entries(.init(owner: owner, school: school), notes: .shared)
                result += drafts.map {
                    SavedDraft(id: .comment($0.value.post, $0.id, $0.key),
                               title: $0.value.parent == nil ? "未发出的评论" : "未发出的回复",
                               detail: String($0.value.text.prefix(96)), images: 0)
                }
            } catch { failures.append("评论") }
            do {
                let stories = try StoryDraft.entries(.init(owner:owner,school:school),notes:.shared)
                result += stories.map { value in
                    let row = value.value
                    return SavedDraft(id:.experience(row.topic,row.question,value.id,value.key),
                        title:row.title.isEmpty ? (row.question ? "未发布的提问" : "未发布的经验") : row.title,
                        detail:String(row.postText.prefix(96)),images:0)
                }
            } catch { failures.append("经验与提问") }
        }
        if !messagesOnly && school > 0 {
            do {
                let publications = try PublicationCopy.list(.init(owner:owner,school:school),in:.shared)
                result += publications.map { record in
                    let value = record.value
                    let origin = SavedDraft.Source.publication(value.slot,record.id,record.key)
                    if value.slot.isNotice {
                        return SavedDraft(id:origin,title:value.detail,detail:"打开后核对当前发布权限与版本",images:0)
                    }
                    if case .resubmission = value.slot {
                        return SavedDraft(id:origin,title:"投票修改稿",detail:"打开后核对原题与封面",images:0)
                    }
                    return SavedDraft(id:origin,title:value.title,detail:String(value.detail.prefix(96)),images:0)
                }
            } catch { failures.append("投票与通知") }
            do {
                if let draft = try await MarketDraftStore.shared.read(.init(owner:owner,school:school)) {
                    result.append(SavedDraft(id:.sale(draft.version),title:draft.title.isEmpty ? "未命名闲置" : draft.title,
                                             detail:String(draft.detail.prefix(96)),images:draft.images.count))
                }
            } catch { failures.append("闲置") }
            do {
                let channels = try await DiscussionStorage.shared.pending(server:AppConfig.apiBaseURL,owner:owner,school:school)
                result += channels.map {
                    SavedDraft(id:.channel($0.id,$0.revision),title:$0.title,detail:$0.detail,images:$0.images,file:$0.hasFile)
                }
            } catch { failures.append("圈子") }
        }
        guard !Task.isCancelled, auth.authenticationRevision == revision, id == current,
              auth.profile?.id == owner, auth.profile?.schoolId == profile.schoolId, phase == .active else { return }
        if !failures.isEmpty { issue = failures.joined(separator:"、") + "草稿暂时无法读取" }
        rows = result
        loadedFor = identity
        if !messagesOnly, school > 0 { await activityRows() }
        guard current == id else { return }
        loading = false
    }

    private func activityRows() async {
        guard !messagesOnly, loadedFor == identity, phase == .active,
              let user = auth.profile, let school = user.schoolId, school > 0 else { return }
        let request = UUID(), revision = auth.authenticationRevision
        activityRequest = request
        let place = PrivateNotebook.Space(owner:user.id,school:school)
        let store = ActivityDraftStore.shared
        rows.removeAll { $0.activity?.valid() == false }
        var found = [SavedDraft]()
        var failed = false
        do {
            let ids = try await store.candidates(place)
            let permits = try await APIClient.shared.activityDraftPermits(space:place,candidates:ids,
                                                                          expectedRevision:revision)
            for permit in permits {
                guard activityRequest == request, !Task.isCancelled, phase == .active else { return }
                do {
                    guard let entry = try await store.read(permit) else { continue }
                    let copy = entry.copy
                    let name = copy.input.title.trimmingCharacters(in:.whitespacesAndNewlines)
                    let detail = [permit.team?.name, ActivityTime.short(ActivityTime.iso(copy.input.startsAt))]
                        .compactMap { $0 }.joined(separator:" · ")
                    found.append(SavedDraft(id:.activity(entry.version),title:name.isEmpty ? "未命名活动" : name,
                                             detail:detail,images:copy.jpeg == nil && copy.media == nil ? 0 : 1,
                                             activity:permit))
                } catch CocoaError.fileReadNoPermission { continue }
                  catch { failed = true }
            }
        } catch { failed = true }
        guard !Task.isCancelled, activityRequest == request, loadedFor == identity,
              auth.authenticationRevision == revision, phase == .active else { return }
        rows.removeAll { $0.activity != nil }
        rows += found.filter { $0.activity?.valid() == true }
        activityIssue = failed
        if let removal, removal.activity != nil, !rows.contains(where:{ $0.id == removal.id }) { self.removal = nil }
    }

    private func remove(_ record: SavedDraft) async {
        guard let owner = auth.profile, phase == .active, loadedFor == identity,
              rows.contains(where:{ $0.id == record.id }) else { return }
        do {
            switch record.id {
            case .activity(let version):
                guard let old = record.activity, old.valid(), old.slot.space.owner == owner.id,
                      old.slot.space.school == owner.schoolId else { await load(); return }
                let revision = auth.authenticationRevision
                let refreshed = try await APIClient.shared.activityDraftPermits(space:old.slot.space,
                    candidates:[old.slot.teamId ?? 0],expectedRevision:revision)
                guard let live = refreshed.first, live.slot == old.slot, revision == auth.authenticationRevision,
                      phase == .active, loadedFor == identity else { await load(); return }
                try await ActivityDraftStore.shared.discard(live,version:version)
            case .publication(let slot,let id,let key):
                let space = PrivateNotebook.Space(owner:owner.id,school:owner.schoolId ?? 0)
                if let row = try PrivateNotebook.shared.read(PublicationCopy.self,space:space,shelf:.publications,id:id) {
                    guard row.key == key, row.value.slot == slot else { issue = "草稿已更改，请刷新后重试"; return }
                    try PrivateNotebook.shared.remove(row,space:space,shelf:.publications)
                }
            case .experience(_,_,let id,let key):
                let space = PrivateNotebook.Space(owner:owner.id,school:owner.schoolId ?? 0)
                if let current = try PrivateNotebook.shared.read(StoryDraft.self,space:space,shelf:.experiences,id:id) {
                    guard current.key == key else { issue = "草稿已更改，请刷新后重试"; return }
                    try PrivateNotebook.shared.remove(current,space:space,shelf:.experiences)
                }
            case .comment(_,let id,let key):
                let space = PrivateNotebook.Space(owner: owner.id, school: owner.schoolId ?? 0)
                if let record = try PrivateNotebook.shared.read(ReplyDraft.self, space: space, shelf: .comments, id: id) {
                    guard record.key == key else { issue = "草稿已更改，请刷新后重试"; return }
                    try PrivateNotebook.shared.remove(record, space: space, shelf: .comments)
                }
            case .message(_,let id,let key):
                let space = PrivateNotebook.Space(owner:owner.id,school:owner.schoolId ?? 0)
                if let current = try PrivateNotebook.shared.read(DialogDraft.self,space:space,shelf:.messages,id:id) {
                    guard current.key == key else { issue = "草稿已更改，请刷新后重试"; return }
                    try PrivateNotebook.shared.remove(current,space:space,shelf:.messages)
                }
            case .post(let key,let revision):
                try ComposeDraftStore.shared.replace(nil,owner:owner.id,school:owner.schoolId ?? 0,scope:key,previous:revision)
            case .legacyPost(let revision):
                try ComposeDraftStore.shared.removeLegacy(owner:owner.id,revision:revision)
            case .sale(let version):
                guard let school = owner.schoolId else { return }
                try await MarketDraftStore.shared.remove(.init(owner:owner.id,school:school),version:version)
            case .channel(let scope,let revision): try await DiscussionStorage.shared.erase(scope,revision:revision)
            }
            await load()
        } catch let problem as ToolIssue { issue = problem.localizedDescription }
          catch CocoaError.fileWriteFileExists { issue = "草稿已更改，请刷新后重试" }
          catch { issue = "暂时无法删除，请稍后再试" }
    }
}

private extension SavedDraft {
    @MainActor @ViewBuilder var preview: some View {
        Text(title).font(.body.weight(.semibold)).foregroundStyle(UniColor.ink).lineLimit(2)
        if !detail.isEmpty {
            Text(detail).font(.subheadline).foregroundStyle(UniColor.secondary).lineLimit(2).lineSpacing(2)
        }
        // Attachment metadata follows the same access check as the text.
        if file || images > 0 {
            HStack(spacing:12) {
                if file { Label("有附件",systemImage:"paperclip") }
                if images > 0 { Label("\(images) 张图片",systemImage:"photo") }
            }
            .font(.caption).foregroundStyle(UniColor.tertiary)
        }
    }
}

/// Keep the list usable offline without rendering discussion text from an
/// earlier membership. Only visible rows need an access check.
private struct ChannelDraftPreview: View {
    let scope: DiscussionDraft.Scope
    let draft: SavedDraft
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var verified: String?
    @State private var generation = 0
    private var key: String { "\(auth.circleAccessScope):\(phase == .active):\(generation)" }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            if verified == key, phase == .active { draft.preview }
            else {
                Label("核对圈子权限后显示草稿",systemImage:"lock")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .onDisappear { verified = nil }
        .onCampusBlock(auth) { _ in generation += 1 }
        .onReceive(NotificationCenter.default.publisher(for:.channelsChanged)) { event in
            if event.object == nil || (event.object as? Int64) == scope.circle { generation += 1 }
            if let change = event.object as? ChannelStreamChange,
               case .deleted(let topic) = change, topic.circleId == scope.circle, topic.id == scope.parent {
                generation += 1
            }
        }
        .task(id:key) {
            verified = nil
            guard phase == .active, auth.isAuthenticated, !auth.resolvingCircleAccess,
                  let user = auth.profile, let school = user.schoolId,
                  scope == DiscussionDraft.Scope(server:AppConfig.apiBaseURL,owner:user.id,school:school,
                                                 circle:scope.circle,parent:scope.parent) else { return }
            let ticket = key
            @MainActor func current() -> Bool { !Task.isCancelled && key == ticket && phase == .active }
            do {
                _ = try await ChannelDraftAccess.checked(scope,current:current)
                if current() { verified = ticket }
            } catch { if current() { verified = nil } }
        }
    }
}

private struct RecoverLegacyPost: View {
    let revision: ComposeDraftStore.Revision
    let preferred: ComposeBoard?
    let owner: String
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var campus: AcademicCalendar?
    @State private var failure: String?
    @State private var recovered: ComposeDraftStore.Selection?
    @State private var retry = 0
    private var identity: String { "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)" }

    var body: some View {
        Group {
            if owner != identity || phase == .background {
                Color.clear
            } else if let recovered {
                ComposeSheet(resume:recovered)
            } else {
                NavigationStack {
                    Group {
                        if let failure {
                            UniErrorState(failure) { retry += 1 }
                        } else if let campus, let profile = auth.profile, profile.schoolId == campus.schoolId {
                            UniDirectory(.management) {
                                Section("当前学校") {
                                    Label(campus.schoolName,systemImage:"building.columns")
                                }
                                Section {
                                    ForEach(ComposeBoard.allCases,id:\.rawValue) { board in
                                        if let target = board.target(profile) {
                                            Button { recover(board:board,school:campus.schoolId,target:target) } label: {
                                                HStack {
                                                    VStack(alignment:.leading,spacing:5) {
                                                        Text(board.name(profile)).font(.headline)
                                                        Text(board.title + (preferred == board ? " · 原稿范围" : ""))
                                                            .font(.footnote).foregroundStyle(.secondary)
                                                    }
                                                    Spacer()
                                                    Image(systemName:"chevron.forward").font(.footnote)
                                                }.frame(minHeight:44).contentShape(Rectangle())
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                } header: {
                                    Text("选择范围并继续编辑")
                                } footer: {
                                    Text("旧版未记录学校。选择后会将原稿转入本校草稿箱，已有草稿会保留。请在发布前核对正文、配图和关联内容。")
                                }
                            }
                        } else { UniBusy("核对当前学校…") }
                    }
                    .navigationTitle("恢复旧版 PO").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                    }
                }
                .task(id:"\(identity):\(phase == .active):\(retry)") { await check() }
            }
        }
    }

    private func check() async {
        guard phase == .active, owner == identity, let profile = auth.profile else { return }
        campus = nil
        failure = nil
        do {
            let calendar = try await APIClient.shared.academicCalendar()
            guard !Task.isCancelled, owner == identity, phase == .active else { return }
            guard calendar.schoolId == profile.schoolId, !calendar.schoolName.isEmpty,
                  ComposeDraftStore.shared.legacy(owner:profile.id)?.revision == revision else {
                throw ToolIssue("草稿或学校已变化，请返回草稿箱重新查看。")
            }
            campus = calendar
        } catch {
            if !Task.isCancelled, owner == identity, phase == .active { failure = error.localizedDescription }
        }
    }

    private func recover(board:ComposeBoard,school:Int64,target:Int64) {
        guard phase == .active, owner == identity, let profile = auth.profile,
               campus?.schoolId == school, recovered == nil else { return }
        do {
            recovered = try ComposeDraftStore.shared.recoverLegacySelection(revision:revision,profile:profile,
                school:school,board:board,target:target)
        } catch { failure = error.localizedDescription }
    }
}

private struct ReopenPublication: View {
    let slot: PublicationCopy.Slot
    let id,key: UUID
    let space: PrivateNotebook.Space
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var record: PublicationCopy.Record?
    @State private var original: CampusItem?
    @State private var issue: String?
    private var active:Bool {
        auth.profile?.id == space.owner && auth.profile?.schoolId == space.school && phase != .background
    }

    var body: some View {
        Group {
            if active, let record {
                if slot.isNotice {
                    BulletinEditor(original:nil,school:space.school,requested:record) { _ in }
                } else {
                    CampusComposer(kind:.poll,suggested:slot == .works ? "摄影" : "投票",
                                   resubmission:original,requested:record) {}
                }
            } else {
                SchoolSheet {
                    Group {
                        if !active { UniFeedback("无法读取草稿", systemImage: "lock") }
                        else if let issue { UniErrorState(issue) { Task { await check() } } }
                        else { UniBusy("正在核对原稿…") }
                    }.navigationTitle("恢复草稿").navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .task(id:"\(auth.authenticationRevision):\(active)") {
            if active && record == nil { await check() }
        }
    }

    private func check() async {
        let revision = auth.authenticationRevision
        guard active else { return }
        original = nil; record = nil; issue = nil
        do {
            guard let row = try PrivateNotebook.shared.read(PublicationCopy.self,space:space,shelf:.publications,id:id),
                  row.key == key, row.value.slot == slot else { throw ToolIssue("草稿已变化，请刷新后重试。") }
            if case .resubmission(let source) = slot {
                let entry = try await APIClient.shared.campusItem(source)
                guard active, revision == auth.authenticationRevision, !Task.isCancelled else { return }
                guard entry.id == source, entry.canResubmitPoll else {
                    throw ToolIssue("原题已不能修改，草稿仍在本机。")
                }
                original = entry
            }
            if active, revision == auth.authenticationRevision, !Task.isCancelled { record = row }
        } catch {
            if active, revision == auth.authenticationRevision, !Task.isCancelled { issue = error.localizedDescription }
        }
    }
}
