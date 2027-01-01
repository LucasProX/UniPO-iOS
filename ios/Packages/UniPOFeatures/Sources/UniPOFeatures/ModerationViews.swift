import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

private extension ReportSeverity {
    var shade: Color {
        switch self {
        case .red: return UniColor.danger
        case .orange: return UniColor.foundLabel
        case .blue: return UniColor.shareCount
        case .gray: return UniColor.secondary
        }
    }
    var symbol: String {
        switch self {
        case .red: return "exclamationmark.triangle.fill"
        case .orange: return "exclamationmark"
        case .blue: return "equal"
        case .gray: return "minus"
        }
    }
}

private struct ReviewPriority: View {
    let value: ReportSeverity
    var body: some View {
        HStack(spacing:4) {
            Image(systemName:value.symbol).font(.caption2.bold()).accessibilityHidden(true)
            Text(value.title).font(.caption.bold())
        }
        .padding(.horizontal,8).padding(.vertical,5)
        .foregroundStyle(value.shade).background(value.shade.opacity(0.085),in:Capsule())
    }
}

/// Slide across the levels to preview a choice. The queue reloads once on
/// release. A cancelled gesture, or scrolling the large-type rail, changes nothing.
private struct ReportPrioritySwitch: View {
    @Binding var selection: ReportSeverity?
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 44
    @GestureState private var hover: Int?
    @Namespace private var marker
    private let values: [ReportSeverity?] = [nil] + ReportSeverity.allCases.map { Optional($0) }

