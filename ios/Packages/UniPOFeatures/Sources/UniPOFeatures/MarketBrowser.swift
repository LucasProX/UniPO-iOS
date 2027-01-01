import SwiftUI
import UniPOCore
import UniPOUI

struct MarketBrowser: View {
    var mode = "all"
    var seller: CampusPerson?
    @Environment(\.dynamicTypeSize) private var size
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var flight
    @State private var saveError: String?
    @State private var selectedFavorite: Int64?
    @State private var page = CommunityList<MarketItem>()
    @State private var text = ""
    @State private var searchFold: CGFloat = 0
    @State private var listMode = false
    @State private var viewportWidth: CGFloat = 0
    @State private var firstPair: Int64?
    @State private var category = "全部"
    @State private var condition = ""
    @State private var cap = ""
    @State private var sort = "new"
    @State private var showFilters = false
    @State private var compose = false
    @State private var refresh = 0
    @State private var watches = MarketWatchStore()
    @State private var adding = false
    @State private var settled: String?

    init(mode: String = "all", seller: CampusPerson? = nil, initial: MarketCriteria = .init()) {
        self.mode = mode
        self.seller = seller
        _text = State(initialValue:initial.text)
        _category = State(initialValue:initial.category.isEmpty ? "全部" : initial.category)
        _condition = State(initialValue:initial.condition)
        _cap = State(initialValue:initial.maxCents.map(CampusMoney.amount) ?? "")
    }

    private var terms: MarketCriteria {
        MarketCriteria(text:text,category:category,condition:condition,maxCents:CampusMoney.cents(cap))
    }
    private var available: Bool { seller == nil && mode == "all" }
    private var maySave: Bool { available && terms.valid && settled == key && page.error == nil }
    private var board: MarketWatchBoard? { watches.board(for:auth.authenticationRevision) }
    private var existing: MarketWatch? { board?.items.first { terms.sameWatch(as:$0.criteria) } }
    private var wide: Bool { (page.rows.count == 1 && page.cursor == nil) || size >= .xxLarge }
    private func reset() {
        text = ""; category = "全部"; cap = ""; sort = "new"; condition = ""
    }

    private var title: String {
        if let seller { return seller.nickname + "的闲置" }
        return mode == "favorites" ? "收藏的闲置" : "跳蚤市场"
    }
    private var key: String { "\(text)\t\(category)\t\(condition)\t\(cap)\t\(sort)\t\(refresh)" }
    private var filtered: Bool { !condition.isEmpty || !cap.isEmpty || sort != "new" }
    private var blank: String {
        if !text.isEmpty || category != "全部" || filtered { return "没有符合条件的物品" }
        return mode == "favorites" ? "还没有收藏物品" : "这里还没有闲置物品"
    }

