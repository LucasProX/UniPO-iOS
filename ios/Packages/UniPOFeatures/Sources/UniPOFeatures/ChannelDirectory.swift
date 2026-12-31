import SwiftUI
import UniPOCore
import UniPOUI

extension CampusCircle {
    var accent: Color { UniColor.link }
}

/// Never substitute a stock photo for the circle's own cover. The same
/// initial appears in the directory, the editor and the publish picker.
struct ChannelInitial: View {
    let name: String

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width,proxy.size.height)
            ZStack {
                UniColor.link.opacity(0.08)
                if let initial = name.channelText.first {
                    Text(String(initial)).font(.system(size:max(1,min(side * 0.43,42)),weight:.semibold,design:.rounded))
                        .foregroundStyle(UniColor.link)
                } else {
                    Image(systemName:"person.2").font(.title3).foregroundStyle(UniColor.link)
                }
            }
            .frame(width:proxy.size.width,height:proxy.size.height)
        }
        .accessibilityHidden(true)
    }
}

struct DirectoryPortrait: View {
    let group: CampusCircle
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius:size * 0.25,style:.continuous)
        ChannelCoverArt(target:group.coverPhoto,pixels:360) {
            ChannelInitial(name:group.name)
        }
        .frame(width:size,height:size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(UniColor.ink.opacity(0.06),lineWidth:0.7))
        .accessibilityHidden(true)
    }
}

extension String {
    var channelText: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct ChannelDirectory: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var selection
    @State private var mode: String
    @State private var order = CircleOrder.standard
    @State private var query = ""
    @State private var groups = CommunityList<CampusCircle>()
    @State private var searching = false
    @State private var issue: String?
    @State private var version = 0
    @State private var previousQuery: String?
    @State private var joining: [Int64: UUID] = [:]
    @State private var joinedFeedback = 0
    private let types = ["all", "joined", "mine"]
    private let labels = ["发现", "已加入", "我创建的"]
    private var criteria: String { "\(auth.circleAccessScope)·\(mode)·\(order.rawValue)·\(query)" }
    private var key: String { "\(criteria)·\(version)" }
    private var ready: Bool { phase != .background && auth.isAuthenticated && !auth.resolvingCircleAccess }

    init(mode: String = "all", initialQuery: String = "") {
        let term = initialQuery.channelText
        _mode = State(initialValue:mode)
        _query = State(initialValue:term)
        _searching = State(initialValue:!term.isEmpty)
    }

