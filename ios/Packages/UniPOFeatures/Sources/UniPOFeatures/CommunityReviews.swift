import SwiftUI
import UniPOCore
import UniPOUI

struct FlagForm: View {
    let kind: CommunityObject
    let id: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var category = ""
    @State private var detail = ""
    @State private var busy = false
    @State private var error: String?
    @State private var receipt: CommunityFlag?
    private let reasons = ["诈骗及引流", "未经同意公开隐私", "冒犯或骚扰", "虚假信息", "侵权或违规文件", "其他"]
    private var reason: String {
        [category, detail.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            Group {
                if let receipt {
                    UniFeedback {
                        Label("已收到你的举报", systemImage: "checkmark.shield")
                    } description: {
                        Text("记录编号 \(String(receipt.id))。可在「闲置与圈子」查看进度。")
                    } actions: {
                        UniNavigationLink("查看处理记录") { CommunityReceiptView(id: receipt.id) }.buttonStyle(UniAction())
                    }
                    .uniFeedbackPage()
                } else {
                    UniEditor {
                        Section("举报原因") {
                            ForEach(reasons, id: \.self) { item in
                                Button {
                                    category = item
                                } label: {
                                    HStack {
                                        Text(item).foregroundStyle(.primary)
                                        Spacer()
                                        if category == item { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                        Section {
                            TextField("补充你看到的情况", text: $detail, axis: .vertical).lineLimit(4...9)
                        } footer: {
                            Text("\(reason.utf16.count)/400    请勿填入真实姓名、联系方式或私信全文。")
                        }
                        if let error { Text(error).foregroundStyle(UniColor.danger) }
                        Button("提交举报") { Task { await submit() } }
                            .disabled(reason.isEmpty || reason.utf16.count > 400 || busy)
                    }
                }
            }
            .navigationTitle("举报" + kind.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement: .cancellationAction) { UniBarButton(.close) { dismiss() } } }
        }
        .interactiveDismissDisabled(busy)
        .onChange(of: auth.authenticationRevision) { _, _ in dismiss() }
    }

    private func submit() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let revision = auth.authenticationRevision
        do {
            let item = try await APIClient.shared.reportCommunity(kind, id: id, reason: reason)
            if auth.authenticationRevision == revision { receipt = item }
        } catch { if auth.authenticationRevision == revision { self.error = error.localizedDescription } }
    }
}

struct CommunityReviews: View {
    private enum ReviewGroup: String, CaseIterable {
        case mine = "我的举报", author = "我的申诉", queue = "待处理", appeals = "独立复核"
    }

    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var group: ReviewGroup = .mine
    @State private var reviewer = false
    @State private var list = CommunityList<CommunityFlag>()
    @State private var actions = CommunityList<CommunityAction>()

    var body: some View {
        VStack {
            UniChoiceBar("所在列表", selection: $group, values: reviewer ? ReviewGroup.allCases : [.mine, .author]) { $0.rawValue }.padding(.horizontal)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if group == .author {
                        Text("下架后 7 天内可申请一次复核。首次审核员和相关当事人须回避。")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.vertical)
                        ForEach(actions.rows) { item in
                            UniNavigationLink {
                                CommunityReceiptView(id: item.id)
                            } label: {
                                row(item.kind, item.progress, item.title, item.id, item.decidedAt)
                            }.buttonStyle(.plain)
                            Divider()
                        }
                        CommunityFooter(page: actions, empty: "近期没有已下架的内容",
                                        icon: "checkmark.shield") { await load(more: $0) }
                    } else {
                        if group == .appeals {
                            Text("仅列出与你无关、由另一位同学首次处理的案件。")
                                .font(.subheadline).foregroundStyle(.secondary).padding(.vertical)
                        }
                        ForEach(list.rows) { flag in
                            UniNavigationLink {
                                if group == .mine { CommunityReceiptView(id: flag.id) }
                                else { FlagReview(id: flag.id) { list.remove(flag.id) } }
                            } label: {
                                row(flag.kind, flag.progress, group == .appeals ? (flag.decision ?? "") : flag.reason, flag.id, flag.createdAt)
                            }.buttonStyle(.plain)
                            Divider()
                        }
                        CommunityFooter(page: list, empty: group == .mine ? "还没有相关举报" : "没有待处理记录",
                                        icon: "checkmark.shield") { await load(more: $0) }
                    }
                }.padding(.horizontal, 18)
            }.refreshable { await load() }
        }
        .privacySensitive()
        .navigationTitle("闲置与圈子").navigationBarTitleDisplayMode(.inline)
        .onChange(of: auth.authenticationRevision) { _, _ in
            reviewer = false
            group = .mine
            list.clear()
            actions.clear()
        }
        .task(id: auth.authenticationRevision) {
            let revision = auth.authenticationRevision
            let capabilities = try? await APIClient.shared.capabilities()
            if !Task.isCancelled && revision == auth.authenticationRevision {
                reviewer = capabilities?.canReviewCommunity(school: auth.profile?.schoolId) == true
                if !reviewer && (group == .queue || group == .appeals) { group = .mine }
            }
        }
        .task(id: "\(auth.authenticationRevision)-\(group.rawValue)-\(phase == .active)") {
            list.clear()
            actions.clear()
            if phase == .active { await load(clear: true) }
        }
    }

