import SwiftUI
import UniPOCore
import UniPOUI

struct ExchangeHub: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var refreshingSummary = UUID()
    @State private var loadedScope = ""
    private var scope: String { "\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(filter)" }
    @State private var inventory = CommunityList<MarketItem>()
    @State private var total: ExchangeSummary?
    @State private var filter = "全部"
    @State private var problem: String?
    @State private var compose = false
    @State private var reload = 0
    private let filters = ["全部", "在售", "已预留", "已下架", "已售"]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                stats
                let stacked = typeSize >= .xxLarge
                let links = stacked
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 8))
                links {
                    UniNavigationLink { MarketBrowser(mode: "favorites") } label: {
                        shortcut(total.map { "收藏 \($0.favorites)" } ?? "我的收藏", icon: "bookmark")
                    }.accessibilityIdentifier("market.favorites")
                    if !stacked { Spacer(minLength: 0) }
                    UniNavigationLink { MeetingList() } label: { shortcut("面交记录", icon: "clock") }
                    if !stacked { Spacer(minLength: 0) }
                    UniNavigationLink { SourceInbox(type: "MARKET") } label: { shortcut("咨询", icon: "bubble.left") }
                }
                .padding(.horizontal, 18).padding(.vertical, 6)
                .buttonStyle(TactileButton(scale: 0.98))
                Divider()
                HStack {
                    Text("我发布的").font(.title3.bold())
                    Spacer()
                    Button { compose = true } label: {
                        Label("发布闲置", systemImage: "plus").font(.subheadline.weight(.semibold))
                            .foregroundStyle(UniColor.link).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(TactileButton())
                }.padding(.horizontal, 17).padding(.top, 9)
                StripPicker(labels: filters, selected: filter, tint: UniColor.link, textOnly: true) { filter = $0 }
                ForEach(inventory.rows) { item in InventoryRow(item: item) }
                CommunityFooter(page: inventory, empty: "没有符合条件的闲置", icon: "shippingbox") { await load($0) }
            }.padding(.bottom, 28)
        }
        .navigationTitle("我的闲置").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $compose) { NavigationStack { MarketEditor(ownSheet: true) } }
        .task(id: "\(scope):\(reload)") {
            let changed = loadedScope != scope
            loadedScope = scope
            await load(false, clear: changed)
        }
        .onChange(of:auth.authenticationRevision) { _, _ in
            inventory.clear(); total=nil; problem=nil; refreshingSummary=UUID(); compose=false
        }
        .onReceive(NotificationCenter.default.publisher(for: .marketChanged)) { _ in reload += 1 }
        .onReceive(NotificationCenter.default.publisher(for:.communityConfirmation)) { note in
            if let event = note.object as? CommunityConfirmation, event.revision == auth.authenticationRevision,
               case .listing = event.mark { Task { await updateSummary() } }
        }
        .refreshable { await load(false) }
    }

    private func shortcut(_ label: String, icon: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).foregroundStyle(UniColor.link)
            Text(label).foregroundStyle(UniColor.inkSoft)
        }.font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
    }

    private var stats: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
        return VStack(alignment: .leading, spacing: 13) {
            Text("面交安排").font(.title3.bold()).foregroundStyle(UniColor.ink).accessibilityAddTraits(.isHeader)
            layout {
                task("待答复", "reply", total?.needsReply)
                if !stacked { UniColor.mist.frame(width: 1, height: 26) }
                task("待见面", "handover", total?.toMeet)
                if !stacked { UniColor.mist.frame(width: 1, height: 26) }
                task("待收货", "receive", total?.toReceive)
            }
            if let problem {
                Button { reload += 1 } label: {
                    Label(problem, systemImage: "arrow.clockwise").font(.footnote).frame(minHeight: 44)
                }.buttonStyle(TactileButton())
            }
            Divider()
        }
        .padding(.horizontal, 18).padding(.top, 14)
    }

    private func task(_ label: String, _ type: String, _ value: Int?) -> some View {
        UniNavigationLink { MeetingList(mode: type) } label: {
            VStack(spacing: 4) {
                Text(value.map(String.init) ?? "–").font(.title2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle((value ?? 0) > 0 ? UniColor.link : UniColor.ink)
                    .contentTransition(reduced ? .identity : .numericText())
                    .animation(reduced ? nil : UniMotion.feedback, value: value)
                Text(label).font(.footnote).foregroundStyle(UniColor.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 50, alignment: typeSize.isAccessibilitySize ? .leading : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton())
        .accessibilityLabel(label)
        .accessibilityValue(value.map(String.init) ?? "正在读取")
    }

    private func load(_ more: Bool, clear: Bool = false) async {
        let status = ["在售": "LISTED", "已预留": "RESERVED", "已下架": "OFFLINE", "已售": "SOLD"][filter]
        await inventory.reload(clear:clear,more:more,preservingWindow:!clear) { cursor in
            try await APIClient.shared.marketItems(mode: "mine", status: status, cursor: cursor)
        }
        guard !more, !Task.isCancelled else { return }
        await updateSummary()
    }

    private func updateSummary() async {
        let key = UUID()
        refreshingSummary = key
        let revision = auth.authenticationRevision
        do {
            let new = try await APIClient.shared.exchangeSummary()
            if !Task.isCancelled, revision == auth.authenticationRevision, key == refreshingSummary {
                total = new
                problem = nil
            }
        } catch {
            if !Task.isCancelled, revision == auth.authenticationRevision, key == refreshingSummary {
                problem = "安排加载失败，点此重试"
            }
        }
    }
}

private struct InventoryRow: View {
    let item: MarketItem
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirm: String?
    @State private var edit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            UniNavigationLink { MarketProduct(id: item.id, initial: item) } label: {
                HStack(spacing: 13) {
                    if let photo = item.photos.first {
                        CampusPhotoView(id: photo.id, pixels: 360).frame(width: 82, height: 82)
                            .clipShape(RoundedRectangle(cornerRadius: 13))
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(item.title).font(.headline).lineLimit(2)
                        Text(CampusMoney.price(item.priceCents)).font(.headline).foregroundStyle(ExchangeColor.coral)
                        Text("\(item.stateName)  ·  \(item.favoriteCount) 人收藏").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                }.contentShape(Rectangle()).multilineTextAlignment(.leading)
            }
            .buttonStyle(TactileButton(scale: 0.99))
            .accessibilityIdentifier("market.inventory.\(item.id)")
            Label(item.handover + "  ·  " + item.location,systemImage:"mappin.and.ellipse")
                .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            let actions = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8)) : AnyLayout(HStackLayout(spacing:10))
            actions {
                UniNavigationLink("查看咨询") { SourceInbox(type: "MARKET",id:item.id) }.frame(maxWidth:.infinity,minHeight:40)
                UniNavigationLink("面交记录") { MeetingList(itemID:item.id) }.frame(maxWidth:.infinity,minHeight:40)
                if item.editable { Button("编辑物品") { edit=true }.frame(maxWidth:.infinity,minHeight:40) }
            }.font(.subheadline.weight(.medium)).buttonStyle(TactileButton()).disabled(busy)
            if item.active || item.status == "OFFLINE" {
                actions {
                    if item.status == "OFFLINE" {
                        Button { change("LISTED") } label: { Text("重新上架").frame(maxWidth:.infinity,minHeight:32) }
                            .buttonStyle(UniAction(primary:true)).tint(ExchangeColor.green)
                    } else {
                        Button { confirm = item.status == "RESERVED" ? "LISTED" : "OFFLINE" } label: {
                            Text(item.status == "RESERVED" ? "取消预留" : "下架").frame(maxWidth:.infinity,minHeight:32)
                        }
                    }
                    Button { confirm="SOLD" } label: { Text("标记售出").frame(maxWidth:.infinity,minHeight:32) }
                    if busy { UniBusy() }
                }.disabled(busy).font(.subheadline.bold()).buttonStyle(UniAction())
            }
            if let error { Text(error).font(.footnote).foregroundStyle(UniColor.danger) }
            Divider()
        }
        .padding(.horizontal, 16).padding(.top, 13)
        .onChange(of:item.version) { _, _ in confirm=nil; error=nil }
        .uniConfirmationDialog(item.saleNotice(confirm ?? ""),
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible, presenting: confirm) { status in
            Button(status == "SOLD" ? "确认售出" : (status == "LISTED" ? "取消预留" : "确认下架"), role: .destructive) { change(status) }
            Button("取消", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $edit) { NavigationStack { MarketEditor(item: item, ownSheet: true) } }
    }

    private func change(_ status: String) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                _ = try await APIClient.shared.changeSale(item, to: status)
                NotificationCenter.default.post(name: .marketChanged, object: item.id)
            } catch let issue { error = issue.localizedDescription }
        }
    }
}
