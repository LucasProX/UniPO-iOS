import SwiftUI
import UniPOCore
import UniPOUI

enum ToolKind: String, Codable, CaseIterable, Identifiable {
    case photosPDF, pdf, sign, scan, text, resize, portrait, stitch
    case schedule, calendar, grades, target, countdown, map
    case resume, jobs
    case bills, rota, draw

    var id: Self { self }

    var info: (name: String, icon: String, keywords: String) {
        switch self {
        case .photosPDF: return ("图片转 PDF", "photo.on.rectangle.angled", "照片 相册 报名 多图 合并 交作业 照片转pdf 图片转pdf")
        case .pdf: return ("PDF 整理与转换", "doc.on.doc", "合并 拆分 压缩 选页 旋转 删页 转图片 转 JPG Word DOCX TXT PDF转图片 PDF转JPG PDF转Word PDF合并")
        case .sign: return ("手写签名", "signature", "PDF 电子签名 签字 签署 PDF签名 PDF签字 授权书 申请表")
        case .scan: return ("扫描与文字识别", "doc.viewfinder", "OCR 纸质作业 相机 扫描件 转 PDF 提取文字 扫描识字 拍照提字 图片转文字")
        case .text: return ("文档转换", "doc.text", "编辑 PDF 转 Word DOCX RTF TXT 文字 PDF转Word Word转PDF")
        case .resize: return ("图片格式与压缩", "photo", "转换 缩放 尺寸 体积 HEIC JPG JPEG PNG WebP")
        case .portrait: return ("证件照", "person.crop.rectangle", "换底色 人像 一寸 二寸 报名 照片")
        case .stitch: return ("拼长图", "rectangle.stack", "拼接 图片 截图")
        case .schedule: return ("课程表", "rectangle.split.3x3", "课表 教室 上课 单双周")
        case .calendar: return ("我的校历", "calendar", "考试 放假 日历 事件")
        case .grades: return ("绩点计算", "sum", "加权 成绩 GPA 学分")
        case .target: return ("目标成绩", "scope", "反推 期末考试 绩点 目标分 GPA")
        case .countdown: return ("倒计时", "hourglass", "考试 日程 倒数 截止")
        case .map: return ("地图与办事指南", "map", "校区 地点 导航 办事处")
        case .resume: return ("简历制作", "person.text.rectangle", "求职 简历模板 实习 PDF Word")
        case .jobs: return ("投递记录", "briefcase", "面试 跟进 求职 实习 工作 offer")
        case .bills: return ("AA 分账", "equal.circle", "聚餐 垫付 分钱 记账 均摊 宿舍")
        case .rota: return ("值日排班", "arrow.triangle.2.circlepath", "宿舍 卫生 轮换")
        case .draw: return ("随机抽签", "shuffle", "随机 点名 抽奖 名单")
        }
    }
}

extension ToolKind {
    var shortName: String {
        switch self {
        case .pdf: return "PDF 整理"
        case .scan: return "扫描识字"
        case .resize: return "图片压缩"
        case .map: return "地图办事"
        default: return info.name
        }
    }

    var summary: String {
        switch self {
        case .photosPDF: return "将作业或讲义按顺序装订成一份 PDF"
        case .pdf: return "合并、选页、重排、压缩，或转成图片和文字"
        case .sign: return "在原页手写，导出带笔迹的 PDF 副本"
        case .scan: return "扫描纸张，提取并校对中英文文字"
        case .text: return "导入正文，编辑后转成 Word、PDF 或纯文本"
        case .resize: return "裁剪尺寸、转换格式或缩小照片体积"
        case .portrait: return "选择一寸或二寸等报名照规格，调整底色"
        case .stitch: return "按顺序将多张截图拼成一张长图"
        case .schedule: return "查看本周课程、教室和单双周安排"
        case .calendar: return "把课程、考试和个人日程放在一起"
        case .grades: return "计算加权平均分和学分绩点"
        case .target: return "反推期末分数或剩余学分的目标成绩"
        case .countdown: return "记住考试日期和重要截止日"
        case .map: return "查校内地点、服务和办事指南"
        case .resume: return "整理教育和实践经历，导出求职简历"
        case .jobs: return "跟进实习与求职的投递、面试进度"
        case .bills: return "记录多人垫付，计算每个人应付的金额"
        case .rota: return "按成员名单安排轮值"
        case .draw: return "随机点名或抽取名单"
        }
    }

