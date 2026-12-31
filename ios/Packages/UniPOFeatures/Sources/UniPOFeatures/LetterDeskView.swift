import SwiftUI
import UniPOCore
import UniPOUI
import UIKit
import ImageIO

/// A closed envelope reveals only the queue state. No author or letter
/// category is available to the row until the server confirms a claim.
private struct DeskEnvelope: View {
    let tray: LetterTray

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Canvas { context, size in
                let w = size.width, h = size.height
                let color = tray == .done ? UniColor.tertiary : UniColor.link
                let outline = Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5)
                context.fill(outline, with: .color(color.opacity(0.06)))
                context.clip(to: outline)
                var folds = Path()
                folds.move(to: CGPoint(x: 0, y: h))
                folds.addLine(to: CGPoint(x: w / 2, y: h * 0.33))
                folds.addLine(to: CGPoint(x: w, y: h))
                context.fill(folds, with: .color(color.opacity(0.045)))
                context.stroke(folds, with: .color(color.opacity(0.34)), lineWidth: 0.8)
                var flap = Path()
                flap.move(to: .zero)
                flap.addLine(to: CGPoint(x: w / 2 - 3, y: h * 0.53))
                flap.addQuadCurve(to: CGPoint(x: w / 2 + 3, y: h * 0.53),
                                  control: CGPoint(x: w / 2, y: h * 0.63))
                flap.addLine(to: CGPoint(x: w, y: 0))
                context.fill(flap, with: .color(UniColor.surface))
                context.fill(flap, with: .color(color.opacity(0.075)))
                context.stroke(flap, with: .color(color.opacity(0.62)), lineWidth: 1)
                context.stroke(outline, with: .color(color.opacity(0.62)), lineWidth: 1.8)
            }
            if tray != .waiting {
                Image(systemName: tray == .held ? "clock.fill" : "checkmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(tray == .held ? UniColor.link : UniColor.tertiary)
                    .padding(2).background(UniColor.surface, in: Circle()).offset(x: 4, y: 4)
            }
        }
        .frame(width: 48, height: 34)
        .accessibilityHidden(true)
    }
}

private struct MailRule: View {
    var dashed = false
    var body: some View {
        Canvas { context,size in
            var path = Path()
            path.move(to:CGPoint(x:0,y:0.5))
            path.addLine(to:CGPoint(x:size.width,y:0.5))
            context.stroke(path, with:.color(UniColor.mist),
                           style:StrokeStyle(lineWidth:0.8,dash:dashed ? [4,4] : []))
        }.frame(height:1).accessibilityHidden(true)
    }
}

