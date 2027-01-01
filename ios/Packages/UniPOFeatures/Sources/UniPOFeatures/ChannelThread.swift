import SwiftUI
import UniPOCore
import UniPOUI

struct ChannelThread: View {
    let group: Int64
    let id: Int64
    var fromCircle = false
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var circle: CampusCircle?
    @State private var topic: ChannelTopic?
    @State private var replies = CommunityList<ChannelTopic>()
    @State private var problem: String?
    @State private var compose = false
    @State private var joining = false
    @State private var last: UUID?
    @State private var expanded: Set<Int64> = []
    @State private var reading = ReplyViewport()
    @State private var target: ChannelTopic?
    @State private var verifiedFor: String?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    private var branchIndent: CGFloat { typeSize.isAccessibilitySize ? 14 : 44 }

    @State private var bound: String?
    @State private var scrollTarget: Int64?
    @State private var pendingChild: Int64?
    private var scope: String { auth.circleAccessScope }
    private var available: Bool { scenePhase != .background && !auth.resolvingCircleAccess }
    private var canRecord: Bool {
        verifiedFor == scope && topic?.id == id && circle?.joined == true &&
            auth.isAuthenticated && !auth.isSessionRecoveryPending && scenePhase == .active
    }

    var body: some View {
        Group {
            if !available || bound != scope { UniBusy() }
            else if let problem { UniErrorState(problem) { Task { await reload() } }.uniFeedbackPage() }
            else if let circle, !circle.joined {
                joinPreview(circle)
            } else if let circle, let topic, verifiedFor == scope {
                ScrollViewReader { proxy in
                    discussion(circle, topic, reader: proxy)
                        .onChange(of: scrollTarget) { _, target in
                            guard let target else { return }
                            withAnimation(reduced ? nil : UniMotion.transition) {
                                proxy.scrollTo(target, anchor: .center)
                            }
                            scrollTarget = nil
                        }
                }
            }
            else { UniBusy() }
        }
        .background(UniColor.surface).tint(UniColor.link)
        .navigationTitle("话题详情").navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .campusVisit(.discussion(group, id), loaded: canRecord)
        .task(id: canRecord) {
            guard canRecord else { return }
            await APIClient.shared.acknowledgeStream(["T:\(id)"], opened: true, revision: auth.authenticationRevision)
        }
        .task(id: "\(scope)|\(available)") {
            if bound != scope {
                invalidate(reset: true)
                bound = scope
            }
            if available && verifiedFor != scope { await reload() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { invalidate() }
        }
        .onCampusBlock(auth) { _ in
            invalidate()
            Task { await reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .channelsChanged)) { event in
            if let left = event.object as? Int64, left == group {
                invalidate(reset: true)
                dismiss()
            } else if event.object == nil {
                invalidate()
                Task { await reload() }
            }
        }
    }

    private func invalidate(reset: Bool = false) {
        reading.cancel()
        last = nil
        problem = nil
        topic = nil
        circle = nil
        target = nil
        compose = false
        scrollTarget = nil
        pendingChild = nil
        replies.clear(preservingWindow: !reset)
        if reset { expanded.removeAll() }
        verifiedFor = nil
    }

    // When the circle already owns this detail, reusing the previous page
    // also restores its room filter and scroll position. Home has no such page.
    @ViewBuilder private func origin(_ circle: CampusCircle) -> some View {
        if fromCircle {
            Button { dismiss() } label: { originLabel(circle) }
                .buttonStyle(TactileButton())
                .accessibilityLabel("返回 \(circle.name)")
                .accessibilityIdentifier("circle.thread.origin.\(group)")
        } else {
            UniNavigationLink { ChannelSpace(id: group) } label: { originLabel(circle) }
                .buttonStyle(TactileButton())
                .accessibilityLabel("进入 \(circle.name)")
        }
    }

    private func originLabel(_ circle: CampusCircle) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "circle.grid.2x2").font(.footnote.weight(.medium))
            Text(circle.name).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
            Image(systemName: fromCircle ? "arrow.uturn.backward" : "chevron.forward").font(.caption)
        }
        .foregroundStyle(UniColor.link)
        .padding(.horizontal, 17).frame(minHeight: 44).contentShape(Rectangle())
    }

    private func discussion(_ circle: CampusCircle, _ item: ChannelTopic, reader: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ChannelTopicRow(topic: item, group: circle, compact: false, open: { target = nil; compose = true },
                                update: { topic = $0 }, deleted: { dismiss() })
                origin(circle)
                Divider()
                Text("\(item.replies) 条回复").font(.headline).padding(.horizontal, 17).padding(.vertical, 10)
                ForEach(replies.rows) { reply in
                    let opened = expanded.contains(reply.id)
                    ChannelTopicRow(topic: reply, group: circle, compact: false, repliesAllowed: item.repliesLocked != true,
                                    open: { target = reply; compose = true },
                                    update: { replies.update($0) }, deleted: {
                                        replies.remove(reply.id)
                                        expanded.remove(reply.id)
                                        if reading.pending?.root == reply.id { reading.cancel() }
                                        Task { await reload() }
                                    })
                        .id(reply.id)
                    if opened {
                        DiscussionChildren(group: circle, parent: item, root: reply, generation: last,
                                           reading: $reading, pending: pendingChild, landed: { value in
                                               guard pendingChild == value else { return }
                                               pendingChild = nil
                                               scrollTarget = value
                                           },
                                           respond: { target = $0; compose = true },
                                           changed: { Task { await reload() } })
                            .padding(.leading, branchIndent)
                    }
                    if reply.replies > 0 || opened {
                        BranchButton(count: reply.replies, expanded: opened) {
                            scrollTarget = nil
                            pendingChild = nil
                            reading.request(root: reply.id, opening: !opened)
                            withAnimation(reduced ? nil : UniMotion.change) {
                                if opened { expanded.remove(reply.id) } else { expanded.insert(reply.id) }
                            }
                        }.padding(.leading, branchIndent + 17)
                            .id(ReplyLanding.button(reply.id))
                    }
                    Divider().padding(.leading, 17)
                }
                CommunityFooter(page: replies, empty: item.repliesLocked == true ? "暂无回复" : "来聊第一句吧",
                                icon: "bubble.left") { await loadReplies(more: $0) }
            }
        }
        .studentPlates([item.author.uid])
        .replyReading(reader, viewport: $reading) {
            scrollTarget = nil
            pendingChild = nil
        }
        .onChange(of: compose) { _, active in
            if active {
                reading.cancel()
                pendingChild = nil
                scrollTarget = nil
            }
        }
        .refreshable { await reload() }
        .safeAreaInset(edge: .bottom) {
            Group {
                if item.repliesLocked == true {
                    Label("该话题已停止回复", systemImage: "lock").font(.subheadline)
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 54)
                } else {
                    Button { target = nil; compose = true } label: {
                        HStack {
                            Image(systemName:"square.and.pencil").foregroundStyle(UniColor.link).accessibilityHidden(true)
                            Text("参与讨论…")
                            Spacer()
                            Image(systemName: "photo")
                            Image(systemName: "paperclip")
                        }.font(.subheadline).foregroundStyle(UniColor.secondary).padding(13)
                            .background(UniColor.paper,in:RoundedRectangle(cornerRadius:14,style:.continuous))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                    }.buttonStyle(TactileButton(scale:0.99)).accessibilityLabel("参与讨论")
                    .accessibilityIdentifier("circle.thread.\(id)")
                }
            }.background(UniColor.surface)
        }
        .fullScreenCover(isPresented: $compose) {
            SchoolSheet(showsClose:false) {
                ChannelComposer(group: circle, parent: item, replying: target, standalone:true) { posted in
                    guard available, verifiedFor == scope, posted.parentId == id, posted.circleId == group else { return }
                    reading.cancel()
                    let position = reading.generation
                    pendingChild = nil
                    if let root = posted.rootReplyId {
                        expanded.insert(root)
                        pendingChild = posted.id
                        scrollTarget = root
                    }
                    target = nil
                    let identity = scope
                    Task {
                        await reload()
                        guard available, verifiedFor == identity, scope == identity,
                              reading.generation == position else { return }
                        if replies.rows.contains(where: { $0.id == posted.id }) {
                            // A deleted root promotes its surviving responses to the primary list.
                            pendingChild = nil
                            scrollTarget = posted.id
                        }
                    }
                }
            }.environment(auth)
        }
    }

    private func reload() async {
        guard available, bound == scope else { return }
        let identity = scope
        let revision = auth.authenticationRevision
        let request = UUID()
        last = request
        problem = nil
        do {
            let value = try await APIClient.shared.campusCircle(group)
            guard last == request, !Task.isCancelled, available, identity == scope else { return }
            guard value.id == group else { throw ToolIssue("兴趣圈已不可见") }
            circle = value
            guard value.joined else { topic = nil; replies.clear(); compose = false; verifiedFor = nil; return }
            let read = CommunityMarks.shared.startRead()
            let item = try await APIClient.shared.channelTopic(group, id: id)
            guard last == request, !Task.isCancelled, available, identity == scope else { return }
            CommunityMarks.shared.accept(item.heartMark,value:item.heartValue,revision:revision,read:read)
            CommunityMarks.shared.accept(item.saveMark,value:item.saveValue,revision:revision,read:read)
            guard item.id == id, item.circleId == group, item.parentId == nil else { throw ToolIssue("该话题已不可见") }
            topic = item
            verifiedFor = identity
            ChannelStreamChange.updated(item).notify()
            await loadReplies()
        } catch {
            if last == request && !Task.isCancelled && identity == scope {
                verifiedFor = nil
                topic = nil
                replies.clear()
                compose = false
                problem = error.localizedDescription
            }
        }
    }

    private func loadReplies(more: Bool = false) async {
        let revision = auth.authenticationRevision
        let read = CommunityMarks.shared.startRead()
        let identity = scope
        guard available, verifiedFor == identity else { return }
        await replies.reload(more: more, preservingWindow: true) { cursor in
            let page = try await APIClient.shared.channelTopics(group, parent: id, cursor: cursor, layer: "primary")
            guard revision == auth.authenticationRevision, identity == scope, available, verifiedFor == scope,
                  !Task.isCancelled else { throw CancellationError() }
            guard page.items.allSatisfy({ $0.parentId == id && $0.circleId == group && $0.rootReplyId == nil }) else {
                throw ToolIssue("回复已更新，请重试")
            }
            for reply in page.items {
                CommunityMarks.shared.accept(reply.heartMark,value:reply.heartValue,revision:revision,read:read)
            }
            return page
        }
    }

    /// Only the visible directory entry is available before joining. Keep
    /// long introductions scrollable without showing a cached discussion.
    private func joinPreview(_ entry: CampusCircle) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let cover = entry.coverPhoto {
                    ChannelCoverArt(target: cover, pixels: 720) { ChannelInitial(name: entry.name) }
                        .aspectRatio(CGFloat(CircleCover.aspect), contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.name).uniFont(23, weight: .bold)
                        .foregroundStyle(UniColor.ink)
                    Text("\(entry.memberCount) 位成员").uniFont(14).foregroundStyle(UniColor.secondary)
                }
                Label("该话题仅圈内可见", systemImage: "lock")
                    .uniFont(14, weight: .medium)
                    .foregroundStyle(UniColor.link)
                if !entry.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Divider()
                    Text("圈子简介").uniFont(14, weight: .medium).foregroundStyle(UniColor.secondary)
                    Text(entry.description).uniFont(16).lineSpacing(5).foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: 630, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(20)
        }
        .background(UniColor.surface)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button { Task { await join() } } label: {
                HStack(spacing: 8) {
                    if joining { UniBusy().tint(UniColor.actionInk).accessibilityHidden(true) }
                    Text(joining ? "正在加入…" : "加入并查看")
                        .uniFont(16, weight: .semibold)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(UniColor.actionInk)
                .padding(.vertical, 12)
                .frame(maxWidth: 590, minHeight: 48)
                .background(UniColor.actionFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(preserveBusyLabel: joining))
            .disabled(joining)
            .padding(.horizontal, 20).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(UniColor.surface)
        }
    }

    private func join() async {
        guard !joining, scenePhase == .active, available, bound == scope, circle?.id == group,
              circle?.joined == false else { return }
        let viewer = scope
        joining = true
        defer { joining = false }
        do {
            _ = try await APIClient.shared.joinCircle(group, joined: true)
            guard viewer == scope, bound == viewer else { return }
            ChannelStreamChange.joined(group).notify()
            await reload()
        } catch {
            if viewer == scope && bound == viewer { problem = error.localizedDescription }
        }
    }
}

