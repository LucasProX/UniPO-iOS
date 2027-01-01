import SwiftUI
import UniPOCore
import UniPOUI

struct ChannelSpace: View {
    private enum ManagementPage: Hashable { case sections, profile }
    let id: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var membershipRequest = UUID()
    @State private var joinedFeedback = 0
    @State private var group: CampusCircle?
    @State private var rooms: [ChannelSection] = []
    @State private var tab = 0
    @State private var section: Int64?
    @State private var mode = "all"
    @State private var format = "all"
    @State private var announcement = false
    @State private var search = false
    @State private var query = ""
    @State private var report = false
    @State private var writing = false
    @State private var uploading = false
    @State private var exit = false
    @State private var issue: String?
    @State private var loadingError: String?
    @State private var version = 0
    @State private var busy = false
    @State private var request: UUID?
    @State private var topics = CommunityList<ChannelTopic>()
    @State private var files = CommunityList<ChannelFile>()
    @State private var expandedFile: Int64?
    @State private var members = CommunityList<ChannelMember>()
    @State private var attachment: ChannelFile?
    @State private var openThread: Int64?
    @State private var management: ManagementPage?
    private var room: ChannelSection? { rooms.first { $0.id == section } }
    @State private var bound: String?
    @State private var verified: String?
    @State private var confirmedVersion = -1
    @State private var lastFilter: String?
    private var scope: String { auth.circleAccessScope }
    private var available: Bool { scenePhase != .background && !auth.resolvingCircleAccess }
    private var valid: Bool { available && verified == scope }
    private var filter: String { "\(scope)|\(tab)|\(section ?? -1)|\(mode)|\(format)|\(query)" }
    private var key: String { "\(filter)|\(confirmedVersion)|\(valid && group?.joined == true)" }