    var body: some View {
        VStack(spacing:0) {
            if searching {
                CommunitySearchField(query:$query,placeholder:"搜索本校兴趣圈")
                    .padding(.horizontal,16).padding(.vertical,6)
            }
            directoryHeading
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(previousQuery == criteria && ready ? groups.rows : []) { group in
                        CircleDirectoryRow(group:group,joining:joining[group.id] != nil,ready:ready) {
                            Task { await join(group) }
                        }
                    }
                    if ready && previousQuery == criteria {
                        CommunityFooter(page:groups,empty:emptyTitle,icon:"person.3") { await load(more:$0) }
                        if groups.fetched && groups.rows.isEmpty && groups.cursor == nil && groups.error == nil {
                            NavigationLink { ChannelEditor() } label: {
                                Label("邀请同学一起建圈",systemImage:"plus")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.link)
                                    .frame(maxWidth:.infinity,minHeight:44)
                            }.buttonStyle(TactileButton())
                        }
                    }
                }
                .padding(.horizontal,18).padding(.top,2).padding(.bottom,26)
                .frame(maxWidth:720).frame(maxWidth:.infinity)
            }
            .background(UniColor.surface)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await load() }
            .id(criteria)
        }
        .accessibilityHidden(phase != .active || !ready)
        .allowsHitTesting(phase == .active && ready)
        .tint(UniColor.link)
        .navigationTitle("兴趣圈").navigationBarTitleDisplayMode(.inline)
        .overlay { if phase != .active || !ready { Color(uiColor:.systemBackground).ignoresSafeArea() } }
        .toolbar {
            UniTopGroup(placement: .topBarTrailing) {
                Button(searching ? "关闭搜索" : "搜索", systemImage: searching ? "xmark" : "magnifyingglass") {
                    withAnimation(still ? nil : UniMotion.change) { searching.toggle() }
                    if !searching { query = "" }
                }
                NavigationLink { ChannelEditor() } label: { Label("创建圈子", systemImage: "plus.circle") }
            }
        }
        .task(id: key) {
            let changed = criteria != previousQuery
            previousQuery = criteria
            if changed { groups.clear() }
            if changed && !query.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            if !Task.isCancelled { await load(keepingPages: !changed) }
        }
        .onChange(of: auth.circleAccessScope) { _, _ in
            resetDirectory()
            query = ""; searching = false
        }
        .onChange(of:phase) { old,next in
            if next == .background { resetDirectory(); query = ""; searching = false }
            else if old == .background { version += 1 }
        }
        .onCampusBlock(auth) { _ in resetDirectory() }
        .onReceive(NotificationCenter.default.publisher(for: .channelsChanged)) { event in
            if let change = event.object as? ChannelStreamChange {
                switch change {
                case .updated: return
                case .published(let topic), .deleted(let topic): if topic.parentId != nil { return }
                case .joined: break
                }
            } else if let left = event.object as? Int64 {
                groups.remove(left)
                joining[left] = nil
            }
            version += 1
        }
        .channelAlert($issue)
        .sensoryFeedback(.success, trigger:joinedFeedback)
    }

    private var emptyTitle: String {
        if !query.channelText.isEmpty { return "没有匹配的兴趣圈" }
        switch mode {
        case "joined": return "还没有加入兴趣圈"
        case "mine": return "还没有创建兴趣圈"
        default: return "本校还没有兴趣圈"
        }
    }

    private var directoryHeading: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:0)) :
            AnyLayout(HStackLayout(spacing:10))
        return layout {
            ViewThatFits(in:.horizontal) {
                tabs
                ScrollViewReader { reader in
                    ScrollView(.horizontal,showsIndicators:false) { tabs }
                        .fixedSize(horizontal:false,vertical:true)
                        .onChange(of:mode,initial:true) { _,next in
                            withAnimation(still ? nil : UniMotion.change) {
                                reader.scrollTo(next,anchor:.center)
                            }
                        }
                }
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            UniSelectionField("圈子排序", selection: $order, values: CircleOrder.allCases, compact: true) { $0.title }
                .layoutPriority(1)
        }
        .padding(.horizontal,17).padding(.top,2)
        .overlay(alignment:.bottom) { Rectangle().fill(UniColor.ink.opacity(0.07)).frame(height:0.5) }
        .background(UniColor.surface)
    }

    private var tabs: some View {
        HStack(spacing:19) {
            ForEach(types.indices,id:\.self) { n in
                let chosen = mode == types[n]
                Button { mode = types[n] } label: {
                    ZStack {
                        Text(labels[n]).uniFont(18,weight:.bold).hidden().accessibilityHidden(true)
                        Text(labels[n]).uniFont(chosen ? 18 : 16,weight:chosen ? .bold : .medium)
                            .foregroundStyle(chosen ? UniColor.ink : UniColor.secondary)
                    }
                    .fixedSize().padding(.bottom,5).frame(minWidth:44,minHeight:48)
                    .overlay(alignment:.bottom) {
                        if chosen {
                            Capsule().fill(UniColor.link).frame(width:21,height:3).padding(.bottom,3)
                                .matchedGeometryEffect(id:"circleSelection",in:selection)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale:0.94)).id(types[n])
                .accessibilityLabel(labels[n]).accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .fixedSize(horizontal:true,vertical:false)
        .animation(still ? nil : UniMotion.change,value:mode)
    }

    private func resetDirectory() {
        joining = [:]
        groups.clear()
        previousQuery = nil
        issue = nil
        version += 1
    }


    private func load(more: Bool = false, keepingPages: Bool = false) async {
        guard ready, !Task.isCancelled, !more || previousQuery == criteria else { return }
        let scope = key, filter = mode, search = query.channelText, orderBy = order
        await groups.reload(more:more, preservingWindow:keepingPages) { cursor in
            guard search.utf16.count <= 60 else { throw ToolIssue("搜索词最多 60 字") }
            let result = try await APIClient.shared.campusCircles(filter, text:search, cursor:cursor, sort:orderBy)
            guard key == scope, ready, !Task.isCancelled else { throw CancellationError() }
            return result
        }
    }

    private func join(_ group: CampusCircle) async {
        guard ready, !group.joined, joining[group.id] == nil,
              groups.rows.contains(where: { $0.id == group.id && !$0.joined }) else { return }
        let identity = auth.circleAccessScope, request = UUID()
        joining[group.id] = request
        defer { if request == joining[group.id] { joining[group.id] = nil } }
        do {
            let value = try await APIClient.shared.joinCircle(group.id, joined: true)
            guard identity == auth.circleAccessScope, request == joining[group.id], !Task.isCancelled else { return }
            guard value.id == group.id, value.joined else { throw ToolIssue("还未确认加入，请刷新后再试") }
            withAnimation(still ? nil : UniMotion.change) { groups.update(value) }
            joinedFeedback += 1
            ChannelStreamChange.joined(group.id).notify()
        } catch {
            if identity == auth.circleAccessScope && request == joining[group.id] && !Task.isCancelled {
                issue = error.localizedDescription
            }
        }
    }
}

private struct CircleDirectoryRow: View {
    let group: CampusCircle
    let joining: Bool
    let ready: Bool
    let join: () -> Void
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var still
    private var stacked: Bool { size >= .xxLarge }
    private var portrait: CGFloat { size.isAccessibilitySize ? 0 : 70 }
    private var inset: CGFloat { portrait == 0 ? 0 : portrait + 13 }

    private var role: String {
        if group.mine { return "圈主" }
        return group.manages ? "管理员" : "已加入"
    }
    private var summary: String {
        "\(group.memberCount) 位成员，\(group.topicCount) 个话题，\(group.resourceCount) 份文件"
    }
    private var spoken: String {
        [group.name,group.joined ? role : "",group.description,summary]
            .filter { !$0.isEmpty }.joined(separator:"，")
    }

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment:.leading,spacing:5))
                             : AnyLayout(HStackLayout(alignment:.center,spacing:9))
        return VStack(spacing:0) {
            layout {
                NavigationLink {
                    ChannelSpace(id:group.id)
                } label: {
                    content
                }
                .buttonStyle(TactileButton(scale:0.988))
                .multilineTextAlignment(.leading)
                .accessibilityIdentifier("circle.entry.\(group.id)")
                .accessibilityLabel(spoken)
                .accessibilityHint(group.joined ? "进入圈子" : "查看圈子介绍")
                if !group.joined {
                    joinButton.padding(.leading, stacked ? inset : 0)
                }
            }
            .padding(.vertical,14)
            UniColor.mist.frame(height: 0.5).padding(.leading, inset)
        }
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 13) {
            if portrait > 0 { DirectoryPortrait(group: group, size: portrait) }
            VStack(alignment:.leading,spacing:5) {
                HStack(alignment:.firstTextBaseline,spacing:6) {
                    Text(group.name).font(.headline).foregroundStyle(UniColor.ink)
                        .lineLimit(stacked ? nil : 2).fixedSize(horizontal:false,vertical:true)
                    if group.joined && !stacked {
                        Spacer(minLength:0)
                        membership
                    }
                }
                if group.joined && stacked { membership }
                if !group.description.channelText.isEmpty {
                    Text(group.description).uniFont(14).foregroundStyle(UniColor.secondary)
                        .lineLimit(stacked ? nil : 1).fixedSize(horizontal: false, vertical: true)
                }
                metrics.padding(.top,2)
            }
            .frame(maxWidth:.infinity,alignment:.leading)
        }
        .contentShape(Rectangle())
    }

    private var membership: some View {
        HStack(spacing:4) {
            Image(systemName:group.mine ? "crown" : group.manages ? "person.badge.key" : "checkmark")
                .font(.caption.weight(.semibold))
            Text(role).font(.footnote.weight(.medium))
        }
        .foregroundStyle(group.manages || group.mine ? UniColor.link : UniColor.tertiary)
        .fixedSize()
        .transition(still ? .identity : .opacity)
    }

    private var joinButton: some View {
        Button(action:join) {
            Group {
                if joining {
                    UniBusy().controlSize(.small).tint(UniColor.link)
                } else {
                    HStack(spacing:4) {
                        Image(systemName:"plus").font(.caption.weight(.bold))
                        Text("加入").font(.footnote.weight(.semibold))
                    }
                }
            }
            .foregroundStyle(UniColor.link)
            .padding(.horizontal,10).padding(.vertical,6).frame(minWidth:61,minHeight:31)
            .background(UniColor.link.opacity(0.09),in:RoundedRectangle(cornerRadius:10,style:.continuous))
            .frame(minHeight:44).contentShape(Rectangle())
            .animation(still ? nil : UniMotion.feedback,value:joining)
        }
        .buttonStyle(TactileButton())
        .fixedSize()
        .disabled(joining || !ready)
        .accessibilityLabel((joining ? "正在加入" : "加入") + group.name)
        .accessibilityIdentifier("circle.join.\(group.id)")
    }

    private var metrics: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                if !group.category.channelText.isEmpty {
                    Text(group.category).foregroundStyle(UniColor.secondary)
                }
                tally(group.memberCount, icon: "person.2")
                if group.topicCount > 0 { tally(group.topicCount, icon: "bubble.left") }
                if group.resourceCount > 0 { tally(group.resourceCount, icon: "folder") }
            }.fixedSize()
            HStack(spacing: 12) {
                tally(group.memberCount, icon: "person.2")
                tally(group.topicCount, icon: "bubble.left")
                tally(group.resourceCount, icon: "folder")
            }.fixedSize()
            Text(summary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption).monospacedDigit().foregroundStyle(UniColor.tertiary)
    }

    private func tally(_ count: Int, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(count, format: .number)
        }
    }
}

extension View {
    func channelAlert(_ problem: Binding<String?>) -> some View {
        alert("操作提示", isPresented: Binding(get: { problem.wrappedValue != nil },
              set: { if !$0 { problem.wrappedValue = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(problem.wrappedValue ?? "") }
    }
}
