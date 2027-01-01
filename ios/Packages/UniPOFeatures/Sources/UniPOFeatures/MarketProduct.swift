import SwiftUI
import UniPOCore
import UniPOUI

struct MarketProduct: View {
    private enum MenuPage: Hashable { case appointments, inquiries, reminder(Int64) }
    let id: Int64
    private let lostAccess: (() -> Void)?
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var item: MarketItem?
    @State private var index = 0
    @State private var gallery = false
    @State private var coverAspect: CGFloat = 1.38
    @State private var measuredCover: Int64?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var error: String?
    @State private var operation: UUID?
    private var busy: Bool { operation != nil }
    @State private var editing = false
    @State private var report = false
    @State private var menuPage: MenuPage?
    @State private var meeting: MarketItem?
    @State private var interaction: ConversationView?
    private struct Decision {
        let item: MarketItem
        let status: String
    }
    @State private var decision: Decision?
    @State private var problem: String?
    @State private var fetchID = UUID()
    @State private var presentation = UUID()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    private var inlineActions: Bool {
        typeSize >= .accessibility3 || (heightClass == .compact && typeSize >= .xxLarge)
    }
    @State private var agreement: MarketMeeting?
    @State private var meetingLookupFinished = false
    @State private var meetingLookupFailed = false
    @State private var reload = 0
    @State private var readFor: String?
    @State private var checkAfterUnsave: String?
    private var identity:String {
        "\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(auth.profile?.id ?? 0):\(id)"
    }

    init(id: Int64, initial: MarketItem? = nil, lostAccess: (() -> Void)? = nil) {
        self.id = id
        self.lostAccess = lostAccess
        _item = State(initialValue: initial?.active == true && initial?.id == id ? initial : nil)
    }