    var body: some View {
        Group {
            if typeSize >= .xxLarge {
                ScrollView(.horizontal, showsIndicators: false) {
                    controls(expand: false)
                }
            } else {
                GeometryReader { bounds in
                    controls(expand: true)
                        .contentShape(Rectangle())
                        .highPriorityGesture(slide(width: bounds.size.width))
                }
            }
        }
        .frame(height: max(44, rowHeight))
        .padding(.horizontal, 3)
        .background(UniColor.ink.opacity(0.045), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("举报优先级")
    }

    private func controls(expand: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(values.indices, id: \.self) { index in
                let value = values[index]
                let active = value == selection
                let highlight = hover.map { $0 == index } ?? active
                Button { selection = value } label: {
                    HStack(spacing: 4) {
                        if let value {
                            Circle().fill(value.shade).frame(width: 7, height: 7)
                                .accessibilityHidden(true)
                        }
                        Text(value?.title ?? "全部")
                            .font(.subheadline.weight(highlight ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.86)
                    }
                    .padding(.horizontal, expand ? 1 : 13)
                    .frame(minWidth: 44, maxWidth: expand ? .infinity : nil, maxHeight: .infinity)
                    .foregroundStyle(highlight ? UniColor.ink : UniColor.secondary)
                    .background {
                        if highlight {
                            Capsule().fill(UniColor.surface)
                                .overlay(Capsule().strokeBorder(UniColor.ink.opacity(0.07)))
                                .shadow(color: .black.opacity(0.07), radius: 3, y: 1)
                                .padding(.vertical, 4)
                                .matchedGeometryEffect(id: "report.priority", in: marker)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? [.isSelected] : [])
                .accessibilityIdentifier("report.level." + (value?.rawValue ?? "ALL"))
            }
        }
        .animation(still ? nil : UniMotion.change, value: selection)
        .animation(still ? nil : UniMotion.feedback, value: hover)
    }

    private func index(_ move: DragGesture.Value, width: CGFloat) -> Int? {
        guard width > 0, abs(move.translation.width) > abs(move.translation.height),
              move.location.y >= -22, move.location.y <= max(44, rowHeight) + 22 else { return nil }
        let unit = min(1, max(0, move.location.x / width))
        let column = min(values.count - 1, Int(unit * CGFloat(values.count)))
        return direction == .rightToLeft ? values.count - 1 - column : column
    }

    private func slide(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($hover) { move, preview, _ in preview = index(move, width: width) }
            .onEnded { move in
                if let index = index(move, width: width) { selection = values[index] }
            }
    }
}

struct ModerationQueueView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case open, resolved, rejected, mine
        var id: String { rawValue }
        var title: String {
            switch self {
            case .open: return "待处理"
            case .resolved: return "已处理"
            case .rejected: return "已驳回"
            case .mine: return "工作记录"
            }
        }
        var status: String? { self == .open ? nil : rawValue.uppercased() }
    }
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var tab: Tab = .open
    @State private var level: ReportSeverity?
    @State private var cases: [ReportCase] = []
    @State private var nextBeforeId: Int64?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var generation = 0
    @State private var selectedCase: Int64?

    private var scope: String {
        "\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(phase == .active):\(tab.id):\(level?.id ?? "ALL")"
    }

    var body: some View {
        VStack(spacing:0) {
            UniChoiceBar("范围", selection:$tab, values:Tab.allCases) { $0.title }
                .padding(.horizontal,14).padding(.top,4)
            ReportPrioritySwitch(selection: $level)
                .padding(.horizontal, 14).padding(.top, 8)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    if tab == .mine {
                        Label("只显示我在本校处理过的举报", systemImage:"person.crop.circle.badge.checkmark")
                            .font(.footnote).foregroundStyle(UniColor.secondary)
                            .accessibilityIdentifier("report.my.decisions")
                    }
                    if isLoading && cases.isEmpty {
                        UniLoadingState("读取本校举报…")
                    } else if let errorMessage {
                        UniErrorState(errorMessage) { Task { await load(reset:true) } }
                    } else if cases.isEmpty {
                        UniEmptyState(icon:"checkmark.shield", title:tab == .open ? "暂无待处理举报" : "暂无记录",
                            message:level == nil ? "只展示当前任期内可处理的内容。" : "试试其他优先级。")
                    } else {
                        ForEach(cases) { item in
                            Button { selectedCase = item.id } label: { row(item) }
                            .buttonStyle(TactileButton(scale:0.986))
                            .accessibilityIdentifier("report.case.\(item.id)")
                        }
                        if nextBeforeId != nil {
                            Button { Task { await load(reset:false) } } label: {
                                if isLoading { UniBusy() } else { Text("继续加载").font(.callout.weight(.semibold)) }
                            }
                            .frame(maxWidth:.infinity,minHeight:48).disabled(isLoading)
                        }
                    }
                }
                .padding(.horizontal,16).padding(.vertical,14)
                .frame(maxWidth:680).frame(maxWidth:.infinity)
            }
            .refreshable { await load(reset:true) }
        }
        .background(UniColor.paper.ignoresSafeArea())
        .navigationTitle("举报审核").navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .task(id:scope) { await load(reset:true) }
        .uniNavigationDestination(item:$selectedCase) { id in
            ReportCaseDestination(caseID:id)
        }
        .onChange(of:selectedCase) { old,new in
            if old != nil && new == nil { Task { await load(reset:true) } }
        }
        .onChange(of:auth.authenticationRevision) { _,_ in selectedCase = nil }
        .onChange(of:auth.profile?.schoolId) { _,_ in selectedCase = nil }
        .onReceive(NotificationCenter.default.publisher(for:.campusReportsChanged)) { _ in
            Task { await load(reset:true) }
        }
    }

    private func row(_ kase: ReportCase) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:8) {
                ReviewPriority(value:kase.priority)
                Text(kase.categorySummary).font(.subheadline.weight(.semibold)).lineLimit(2)
                Spacer(minLength:2)
                Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(UniColor.tertiary)
            }
            if tab == .mine {
                Text(kase.resolutionNote ?? "本次处置未附说明")
                    .font(.callout).foregroundStyle(UniColor.inkSoft).lineLimit(3)
            } else {
                Text(kase.reviewExcerpt ?? (kase.isPendingPost ? "待审稿件，打开后核对查看权限。" : "原文未在队列展示"))
                    .font(.callout).foregroundStyle(UniColor.inkSoft).lineLimit(3)
            }
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text(kase.targetLabel)
                Text(kase.isSystemOnly ? "系统识别" : "\(kase.reportCount) 条举报")
                Spacer(minLength:3)
                Text(kase.resolutionLabel ?? kase.statusLabel)
                Text(RelativeTime.text(from:tab == .mine ? kase.handledAt : kase.lastReportedAt))
            }
            .font(.caption).foregroundStyle(UniColor.secondary)
        }
        .foregroundStyle(UniColor.ink)
        .frame(maxWidth:.infinity,alignment:.leading).padding(16)
        .background(UniColor.surface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
        .contentShape(Rectangle()).accessibilityElement(children:.combine)
    }

    private func load(reset: Bool) async {
        if !reset && isLoading { return }
        generation += 1
        let requestGeneration = generation, key = scope
        if reset { cases = []; nextBeforeId = nil }
        isLoading = true
        errorMessage = nil
        defer { if requestGeneration == generation { isLoading = false } }
        guard phase == .active, let ticket = CampusEditorSession(auth) else { cases=[]; return }
        do {
            let page = try await APIClient.shared.reportCases(status:tab.status,beforeId:reset ? nil : nextBeforeId,
                severity:level,expectedRevision:ticket.revision)
            guard !Task.isCancelled, requestGeneration == generation, scope == key else { return }
            let rows = page.items.filter { level == nil || $0.priority == level }
            let seen = Set(cases.map(\.id))
            cases += rows.filter { !seen.contains($0.id) }
            nextBeforeId = page.nextBeforeId
        } catch {
            guard requestGeneration == generation, scope == key, !Task.isCancelled else { return }
            cases = []
            nextBeforeId = nil
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "加载失败，请重试"
        }
    }
}

