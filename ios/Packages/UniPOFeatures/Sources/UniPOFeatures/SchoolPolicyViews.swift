import SwiftUI
import UniPOCore
import UniPOUI

/// Show the review entry only when a current, non-recused open case actually belongs to this PO.
struct PostReportAccess: ViewModifier {
    let post:Int64
    let eligible:Bool
    let requestedCase: Int64?
    @Binding var available: ReportCase?
    @Binding var selection: PostReviewRoute?
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var refresh = 0

    func body(content:Content) -> some View {
        content
            .task(id:"\(post):\(eligible):\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(phase == .active):\(refresh)") {
                available = nil
                guard eligible, phase == .active, let ticket = CampusEditorSession(auth) else { return }
                let grant = try? await APIClient.shared.capabilities()
                guard !Task.isCancelled, ticket.isActive(ticket,in:auth), grant?.canHandleReports == true else { return }
                let page = try? await APIClient.shared.reportCases(postId:post,expectedRevision:ticket.revision)
                guard !Task.isCancelled, ticket.isActive(ticket,in:auth), phase == .active else { return }
                available = page?.items.first(where: { item in
                    item.isOpen && item.targetType == "POST" && item.targetId == post &&
                        (requestedCase == nil || requestedCase == item.id)
                })
            }
            .onReceive(NotificationCenter.default.publisher(for:.campusReportsChanged)) { _ in refresh += 1 }
            .uniNavigationDestination(item:$selection) { route in
                ReportCaseDetailView(caseID:route.caseID,shortcut:route) { refresh += 1 }
            }
            .onChange(of:selection) { old,new in
                if old != nil && new == nil { refresh += 1 }
            }
    }
}