    func matches(_ input: String) -> Bool {
        let text = (info.name + shortName + summary + info.keywords).lowercased().filter { !$0.isWhitespace }
        let words = input.lowercased().split { $0.isWhitespace || ",，、·".contains($0) }
        return words.allSatisfy { text.contains(String($0)) }
    }
}

private let quickTools: [ToolKind] = [.scan, .sign]
private let toolGroups: [(String, [ToolKind])] = [
    ("文件与图片", [.photosPDF, .pdf, .sign, .scan, .text, .resize, .portrait, .stitch]),
    ("学习与校园", [.schedule, .calendar, .grades, .target, .countdown, .map]),
    ("实习与求职", [.resume, .jobs]),
    ("宿舍与班级", [.bills, .rota, .draw])
]

struct ToolRecord: Codable, Identifiable {
    var id = UUID()
    var kind: ToolKind
    var title = ""
    var detail = ""
    var date = Date()
    var minutes = 45
    var every = 1
    var until = Date().addingTimeInterval(7 * 86400 * 15)
    var stage = "已投递"
    var source: String?
    var lead: Int?
}

struct ToolShelf: Codable {
    var favorites = [ToolKind]()
    var recent = [ToolKind]()
    var records = [ToolRecord]()
    var timetable: CampusSchedule? = nil
    var courseArchive: CourseArchive? = nil
    var lastWrite: UUID?
}

/// No uploaded originals, generated files, names of opened files or signatures are stored here.
final class ToolLibrary: ObservableObject {
    @Published private(set) var shelf = ToolShelf()
    @Published var error: String?
    private var readable = true
    let guest: Bool
    let ownerID: Int64?
    private let file: URL
    #if DEBUG && UNIPO_PERSONAL
    private static let firstVisitLock = NSLock()
    #endif

    #if DEBUG && targetEnvironment(simulator)
    /// The isolated screenshot host must never open a real user's or a guest's shelf.
    init(sampleTimetable term: CampusTerm) {
        ownerID = nil
        guest = false
        file = URL(fileURLWithPath:"/dev/null")
        readable = false
        shelf.timetable = CampusSchedule(term)
    }
    #endif

    init(owner: Int64?) {
        ownerID = owner
        guest = owner == nil
        let endpoint = AppConfig.apiBaseURL
        let scope = Data(endpoint.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
        let key = owner.map { String($0) } ?? "guest"
        file = URL.applicationSupportDirectory.appending(path: "UniPO-Tools")
            .appending(path: "\(scope)-\(key).json")
        #if DEBUG && UNIPO_PERSONAL
        // Several tabs may open their own library during launch. Let only one seed the same file.
        let firstVisit = TrialTimetable.firstVisitKey(owner: owner, endpoint: endpoint)
        if firstVisit != nil { Self.firstVisitLock.lock() }
        defer {
            if let firstVisit {
                // Clearing all local tools deletes the entire file. Preserve that choice on re-entry.
                if !UserDefaults.standard.bool(forKey: firstVisit),
                   !readable || FileManager.default.fileExists(atPath: file.path) {
                    UserDefaults.standard.set(true, forKey: firstVisit)
                }
                Self.firstVisitLock.unlock()
            }
        }
        #endif
        do {
            let stored = try JSONDecoder().decode(ToolShelf.self, from: Data(contentsOf: file))
            try stored.timetable?.validate()
            shelf = stored
        } catch let issue as CocoaError where issue.code == .fileReadNoSuchFile {
            #if DEBUG && UNIPO_PERSONAL
            if let firstVisit, !UserDefaults.standard.bool(forKey: firstVisit) {
                do {
                    if let timetable = try TrialTimetable.initial(owner: owner, endpoint: endpoint,
                                                                  students: TrialEnvironment.shared.identities) {
                        update { $0.timetable = timetable }
                    }
                } catch {
                    self.error = "体验课表暂时无法装入，仍可手动添加课程。"
                }
            }
            #endif
        } catch {
            readable = false
            self.error = "本机记录暂不可读。为避免覆盖原记录，请解锁后重新进入工具。"
        }
    }

    @discardableResult
    func update(_ change: (inout ToolShelf) -> Void) -> Bool {
        guard readable else { error = "原记录不可读，请稍后重新进入工具"; return false }
        var next = shelf
        change(&next)
        next.lastWrite = UUID()
        do {
            if FileManager.default.fileExists(atPath:file.path) {
                let current = try JSONDecoder().decode(ToolShelf.self,from:Data(contentsOf:file))
                if current.lastWrite != shelf.lastWrite {
                    shelf = current
                    error = "本机记录已在其他页面更新，已载入最新内容，请核对后重试。"
                    return false
                }
            } else if shelf.lastWrite != nil {
                shelf = ToolShelf()
                error = "本机记录已清除，请重新操作。"
                return false
            }
            var folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try folder.setResourceValues(options)
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
            let reschedule = shelf.records.contains { ($0.lead ?? -1) >= 0 } || next.records.contains { ($0.lead ?? -1) >= 0 }
            shelf = next
            if reschedule {
                let scope = ownerID
                Task { @MainActor in CourseAlerts.shared.reload(owner:scope) }
            }
            return true
        } catch {
            self.error = "本机保存失败，请检查可用空间并重试。"
            return false
        }
    }

    func opened(_ kind: ToolKind) {
        guard readable, shelf.recent.first != kind else { return }
        update { state in
            state.recent = [kind] + Array(state.recent.filter { $0 != kind }.prefix(7))
        }
    }

    func clear() {
        do {
            if let ownerID { try AgendaReminderFile.clear(base:AppConfig.apiBaseURL,owner:ownerID) }
            do { try FileManager.default.removeItem(at: file) }
            catch let issue as CocoaError where issue.code == .fileNoSuchFile { /* Already empty. */ }
            shelf = ToolShelf()
            let scope = ownerID
            CoursePreferences(base:AppConfig.apiBaseURL,owner:scope).reset()
            Task { @MainActor in CourseAlerts.shared.refresh(owner:scope,term:nil) }
            readable = true
        } catch {
            self.error = "未能清除，请解锁设备后再试"
        }
    }
}

struct ToolsHubView: View {
    private struct Scope: Hashable {
        let service: URL
        let user: Int64?
        let school: Int64?
        let revision: UInt64?
    }

    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var path = [ToolKind]()
    @State private var owner: Scope?