/// A queue row and its notification reach the exact same reading page as the feed.
/// The privileged case snapshot must never stand in for an ordinary, readable PO.
struct ReportCaseDestination: View {
    let caseID: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var reading: PostView?
    @State private var direct = false
    @State private var retry = 0
    @State private var error: String?
    @State private var opening: CampusEditorSession?

    var body: some View {
        Group {
            if let reading {
                PostDetailView(post:reading,pushed:true,reviewCaseID:caseID)
            } else if direct {
                ReportCaseDetailView(caseID:caseID,onChange:{})
            } else if let error {
                UniErrorState(error) { retry += 1 }
            } else {
                UniLoadingState("正在核对审核权限…")
            }
        }
        .privacySensitive()
        .onChange(of:auth.authenticationRevision) { _,_ in clear() }
        .onChange(of:auth.profile?.schoolId) { _,_ in clear() }
        .task(id:"\(caseID):\(phase == .active):\(retry)") {
            guard phase == .active, reading == nil, !direct else { return }
            if opening == nil { opening = CampusEditorSession(auth) }
            guard let ticket = opening, ticket.isActive(opening,in:auth) else { clear(); return }
            error = nil
            do {
                let detail = try await APIClient.shared.reportCase(id:caseID,expectedRevision:ticket.revision)
                guard !Task.isCancelled, phase == .active, ticket.isActive(opening,in:auth) else { return }
                let item = detail.kase
                guard item.id == caseID else { throw ToolIssue("请重新选择处理单。") }
                guard item.isOpen, item.targetType == "POST", item.targetStatus == "published" else {
                    direct = true
                    return
                }
                let original = try? await APIClient.shared.post(id:item.targetId)
                guard !Task.isCancelled, phase == .active, ticket.isActive(opening,in:auth) else { return }
                if let original, original.id == item.targetId, original.status == "published" {
                    reading = original
                } else {
                    direct = true
                }
            } catch let failure {
                guard !Task.isCancelled, phase == .active, ticket.isActive(opening,in:auth) else { return }
                error = (failure as? LocalizedError)?.errorDescription ?? "处理单暂时无法打开，请稍后重试。"
            }
        }
    }

    private func clear() {
        opening = nil
        reading = nil
        direct = false
        dismiss()
    }
}

/// Keep only the original version and target needed to re-authorize a requested shortcut.
struct PostReviewRoute: Hashable {
    let caseID: Int64
    let postID: Int64
    let version: Int
    let action: CaseAction?

    init(_ item:ReportCase, action:CaseAction? = nil) {
        caseID = item.id
        postID = item.targetId
        version = item.version
        self.action = action
    }
}

struct PostReviewStrip: View {
    let item: ReportCase
    let open: () -> Void

