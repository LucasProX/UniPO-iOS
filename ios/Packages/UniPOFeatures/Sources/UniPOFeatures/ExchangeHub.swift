import SwiftUI
import UniPOCore
import UniPOUI

struct ExchangeHub: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loadedScope = ""
    private var scope: String { "\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(filter)" }
    @State private var inventory = CommunityList<MarketItem>()
    @State private var filter = "全部"
    @State private var compose = false
    @State private var reload = 0
    private let filters = ["全部", "在售", "已下架", "已售"]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                let stacked = typeSize >= .xxLarge
                let links = stacked
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 8))
                links {
                    UniNavigationLink { MarketBrowser(mode: "favorites") } label: {
                        shortcut("我的收藏", icon: "bookmark")
                    }.accessibilityIdentifier("market.favorites")
                    if !stacked { Spacer(minLength: 0) }
                    UniNavigationLink { SourceInbox(type: "MARKET") } label: {
                        shortcut("闲置咨询", icon: "bubble.left")
                    }.accessibilityIdentifier("market.inquiries")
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
            inventory.clear(); compose=false
        }
        .onReceive(NotificationCenter.default.publisher(for: .marketChanged)) { _ in reload += 1 }
        .refreshable { await load(false) }
    }

    private func shortcut(_ label: String, icon: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).foregroundStyle(UniColor.link)
            Text(label).foregroundStyle(UniColor.inkSoft)
        }.font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
    }

    private func load(_ more: Bool, clear: Bool = false) async {
        let status = ["在售": "LISTED", "已下架": "OFFLINE", "已售": "SOLD"][filter]
        await inventory.reload(clear:clear,more:more,preservingWindow:!clear) { cursor in
            try await APIClient.shared.marketItems(mode: "mine", status: status, cursor: cursor)
        }
    }
}

private struct InventoryRow: View {
    let item: MarketItem
    @State private var busy = false
    @State private var error: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AuthStore.self) private var auth
    @State private var confirm: ListingChange?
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
            if item.location != "校内" && !item.location.isEmpty {
                Label(item.location,systemImage:"mappin.and.ellipse")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            let actions = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:8)) : AnyLayout(HStackLayout(spacing:10))
            actions {
                UniNavigationLink("查看咨询") { SourceInbox(type: "MARKET",id:item.id) }.frame(maxWidth:.infinity,minHeight:44)
                if item.editable { Button("编辑物品") { edit=true }.frame(maxWidth:.infinity,minHeight:44) }
            }.font(.subheadline.weight(.medium)).buttonStyle(TactileButton()).disabled(busy)
            if item.active || item.status == "OFFLINE" {
                actions {
                    if item.status == "OFFLINE" || item.status == "RESERVED" {
                        Button {
                            if item.status == "RESERVED" { confirm = .relist }
                            else { change(.relist) }
                        } label: { Text("重新上架").frame(maxWidth:.infinity,minHeight:32) }
                            .buttonStyle(UniAction(primary:true))
                    } else {
                        Button { confirm = .takeDown } label: { Text("下架").frame(maxWidth:.infinity,minHeight:32) }
                    }
                    Button { confirm = .sell } label: { Text("标记售出").frame(maxWidth:.infinity,minHeight:32) }
                    if busy { UniBusy() }
                }.disabled(busy).font(.subheadline.bold()).buttonStyle(UniAction())
            }
            if let error { Text(error).font(.footnote).foregroundStyle(UniColor.danger) }
            Divider()
        }
        .padding(.horizontal, 16).padding(.top, 13)
        .onChange(of:item.version) { _, _ in confirm=nil; error=nil }
        .uniConfirmationDialog(confirm?.prompt(for:item) ?? "",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible, presenting: confirm) { action in
            Button(action.label, role: .destructive) { change(action) }
            Button("取消", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $edit) { NavigationStack { MarketEditor(item: item, ownSheet: true) } }
    }

    private func change(_ action: ListingChange) {
        guard !busy, action.allowed(for:item, viewer:auth.profile?.id) else { return }
        let revision = auth.authenticationRevision
        busy = true
        error = nil
        Task {
            defer { busy = false }
            guard revision == auth.authenticationRevision else { return }
            do {
                _ = try await APIClient.shared.changeSale(item, to:action.rawValue, viewer:auth.profile?.id, expectedRevision:revision)
                guard revision == auth.authenticationRevision else { return }
                NotificationCenter.default.post(name: .marketChanged, object: item.id)
            } catch let issue {
                if revision == auth.authenticationRevision { error = issue.localizedDescription }
            }
        }
    }
}
