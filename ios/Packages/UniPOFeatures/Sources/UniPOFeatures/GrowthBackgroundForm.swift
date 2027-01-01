import SwiftUI
import UniPOCore
import UniPOUI

private enum BackgroundField: String, Hashable {
    case year = "入学年份", school = "学校", college = "学院", major = "专业"

    var optional: Bool { self == .college || self == .major }
    var title: String { rawValue + (optional ? "（可跳过）" : "") }
    var prompt: String {
        switch self {
        case .school: return "搜索学校或城市"
        case .major: return "搜索专业或所属学院"
        default: return "搜索" + rawValue
        }
    }
}

private struct BackgroundRoute: Hashable, Identifiable {
    let id = UUID()
    let field: BackgroundField
    let viewer: TeamViewer
    let source: ObjectIdentifier
    let school: Int64?
    let college: Int64?
}

private struct BackgroundOption: Identifiable {
    let id: Int64
    let name: String
    var detail: String? = nil
}

/// 学校 / 学院 / 专业 / 入学年份。
struct GrowthBackgroundForm: View {
    @Bindable var store: GrowthBackgroundStore
    var dark = false
    @Environment(AuthStore.self) private var auth
    @State private var route: BackgroundRoute?

    private var primary: Color { dark ? .white : UniColor.ink }
    private var secondary: Color { dark ? .white.opacity(0.74) : UniColor.secondary }
    private var field: Color { dark ? .white.opacity(0.10) : UniColor.surface }