    var body: some View {
        Button(action:open) {
            HStack(spacing:9) {
                ReviewPriority(value:item.priority)
                VStack(alignment:.leading,spacing:3) {
                    Text("举报情况 · \(item.reportCount) 条")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                    Text(item.categorySummary)
                        .font(.caption).foregroundStyle(UniColor.secondary).lineLimit(2)
                }
                Spacer(minLength:2)
                Text(item.status == "PENDING" ? "查看并领取" : "查看详情")
                    .font(.caption.weight(.semibold)).foregroundStyle(UniColor.ink)
                Image(systemName:"chevron.right").font(.caption.weight(.medium))
                    .foregroundStyle(UniColor.secondary).accessibilityHidden(true)
            }
            .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
            .padding(.horizontal,12).padding(.vertical,6)
            .background(UniColor.paper,in:RoundedRectangle(cornerRadius:16,style:.continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.985))
        .accessibilityIdentifier("report.review.open")
        .padding(.vertical,6)
        .privacySensitive()
    }
}

/// 一张处理单：内容摘录、每条举报、领取与处置。处置理由必填，会进审计。
struct ReportCaseDetailView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    let caseID: Int64
    var shortcut: PostReviewRoute? = nil
    let onChange: () -> Void

    @State private var detail: ReportCaseDetail?
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var pendingAction: CaseAction?
    @State private var reason = ""
    @Environment(\.scenePhase) private var phase
    @State private var opening: CampusEditorSession?
    @State private var generation = 0
    @State private var original: ImageViewerTarget?
    @State private var photoID: Int64?
    @State private var checkedShortcut = false

    private var scope:String {
        "\(caseID):\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(phase == .active)"
    }

