import SwiftUI
import UniPOCore
import UniPOUI

private extension RoomPoll {
    var accent: Color { UniColor.link }
    var symbol: String { mode == .time ? "calendar.badge.clock" : "chart.bar.fill" }

    var validCounts: Bool {
        guard voters >= 0, (2...8).contains(options.count),
              Set(options.map(\.number)).count == options.count,
              options.allSatisfy({ (0...voters).contains($0.votes) }) else { return false }
        var remaining = voters
        for option in options {
            if mode == .one && option.votes > remaining { return false }
            remaining = max(0, remaining - option.votes)
        }
        return remaining == 0
    }

    var balance: PollBalance? {
        guard mode == .one, options.count == 2, validCounts else { return nil }
        let sides = options.sorted { $0.number < $1.number }
        return PollBalance(.init(name: sides[0].title(minutes: minutes), votes: sides[0].votes),
                           .init(name: sides[1].title(minutes: minutes), votes: sides[1].votes),
                           total: voters)
    }

    func place(_ option: RoomPollOption) -> String? {
        guard option.votes > 0 else { return nil }
        let position = 1 + options.filter { $0.votes > option.votes }.count
        let tied = options.contains { $0.number != option.number && $0.votes == option.votes }
        return (tied ? "并列" : "") + "第 \(position) 名"
    }
    func caption(_ now: Date) -> String {
        if decision != nil { return "时间已确定" }
        if ended(at:now) { return "投票已结束" }
        return mode == .time ? "一起约时间" : "群投票 · " + mode.title
    }
}

struct RoomPollTile: View {
    let title: String
    let poll: RoomPoll
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var size
    private var tone: UniInsetAccent { poll.mode == .time ? .peach : .graphite }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) {
                    if !size.isAccessibilitySize {
                        UniInsetIcon(poll.symbol, accent: tone, size: 32)
                    }
                    Text(poll.caption(tick.date)).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    if !poll.selected.isEmpty {
                        Image(systemName: "checkmark.circle.fill").accessibilityLabel("我已参与")
                    }
                }.foregroundStyle(tone.ink)
                Text(verbatim: title).lineLimit(size.isAccessibilitySize ? nil : 3)
                    .font(.headline).foregroundStyle(UniColor.ink)
                if let fixed = poll.decision {
                    Text(fixed.title(minutes: poll.minutes)).font(.subheadline.weight(.medium)).foregroundStyle(tone.ink)
                } else {
                    Text("\(poll.voters) 人参与  ·  " + (poll.ended(at: tick.date) ?
                        "共 \(poll.options.count) 项" : ActivityTime.short(poll.endsAt) + " 截止"))
                        .font(.caption).foregroundStyle(UniColor.secondary)
                }
                HStack(spacing: 6) {
                    if !size.isAccessibilitySize && poll.validCounts && poll.voters > 0 { bars }
                    Spacer(minLength: 0)
                    Text(poll.ended(at: tick.date) ? "查看结果" : (!poll.selected.isEmpty ? "查看投票" :
                        (poll.mode == .time ? "选择时段" : "参与投票")))
                    Image(systemName: "chevron.forward").font(.caption).accessibilityHidden(true)
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(UniColor.link).padding(.top, 4)
            }
            .multilineTextAlignment(.leading).padding(14)
            .frame(maxWidth: size.isAccessibilitySize ? .infinity : 285, alignment: .leading)
            .uniInsetCard(tone, radius: 20)
        }
    }

    private var bars: some View {
        let maximum = Double(max(1, poll.options.map(\.votes).max() ?? 0))
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(poll.options) { option in
                Capsule().fill(tone.illustration)
                    .opacity(option.selected || option.number == poll.chosen ? 1 : 0.4)
                    .frame(width: 5, height: CGFloat(4 + 14 * Double(option.votes) / maximum))
                    .animation(reduced ? nil : UniMotion.transition, value: option.votes)
            }
        }
        .frame(height: 18, alignment: .bottom).accessibilityHidden(true)
    }
}

