import SwiftUI
import UniPOCore
import UniPOUI

struct AppointmentEditor: View {
    private let item: MarketItem?
    private let meeting: MarketMeeting?
    private let saved: (MarketMeeting) -> Void
    @State private var date: Date
    @State private var place: String
    @State private var cents: String
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase

    init(item: MarketItem? = nil, meeting: MarketMeeting? = nil, saved: @escaping (MarketMeeting) -> Void) {
        self.item = item
        self.meeting = meeting
        self.saved = saved
        let now = Date()
        let original = ActivityTime.parse(meeting?.meetAt)
        let next = Date(timeIntervalSince1970:ceil((now.timeIntervalSince1970 + 7200)/60)*60)
        _date = State(initialValue: original.flatMap { $0 > now ? $0 : nil } ?? next)
        _place = State(initialValue: meeting?.place ?? item?.location ?? "")
        _cents = State(initialValue: CampusMoney.amount(meeting?.priceCents ?? item?.priceCents ?? 0))
    }

    private var ceiling: Int { meeting?.listingCents ?? item?.priceCents ?? 0 }
    private var price: Int? {
        guard let amount = CampusMoney.cents(cents), amount <= ceiling else { return nil }
        return amount
    }
    private var location: String { place.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var modified: Bool {
        guard let meeting, let price else { return true }
        return meeting.changesProposal(price:price,date:date,location:location)
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    Text(meeting?.title ?? item?.title ?? "").font(.headline)
                    HStack {
                        Text("商品标价")
                        Spacer()
                        Text(CampusMoney.price(ceiling)).foregroundStyle(.secondary)
                    }
                    if let meeting {
                        Text("对方" + meeting.meetingSummary).font(.footnote).foregroundStyle(.secondary)
                    } else if let item {
                        Label(item.handover + "  ·  " + item.seller.nickname,systemImage:"person.crop.circle")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if ceiling > 0 {
                        HStack {
                            Text("提议价")
                            Spacer()
                            Text("¥")
                            TextField("金额", text: $cents).keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing).font(.headline.monospacedDigit())
                        }
                    }
                    if price == nil {
                        Text("提议价需在 0 和标价之间，最多两位小数。").font(.footnote).foregroundStyle(UniColor.danger)
                    }
                }
                Section {
                    UniDateField("见面时间", selection: $date, in: Date()...Date().addingTimeInterval(30 * 86400),
                               displayedComponents: [.date, .hourAndMinute]).environment(\.timeZone, ActivityTime.zone)
                    TextField("校园内的公共场所", text: $place, axis: .vertical)
                } footer: {
                    Text("北京时间，限未来 30 天。请避免填写宿舍门牌、私人电话等信息。")
                }
                if !modified { Text("请调整时间、地点或价格。原条件合适时，可以返回直接确认。").font(.footnote).foregroundStyle(.secondary) }
                if location.utf16.count > 80 { Text("见面地点最多 80 字。").font(.footnote).foregroundStyle(UniColor.danger) }
                if let error { Text(error).foregroundStyle(UniColor.danger) }
                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { UniBusy() }
                            else { Text(meeting == nil ? "发送面交邀请" : "发送新提议").font(.headline) }
                            Spacer()
                        }.frame(minHeight: 40)
                    }
                    .disabled(!modified || price == nil || location.isEmpty || location.utf16.count > 80 || busy)
                } footer: {
                    Text("双方确认后才会预留物品。平台不经手付款，请当面验货后自行完成交接。")
                }
            }
            .navigationTitle(meeting == nil ? "约个时间" : "调整见面安排")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(busy).interactiveDismissDisabled(busy)
            .toolbar {
                UniTopItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
            }
        }
    }

    private func save() async {
        guard let price, modified, !busy, !location.isEmpty, location.utf16.count <= 80 else { return }
        let now = Date()
        guard date > now && date <= now.addingTimeInterval(30 * 86400) else {
            error = "见面时间应在未来 30 天内。"
            return
        }
        let visitor = TeamViewer(auth)
        guard phase == .active, let viewer = visitor.user,
              meeting?.belongs(to:viewer) ?? (item?.mine == false && item?.status == "LISTED") else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let appointment: MarketMeeting
            if let item {
                appointment = try await APIClient.shared.requestMeeting(item, when: date, place: location, cents: price)
            } else if let meeting {
                appointment = try await APIClient.shared.reviseMeeting(meeting, when: date, place: location, cents: price)
            } else { return }
            guard visitor == TeamViewer(auth) else { return }
            guard appointment.belongs(to:viewer,item:item?.id ?? meeting?.itemId),
                  meeting == nil || meeting?.id == appointment.id else { throw URLError(.cannotParseResponse) }
            saved(appointment)
            NotificationCenter.default.post(name: .marketChanged, object: appointment.itemId)
            dismiss()
        } catch { if visitor == TeamViewer(auth) { self.error = error.localizedDescription } }
    }
}