    var body: some View {
        Group {
            if dark {
                // A dark introduction can be presented without a navigation stack.
                fields.fullScreenCover(item: $route) { request in
                    NavigationStack {
                        options(request).toolbar {
                            UniTopItem(placement: .cancellationAction) {
                                Button("取消") { route = nil }
                            }
                        }
                    }.preferredColorScheme(.dark)
                }
            } else {
                fields.uniNavigationDestination(item: $route) { request in options(request) }
            }
        }
        .disabled(store.isSaving)
        .onChange(of: TeamViewer(auth)) { _, _ in route = nil }
        .onChange(of: ObjectIdentifier(store)) { _, _ in route = nil }
        .task(id: ObjectIdentifier(store)) { if store.schools.isEmpty { await store.load() } }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 18) {
            picker(.year, value: "\(store.entryYear) 级")
            picker(.school, value: store.schoolName ?? (store.isLoading ? "加载中…" : store.schoolID == nil ? "请选择学校" : "原学校暂不可选"))
            picker(.college, value: store.collegeName ?? (store.collegeID == nil ? "暂不选择" : store.isLoading ? "加载中…" : "请核对学院"))
            picker(.major, value: store.majorName ?? (store.majorID == nil ? "暂不选择" : store.isLoading ? "加载中…" : "请核对专业"))
            Text("入学年份用来推算学期。选好学校和专业后，可以看到对应的校园动态和成长建议。以后可在成长地图修改。")
                .uniFont(12)
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = store.errorMessage ?? store.selectionIssue {
                HStack(spacing: 12) {
                    Label(error, systemImage: "exclamationmark.circle")
                        .uniFont(13, weight: .medium).foregroundStyle(dark ? .white : UniColor.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { Task { await store.load() } } label: {
                        Text("重试").uniFont(14, weight: .semibold).fixedSize()
                            .foregroundStyle(dark ? .white : UniColor.link)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(TactileButton()).disabled(store.isLoading)
                }
            }
        }
    }

    private func available(_ kind: BackgroundField) -> Bool {
        guard !store.isLoading, !store.isSaving else { return false }
        switch kind {
        case .year: return !store.entryYears.isEmpty
        case .school: return !store.schools.isEmpty
        case .college: return store.schoolName != nil
        case .major: return store.schoolName != nil && (store.collegeID == nil || store.collegeName != nil)
        }
    }

    private func picker(_ kind: BackgroundField, value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kind.title).uniFont(12, weight: .medium).foregroundStyle(secondary).accessibilityHidden(true)
            Button {
                guard route == nil, available(kind) else { return }
                route = BackgroundRoute(field: kind, viewer: TeamViewer(auth), source: ObjectIdentifier(store),
                                        school: store.schoolID, college: store.collegeID)
            } label: {
                HStack {
                    Text(value)
                        .uniFont(16, weight: .semibold)
                        .foregroundStyle(primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:6)
                    if store.isLoading && kind == .school {
                        UniBusy().controlSize(.small).tint(secondary).accessibilityHidden(true)
                    } else {
                        Image(systemName: "chevron.forward")
                            .uniFont(12, weight: .semibold).foregroundStyle(secondary).accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(minHeight: 50)
                .background(field, in: RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
                .overlay {
                    if !dark {
                        RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous)
                            .stroke(UniColor.mist, lineWidth: 1)
                    }
                }
            }
            .buttonStyle(TactileButton(scale: 0.985, preserveBusyLabel: store.isLoading))
            .disabled(!available(kind))
            .accessibilityLabel(kind.title)
            .accessibilityValue(value)
        }
    }

    @ViewBuilder private func options(_ request: BackgroundRoute) -> some View {
        let choose: (Int64?) -> Void = { select($0, for: request) }
        switch request.field {
        case .year:
            BackgroundOptions(field: .year, selected: Int64(store.entryYear),
                              rows: store.entryYears.map { BackgroundOption(id: Int64($0), name: "\($0) 级") }, choose: choose)
        case .school:
            BackgroundOptions(field: .school, selected: store.schoolID,
                              rows: store.schools.map { BackgroundOption(id: $0.id, name: $0.name, detail: $0.city) }, choose: choose)
        case .college:
            BackgroundOptions(field: .college, selected: store.collegeID,
                              rows: store.colleges.map { BackgroundOption(id: $0.id, name: $0.name) }, choose: choose)
        case .major:
            let names = Dictionary(store.colleges.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let rows = store.majors.compactMap { major -> BackgroundOption? in
                let college = major.collegeId.flatMap { names[$0] }
                guard major.collegeId == nil || college != nil else { return nil }
                return BackgroundOption(id: major.id, name: major.name, detail: college)
            }
            BackgroundOptions(field: .major, selected: store.majorID, rows: rows, choose: choose)
        }
    }

    private func current(_ request: BackgroundRoute) -> Bool {
        request.viewer == TeamViewer(auth) && request.source == ObjectIdentifier(store) &&
        request.school == store.schoolID && request.college == store.collegeID && available(request.field)
    }

    private func select(_ id: Int64?, for request: BackgroundRoute) {
        guard route == request else { return }
        route = nil
        guard current(request) else { return }
        switch request.field {
        case .year:
            if let id, let year = Int(exactly: id), store.entryYears.contains(year) { store.entryYear = year }
        case .school:
            guard let id, id != store.schoolID else { return }
            Task { if current(request) { await store.selectSchool(id) } }
        case .college:
            guard id != store.collegeID else { return }
            Task { if current(request) { await store.selectCollege(id) } }
        case .major:
            if id != store.majorID { store.selectMajor(id) }
        }
    }
}

private struct BackgroundOptions: View {
    let field: BackgroundField
    let selected: Int64?
    let rows: [BackgroundOption]
    let choose: (Int64?) -> Void
    @State private var query = ""

    var body: some View {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = key.isEmpty ? rows : rows.filter {
            $0.name.localizedCaseInsensitiveContains(key) || $0.detail?.localizedCaseInsensitiveContains(key) == true
        }
        VStack(spacing: 0) {
            if field != .year && !rows.isEmpty {
                UniSearchField(text: $query, prompt: field.prompt)
                    .padding(.horizontal, 16).padding(.vertical, 4)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if field.optional && key.isEmpty {
                            row(nil, "暂不选择").id("background.skip")
                        }
                        ForEach(matches) { item in
                            row(item.id, item.name, detail: item.detail).id(item.id)
                        }
                        if matches.isEmpty {
                            Text(rows.isEmpty ? "暂时没有可选的\(field.rawValue)" : "没有匹配项，换个关键词试试")
                                .uniFont(15).foregroundStyle(UniColor.secondary)
                                .frame(maxWidth: .infinity).padding(.vertical, 28)
                        }
                    }.padding(.horizontal, 19).padding(.vertical, 6)
                }
                .scrollDismissesKeyboard(.interactively)
                .onAppear {
                    if let selected, matches.contains(where: { $0.id == selected }) {
                        proxy.scrollTo(selected, anchor: .center)
                    }
                }
                .onChange(of: key) { _, _ in
                    if field.optional && key.isEmpty { proxy.scrollTo("background.skip", anchor: .top) }
                    else if let first = matches.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
        }
        .background(UniColor.surface)
        .navigationTitle("选择" + field.rawValue).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func row(_ id: Int64?, _ name: String, detail: String? = nil) -> some View {
        let active = selected == id
        return Button { choose(id) } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).uniFont(16, weight: active ? .semibold : .regular)
                        .foregroundStyle(active ? UniColor.link : UniColor.ink)
                    if let detail, !detail.isEmpty {
                        Text(detail).uniFont(13).foregroundStyle(UniColor.secondary)
                    }
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if active {
                    Image(systemName: "checkmark").uniFont(16, weight: .semibold)
                        .foregroundStyle(UniColor.link).accessibilityHidden(true)
                }
            }
            .padding(.vertical, 12).frame(minHeight: 54).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(UniColor.mist).frame(height: 0.6) }
        }
        .buttonStyle(TactileButton(scale: 0.99))
        .accessibilityLabel(name)
        .accessibilityValue(detail ?? "")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// 已有账号补充或修改成长背景。
struct GrowthBackgroundSheet: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var store: GrowthBackgroundStore
    @State private var confirmSchool = false
    let onSaved: () -> Void