private struct DiscussionChildren: View {
    let group: CampusCircle
    let parent: ChannelTopic
    let root: ChannelTopic
    let generation: UUID?
    @Binding var reading: ReplyViewport
    let pending: Int64?
    let landed: (Int64) -> Void
    let respond: (ChannelTopic) -> Void
    let changed: () -> Void
    @State private var page = CommunityList<ChannelTopic>()
    @Environment(AuthStore.self) private var auth

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(page.rows) { child in
                ChannelTopicRow(topic: child, group: group, compact: false, repliesAllowed: parent.repliesLocked != true,
                                open: { respond(child) }, update: { page.update($0) }, deleted: {
                        page.remove(child.id)
                        changed()
                    })
                    .replyOpening(first: child.id == page.rows.first?.id, root: root.id, request: reading.pending)
                    .id(child.id)
            }
            // This stack is hosted inside a lazy row. An automatic footer here would walk
            // every cursor immediately, pushing the next primary comment out of reach.
            if page.loading || !page.fetched && page.error == nil {
                UniBusy().padding(.horizontal, 17).frame(minHeight: 44)
                    .accessibilityLabel("正在加载回复")
            } else if page.error != nil {
                Button("回复加载失败，重试") { Task { await reload(more: page.cursor != nil) } }
                    .font(.footnote.weight(.medium)).padding(.horizontal, 17).frame(minHeight: 44)
            } else if page.cursor != nil {
                let remaining = root.replies - page.rows.count
                Button(remaining > 0 ? "再看 \(min(20, remaining)) 条回复" : "查看更多回复") {
                    Task { await reload(more: true) }
                }.font(.footnote.weight(.medium)).padding(.horizontal, 17).frame(minHeight: 44)
                    .accessibilityIdentifier("discussion.more.\(root.id)")
            } else if page.fetched && page.rows.isEmpty {
                Text("没有其他可见回复").font(.footnote).foregroundStyle(.secondary)
                    .padding(.horizontal, 17).padding(.vertical, 10)
            }
        }
        .task(id: generation) { await reload(more: false) }
        .onChange(of: page.rows.contains(where: { $0.id == pending }), initial: true) { _, visible in
            if visible, let pending { landed(pending) }
        }
    }

    private func reload(more: Bool) async {
        let request = reading.pending
        let revision = auth.authenticationRevision
        let read = CommunityMarks.shared.startRead()
        let identity = auth.circleAccessScope
        await page.reload(more: more, preservingWindow: true) { cursor in
            let response = try await APIClient.shared.channelTopics(group.id, parent: parent.id, cursor: cursor,
                                                                    layer: "children", rootReply: root.id)
            guard revision == auth.authenticationRevision, identity == auth.circleAccessScope, !Task.isCancelled else { throw CancellationError() }
            guard response.items.allSatisfy({ $0.parentId == parent.id && $0.rootReplyId == root.id &&
                                             $0.circleId == group.id }) else { throw ToolIssue("回复已更新，请重试") }
            for row in response.items {
                CommunityMarks.shared.accept(row.heartMark, value: row.heartValue, revision: revision, read: read)
            }
            return response
        }
        // Failure, empty results and manual retries must not retain the previous
        // tap. A later page may arrive while a different root is being read.
        if !Task.isCancelled, !more, let request, request.opening, request.root == root.id,
           page.rows.isEmpty, !page.loading {
            _ = reading.consume(request)
        }
    }
}