private struct DeskTabs: View {
    let selected: LetterTray
    let summary: LetterLoad?
    let choose: (LetterTray) -> Void
    @Namespace private var underline
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func count(_ tray: LetterTray) -> Int? {
        switch tray {
        case .waiting: return summary?.waiting
        case .held: return summary?.held
        case .done: return summary?.handled
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing:26) {
                    ForEach(LetterTray.allCases) { tray in
                        label(tray).id(tray)
                    }
                }.padding(.horizontal,22)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize,axes:.horizontal)
            .onChange(of:selected,initial:true) { _,value in proxy.scrollTo(value) }
        }
        .background(alignment:.bottom) { MailRule() }
        .background(UniColor.surface)
        .sensoryFeedback(.selection,trigger:selected)
    }

    private func label(_ tray: LetterTray) -> some View {
        let chosen = tray == selected
        let total = count(tray)
        return Button {
            if !chosen { choose(tray) }
        } label: {
            HStack(alignment:.firstTextBaseline,spacing:5) {
                Text(tray.title).font(.body.weight(chosen ? .bold : .medium))
                    .foregroundStyle(chosen ? UniColor.ink : UniColor.secondary)
                if let total, total > 0 {
                    Text(String(total)).font(.system(.subheadline,design:.rounded,weight:.semibold))
                        .monospacedDigit().foregroundStyle(chosen ? UniColor.link : UniColor.secondary)
                        .contentTransition(reduced ? .identity : .numericText())
                        .animation(reduced ? nil : UniMotion.feedback,value:total)
                }
            }
            .fixedSize().padding(.vertical,13).frame(minHeight:48)
            .overlay(alignment:.bottom) {
                if chosen {
                    Capsule().fill(UniColor.link).frame(width:26,height:3)
                        .matchedGeometryEffect(id:"tray",in:underline)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.97))
        .accessibilityLabel(tray.title)
        .accessibilityValue(total.map { "\($0) 封" } ?? "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private enum DeskTime {
    static func date(_ raw: String?) -> String {
        guard let value = ActivityTime.parse(raw) else { return "时间待核对" }
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = ActivityTime.zone
        let format = DateFormatter()
        format.timeZone = ActivityTime.zone
        format.locale = Locale(identifier:"zh_CN")
        if calendar.isDateInToday(value) { format.dateFormat = "'今天' HH:mm" }
        else if calendar.isDateInYesterday(value) { format.dateFormat = "'昨天' HH:mm" }
        else { format.dateFormat = "M月d日 HH:mm" }
        return format.string(from:value)
    }

    static func left(_ deadline: Date, at instant: Date) -> String {
        let seconds = Int(max(0,deadline.timeIntervalSince(instant)).rounded(.up))
        return String(format:"%02d:%02d",seconds / 60,seconds % 60)
    }
}

private struct DeskRow: View {
    let letter: ReviewLetter
    let claiming: Int64?
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing:0) {
            if letter.state == .held, let deadline = ActivityTime.parse(letter.holdUntil) {
                TimelineView(.periodic(from:Date(),by:1)) { tick in
                    let left = deadline.timeIntervalSince(tick.date)
                    line(left > 0 ? "剩余 " + DeskTime.left(deadline,at:tick.date) : "已超时",
                         urgent:left < 90,expired:left <= 0)
                }
            } else {
                let time = letter.state == .done ? letter.decidedAt : letter.submittedAt
                line(DeskTime.date(time),expired:letter.state == .held)
            }
            MailRule(dashed: true).padding(.leading, type.isAccessibilitySize ? 0 : 61)
        }
    }

    private func line(_ time: String, urgent: Bool = false, expired: Bool = false) -> some View {
        let large = type >= .xxLarge
        let layout = large ? AnyLayout(VStackLayout(alignment:.leading,spacing:9))
                           : AnyLayout(HStackLayout(spacing:12))
        return layout {
            HStack(spacing:13) {
                if !type.isAccessibilitySize { DeskEnvelope(tray:letter.state) }
                VStack(alignment: .leading, spacing: 5) {
                    if letter.state == .held {
                        Text(time).font(.headline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(urgent ? UniColor.danger : UniColor.ink)
                        Text("来信 #\(String(letter.id))")
                            .font(.footnote).monospacedDigit().foregroundStyle(UniColor.secondary)
                    } else {
                        Text("来信 #\(String(letter.id))")
                            .font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(UniColor.ink)
                        Text((letter.state == .done ? "处理于 " : "收到于 ") + time)
                            .font(.footnote).monospacedDigit().foregroundStyle(UniColor.secondary)
                    }
                }
                .fixedSize(horizontal:false,vertical:true)
                .accessibilityElement(children:.combine)
            }.frame(maxWidth:.infinity,alignment:.leading)
            controls(expired:expired)
                .padding(.leading, large && !type.isAccessibilitySize ? 61 : 0)
        }.padding(.vertical, 18)
    }

    @ViewBuilder private func controls(expired: Bool) -> some View {
        if letter.state == .done {
            let published = letter.result == "APPROVED"
            let returned = letter.result == "REMOVED" || letter.result == "RETURNED"
            Label(published ? "已刊登" : returned ? "已退回" : "已处理",
                  systemImage:published ? "checkmark" : returned ? "arrow.uturn.backward" : "archivebox")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(published ? UniColor.link : UniColor.secondary)
        } else {
            let held = letter.state == .held
            let title = held ? "审阅" : claiming == letter.id ? "领取中" : "领取"
            Button(action:open) {
                Text(title).font(.subheadline.weight(.semibold))
                    .foregroundStyle(held ? Color.white : UniColor.link)
                    .padding(.vertical,8).padding(.horizontal,14).frame(minWidth:71)
                    .background(held ? UniColor.actionFill : UniColor.link.opacity(0.08),
                                in:RoundedRectangle(cornerRadius:11,style:.continuous))
                    .frame(minHeight:44).contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(preserveBusyLabel:claiming == letter.id)).fixedSize()
            .animation(reduced ? nil : UniMotion.feedback,value:claiming == letter.id)
            .accessibilityLabel(title)
            .disabled(claiming != nil || expired)
        }
    }
}

/// Navigation contains only the case number. The reader requests the current
/// assignment again instead of inheriting a manuscript from the list.
struct LetterDeskView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @State private var tray: LetterTray
    @State private var rows: [ReviewLetter] = []
    @State private var summary: LetterLoad?
    @State private var countedFor: TeamViewer?
    @State private var verified: String?
    @State private var minutes = 15
    @State private var next: String?
    @State private var problem: String?
    @State private var job = UUID()
    @State private var loading = true
    @State private var claiming: Int64?
    @State private var reading: Int64?
    @State private var rules = false

    init(start: LetterTray = .waiting) { _tray = State(initialValue:start) }

    private var active: Bool {
        phase == .active && auth.isAuthenticated && !auth.isRestoring && !auth.isSessionRecoveryPending
    }
    private var scope: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0):\(tray.rawValue):\(active):\(reading ?? 0)"
    }
    private var counts: LetterLoad? { active && countedFor == TeamViewer(auth) ? summary : nil }
    private var deadline: Date? {
        guard scope == verified, tray == .held else { return nil }
        return rows.compactMap { ActivityTime.parse($0.holdUntil) }.min()
    }
    private var hint: String {
        switch tray {
        case .waiting: return "领取后可读正文，同时最多审阅 3 封"
        case .held: return "请在 \(minutes) 分钟内处理，超时自动交还"
        case .done: return "只显示你近 30 天的处理结果"
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing:0,pinnedViews:[.sectionHeaders]) {
                heading
                Section {
                    inbox.padding(.horizontal,22)
                } header: {
                    DeskTabs(selected:tray,summary:counts) { value in
                        guard claiming == nil else { return }
                        withAnimation(reduced ? nil : UniMotion.change) { tray = value }
                    }
                    .disabled(claiming != nil)
                }
            }
        }
        .scrollIndicators(.hidden)
        .refreshable { await load() }
        .background(UniColor.surface.ignoresSafeArea())
        .tint(UniColor.link)
        .navigationTitle("表白墙审核").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.topBarTrailing) {
                Button("规则") { rules = true }.foregroundStyle(UniColor.link)
            }
        }
        .alert("审阅规则",isPresented:$rules) {
            Button("知道了",role:.cancel) {}
        } message: {
            Text("请检查个人信息、肖像、私聊和骚扰内容。遇到熟人请交还信件，无法判断时转交复核。审核通过后按投稿人署名公开。")
        }
        .navigationDestination(item:$reading) { id in LetterReader(id:id).environment(auth) }
        .task(id:scope) { await enterTray() }
        .task(id:deadline) {
            guard let deadline else { return }
            let delay = deadline.timeIntervalSinceNow
            guard delay > 0 else { return }
            do { try await Task.sleep(for:.seconds(delay+0.2)) } catch { return }
            if !Task.isCancelled && reading == nil { await load() }
        }
        .onChange(of:TeamViewer(auth)) { _,_ in
            reading = nil
            summary = nil
            verified = nil
            rows = []
        }
    }

    private var heading: some View {
        let layout = type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 8) {
            layout {
                Text("收信箱").font(.title2.bold()).foregroundStyle(UniColor.ink)
                    .accessibilityAddTraits(.isHeader)
                if type < .xxLarge { Spacer(minLength: 0) }
                if let total = counts?.held {
                    HStack(spacing: 9) {
                        HStack(spacing: 3) {
                            ForEach(0..<3, id: \.self) { index in
                                Capsule().fill(index < total ? UniColor.link : UniColor.mist)
                                    .frame(width: 11, height: 5)
                            }
                        }.accessibilityHidden(true)
                        Text("在审 \(total) / 3").font(.footnote.weight(.medium))
                            .monospacedDigit().foregroundStyle(UniColor.secondary)
                            .contentTransition(reduced ? .identity : .numericText())
                    }
                    .animation(reduced ? nil : UniMotion.feedback, value: total)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("正在审阅 \(total) 封，最多 3 封")
                }
            }
            Text(hint).font(.footnote).foregroundStyle(UniColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 9)
    }

    @ViewBuilder private var inbox: some View {
        if phase != .active { Color.clear.frame(height:120) }
        else if !active {
            Text("请登录后重新打开信箱").foregroundStyle(UniColor.secondary).padding(.vertical,48)
        } else if let problem, verified == scope {
            UniErrorState(problem) { Task { await load() } }.padding(.vertical,45)
        } else if scope != verified || (loading && rows.isEmpty) {
            UniBusy("正在收信").tint(UniColor.link).padding(.vertical,48)
        } else {
            if rows.isEmpty && next == nil {
                VStack(spacing:14) {
                    DeskEnvelope(tray:tray)
                    Text(tray == .done ? "还没有处理记录" : tray == .held ? "没有正在审阅的信" : "暂时没有新来信")
                        .font(.headline).foregroundStyle(UniColor.ink)
                    if tray == .held, let counts, counts.waiting > 0 {
                        Button("去领取来信") {
                            withAnimation(reduced ? nil : UniMotion.change) { tray = .waiting }
                        }.frame(minHeight:44)
                    }
                }.frame(maxWidth:.infinity).padding(.vertical,60)
            }
            ForEach(rows) { row in
                DeskRow(letter:row,claiming:claiming) {
                    guard verified == scope, row.state == tray else { return }
                    if tray == .held { reading = row.id }
                    else if tray == .waiting { Task { await claim(row) } }
                }
            }
            if next != nil {
                Button(loading ? "正在读取…" : "加载更多") { Task { await load(more:true) } }
                    .font(.subheadline.weight(.medium)).disabled(loading || claiming != nil)
                    .frame(maxWidth:.infinity,minHeight:55)
            } else if !rows.isEmpty {
                Label(tray == .done ? "已处理的信件不再显示正文" : "遇到熟人的来信，请交还信箱",
                      systemImage:"lock")
                    .foregroundStyle(UniColor.secondary).font(.footnote)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,20)
            }
        }
    }

    @MainActor private func enterTray() async {
        guard !Task.isCancelled else { return }
        job = UUID()
        claiming = nil
        verified = nil
        rows = []
        next = nil
        problem = nil
        loading = true
        guard active, reading == nil else { summary = nil; return }
        await load()
    }

    @MainActor private func load(more:Bool = false) async {
        guard active, reading == nil, claiming == nil, !Task.isCancelled,
              !more || (verified == scope && next != nil && !loading) else { return }
        let candidate = UUID(), identity = scope
        job = candidate
        loading = true
        defer { if job == candidate { loading = false } }
        do {
            async let totals = try? APIClient.shared.letterLoad()
            let page = try await APIClient.shared.reviewLetters(tray,cursor:more ? next : nil)
            let counts = await totals
            guard !Task.isCancelled, job == candidate, identity == scope else { return }
            guard page.items.allSatisfy({ $0.state == tray && $0.id > 0 }) else {
                throw URLError(.cannotParseResponse)
            }
            var fresh = more ? rows : []
            var ids = Set(fresh.map(\.id))
            fresh.append(contentsOf:page.items.filter { ids.insert($0.id).inserted })
            if tray == .held {
                fresh.sort { (ActivityTime.parse($0.holdUntil) ?? .distantFuture) < (ActivityTime.parse($1.holdUntil) ?? .distantFuture) }
            }
            rows = fresh
            minutes = page.leaseMinutes
            next = page.nextCursor
            summary = counts
            countedFor = TeamViewer(auth)
            problem = nil
            verified = identity
        } catch {
            guard !Task.isCancelled, job == candidate, identity == scope else { return }
            rows = []
            next = nil
            summary = nil
            problem = error.localizedDescription
            verified = identity
        }
    }

    @MainActor private func claim(_ letter:ReviewLetter) async {
        guard claiming == nil, verified == scope, active, reading == nil, tray == .waiting,
              letter.state == .waiting, rows.contains(where:{ $0.id == letter.id && $0.version == letter.version }) else { return }
        let identity = scope
        let ticket = UUID()
        job = ticket
        claiming = letter.id
        defer { if job == ticket { claiming = nil } }
        do {
            try await APIClient.shared.actOnLetter(letter,.claim)
            guard identity == scope, job == ticket, !Task.isCancelled else { return }
            summary = nil
            withAnimation(reduced ? nil : UniMotion.change) { tray = .held }
            reading = letter.id
        } catch {
            guard identity == scope, job == ticket else { return }
            problem = error.localizedDescription
            rows = []
            summary = nil
            loading = false
        }
    }
}