    var body: some View {
        UniDirectory(.management) {
            if let detail, phase == .active {
                reportBody(detail)
                actionSection(detail.kase)
            } else if let errorMessage {
                UniErrorState(errorMessage) { Task { await load() } }.listRowBackground(Color.clear)
            } else {
                UniLoadingState("正在核对审核权限…").listRowBackground(Color.clear)
            }
        }
        .privacySensitive()
        .navigationTitle("处理单 #\(String(caseID))")
        .navigationBarTitleDisplayMode(.inline)
        .task(id:scope) {
            guard phase == .active else {
                if phase == .background { conceal() }
                return
            }
            if opening == nil { opening = CampusEditorSession(auth) }
            guard let ticket = opening, ticket.isActive(opening,in:auth) else { conceal(); dismiss(); return }
            if !isWorking, pendingAction == nil, photoID == nil, original == nil { await load() }
        }
        .onChange(of:auth.authenticationRevision) { _,_ in conceal(); dismiss() }
        .onChange(of:auth.profile?.schoolId) { _,_ in conceal(); dismiss() }
        .onReceive(NotificationCenter.default.publisher(for:.campusReportsChanged)) { _ in
            guard phase == .active, !isWorking, pendingAction == nil, photoID == nil, original == nil else { return }
            Task { await load() }
        }
        .uniNavigationDestination(item:$photoID) { id in
            ReportPictureView(caseID:caseID,mediaID:id)
        }
        .fullScreenCover(item:$original) { target in
            PostImageViewer(urls:target.urls,index:target.index,restricted:target.restricted)
        }
        .fullScreenCover(item:$pendingAction) { action in
            if let kase = detail?.kase { reasonSheet(action,kase:kase) }
            else { CampusPageUnavailable("这项审核已不可用") }
        }
        .uniAlert("操作没有完成", isPresented: Binding(get: { errorMessage != nil && detail != nil },
                                                set: { if !$0 { errorMessage = nil } })) {
            Button("知道了", role:.cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    @ViewBuilder private func reportBody(_ detail:ReportCaseDetail) -> some View {
        let kase = detail.kase
        Section {
            HStack(spacing:8) {
                ReviewPriority(value:kase.priority)
                Text(kase.targetLabel).font(.subheadline.weight(.semibold))
                if !kase.isPendingPost, let status = kase.targetStatusLabel {
                    Text(status).font(.caption).foregroundStyle(UniColor.secondary)
                }
                Spacer(minLength:2)
                Text(kase.statusLabel).font(.caption.weight(.semibold)).foregroundStyle(UniColor.secondary)
            }
            if kase.targetType == "USER", let name = kase.targetUserNickname {
                LabeledContent("被举报人",value:name)
            }
            if let post = detail.reviewPost(viewer:auth.profile?.publicUid) {
                originalArticle(post)
                if let snapshot = kase.reviewExcerpt, snapshot != post.title + "\n" + post.content {
                    VStack(alignment:.leading,spacing:6) {
                        Text("举报时的摘录").font(.caption.weight(.semibold)).foregroundStyle(UniColor.secondary)
                        Text(snapshot).font(.subheadline).foregroundStyle(UniColor.inkSoft)
                    }
                }
            } else {
                Text(kase.reviewExcerpt ?? (kase.isPendingPost && kase.status == "PENDING" ? "请先领取，再核对当前稿件。" : "原文当前不可查看。"))
                    .font(.body).foregroundStyle(UniColor.ink)
            }
        }
        Section("举报记录（\(detail.reports.count)）") {
            ForEach(detail.reports) { report in
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text(report.categoryLabel).font(.subheadline.bold()).foregroundStyle(UniColor.ink)
                        Spacer(minLength:4)
                        Text(report.isSystem ? "系统识别" : RelativeTime.text(from:report.createdAt))
                            .font(.caption).foregroundStyle(UniColor.secondary)
                    }
                    if !report.isSystem, let note = report.detail, !note.isEmpty {
                        Text(note).font(.subheadline).foregroundStyle(UniColor.inkSoft)
                    }
                    if !report.isSystem, let ids = report.evidenceIds, !ids.isEmpty {
                        HStack(spacing:9) {
                            ForEach(Array(ids.prefix(3)),id:\.self) { id in
                                Button { photoID = id } label: {
                                    ReportPhoto(caseID:caseID, mediaID:id, compact:true)
                                }
                                .buttonStyle(TactileButton()).accessibilityLabel("查看证据图")
                                .accessibilityIdentifier("report.evidence.\(id)")
                            }
                        }
                    }
                }.padding(.vertical,3)
            }
        }
    }

    private func originalArticle(_ post:PostView) -> some View {
        let images = Array(post.streamPhotoURLs.prefix(9))
        return VStack(alignment:.leading,spacing:9) {
            HStack(spacing:5) {
                Image(systemName:"doc.text")
                Text("当前原文")
                if post.anonymous == true { Text("· 匿名来信") }
            }.font(.caption.weight(.semibold)).foregroundStyle(UniColor.secondary)
            if !post.title.isEmpty { Text(post.title).font(.headline) }
            if !post.content.isEmpty { Text(post.content).font(.body).foregroundStyle(UniColor.inkSoft) }
            if !images.isEmpty {
                let layout = PostMediaGrid.layout(for:images.count)
                PostMediaGrid(urls:images,spacing:4,cornerRadius:14,restricted:post.anonymous == true) { index in
                    original = ImageViewerTarget(urls:images,index:index,restricted:post.anonymous == true)
                }
                .aspectRatio(CGFloat(layout.columns)/CGFloat(layout.rows),contentMode:.fit)
                .frame(maxWidth:images.count == 1 ? 160 : 420,alignment:.leading)
            }
        }
        .foregroundStyle(UniColor.ink).frame(maxWidth:.infinity,alignment:.leading)
    }

    private func conceal() {
        generation += 1
        detail = nil
        errorMessage = nil
        pendingAction = nil
        photoID = nil
        original = nil
        reason = ""
    }

    @ViewBuilder
    private func actionSection(_ kase: ReportCase) -> some View {
        let mine = kase.assigneeUid != nil && kase.assigneeUid == auth.profile?.publicUid
        if !kase.isOpen {
            Section("结果") {
                LabeledContent("处理结果", value: kase.resolutionLabel ?? kase.statusLabel)
                if let note = kase.resolutionNote { Text(note).uniFont(13).foregroundStyle(UniColor.inkSoft) }
                LabeledContent("时间", value: RelativeTime.text(from: kase.handledAt))
            }
        } else if kase.status == "PENDING" {
            Section {
                Button {
                    Task { await claim(kase) }
                } label: {
                    HStack {
                        Spacer()
                        if isWorking { UniBusy() } else { Text("领取这张单").uniFont(15, weight: .semibold) }
                        Spacer()
                    }
                }
                .disabled(isWorking)
                .accessibilityIdentifier("report.claim")
            } footer: {
                Text("领取后其他审核员不能处理这张单。")
            }
        } else if mine && kase.isPendingPost && detail?.reviewPost(viewer:auth.profile?.publicUid) == nil {
            Section {
                Button("重新核对稿件") { Task { await load() } }
                    .disabled(isWorking)
            } footer: {
                Text("未取得有效原文，暂时无法处置。")
            }
        } else if mine {
            Section {
                ForEach(CaseAction.available(for: kase)) { action in
                    Button(role: action == .deleteContent ? .destructive : nil) {
                        reason = ""
                        pendingAction = action
                    } label: {
                        Text(action.title(for: kase)).uniFont(15, weight: .semibold)
                    }
                    .disabled(isWorking)
                    .accessibilityIdentifier("report.action." + action.rawValue)
                }
            } header: {
                Text("处置")
            } footer: {
                Text(kase.isPendingPost ? "请核对稿件后选择通过、隐藏或删除。隐藏后作者可以申诉，删除仍保留处理记录。" :
                     "结果会通知举报人。隐藏后作者可以申诉，删除后将停止展示并保留处理记录。")
            }
        } else {
            Section {
                Text("\(kase.assigneeNickname ?? "其他审核员") 正在处理这张单。")
                    .uniFont(14).foregroundStyle(UniColor.secondary)
            }
        }
    }

    private func reasonSheet(_ action: CaseAction, kase: ReportCase) -> some View {
        NavigationStack {
            UniEditor {
                Section {
                    TextField("写下判断依据（必填，会记入审计）", text: $reason, axis: .vertical)
                        .lineLimit(3...6)
                } footer: {
                    Text(action == .deleteContent ? "删除后无法从客户端恢复。会保留原始记录及处置依据。" : "只写事实，不要写举报人信息。")
                }
                Section("常用理由") {
                    ForEach(presets(action), id: \.self) { preset in
                        Button(preset) { reason = preset }
                    }
                }
            }
            .navigationTitle(action.title(for: kase))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .topBarLeading) { Button("取消") { pendingAction = nil } }
                UniTopItem(placement: .topBarTrailing) {
                    Button(action == .deleteContent ? "确认删除" : "确认") {
                        let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                        pendingAction = nil
                        Task { await resolve(kase, action: action, reason: text) }
                    }
                    .fontWeight(.semibold)
                    .disabled(reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || reason.utf16.count > 500)
                    .accessibilityIdentifier("report.confirm")
                }
            }
        }

    }

    private func presets(_ action: CaseAction) -> [String] {
        switch action {
        case .removeContent, .hideContent, .deleteContent: return ["引流或广告", "诈骗或虚假信息", "人身攻击或骚扰", "色情低俗", "泄露他人隐私"]
        case .approveContent: return ["正常二手转让", "正常组队或找搭子", "正常经验分享"]
        case .noViolation: return ["内容正常，未发现违规", "属于正常讨论或观点分歧"]
        case .handled: return ["已私下提醒作者", "已交给平台管理员处理账号"]
        }
    }

    private func load() async {
        guard phase == .active, let ticket = opening, ticket.isActive(opening,in:auth) else { return }
        generation += 1
        let request = generation
        detail = nil
        errorMessage = nil
        do {
            let fresh = try await APIClient.shared.reportCase(id:caseID,expectedRevision:ticket.revision)
            guard !Task.isCancelled, request == generation, ticket.isActive(opening,in:auth), phase == .active else { return }
            guard fresh.kase.id == caseID else { throw ToolIssue("请重新核对处理单。") }
            if let shortcut, fresh.kase.targetType != "POST" || fresh.kase.targetId != shortcut.postID {
                throw ToolIssue("原帖或处理单已变化，请重新打开。")
            }
            detail = fresh
            if !checkedShortcut, let shortcut, let action = shortcut.action {
                checkedShortcut = true
                let current = fresh.kase
                guard current.status == "IN_PROGRESS", current.version == shortcut.version,
                      current.assigneeUid != nil, current.assigneeUid == auth.profile?.publicUid,
                      CaseAction.available(for:current).contains(action) else {
                    errorMessage = "处理单有更新，请重新核对证据和处置方式。"
                    return
                }
                reason = ""
                pendingAction = action
            }
        } catch {
            guard request == generation, ticket.isActive(opening,in:auth), !Task.isCancelled else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "加载失败，请重试"
        }
    }

    private func claim(_ kase: ReportCase) async {
        guard !isWorking, let ticket = opening, ticket.isActive(opening,in:auth), phase == .active else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let claimed = try await APIClient.shared.claimReportCase(id:kase.id,version:kase.version,
                                                                    expectedRevision:ticket.revision)
            guard ticket.isActive(opening,in:auth), claimed.id == caseID, !Task.isCancelled else { return }
            onChange()
            await load()
        } catch {
            guard ticket.isActive(opening,in:auth) else { return }
            await failed(error)
        }
    }

    private func resolve(_ kase: ReportCase, action: CaseAction, reason: String) async {
        guard !isWorking, let ticket = opening, ticket.isActive(opening,in:auth), phase == .active,
              kase.id == caseID, kase.version == detail?.kase.version, CaseAction.available(for:kase).contains(action),
              !kase.isPendingPost || detail?.reviewPost(viewer:auth.profile?.publicUid) != nil
        else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let final = try await APIClient.shared.resolveReportCase(id:kase.id,version:kase.version,action:action,
                                                                    reason:reason,expectedRevision:ticket.revision)
            guard ticket.isActive(opening,in:auth), !Task.isCancelled else { return }
            guard final.id == caseID, final.targetType == kase.targetType, final.targetId == kase.targetId,
                  !final.isOpen else { throw ToolIssue("处理单状态已变化，请重新核对。") }
            if final.targetType == "POST", ["deleted","removed"].contains(final.targetStatus ?? "") {
                NotificationCenter.default.post(name:.unipoPostDeleted,object:final.targetId)
            }
            onChange()
            NotificationCenter.default.post(name:.unipoNotificationsRead,object:nil)
            dismiss()
        } catch {
            guard ticket.isActive(opening,in:auth) else { return }
            await failed(error)
        }
    }

    private func failed(_ error:Error) async {
        // A stale version never silently replaces the decision input or retries the action.
        let message = (error as? LocalizedError)?.errorDescription ?? "操作失败，请重新核对"
        await load()
        if detail != nil { errorMessage = message }
    }
}