    private let showFavorites: Bool
    private let pushed: Bool
    private let direct: Bool

    init(initial: ToolKind? = nil, showFavorites: Bool = false, pushed: Bool = false) {
        _path = State(initialValue: initial.map { [$0] } ?? [])
        self.showFavorites = showFavorites
        self.pushed = pushed
        direct = pushed && initial != nil
    }

    private var scope: Scope {
        let user = auth.profile?.id
        // An A → B → A switch may finish between two view updates. Guest login attempts
        // can change the revision before a user has actually signed in.
        return Scope(service: AppConfig.apiBaseURL, user: user, school: auth.profile?.schoolId,
                     revision: user == nil ? nil : auth.authenticationRevision)
    }

    // A guest opening the map can finish signing in without losing the place.
    // A document, editor, history, or pending destructive action must never follow an identity change.
    private func accepts(_ current: Scope) -> Bool {
        guard let owner, owner != current else { return true }
        return owner.service == current.service && owner.user == nil && current.user != nil && path == [.map]
    }

    private func scopedPath(_ current: Scope) -> Binding<[ToolKind]> {
        Binding(get: {
            scope == current && accepts(current) ? path : []
        }, set: { next in
            guard scope == current, accepts(current) else { return }
            owner = current
            path = next
        })
    }

    var body: some View {
        let current = scope
        ToolHome(owner: current.user, path: scopedPath(current), showFavorites: showFavorites,
                 pushed: pushed, direct: direct)
            .id(current)
            .onChange(of: current, initial: true) { _, next in
                if !accepts(next) {
                    path = []
                    if direct { dismiss() }
                }
                owner = next
            }
            .fullScreenCover(isPresented: Binding(get: { !pushed && auth.loginRequested }, set: {
                if !pushed { auth.loginRequested = $0 }
            })) {
                LoginView().environment(auth)
            }
    }
}

private enum ToolSection: String, CaseIterable, Identifiable {
    case all = "全部"
    case favorites = "收藏"
    case recent = "最近使用"

    var id: Self { self }

