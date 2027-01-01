import SwiftUI
import UniPOCore
import UniPOUI

struct CampusDetail: View {
    let id: Int64
    let canReview: Bool
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var item: CampusItem?
    @State private var children: [CampusItem] = []
    @State private var cursor: String?
    @State private var busy = false
    @State private var loading = false
    @State private var problem: String?
    @State private var receipt: String?
    @State private var generation = 0
    @State private var action = UUID()
    @State private var reviewer = false
    @State private var composing = false
    @State private var resubmitting = false
    @State private var order = "top"
    @State private var reason = ""
    @State private var confirmWithdraw = false
    @State private var confirmVote: CampusItem?
    @State private var openChoice: CampusItem?
    @State private var ballotClock = Date()
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type

    private var ownerKey:String {
        "\(id):\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0):\(auth.profile?.collegeId ?? 0):\(auth.profile?.majorId ?? 0)"
    }
    private var detailList: some View {
        UniDirectory(.reading) {
            if let item {
                content(item)
                if item.live || (item.kind == .poll && item.status == "PENDING") {
                    contributions(item)
                }
                management(item)
            } else if loading {
                UniLoadingState("正在加载详情…")
            }
            if let problem {
                UniErrorState(problem) { Task { await refresh() } }
            }
        }
        .navigationTitle(item?.kind.label ?? "校园共建")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let item, item.live {
                UniTopItem(placement: .topBarTrailing) { CardTrigger(link: .entry(id), title: item.title, detail: item.kind.label) }
            }
        }
        .uniNavigationDestination(item:$openChoice) { choice in
            CampusDetail(id:choice.id,canReview:canReview)
        }
    }

    private var activeDetail: some View {
        detailList
        .onChange(of:ownerKey) { _,_ in
            clear()
            openChoice = nil
            order = "top"
        }
        .task(id: ownerKey + (phase == .active ? ":live" : ":paused")) {
            guard phase == .active else { return }
            ballotClock = Date()
            await refresh()
        }
        .task(id: item?.endsAt) { await watchBallotDeadline() }
        .onChange(of:phase) { _, value in
            if value == .background { clear(); openChoice = nil }
        }
        .refreshable { await refresh() }
        .overlay { if busy { UniBusy().padding().background(UniColor.surface, in: Capsule()) } }
        .overlay { if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
        .disabled(busy)
    }

    @MainActor private func watchBallotDeadline() async {
        guard let current = item, current.kind == .poll, current.live, !current.closed,
              let end = current.endsAt.flatMap(BulletinDraft.parse) else { return }
        let wait = end.timeIntervalSinceNow
        if wait > 0 {
            do { try await Task.sleep(for: .seconds(wait + 0.05)) } catch { return }
        }
        guard !Task.isCancelled, current.id == item?.id, item?.closed == false else { return }
        ballotClock = Date()
        confirmVote = nil
        if phase == .active && !loading && !busy { await refresh() }
    }

    @ViewBuilder private var contributionForm: some View {
        if let item, let kind = item.kind.child {
            CampusComposer(kind: kind, parent: item) {}
        } else { CampusPageUnavailable("该投稿入口已关闭") }
    }

    @ViewBuilder private var resubmissionForm: some View {
        if let item, item.canResubmitPoll {
            CampusComposer(kind: .poll, resubmission: item) {}
            .environment(auth)
        } else { CampusPageUnavailable("暂时无法重新提交投票") }
    }

    private var withdrawalMessage: String {
        if item?.kind == .poll { return "这道题与全部选项会一起停止展示。" }
        if item?.kind == .entry { return "这件作品将停止展示，投给它的票不再计入可见结果。" }
        return "撤回后，这条投稿和关联内容将停止公开展示。"
    }

    private var editableDetail: some View {
        activeDetail
            .fullScreenCover(isPresented: $composing) { contributionForm }
            .fullScreenCover(isPresented: $resubmitting) { resubmissionForm }
            .uniAlert("撤回这条投稿？", isPresented: $confirmWithdraw) {
                Button("撤回", role: .destructive) { Task { await decide("WITHDRAW") } }
                Button("保留", role: .cancel) {}
            } message: { Text(withdrawalMessage) }
    }

    private var showingVote: Binding<Bool> {
        Binding<Bool>(
            get: { self.confirmVote != nil },
            set: { presented in if !presented { self.confirmVote = nil } }
        )
    }

    private var showingReceipt: Binding<Bool> {
        Binding<Bool>(
            get: { self.receipt != nil },
            set: { presented in if !presented { self.receipt = nil } }
        )
    }

    var body: some View {
        editableDetail
            .uniAlert("确认投票？", isPresented: showingVote, presenting: confirmVote) { choice in
                Button("确认") { Task { await vote(choice.id) } }
                Button("取消", role: .cancel) {}
            } message: { choice in
                Text("将支持「\(choice.title)」。每场只能投一票，提交后无法更改。")
            }
            .uniAlert("校园共建", isPresented: showingReceipt) {
                Button("好") {}
            } message: { Text(receipt ?? "") }
    }

    @ViewBuilder private func content(_ entry: CampusItem) -> some View {
        Section {
            if entry.kind == .poll && entry.live {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Label(entry.audience.title + " · " + (entry.category == "投票" ? "同学投票" : entry.category),
                              systemImage:entry.category == "猫咪评选" ? "pawprint.fill" : "chart.bar.fill")
                            .font(.caption.bold()).foregroundStyle(UniColor.violet)
                        Spacer()
                        if entry.flagged { Label("有举报",systemImage:"flag.fill").font(.caption).foregroundStyle(UniColor.danger) }
                    }
                    CampusIllustratedHeading(artwork:entry.ballotArtwork,width:76) {
                        Text(entry.title).font(.title2.bold()).fixedSize(horizontal:false,vertical:true)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if let end = entry.endsAt {
                        Label(ActivityTime.short(end)+" 截止 · 北京时间",systemImage:"clock")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                }.padding(.vertical,6)
            } else { CampusRow(item:entry) }
            if entry.restrictedPoll, let path = entry.imageUrl {
                CampusPrivateThumbnail(path:path,pixels:1080,fit:true) {
                    Label("仅向投票范围内的同学展示", systemImage:"lock").font(.footnote).foregroundStyle(.secondary)
                }.clipShape(RoundedRectangle(cornerRadius:UniRadius.button))
            } else if let url = entry.imageUrl.flatMap(AppConfig.absoluteURL) {
                RemoteImage(url: url, sizing: .pixels(1080)) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFit()
                    case .failure: Text("照片暂时无法显示").foregroundStyle(.secondary)
                    default: UniBusy()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 60)
                .clipShape(RoundedRectangle(cornerRadius: UniRadius.button))
            }
            if !entry.body.isEmpty && !(entry.kind == .poll && entry.body == CampusDraft.pollNote) {
                Text(entry.body).uniFont(16).textSelection(.enabled)
            }
            if entry.kind == .place {
                CampusPlacesMap(items: [entry], open: { _ in }).frame(height: 205)
                CampusRouteButton(item: entry)
                Text("同学整理，实际开放时间和办理条件以学校通知为准。").uniFont(13).foregroundStyle(.secondary)
            }
            if entry.kind == .cat && entry.live {
                Button {
                    Task { await vote(entry.id) }
                } label: {
                    Label(entry.voted ? "已经喜欢" : "喜欢这只猫", systemImage: entry.voted ? "heart.fill" : "heart")
                }.disabled(entry.voted)
            }
            if entry.mine, let decision = entry.decision {
                Text("处理回执 · \(decision)").uniFont(14).foregroundStyle(.secondary)
            }
            if entry.kind == .poll && entry.choiceUnavailable == true {
                Label("你投过的选项已撤回或下架，票数已从结果中移除。每人一票，无法改投。",systemImage:"info.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if entry.canResubmitPoll, let options = entry.options, !options.isEmpty {
                VStack(alignment:.leading,spacing:8) {
                    Text("原选项").font(.footnote).foregroundStyle(.secondary)
                    ForEach(options.indices,id:\.self) { index in Text("\(index + 1). " + options[index]) }
                }
            }
            if let parentID = entry.parentId, entry.live || reviewer {
                UniNavigationLink("查看所属主题") { CampusDetail(id: parentID, canReview: canReview) }
            }
        }
    }

    private func publicStandings(_ ballot: CampusItem) -> [CampusStanding] {
        guard phase == .active, !loading, problem == nil, cursor == nil,
              ballot.showsChoiceTotals, ballot.closed || !ballot.ballotClosed(at:max(ballotClock,Date())) else { return [] }
        let ordered = CampusStanding.results(ballot:ballot.id,choices:children)
        var unaccounted = ballot.points
        for row in ordered {
            guard row.choice.points >= 0, row.choice.points <= unaccounted else { return [] }
            unaccounted -= row.choice.points
        }
        return unaccounted == 0 ? ordered : []
    }

    @ViewBuilder private func comparison(_ rows: [CampusStanding]) -> some View {
        // The two sides keep their original identity when the leader changes.
        if rows.count == 2, let item, item.choiceUnavailable != true,
           (item.choicePreview?.count ?? rows.count) <= 2 {
            let options = rows.map(\.choice).sorted { $0.id < $1.id }
            if let balance = PollBalance(
                .init(name: options[0].title, votes: options[0].points),
                .init(name: options[1].title, votes: options[1].points), total: item.points
            ) {
                PollBalancePanel(result: balance).id(item.id)
            }
        }
    }

    @ViewBuilder private func contributions(_ entry: CampusItem) -> some View {
        if entry.kind == .poll && entry.live && entry.closed {
            finalResults(entry)
        } else if entry.kind == .poll && entry.live && entry.ballotClosed(at:max(ballotClock,Date())) {
            Section("投票结果") {
                if loading { UniBusy("正在核对最终票数") }
                else {
                    Button("已到截止时间，重新获取票数") { Task { await refresh() } }
                }
            }
        } else if let kind = entry.kind.child {
            let standings = publicStandings(entry)
            let ranking = Dictionary(uniqueKeysWithValues: standings.map { ($0.id, $0) })
            Section {
                if entry.acceptsChildren && entry.allowsParticipation(auth.profile) {
                    Button { composing = true } label: {
                        Label(kind.createLabel, systemImage: "plus.circle")
                    }
                }
                if entry.kind == .poll && entry.live {
                    let statistics = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:6)) :
                        AnyLayout(HStackLayout(spacing:10))
                    statistics {
                        if entry.showsChoiceTotals {
                            Text("\(entry.points) 票").font(.headline).monospacedDigit()
                        }
                        Text(entry.choiceUnavailable == true ? "原选项已不可见" : entry.voted ? "你已投票" : "单选，确认后不可更改")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if !type.isAccessibilitySize { Spacer(minLength:4) }
                        if order == "top", let result = CampusStanding.summary(for:entry,choices:children,at:Date()) {
                            ShareLink(item:result) {
                                Label("分享当前结果", systemImage:"square.and.arrow.up")
                                    .labelStyle(.iconOnly).frame(width:44,height:44)
                            }
                                .buttonStyle(.borderless).accessibilityLabel("分享当前结果")
                        }
                    }
                    if entry.showsChoiceTotals { comparison(standings) }
                    if entry.canSortSubmissions {
                        UniChoiceBar("作品排序", selection:$order, [("top","票数"),("latest","最新")]).disabled(loading)
                            .onChange(of:order) { _,_ in
                                children = []; cursor = nil
                                Task { await refresh() }
                            }
                    }
                }
                if children.isEmpty && !loading && problem == nil {
                    Text(kind == .review ? "还没有窗口评价" : kind == .story ? "还没有后续记录" :
                         entry.category == "投票" ? "暂无可见的选项" : "还没有作品")
                        .foregroundStyle(.secondary)
                }
                ForEach(entry.displayedChildren(children)) { child in
                    if child.status == "BUNDLED" {
                        Text(child.title).uniFont(15)
                    } else if kind == .entry, entry.live, child.live {
                        let canVote = entry.allowsParticipation(auth.profile) && entry.canSupport(child,at:max(ballotClock,Date()))
                        if entry.showsChoiceTotals {
                            CampusOpenChoice(choice:child,total:entry.points,canVote:canVote,
                                             artwork:!entry.fixedBallot,
                                             standing:ranking.count > 2 ? ranking[child.id] : nil,
                                             vote:{ if entry.canSupport(child,at:Date()) { confirmVote = child } },
                                             inspect:{ openChoice = child })
                        } else {
                            CampusUncastChoice(title:child.title) {
                                if entry.canSupport(child,at:Date()) { confirmVote = child }
                            }.disabled(!canVote)
                        }
                    } else {
                        UniNavigationLink {
                            CampusDetail(id: child.id, canReview: canReview)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                CampusRow(item: child)
                                if !child.body.isEmpty { Text(child.body).uniFont(14).lineLimit(4) }
                            }
                        }
                    }
                }
                if cursor != nil {
                    Button("加载更多") { Task { await refresh(more: true) } }.disabled(loading)
                }
            } header: { Text(kind == .entry && entry.category == "投票" ? "选项" : kind.label) }
        }
    }

    private func votingSummary(_ entry: CampusItem) -> some View {
        let stack = type >= .xxLarge
        let layout = stack ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                           : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Label("投票已结束", systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(UniColor.jade)
            Text("共 \(entry.points) 票").font(.subheadline.weight(.medium))
                .foregroundStyle(UniColor.secondary).monospacedDigit()
            if !stack { Spacer(minLength: 0) }
            if let result = CampusStanding.summary(for: entry, choices: children, at: Date()) {
                ShareLink(item: result) {
                    Label("分享结果", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(UniColor.paper, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton())
                .accessibilityIdentifier("poll.result.share")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func finalResults(_ entry:CampusItem) -> some View {
        let ranking = CampusStanding.results(ballot:entry.id,choices:children)
        let leaders = ranking.filter(\.medal)
        let others = ranking.filter { !$0.medal }
        Section {
            votingSummary(entry)
            comparison(publicStandings(entry))
            if loading && ranking.isEmpty { UniBusy("正在核对结果") }
            else if ranking.isEmpty && problem == nil { Text("没有可见的选项").foregroundStyle(.secondary) }
            else if leaders.isEmpty && !ranking.isEmpty { Text("没有选项获得票数，本次不排名。").foregroundStyle(.secondary) }
        }
        if !leaders.isEmpty {
            Section {
                ForEach(leaders) { standing in resultLine(standing,total:entry.points) }
            } header: {
                let title = leaders.contains { $0.rank == 3 } ? "前三名" : "得票明细"
                Text(leaders.contains(where: \.tied) ? title + " · 同票并列" : title)
                    .accessibilityIdentifier("poll.result.heading")
            }
        }
        if !others.isEmpty || cursor != nil {
            Section {
                ForEach(others) { standing in resultLine(standing,total:entry.points) }
                if cursor != nil {
                    Button("加载更多") { Task { await refresh(more:true) } }.disabled(loading)
                }
            } header: { Text(leaders.isEmpty ? "所有选项" : "其他选项") }
        }
    }

    @ViewBuilder private func resultLine(_ standing:CampusStanding,total:Int) -> some View {
        let choice = standing.choice
        if choice.imageUrl != nil || !choice.body.isEmpty {
            UniNavigationLink { CampusDetail(id:choice.id,canReview:canReview) } label: {
                CampusBallotResult(standing:standing,total:total)
            }
        } else {
            CampusBallotResult(standing:standing,total:total)
        }
    }

    @ViewBuilder private func management(_ entry: CampusItem) -> some View {
        if entry.mine {
            if entry.canWithdraw {
                Section { Button(entry.kind == .poll ? "撤回整题" : "撤回投稿", role: .destructive) { confirmWithdraw = true } }
            } else if entry.canResubmitPoll {
                Section {
                    Button("修改后重新投稿", systemImage:"square.and.pencil") { resubmitting = true }
                } footer: {
                    Text("使用原题和选项发起新投票。投票记录不会转入新题。")
                }
            } else if entry.isPreset {
                Section { Text("这个选项随原投票发布。请在原投票里管理整道题。").font(.footnote).foregroundStyle(.secondary) }
            }
        } else if entry.live {
            Section {
                UniMenu {
                    ForEach(["位置或隐私", "信息有误", "不当内容", "其他"], id: \.self) { label in
                        UniMenuOption(label) { Task { await flag(label) } }
                    }
                } label: { Label("举报或纠错", systemImage: "flag") }
            }
        }
        if reviewer && !entry.mine && (entry.live || entry.status == "PENDING") {
            Section {
                if entry.flagged {
                    Text(entry.reasons.joined(separator: " · ")).foregroundStyle(UniColor.danger)
                }
                TextField("填写处理理由，勿包含举报人信息", text: $reason, axis: .vertical)
                    .lineLimit(2...5)
                if entry.live {
                    if entry.flagged { decision("保留内容", "KEEP") }
                    decision("下架内容", "REMOVE")
                } else {
                    decision("审核通过", "APPROVE")
                    decision("退回投稿", "REJECT")
                }
            } header: { Text("本校审核") }
            footer: { Text("理由会作为回执送达作者。请核实事实、肖像授权和照片背景，敏感位置不得公开。") }
        }
    }

    private func decision(_ label: String, _ action: String) -> some View {
        Button(label) { Task { await decide(action) } }
            .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reason.count > 120 ||
                      loading || (action == "APPROVE" && problem != nil))
    }

    private func clear() {
        generation += 1
        action = UUID()
        item = nil; children = []; reason = ""; cursor = nil; confirmVote = nil
        resubmitting = false; composing = false; confirmWithdraw = false
        loading = false; busy = false; reviewer = false; receipt = nil; problem = nil
    }

    @MainActor private func refresh(more: Bool = false) async {
        guard phase == .active, !more || (!loading && cursor != nil) else { return }
        generation += 1
        let batch = generation
        let owner = ownerKey
        loading = true
        problem = nil
        defer { if batch == generation { loading = false } }
        do {
            if !more {
                reviewer = false
                let latest = try await APIClient.shared.campusItem(id)
                guard !Task.isCancelled, batch == generation, owner == ownerKey, phase == .active, latest.id == id else { return }
                if canReview && !latest.mine {
                    let access = try? await APIClient.shared.campusPage(kind:.poll)
                    guard !Task.isCancelled, batch == generation, owner == ownerKey, phase == .active else { return }
                    reviewer = access?.canReview == true
                    if !reviewer {
                        reason = ""
                        if !latest.live {
                            item = nil; children = []; cursor = nil
                            problem = "当前没有校园审核权限。"
                            return
                        }
                    }
                }
                item = latest
                children = []
                cursor = nil
            }
            guard let item, let kind = item.kind.child,
                  item.live || (item.kind == .poll && item.status == "PENDING") else { return }
            let mode = kind == .entry ? (item.canSortSubmissions ? order : "top") : "latest"
            let page = try await APIClient.shared.campusPage(kind: kind, parentId: item.id,mode:mode,cursor:cursor)
            guard !Task.isCancelled, batch == generation, owner == ownerKey, phase == .active else { return }
            if !page.canReview { reviewer = false; reason = "" }
            guard page.hasMore == (page.nextCursor != nil), page.nextCursor?.isEmpty != true,
                  page.nextCursor == nil || page.nextCursor != cursor else { throw URLError(.cannotParseResponse) }
            var seen = Set(children.map(\.id))
            children += page.items.filter { $0.id > 0 && $0.kind == kind && $0.parentId == item.id &&
                (!item.live || $0.live) && seen.insert($0.id).inserted }
            cursor = page.nextCursor
        } catch {
            guard !Task.isCancelled, batch == generation, owner == ownerKey, phase == .active else { return }
            if !more || reviewer { item = nil; children = []; cursor = nil; reviewer = false; reason = "" }
            problem = error.localizedDescription
        }
    }

    @MainActor private func vote(_ choice: Int64) async {
        guard !busy, phase == .active, let entry = item, entry.live, !entry.voted, entry.allowsParticipation(auth.profile),
              (entry.kind == .cat && choice == id) ||
              (entry.kind == .poll && children.contains(where:{ $0.id == choice && $0.live && $0.parentId == id }))
              else { return }
        if let item, item.kind == .poll && item.ballotClosed(at:Date()) {
            confirmVote = nil
            await refresh()
            return
        }
        if entry.kind == .poll, !children.contains(where:{ $0.id == choice && entry.canSupport($0,at:Date()) }) {
            return
        }
        let owner = ownerKey
        let ticket = UUID()
        action = ticket
        busy = true
        defer { if ticket == action { busy = false } }
        do {
            _ = try await APIClient.shared.voteCampus(choice)
            if owner == ownerKey && ticket == action { await refresh() }
        } catch {
            guard owner == ownerKey, ticket == action, phase == .active else { return }
            receipt = error.localizedDescription
            await refresh()
        }
    }

    @MainActor private func decide(_ action: String) async {
        guard !busy, phase == .active, action == "WITHDRAW" ? item?.canWithdraw == true : reviewer else { return }
        let owner = ownerKey
        let ticket = UUID()
        self.action = ticket
        busy = true
        defer { if ticket == self.action { busy = false } }
        do {
            _ = try await APIClient.shared.reviewCampus(id, action: action, reason: action == "WITHDRAW" ? "作者撤回" : reason)
            if owner == ownerKey && ticket == self.action && phase == .active { dismiss() }
        } catch {
            guard owner == ownerKey, ticket == self.action, phase == .active else { return }
            receipt = error.localizedDescription
            await refresh()
        }
    }

    @MainActor private func flag(_ reason: String) async {
        guard !busy, phase == .active, item?.live == true, item?.mine == false else { return }
        let owner = ownerKey
        let ticket = UUID()
        action = ticket
        busy = true
        defer { if ticket == action { busy = false } }
        do {
            if try await APIClient.shared.flagCampus(id, reason: reason), owner == ownerKey, ticket == action, phase == .active {
                receipt = "已提交给本校审核员，处理结果将通过站内通知送达。"
            }
        } catch {
            if owner == ownerKey && ticket == action && phase == .active { receipt = error.localizedDescription }
        }
    }
}

/// Only a label and one confirmation action. No progress, scores, result
/// sharing, or context menu leading to a scored option before choosing.
private struct CampusUncastChoice: View {
    let title: String
    let vote: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:7))
            : AnyLayout(HStackLayout(spacing:14))
        Button(action:vote) {
            layout {
                Text(title).font(.headline).foregroundStyle(UniColor.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth:.infinity,alignment:.leading)
                Text("投票").font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.violet)
                    .fixedSize().padding(.vertical,7).padding(.horizontal,16)
                    .background(UniColor.violet.opacity(0.10),in:Capsule())
            }.frame(maxWidth:.infinity,minHeight:48,alignment:.leading).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.985))
        .accessibilityLabel("投给\(title)")
        .accessibilityHint("确认后提交，一人一票")
    }
}

