import SwiftUI
import UniPOUI
import UniPOCore

struct StudentDirectory: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var lane:ContactLane
    @State private var results=CommunityList<StudentContact>()
    @State private var query=""
    @State private var profile:StudentContact?
    @State private var chat:ConversationView?
    @State private var find=false
    @State private var remove:StudentContact?
    @State private var unsubscribe:StudentContact?
    @State private var issue:String?
    @State private var working:Int64?
    @State private var refresh=0
    @State private var actionToken: UUID?
    private var viewer: TeamViewer { TeamViewer(auth) }

    init(_ initial:ContactLane = .friends) { _lane=State(initialValue:initial) }

    private var key:String {
        "\(viewer.revision)-\(viewer.user ?? 0)-\(viewer.school ?? 0)-\(phase == .active)-\(lane.id)-\(refresh)-\(query.channelText)"
    }
    var body:some View {
        VStack(spacing:8) {
            HStack(spacing:6) {
                CommunitySearchField(query:$query,placeholder:"搜索联系人昵称或 ID")
                Button { find=true } label: {
                    Image(systemName:"person.badge.plus").frame(width:44,height:44)
                }.accessibilityLabel("查找同学")
            }
            .padding(.leading,16).padding(.trailing,7)
            UniChoiceBar("关系",selection:$lane, values: ContactLane.allCases) { $0.title }.padding(.horizontal,16)
            if phase == .active { list }
            else { Color(uiColor:.systemBackground) }
        }
        .navigationTitle("同校联系人").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopGroup(placement:.topBarTrailing) {
                UniNavigationLink { CampusScanner() } label: {
                    Image(systemName:"viewfinder").accessibilityLabel("扫一扫")
                }
                UniNavigationLink { IntroductionPassView() } label: {
                    Image(systemName:"qrcode").accessibilityLabel("出示名片码")
                }
            }
        }
        .task(id:key) {
            results.clear()
            issue=nil
            guard phase == .active, auth.isAuthenticated, !Task.isCancelled else { return }
            if query.channelText.utf16.count>40 { issue="搜索内容最多 40 个字符"; return }
            if !query.channelText.isEmpty {
                do { try await Task.sleep(for:.milliseconds(260)) } catch { return }
            }
            await load()
        }
        .onChange(of:viewer) { _,_ in reset(clearSheets:true) }
        .onChange(of:phase) { _,next in
            if next == .background { reset(clearSheets:false) }
        }
        .onCampusBlock(auth) { event in
            if event.blocked {
                if chat?.peer.uid == event.uid { chat=nil }
                if remove?.uid == event.uid { remove=nil }
                if unsubscribe?.uid == event.uid { unsubscribe=nil }
                if let row=results.rows.first(where:{ $0.uid==event.uid }) {
                    results.remove(row.id)
                    if working == row.id { actionToken=nil; working=nil }
                }
            }
            refresh+=1
        }
        .fullScreenCover(item:$profile,onDismiss:{ refresh+=1 }) { PublicProfileView(uid:$0.uid).environment(auth) }
        .fullScreenCover(item:$chat) { MessagesView(initialConversation:$0).environment(auth) }
        .uniNavigationDestination(isPresented: $find) {
            SearchView(initialScope: .users, pushed: true).environment(auth)
        }
        .onChange(of: find) { wasOpen, open in if wasOpen && !open { refresh += 1 } }
        .uniConfirmationDialog("移除这位粉丝？",isPresented:Binding(get:{remove != nil},set:{if !$0 {remove=nil}}),
                            presenting:remove) { student in
            Button("移除 "+student.nickname,role:.destructive) { run(student,.remove) }
        } message: { _ in Text("对方可以重新关注你。你的关注状态会保留。") }
        .uniConfirmationDialog("取消关注？",isPresented:Binding(get:{unsubscribe != nil},set:{if !$0 {unsubscribe=nil}}),
                            presenting:unsubscribe) { student in
            Button("取消关注 "+student.nickname,role:.destructive) { run(student,.unsubscribe) }
        } message: { _ in Text("你将不再从关注页收到这位同学的新动态。") }
    }

    private var list:some View {
        ScrollView {
            LazyVStack(spacing:0) {
                if let issue { Text(issue).font(.footnote).foregroundStyle(.secondary).padding() }
                ForEach(results.rows) { student in
                    row(student)
                    Divider().padding(.leading,73)
                }
                CommunityFooter(page:results,empty:emptyTitle,icon:"person.2") { await load(more:$0) }
                if results.fetched && results.rows.isEmpty && query.isEmpty {
                    Button("查找同学") { find=true }.buttonStyle(UniAction())
                }
            }
        }.scrollDismissesKeyboard(.interactively).refreshable { await load() }
    }
    private var emptyTitle:String {
        if !query.channelText.isEmpty { return "没有找到匹配的联系人" }
        switch lane {
        case .friends:return "还没有互关的同学"
        case .followers:return "还没有同学关注你"
        case .following:return "还没关注同学"
        }
    }

    private func row(_ value:StudentContact) -> some View {
        let layout=type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout(spacing:6))
        let nameLayout=type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                                         : AnyLayout(HStackLayout(spacing:4))
        return layout {
            Button { profile=value } label: {
                HStack(spacing:11) {
                    UniAvatar(url:value.avatarUrl,name:value.nickname,size:46,shape:.circle)
                    VStack(alignment:.leading,spacing:3) {
                        nameLayout {
                            Text(value.nickname).font(.body.weight(.semibold)).lineLimit(type.isAccessibilitySize ? nil : 1)
                            StudentMarks(uid:value.uid,direct:value.card,level:true).layoutPriority(1)
                        }
                        Text(value.subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? nil : 2)
                    }
                }
                .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack(spacing:3) {
                if value.following && value.followedBy {
                    if working == value.id { UniBusy().frame(minWidth: 52, minHeight: 44) }
                    else { Button("私信") { run(value,.message) }.buttonStyle(UniAction()).buttonBorderShape(.capsule) }
                } else {
                    let caption = value.following ? "已关注" : (value.followedBy ? "回关" : "关注")
                    Button {
                        if value.following { unsubscribe = value } else { run(value, .follow) }
                    } label: {
                        SocialFollowLabel(title: caption, following: value.following, busy: working == value.id)
                    }
                    .buttonStyle(TactileButton(scale: 0.95, preserveBusyLabel: true))
                    .accessibilityLabel(caption)
                }
                UniMenu {
                    UniMenuOption("查看主页",systemImage:"person.crop.circle") { profile=value }
                    UniMenuOption("发私信",systemImage:"message") { run(value,.message) }
                    if value.following { UniMenuOption("取消关注",role:.destructive) { unsubscribe=value } }
                    if lane == .followers && value.followedBy { UniMenuOption("移除粉丝",role:.destructive) { remove=value } }
                } label: {
                    UniBarGlyph(.more, size: 20).frame(width:40,height:44).contentShape(Rectangle())
                }.accessibilityLabel("管理"+value.nickname+"的关注关系")
            }.fixedSize(horizontal:!type.isAccessibilitySize,vertical:false).font(.subheadline).disabled(working != nil)
        }.padding(.leading,16).padding(.trailing,5).padding(.vertical,11)
    }

    private enum Action { case message,follow,unsubscribe,remove }
    private func reset(clearSheets:Bool) {
        actionToken=nil
        working=nil
        remove=nil
        unsubscribe=nil
        query=""
        results.clear()
        if clearSheets { profile=nil; chat=nil; find=false }
    }

    private func run(_ target:StudentContact,_ action:Action) {
        guard working==nil, phase == .active, auth.isAuthenticated, results.rows.contains(target) else { return }
        let owner=viewer, token=UUID()
        actionToken=token
        working=target.id
        issue=nil
        Task { @MainActor in
            defer { if token==actionToken { working=nil; actionToken=nil } }
            guard owner==viewer, token==actionToken else { return }
            do {
                switch action {
                case .remove:try await APIClient.shared.removeFollower(uid:target.uid)
                case .follow,.unsubscribe:
                    try await APIClient.shared.setFollowing(uid:target.uid,following:action == .follow)
                case .message:
                    let value=try await APIClient.shared.createConversation(peerUid:target.uid)
                    guard owner==viewer, token==actionToken, phase == .active else { return }
                    guard value.peer.uid==target.uid else { throw URLError(.cannotParseResponse) }
                    chat=value
                    return
                }
                guard owner==viewer, token==actionToken else { return }
                NotificationCenter.default.post(name:.unipoRelationshipsChanged,object:nil)
                refresh+=1
            } catch { if owner==viewer, token==actionToken { issue=error.localizedDescription } }
        }
    }

    private func load(more:Bool=false) async {
        guard phase == .active, auth.isAuthenticated, !Task.isCancelled else { return }
        let scope=key
        await results.reload(more:more) { cursor in
            let response=try await APIClient.shared.contacts(lane,text:query.channelText,cursor:cursor)
            guard key==scope else { throw CancellationError() }
            return response
        }
        guard key==scope,!Task.isCancelled,!more,lane == .followers,query.channelText.isEmpty,
              results.fetched,!results.loading,results.error==nil,phase == .active,
              chat == nil, profile == nil, !find else { return }
        do {
            try await APIClient.shared.markFollowersSeen()
            guard key==scope,!Task.isCancelled else { return }
            NotificationCenter.default.post(name:.unipoNotificationsRead,object:nil)
        } catch { /* Reading a contact list still succeeds if the acknowledgement is offline. */ }
    }
}