struct RoomPollReader: View {
    let group, message: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var line: RoomLine?
    @State private var canSend = false
    @State private var selection = RoomSelection()
    @State private var busy = false
    @State private var issue: String?
    @State private var check: [StudyBlock] = []
    @State private var calendarIssue: String?
    @State private var withdraw = false
    @State private var finish = false
    @State private var revision = UUID()
    @State private var refreshPending = false
    @State private var orderByCount: Bool?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Group {
            if phase == .background { Color(uiColor:.systemBackground) }
            else if let line, let poll = line.poll {
                TimelineView(.periodic(from:.now,by:10)) { tick in
                    survey(line,poll,now:tick.date)
                }
            } else if let issue {
                UniErrorState(issue) { Task { await load() } }
            } else { UniLoadingState("查看投票…") }
        }
        .navigationTitle(line?.poll?.mode == .time ? "约时间" : "群投票")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of:phase) { _,next in
            if next == .active { Task { await load() } }
        }
        .onChange(of:auth.authenticationRevision) { _,_ in
            revision = UUID(); line = nil; check = []; dismiss()
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusRoomsChanged)) { _ in
            if phase == .active { Task { await load() } }
        }
    }

    private func survey(_ line: RoomLine,_ poll: RoomPoll,now: Date) -> some View {
        let closed = poll.ended(at:now)
        let candidates = poll.candidates(at:now)
        return ScrollView {
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    UniAvatar(url:line.author.avatarUrl,name:line.author.nickname,size:28,shape:.circle)
                    Text(line.author.name + " 发起").lineLimit(2)
                    Spacer()
                    Text(closed ? poll.caption(now) : (poll.selected.isEmpty ? "进行中" : "已参与"))
                        .foregroundStyle(poll.accent).fontWeight(.semibold)
                }.font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim:line.content).font(.title2.bold()).fixedSize(horizontal:false,vertical:true)
                VStack(alignment:.leading,spacing:5) {
                    Text((poll.mode == .time ? "可多选 · 每次 \(poll.minutes) 分钟" : poll.mode.title) + " · \(poll.voters) 人参与")
                        .contentTransition(reduced ? .identity : .numericText())
                    Text(ActivityTime.short(poll.closedAt ?? poll.endsAt) + (closed ? " 结束" : " 截止") + " · 北京时间")
                    if poll.mode == .time && !closed {
                        Label(calendarIssue ?? "已对照本机课表和日程，冲突仅自己可见",systemImage:"calendar")
                    }
                }.font(.footnote).foregroundStyle(.secondary)
                if let issue {
                    Button { Task { await load() } } label: { Label(issue + " · 刷新",systemImage:"arrow.clockwise") }
                        .font(.footnote).foregroundStyle(UniColor.danger)
                }
                choices(line, poll, closed: closed)
                Text("只展示票数和你自己的选择。选择可以在截止前修改或撤回，退群后会移除你的票。"
                     + (poll.mode == .one ? "" : "每项占比按参与人数计算。"))
                    .font(.footnote).foregroundStyle(.secondary)
                UniNavigationLink("查看消息上下文") { RoomWindowView(group:group,message:message) }.font(.footnote)
            }.padding(18)
        }
        .refreshable { await load() }
        .safeAreaInset(edge:.bottom) {
            if !closed { submitBar(line,poll) }
        }
        .toolbar {
            if poll.canEnd && (!closed || !candidates.isEmpty) {
                UniTopItem(placement:.primaryAction) {
                    Button(candidates.isEmpty ? "结束" : "定时间") { finish = true }.disabled(busy)
                }
            }
        }
        .uniConfirmationDialog("撤回我的选择？",isPresented:$withdraw,titleVisibility:.visible) {
            Button("撤票",role:.destructive) { act(line,.vote([])) }
        } message: { Text("截止前还可以重新参与。") }
        .uniConfirmationDialog(candidates.isEmpty ? "结束投票？" : "确定一个时间并结束投票",
                            isPresented:$finish,titleVisibility:.visible) {
            ForEach(candidates) { option in
                Button(option.title(minutes:poll.minutes) + " · \(option.votes) 票") { act(line,.end(option.number)) }
            }
            if !closed {
                Button(candidates.isEmpty ? "确认结束投票" : "仅结束投票",role:.destructive) { act(line,.end(nil)) }
            }
        } message: {
            Text("结束后不能更改选择。约定时间仅在群内显示。")
        }
        .tint(poll.accent)
    }

    private func choices(_ line: RoomLine, _ poll: RoomPoll, closed: Bool) -> some View {
        let canRank = poll.mode != .time && poll.options.count > 2 && poll.validCounts && poll.voters > 0
        let ranked = canRank && (orderByCount ?? closed)
        let rows = ranked ? poll.options.sorted {
            $0.votes == $1.votes ? $0.number < $1.number : $0.votes > $1.votes
        } : poll.options
        return VStack(alignment:.leading,spacing:11) {
            if let balance = poll.balance {
                PollBalancePanel(result:balance).id(line.id)
            }
            if canRank {
                HStack(spacing:12) {
                    Text(ranked ? "当前排名" : "投票选项").font(.subheadline.weight(.semibold))
                    Spacer(minLength:0)
                    Button {
                        withAnimation(reduced ? nil : UniMotion.settle) { orderByCount = !ranked }
                    } label: {
                        Label(ranked ? "恢复原序" : "按票数排序",systemImage:"arrow.up.arrow.down")
                            .font(.footnote.weight(.medium)).foregroundStyle(UniColor.inkSoft)
                            .frame(minHeight:44).contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButton(scale:0.98))
                    .accessibilityIdentifier("group.poll.order")
                    .accessibilityHint("只调整显示顺序，不更改已选项")
                }
            }
            ForEach(rows) { option in
                if closed || !canSend {
                    row(option,poll:poll,closed:closed,ranked:ranked)
                        .accessibilityElement(children:.combine)
                } else {
                    Button {
                        withAnimation(reduced ? nil : UniMotion.change) {
                            selection.toggle(option.number,line:line)
                        }
                    } label: {
                        row(option,poll:poll,closed:false,ranked:ranked)
                    }
                    .buttonStyle(TactileButton(scale:0.986))
                    .disabled(busy)
                    .accessibilityAddTraits(selection.picks.contains(option.number) ? .isSelected : [])
                    .accessibilityHint("更改本次选择，提交后计票")
                    .accessibilityIdentifier("group.poll.choice.\(option.number)")
                }
            }
        }
        .animation(reduced ? nil : UniMotion.transition, value:rows.map(\.number))
    }

    private func row(_ option: RoomPollOption,poll: RoomPoll,closed: Bool,ranked: Bool) -> some View {
        let picked = (closed || !canSend ? poll.selected : selection.picks).contains(option.number)
        let chosen = option.number == poll.chosen
        let conflict = !closed && option.conflicts(minutes:poll.minutes,with:check)
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:7))
                                     : AnyLayout(HStackLayout(alignment:.top,spacing:10))
        return VStack(alignment:.leading,spacing:10) {
            layout {
                HStack(alignment:.top,spacing:10) {
                    if !closed && canSend {
                        CampusTaskMark(done:picked, square:poll.mode != .one)
                    }
                    VStack(alignment:.leading,spacing:4) {
                        if ranked, let placement = poll.place(option) {
                            Text(placement).font(.caption.weight(.semibold)).foregroundStyle(UniColor.secondary)
                        }
                        Text(verbatim:option.title(minutes:poll.minutes))
                            .font(.body.weight(.medium)).foregroundStyle(UniColor.ink)
                            .fixedSize(horizontal:false,vertical:true)
                        if (closed || !canSend) && picked {
                            Label("我的选择",systemImage:"checkmark.circle.fill")
                                .font(.footnote.weight(.medium)).foregroundStyle(UniColor.inkSoft)
                        }
                    }
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                if poll.validCounts {
                    totals(option,poll:poll)
                }
            }
            if chosen {
                Label("已定时间",systemImage:"calendar.badge.checkmark")
                    .font(.footnote.weight(.medium)).foregroundStyle(UniColor.ink)
            }
            if conflict { Text("与我的安排冲突，仍可选择").font(.footnote).foregroundStyle(UniColor.secondary) }
            if poll.validCounts {
                PollShareTrack(votes:option.votes,total:poll.voters,emphasized:chosen || picked)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(15)
        .frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
        .background(picked || chosen ? UniColor.ink.opacity(0.045) : UniColor.paper,
                    in:RoundedRectangle(cornerRadius:17,style:.continuous))
        .overlay {
            RoundedRectangle(cornerRadius:17,style:.continuous)
                .strokeBorder(UniColor.ink.opacity(picked || chosen ? 0.58 : 0),lineWidth:1.35)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
    }

    private func totals(_ option:RoomPollOption,poll:RoomPoll) -> some View {
        let layout = size >= .xxLarge ? AnyLayout(HStackLayout(alignment:.firstTextBaseline,spacing:8))
                                     : AnyLayout(VStackLayout(alignment:.trailing,spacing:4))
        return layout {
            Text("\(option.votes) 票").font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                .contentTransition(reduced ? .identity : .numericText(value:Double(option.votes)))
            if poll.voters > 0 {
                Text(Double(option.votes)/Double(poll.voters),format:.percent.precision(.fractionLength(1)))
                    .font(.caption).foregroundStyle(UniColor.secondary)
            }
        }
        .monospacedDigit()
        .fixedSize(horizontal:size < .xxLarge,vertical:true)
        .animation(reduced ? nil : UniMotion.change,value:option.votes)
    }

    private func submitBar(_ line: RoomLine,_ poll: RoomPoll) -> some View {
        let same = selection.picks == poll.selected
        let label = !canSend ? "当前无法投票" : (poll.selected.isEmpty ? "提交选择" : (same ? "已提交" : "保存改选"))
        return HStack(spacing:14) {
            if !poll.selected.isEmpty {
                Button("撤票",role:.destructive) { withdraw = true }.disabled(busy)
            }
            Button { act(line,.vote(selection.picks)) } label: {
                Group {
                    if busy { UniBusy().tint(UniColor.actionInk).accessibilityLabel("正在更新投票") }
                    else { Text(label).fontWeight(.semibold) }
                }
                .frame(maxWidth:.infinity,minHeight:32)
            }
            .buttonStyle(UniAction(primary: true, preserveBusyLabel: busy)).buttonBorderShape(.capsule)
            .disabled(!canSend || same || busy || selection.picks.isEmpty)
        }.padding(.horizontal,18).padding(.vertical,8).background(UniColor.surface)
    }

    private enum Change { case vote(Set<Int>), end(Int?) }

    private func act(_ original: RoomLine,_ change: Change) {
        guard auth.isAuthenticated, !busy, original.id == message, original.groupId == group else { return }
        let owner = auth.authenticationRevision
        revision = UUID()
        busy = true
        issue = nil
        Task { @MainActor in
            defer {
                busy = false
                if refreshPending { refreshPending = false; Task { await load() } }
            }
            guard auth.authenticationRevision == owner else { return }
            do {
                let response: RoomLine
                switch change {
                case .vote(let picks): response = try await APIClient.shared.submitRoomBallot(original,picks:picks)
                case .end(let chosen): response = try await APIClient.shared.endRoomPoll(original,chosen:chosen)
                }
                guard owner == auth.authenticationRevision else { return }
                try display(response)
                campusRoomChanged()
            } catch {
                guard owner == auth.authenticationRevision else { return }
                issue = error.localizedDescription
                if GroupTimeline.denied(error) { line = nil; canSend = false }
                if case .server(_,_,let code) = error as? APIError, [403,404,409].contains(code) {
                    refreshPending = true
                }
            }
        }
    }

    private func display(_ row: RoomLine) throws {
        guard row.groupId == group, row.id == message, !row.withdrawn, row.kind == "POLL", row.poll != nil else {
            throw APIError.server(code:"POLL",message:"投票已不可见",status:404)
        }
        line = row
        selection.accept(row)
    }

    @MainActor private func load() async {
        guard !busy else { refreshPending = true; return }
        let run = UUID(), owner = auth.authenticationRevision
        revision = run
        do {
            guard let id = auth.profile?.id, auth.isAuthenticated else { throw APIError.unauthorized("请重新登录") }
            let detail = try await APIClient.shared.groupDetail(group)
            guard owner == auth.authenticationRevision, run == revision, !Task.isCancelled else { return }
            guard detail.joined, detail.room.id == group else { throw APIError.server(code:"GROUP",message:"已不在群中",status:403) }
            let row = try await APIClient.shared.roomLine(group,message:message)
            guard owner == auth.authenticationRevision, run == revision, !Task.isCancelled else { return }
            try display(row)
            canSend = detail.canSend
            issue = nil
            if row.poll?.mode == .time {
                let local = ToolLibrary(owner:id)
                check = local.practiceObligations(from:Date(),days:47)
                calendarIssue = local.error
            }
        } catch {
            guard owner == auth.authenticationRevision, run == revision, !Task.isCancelled else { return }
            if GroupTimeline.denied(error) {
                line = nil; canSend = false; check = []; finish = false; withdraw = false
            }
            issue = error.localizedDescription
        }
    }
}