struct MeetingList: View {
    private static let modes = ["all", "buy", "sell", "reply", "handover", "receive"]
    private static let names = ["全部", "我想买", "我在卖", "待答复", "待见面", "待收货"]
    @State private var page = CommunityList<MarketMeeting>()
    @State private var mode: Int
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var version = 0
    @State private var loadedScope = ""
    private var scope: String { "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0):\(itemID ?? 0):\(mode)" }
    let itemID: Int64?

    init(mode: String = "all", itemID: Int64? = nil) {
        _mode = State(initialValue: Self.modes.firstIndex(of: mode) ?? 0)
        self.itemID = itemID
    }

    var body: some View {
        VStack(spacing: 0) {
            StripPicker(labels: Self.names, selected: Self.names[mode], tint: UniColor.link, textOnly: true) {
                mode = Self.names.firstIndex(of: $0) ?? 0
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if loadedScope == scope, phase != .background {
                        ForEach(page.rows) { appointment in
                            MeetingEntry(meeting: appointment, returned:revalidate)
                                .id("\(appointment.id):\(appointment.status):\(appointment.revision):\(appointment.receivedAt ?? "")")
                        }
                        CommunityFooter(page: page, empty: "暂无面交安排", icon: "calendar") { await load($0) }
                    } else if phase == .active {
                        UniBusy("正在核对预约")
                    }
                }.padding(.horizontal, 18).padding(.bottom, 16)
            }.background(UniColor.surface).refreshable { await load(false) }
        }
        .navigationTitle(itemID == nil ? "面交记录" : "物品预约").navigationBarTitleDisplayMode(.inline)
        .task(id: "\(scope):\(version)") {
            guard !Task.isCancelled, phase == .active else { return }
            let changed = loadedScope != scope
            if changed { page.clear() }
            loadedScope = scope
            await load(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .marketChanged)) { note in
            if let affected = note.object as? Int64, let itemID, affected != itemID { return }
            version += 1
        }
        .onChange(of:phase) { _, next in
            if next == .background { page.clear(preservingWindow:true) }
            if next == .active && !page.fetched { version += 1 }
        }
        .onCampusBlock(auth) { _ in revalidate() }
    }

    private func revalidate() {
        page.clear(preservingWindow:true)
        if phase == .active { version += 1 }
    }

    private func load(_ more: Bool) async {
        guard !Task.isCancelled, phase == .active, auth.isAuthenticated,
              let viewer = auth.profile?.id, loadedScope == scope else { return }
        let target = Self.modes[mode], request = scope
        await page.reload(more:more,preservingWindow:true) { cursor in
            let rows = try await APIClient.shared.marketMeetings(target, itemID:itemID, cursor:cursor)
            guard !Task.isCancelled, phase != .background, scope == request else { throw CancellationError() }
            guard rows.items.allSatisfy({ $0.belongs(to:viewer,item:itemID) }) else { throw URLError(.cannotParseResponse) }
            return rows
        }
    }
}

private struct MeetingEntry: View {
    let meeting: MarketMeeting
    let returned: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var offer = false
    @State private var dialog: ConversationView?
    @State private var confirm: String?
    @State private var error: String?
    @State private var busy = false
    @State private var inspect = false
    @State private var snapshotOnly = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var time: String { meeting.timeLabel }

