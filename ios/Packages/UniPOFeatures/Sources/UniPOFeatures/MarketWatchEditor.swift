import SwiftUI
import UniPOCore
import UniPOUI

extension Notification.Name {
    static let watchListChanged = Notification.Name("UniPO.marketWatchesChanged")
}

@MainActor
extension MarketWatchStore {
    func refresh(_ auth: AuthStore) async {
        let revision = auth.authenticationRevision
        await reload(revision: revision) {
            let result = try await APIClient.shared.marketWatches()
            guard auth.authenticationRevision == revision else { throw CancellationError() }
            return result
        }
    }
}

struct WatchEditor: View {
    let terms: MarketCriteria
    var item: MarketItem? = nil
    var previous: MarketWatch? = nil
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @State private var busy = false
    @State private var error: String?
    @State private var page: CampusEditorSession?

    private var criteria: MarketCriteria {
        guard let item else { return terms }
        return MarketCriteria(maxCents:CampusMoney.cents(value),itemID:item.id)
    }

    private var reasonable: Bool {
        guard let item else { return terms.valid }
        guard let price = criteria.maxCents else { return false }
        return price < item.priceCents
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:19) {
                    HStack(spacing:13) {
                        if let photo = item?.photos.first {
                            CampusPhotoView(id:photo.id).frame(width:67,height:67).clipped()
                                .clipShape(RoundedRectangle(cornerRadius:13,style:.continuous))
                        } else {
                            Image(systemName:"bag").font(.system(size:34,weight:.light)).foregroundStyle(UniColor.link).frame(width:54,height:54).accessibilityHidden(true)
                        }
                        VStack(alignment:.leading,spacing:6) {
                            Text(item?.title ?? terms.heading).font(.headline).lineLimit(2)
                            if let item {
                                Text("当前标价 " + CampusMoney.price(item.priceCents))
                                    .font(.subheadline).foregroundStyle(ExchangeColor.coral)
                            } else {
                                Text(terms.summary).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if item != nil {
                        Text("目标价（元）").font(.subheadline.weight(.semibold))
                        HStack {
                            Text("¥").font(.title2.bold())
                            TextField("可填 0 元",text:$value).keyboardType(.decimalPad)
                                .font(.system(.title2,design:.rounded)).accessibilityLabel("目标价")
                        }.padding(13).background(UniColor.paper,
                                                 in:RoundedRectangle(cornerRadius:13,style:.continuous))
                        if !reasonable && !value.isEmpty {
                            Text("请填低于现价的金额，最多两位小数。").font(.footnote).foregroundStyle(UniColor.danger)
                        }
                    }
                    Text(item == nil ? "新上架、重新在售或降价的同校物品符合条件时，点市场右上角的铃铛查看。"
                         : "降到目标价或更低时，市场里会出现提醒。目标价只对你可见，不会向卖家出价。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let error { Text(error).font(.footnote).foregroundStyle(UniColor.danger) }
                    Button { save() } label: {
                        HStack {
                            if busy { UniBusy().tint(UniColor.actionInk).accessibilityLabel("正在保存提醒") }
                            Label(previous == nil ? "保存提醒" : "更新目标价",systemImage:"bell")
                        }.font(.headline).frame(maxWidth:.infinity,minHeight:42)
                    }.buttonStyle(UniAction(primary: true, preserveBusyLabel: busy)).buttonBorderShape(.capsule)
                        .disabled(busy || !reasonable || previous?.maxCents == criteria.maxCents && previous != nil)
                }.padding(.horizontal,20).padding(.vertical,12)
            }
            .navigationTitle(item == nil ? "帮我留意" : "到价提醒").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
            }
        }
        .interactiveDismissDisabled(busy)
        .onAppear {
            if page == nil {
                page = CampusEditorSession(auth)
                value = previous?.maxCents.map(CampusMoney.amount) ?? ""
            }
        }
        .onDisappear { page = nil }
        .onChange(of:auth.authenticationRevision) { _,_ in page = nil; dismiss() }

    }

    private func save() {
        guard !busy, reasonable, let ticket = page, ticket.isActive(page,in:auth) else { return }
        let pending = criteria
        busy = true
        error = nil
        Task {
            guard ticket.isActive(page,in:auth) else { return }
            defer { if ticket.isActive(page,in:auth) { busy = false } }
            do {
                _ = try await APIClient.shared.saveMarketWatch(pending,expectedSchoolId:ticket.space.school,
                                                                expectedRevision:ticket.revision)
                guard ticket.isActive(page,in:auth) else { return }
                NotificationCenter.default.post(name:.watchListChanged,object:nil)
                dismiss()
            } catch { if ticket.isActive(page,in:auth) { self.error = error.localizedDescription } }
        }
    }
}

struct TargetPriceButton: View {
    let item: MarketItem
    let manage: (Int64) -> Void
    @Environment(AuthStore.self) private var auth
    @State private var store = MarketWatchStore()
    @State private var editor = false

    private var watch: MarketWatch? {
        store.board(for:auth.authenticationRevision)?.items.first { $0.itemId == item.id }
    }
    private var label: String {
        if let price = watch?.maxCents {
            return item.priceCents <= price ? "已到价" : "等到 ¥" + CampusMoney.amount(price)
        }
        return "到价提醒"
    }
    private var badge: some View {
        Label(label,systemImage:watch == nil ? "bell" : "bell.fill")
            .font(.footnote.weight(.medium)).foregroundStyle(UniColor.link)
            .frame(minHeight: 44).contentShape(Rectangle())
    }
    var body: some View {
        HStack {
            if store.issue != nil {
                Button { Task { await store.refresh(auth) } } label: {
                    Label("重试提醒",systemImage:"arrow.clockwise").font(.footnote.weight(.medium))
                }
            } else if store.board(for:auth.authenticationRevision) == nil {
                if item.priceCents > 0 { UniBusy().controlSize(.small).accessibilityLabel("加载到价提醒") }
            } else if let watch {
                UniMenu {
                    if item.priceCents > 0 {
                        UniMenuOption("更新目标价", systemImage:"pencil") {
                            if self.watch == watch { editor = true }
                        }
                    }
                    UniMenuOption("管理提醒", systemImage:"bell") {
                        if self.watch == watch { manage(watch.id) }
                    }
                } label: { badge }
            } else if item.priceCents > 0 {
                Button { editor = true } label: { badge }.buttonStyle(TactileButton())
            }
        }
        .task(id:auth.authenticationRevision) { await store.refresh(auth) }
        .onReceive(NotificationCenter.default.publisher(for:.watchListChanged)) { _ in Task { await store.refresh(auth) } }
        .fullScreenCover(isPresented:$editor) { WatchEditor(terms:MarketCriteria(itemID:item.id),item:item,previous:watch) }
    }
}
