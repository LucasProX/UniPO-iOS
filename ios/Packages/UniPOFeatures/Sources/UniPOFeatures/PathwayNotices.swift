import SwiftUI
import UniPOCore
import UniPOUI

/// The timestamp that invalidates a rule may arrive while its reader is still open.
struct GuideTime<Content: View>: View {
    let rules: [PathwayRule]
    @ViewBuilder let render: (Date) -> Content
    var body: some View {
        let start = Date()
        let dates = rules.flatMap { rule in
            [rule.deadlineAt, rule.expiresAt].compactMap { $0.flatMap(BulletinDraft.parse) }
        }.filter { $0 > start }.sorted()
        TimelineView(.explicit([start] + dates)) { context in
            render(max(context.date, Date()))
        }
    }
}

struct PathwayNotice: View {
    let book: PathwayBook
    let map: PathwayMap
    let topic: PathwayTopic
    @State private var confirm = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GuideTime(rules: [topic.rule].compactMap { $0 }) { date in
            let fresh = topic.hasUpdate(at:date)
            let compact = topic.rule == nil && !topic.needsLocalCheck && topic.watch == nil
            let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:5))
                                              : AnyLayout(HStackLayout(alignment:.firstTextBaseline,spacing:8))
            VStack(alignment:.leading,spacing:10) {
                layout {
                    Label(compact ? "本校资料" : scopeLine,systemImage:"building.columns")
                        .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.link)
                        .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                        .accessibilityAddTraits(.isHeader)
                    if fresh { UniChip("新资料",tint:UniColor.danger) }
                }
                if let rule = topic.rule {
                    let usable = rule.usable(at:date)
                    let closed = rule.guideDeadlinePassed(at:date)
                    Text(closed ? "本期办理已截止，等待新通知" : (usable ? rule.eligibilityTitle : "旧资料已过期，等待本校更新"))
                        .font(.headline).foregroundStyle(usable ? UniColor.ink : UniColor.danger)
                    if usable {
                        Text(rule.excerpt).font(.body).textSelection(.enabled)
                    }
                    if usable || closed, let deadline = rule.deadlineAt.flatMap(BulletinDraft.parse) {
                        Label("办理截止 " + BulletinDraft.campusStamp(deadline) + "（北京时间）",systemImage:"clock").font(.subheadline)
                    }
                    Text("第 \(rule.version) 版 · \(rule.reviewedAt.prefix(10)) 复核")
                        .font(.caption).foregroundStyle(.secondary)
                    if let expiry = BulletinDraft.parse(rule.expiresAt) {
                        Text("资料有效期至 " + BulletinDraft.campusStamp(expiry) + "（北京时间）")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let url = BulletinDraft.source(rule.sourceUrl) {
                        Link(destination:url) {
                            Label((usable ? "本校原文 · " : "查阅旧版 · ") + rule.sourceName, systemImage:"arrow.up.right.square")
                                .font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                                .fixedSize(horizontal:false,vertical:true).frame(minHeight:44)
                        }
                    }
                    if fresh {
                        Button("已读此版") { Task { await book.acknowledge(topic, rule:rule.id) } }
                            .font(.subheadline.weight(.semibold)).frame(minHeight:44).disabled(book.working)
                    }
                } else if compact {
                    Text(map.watchAvailable == true ? "未找到匹配的校内原文，可订阅后续更新。" : "未找到匹配的校内原文。")
                        .font(.subheadline).foregroundStyle(UniColor.secondary)
                } else {
                    Text(topic.needsLocalCheck ? "本校报名资格待核实" : "还没有匹配的本校资料")
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    Text(topic.needsLocalCheck ? "先查本次教务通知中的年级、专业和先修课要求。" :
                            "先查近期校内通知，再结合下方通用建议做决定。")
                        .font(.subheadline).foregroundStyle(UniColor.secondary)
                }
                Divider()
                if typeSize >= .xxLarge {
                    VStack(alignment:.leading,spacing:5) { controls }
                } else {
                    ViewThatFits(in:.horizontal) {
                        HStack { controls }
                        VStack(alignment:.leading) { controls }
                    }
                }
            }
            .padding(15)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(compact ? UniColor.surface : UniColor.link.opacity(0.065),
                        in:RoundedRectangle(cornerRadius:18,style:.continuous))
        }
        .uniConfirmationDialog("本校资料提醒",isPresented:$confirm,titleVisibility:.visible) {
            Button("取消此项提醒",role:.destructive) { Task { await book.setWatch(topic,enabled:false) } }
            Button("保留订阅",role:.cancel) {}
        } message: {
            Text("你的学校发布或修订与学院、专业和入学年匹配的依据时，会通过校园通知提醒你。")
        }
    }

    private var scopeLine: String {
        let group = topic.rule?.scope == "SCHOOL" ? "全校" :
            (topic.rule?.scope == "COLLEGE" ? map.college : map.major)
        let year = topic.rule == nil ? map.entryYear : topic.rule?.entryYear
        let yearName = year.map { String($0)+" 级" } ?? (topic.rule == nil ? "" : "所有年级")
        return [map.school,group,yearName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:" · ")
    }

    @ViewBuilder private var controls: some View {
        if map.watchAvailable == true {
            let on = topic.watch != nil
            Button {
                if on { confirm = true }
                else { Task { await book.setWatch(topic,enabled:true) } }
            } label: {
                HStack(spacing:5) {
                    Image(systemName:on ? "bell.badge.fill" : "bell.badge")
                        .contentTransition(still ? .identity : .opacity)
                            .animation(still ? nil : UniMotion.change, value:on)
                    Text(on ? "已订阅更新" : "有更新提醒我")
                }.font(.subheadline.weight(.semibold)).frame(minHeight:44)
            }.disabled(book.working).tint(on ? studyGreen : UniColor.blue)
        }
        UniNavigationLink { PathwayCheckView(book:book,topicID:topic.id) } label: {
            Label("核对清单",systemImage:"checklist").font(.subheadline.weight(.semibold))
                .frame(minHeight:44).foregroundStyle(studyGreen)
        }
    }
}