    init(profile: UserProfile?, onSaved: @escaping () -> Void) {
        _store = State(initialValue: GrowthBackgroundStore(profile: profile))
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("你的成长背景")
                            .uniFont(24, weight: .heavy)
                            .foregroundStyle(UniColor.ink)
                        Text("按入学年份推算当前阶段，修改后已完成的任务记录会保留。")
                            .uniFont(13)
                            .foregroundStyle(UniColor.secondary)
                    }
                    GrowthBackgroundForm(store: store)
                }
                .padding(20)
            }
            .background(UniColor.paper)
            .interactiveDismissDisabled(store.isSaving)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }.disabled(store.isSaving)
                }
                UniTopItem(placement: .topBarTrailing) {
                    if store.isSaving {
                        UniBusy()
                    } else {
                        Button("保存") {
                            if let current = auth.profile?.schoolId, current != store.schoolID {
                                confirmSchool = true
                            } else { saveProfile() }
                        }
                        .disabled(!store.canSave)
                        .uniAlert("确认切换学校？", isPresented:$confirmSchool) {
                            Button("取消",role:.cancel) {}
                            Button("确认切换",role:.destructive) { saveProfile() }
                        } message: {
                            Text("原校的通知关注、办理记录和找物条件会移除。本机课表和自己添加的日程保留。")
                        }
                    }
                }
            }
        }
    }

    private func saveProfile() {
        Task {
            let revision = auth.authenticationRevision
            guard let profile = await store.save() else { return }
            guard auth.profile?.id == profile.id, revision == auth.authenticationRevision else { return }
            auth.applyProfile(profile)
            if profile.schoolId != nil && profile.majorId != nil && profile.entryYear != nil {
                PilotJournal.shared.record(.backgroundReady, owner: profile.id)
            }
            onSaved()
            dismiss()
        }
    }
}