private struct ReportPictureView: View {
    let caseID,mediaID:Int64
    var body: some View {
        ScrollView {
            ReportPhoto(caseID:caseID,mediaID:mediaID,compact:false)
                .padding(14).frame(maxWidth:740).frame(maxWidth:.infinity)
        }
        .navigationTitle("举报证据").navigationBarTitleDisplayMode(.inline)
        .background(UniColor.paper.ignoresSafeArea()).privacySensitive()
    }
}

private struct ReportPhoto: View {
    let caseID,mediaID:Int64
    let compact:Bool
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var image:UIImage?
    @State private var failed = false
    @State private var retry = 0

    private var key:String {
        "\(caseID):\(mediaID):\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(phase == .active):\(retry)"
    }

    var body: some View {
        Group {
            if let image, phase == .active {
                if compact {
                    Image(uiImage:image).resizable().scaledToFill().frame(width:78,height:78).clipped()
                } else { Image(uiImage:image).resizable().scaledToFit() }
            } else if failed {
                if compact { Image(systemName:"photo.badge.exclamationmark").foregroundStyle(UniColor.secondary) }
                else { UniErrorState("证据图已不可用，请重新核对权限") { retry += 1 } }
            } else { UniBusy() }
        }
        .frame(width:compact ? 78 : nil,height:compact ? 78 : nil)
        .frame(minHeight:compact ? 78 : 180)
        .background(UniColor.mist,in:RoundedRectangle(cornerRadius:14))
        .clipShape(RoundedRectangle(cornerRadius:14)).privacySensitive()
        .task(id:key) {
            image = nil
            failed = false
            let active = key
            guard phase == .active, auth.isAuthenticated else { return }
            do {
                let data = try await APIClient.shared.reportEvidence(caseID:caseID,mediaID:mediaID,
                    expectedRevision:auth.authenticationRevision)
                guard !Task.isCancelled, active == key else { return }
                guard let fresh = UIImage(data:data) else { throw URLError(.cannotDecodeContentData) }
                image = fresh
            } catch {
                if !Task.isCancelled, active == key { failed = true }
            }
        }
        .onDisappear { image = nil }
    }
}

struct ModerationChip: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .uniFont(11, weight: .semibold)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.1), in: Capsule())
    }
}
