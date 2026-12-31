import SwiftUI
import UniPOCore
import UniPOUI

/// A detail screen, not its list cell or preview, opts in after a successful read.
extension View {
    func campusVisit(_ link:CampusLink, loaded:Bool) -> some View {
        modifier(VisitRecorder(link:link,loaded:loaded))
    }
}

private struct VisitRecorder: ViewModifier {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.campusContentVisible) private var paneVisible
    let link:CampusLink
    let loaded:Bool
    @State private var initial:String?
    @State private var recorded:CampusLink?

    private var identity:String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    func body(content:Content) -> some View {
        content.task(id:"\(identity):\(link.attachmentURL ?? ""):\(loaded):\(phase == .active && paneVisible)") {
            if initial == nil { initial=identity }
            guard !Task.isCancelled, initial == identity, paneVisible, loaded, phase == .active, recorded != link,
                  let user=auth.profile, let school=user.schoolId, school>0,
                  let item=CampusVisit(link) else { return }
            // Reappearing after a pause/clear must not add an old detail back to the book.
            recorded=link
            _ = try? VisitBook.access(.init(owner:user.id,school:school),.open(item))
        }
    }
}

struct VisitHistoryView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var fontSize
    @State private var scope=VisitScope.all
    @State private var box=VisitBook()
    @State private var owner=""
    @State private var request=UUID()
    @State private var selected:CampusDestination?
    @State private var cards=[String:CampusAttachment]()
    @State private var checked=Set<String>()
    @State private var failure:String?
    @State private var changeError:String?
    @State private var erasing:VisitScope?
    @State private var loading=false
    @State private var count=20
    @State private var visible=Set<String>()
    @State private var lastVisible:String?
    @State private var returnTo:String?
    @State private var restored:UUID?

    private var space:PrivateNotebook.Space? {
        guard let user=auth.profile,let school=user.schoolId,school>0 else { return nil }
        return .init(owner:user.id,school:school)
    }

    private var identity:String { "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0):\(scope.rawValue)" }
    private var key:String { "\(identity):\(phase == .active):\(selected == nil)" }

    private var rows:[CampusVisit] { box.items(in:scope) }
    private var current:Bool { phase == .active && selected == nil && owner == key }

    var body:some View {
        VStack(spacing:0) {
            UniChoiceBar("内容类型",selection:$scope, values: VisitScope.allCases) { $0.rawValue }.padding(.horizontal,16).padding(.vertical,10)
            if current {
                if box.paused {
                    HStack {
                        Label("已暂停记录",systemImage:"eye.slash").foregroundStyle(.secondary)
                        Spacer()
                        Button("恢复") { change(.pause(false)) }.frame(minHeight:44)
                    }.font(.subheadline).padding(.horizontal,18).background(UniColor.mist.opacity(0.55))
                }
                if let failure {
                    HStack(spacing:10) {
                        Text(failure).font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("重试") { Task { await retry() } }
                            .font(.subheadline.weight(.semibold)).frame(minWidth:44,minHeight:44)
                    }
                    .padding(.horizontal,16).background(UniColor.mist.opacity(0.5))
                    .accessibilityElement(children:.contain)
                }
                ScrollViewReader { proxy in
                    entries.task(id:restored) {
                        guard let restored, let address=returnTo, current,
                              rows.prefix(count).contains(where:{ $0.url == address }) else { return }
                        await Task.yield()
                        guard !Task.isCancelled, self.restored == restored, current else { return }
                        proxy.scrollTo(address,anchor:.top)
                        returnTo=nil
                    }
                }
            } else { Spacer(); UniBusy(); Spacer() }
        }
        .background(UniColor.surface)
        .navigationTitle("浏览历史")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.topBarTrailing) {
                UniMenu {
                    UniMenuOption {
                        change(.pause(!box.paused))
                    } label: {
                        Label(box.paused ? "恢复记录":"暂停记录",systemImage:box.paused ? "play":"pause")
                    }
                    if scope != .all && !rows.isEmpty {
                        UniMenuOption("清空\(scope.rawValue)记录",role:.destructive) { erasing=scope }
                    }
                    if !box.rows.isEmpty {
                        UniMenuOption("清空全部记录",role:.destructive) { erasing = .all }
                    }
                } label: { Image(systemName:"ellipsis.circle").frame(width:44,height:44) }
                    .disabled(!current).accessibilityLabel("管理浏览历史")
            }
        }
        .task(id:key) { await reload() }
        .onChange(of:identity) { _,_ in
            count=20; erasing=nil; visible=[]; returnTo=nil; selected=nil; lastVisible=nil
        }
        .onChange(of:visible) { _,items in
            if current, !items.isEmpty { lastVisible = box.readingAnchor(scope:scope,visible:items) }
        }
        .onChange(of:phase) { _,value in
            if value != .active {
                if returnTo == nil { returnTo=box.readingAnchor(scope:scope,visible:visible) ?? lastVisible }
                erasing=nil; changeError=nil; forgetPreviews()
            }
        }
        .onDisappear {
            if returnTo == nil { returnTo=box.readingAnchor(scope:scope,visible:visible) ?? lastVisible }
            forgetPreviews()
        }
        .onReceive(NotificationCenter.default.publisher(for:.unipoRelationshipsChanged)) { _ in
            Task { await reload() }
        }
        .campusPage($selected)
        .confirmationDialog("清空\(erasing?.rawValue ?? "")浏览记录？",isPresented:Binding(
            get:{ erasing != nil },set:{ if !$0 { erasing=nil } }), titleVisibility:.visible,presenting:erasing) { target in
                Button("清空",role:.destructive) { change(.clear(target)) }
                Button("取消",role:.cancel) {}
            } message: { target in
                Text("将移除本机的 \(box.items(in:target).count) 条记录。收藏会保留，删除的记录无法恢复。")
            }
        .alert("未能更新浏览历史",isPresented:Binding(get:{ changeError != nil },set:{ if !$0 { changeError=nil } })) {
            Button("好",role:.cancel) {}
        } message: { Text(changeError ?? "") }
    }

    nonisolated private static var calendar:Calendar {
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=TimeZone(identifier:"Asia/Shanghai") ?? .current
        return cal
    }

    private var sections:[Day] {
        let cal=Self.calendar
        let values=Dictionary(grouping:rows.prefix(count)) { cal.startOfDay(for:$0.at) }
        return values.keys.sorted(by:>).map { Day(date:$0,items:values[$0] ?? []) }
    }

    private struct Day:Identifiable {
        let date:Date
        let items:[CampusVisit]
        var id:Date { date }
        var title:String {
            let cal=VisitHistoryView.calendar
            if cal.isDateInToday(date) { return "今天" }
            if cal.isDateInYesterday(date) { return "昨天" }
            let parts=cal.dateComponents([.year,.month,.day],from:date)
            let year=parts.year==cal.component(.year,from:Date()) ? "" : "\(parts.year ?? 0) 年 "
            return year + "\(parts.month ?? 0) 月 \(parts.day ?? 0) 日"
        }
    }

    private var entries:some View {
        List {
            if rows.isEmpty && failure == nil {
                UniFeedback("还没有浏览记录", systemImage:"clock.arrow.circlepath",
                    description:Text(box.paused ? "恢复后，打开的内容会按时间出现在这里。":"看过的 PO、闲置和圈内讨论可以在这里找回。"))
                    .listRowSeparator(.hidden)
            }
            ForEach(sections) { day in
                Section {
                    ForEach(day.items) { entry in
                        visit(entry)
                            .id(entry.url)
                            .onAppear { visible.insert(entry.url) }
                            .onDisappear { visible.remove(entry.url) }
                            .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                                Button("删除",role:.destructive) { change(.forget(entry.url)) }
                            }
                            .contextMenu {
                                Button("删除这条记录",role:.destructive) { change(.forget(entry.url)) }
                            }
                    }
                } header: {
                    Text(day.title).font(.headline).foregroundStyle(UniColor.ink).textCase(nil).padding(.vertical,5)
                }
            }
            if failure != nil {
                EmptyView()
            } else if count<rows.count || loading {
                UniBusy().frame(maxWidth:.infinity)
                    .listRowSeparator(.hidden)
                    .task(id:"\(count):\(loading)") {
                        if !loading, count<rows.count, rows.prefix(count).allSatisfy({ checked.contains($0.url) }) { count+=20 }
                    }
            } else {
                Text("仅在本机保留最近 \(VisitBook.capacity) 条记录。点开内容时会重新检查权限。")
                    .font(.footnote).foregroundStyle(.secondary).padding(.vertical,12).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain).id(scope)
        .refreshable { await reload() }
        .task(id:count) { if !loading { await loadNext() } }
    }

    @ViewBuilder private func visit(_ item:CampusVisit) -> some View {
        if let card=cards[item.url], let target=card.target {
            Button {
                guard current, cards[item.url]?.target == target else { return }
                returnTo=box.readingAnchor(scope:scope,visible:visible,opening:item.url)
                selected = .link(target)
            } label: {
                summary(item,card)
            }
            .buttonStyle(TactileButton(scale:0.99))
            .accessibilityAction(named:"删除记录") { change(.forget(item.url)) }
        } else {
            HStack(spacing:6) {
                summary(item,nil)
                Button(role:.destructive) {
                    change(.forget(item.url))
                } label: {
                    Image(systemName:"xmark").font(.footnote).foregroundStyle(.secondary)
                        .frame(width:44,height:44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("删除这条浏览记录")
            }
        }
    }

    private func summary(_ item:CampusVisit,_ card:CampusAttachment?) -> some View {
        let name=checked.contains(item.url) ? "内容暂不可见" : (failure == nil ? "正在读取…":"暂时无法读取")
        let time=Self.calendar.dateComponents([.hour,.minute],from:item.at)
        let clock=String(format:"%02d:%02d",time.hour ?? 0,time.minute ?? 0)
        return HStack(spacing:12) {
            VStack(alignment:.leading,spacing:7) {
                Text(card?.title ?? name)
                    .font(.body.weight(card == nil ? .regular:.medium))
                    .foregroundStyle(card == nil ? UniColor.tertiary : UniColor.ink)
                    .multilineTextAlignment(.leading).lineLimit(fontSize.isAccessibilitySize ? 4:2)
                HStack(spacing:8) {
                    Text(item.scope.rawValue).foregroundStyle(.secondary)
                    if let price=card?.priceCents {
                        Text(price==0 ? "免费送":CampusAttachment.price(price)).foregroundStyle(UniColor.danger)
                    } else if let detail=card?.detail, detail != "原 PO" && !detail.isEmpty {
                        Text(detail).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength:0)
                    Text(clock).monospacedDigit().foregroundStyle(.secondary)
                }.font(.caption)
            }
            if let url=card?.coverUrl,MediaURL.localID(url) != nil,!fontSize.isAccessibilitySize {
                CampusPrivateThumbnail(path:url) { UniColor.mist }
                    .frame(width:62,height:58).clipShape(RoundedRectangle(cornerRadius:10,style:.continuous))
            }
        }.padding(.vertical,5).contentShape(Rectangle())
    }

    @MainActor private func change(_ action:VisitBook.Change) {
        guard current,let space else { return }
        do {
            box=try VisitBook.access(space,action)
            let remaining=Set(box.rows.map(\.url))
            checked.formIntersection(remaining)
            cards=cards.filter { remaining.contains($0.key) }
            if case .pause = action { return }
            request=UUID()
            loading=false
            Task { await loadNext() }
        } catch {
            changeError="未能写入本机记录，请稍后重试。"
        }
    }

    @MainActor private func forgetPreviews() {
        request=UUID()
        cards.removeAll()
        checked.removeAll()
        failure=nil
        owner=""
        loading=false
    }

    @MainActor private func reload() async {
        forgetPreviews()
        box=VisitBook()
        guard !Task.isCancelled, phase == .active, selected == nil, let space else { return }
        owner=key
        do {
            box=try VisitBook.access(space)
            if let address=returnTo, let index=rows.firstIndex(where:{ $0.url == address }) {
                count = max(count,((index / 20) + 1) * 20)
            } else { returnTo = nil }
            restored=UUID()
            await loadNext()
        } catch {
            failure="暂时无法读取本机记录"
        }
    }

    @MainActor private func retry() async {
        guard current, !loading else { return }
        if box.rows.isEmpty { await reload() }
        else { await loadNext() }
    }

    @MainActor private func loadNext() async {
        guard current,let space,!loading,!Task.isCancelled else { return }
        let next=rows.prefix(count).filter { !checked.contains($0.url) }
        guard !next.isEmpty else { return }
        let stamp=UUID(), identity=key
        request=stamp
        loading=true
        failure=nil
        defer { if request == stamp { loading=false } }
        do {
            for first in stride(from:0,to:next.count,by:20) {
                let batch=Array(next[first..<min(first+20,next.count)])
                let result=try await APIClient.shared.visibleVisits(batch,school:space.school)
                guard stamp == request, key == identity, !Task.isCancelled, current else { return }
                cards.merge(result) { _,latest in latest }
                checked.formUnion(batch.map(\.url))
            }
        } catch {
            guard stamp == request, key == identity, !Task.isCancelled else { return }
            failure="暂时无法获取内容预览"
        }
    }
}
