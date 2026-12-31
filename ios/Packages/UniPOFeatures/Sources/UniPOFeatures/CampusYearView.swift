import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

struct CampusYearView: View {
    @Environment(AuthStore.self) private var auth

    var body: some View {
        CampusYearEditor().id("\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)")
    }
}

private struct CampusYearEditor: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var latestYear = Self.currentYear
    @State private var year = Self.currentYear
    @State private var term = "year"
    @State private var report: CampusYear?
    @State private var selected = Set<CampusYear.Field>()
    @State private var preview: UIImage?
    @State private var sharing = false
    @State private var issue: String?
    @State private var renderFailed = false
    @State private var generation = 0
    @State private var loaded: String?

    private var owner: String { "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)" }
    private var scope: String { "\(owner):\(year):\(term)" }

    private static var currentYear: Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ActivityTime.zone
        return calendar.component(.year, from: Date())
    }

    private var period: String {
        "\(year) " + (term == "year" ? "年度" : term == "spring" ? "春季学期" : "秋季学期")
    }

    var body: some View {
        UniDirectory(.reading) {
            Section {
                UniSelectionField("年份", selection: Binding(get: { year }, set: { value in
                    guard value != year else { return }
                    clear()
                    year = value
                }), (2020...max(2020, latestYear)).reversed().map { ($0, String($0)) }, inline: true)
                UniChoiceBar("周期", selection: Binding(get: { term }, set: { value in
                    guard value != term else { return }
                    clear()
                    term = value
                }), [("year", "全年"), ("spring", "春季"), ("autumn", "秋季")])
            } footer: {
                Text("按北京时间统计当前有效记录。春季为 2 至 8 月，秋季为 9 月至次年 1 月。")
            }
            if let report, loaded == scope, auth.isAuthenticated {
                Section {
                    ForEach(CampusYear.Field.allCases) { field in
                        Toggle(isOn: Binding(get: { selected.contains(field) }, set: { on in
                            guard phase == .active, loaded == scope else { return }
                            var fields = selected
                            if on { fields.insert(field) } else { fields.remove(field) }
                            select(fields)
                        })) {
                            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:3))
                                : AnyLayout(HStackLayout(spacing:8))
                            layout {
                                Text(field.rawValue)
                                if !type.isAccessibilitySize { Spacer() }
                                Text(report.count(field) == 0 ? "暂无记录" : String(report.count(field)))
                                    .uniFont(16, weight: .semibold).foregroundStyle(UniColor.blue)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("选择纪念卡上的内容")
                        Spacer()
                        let all = selected.count == CampusYear.Field.allCases.count
                        Button(all ? "取消全选" : "全选") {
                            select(all ? [] : Set(CampusYear.Field.allCases))
                        }.frame(minHeight: 44)
                    }
                }
                footer: {
                    Text("活动按本校签到统计，互关以双方都关注的时间计。事项含个人计划和主线任务，徽章按主线获得时间计。故事含本校已发布 PO 与猫咪故事。回应统计你评论过的同校作者数，不代表问题已经解决。")
                }
                Section {
                    Button("生成纪念卡") { render(report) }.disabled(selected.isEmpty)
                    if renderFailed { Text("纪念卡生成失败，请重试。").foregroundStyle(UniColor.danger) }
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFit()
                            .accessibilityLabel("\(period)纪念卡")
                            .clipShape(RoundedRectangle(cornerRadius: UniRadius.card))
                        Button { if loaded == scope && phase == .active { sharing = true } } label: {
                            Label("分享这张卡", systemImage: "square.and.arrow.up")
                        }
                    }
                } footer: {
                    Text("只在此设备生成，不包含账号、头像、同学姓名或具体位置。预览后由你决定是否分享。")
                }
            } else if let issue, loaded == scope {
                UniErrorState(issue) { Task { await load() } }
            } else {
                UniLoadingState("正在汇总校园记录…")
            }
        }
        .navigationTitle("校园足迹")
        .navigationBarTitleDisplayMode(.inline)
        .task(id:scope + (phase == .background ? ":background" : ":visible")) {
            if phase != .background && auth.isAuthenticated { await load() }
        }
        .overlay { if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
        .onChange(of:phase) { _, value in
            if value == .background { clear() }
            if value == .active { updateCalendar() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            updateCalendar()
        }
        // UIActivityViewController owns the system share sheet.
        .sheet(isPresented: $sharing) {
            if let preview, loaded == scope, phase != .background { ShareSheet(items: [preview], onComplete: {}) }
        }
    }

    private func updateCalendar() {
        let current = Self.currentYear
        guard current != latestYear else { return }
        if year > current || (year == latestYear && term == "year") {
            clear()
            year = current
        }
        latestYear = current
    }

    private func select(_ fields: Set<CampusYear.Field>) {
        guard phase == .active, loaded == scope else { return }
        selected = fields
        preview = nil
        sharing = false
        renderFailed = false
    }

    @MainActor private func clear() {
        generation += 1
        loaded = nil
        sharing = false
        report = nil
        preview = nil
        selected = []
        issue = nil
        renderFailed = false
    }

    @MainActor private func load() async {
        guard !Task.isCancelled, phase != .background, auth.isAuthenticated else { return }
        clear()
        let token = generation
        let target = scope
        do {
            let result = try await APIClient.shared.campusYear(year, term: term)
            guard target == scope, token == generation, phase != .background,
                  !Task.isCancelled else { return }
            loaded = target
            report = result
        } catch {
            if token == generation && !Task.isCancelled && phase != .background && target == scope {
                loaded = target
                issue = error.localizedDescription
            }
        }
    }

    @MainActor private func render(_ report: CampusYear) {
        guard phase == .active, loaded == scope, report.year == year, !selected.isEmpty else { return }
        let card = CampusMemoryCard(period: period, report: report, fields: report.selected(selected))
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        preview = renderer.uiImage
        renderFailed = preview == nil
    }
}

private struct CampusMemoryCard: View {
    let period: String
    let report: CampusYear
    let fields: [CampusYear.Field]

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack {
                Text("UniPO").uniFont(23, weight: .bold)
                Spacer()
                Image(systemName: "building.columns.fill").uniFont(22)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(period).uniFont(30, weight: .bold)
                Text("我的校园回顾").uniFont(18, weight: .medium)
            }
            VStack(spacing: 0) {
                ForEach(fields) { field in
                    Divider().overlay(.white.opacity(0.4))
                    HStack {
                        Text(field.rawValue).uniFont(16)
                        Spacer()
                        let count = report.count(field)
                        Text(count == 0 ? "暂无记录" : String(count))
                            .uniFont(count == 0 ? 15 : 26, weight: .semibold)
                            .monospacedDigit()
                    }.frame(height: 56)
                }
            }
            Text("记录来自 UniPO · 分享内容由本人选择").uniFont(12)
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(width: 365)
        .background(
            LinearGradient(colors: [UniColor.artInk, UniColor.artNavy, Color(hex: 0x354D69)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
    }
}
