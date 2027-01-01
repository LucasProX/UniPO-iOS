import SwiftUI
import UniPOCore
import UniPOUI

struct MarketWatchCenter: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var scene
    @State private var store = MarketWatchStore()
    @State private var pending: MarketWatch?
    @State private var problem: String?
    @State private var busy = false

    private var board: MarketWatchBoard? { store.board(for:auth.authenticationRevision) }

    var body: some View {
        Group {
            if let board {
                List {
                    Section {
                        HStack(spacing:12) {
                            VStack(alignment:.leading,spacing:7) {
                                Text(header(board)).font(.title2.bold()).contentTransition(.numericText())
                                Text(board.items.isEmpty ? "保存筛选，或给喜欢的物品设个目标价。" : "只看同校在售物品，下拉刷新。不会发系统通知。")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength:0)
                            Image(systemName:"bag").font(.system(size:34,weight:.light)).foregroundStyle(UniColor.link).frame(width:54,height:54).accessibilityHidden(true)
                        }.padding(.vertical,12)
                    }.listRowSeparator(.hidden)
                    if board.items.isEmpty {
                        Section("试着从这些条件开始") {
                            UniNavigationLink { MarketBrowser(initial:.init(category:"教材书籍",maxCents:3000)) } label: {
                                Label("找一本教材 · 30 元以内",systemImage:"book")
                            }
                            UniNavigationLink { MarketBrowser(initial:.init(maxCents:0)) } label: {
                                Label("免费送",systemImage:"tag")
                            }
                            UniNavigationLink { MarketBrowser() } label: { Label("自己设条件",systemImage:"slider.horizontal.3") }
                        }
                    } else {
                        Section {
                            ForEach(board.sorted) { watch in
                                UniNavigationLink { WatchResults(id:watch.id) } label: { line(watch) }
                                    .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                                        Button("移除",systemImage:"trash",role:.destructive) { pending = watch }
                                    }
                            }
                        } footer: {
                            Text("已保存 \(board.items.count) / \(board.capacity) 条")
                        }
                    }
                }.listStyle(.plain).refreshable { await store.refresh(auth) }
            } else if let issue = store.issue {
                UniErrorState(issue) { Task { await store.refresh(auth) } }
            } else { UniBusy() }
        }
        .navigationTitle("找物提醒").navigationBarTitleDisplayMode(.inline)
        .task(id:auth.authenticationRevision) { await store.refresh(auth) }
        .onChange(of:scene) { _,state in
            if state == .background { store.clear(); pending = nil }
            if state == .active { Task { await store.refresh(auth) } }
        }
        .onReceive(NotificationCenter.default.publisher(for:.watchListChanged)) { _ in Task { await store.refresh(auth) } }
        .uniConfirmationDialog("移除这条提醒？",isPresented:Binding(get:{ pending != nil },set:{ if !$0 { pending = nil } }),
                            titleVisibility:.visible,presenting:pending) { watch in
            Button("移除",role:.destructive) { remove(watch) }.disabled(busy)
            Button("取消",role:.cancel) {}
        } message: { _ in Text("不会影响已收藏的闲置和私信。") }
        .channelAlert($problem)
    }

    private func header(_ board: MarketWatchBoard) -> String {
        if board.items.isEmpty { return "在找什么？" }
        return board.changes == 0 ? "在帮你留意" : "\(board.changes) 条提醒有更新"
    }

    private func line(_ watch: MarketWatch) -> some View {
        let color = watch.itemId == nil ? UniColor.blue : ExchangeColor.coral
        return HStack(spacing:13) {
            Image(systemName:watch.itemId == nil ? "magnifyingglass" : "tag")
                .font(.title3).frame(width:43,height:43).foregroundStyle(color)
                .background(color.opacity(0.09),in:RoundedRectangle(cornerRadius:13))
            VStack(alignment:.leading,spacing:5) {
                Text(watch.title).font(.headline).lineLimit(2)
                Text(watch.criteria.summary).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            if let badge = watch.badge {
                Text(badge).font(.caption.bold()).foregroundStyle(color)
                    .padding(.horizontal,8).padding(.vertical,4).background(color.opacity(0.09),in:Capsule())
            }
        }.padding(.vertical,8)
    }

    private func remove(_ watch:MarketWatch) {
        guard !busy, board?.items.contains(watch) == true else { return }
        let revision = auth.authenticationRevision
        busy = true
        Task {
            defer { busy = false }
            do {
                try await APIClient.shared.removeMarketWatch(watch.id)
                guard revision == auth.authenticationRevision else { return }
                NotificationCenter.default.post(name:.watchListChanged,object:nil)
            } catch { if revision == auth.authenticationRevision { problem = error.localizedDescription } }
        }
    }
}

struct WatchResults: View {
    private enum BrowsePage: Hashable { case product(Int64), market }
    let id: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @Namespace private var flight
    @State private var page = CommunityList<MarketHit>()
    @State private var store = MarketWatchStore()
    @State private var pending = false
    @State private var busy = false
    @State private var problem: String?
    @State private var epoch = UUID()
    @State private var browsePage: BrowsePage?

    private var watch: MarketWatch? {
        store.board(for:auth.authenticationRevision)?.items.first { $0.id == id }
    }