extension PathwayBook {
    func setWatch(_ topic:PathwayTopic,enabled:Bool) async {
        await update { try await APIClient.shared.watchPathway(topic,enabled:enabled) }
    }
    func acknowledge(_ topic:PathwayTopic,rule:Int64) async {
        await update { try await APIClient.shared.readPathwayUpdate(topic,ruleID:rule) }
    }
}

/// Shared by the guide header and personal plans. The same book updates immediately.
struct GuideWatchList: View {
    let book: PathwayBook
    @State private var removing: PathwayTopic?
    var body: some View {
        UniDirectory(.management) {
            if let map=book.map {
                Section {
                    let watched = map.watched()
                    ForEach(watched) { row in
                        UniNavigationLink { PathwayDetailView(book:book,topicID:row.id) } label: {
                            VStack(alignment:.leading,spacing:6) {
                                HStack {
                                    Text(row.guideName).font(.headline)
                                    if row.hasUpdate() { UniChip("新资料",tint:UniColor.danger) }
                                }
                                Text(row.rule?.eligibilityTitle ?? "等待适用于我的本校资料")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                if let rule=row.rule {
                                    Text(rule.scopeTitle+" · "+rule.sourceName)
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical,5)
                        }.swipeActions(allowsFullSwipe:false) {
                            Button("取消提醒",role:.destructive) { removing=row }
                        }
                    }
                    if watched.isEmpty {
                        UniFeedback("还没有订阅",systemImage:"bell",
                            description:Text("打开一项指南，点「有更新提醒我」。"))
                    }
                } footer: {
                    Text("学校发布或修订对你适用的资料时，你会收到校园通知。取消提醒会保留收藏和计划。")
                }
            }
            if let issue=book.failure {
                UniErrorState(issue) { Task { await book.load() } }
            }
        }
        .navigationTitle("本校资料提醒").navigationBarTitleDisplayMode(.inline)
        .refreshable { await book.load() }
        .uniConfirmationDialog("取消这项提醒？", isPresented:Binding(
            get:{ removing != nil },set:{ if !$0 { removing=nil } }),presenting:removing) { topic in
            Button("取消提醒",role:.destructive) { Task { await book.setWatch(topic,enabled:false) } }
        }
    }
}

struct GuideDemandView: View {
    let book: PathwayBook
    @Environment(AuthStore.self) private var auth
    @State private var data:[PathwayDemand]?
    @State private var failure:String?
    @State private var run=UUID()
    var body: some View {
        UniDirectory(.management) {
            if let map=book.map, let data {
                Section {
                    ForEach(data) { item in
                        if let topic = map.topics.first(where:{ $0.id == item.topic }) {
                            UniNavigationLink {
                                PathwayRuleEditor(book:book,map:map,topic:topic)
                            } label: {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(topic.guideName).font(.headline)
                                    Text("\(item.scopeTitle) · 至少 \(item.minimum) 人关注").font(.subheadline)
                                }
                            }
                        }
                    }
                    if data.isEmpty { Text("暂时没有达到展示人数的主题").foregroundStyle(.secondary) }
                } footer: {
                    Text("仅展示本人权限范围内至少 5 人关注的主题。人数按区间统计，订阅名单保密。")
                }
            } else if let failure { UniErrorState(failure) { Task { await load() } } }
            else { UniBusy("读取关注情况…") }
        }
        .task(id:auth.authenticationRevision){ await load() }
        .refreshable { await load() }
        .navigationTitle("同学关注的资料").navigationBarTitleDisplayMode(.inline)
    }
    private func load() async {
        let revision=auth.authenticationRevision
        let token=UUID()
        run=token
        data=nil
        failure=nil
        do {
            let result=try await APIClient.shared.pathwayDemand()
            guard !Task.isCancelled, run == token, revision == auth.authenticationRevision else { return }
            data=result
        } catch {
            if !Task.isCancelled, run == token, revision == auth.authenticationRevision { failure=error.localizedDescription }
        }
    }
}