private struct CampusOpenChoice: View {
    let choice: CampusItem
    let total: Int
    let canVote: Bool
    let artwork: Bool
    let standing: CampusStanding?
    let vote: () -> Void
    let inspect: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var size

    private var share: Double? {
        guard total > 0, (0...total).contains(choice.points) else { return nil }
        return Double(choice.points) / Double(total)
    }

    var body: some View {
        Group {
            if artwork { work }
            else if canVote {
                Button(action:vote) { answer }
                    .buttonStyle(TactileButton()).accessibilityHint("投票前会请你确认")
            } else {
                answer.accessibilityElement(children:.combine)
            }
        }
        .padding(.vertical,5)
        .uniContextMenu { Button(action:inspect) { Label("查看详情",systemImage:"doc.text") } }
    }

    private var answer: some View {
        HStack(alignment:.top,spacing:11) {
            if canVote || choice.voted {
                CampusTaskMark(done:choice.voted)
            }
            titleAndScore
        }
        .padding(.horizontal,choice.voted ? 11 : 0).padding(.vertical,10)
        .frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
        .background(choice.voted ? UniColor.ink.opacity(0.055) : Color.clear,
                    in:RoundedRectangle(cornerRadius:14,style:.continuous))
        .contentShape(Rectangle())
    }