    var body: some View {
        Group {
            if let watch {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:16) {
                        HStack {
                            VStack(alignment:.leading,spacing:6) {
                                Text(watch.title).font(.title3.bold()).lineLimit(2)
                                Text(watch.criteria.summary).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if watch.unread > 0 && page.fetched && !page.rows.isEmpty {
                                Button("全部已读") { update(watch,remove:false) }.disabled(busy)
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                        Divider()
                        let wide = page.rows.count == 1 && page.cursor == nil
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),
                                                count:wide || size.isAccessibilitySize ? 1 : 2),spacing:22) {
                            ForEach(page.rows) { row in
                                ZStack(alignment:.topTrailing) {
                                    UniNavigationLink {
                                        MarketProduct(id:row.id,initial:row.item)
                                            .listingZoom(id:row.id,space:flight,reduce:reduced)
                                    } label: {
                                        ProductTile(item:row.item,wide:wide,reason:row.reason,unread:row.unread)
                                            .listingSource(id:row.id,space:flight,reduce:reduced)
                                    }.buttonStyle(.plain)
                                    SaveListing(item:row.item,onImage:true) { problem = $0 }.padding(2)
                                }
                            }
                        }
                        CommunityFooter(page:page,empty:watch.itemId == nil ? "还没有符合条件的闲置" :
                            (watch.itemTitle == nil ? "物品暂不可见" : "还没到目标价"),icon:"bell") { await load($0) }
                    }.padding(16)
                }
                .refreshable { await refresh() }
                .toolbar {
                    UniTopItem(placement:.topBarTrailing) {
                        watchOptions(watch)
                    }
                }
                .uniConfirmationDialog("移除这条提醒？",isPresented:$pending,titleVisibility:.visible) {
                    Button("移除",role:.destructive) { update(watch,remove:true) }
                    Button("取消",role:.cancel) {}
                } message: { Text("不会影响已收藏的闲置和私信。") }
            } else if let error = store.issue {
                UniErrorState(error) { Task { await refresh() } }
            } else if store.board(for:auth.authenticationRevision) != nil {
                UniFeedback("这条提醒已移除",systemImage:"bell.slash")
            } else { UniBusy() }
        }
        .navigationTitle("找物提醒").navigationBarTitleDisplayMode(.inline)
        .uniNavigationDestination(item:$browsePage) { page in browseDestination(page) }
        .onChange(of:auth.authenticationRevision) { _, _ in
            browsePage = nil
            pending = false
        }
        .task(id:auth.authenticationRevision) { await refresh(reset:true) }
        .onChange(of:scene) { _,state in
            if state == .background { epoch = UUID(); store.clear(); page.clear(); pending = false; browsePage = nil }
            if state == .active { Task { await refresh() } }
        }
        .channelAlert($problem)
    }

    private func watchOptions(_ shown: MarketWatch) -> some View {
        let viewer = auth.authenticationRevision
        func current() -> Bool {
            !busy && scene == .active && viewer == auth.authenticationRevision && watch == shown
        }
        return UniMenu {
            if let item = shown.itemId {
                if shown.itemTitle != nil {
                    UniMenuOption("查看物品", systemImage:"bag") {
                        if current() { browsePage = .product(item) }
                    }
                }
            } else {
                UniMenuOption("用这些条件逛市场", systemImage:"magnifyingglass") {
                    if current() { browsePage = .market }
                }
            }
            UniMenuOption("移除提醒", systemImage:"trash", role:.destructive) {
                if current() { pending = true }
            }
        } label: { Image(systemName:"ellipsis") }.disabled(busy).accessibilityLabel("提醒选项")
    }

    @ViewBuilder private func browseDestination(_ page: BrowsePage) -> some View {
        // Resolve search terms and prices from the current viewer's in-memory watch only.
        if let watch {
            switch page {
            case .product(let item) where item == watch.itemId && watch.itemTitle != nil:
                MarketProduct(id:item)
            case .market where watch.itemId == nil:
                MarketBrowser(initial:watch.criteria)
            default: UniFeedback("这条提醒已变化", systemImage:"bell.slash")
            }
        } else { UniFeedback("这条提醒已不可用", systemImage:"bell.slash") }
    }

    private func refresh(reset:Bool = false) async {
        let ticket = UUID()
        epoch = ticket
        let revision = auth.authenticationRevision
        if reset { page.clear() }
        await store.refresh(auth)
        guard ticket == epoch, !Task.isCancelled, revision == auth.authenticationRevision, watch != nil else { return }
        await load(false)
    }

    private func load(_ more:Bool) async {
        let revision = auth.authenticationRevision
        let ticket = epoch
        let read = CommunityMarks.shared.startRead()
        await page.reload(clear:!more,more:more) { cursor in
            let result = try await APIClient.shared.marketHits(id,cursor:cursor)
            guard !Task.isCancelled, ticket == epoch, revision == auth.authenticationRevision else { throw CancellationError() }
            for row in result.items {
                CommunityMarks.shared.accept(row.item.saveMark,value:row.item.saveValue,revision:revision,read:read)
            }
            return result
        }
    }

    private func update(_ snapshot:MarketWatch,remove:Bool) {
        guard !busy, watch == snapshot else { return }
        let revision = auth.authenticationRevision
        busy = true
        Task {
            defer { busy = false }
            do {
                if remove { try await APIClient.shared.removeMarketWatch(id) }
                else { try await APIClient.shared.acknowledgeMarketWatch(snapshot) }
                guard revision == auth.authenticationRevision else { return }
                NotificationCenter.default.post(name:.watchListChanged,object:nil)
                if remove { dismiss() } else { await refresh() }
            } catch { if revision == auth.authenticationRevision { problem = error.localizedDescription } }
        }
    }
}