    var body: some View {
        VStack(spacing: 0) {
            searchAndLayout
            StripPicker(labels: ["全部"] + MarketItem.categories, selected: category, tint: UniColor.link, textOnly: true) { category = $0 }
            if filtered || maySave && !page.rows.isEmpty { summary }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(pairs) { pair in
                        marketRow(pair).id(pair.id)
                    }
                    if maySave && page.fetched && !page.loading && page.rows.isEmpty {
                        noMatches
                    } else {
                        CommunityFooter(page: page, empty: blank, icon: "bag") { await load($0) }
                            .padding(.vertical, 14)
                    }
                }
                .padding(.bottom, 22)
                .scrollTargetLayout()
                .uniTrackSearch($searchFold)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
            .scrollPosition(id: $firstPair, anchor: .top)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await load(false); if available { await watches.refresh(auth) } }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .uniNavigationDestination(item:$selectedFavorite) { id in
            MarketProduct(id:id, lostAccess:{
                guard selectedFavorite == id else { return }
                selectedFavorite = nil
                saveError = "已取消收藏，该物品已不再向你展示。"
            })
                .listingZoom(id:id, space:flight, reduce:reduced)
        }
        .toolbar {
            if mode == "all" && seller == nil {
                UniTopGroup(placement: .topBarTrailing) {
                    UniNavigationLink { MarketWatchCenter() } label: {
                        Image(systemName:"bell").foregroundStyle(UniColor.ink)
                            .overlay(alignment:.topTrailing) {
                                if (board?.changes ?? 0) > 0 { Circle().fill(UniColor.danger).frame(width:8,height:8).offset(x:2,y:-1) }
                            }
                    }.accessibilityLabel("找物提醒").accessibilityValue((board?.changes ?? 0) > 0 ? "有更新" : "")
                    UniNavigationLink { ExchangeHub() } label: {
                        Image(systemName: "shippingbox").foregroundStyle(UniColor.ink)
                    }.accessibilityLabel("我的闲置").accessibilityIdentifier("market.mine")
                    Button { compose = true } label: {
                        Text("发布").font(.subheadline.bold()).foregroundStyle(UniColor.link)
                    }
                }
            }
        }
        .task(id:auth.authenticationRevision) {
            if available { await watches.refresh(auth) }
        }
        .fullScreenCover(isPresented:$adding) { WatchEditor(terms:terms) }
        .onReceive(NotificationCenter.default.publisher(for:.watchListChanged)) { _ in
            if available { Task { await watches.refresh(auth) } }
        }
        .task(id: key) {
            if !text.isEmpty {
                do { try await Task.sleep(nanoseconds: 260_000_000) } catch { return }
            }
            let request = key
            await load(false, clear: true)
            if key == request && !Task.isCancelled { settled = request }
        }
        .onReceive(NotificationCenter.default.publisher(for: .marketChanged)) { _ in refresh += 1 }
        .onReceive(NotificationCenter.default.publisher(for:.communityConfirmation)) { note in
            guard let event = note.object as? CommunityConfirmation,
                  event.revision == auth.authenticationRevision, mode == "favorites",
                  case .listing(let id) = event.mark else { return }
            if !event.value.on { page.remove(id) }
        }
        .channelAlert($saveError)
        .fullScreenCover(isPresented: $showFilters) {
            MarketFilters(condition: $condition, cap: $cap, sort: $sort)

        }
        .fullScreenCover(isPresented: $compose) { NavigationStack { MarketEditor(ownSheet: true) } }
    }

    private var rows: Bool { listMode && !wide }
    private var orderTitle: String {
        switch sort {
        case "low": return "低价优先"
        case "high": return "高价优先"
        default: return "最近上新"
        }
    }

    private var searchAndLayout: some View {
        HStack(spacing: 3) {
            UniSearchField(text: $text, prompt: "搜索教材、耳机、自行车",
                           fold: searchFold, caption: orderTitle)
            if !wide && page.rows.count > 1 {
                Button {
                    withAnimation(reduced ? nil : UniMotion.expand) { listMode.toggle() }
                } label: {
                    ListingLayoutMark(list: listMode)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(listMode ? "切换到双列" : "切换到列表")
                .accessibilityValue(listMode ? "列表" : "双列")
                .accessibilityIdentifier("market.layout")
            }
            Button { showFilters = true } label: {
                Image(systemName: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                    .font(.title3).foregroundStyle(filtered ? UniColor.link : UniColor.ink)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("筛选与排序")
        }
        .buttonStyle(TactileButton()).padding(.leading, 14).padding(.trailing, 8)
    }

    /// Only the arrangement changes. Each listing keeps the same mounted
    /// image, navigation source, save button and accessibility identity.
    private struct Pair: Identifiable {
        let id: Int64
        let items: [MarketItem]
    }
    private var pairs: [Pair] {
        let items = page.rows
        return stride(from: 0, to: items.count, by: 2).map { index in
            Pair(id: items[index].id, items: Array(items[index..<min(index + 2, items.count)]))
        }
    }

    private func marketRow(_ pair: Pair) -> some View {
        let stacked = rows || wide
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: rows ? 16 : 21))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            ForEach(pair.items) { item in
                listing(item)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .modifier(ListingArc(progress: !reduced && rows && item.id != pair.id ? 1 : 0))
            }
            if !stacked && pair.items.count == 1 {
                Color.clear.frame(maxWidth: .infinity).frame(height: 1).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 10).padding(.bottom, rows ? 6 : 11)
    }

    private func product(_ item: MarketItem) -> some View {
        let column: CGFloat? = !wide && viewportWidth > 100 ? (viewportWidth - 42) / 2 : nil
        return ProductTile(item: item, wide: wide, compactRow: rows, columnWidth: column)
            .padding(rows ? 10 : 0)
            .background {
                Color.clear.uniInsetCard(.neutral, radius: 21).opacity(rows ? 1 : 0)
            }
            .listingSource(id: item.id, space: flight, reduce: reduced)
    }

    private func listing(_ item: MarketItem) -> some View {
        ZStack(alignment: .topTrailing) {
            if mode == "favorites" {
                // Removing the row must not pop a buyer who can still see the sold item.
                Button { selectedFavorite = item.id } label: {
                    product(item)
                }.buttonStyle(TactileButton(scale: 0.987))
                .accessibilityIdentifier("market.saved.\(item.id)")
            } else {
                UniNavigationLink {
                    MarketProduct(id: item.id, initial: item)
                        .listingZoom(id:item.id, space:flight, reduce:reduced)
                } label: {
                    product(item)
                }.buttonStyle(TactileButton(scale: 0.987))
                .accessibilityIdentifier("market.listing.\(item.id)")
            }
            if !item.mine && (item.status == "LISTED" || item.favorite) {
                SaveListing(item: item, onImage: true) { saveError = $0 }
                    .accessibilityIdentifier("market.tile.save.\(item.id)")
                    .padding(2)
            }
        }
    }

    private var noMatches: some View {
        VStack(spacing:14) {
            Image(systemName:"bag").font(.system(size:34,weight:.light)).foregroundStyle(UniColor.link).frame(width:54,height:54).accessibilityHidden(true)
            Text(terms.text.isEmpty ? "暂时没有符合条件的闲置" : "暂时没找到「\(terms.text)」")
                .font(.title3.bold()).lineLimit(3)
            Text(existing == nil ? "保存筛选条件，有合适的新上架或降价物品时在市场里提醒你。" :
                    "已保存这次筛选。下次逛市场时，点铃铛查看更新。")
                .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth:264)
            saveSearch.buttonStyle(UniAction(primary:true)).buttonBorderShape(.capsule).controlSize(.large)
            Button("清空筛选") { reset() }.foregroundStyle(.secondary)
        }.multilineTextAlignment(.center).padding(28)
    }

    @ViewBuilder private var saveSearch: some View {
        if let existing {
            UniNavigationLink { WatchResults(id:existing.id) } label: {
                Label(page.rows.isEmpty ? "查看找物提醒" : "已在留意",systemImage:"bell.fill")
            }
        } else {
            Button { adding = true } label: { Label("帮我留意",systemImage:"bell.badge") }
        }
    }

    private var summary: some View {
        HStack {
            Text([condition, cap.isEmpty ? "" : "不超过 ¥" + cap, sort == "low" ? "低价优先" : sort == "high" ? "高价优先" : ""]
                .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(ExchangeColor.coral)
            Spacer()
            if filtered { Button("重置") { condition = ""; cap = ""; sort = "new" }.font(.caption) }
            if maySave && !page.rows.isEmpty { saveSearch.font(.subheadline.weight(.medium)).frame(minHeight:42) }
        }.padding(.horizontal, 17).padding(.bottom, 5)
    }

    private func load(_ more: Bool, clear: Bool = false) async {
        let revision = auth.authenticationRevision
        let read = CommunityMarks.shared.startRead()
        let requested = key
        await page.reload(clear: clear, more: more) { cursor in
            let snapshot = try await APIClient.shared.marketItems(mode: mode, sellerID: seller?.id,
                category: category == "全部" ? nil : category, condition: condition.isEmpty ? nil : condition,
                maxCents: CampusMoney.cents(cap), sort: sort,
                text: text.trimmingCharacters(in: .whitespacesAndNewlines), cursor: cursor)
            guard !Task.isCancelled, key == requested, revision == auth.authenticationRevision else { throw CancellationError() }
            for item in snapshot.items {
                CommunityMarks.shared.accept(item.saveMark,value:item.saveValue,revision:revision,read:read)
            }
            return snapshot
        }
    }
}