    var body: some View {
        Group {
            if valid, let group { content(group) }
            else if let loadingError {
                UniErrorState(loadingError) { Task { await reload() } }
            } else { UniBusy() }
        }
        .background(UniColor.surface)
        .tint(UniColor.link)
        .navigationTitle(valid ? (group?.name ?? "兴趣圈") : "兴趣圈").navigationBarTitleDisplayMode(.inline)
        .overlay { if scenePhase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
        .task(id: "\(version)|\(scope)|\(available)") {
            if bound != scope {
                invalidate(reset: true)
                bound = scope
            }
            guard available else { invalidate(); return }
            if !valid || confirmedVersion != version { await reload() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { invalidate() }
        }
        .task(id: key) {
            guard valid, group?.joined == true else { return }
            if filter != lastFilter {
                expandedFile = nil
                switch tab {
                case 0: topics.clear()
                case 1: files.clear()
                default: members.clear()
                }
            }
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            if !Task.isCancelled {
                let changed = filter != lastFilter
                lastFilter = filter
                await load(clear: changed)
            }
        }
        .onChange(of: tab) { _, _ in mode = "all"; format = "all"; query = ""; search = false }
        .onCampusBlock(auth) { _ in
            invalidate()
            version += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .channelsChanged)) { event in
            if event.object == nil { invalidate() }
            if let left = event.object as? Int64 {
                guard left == id else { return }
                invalidate(reset: true)
                dismiss()
                return
            }
            if let change = event.object as? ChannelStreamChange {
                switch change {
                case .joined(let value): guard value == id else { return }
                case .updated(let topic):
                    guard topic.circleId == id, topic.parentId == nil, valid else { return }
                    topics.update(topic)
                    return
                case .published(let topic), .deleted(let topic):
                    guard topic.circleId == id, topic.parentId == nil else { return }
                }
            }
            version += 1
        }
        .onReceive(NotificationCenter.default.publisher(for:.communityConfirmation)) { note in
            guard let event = note.object as? CommunityConfirmation,
                  event.revision == auth.authenticationRevision, mode == "saved", !event.value.on else { return }
            switch event.mark {
            case .topicSave(let parent, let key) where parent == id: topics.remove(key)
            case .fileSave(let parent, let key) where parent == id:
                if expandedFile == key { expandedFile = nil }
                files.remove(key)
            default: break
            }
        }
        .uniNavigationDestination(item: $openThread) { topicID in
            ChannelThread(group: id, id: topicID, fromCircle: true)
        }
        .uniNavigationDestination(item: $management) { page in
            if valid, let group, group.id == id, group.joined,
               (page == .sections ? group.manages : group.mine) {
                if page == .sections { SectionManager(group: group) }
                else { ChannelEditor(group: group) }
            } else { UniFeedback("当前无法管理这个兴趣圈", systemImage:"lock") }
        }
        .channelAlert($issue)
        .sensoryFeedback(.success,trigger:joinedFeedback)
    }

    private func content(_ group: CampusCircle) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: size.isAccessibilitySize || heightClass == .compact ? [] : [.sectionHeaders]) {
                banner(group)
                if group.joined {
                    Section {
                        if filter == lastFilter { detail(group) }
                        else { UniBusy().frame(maxWidth:.infinity,minHeight:70) }
                    } header: { controls(group) }
                } else {
                    introduction(group)
                }
            }
        }
        .studentPlates(group.joined && tab == 0 && filter == lastFilter ? topics.rows.map(\.author.uid) : [])
        .safeAreaInset(edge:.bottom,spacing:0) {
            if !group.joined {
                Button { Task { await join() } } label: {
                    HStack(spacing:10) {
                        if busy { UniBusy().tint(UniColor.actionInk) }
                        Text(busy ? "正在加入…" : "加入兴趣圈").font(.headline)
                    }
                    .foregroundStyle(UniColor.actionInk).frame(maxWidth:.infinity,minHeight:48)
                    .background(UniColor.actionFill,in:RoundedRectangle(cornerRadius:14,style:.continuous))
                    .animation(still ? nil : UniMotion.feedback,value:busy)
                }
                .buttonStyle(TactileButton(preserveBusyLabel: busy)).disabled(busy)
                .padding(.horizontal,18).padding(.vertical,10).background(UniColor.surface)
            }
        }
        .refreshable { await reload(); await load() }.scrollDismissesKeyboard(.immediately)
        .toolbar {
            UniTopGroup(placement: .topBarTrailing) {
                CardTrigger(link: .channel(group.id), title: group.name, detail: group.description)
                circleOptions(group)
            }
        }
        .uniConfirmationDialog(group.mine ? "解散会清除共享文件，成员也将失去访问权。可先转让给其他成员。" : "退出后将失去圈内话题和文件的访问权。",
                            isPresented: $exit, titleVisibility: .visible) {
            Button(group.mine ? "确认解散" : "确认退出", role: .destructive) { Task { await leave(group) } }
            Button("取消", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $report) { FlagForm(kind: .circle, id: group.id).environment(auth) }
        .fullScreenCover(isPresented: $announcement) {
            if valid && group.joined { SchoolSheet {
                ScrollView {
                    Text(group.announcement ?? "").font(.body).lineSpacing(5).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }.navigationTitle("圈内公告").navigationBarTitleDisplayMode(.inline)
            }.environment(auth) }
            else { CampusPageUnavailable("暂时无法查看这条公告") }
        }
        .fullScreenCover(isPresented: $uploading) {
            if valid && group.joined && group.mayShare {
                NavigationStack { ChannelUpload(group: group) }.environment(auth)
            } else { CampusPageUnavailable("暂时无法上传文件") }
        }
        .fullScreenCover(isPresented: $writing, onDismiss: { attachment = nil }) {
            SchoolSheet(showsClose:false) {
                ChannelComposer(group: group, room: room, attachment: attachment, standalone:true) { _ in }
            }.environment(auth)
        }
    }

    private func circleOptions(_ group: CampusCircle) -> some View {
        let viewer = scope
        func current() -> Bool {
            scenePhase == .active && valid && viewer == scope && group.id == id && self.group == group
        }
        return UniMenu {
            if group.joined && group.manages {
                UniMenuOption("频道管理", systemImage: "bubble.left.and.bubble.right") {
                    if current() { management = .sections }
                }
            }
            if group.joined && group.mine {
                UniMenuOption("资料与公告", systemImage: "pencil") {
                    if current() { management = .profile }
                }
                UniMenuOption("成员管理", systemImage: "person.2") {
                    if current() { tab = 2 }
                }
            } else {
                UniMenuOption("举报兴趣圈", systemImage: "flag") {
                    if current() { report = true }
                }
            }
            if group.joined {
                UniMenuOption(group.mine ? "解散兴趣圈" : "退出兴趣圈",
                              systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    if current() { exit = true }
                }
            }
        } label: { UniBarGlyph(.more) }
        .accessibilityLabel("圈子选项")
    }

    @ViewBuilder private func banner(_ group: CampusCircle) -> some View {
        if group.joined {
            // Let the post, not another full-width copy of the cover, lead a member's visit.
            let stacked = size >= .xxLarge
            let layout = stacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if let cover = group.coverPhoto {
                    ChannelCoverArt(target: cover, pixels: 360) { ChannelInitial(name: group.name) }
                        .aspectRatio(CGFloat(CircleCover.aspect), contentMode: .fit)
                        .frame(width: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    DirectoryPortrait(group: group, size: 46)
                }
                VStack(alignment: .leading, spacing: 5) {
                    if stacked || group.name.count > 10 {
                        Text(group.name).font(.headline).foregroundStyle(UniColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !group.description.channelText.isEmpty {
                        Text(group.description).uniFont(14, weight: .medium).foregroundStyle(UniColor.inkSoft)
                            .lineLimit(stacked ? nil : 2).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("\(group.memberCount) 位成员  ·  \(group.topicCount) 个话题  ·  \(group.resourceCount) 份文件")
                        .font(.caption).monospacedDigit().foregroundStyle(UniColor.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 17).padding(.top, 10).padding(.bottom, 7)
            if let note = group.announcement, !note.channelText.isEmpty {
                Button { announcement = true } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "megaphone").foregroundStyle(UniColor.link)
                        Text("公告").foregroundStyle(UniColor.link).fontWeight(.semibold).fixedSize()
                        Text(note).foregroundStyle(UniColor.secondary)
                            .lineLimit(size.isAccessibilitySize ? 3 : 1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.caption2).foregroundStyle(UniColor.tertiary)
                    }
                    .font(.footnote).padding(.vertical, 7)
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale: 0.99))
                .multilineTextAlignment(.leading).padding(.horizontal, 17)
            }
            Divider().padding(.horizontal, 17)
        } else if let cover = group.coverPhoto {
            ChannelCoverArt(target: cover, pixels: 720) { ChannelInitial(name: group.name) }
                .aspectRatio(CGFloat(CircleCover.aspect), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16).padding(.top, 6)
        }
    }

    private func introduction(_ group:CampusCircle) -> some View {
        let metrics = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8)) :
            AnyLayout(HStackLayout(spacing:18))
        return VStack(alignment:.leading,spacing:18) {
            VStack(alignment:.leading,spacing:7) {
                if !group.category.channelText.isEmpty {
                    Text(group.category).font(.subheadline.weight(.medium)).foregroundStyle(group.accent)
                }
                Text(group.name).font(.title.bold()).fixedSize(horizontal:false,vertical:true)
                metrics {
                    statistic(group.memberCount,label:"成员")
                    statistic(group.topicCount,label:"话题")
                    statistic(group.resourceCount,label:"文件")
                }.padding(.top,4)
            }
            Divider()
            UserProfileLink(uid:group.owner.uid,name:group.owner.nickname) {
                HStack(spacing:12) {
                    UniAvatar(url:group.owner.avatarUrl,name:group.owner.nickname,size:42,shape:.circle)
                    VStack(alignment:.leading,spacing:4) {
                        Text("圈主 · " + group.owner.nickname).font(.headline)
                        if let date = BulletinDraft.parse(group.createdAt) {
                            Text("创建于 " + String(BulletinDraft.campusStamp(date).split(separator:" ").first ?? ""))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }
            Text(group.description).font(.body).lineSpacing(5).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            Label("加入后可查看公告、参与讨论和阅读共享文件。这个圈子的话题也可能出现在你的推荐中。",systemImage:"lock")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                .padding(15).frame(maxWidth:.infinity,alignment:.leading)
                .background(UniColor.paper,in:RoundedRectangle(cornerRadius:13,style:.continuous))
        }.padding(.horizontal,20).padding(.vertical,18)
    }

    private func statistic(_ value:Int,label:String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:5) {
            Text(value,format:.number).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }.accessibilityElement(children:.combine)
    }

    private func controls(_ group: CampusCircle) -> some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        return VStack(spacing: 2) {
            HStack(spacing: 2) {
                UniChoiceBar("内容",selection:$tab,[(0,"讨论"),(1,"共享文件"),(2,"成员")])
                if tab != 2 {
                    Button {
                        withAnimation(still ? nil : UniMotion.change) { search.toggle() }
                        if !search { query = "" }
                    } label: {
                        Group {
                            if search { UniBarGlyph(.close, size: 20) }
                            else { Image(systemName: "magnifyingglass") }
                        }
                        .frame(width:44,height:44).contentShape(Rectangle())
                    }.buttonStyle(TactileButton())
                    .accessibilityLabel(search ? "关闭搜索" : tab == 0 ? "搜索话题" : "搜索共享文件")
                    .accessibilityIdentifier(tab == 0 ? "circle.topics.search" : "circle.files.search")
                }
                if tab == 0 && (group.manages || room?.announcementsOnly != true) {
                    Button { writing = true } label: {
                        Image(systemName:"square.and.pencil").frame(width:44,height:44).contentShape(Rectangle())
                    }.buttonStyle(TactileButton()).accessibilityLabel("发话题").foregroundStyle(group.accent)
                } else if tab == 1 && group.mayShare {
                    Button { uploading = true } label: {
                        Image(systemName:"square.and.arrow.up").frame(width:44,height:44).contentShape(Rectangle())
                    }.buttonStyle(TactileButton()).accessibilityLabel("上传共享文件").foregroundStyle(group.accent)
                }
            }.padding(.leading, 9).padding(.trailing, tab == 2 ? 9 : 7).padding(.top, 2)
            if search && tab != 2 {
                CommunitySearchField(query: $query, placeholder: tab == 0 ? "搜索标题或讨论内容" : "搜索文件、标题或说明")
                    .padding(.horizontal, 16)
            }
            if tab != 2 {
                layout {
                    if tab == 0 {
                        StripPicker(labels: ["全部", "综合"] + rooms.map(\.name), selected: room?.name ?? (section == 0 ? "综合" : "全部"),
                                    tint: group.accent, inset: 8, restingFill: .clear) { name in
                            section = name == "综合" ? 0 : rooms.first { $0.name == name }?.id
                        }
                    } else {
                        StripPicker(labels: ["全部", "PDF", "笔记"], selected: format == "pdf" ? "PDF" : format == "notes" ? "笔记" : "全部",
                                    tint: group.accent, inset: 8, restingFill: .clear) { value in
                            format = value == "PDF" ? "pdf" : value == "笔记" ? "notes" : "all"
                        }
                    }
                    UniSelectionField("筛选", selection: $mode,
                                      [("all", "全部来源"), ("mine", "我发布的"), ("saved", "已收藏")], compact: true)
                        .padding(.trailing, 14).padding(.leading, size.isAccessibilitySize ? 16 : 0)
                }
            }
            Divider()
        }.background(UniColor.surface)
    }

    @ViewBuilder
    private func detail(_ group: CampusCircle) -> some View {
        switch tab {
        case 0:
            if let room, !room.description.isEmpty {
                Text(room.description + (room.announcementsOnly && !group.manages ? " · 仅管理人员可发布" : ""))
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.top, 9)
            }
            ForEach(topics.rows) { topic in
                ChannelTopicRow(topic: topic, group: group, open: { openThread = topic.id },
                                update: { item in
                                    if mode == "saved" && item.favorite != true { topics.remove(item.id) }
                                    else { topics.update(item) }
                                }, deleted: { topics.remove(topic.id) })
                Divider()
            }
            CommunityFooter(page: topics, empty: "没有相关讨论", icon: "text.bubble") { await load(more: $0) }
        case 1:
            ForEach(files.rows) { file in
                ChannelFileCard(file: file, expandedFile: $expandedFile,
                                attach: { attachment = file; writing = true },
                                deleted: {
                                    if expandedFile == file.id { expandedFile = nil }
                                    files.remove(file.id)
                                })
                    .padding(.horizontal, 17).padding(.top, 16)
            }
            CommunityFooter(page: files, empty: "还没有相关文件", icon: "folder") { await load(more: $0) }
            Text(group.mayShare ? "成员可上传和下载 · 每份最多 5 MB" : "仅管理人员可上传 · 成员可下载和收藏")
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 15)
        default:
            ForEach(members.rows) { member in
                ChannelMemberRow(group: group, member: member)
                Divider().padding(.leading, 73)
            }
            CommunityFooter(page: members, empty: "没有可见成员", icon: "person.2") { await load(more: $0) }
        }
    }

    private func invalidate(reset: Bool = false) {
        membershipRequest = UUID()
        busy = false
        request = nil
        verified = nil
        confirmedVersion = -1
        group = nil
        loadingError = nil
        issue = nil
        report = false
        exit = false
        if reset { query = ""; search = false; lastFilter = nil }
        clearPrivateContent(keepingPosition: !reset)
    }

    private func clearPrivateContent(keepingPosition: Bool = false) {
        expandedFile = nil
        management = nil
        writing = false
        uploading = false
        announcement = false
        attachment = nil
        if !keepingPosition { openThread = nil; section = nil }
        rooms = []
        topics.clear(preservingWindow: keepingPosition)
        files.clear(preservingWindow: keepingPosition)
        members.clear(preservingWindow: keepingPosition)
    }

    private func reload() async {
        guard available else { return }
        let identity = scope
        let requestedVersion = version
        let operation = UUID()
        request = operation
        loadingError = nil
        do {
            let current = try await APIClient.shared.campusCircle(id)
            guard request == operation, identity == scope, available, !Task.isCancelled else { return }
            guard current.id == id else { throw ToolIssue("兴趣圈已不可见") }
            if current.joined {
                let result = try await APIClient.shared.sections(id)
                guard request == operation, identity == scope, available, !Task.isCancelled else { return }
                guard result.allSatisfy({ $0.id > 0 && $0.circleId == id }) else { throw ToolIssue("频道信息已变化，请刷新。") }
                rooms = result
                if !current.mayShare { uploading = false }
                if let section, section > 0, !result.contains(where: { $0.id == section }) { self.section = nil }
            } else { clearPrivateContent() }
            withAnimation(still || group?.joined != false || !current.joined ? nil : UniMotion.transition) {
                group = current
            }
            verified = identity
            confirmedVersion = requestedVersion
        } catch {
            if request == operation && identity == scope && available && !Task.isCancelled {
                invalidate()
                loadingError = error.localizedDescription
            }
        }
    }

    private func load(more: Bool = false, clear: Bool = false) async {
        guard valid, group?.joined == true, !more || filter == lastFilter else { return }
        let scope = key
        let revision = auth.authenticationRevision
        let read = CommunityMarks.shared.startRead()
        let text = query.channelText
        switch tab {
        case 0:
            await topics.reload(clear: clear, more: more, preservingWindow: !clear) { cursor in
                let result = try await APIClient.shared.channelTopics(id, section: section, mode: mode, search: text, cursor: cursor)
                guard scope == key, !Task.isCancelled else { throw CancellationError() }
                guard result.items.allSatisfy({ item in
                    item.circleId == id && item.id > 0 && item.parentId == nil &&
                        (item.file == nil || item.file?.circleId == id) && (section == nil || (item.sectionId ?? 0) == section)
                }) else { throw ToolIssue("讨论所属频道已变化，请刷新。") }
                for item in result.items {
                    CommunityMarks.shared.accept(item.saveMark,value:item.saveValue,revision:revision,read:read)
                    CommunityMarks.shared.accept(item.heartMark,value:item.heartValue,revision:revision,read:read)
                }
                return result
            }
        case 1:
            let applied = await files.applyWindow(clear: clear, more: more, preservingWindow: !clear) { cursor in
                let result = try await APIClient.shared.channelResources(id, search: text, mode: mode, format: format, cursor: cursor)
                guard scope == key, !Task.isCancelled else { throw CancellationError() }
                guard result.items.allSatisfy({ $0.id > 0 && $0.circleId == id }) else {
                    throw ToolIssue("共享文件所属圈子已变化，请刷新。")
                }
                for item in result.items {
                    CommunityMarks.shared.accept(item.saveMark,value:item.saveValue,revision:revision,read:read)
                }
                return result
            }
            if applied, scope == key, !Task.isCancelled, let open = expandedFile,
               !files.rows.contains(where: { $0.id == open }) {
                expandedFile = nil
            }
        default:
            await members.reload(clear: clear, more: more, preservingWindow: !clear) { cursor in
                let result = try await APIClient.shared.circleMembers(id, cursor: cursor)
                guard scope == key, !Task.isCancelled else { throw CancellationError() }
                return result
            }
        }
        guard scope == key, !Task.isCancelled else { return }
        if (tab == 0 && topics.error != nil) || (tab == 1 && files.error != nil) || (tab == 2 && members.error != nil) {
            await reload()
        }
    }

    private func join() async {
        guard !busy, valid, group?.joined == false, scenePhase == .active else { return }
        let ticket = UUID()
        membershipRequest = ticket
        busy = true
        defer { if ticket == membershipRequest { busy = false } }
        let identity = scope
        do {
            let current = try await APIClient.shared.joinCircle(id, joined: true)
            guard identity == scope, valid, membershipRequest == ticket, !Task.isCancelled else { return }
            guard current.id == id, current.joined else { throw ToolIssue("还未确认加入，请刷新后重试。") }
            joinedFeedback += 1
            ChannelStreamChange.joined(id).notify()
        } catch { if ticket == membershipRequest && identity == scope && valid { issue = error.localizedDescription } }
    }

    private func leave(_ group: CampusCircle) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let revision = auth.authenticationRevision
        do {
            if group.mine { try await APIClient.shared.closeCircle(id) }
            else { _ = try await APIClient.shared.joinCircle(id, joined: false) }
            guard revision == auth.authenticationRevision else { return }
            invalidate(reset: true)
            NotificationCenter.default.post(name: .channelsChanged, object: id)
        } catch { if revision == auth.authenticationRevision { issue = error.localizedDescription } }
    }
}