private struct LetterReader: View {
    let id: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var current: ReviewLetter?
    @State private var verified: String?
    @State private var problem: String?
    @State private var busy = false
    @State private var loading = true
    @State private var decision: Decision?
    @State private var job = UUID()
    @State private var retry = 0

    private struct Decision {
        let command: LetterReviewAction
        let version: Int
        let reason: LetterReturn?
    }

    private var active: Bool {
        phase == .active && auth.isAuthenticated && !auth.isRestoring && !auth.isSessionRecoveryPending
    }
    private var identity: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0):\(active):\(id):\(retry)"
    }

    var body: some View {
        ZStack { reader }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(UniColor.surface.ignoresSafeArea())
            .tint(UniColor.link)
            .navigationTitle("来信 #\(String(id))").navigationBarTitleDisplayMode(.inline)
            .privacySensitive()
            .task(id:identity) { await observe() }
            .task(id:current?.holdUntil) { await expire() }
            .onDisappear { clear() }
            .alert("确认处理这封来信？", isPresented:Binding(get:{ decision != nil },set:{ if !$0 { decision = nil } }),
                   presenting:decision) { value in
                Button(value.command.title) { Task { await decide(value) } }
                Button("取消",role:.cancel) {}
            } message: { value in
                Text(value.command == .approve ? "来信和配图将按投稿人署名在本校公开。" :
                     value.command == .sendBack ? (value.reason?.detail ?? "") :
                     value.command == .escalate ? "交给校级审核人员进一步核实。" : "其他审核员可以重新领取。")
            }
    }

    @ViewBuilder private var reader: some View {
        if phase != .active {
            Image(systemName:"lock.fill").foregroundStyle(UniColor.secondary)
        } else if !active {
            expired
        } else if let problem {
            UniErrorState(problem) { retry += 1 }
        } else if verified == identity, let current {
            TimelineView(.periodic(from:Date(),by:1)) { tick in
                if let body = current.read(at:tick.date) { paper(body,instant:tick.date) }
                else { expired }
            }
        } else if loading { UniBusy("正在核对来信") }
        else { expired }
    }

    private var expired: some View {
        VStack(spacing:13) {
            DeskEnvelope(tray:.waiting)
            Text("来信已不在手中").font(.headline).foregroundStyle(UniColor.ink)
            Text("可能已超时、被修改或撤回。").font(.footnote).foregroundStyle(UniColor.secondary)
            Button("回到信箱") { dismiss() }.frame(minHeight:44)
        }.padding(22)
    }

    private func paper(_ note: ReviewLetter.Manuscript, instant: Date) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:19) {
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:8) {
                        Text(note.stamp).font(.headline)
                            .foregroundStyle(UniColor.link).tracking(2)
                        Label("剩余 " + DeskTime.left(note.expires,at:instant),systemImage:"timer")
                            .font(.subheadline.weight(.medium)).monospacedDigit()
                            .foregroundStyle(note.expires.timeIntervalSince(instant) < 90 ? UniColor.danger : UniColor.secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    if !type.isAccessibilitySize, let stamp = LetterStamp(rawValue:note.stamp) {
                        MailStamp(stamp: stamp, expanded: true)
                    }
                }
                MailRule(dashed:true)
                Text(note.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "校园来信" : note.title)
                    .font(.system(.title2,design:.serif,weight:.bold)).lineSpacing(4)
                Text(verbatim:note.text).font(.system(.body,design:.serif)).lineSpacing(8)
                    .fixedSize(horizontal:false,vertical:true)
                ForEach(Array(note.images.enumerated()),id:\.offset) { _,source in
                    ReviewPhoto(source:source).id(source)
                }
                MailRule(dashed:true)
                Label("请核对姓名、联系方式、私人对话和照片。遇到熟人请交还，有疑问可转交复核。",systemImage:"lock")
                    .font(.footnote).lineSpacing(3).foregroundStyle(UniColor.secondary)
                secondaryActions
            }
            .frame(maxWidth:650,alignment:.leading).frame(maxWidth:.infinity)
            .foregroundStyle(UniColor.ink)
            .padding(.horizontal,23).padding(.vertical,20)
        }
        .safeAreaInset(edge:.bottom,spacing:0) { decisions }
        .disabled(busy)
    }

    private var secondaryActions: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:4))
                                              : AnyLayout(HStackLayout(spacing:24))
        return layout {
            Button { confirm(.release) } label: {
                Label("交还信箱",systemImage:"arrow.uturn.backward").frame(minHeight:44)
            }
            Button { confirm(.escalate) } label: {
                Label("转交复核",systemImage:"arrowshape.turn.up.right").frame(minHeight:44)
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(UniColor.link).buttonStyle(TactileButton())
    }

    private var decisions: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:10)) : AnyLayout(HStackLayout(spacing:12))
        return VStack(spacing:0) {
            MailRule()
            layout {
                UniMenu {
                    ForEach(LetterReturn.allCases) { item in
                        UniMenuOption(item.detail) { confirm(.sendBack,reason:item) }
                    }
                } label: {
                    HStack(spacing:6) {
                        Text("退回")
                        Image(systemName:"chevron.down").font(.caption)
                    }
                    .padding(.horizontal,16).padding(.vertical,10)
                    .frame(maxWidth:type.isAccessibilitySize ? .infinity : nil,minHeight:48)
                    .foregroundStyle(UniColor.link)
                    .background(UniColor.link.opacity(0.08),in:RoundedRectangle(cornerRadius:13,style:.continuous))
                }
                Button { confirm(.approve) } label: {
                    HStack(spacing:8) {
                        if busy { UniBusy().tint(.white) }
                        else { Label("通过并刊登",systemImage:"checkmark") }
                    }
                    .padding(.horizontal,12).padding(.vertical,10).frame(maxWidth:.infinity,minHeight:48)
                    .foregroundStyle(.white)
                    .background(UniColor.actionFill,in:RoundedRectangle(cornerRadius:13,style:.continuous))
                }
                .buttonStyle(TactileButton(scale:0.975))
            }
            .font(.headline)
            .frame(maxWidth:650).padding(.horizontal,20).padding(.vertical,12)
        }.background(UniColor.surface)
    }

    private func clear() {
        job = UUID()
        verified = nil
        current = nil
        loading = false
        decision = nil
        problem = nil
    }

    /// A slow refresh must not extend the time a photo or decision stays visible.
    @MainActor private func expire() async {
        guard let deadline = ActivityTime.parse(current?.holdUntil) else { return }
        while deadline > Date() {
            do { try await Task.sleep(for:.seconds(max(0.05,deadline.timeIntervalSinceNow))) }
            catch { return }
        }
        if !Task.isCancelled && deadline == ActivityTime.parse(current?.holdUntil) { clear() }
    }

    private func confirm(_ command: LetterReviewAction, reason: LetterReturn? = nil) {
        guard !busy, active, verified == identity, let row = current, row.read(at:Date()) != nil else { return }
        decision = Decision(command:command,version:row.version,reason:reason)
    }

    @MainActor private func observe() async {
        guard !Task.isCancelled else { return }
        clear()
        guard active else { return }
        let request = identity
        await reload()
        while !Task.isCancelled, identity == request, current != nil {
            do { try await Task.sleep(for:.seconds(20)) } catch { return }
            guard !Task.isCancelled, request == identity, current != nil else { return }
            if !busy { await reload() }
        }
    }

    @MainActor private func reload() async {
        let candidate = UUID(), scope = identity
        job = candidate
        loading = true
        defer { if job == candidate { loading = false } }
        do {
            let page = try await APIClient.shared.reviewLetters(.held)
            guard identity == scope,job == candidate,!Task.isCancelled else { return }
            let row = page.items.first { $0.id == id && $0.state == .held && $0.read(at:Date()) != nil }
            if current?.version != row?.version { decision = nil }
            current = row
            verified = scope
            problem = nil
        } catch {
            guard identity == scope,job == candidate,!Task.isCancelled else { return }
            current = nil
            verified = nil
            decision = nil
            problem = error.localizedDescription
        }
    }

    @MainActor private func decide(_ value: Decision) async {
        guard !busy, active, verified == identity, let row = current,
              row.version == value.version, row.read(at:Date()) != nil else { return }
        busy = true
        job = UUID()
        let scope = identity
        defer { busy = false }
        do {
            try await APIClient.shared.actOnLetter(row,value.command,reason:value.reason)
            if identity == scope { clear(); dismiss() }
        } catch {
            guard scope == identity else { return }
            clear()
            problem = error.localizedDescription
        }
    }
}