/// A price is read as one value, even when the currency sign sits on its own baseline.
struct ListingPrice: View {
    let item: MarketItem
    var detail = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .lastTextBaseline, spacing: detail ? 10 : 6) {
                current
                original
            }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 3) {
                current.minimumScaleFactor(0.65)
                original
            }
        }
    }

    private var current: some View {
        HStack(alignment: .lastTextBaseline, spacing: 1) {
            if item.priceCents > 0 {
                Text("¥").uniFont(detail ? 20 : 14, weight: .semibold)
                Text(CampusMoney.amount(item.priceCents))
                    .uniFont(detail ? 35 : 21, weight: .bold).monospacedDigit()
            } else {
                Text("免费送").uniFont(detail ? 28 : 18, weight: .semibold)
            }
        }
        .foregroundStyle(UniColor.ink).lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CampusMoney.price(item.priceCents))
    }

    @ViewBuilder private var original: some View {
        if let value = item.discountedFrom {
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                if detail { Text("原价") }
                Text("¥" + CampusMoney.amount(value)).strikethrough()
            }
            .font(detail ? .subheadline : .caption).foregroundStyle(UniColor.tertiary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("原价 ¥" + CampusMoney.amount(value))
        }
    }
}

/// The second item in each pair takes a small arc perpendicular to the
/// layout transition. The displacement is zero at both resting positions.
private struct ListingArc: ViewModifier, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        let displacement = sin(min(1, max(0, progress)) * .pi)
        return content.offset(x: -10 * displacement, y: -19 * displacement)
    }
}

