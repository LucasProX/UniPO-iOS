import SwiftUI
import UniPOCore
import UniPOUI

struct CommunityReceiptView: View {
    let id: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var receipt: CommunityReceipt?
    @State private var error: String?
    @State private var note = ""
    @State private var confirm = false
    @State private var sending = false
    @State private var operation = UUID()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if phase == .active, let receipt {
                    switch receipt {
                    case .report(let data): report(data)
                    case .action(let data): action(data)
                    }
                } else if error == nil { UniBusy().frame(maxWidth: .infinity) }
                if let error { UniErrorState(error) { Task { await refresh() } } }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .privacySensitive()
        .navigationTitle("处理进度").navigationBarTitleDisplayMode(.inline)
        .task(id: "\(auth.authenticationRevision)-\(phase == .active)") {
            receipt = nil
            if phase == .active { await refresh() }
        }
        .onChange(of: auth.authenticationRevision) { _, _ in note = ""; confirm = false }
        .refreshable { await refresh() }
        .uniConfirmationDialog("确认提交申诉？", isPresented: $confirm, titleVisibility: .visible) {
            Button("提交申诉") { Task { await appeal() } }
            Button("再检查一下", role: .cancel) {}
        } message: { Text("本次处理只可申请一次复核。提交后无法替换说明。") }
    }

    private func header(_ data: String, _ kind: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(data + "  /  " + (CommunityObject(rawValue: kind)?.title ?? "校园内容") + "  #\(id)",
                  systemImage: "checkmark.shield").font(.subheadline).foregroundStyle(.secondary)
            Text(title).font(.title.bold())
        }
    }

    private func step(_ title: String, _ stamp: String?, _ text: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(UniColor.link).frame(width: 9, height: 9).padding(.top, 5)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if let stamp { Text(MessageTimeline.label(stamp)).font(.caption).foregroundStyle(.secondary) }
                if let text, !text.isEmpty { Text(text).font(.body).lineSpacing(4) }
            }
        }
    }

    @ViewBuilder private func report(_ data: CommunityFlag) -> some View {
        header("我的举报", data.kind, data.progress)
        Divider()
        step("已提交举报", data.createdAt, data.reason)
        if let date = data.decidedAt { step(data.status == "DISMISSED" ? "未下架" : "已下架", date, data.decision) }
        if data.appealState == "PENDING" { step("独立复核中", nil, "结束后会向你发送站内通知。") }
        if let date = data.reviewedAt { step(data.status == "RESTORED" ? "已撤销原处理" : "维持原处理", date, nil) }
        Text("对方不会看到你的身份或举报原文。").font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private func action(_ data: CommunityAction) -> some View {
        header("我的申诉", data.kind, data.progress)
        Text(data.title).foregroundStyle(.secondary)
        Divider()
        step("已下架", data.decidedAt, data.reason)
        if let date = data.appealedAt { step("已申请独立复核", date, data.statement) }
        if let date = data.reviewedAt { step(data.progress, date, data.review) }
        if data.canAppeal {
            VStack(alignment: .leading, spacing: 12) {
                Text("请在 \(MessageTimeline.label(data.appealUntil)) 前提交说明。由与本案无关的另一位同学复核。").font(.subheadline)
                TextField("请说明事实和可核实的线索，勿填写个人敏感信息。", text: $note, axis: .vertical)
                    .lineLimit(5...12).padding(14).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
                Text("\(note.utf16.count)/600").font(.caption).foregroundStyle(.secondary)
                Button { confirm = true } label: { Text("申请独立复核").frame(maxWidth: .infinity) }
                    .buttonStyle(UniAction(primary:true)).controlSize(.large)
                    .disabled(sending || note.utf16.count > 600 || note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } else if data.state == "PENDING" {
            Text("复核完成后会向你发送站内通知。").font(.subheadline).foregroundStyle(.secondary)
        } else if data.state == "RESTORED" && data.kind == "MARKET" {
            Text("未售商品需由你重新上架，已售商品保持已售。取消的面交不会恢复。").font(.subheadline)
            UniNavigationLink("查看我的商品") { AnyView(MarketProduct(id: data.objectId)) }.buttonStyle(UniAction())
        }
    }

    private func refresh() async {
        guard !sending else { return }
        let revision = auth.authenticationRevision
        let token = UUID()
        operation = token
        error = nil
        do {
            let next = try await APIClient.shared.communityReceipt(id)
            guard !Task.isCancelled, phase == .active, revision == auth.authenticationRevision, token == operation else { return }
            receipt = next
        } catch {
            if !Task.isCancelled, token == operation, revision == auth.authenticationRevision { self.error = error.localizedDescription }
        }
    }

    private func appeal() async {
        guard !sending, case .action(let action)? = receipt, action.canAppeal else { return }
        let revision = auth.authenticationRevision
        sending = true
        operation = UUID()
        error = nil
        defer { sending = false }
        do {
            let result = try await APIClient.shared.appealCommunityAction(id, statement: note.trimmingCharacters(in: .whitespacesAndNewlines))
            guard revision == auth.authenticationRevision else { return }
            note = ""
            receipt = .action(result)
        } catch { if revision == auth.authenticationRevision { self.error = error.localizedDescription } }
    }
}