/// Review attachments are short-lived. Keep them out of the public image
/// pipeline, disk cache and the global URL credential store.
private struct ReviewPhoto: View {
    let source: String
    @State private var picture: UIImage?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        ZStack(alignment:.leading) {
            if let picture {
                Image(uiImage:picture).resizable().scaledToFit().accessibilityLabel("投稿配图")
            } else if failed {
                VStack(alignment:.leading,spacing:6) {
                    Label("配图无法核对，请交还或转交复核",systemImage:"exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(UniColor.link)
                    Button("重新加载配图") { retry += 1 }.frame(minHeight:44)
                }
            } else { UniBusy("正在读取配图") }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .task(id:retry) { await load() }
        .onDisappear { picture = nil }
    }

    @MainActor private func load() async {
        picture = nil
        failed = false
        guard let url = AppConfig.absoluteURL(source), url.user == nil, url.password == nil else {
            failed = true
            return
        }
        do {
            let data = try await bytes(url)
            guard !Task.isCancelled else { return }
            let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                            kCGImageSourceCreateThumbnailWithTransform:true,
                                            kCGImageSourceThumbnailMaxPixelSize:2200]
            guard data.count <= 10_485_760, let image = CGImageSourceCreateWithData(data as CFData,nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(image,0,options as CFDictionary)
            else { failed = true; return }
            picture = UIImage(cgImage:thumb)
        } catch { if !Task.isCancelled { failed = true } }
    }

    private func bytes(_ url: URL) async throws -> Data {
        #if DEBUG && UNIPO_PERSONAL
        if TrialEnvironment.shared.offline || url.host == TrialEnvironment.localURL.host {
            return try TrialMedia.imageData(url)
        }
        #endif
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        let (data,response) = try await session.data(from:url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