private struct ChannelMemberRow: View {
    let group: CampusCircle
    let member: ChannelMember
    @Environment(AuthStore.self) private var auth
    @State private var action: String?
    @State private var issue: String?
    @State private var busy = false

    private var moderator: Bool { member.membership == "MODERATOR" }
    private var role: String { moderator ? "取消协管" : "设为协管" }

    var body: some View {
        HStack(spacing: 12) {
            UserProfileLink(uid: member.user.uid, name: member.user.nickname) {
                HStack(spacing: 12) {
                    UniAvatar(url: member.user.avatarUrl, name: member.user.nickname, size: 43, shape: .circle)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(member.user.nickname).font(.headline).lineLimit(1)
                        Text("加入于 " + MessageTimeline.label(member.joinedAt)).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }
            if member.membership == "OWNER" {
                Label("圈主", systemImage: "crown.fill").font(.caption).foregroundStyle(UniColor.gold)
            } else {
                if moderator { Text("协管").font(.caption.weight(.medium)).foregroundStyle(group.accent) }
                if group.joined && group.mine {
                    UniMenu {
                        UniMenuOption(role, systemImage: "shield") { action = role }
                        UniMenuOption("转让圈主", systemImage: "crown") { action = "转让圈主" }
                        UniMenuOption("移出圈子", systemImage: "person.badge.minus", role: .destructive) { action = "移出圈子" }
                    } label: {
                        UniBarGlyph(.more, size: 20).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.disabled(busy).accessibilityLabel("管理成员")
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .uniConfirmationDialog(member.user.nickname, isPresented: Binding(get: { action != nil },
                            set: { if !$0 { action = nil } }), titleVisibility: .visible, presenting: action) { choice in
            Button(choice, role: choice == "设为协管" ? nil : .destructive) { Task { await apply(choice) } }
            Button("取消", role: .cancel) {}
        } message: { choice in
            switch choice {
            case "转让圈主": Text("确认后你将成为普通成员，原圈子封面会移除。新圈主可以重新设置。")
            case "移出圈子": Text("该成员将无法重新加入。")
            case "设为协管": Text("协管员可以整理频道、置顶话题、停止回复和移除内容。")
            default: Text("对方将恢复为普通成员。")
            }
        }
        .channelAlert($issue)
    }

    private func apply(_ choice: String) async {
        guard !busy, group.joined, group.mine, member.membership != "OWNER",
              choice == role || choice == "转让圈主" || choice == "移出圈子" else { return }
        busy = true
        defer { busy = false }
        let revision = auth.authenticationRevision
        do {
            if choice == role {
                _ = try await APIClient.shared.moderator(group.id, user: member.user.id, enabled: !moderator)
            } else {
                _ = try await APIClient.shared.manageMember(group.id, user: member.user.id, transfer: choice == "转让圈主")
            }
            if revision == auth.authenticationRevision {
                NotificationCenter.default.post(name: .channelsChanged, object: nil)
            }
        } catch { if revision == auth.authenticationRevision { issue = error.localizedDescription } }
    }
}