    private var contact: some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 10) {
                UniAvatar(url: meeting.peer.avatarUrl, name: meeting.peer.nickname, size: 40, shape: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(meeting.peer.nickname).font(.subheadline.weight(.semibold)).lineLimit(stacked ? nil : 2)
                    Text(meeting.selling ? "买家" : "卖家").font(.caption).foregroundStyle(UniColor.secondary)
                }
            }
            if !stacked { Spacer(minLength: 0) }
            Label(meeting.stateName, systemImage: meeting.needsReply ? "clock" : meeting.pending ? "calendar" : "tray")
                .foregroundStyle(meeting.needsReply ? UniColor.link : UniColor.secondary)
                .font(.footnote.weight(.medium))
        }
    }

    private var terms: some View {
        VStack(alignment: .leading, spacing: 10) {
            if snapshotOnly {
                Text(meeting.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text("原物品已不可见，仍可按这份面交记录确认收货或致谢。").font(.footnote).foregroundStyle(UniColor.secondary)
            } else {
                UniNavigationLink { MarketProduct(id: meeting.itemId) } label: {
                    HStack {
                        Text(meeting.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        Spacer()
                        Image(systemName: "chevron.forward").foregroundStyle(UniColor.tertiary).font(.caption)
                    }
                    .frame(minHeight: 44).multilineTextAlignment(.leading).contentShape(Rectangle())
                }.buttonStyle(TactileButton(scale: 0.99))
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(meeting.priceLabel).font(.footnote).foregroundStyle(UniColor.secondary)
                Text(CampusMoney.price(meeting.priceCents)).font(.title3.weight(.semibold))
                    .foregroundStyle(UniColor.ink).monospacedDigit()
            }
            if meeting.priceCents != meeting.listingCents || meeting.revision > 0 {
                Text("原标价 \(CampusMoney.price(meeting.listingCents))  ·  \(meeting.proposedBySeller ? "卖家" : "买家")提议")
                    .font(.caption).foregroundStyle(UniColor.secondary)
            }
            VStack(alignment: .leading, spacing: 9) {
                Label(time, systemImage: "calendar").font(.subheadline.weight(.medium))
                Label(meeting.place, systemImage: "mappin.and.ellipse").textSelection(.enabled)
            }
            .foregroundStyle(UniColor.inkSoft)
            .padding(.vertical, 5).padding(.leading, 13)
            .overlay(alignment: .leading) { Capsule().fill(UniColor.link.opacity(0.42)).frame(width: 2) }
        }
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                withAnimation(reduced ? nil : UniMotion.change) { inspect.toggle() }
            } label: {
                HStack {
                    Label("当面验货清单", systemImage: "checklist")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.footnote).rotationEffect(.degrees(inspect ? 180 : 0))
                }
                .foregroundStyle(UniColor.link).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale: 0.99)).accessibilityValue(inspect ? "已展开" : "已收起")
            if inspect {
                VStack(alignment: .leading, spacing: 7) {
                    Text("1. 在约定的公共场所碰面，先核对款式与配件。")
                    Text("2. 测试功能，确认瑕疵和最终价格。")
                    Text("3. 交接完成后，卖家标记卖出，买家确认收货。")
                }
                .font(.footnote).foregroundStyle(UniColor.secondary).transition(reduced ? .identity : .opacity)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            contact
            terms
            if meeting.status == "ACCEPTED" { checklist }
            if let tag = meeting.peerThanks {
                Label("对方感谢你「\(tag)」", systemImage: "heart.fill")
                    .font(.footnote).foregroundStyle(ExchangeColor.green)
            }
            Divider()
            if meeting.status == "REQUESTED" {
                TimelineView(.periodic(from:.now,by:30)) { context in
                    let expired = meeting.proposalExpired(at:context.date)
                    if expired {
                        Text(meeting.needsReply ? "原定时间已过，请换个时间再发给对方。" : "原定时间已过，等对方改约或取消后重新预约。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    controls(expired:expired)
                }
            } else { controls(expired:false) }
            if let error {
                Text(error).font(.footnote).foregroundStyle(UniColor.danger)
                Button("刷新物品状态") { NotificationCenter.default.post(name: .marketChanged, object: meeting.itemId) }
            }
        }
        .font(.subheadline)
        .foregroundStyle(UniColor.ink).padding(.vertical, 19)
        .overlay(alignment: .bottom) { Divider() }
        .fullScreenCover(isPresented: $offer) { AppointmentEditor(meeting: meeting) { _ in } }
        .fullScreenCover(item: $dialog,onDismiss:returned) { MessagesView(initialConversation: $0).environment(auth) }
        .uniConfirmationDialog(prompt, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible, presenting: confirm) { action in
            Button("确认") { perform(action) }
            Button("返回", role: .cancel) {}
        }
    }

    private var prompt: String {
        switch confirm {
        case "ACCEPT": return "按 \(CampusMoney.price(meeting.priceCents)) 约在 \(time) 到 \(meeting.place) 见面？其他预约会结束。"
        case "CANCEL": return meeting.status == "ACCEPTED" ? "取消这次见面后，物品将恢复在售。" : "确定取消这次提议？对方会收到通知。"
        case "RECEIVE": return "已经当面验货并收到物品了吗？"
        case "DECLINE": return "拒绝这次面交提议？"
        default: return "发送「\(confirm ?? "")」给对方？仅双方可见。"
        }
    }

    private func controls(expired: Bool) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 9), count: typeSize >= .xxLarge ? 1 : 2)
        return LazyVGrid(columns:columns,alignment:.leading,spacing:9) {
                if busy { UniBusy() }
                if !snapshotOnly { Button { perform("CHAT") } label: { Text("联系同学").frame(maxWidth: .infinity) } }
                if meeting.needsReply {
                    if !expired {
                        Button { confirm = "ACCEPT" } label: { Text("确认预约").frame(maxWidth: .infinity) }
                            .buttonStyle(UniAction(primary: true))
                    }
                    Button { offer = true } label: {
                        Text(expired ? "重新约时间" : "换个条件").frame(maxWidth: .infinity)
                    }
                    Button { confirm = "DECLINE" } label: { Text("拒绝").frame(maxWidth: .infinity) }
                } else if meeting.pending {
                    Button("取消预约") { confirm = "CANCEL" }
                }
                if meeting.selling && meeting.status == "ACCEPTED" {
                    UniNavigationLink("交接商品") { MarketProduct(id: meeting.itemId) }
                }
                if meeting.status == "COMPLETED" {
                    if meeting.canReceive {
                        Button("确认收货") { confirm = "RECEIVE" }.buttonStyle(UniAction(primary:true))
                    } else if meeting.receivedAt != nil {
                        if let tag = meeting.myThanks {
                            Text("已致谢 · " + tag).foregroundStyle(.secondary)
                        } else {
                            UniMenu("感谢对方") {
                                ForEach(MarketMeeting.thanks, id: \.self) { tag in
                                    UniMenuOption(tag) { confirm = tag }
                                }
                            }
                        }
                    }
                }
        }.disabled(busy).buttonStyle(UniAction())
    }

    private func perform(_ action: String) {
        guard !busy, phase == .active, meeting.belongs(to:auth.profile?.id) else { return }
        if action == "RECEIVE" && !meeting.canReceive { return }
        if MarketMeeting.thanks.contains(action) && !meeting.canThank { return }
        if action == "ACCEPT" && meeting.proposalExpired(at:Date()) { error="原定时间已过，请重新约时间。"; return }
        let visitor = TeamViewer(auth)
        busy = true
        error = nil
        Task {
            defer { busy = false }
            guard visitor == TeamViewer(auth), phase == .active else { return }
            do {
                if action == "CHAT" {
                    guard !snapshotOnly else { return }
                    let request: MarketInquiry?
                    if meeting.status == "COMPLETED" {
                        // The receipt snapshot is visible even after the seller deleted the listing.
                        // Only a live, verified sale can open a new conversation with that source.
                        let current: MarketItem
                        do { current = try await APIClient.shared.marketItem(meeting.itemId) }
                        catch {
                            guard visitor == TeamViewer(auth), phase == .active else { return }
                            if MarketItem.lostAccess(error) { snapshotOnly = true; return }
                            throw error
                        }
                        guard visitor == TeamViewer(auth), phase == .active else { return }
                        request = MarketInquiry(item:current,viewer:visitor.user,meeting:meeting)
                    } else {
                        request = MarketInquiry(meeting:meeting,viewer:visitor.user)
                    }
                    guard let request else { throw ToolIssue("无法核对面交记录，请刷新物品状态后再联系。") }
                    let thread = try await APIClient.shared.marketConversation(request,expectedRevision:visitor.revision)
                    if visitor == TeamViewer(auth), phase == .active { dialog = thread }
                    return
                }
                // A historical listing may have been deleted. The meeting itself
                // remains the authority for receipt and thanks, independent of its detail page.
                let result: MarketMeeting
                if ["ACCEPT", "DECLINE", "CANCEL", "RECEIVE"].contains(action) {
                    result = try await APIClient.shared.changeMeeting(meeting, action: action)
                } else if MarketMeeting.thanks.contains(action) {
                    result = try await APIClient.shared.thankPeer(meeting, tag: action)
                } else { return }
                guard visitor == TeamViewer(auth) else { return }
                guard result.confirms(meeting, viewer:visitor.user, action:action) else { throw URLError(.cannotParseResponse) }
                NotificationCenter.default.post(name: .marketChanged, object: meeting.itemId)
            } catch let issue { if visitor == TeamViewer(auth) { error = issue.localizedDescription } }
        }
    }
}