    func entries(_ shelf: ToolShelf, query: String) -> [ToolKind] {
        let source: [ToolKind]
        switch self {
        case .all: source = ToolKind.allCases
        case .favorites: source = shelf.favorites
        case .recent: source = shelf.recent
        }
        return query.isEmpty ? source : source.filter { $0.matches(query) }
    }
}

private struct ToolHome: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var rangeSelection
    @Environment(\.horizontalSizeClass) private var width
    @ScaledMetric(relativeTo: .body) private var actionWidth: CGFloat = 154
    @FocusState private var focused: Bool
    @StateObject private var library: ToolLibrary
    @Binding var path: [ToolKind]
    private let pushed: Bool
    private let direct: Bool
    @State private var section: ToolSection
    @State private var query = ""
    @State private var arranging = false
    @State private var showingPrivacy = false
    @State private var clearing = false
    @State private var clearingRecent = false
    @State private var anchors = [ToolSection: String]()
    @State private var resultAnchor: String?

    init(owner: Int64?, path: Binding<[ToolKind]>, showFavorites: Bool, pushed: Bool, direct: Bool) {
        _section = State(initialValue: showFavorites ? .favorites : .all)
        _library = StateObject(wrappedValue: ToolLibrary(owner: owner))
        _path = path
        self.pushed = pushed
        self.direct = direct
    }

    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [ToolKind] { section.entries(library.shelf, query: search) }
    private var catalog: Bool { section == .all && search.isEmpty }

    private var position: Binding<String?> {
        guard search.isEmpty else { return $resultAnchor }
        let tab = section
        return Binding(get: { anchors[tab] }, set: {
            if let id = $0 { anchors[tab] = id }
        })
    }

    private var choice: Binding<ToolKind?> {
        Binding(get: { path.last }, set: { selection in path = selection.map { [$0] } ?? [] })
    }

    var body: some View {
        if direct {
            // A recent tool is already one push from Explore. Back must go straight there.
            if let kind = path.last { toolPage(kind) }
            else { UniFeedback("当前身份已变化", systemImage: "person.crop.circle") }
        } else if pushed {
            toolbox
                .toolbar(.visible, for: .navigationBar)
                .navigationDestination(item: choice) { kind in toolPage(kind) }
        } else {
            // External links and standalone favorites keep their own stack and initial path.
            NavigationStack(path: $path) {
                toolbox.navigationDestination(for: ToolKind.self) { kind in toolPage(kind) }
            }
        }
    }

    private var toolbox: some View {
        supplied(catalogue, active: path.isEmpty && !showingPrivacy)
            .navigationDestination(isPresented: $showingPrivacy) {
                supplied(privacy).toolbar(.visible, for: .navigationBar)
            }
    }

    private func toolPage(_ kind: ToolKind) -> some View {
        supplied(destination(kind))
            .navigationTitle(kind.info.name).navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .onAppear { library.opened(kind) }
    }

    // The outer navigation stack can live above the tool library. Inject the
    // same library on each actual page, with errors presented by the visible one.
    private func supplied<Content: View>(_ content: Content, active: Bool = true) -> some View {
        content
            .environmentObject(library)
            .alert("工具记录", isPresented: Binding(get: { active && library.error != nil }, set: {
                if active && !$0 { library.error = nil }
            })) {
                Button("知道了") { library.error = nil }
            } message: { Text(library.error ?? "") }
    }

