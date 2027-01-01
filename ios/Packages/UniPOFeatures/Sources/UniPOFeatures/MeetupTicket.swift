import SwiftUI
import UniPOCore
import UniPOUI

private struct TicketSeam: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

private enum MeetupCommand { case join, leave, cancel }

struct MeetupTicket: View {
    let post: PostView
    let card: WallCard
    let changed: (WallCard) -> Void
    let contact: (String) -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var team: WallTeam?
    @State private var diary = CampusDiary()
    @State private var local = [StudyBlock]()
    @State private var localIssue: String?
    @State private var checking = true
    @State private var busy = false
    @State private var problem: String?
    @State private var reload = 0
    @State private var managing = false
    @State private var command: MeetupCommand?
    private var stamp: String { "\(post.id):\(auth.authenticationRevision):\(phase == .active):\(reload)" }
    private var ink: Color { card.insetTone.ink }
    private var full: Bool { card.state(at: Date()) == "FULL" }
    private var owner: Bool { team?.membership == "HOST" }
    private var waiting: Bool { team?.membership == "WAITING" }
    private var going: Bool { team?.membership == "GOING" }
    private var overlap: [StudyBlock] {
        guard let at = card.start else { return [] }
        return diary.agenda.conflicts(at: at, minutes: 30, ignoring: .post(post.id), local: local)
    }
    private var notice: String {
        if !card.active { return card.state == "CANCELLED" ? "本次邀约已取消。" : "已过集合时间，不再接受加入。" }
        if waiting { return "候补第 \(team?.position ?? 1) 位，有空位将按顺序递补。" }
        if going { return "时间已放进日程。临时有变，请尽早退出。" }
        if owner { return "仅你能查看名单。计划变更请及时通知同学。" }
        return full ? "递补成功后会收到站内通知。" : "只在校内公共地点见面，名单仅发起人可见。"
    }
    private var button: String {
        if owner { return "管理邀约" }
        if going { return "退出邀约" }
        if waiting { return "退出候补" }
        if full && card.waiting >= 30 { return "候补已满" }
        if checking { return "核对日程…" }
        return full ? "加入候补" : "一起去"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            summary
            TicketSeam().stroke(card.insetTone.bright.opacity(0.38),
                                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 5]))
                .frame(height: 6).accessibilityHidden(true)
            Text(notice).font(.footnote).foregroundStyle(UniColor.secondary)
            if card.active && auth.isAuthenticated {
                if let issue = localIssue ?? diary.warning { retry(issue) }
                if !overlap.isEmpty {
                    Label("与 " + overlap.prefix(2).map(\.title).joined(separator: "、") + " 时间重叠", systemImage: "clock.badge.exclamationmark")
                        .font(.footnote.weight(.medium)).foregroundStyle(UniColor.gold)
                }
            }
            if let problem { retry(problem) }
            if card.active { controls }
            if managing, owner, let team, card.active { roster(team) }
        }
        .padding(16)
        .uniInsetCard(card.insetTone, radius: 24)
        .task(id: stamp) { await fetch() }
        .onChange(of: auth.authenticationRevision) { _,_ in
            team = nil; managing = false; local = []; diary.clear()
            command = nil; problem = nil; busy = false; reload += 1
        }
        .onChange(of: phase) { _, value in
            if value != .active { team = nil; managing = false; command = nil; busy = false; reload += 1 }
        }
        .uniConfirmationDialog(question, isPresented: Binding(get: { command != nil }, set: { if !$0 { command = nil } }),
                            titleVisibility: .visible, presenting: command) { action in
            Button(action == .join ? "确定加入" : (action == .leave ? "退出" : "取消邀约"),
                   role: action == .join ? nil : .destructive) { Task { await submit(action) } }
            Button("返回", role: .cancel) {}
        } message: { _ in Text(explanation) }
    }

    private var summary: some View {
        let stacked = size >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    if !size.isAccessibilitySize {
                        UniInsetIcon("ticket.fill", accent: card.insetTone, size: 31)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text((card.category ?? "") + "搭子")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                        if let start = card.start {
                            Text(start, format: .dateTime.month().day().weekday())
                                .font(.caption.weight(.medium)).foregroundStyle(ink)
                        }
                    }
                }
                if let start = card.start {
                    Text(start, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute())
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .monospacedDigit().foregroundStyle(UniColor.ink)
                }
                if let place = card.place, !place.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "mappin").foregroundStyle(ink).accessibilityHidden(true)
                        Text(place).foregroundStyle(UniColor.inkSoft)
                    }.font(.subheadline.weight(.medium))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: stacked ? .leading : .trailing, spacing: 7) {
                WallStateBadge(wall: card, member: team?.membership)
                if (1...20).contains(card.capacity) {
                    let count = min(card.capacity, 8)
                    let ratio = CGFloat(min(card.capacity, max(0, card.joined))) / CGFloat(card.capacity)
                    HStack(spacing: 3) {
                        ForEach(0..<count, id: \.self) { index in
                            let amount = max(0, min(1, ratio * CGFloat(count) - CGFloat(index)))
                            Capsule().fill(card.insetTone.bright.opacity(0.15))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(card.insetTone.illustration)
                                        .frame(width: amount * 11)
                                }
                                .frame(width: 11, height: 6)
                        }
                    }
                    .animation(still ? nil : UniMotion.change, value: card.joined)
                    .accessibilityHidden(true)
                }
                Text("已约 \(card.joined) / \(card.capacity) 人")
                    .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(UniColor.inkSoft)
                if card.waiting > 0 {
                    Text("候补 \(card.waiting) 人").font(.caption).foregroundStyle(UniColor.secondary)
                }
            }
        }.environment(\.timeZone, ActivityTime.zone)
    }

    private func retry(_ message: String) -> some View {
        Button { reload += 1 } label: {
            Label(message + " 点此重试", systemImage: "arrow.clockwise")
                .font(.footnote).foregroundStyle(UniColor.gold).multilineTextAlignment(.leading)
        }.disabled(busy || checking)
    }

    @ViewBuilder private var controls: some View {
        if !auth.isAuthenticated {
            Button("登录后加入") { auth.requireLogin() }.buttonStyle(UniAction()).tint(ink)
        } else if team == nil {
            if problem == nil { UniBusy().controlSize(.small) }
        } else {
            let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                        : AnyLayout(HStackLayout(spacing: 9))
            layout {
                if (owner || going), let date = card.start, let id = auth.profile?.id {
                    UniNavigationLink { DiaryDay(day: date, owner: id).id(id) } label: {
                        Label("看日程", systemImage: "calendar").frame(maxWidth: .infinity, minHeight: 26)
                    }.buttonStyle(UniAction()).tint(ink)
                }
                Button {
                    if owner { withAnimation(still ? nil : UniMotion.transition) { managing.toggle() } }
                    else { command = (going || waiting) ? .leave : .join }
                } label: {
                    Group {
                        if busy { UniBusy().tint(UniColor.actionInk) }
                        else { Text(managing ? "收起名单" : button) }
                    }.frame(maxWidth: .infinity, minHeight: 26)
                }
                .buttonStyle(UniAction(primary:true)).tint(UniColor.actionFill)
                .disabled(busy || (!owner && !going && !waiting && (checking || (full && card.waiting >= 30))))
            }.font(.subheadline.weight(.semibold)).buttonBorderShape(.capsule)
        }
    }

    @ViewBuilder private func roster(_ data: WallTeam) -> some View {
        Divider()
        if data.roster.isEmpty { Text("还没有同学加入").font(.footnote).foregroundStyle(.secondary) }
        ForEach(data.roster.sorted { $0.state == "GOING" && $1.state == "WAITING" }) { row in
            HStack {
                UniAvatar(url: row.user.avatarUrl, name: row.user.nickname, size: 36, shape: .circle)
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.user.nickname).font(.subheadline.bold())
                    Text((row.state == "WAITING" ? "候补" : "已加入") + " · " + ActivityTime.short(row.joinedAt))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("联系") { contact(row.user.uid) }.font(.subheadline.bold()).tint(ink).padding(.vertical, 10)
            }.privacySensitive()
        }
        Button("取消本次邀约", role: .destructive) { command = .cancel }.font(.subheadline).disabled(busy)
    }
    private var question: String {
        if command == .cancel { return "取消这次邀约？" }
        if command == .leave { return waiting ? "退出候补？" : "退出邀约？" }
        return full ? "加入候补？" : "确定一起去？"
    }
    private var explanation: String {
        if command == .cancel { return "已加入和候补的同学都会收到通知。改约请重新发布。" }
        if command == .leave { return "当前名额将释放，重新加入需要再次排队。" }
        var text = "\(card.timestamp)，\(card.place ?? "")。发起人能看到你的昵称并私信你。满员时自动候补，成功加入后预留 30 分钟。"
        if let other = overlap.first { text += "\n与「\(other.title)」时间重叠。" }
        if let issue = localIssue ?? diary.warning { text += "\n" + issue }
        return text
    }

    private func fetch() async {
        let key = stamp
        guard phase == .active else { return }
        checking = true
        problem = nil
        guard let id = auth.profile?.id else { team = nil; checking = false; return }
        let tools = ToolLibrary(owner: id)
        localIssue = tools.error
        local = card.start.map { tools.practiceObligations(from: $0.addingTimeInterval(-86400), days: 3) } ?? []
        async let schedule: Void = diary.refresh(auth)
        do {
            let data = try await APIClient.shared.wallTeam(post.id)
            guard key == stamp, !Task.isCancelled else { return }
            team = data
            changed(data.wall)
        } catch {
            guard key == stamp, !Task.isCancelled else { return }
            team = nil
            problem = error.localizedDescription
        }
        await schedule
        if key == stamp { checking = false }
    }
    private func submit(_ action: MeetupCommand) async {
        guard !busy, auth.isAuthenticated, team != nil else { return }
        let key = stamp
        busy = true
        problem = nil
        defer { if stamp == key { busy = false } }
        do {
            if action == .cancel {
                let result = try await APIClient.shared.decideWall(post.id, action: "CANCEL", version: card.version)
                guard key == stamp else { return }
                managing = false
                team = nil
                changed(result)
            } else {
                let result = try await APIClient.shared.joinWallTeam(post.id, joined: action == .join)
                guard key == stamp else { return }
                team = result
                changed(result.wall)
            }
            NotificationCenter.default.post(name: .unipoMeetupChanged, object: nil)
        } catch {
            guard key == stamp else { return }
            problem = error.localizedDescription
            if let latest = try? await APIClient.shared.wallTeam(post.id), key == stamp {
                team = latest
                changed(latest.wall)
            }
        }
    }
}