    private var work: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8))
            : AnyLayout(HStackLayout(spacing:12))
        return layout {
            Button(action:inspect) {
                layout {
                    if choice.restrictedPoll, let path = choice.imageUrl {
                        CampusPrivateThumbnail(path:path,pixels:360) {
                            UniColor.mist.overlay(Image(systemName:"lock").foregroundStyle(.secondary))
                        }.frame(width:72,height:72).clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
                    } else if let url = choice.imageUrl.flatMap(AppConfig.absoluteURL) {
                        RemoteImage(url:url,sizing:.pixels(360)) { phase in
                            if case .success(let image) = phase { image.resizable().scaledToFill() }
                            else { UniColor.mist.overlay(Image(systemName:"photo")) }
                        }
                        .frame(width:72,height:72)
                        .clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
                    }
                    titleAndScore
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("查看作品详情")
            if canVote {
                Button(action:vote) {
                    Text("投票").font(.subheadline.bold()).frame(minWidth:42,minHeight:34)
                }.buttonStyle(UniAction()).buttonBorderShape(.capsule).tint(UniColor.violet)
                    .accessibilityLabel("投给\(choice.title)")
            }
        }
    }

    private var titleAndScore: some View {
        VStack(alignment:.leading,spacing:7) {
            Text(choice.title).font(.headline).foregroundStyle(UniColor.ink)
                .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
            if artwork && !choice.body.isEmpty {
                Text(choice.body).font(.footnote).foregroundStyle(.secondary)
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
            if choice.flagged { Label("有举报",systemImage:"flag.fill").font(.caption).foregroundStyle(UniColor.danger) }
            PollShareTrack(votes:choice.points,total:total,emphasized:choice.voted || standing?.rank == 1)
            let counts = Text("\(choice.points) 票").monospacedDigit()
                .contentTransition(still ? .identity : .numericText(value:Double(choice.points)))
            let summary = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                                           : AnyLayout(HStackLayout(spacing:9))
            summary {
                counts.foregroundStyle(UniColor.inkSoft)
                if let share {
                    Text(share,format:.percent.precision(.fractionLength(1)))
                        .monospacedDigit().foregroundStyle(UniColor.secondary)
                }
                if let standing, standing.rank != nil {
                    Text(standing.caption).foregroundStyle(standing.rank == 1 ? UniColor.gold : UniColor.secondary)
                }
                if choice.voted {
                    Label("我的选择",systemImage:"checkmark.circle.fill").foregroundStyle(UniColor.ink)
                }
            }.font(.footnote).fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

private struct CampusBallotResult: View {
    let standing: CampusStanding
    let total: Int
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var size
    private var accent: Color { standing.rank == 1 ? UniColor.gold : UniColor.inkSoft }

    var body: some View {
        let choice = standing.choice
        let knownShare = total > 0 && choice.points >= 0 && choice.points <= total
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:6)) : AnyLayout(HStackLayout(spacing:12))
        layout {
            if choice.restrictedPoll, let path = choice.imageUrl {
                CampusPrivateThumbnail(path:path,pixels:360) {
                    UniColor.mist.overlay(Image(systemName:"lock").foregroundStyle(.secondary))
                }.frame(width:72,height:72).clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
            } else if let url = choice.imageUrl.flatMap(AppConfig.absoluteURL) {
                RemoteImage(url:url) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFill() }
                    else { UniColor.mist.overlay(Image(systemName:"photo")) }
                }.frame(width:72,height:72).clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
            }
            VStack(alignment:.leading,spacing:7) {
                let statusLine = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                    : AnyLayout(HStackLayout(spacing:6))
                statusLine {
                    if standing.medal { Image(systemName:standing.rank == 1 ? "crown.fill" : "medal.fill") }
                    Text(standing.caption).font(.caption.bold())
                    if choice.voted { Label("我的选择",systemImage:"checkmark.circle.fill").font(.caption) }
                }.foregroundStyle(accent)
                Text(choice.title).font(standing.rank == 1 ? .title3.bold() : .headline)
                    .fixedSize(horizontal:false,vertical:true)
                PollShareTrack(votes:choice.points,total:total,emphasized:standing.rank == 1 || choice.voted)
            }.frame(maxWidth:.infinity,alignment:.leading)
            VStack(alignment:size.isAccessibilitySize ? .leading : .trailing,spacing:4) {
                Text("\(choice.points) 票").font(.headline).monospacedDigit().foregroundStyle(accent)
                    .fixedSize(horizontal:!size.isAccessibilitySize,vertical:true)
                if knownShare {
                    Text(Double(choice.points) / Double(total),format:.percent.precision(.fractionLength(1)))
                        .font(.caption).monospacedDigit().foregroundStyle(UniColor.secondary)
                }
            }
        }
        .padding(.vertical,8)
        .animation(still ? nil : UniMotion.transition,value:standing.rank)
        .accessibilityElement(children:.combine)
    }
}