    private func row(_ kind: String, _ status: String, _ body: String, _ id: Int64, _ stamp: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(CommunityObject(rawValue: kind)?.title ?? "校园内容").font(.headline)
                Spacer()
                Text(status).font(.caption.weight(.semibold)).foregroundStyle(UniColor.link)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
            }
            Text(body).font(.body).lineLimit(3).multilineTextAlignment(.leading)
            Text("#\(String(id))  ·  \(MessageTimeline.label(stamp))").font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 14).contentShape(Rectangle())
    }

    private func load(clear: Bool = false, more: Bool = false) async {
        let revision = auth.authenticationRevision
        let scope = group
        if scope == .author {
            await actions.reload(clear: clear, more: more) { cursor in
                let result = try await APIClient.shared.actionsOnMyContent(cursor: cursor)
                guard revision == auth.authenticationRevision, scope == group else { throw CancellationError() }
                return result
            }
        } else {
            await list.reload(clear: clear, more: more) { cursor in
                let result: CommunityPage<CommunityFlag>
                if scope == .appeals { result = try await APIClient.shared.appealsForReview(cursor: cursor) }
                else { result = try await APIClient.shared.communityFlags(mine: scope == .mine, cursor: cursor) }
                guard revision == auth.authenticationRevision, scope == group else { throw CancellationError() }
                return result
            }
        }
    }
}

private struct FlagReview: View {
    let id: Int64
    let complete: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var record: CommunityEvidence?
    @State private var reason = ""
    @State private var decision: Bool?
    @State private var busy = false
    @State private var error: String?

    private var appeal: Bool { record?.appeal == true }
    private var change: String { appeal ? "撤销原处理" : "下架内容" }
    private var keep: String { appeal ? "维持原处理" : (record?.active == true ? "未发现违规" : "说明并结案") }

    var body: some View {
        UniEditor {
            if phase == .active, let record {
                Section("举报说明") { Text(record.flag.reason) }
                if appeal {
                    Section("初次处理") { Text(record.flag.decision ?? "") }
                    Section("作者说明") { Text(record.statement ?? "") }
                }
                Section {
                    if record.active {
                        Text(record.text)
                        ForEach(record.attachments ?? []) { file in
                            UniNavigationLink {
                                ReviewProofView(id: id, attachment: file)
                            } label: {
                                Label(file.displayName, systemImage: file.type.hasPrefix("image/") ? "photo" : "doc.text")
                            }.disabled(!file.supported)
                        }
                    } else {
                        Text(record.changed == true ? "原内容已经修改，无法处理新版本。" : "原内容已不可访问。")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("被举报的内容")
                } footer: {
                    Text("请先核对所列材料。访问和处理会留有审核记录。请勿截屏或转发。")
                }
                Section("给当事人的说明") {
                    TextField("写清事实、依据及结论，不披露举报人身份", text: $reason, axis: .vertical)
                        .lineLimit(3...7)
                    Text("\(reason.utf16.count)/200").font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Button(keep) { decision = false }
                    if record.active {
                        Button(change, role: appeal ? nil : .destructive) { decision = true }
                    }
                }.disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reason.utf16.count > 200 || busy)
            } else if error == nil { UniBusy() }
            if let error { UniErrorState(error) { Task { await load() } } }
        }
        .privacySensitive()
        .navigationTitle((appeal ? "独立复核" : "核实举报") + " #\(id)").navigationBarTitleDisplayMode(.inline)
        .task(id: "\(auth.authenticationRevision)-\(phase == .active)") {
            record = nil
            decision = nil
            if phase == .active { await load() }
        }
        .onChange(of: auth.authenticationRevision) { _, _ in reason = ""; dismiss() }
        .uniConfirmationDialog("确认提交处理结果？", isPresented: Binding(get: { decision != nil },
                            set: { if !$0 { decision = nil } }), titleVisibility: .visible, presenting: decision) { positive in
            Button(positive ? change : keep, role: positive && !appeal ? .destructive : nil) { Task { await submit(positive) } }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text(appeal ? "复核结果会通知当事人。撤销处理后，商品需由卖家自行上架，已售商品保持已售。" :
                         "处理结果将通知当事人。下架后作者有 7 天申诉期。")
        }
    }

    private func load() async {
        let revision = auth.authenticationRevision
        error = nil
        record = nil
        do {
            let next = try await APIClient.shared.communityEvidence(id)
            if !Task.isCancelled && revision == auth.authenticationRevision && phase == .active { record = next }
        } catch { if !Task.isCancelled && revision == auth.authenticationRevision { self.error = error.localizedDescription } }
    }

    private func submit(_ positive: Bool) async {
        guard !busy, let record, record.active || !positive else { return }
        let revision = auth.authenticationRevision
        busy = true
        defer { busy = false }
        do {
            if record.appeal { _ = try await APIClient.shared.reviewCommunityAppeal(id, restore: positive, reason: reason) }
            else { _ = try await APIClient.shared.decideCommunityFlag(id, remove: positive, reason: reason) }
            guard revision == auth.authenticationRevision else { return }
            complete()
            NotificationCenter.default.post(name: .channelsChanged, object: nil)
            NotificationCenter.default.post(name: .marketChanged, object: nil)
            dismiss()
        } catch { if revision == auth.authenticationRevision { self.error = error.localizedDescription } }
    }
}