    var body: some View {
        Group {
            if phase == .background || (readFor != nil && readFor != identity) {
                Color(uiColor:.systemBackground)
            } else if let item {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        photos(item)
                        description(item)
                        seller(item)
                        fulfillment(item)
                        if inlineActions {
                            bottomBar(item).disabled(readFor != identity)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .refreshable { await load() }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !inlineActions { bottomBar(item).disabled(readFor != identity) }
                }
                .fullScreenCover(isPresented: $gallery) { CampusGallery(pictures: item.photos, index: index) }
                .fullScreenCover(isPresented: $editing) {
                    NavigationStack { MarketEditor(item: item, ownSheet: true) { update($0) } }
                }
                .fullScreenCover(item: $meeting) { reviewed in
                    AppointmentEditor(item:reviewed) { result in
                        if result.belongs(to:auth.profile?.id,item:id), reviewed.version == self.item?.version {
                            agreement = result
                        }
                    }
                }
                .fullScreenCover(item: $interaction, onDismiss:returnedFromChat) { dialog in
                    MessagesView(initialConversation: dialog).environment(auth)
                }
                .fullScreenCover(isPresented: $report) { FlagForm(kind: .market, id: id) }
                .toolbar {
                    UniTopGroup(placement: .topBarTrailing) {
                        if readFor == identity && item.active {
                            CardTrigger(link: .market(id), title: item.title, detail: CampusMoney.price(item.priceCents) + "  ·  " + item.handover,
                                        market:MarketPoster(item))
                        }
                        if readFor == identity && (!item.mine || mayDelete(item)) { actions(item) }
                    }
                }
                .onChange(of: item.version) { _, _ in decision = nil }
                .uniConfirmationDialog(dialogTitle(item), isPresented: Binding(get: { decision != nil }, set: { if !$0 { decision = nil } }),
                                    titleVisibility: .visible, presenting: decision) { choice in
                    Button(dialogButton(choice.status), role: .destructive) { change(choice.item, choice.status) }
                    Button("取消", role: .cancel) { decision = nil }
                }
            } else if let error { UniErrorState(error) { Task { await load() } } }
            else { UniBusy() }
        }
        .navigationTitle("物品详情").navigationBarTitleDisplayMode(.inline)
        .uniNavigationDestination(item: $menuPage) { page in menuDestination(page) }
        .campusVisit(.market(id), loaded: readFor == identity && item?.id == id && item?.active == true)
        .onReceive(NotificationCenter.default.publisher(for: .marketChanged)) { note in
            if let affected = note.object as? Int64, affected != id { return }
            if phase == .active { reload += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for:.communityConfirmation)) { note in
            guard let event = note.object as? CommunityConfirmation, event.revision == auth.authenticationRevision,
                  readFor == identity, let item, item.needsAccessCheck(after:event.mark,value:event.value) else { return }
            // Hide private details immediately. The server may still grant access to a real buyer.
            checkAfterUnsave = identity
            clearProduct()
            reload += 1
        }
        .onChange(of:phase) { _, next in
            if next != .active { decision = nil }
            if next == .background || (next == .inactive && busy) { clearProduct() }
            if next == .active && readFor == nil { reload += 1 }
        }
        .onDisappear {
            decision = nil
            if busy { clearProduct() }
        }
        .onCampusBlock(auth) { change in
            guard change.blocked, change.uid == item?.seller.uid || change.uid == agreement?.peer.uid else { return }
            clearProduct()
            reload += 1
        }
        .task(id: "\(identity):\(reload)") {
            guard !Task.isCancelled else { return }
            if checkAfterUnsave != identity { checkAfterUnsave = nil }
            if let readFor, readFor != identity { clearProduct() }
            await load()
        }
        .uniAlert("未完成操作", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("重新获取商品") { Task { await load() } }
            Button("关闭", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private func clearProduct() {
        presentation = UUID()
        fetchID = UUID()
        readFor = nil
        menuPage = nil
        item = nil
        agreement = nil
        decision = nil
        operation = nil
        error = nil
        problem = nil
        meetingLookupFailed = false
        meetingLookupFinished = false
        editing = false
        report = false
        gallery = false
        meeting = nil
        interaction = nil
    }

    private func returnedFromChat() {
        guard phase == .active, auth.isAuthenticated else { return }
        clearProduct()
        reload += 1
    }

    private func dialogTitle(_ item: MarketItem) -> String {
        guard let decision else { return "" }
        let terms = decision.status == "SOLD" && item.status == "RESERVED" ? agreement.map { $0.meetingSummary + "\n" } ?? "" : ""
        return terms + decision.item.saleNotice(decision.status)
    }

    private func dialogButton(_ decision: String) -> String {
        if decision == "LISTED" { return "取消预留" }
        return decision == "SOLD" ? "标记已售" : (decision == "DELETE" ? "删除物品" : "下架")
    }

    @ViewBuilder
    private func photos(_ item: MarketItem) -> some View {
        if !item.photos.isEmpty {
            let ratio = measuredCover == item.photos.first?.id ? coverAspect : 1.38
            VStack(alignment: .leading, spacing: 10) {
                UniColor.paper.aspectRatio(ratio, contentMode: .fit)
                    .overlay {
                        TabView(selection: $index) {
                            ForEach(item.photos.indices, id: \.self) { i in
                                photograph(item, at: i).tag(i)
                            }
                        }.tabViewStyle(.page(indexDisplayMode: .never))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 6) {
                            if item.photos.count > 1 {
                                Text("\(index + 1) / \(item.photos.count)").monospacedDigit()
                            }
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                        }
                        .font(.caption.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 10).frame(minHeight: 30)
                        .background(Color.black.opacity(0.64), in: Capsule()).padding(11)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    }
                if item.photos.count > 1 { thumbnails(item) }
            }
            .padding(.horizontal, 15).padding(.top, 6)
        }
    }

    private func photograph(_ item: MarketItem, at i: Int) -> some View {
        let photo = item.photos[i]
        return CampusPhotoView(id: photo.id, pixels: 1080, fit: true, onAspect: { value in
            guard i == 0, self.item?.photos.first?.id == photo.id else { return }
            // Swiping between photos must not move price or seller controls.
            withAnimation(reduceMotion ? nil : UniMotion.change) {
                measuredCover = photo.id
                coverAspect = min(1.70, max(0.97, value))
            }
        })
        .contentShape(Rectangle()).onTapGesture { gallery = true }
        .accessibilityLabel("放大查看第 \(i + 1) 张商品图")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { gallery = true }
    }

    private func thumbnails(_ item: MarketItem) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(item.photos.indices, id: \.self) { i in
                        Button {
                            withAnimation(reduceMotion ? nil : UniMotion.change) { index = i }
                        } label: {
                            CampusPhotoView(id: item.photos[i].id, pixels: 360)
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .padding(3)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(index == i ? UniColor.link : .clear, lineWidth: 2)
                                }
                                .allowsHitTesting(false)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(TactileButton())
                        .accessibilityLabel("第 \(i + 1) 张，共 \(item.photos.count) 张")
                        .accessibilityIdentifier("market.product.thumbnail.\(i)")
                        .accessibilityAddTraits(index == i ? .isSelected : []).id(i)
                    }
                }
            }
            .onChange(of: index, initial: true) { previous, current in
                withAnimation(reduceMotion || previous == current ? nil : UniMotion.change) {
                    proxy.scrollTo(current, anchor: .center)
                }
            }
        }
    }

    private func description(_ item: MarketItem) -> some View {
        let mark = CommunityMarks.shared.visible(item.saveMark, value:item.saveValue, revision:auth.authenticationRevision)
        let stacked = typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 10) {
            layout {
                ListingPrice(item: item, detail: true).layoutPriority(1)
                if !stacked { Spacer(minLength: 0) }
                if item.status == "LISTED" && !item.mine {
                    TargetPriceButton(item: item) { watchID in
                        if canUseMenu(item) { menuPage = .reminder(watchID) }
                    }
                    .disabled(readFor != identity || busy)
                } else {
                    Label(item.stateName, systemImage: item.active ? "tag" : "archivebox")
                        .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.secondary)
                }
            }
            Text(item.title).font(.title3.weight(.semibold)).foregroundStyle(UniColor.ink)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("market.product.name")
            layout {
                Text(item.condition + "  ·  " + item.category)
                if mark.count > 0 {
                    if !stacked { Spacer(minLength: 0) }
                    Label("\(mark.count) 人收藏", systemImage: mark.on ? "heart.fill" : "heart")
                        .contentTransition(reduceMotion ? .identity : .numericText(value: Double(mark.count)))
                }
            }
            .font(.footnote).foregroundStyle(UniColor.secondary)
            Label {
                Text(item.handover + "  ·  " + item.location)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: { Image(systemName: "mappin.and.ellipse").foregroundStyle(UniColor.link) }
            .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.inkSoft)
            if let agreement, item.matchesMeeting(agreement) || item.completedDeal(agreement,viewer:auth.profile?.id) {
                UniNavigationLink { MeetingList(itemID:item.id) } label: {
                    HStack(spacing:10) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(agreement.stateName).font(.subheadline.bold()).foregroundStyle(ExchangeColor.green)
                            Text(agreement.meetingSummary).font(.footnote).fixedSize(horizontal:false,vertical:true)
                            if item.mine && agreement.status == "COMPLETED" && agreement.receivedAt == nil {
                                Text("买家确认收货后可以删除物品").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength:0)
                        Image(systemName:"chevron.forward").font(.caption).foregroundStyle(ExchangeColor.green)
                    }.multilineTextAlignment(.leading).padding(13)
                        .background(ExchangeColor.green.opacity(0.09),in:RoundedRectangle(cornerRadius:13,style:.continuous))
                }.buttonStyle(TactileButton(scale: 0.989))
                    .accessibilityIdentifier("market.product.agreement.\(item.id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.vertical, 16)
    }

    private func seller(_ item: MarketItem) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            Divider()
            layout {
                HStack(spacing: 11) {
                    UserProfileLink(uid: item.seller.uid, name: item.seller.nickname) {
                        UniAvatar(url: item.seller.avatarUrl, name: item.seller.nickname, size: 44, shape: .circle)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.seller.nickname).font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                        Text(RelativeTime.text(from: item.createdAt) + "发布").font(.caption).foregroundStyle(UniColor.tertiary)
                    }
                }
                if !stacked { Spacer(minLength: 0) }
                UniNavigationLink {
                    if item.mine { ExchangeHub() } else { MarketBrowser(seller: item.seller) }
                } label: {
                    HStack(spacing: 4) {
                        Text(item.mine ? "闲置管理" : "在售物品")
                        Image(systemName: "chevron.forward").font(.caption2.weight(.semibold))
                    }
                    .font(.footnote.weight(.medium)).foregroundStyle(UniColor.link)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(TactileButton()).accessibilityIdentifier("market.product.seller.\(item.id)")
            }
            Text(item.description).font(.body).lineSpacing(5).textSelection(.enabled)
                .foregroundStyle(UniColor.inkSoft).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider().padding(.top, 4)
        }.padding(.horizontal, 18)
    }

    private func fulfillment(_ item: MarketItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if item.mine {
                UniNavigationLink { MeetingList(itemID: item.id) } label: {
                    service(item.status == "SOLD" ? "查看面交记录" : "处理面交预约", icon: "calendar.badge.clock")
                }.accessibilityIdentifier("market.product.meetings.\(item.id)")
                UniNavigationLink { SourceInbox(type: "MARKET", id: item.id) } label: {
                    service("这件物品的咨询", icon: "bubble.left.and.bubble.right")
                }.accessibilityIdentifier("market.product.inquiries.\(item.id)")
                Divider()
            }
            Label("选校园公共场所见面，当面验货。请勿提前转账或支付定金。", systemImage: "checkmark.shield")
                .font(.footnote).foregroundStyle(UniColor.secondary).lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)
        }
        .buttonStyle(TactileButton(scale: 0.989))
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 22)
    }

    private func service(_ title: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(UniColor.link).frame(width: 22)
            Text(title).foregroundStyle(UniColor.ink)
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(UniColor.tertiary)
        }
        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func canUseMenu(_ shown: MarketItem) -> Bool {
        !busy && phase == .active && readFor == identity && shown.id == id && item == shown
    }

    @ViewBuilder private func menuDestination(_ page: MenuPage) -> some View {
        if readFor == identity, let item, item.id == id, !item.mine {
            switch page {
            case .appointments: MeetingList(itemID: item.id)
            case .inquiries: SourceInbox(type:"MARKET",id:item.id)
            case .reminder(let watchID): WatchResults(id:watchID)
            }
        } else { UniFeedback("当前无法查看这件物品的相关记录", systemImage:"lock") }
    }

    private func actions(_ item: MarketItem) -> some View {
        UniMenu {
            if item.editable {
                UniMenuOption("编辑物品", systemImage: "pencil") {
                    if canUseMenu(item) { editing = true }
                }
            }
            if item.mine {
                if mayDelete(item) {
                    UniMenuOption("删除物品", systemImage: "trash", role: .destructive) {
                        if canUseMenu(item) && mayDelete(item) { decision = Decision(item:item,status:"DELETE") }
                    }
                }
            } else {
                UniMenuOption("我的面交记录", systemImage:"calendar.badge.clock") {
                    if canUseMenu(item) { menuPage = .appointments }
                }
                UniMenuOption("相关咨询", systemImage:"bubble.left.and.bubble.right") {
                    if canUseMenu(item) { menuPage = .inquiries }
                }
                UniMenuOption("举报物品", systemImage: "flag") {
                    if canUseMenu(item) { report = true }
                }
            }
        } label: { UniBarGlyph(.more) }.disabled(busy).accessibilityLabel("物品选项")
    }

    private func mayDelete(_ item: MarketItem) -> Bool {
        item.canDelete(viewer:auth.profile?.id, checked:meetingLookupFinished, deal:agreement)
    }

    private func contact(_ item: MarketItem, deal: MarketMeeting?) {
        let visitor = identity, lifetime = presentation
        work {
            guard item.id == id, self.item?.id == id, self.item?.version == item.version,
                  self.item?.status == item.status, deal == nil || deal == agreement,
                  let inquiry = MarketInquiry(item:item,viewer:auth.profile?.id,meeting:deal) else {
                throw ToolIssue("物品或面交记录已变化，请重新获取商品后再联系。")
            }
            let thread = try await APIClient.shared.marketConversation(inquiry,expectedRevision:auth.authenticationRevision)
            guard identity == visitor, presentation == lifetime, phase == .active,
                  readFor == visitor, self.item?.id == id, self.item?.version == item.version,
                  self.item?.status == item.status, deal == nil || agreement == deal else { return }
            interaction = thread
        }
    }

    private func bottomBar(_ item: MarketItem) -> some View {
        // The edit action is also in the overflow menu. At large sizes, leave
        // the available width to the transaction and its current state.
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if item.status == "SOLD", let agreement, item.completedDeal(agreement,viewer:auth.profile?.id) {
                if !item.mine && CommunityMarks.shared.visible(item.saveMark,value:item.saveValue,revision:auth.authenticationRevision).on {
                    SaveListing(item:item) { problem = $0 }
                        .accessibilityIdentifier("market.product.save.\(item.id)")
                }
                meetingLink(agreement.canReceive ? "确认收货" : "面交记录")
                barButton(item.mine ? "联系买家" : "联系卖家",true) { contact(item,deal:agreement) }
            } else if item.status == "SOLD" && !meetingLookupFinished {
                if meetingLookupFailed {
                    meetingLink("面交记录")
                    barButton("重新核对",false) { reload += 1 }
                } else { UniBusy("核对成交记录").frame(maxWidth:.infinity,minHeight:45) }
            } else if item.mine {
                if item.editable, typeSize < .xxLarge {
                    Button("编辑") { editing = true }.buttonStyle(TactileButton()).frame(minWidth: 44, minHeight: 44)
                }
                if item.status == "RESERVED" {
                    barButton("取消预留",false) { decision = Decision(item:item,status:"LISTED") }
                    barButton("标记售出",true) { decision = Decision(item:item,status:"SOLD") }
                } else if item.active {
                    barButton("下架", false) { decision = Decision(item:item,status:"OFFLINE") }
                    barButton("标记售出", true) { decision = Decision(item:item,status:"SOLD") }
                } else if item.status == "OFFLINE" {
                    barButton("重新上架", true) { change(item, "LISTED") }
                    barButton("标记售出", false) { decision = Decision(item:item,status:"SOLD") }
                } else {
                    Text(item.stateName).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            } else {
                let mark = CommunityMarks.shared.visible(item.saveMark, value:item.saveValue, revision:auth.authenticationRevision)
                if item.active || mark.on {
                    SaveListing(item:item) { problem = $0 }
                        .accessibilityIdentifier("market.product.save.\(item.id)")
                }
                if let agreement, item.matchesMeeting(agreement) {
                    meetingLink(agreement.needsReply ? "回复提议" : "面交安排")
                } else if meetingLookupFailed {
                    meetingLink("面交记录")
                } else if item.status == "LISTED" {
                    barButton("约面交", false) { meeting = item }.disabled(!meetingLookupFinished)
                }
                if item.status == "LISTED" || (item.status == "RESERVED" && agreement?.status == "ACCEPTED") {
                    barButton(agreement != nil || item.status == "RESERVED" ? "联系卖家" : "感兴趣", true) {
                        contact(item,deal:item.status == "RESERVED" ? agreement : nil)
                    }
                } else if agreement == nil && !meetingLookupFailed {
                    UniNavigationLink { MarketBrowser(seller:item.seller) } label: {
                        barLabel("看看卖家在售物品", primary:false)
                    }.buttonStyle(TactileButton())
                }
            }
        }
        .disabled(busy)
        .opacity(busy ? 0 : 1)
        .accessibilityHidden(busy)
        .overlay {
            if busy {
                UniBusy("正在处理").tint(UniColor.link).foregroundStyle(UniColor.secondary)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(UniColor.surface)
        .overlay(alignment: .top) { Rectangle().fill(UniColor.mist).frame(height: 0.5) }
    }

    private func meetingLink(_ title: String) -> some View {
        UniNavigationLink { MeetingList(itemID:id) } label: {
            barLabel(title, primary:false)
        }.buttonStyle(TactileButton())
    }

    private func barButton(_ text: String, _ primary: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            barLabel(text, primary:primary)
        }.buttonStyle(TactileButton())
    }

    private func barLabel(_ text: String, primary: Bool) -> some View {
        Text(text).uniFont(15, weight: .semibold)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(primary ? Color.white : UniColor.ink)
            .background(primary ? UniColor.actionFill : UniColor.paper,
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
    }

    private func work(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy, phase == .active, readFor == identity else { return }
        let visitor = identity, token = UUID()
        self.operation = token
        Task {
            defer { if self.operation == token { self.operation = nil } }
            guard identity == visitor, readFor == visitor, self.operation == token, phase == .active else { return }
            do { try await operation() }
            catch { if self.operation == token, phase == .active, identity == visitor, readFor == visitor {
                problem = error.localizedDescription
            } }
        }
    }

    private func update(_ result: MarketItem) {
        fetchID = UUID()
        index = 0
        item = result
        agreement = nil
        meetingLookupFinished = false
        NotificationCenter.default.post(name: .marketChanged, object: result.id)
    }

    private func change(_ item: MarketItem, _ status: String) {
        decision = nil
        let visitor = identity, lifetime = presentation
        guard item.id == id, item.mine, item.seller.id == auth.profile?.id,
              item.version == self.item?.version, item.status == self.item?.status else {
            problem = "商品已更新，请重新核对后再操作。"
            return
        }
        work {
            guard self.item?.version == item.version, self.item?.id == item.id else { return }
            if status == "DELETE" {
                guard mayDelete(item) else { return }
                try await APIClient.shared.deleteMarketItem(item.id,version:item.version)
                guard phase == .active, identity == visitor, presentation == lifetime, readFor == visitor,
                      self.item?.id == item.id, self.item?.version == item.version else { return }
                NotificationCenter.default.post(name: .marketChanged, object: id)
                dismiss()
            } else {
                let next = try await APIClient.shared.changeSale(item, to:status)
                guard phase == .active, identity == visitor, presentation == lifetime, readFor == visitor,
                      next.id == item.id, next.seller.id == item.seller.id, next.mine,
                      self.item?.version == item.version else { return }
                update(next)
            }
        }
    }

    private func load() async {
        guard phase == .active, auth.isAuthenticated, let viewer = auth.profile?.id, !Task.isCancelled else { return }
        let request = UUID()
        let revision = auth.authenticationRevision
        let visitor = identity
        let read = CommunityMarks.shared.startRead()
        fetchID = request
        error = nil
        decision = nil
        agreement = nil
        meetingLookupFinished = false
        meetingLookupFailed = false
        do {
            let result = try await APIClient.shared.marketItem(id)
            guard result.id == id, result.mine == (result.seller.id == viewer) else { throw URLError(.cannotParseResponse) }
            if fetchID == request, !Task.isCancelled, revision == auth.authenticationRevision, visitor == identity {
                readFor=visitor
                checkAfterUnsave = nil
                CommunityMarks.shared.accept(result.saveMark,value:result.saveValue,revision:revision,read:read)
                index = min(index,max(0,result.photos.count - 1))
                item = result
                guard result.meetingLookup != nil else { return }
                do {
                    let exchange = try await result.currentMeeting(viewer:viewer) { mode,cursor in
                        guard request == fetchID, identity == visitor, phase == .active else { throw CancellationError() }
                        return try await APIClient.shared.marketMeetings(mode, itemID:result.id, cursor:cursor)
                    }
                    guard request == fetchID, !Task.isCancelled, identity == visitor else { return }
                    agreement = exchange
                    meetingLookupFinished = true
                } catch {
                    guard request == fetchID, !Task.isCancelled, identity == visitor else { return }
                    meetingLookupFailed = true
                    agreement = nil
                }
            }
        } catch let issue {
            if fetchID == request, !Task.isCancelled, visitor == identity {
                clearProduct()
                if checkAfterUnsave == visitor, MarketItem.lostAccess(issue) {
                    checkAfterUnsave = nil
                    if let lostAccess { lostAccess() }
                    else { dismiss() }
                    return
                }
                error = issue.localizedDescription
            }
        }
    }
}