    private var catalogue: some View {
        VStack(spacing: 0) {
            filters
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if arranging && !results.isEmpty {
                        Text("轻点工具即可加入或移出收藏")
                            .uniFont(14).foregroundStyle(UniColor.blue).padding(.vertical, 10)
                    }
                    if catalog { groups } else { matches }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20).padding(.bottom, 32)
                .frame(maxWidth: 800).frame(maxWidth: .infinity)
            }
            .scrollPosition(id: position, anchor: .top)
            .scrollDismissesKeyboard(.interactively)
            .id(section.rawValue + "|" + search)
        }
        .background(UniColor.surface)
        .navigationTitle("工具箱").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !pushed {
                UniTopItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").accessibilityLabel("关闭")
                    }
                }
            }
            UniTopGroup(placement: .topBarTrailing) {
                Button(arranging ? "完成" : "整理") {
                    focused = false
                    withAnimation(still ? nil : UniMotion.change) { arranging.toggle() }
                }
                if !arranging {
                    Button { focused = false; showingPrivacy = true } label: {
                        Image(systemName: "info.circle").accessibilityLabel("工具隐私与本机记录")
                    }
                    .accessibilityIdentifier("tools.privacy")
                }
            }
        }
        .onChange(of: query) { _, _ in resultAnchor = nil }
        .onChange(of: section) { _, _ in focused = false; resultAnchor = nil }
    }

    private var filters: some View {
        let layout = height == .compact && !typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 10))
        return layout {
            HStack(spacing: 9) {
                ServiceGlyph(.search, size: 18, ink: UniColor.secondary)
                TextField(section == .all ? "找工具、格式或用途" : "搜索" + section.rawValue, text: $query)
                    .accessibilityIdentifier("tools.query")
                    .focused($focused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                    .onSubmit { focused = false }
                    .uniFont(15).frame(minHeight: 44)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(UniColor.tertiary)
                            .frame(width: 44, height: 44)
                    }.buttonStyle(TactileButton()).accessibilityLabel("清空搜索")
                }
            }
            .padding(.leading, 12).padding(.trailing, query.isEmpty ? 12 : 0)
            .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(focused ? UniColor.link.opacity(0.5) : .clear, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .animation(still ? nil : UniMotion.feedback, value: focused)
            tabs
        }
        .padding(.horizontal, 20).padding(.top, 5).padding(.bottom, 3)
        .frame(maxWidth: 800)
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 26) {
                ForEach(ToolSection.allCases) { tab in
                    let selected = section == tab
                    Button {
                        guard !selected else { return }
                        withAnimation(still ? nil : UniMotion.change) { section = tab }
                    } label: {
                        Text(tab.rawValue).uniFont(16, weight: selected ? .semibold : .regular)
                            .foregroundStyle(selected ? UniColor.ink : UniColor.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .overlay(alignment: .bottom) {
                                if selected {
                                    RoundedRectangle(cornerRadius: 1.2)
                                        .fill(UniColor.link).frame(width: 22, height: 2.5)
                                        .matchedGeometryEffect(id: "tool-range", in: rangeSelection)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButton(scale: 0.98)).accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("tools.section." + tab.id.rawValue)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    @ViewBuilder private var groups: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                quickAction(.scan).frame(minWidth: min(260, actionWidth))
                Rectangle().fill(UniColor.mist).frame(width: 1, height: 38)
                quickAction(.sign).frame(minWidth: min(260, actionWidth))
            }
            VStack(spacing: 0) {
                quickAction(.scan)
                Divider().padding(.horizontal, 14)
                quickAction(.sign)
            }
        }
        .padding(.vertical, 3)
        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.top, 9).padding(.bottom, 2).id("actions")
        ForEach(toolGroups.indices, id: \.self) { index in
            let group = toolGroups[index]
            grid(group.0, group.1.filter { !quickTools.contains($0) }).id("group:\(index)")
        }
        Label("文件在本机处理  ·  免费使用", systemImage: "lock.shield")
            .uniFont(13).foregroundStyle(UniColor.secondary)
            .frame(maxWidth: .infinity).padding(.top, 22).id("privacy")
    }

    @ViewBuilder private var matches: some View {
        let list = results
        if list.isEmpty {
            let empty = section == .favorites ? "还没有收藏的工具" : "还没有使用记录"
            let hint = section == .favorites ? "在全部工具中长按图标，或点右上角的整理。" : "用过的工具会出现在这里。"
            let miss = section == .all ? "没有找到这个工具" : "在\(section.rawValue)中没有找到"
            UniEmptyState(icon: !search.isEmpty ? "magnifyingglass" : section == .favorites ? "bookmark" : "clock",
                          title: search.isEmpty ? empty : miss,
                          message: search.isEmpty ? hint : "试试「压缩」「签名」或「绩点」",
                          actionTitle: section == .all ? "清空搜索" : search.isEmpty ? "查看全部工具" : "在全部工具中搜索") {
                focused = false
                if section == .all { query = "" } else { section = .all }
            }
        }
        ForEach(list) { kind in
            toolRow(kind, divider: list.last != kind).id(kind.rawValue)
        }
        if section == .recent && !list.isEmpty && search.isEmpty && !arranging {
            Button("清除最近使用") { clearingRecent = true }
                .uniFont(14).foregroundStyle(UniColor.secondary)
                .frame(maxWidth: .infinity, minHeight: 48).padding(.top, 8)
                .confirmationDialog("清除最近使用？", isPresented: $clearingRecent, titleVisibility: .visible) {
                    Button("清除", role: .destructive) { library.update { $0.recent = [] } }
                } message: {
                    Text("只清空这台设备上的工具使用列表。收藏、课表和其他记录都会保留。")
                }
        }
    }

    private func toggle(_ kind: ToolKind) {
        library.update { state in
            if state.favorites.contains(kind) { state.favorites.removeAll { $0 == kind } }
            else { state.favorites.insert(kind, at: 0) }
        }
    }

    private func toolButton<Label: View>(_ kind: ToolKind, @ViewBuilder label: () -> Label) -> some View {
        let saved = library.shelf.favorites.contains(kind)
        let action = saved ? "取消收藏" : "收藏"
        return Button {
            focused = false
            if arranging { withAnimation(still ? nil : UniMotion.feedback) { toggle(kind) } } else { path = [kind] }
        } label: { label().contentShape(Rectangle()) }
        .buttonStyle(TactileButton(scale: 0.972))
        .accessibilityIdentifier("tool.open.\(kind.rawValue)")
        .accessibilityLabel(kind.info.name)
        .accessibilityValue(saved ? "已收藏" : "")
        .accessibilityHint(arranging ? action : "打开" + kind.info.name)
        .accessibilityAction(named: Text(action)) { toggle(kind) }
        .contextMenu {
            Button { toggle(kind) } label: { SwiftUI.Label(action, systemImage: saved ? "bookmark.slash" : "bookmark") }
        }
    }

    private func indicator(_ kind: ToolKind) -> some View {
        let saved = library.shelf.favorites.contains(kind)
        return Image(systemName: saved ? "checkmark.circle.fill" : "plus.circle.fill")
            .font(.system(size: 21, weight: .semibold)).symbolRenderingMode(.palette)
            .foregroundStyle(saved ? Color.white : UniColor.secondary, saved ? UniColor.actionFill : UniColor.mist)
            .background(UniColor.surface, in: Circle())
            .accessibilityHidden(true)
    }

    private func quickAction(_ kind: ToolKind) -> some View {
        toolButton(kind) {
            HStack(spacing: 10) {
                if !typeSize.isAccessibilitySize {
                    ToolArtwork(kind: kind, size: 43)
                        .overlay(alignment: .topTrailing) {
                            if arranging { indicator(kind).offset(x: 4, y: -2) }
                        }
                } else if arranging { indicator(kind) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind == .scan ? "拍照提字" : "签一份 PDF").uniFont(15, weight: .semibold)
                        .foregroundStyle(UniColor.ink)
                    Text(kind == .scan ? "中英文识别" : "手写后导出").uniFont(12).foregroundStyle(UniColor.secondary)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 68)
        }
    }

    private var columns: [GridItem] {
        if typeSize.isAccessibilitySize { return [GridItem(.flexible())] }
        if width == .regular || height == .compact {
            return [GridItem(.adaptive(minimum: typeSize >= .xxLarge ? 145 : 104), spacing: 8)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 6), count: typeSize >= .xxLarge ? 2 : 3)
    }

    private func grid(_ title: String, _ tools: [ToolKind]) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 5))
        return VStack(alignment: .leading, spacing: 12) {
            Text(title).uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(tools) { kind in
                    toolButton(kind) {
                        layout {
                            ToolArtwork(kind: kind, size: 39)
                                .frame(width: 51)
                                .overlay(alignment: .topTrailing) { if arranging { indicator(kind) } }
                            Text(typeSize.isAccessibilitySize ? kind.info.name : kind.shortName)
                                .uniFont(14, weight: .medium).foregroundStyle(UniColor.inkSoft)
                                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 70,
                               alignment: typeSize.isAccessibilitySize ? .leading : .center)
                    }
                }
            }
            if title != toolGroups.last?.0 { UniInsetRule().padding(.top, 2) }
        }.padding(.top, 17)
    }

    private func toolRow(_ kind: ToolKind, divider: Bool) -> some View {
        let saved = library.shelf.favorites.contains(kind)
        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                toolButton(kind) {
                    HStack(spacing: 12) {
                        if !typeSize.isAccessibilitySize { ToolArtwork(kind: kind, size: 40) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(kind.info.name).uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
                            Text(kind.summary).uniFont(13).foregroundStyle(UniColor.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if arranging { indicator(kind) }
                    }
                }
                if !arranging {
                    Button { toggle(kind) } label: {
                        Image(systemName: saved ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(saved ? UniColor.link : UniColor.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(TactileButton())
                    .accessibilityLabel((saved ? "取消收藏" : "收藏") + kind.info.name)
                }
            }
            .padding(.vertical, 13)
            if divider { UniInsetRule(leading: typeSize.isAccessibilitySize ? 0 : 52) }
        }
    }

    private var privacy: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                disclosure("设备端处理", id: "tools.privacy.device", artwork: .scan,
                           text: "文件工具免费使用。文档、照片与签名只在本机处理，原件不会上传。云盘中的文件可能需要联网下载。")
                Text("导出后，由你选择保存位置或分享对象。")
                    .font(.subheadline).lineSpacing(3).foregroundStyle(UniColor.secondary)
                UniInsetRule()
                disclosure("本机记录", id: "tools.privacy.records", artwork: .calendar,
                           text: library.guest
                               ? "访客的工具收藏、最近使用和日程只保存在这台设备。其他使用这台设备的访客也能看到。"
                               : "收藏、最近使用、课表和日程按账号保存在这台设备，不会自动同步。")
                localUsage
                UniInsetRule()
                VStack(alignment: .leading, spacing: 5) {
                    Button(role: .destructive) { clearing = true } label: {
                        Label("清除本机工具记录", systemImage: "trash")
                            .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.danger)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButton())
                    .confirmationDialog("清除当前身份在本机的工具收藏、最近使用、课表、日程及求职记录？",
                                        isPresented: $clearing, titleVisibility: .visible) {
                        Button("清除所有记录", role: .destructive) { library.clear() }
                        Button("取消", role: .cancel) {}
                    }
                    Text("清除后，课表、日程和求职记录也会删除，课表偏好将被重置。已导出的文件会保留。")
                        .font(.footnote).foregroundStyle(UniColor.secondary).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
            .frame(maxWidth: 680, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(UniColor.surface)
        .navigationTitle("关于工具").navigationBarTitleDisplayMode(.inline)
    }

    private var localUsage: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            usage("收藏工具", count: library.shelf.favorites.count)
            usage("最近使用", count: library.shelf.recent.count)
        }
    }

    private func usage(_ title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(count)).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(UniColor.ink)
            Text(title).font(.footnote).foregroundStyle(UniColor.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(title) \(count) 项")
    }

    private func disclosure(_ title: String, id: String, artwork: ToolKind, text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ToolArtwork(kind: artwork, size: 34)
                Text(title).font(.headline).foregroundStyle(UniColor.ink)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier(id)
            }
            Text(text).font(.body).lineSpacing(5).foregroundStyle(UniColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func destination(_ kind: ToolKind) -> some View {
        switch kind {
        case .photosPDF, .resize, .portrait, .stitch, .scan: ToolPhotos(kind: kind)
        case .pdf, .sign: ToolPDF(signing: kind == .sign)
        case .text: ToolText()
        case .grades, .target: ToolGradeView(targeting: kind == .target)
        case .schedule: CourseBoard()
        case .calendar, .countdown, .jobs: ToolAgenda(kind: kind)
        case .map: CampusMapView()
        case .resume: ToolResume()
        case .bills, .rota, .draw: ToolHouseView(kind: kind)
        }
    }
}

extension ToolKind {
    /// These images belong to the application asset catalogue, including the
    /// simulator and personal builds, not the Swift package resource bundle.
    var artwork: String {
        switch self {
        case .photosPDF: return "tool_photos"
        case .pdf: return "tool_pdf"
        case .sign: return "tool_sign"
        case .scan: return "tool_scan"
        case .text: return "tool_text"
        case .resize: return "tool_resize"
        case .portrait: return "tool_portrait"
        case .stitch: return "tool_stitch"
        case .schedule: return "tool_schedule"
        case .calendar: return "tool_calendar"
        case .grades: return "tool_grades"
        case .target: return "tool_target"
        case .countdown: return "tool_countdown"
        case .map: return "tool_map"
        case .resume: return "tool_resume"
        case .jobs: return "tool_jobs"
        case .bills: return "tool_bills"
        case .rota: return "tool_rota"
        case .draw: return "tool_draw"
        }
    }
}

struct ToolArtwork: View {
    let kind: ToolKind
    let size: CGFloat

    var body: some View {
        Image(kind.artwork).renderingMode(.original).resizable()
            .interpolation(.high).scaledToFit().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