private struct ListingLayoutMark: View {
    let list: Bool
    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { _ in
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2.2).frame(width: list ? 8 : 5, height: list ? 8 : 5)
                    RoundedRectangle(cornerRadius: 2.2).frame(width: list ? 8 : 11, height: list ? 8 : 2.3)
                }
            }
        }
        .foregroundStyle(UniColor.inkSoft).accessibilityHidden(true)
    }
}

struct ProductTile: View {
    let item: MarketItem
    var wide = false
    var compactRow = false
    var columnWidth: CGFloat? = nil
    var reason: String? = nil
    var unread = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let layout = compactRow ? AnyLayout(HStackLayout(alignment: .top, spacing: 13))
                                : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        return layout {
            cover.frame(width: compactRow ? min(112, columnWidth ?? 112) : columnWidth)
            VStack(alignment: .leading, spacing: 5) {
                ListingPrice(item: item)
                    .padding(.trailing, compactRow && !item.mine && (item.status == "LISTED" || item.favorite) ? 38 : 0)
                    .frame(minHeight: compactRow ? 33 : 0, alignment: .leading)
                Text(item.title).uniFont(wide ? 18 : 15, weight: .medium)
                    .foregroundStyle(UniColor.ink)
                    .lineLimit(wide ? 4 : 2, reservesSpace: !wide && !compactRow)
                    .fixedSize(horizontal: false, vertical: true)
                if (wide || compactRow) && !item.description.isEmpty {
                    Text(item.description).font(.subheadline).foregroundStyle(UniColor.secondary)
                        .lineLimit(compactRow ? 1 : 3)
                }
                byline.padding(.top, 2)
            }.padding(.horizontal, 2)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    private var cover: some View {
        UniColor.paper
            .aspectRatio(wide ? 1.44 : 1, contentMode: .fit)
            .overlay {
                if let photo = item.photos.first { CampusPhotoView(id: photo.id) }
                else { Image(systemName: "bag").font(.title).foregroundStyle(UniColor.tertiary) }
            }
            .overlay(alignment: .topLeading) {
                if item.status != "LISTED" {
                    Text(item.stateName).font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Color.black.opacity(solid ? 1 : 0.72), in: Capsule()).padding(8)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let reason {
                    Text(reason).font(.caption.bold()).foregroundStyle(unread ? UniColor.actionInk : Color.white)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(unread ? UniColor.actionFill : Color.black.opacity(solid ? 1 : 0.72), in: Capsule())
                        .padding(8)
                } else if !type.isAccessibilitySize && !item.photos.isEmpty {
                    HStack(spacing: 5) {
                        Text(item.condition)
                        Spacer(minLength: 0)
                        if item.photos.count > 1 {
                            Label(String(item.photos.count), systemImage: "photo.on.rectangle")
                                .accessibilityLabel("共 \(item.photos.count) 张图")
                        }
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(.white)
                    .padding(.horizontal, 11).padding(.bottom, 9).padding(.top, solid ? 8 : 22)
                    .background(LinearGradient(colors: [solid ? .black : .clear, .black.opacity(solid ? 1 : 0.77)],
                                               startPoint: .top, endPoint: .bottom))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private var byline: some View {
        let stacked = type.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 5))
        return layout {
            HStack(spacing: 5) {
                UniAvatar(url: item.seller.avatarUrl, name: item.seller.nickname, size: wide ? 24 : 19, shape: .circle)
                    .accessibilityHidden(true)
                Text(item.seller.nickname).lineLimit(stacked ? nil : 1)
            }
            if !stacked { Spacer(minLength: 0) }
            let includeCondition = reason != nil || item.photos.isEmpty || stacked
            Text((includeCondition ? item.condition + " · " : "") + item.location)
                .lineLimit(stacked ? nil : 1).foregroundStyle(UniColor.tertiary)
        }
        .font(wide ? .footnote : .caption).foregroundStyle(UniColor.secondary)
    }
}

private struct MarketFilters: View {
    @Binding var condition: String
    @Binding var cap: String
    @Binding var sort: String
    @Environment(\.dismiss) private var dismiss
    @State private var selectedCondition = ""
    @State private var maxPrice = ""
    @State private var order = "new"

    var body: some View {
        NavigationStack {
            UniEditor {
                Section("排序") {
                    UniChoiceBar("价格排序", selection: $order, [("new","最新"),("low","低价优先"),("high","高价优先")])
                }
                Section("成色和预算") {
                    UniSelectionField("成色", selection: $selectedCondition,
                                      [("", "不限")] + MarketItem.conditions.map { ($0, $0) }, inline: true)
                    HStack {
                        Text("最高价")
                        TextField("不限", text: $maxPrice).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        Text("元")
                    }
                    Toggle("只看免费赠送", isOn: Binding(
                        get: { CampusMoney.cents(maxPrice) == 0 },
                        set: { maxPrice = $0 ? "0" : "" }
                    ))
                    if !maxPrice.isEmpty && CampusMoney.cents(maxPrice) == nil {
                        Text("最多两位小数，最高 100000 元").font(.footnote).foregroundStyle(UniColor.danger)
                    }
                }
                Button("重置所有条件") { selectedCondition = ""; maxPrice = ""; order = "new" }
            }
            .navigationTitle("筛选与排序").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                UniTopItem(placement: .confirmationAction) {
                    Button("应用") { condition = selectedCondition; cap = maxPrice; sort = order; dismiss() }
                        .disabled(!maxPrice.isEmpty && CampusMoney.cents(maxPrice) == nil)
                }
            }
            .onAppear { selectedCondition = condition; maxPrice = cap; order = sort }
        }
    }
}