struct SchoolWordListView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var page:CampusEditorSession?
    @State private var saved:SchoolWordList?
    @State private var terms = [String]()
    @State private var entry = ""
    @State private var query = ""
    @State private var editing:String?
    @State private var errorMessage:String?
    @State private var saving = false
    @State private var loading = false
    @State private var requiresReload = false
    @State private var confirmingReload = false
    @State private var confirmPublish = false
    @State private var generation = 0
    @State private var confirmation:String?
    @FocusState private var focus:Bool

    private var dirty:Bool { saved.map { $0.terms != terms } ?? false }
    private var hasInput:Bool { !SchoolWordList.canonical(entry).isEmpty }
    private var visible:[String] {
        let value = SchoolWordList.canonical(query)
        return value.isEmpty ? terms : terms.filter { $0.contains(value) }
    }
    private var identifier:String {
        "\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(phase == .active)"
    }

    var body: some View {
        Group {
            if let saved, phase == .active { editor(saved) }
            else if let errorMessage {
                UniErrorState(errorMessage) { Task { await load(replace:true) } }
            } else { UniLoadingState("核对学校和任期…") }
        }
        .background(UniColor.paper.ignoresSafeArea())
        .navigationTitle("本校词库").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.topBarTrailing) {
                if saving { UniBusy() }
                else if dirty, !requiresReload {
                    Button("发布") { focus = false; confirmPublish = true }
                        .fontWeight(.semibold).disabled(loading || hasInput || editing != nil)
                        .accessibilityIdentifier("school.words.save")
                } else {
                    Button { reloadButton() } label: {
                        Image(systemName:"arrow.clockwise").frame(width:44,height:44)
                    }.accessibilityLabel("刷新词库").disabled(loading)
                }
            }
        }
        .task(id:identifier) {
            guard phase == .active else { return }
            if page == nil { page = CampusEditorSession(auth) }
            await load(replace:false)
        }
        .onChange(of:auth.authenticationRevision) { _,_ in clear(); dismiss() }
        .onChange(of:auth.profile?.schoolId) { _,_ in clear(); dismiss() }
        .onReceive(NotificationCenter.default.publisher(for:.campusWordListChanged)) { _ in
            if !saving && phase == .active { Task { await load(replace:false) } }
        }
        .uniAlert("载入最新词库？",isPresented:$confirmingReload) {
            Button("放弃本次修改",role:.destructive) { Task { await load(replace:true) } }
            Button("取消",role:.cancel) {}
        } message: { Text("当前未发布的修改会被替换。") }
        .uniAlert(terms.isEmpty ? "发布空词库？" : "发布本校词库？",isPresented:$confirmPublish) {
            Button("确认发布") { Task { await publish() } }.accessibilityIdentifier("school.words.confirm")
            Button("取消",role:.cancel) {}
        } message: {
            Text(terms.isEmpty ? "已同步的成员将停用本校词条，平台规则仍有效。" :
                 "本校成员同步后，发帖和评论前将在设备上检查这 \(terms.count) 条词。")
        }
    }

    private func editor(_ current:SchoolWordList) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:16) {
                    VStack(alignment:.leading,spacing:11) {
                        HStack(spacing:12) {
                            UniInsetIcon("text.badge.checkmark",accent:.aqua,size:43)
                            VStack(alignment:.leading,spacing:3) {
                                Text("本校发布规则").font(.headline)
                                Text("当前版本 \(current.version) · \(current.terms.count) 条")
                                    .font(.caption).foregroundStyle(UniColor.secondary)
                            }
                            Spacer()
                        }
                        Text("词库会同步给本校成员。发帖前在本机检查，草稿不上传。请用具体短语，避免误伤正常讨论。")
                            .font(.footnote).foregroundStyle(UniColor.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    .padding(16).uniInsetCard(.aqua)
                    if requiresReload {
                        Button { reloadButton() } label: {
                            Label("有新版本，请重新核对",systemImage:"arrow.clockwise")
                                .font(.subheadline.weight(.semibold)).frame(minHeight:44)
                        }.buttonStyle(TactileButton())
                    }
                    if let confirmation {
                        Label(confirmation,systemImage:"checkmark.circle").font(.subheadline.weight(.semibold))
                    }
                    if let errorMessage { Text(errorMessage).foregroundStyle(UniColor.danger).font(.subheadline) }
                    input
                    HStack {
                        Text("词条").font(.headline)
                        Text("\(terms.count) / 500").font(.caption.monospacedDigit()).foregroundStyle(UniColor.secondary)
                        Spacer()
                        if dirty {
                            Button("撤销改动") { confirmingReload = true }.font(.subheadline)
                        }
                    }
                    if terms.count >= 12 || !query.isEmpty { UniSearchField(text:$query,prompt:"在本校词库中查找") }
                    if visible.isEmpty {
                        Text(query.isEmpty ? "暂无本校限制词条" : "没有匹配的词条")
                            .font(.callout).foregroundStyle(UniColor.secondary).padding(.vertical,12)
                    }
                    ForEach(visible,id:\.self) { term in termRow(term) }
                }
                .padding(.horizontal,18).padding(.vertical,18).frame(maxWidth:680).frame(maxWidth:.infinity)
                .disabled(saving || loading)
            }
            .foregroundStyle(UniColor.ink)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of:editing) { _,term in
                guard term != nil else { return }
                withAnimation(still ? nil : UniMotion.change) {
                    proxy.scrollTo("word.input",anchor:.center)
                }
            }
        }
    }

    private var input:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                TextField("例如「有偿代签到」",text:$entry)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($focus).submitLabel(.done).onSubmit { applyEntry() }
                    .padding(.horizontal,14).frame(minHeight:47)
                    .background(UniColor.surface,in:RoundedRectangle(cornerRadius:15))
                    .accessibilityIdentifier("school.words.entry")
                Button(editing == nil ? "添加" : "替换") { applyEntry() }
                    .font(.subheadline.weight(.semibold)).padding(.horizontal,14).frame(minHeight:45)
                    .foregroundStyle(UniColor.actionInk)
                    .background(UniColor.actionFill,in:RoundedRectangle(cornerRadius:15))
                    .buttonStyle(TactileButton()).disabled(!hasInput || requiresReload)
                    .accessibilityIdentifier("school.words.add")
            }
            if editing != nil {
                Button("取消编辑") { editing = nil; entry = ""; focus = false }
                    .font(.subheadline).frame(minHeight:44)
            } else {
                Text("每条最多 32 字。添加或移除后，点右上角发布。")
                    .font(.caption).foregroundStyle(UniColor.secondary)
            }
        }.id("word.input")
    }

    private func termRow(_ term:String) -> some View {
        HStack(spacing:8) {
            Button {
                entry = term
                editing = term
                focus = true
                confirmation = nil
            } label: {
                HStack {
                    Text(term).font(.body).multilineTextAlignment(.leading)
                    Spacer(minLength:0)
                    Image(systemName:"pencil").font(.subheadline).foregroundStyle(UniColor.secondary)
                }.frame(minHeight:44).contentShape(Rectangle())
            }
            .accessibilityLabel("修改 \(term)")
            Button {
                if editing == term { editing = nil; entry = "" }
                confirmation = nil
                withAnimation(still ? nil : .easeOut(duration:0.17)) { terms.removeAll { $0 == term } }
            } label: {
                Image(systemName:"minus.circle").frame(width:44,height:44).foregroundStyle(UniColor.secondary)
            }.accessibilityLabel("移除 \(term)")
        }
        .padding(.leading,14)
        .buttonStyle(TactileButton())
        .background(UniColor.surface,in:RoundedRectangle(cornerRadius:15))
        .disabled(requiresReload)
    }

    private func applyEntry() {
        guard !requiresReload, !saving, hasInput else { return }
        var draft = terms
        if let editing, let position = draft.firstIndex(of:editing) { draft[position] = entry }
        else { draft.insert(entry,at:0) }
        do {
            terms = try SchoolWordList.validated(draft)
            query = ""
            entry = ""
            editing = nil
            errorMessage = nil
            confirmation = nil
            focus = false
        } catch { errorMessage = error.localizedDescription }
    }

    private func reloadButton() {
        if dirty || hasInput { confirmingReload = true }
        else { Task { await load(replace:true) } }
    }

    private func clear() {
        generation += 1
        terms = []
        entry = ""
        saved = nil
        editing = nil
        query = ""
        confirmation = nil
        requiresReload = false
    }

    private func load(replace:Bool) async {
        guard let ticket = page, ticket.isActive(page,in:auth), !saving else { return }
        generation += 1
        let request = generation
        loading = true
        defer { if generation == request { loading = false } }
        do {
            let latest = try await APIClient.shared.schoolWordList(school:ticket.space.school,expectedRevision:ticket.revision)
            guard request == generation, ticket.isActive(page,in:auth), !Task.isCancelled else { return }
            guard latest.canEdit else { clear(); loading = false; errorMessage = "当前任期无词库编辑权限。"; return }
            if !replace, dirty || hasInput {
                requiresReload = saved?.version != latest.version
            } else {
                saved = latest
                terms = latest.terms
                editing = nil
                entry = ""
                query = ""
                requiresReload = false
            }
            errorMessage = nil
        } catch {
            guard request == generation, ticket.isActive(page,in:auth), !Task.isCancelled else { return }
            if case APIError.server(_,_,let status) = error, [401,403].contains(status) { clear(); loading = false }
            errorMessage = error.localizedDescription
        }
    }

    private func publish() async {
        guard let baseline = saved, !requiresReload, dirty, !hasInput, editing == nil, !saving, !loading,
              let ticket = page, ticket.isActive(page,in:auth) else { return }
        saving = true
        defer { saving = false }
        do {
            let receipt = try await APIClient.shared.saveSchoolWordList(baseline,terms:terms,expectedRevision:ticket.revision)
            guard !Task.isCancelled, ticket.isActive(page,in:auth) else { return }
            saved = receipt
            terms = receipt.terms
            errorMessage = nil
            confirmation = "已发布版本 \(receipt.version)"
        } catch {
            guard ticket.isActive(page,in:auth) else { return }
            if case APIError.server(_,_,let status) = error {
                if status == 409 { requiresReload = true }
                if status == 401 || status == 403 { clear() }
            }
            errorMessage = error.localizedDescription
        }
    }
}
