import SwiftUI
import UniPOCore
import UniPOUI

struct StudyTracksView: View {
    let book: StudyBook
    let guide: String?

    var body: some View {
        let rows = book.tracks(guide:guide)
        UniDirectory(.reading) {
            if guide == nil {
                Section {
                    Text("这学期，想试试什么？").font(.title2.bold())
                    Text("每条路线有八学期的练习。换方向后，原有记录、日程和作品仍然保留。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ForEach(rows) { track in
                UniNavigationLink {
                    StudyRouteView(book:book, trackID:track.id)
                } label: {
                    HStack(alignment:.top,spacing:13) {
                        Image(systemName:track.symbol).foregroundStyle(studyGreen)
                            .frame(width:43,height:43)
                            .background(studyGreen.opacity(0.09), in:RoundedRectangle(cornerRadius:15))
                        VStack(alignment:.leading,spacing:6) {
                            Text(track.name).font(.headline)
                            Text(track.brief).font(.subheadline).foregroundStyle(.secondary)
                            let count = track.steps.filter { book.workspace?.status($0.id)?.state == .done }.count
                            let focused = track.id == book.workspace?.preferences.focus
                            if focused || count > 0 {
                                Text((focused ? "当前路线   " : "") + "完成 \(count) / 8")
                                    .font(.footnote.bold()).foregroundStyle(studyGreen)
                            }
                        }
                    }.padding(.vertical,7)
                }
                if let guide {
                    ForEach(track.steps.filter { $0.guide == guide }) { step in
                        UniNavigationLink {
                            StudyPracticeView(book:book,key:step.id)
                        } label: {
                            Text(studyTerm(step.term) + "  ·  " + step.title)
                                .font(.subheadline).foregroundStyle(studyGreen)
                        }
                    }
                }
            }
            if rows.isEmpty {
                Section {
                    Text("这篇指南没有固定练习。可以先核对要求，再决定是否安排。")
                    UniNavigationLink("浏览所有路线") { StudyTracksView(book:book,guide:nil) }
                }
            }
        }
        .navigationTitle(guide == nil ? "成长路线" : "相关练习")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StudyRouteView: View {
    let book: StudyBook
    let trackID: String
    @State private var adjust = false
    @Environment(AuthStore.self) private var auth

    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var still
    private var route: StudyTrack? { book.library?.tracks.first { $0.id == trackID } }

    var body: some View {
        Group {
            if let route {
                let current = book.workspace?.next(in:route) ?? (book.workspace == nil ? route.steps.first : nil)
                timeline(route, current: current)
                    .fullScreenCover(isPresented:$adjust) {
                        if let preferences = book.workspace?.preferences {
                            StudyPreferencesSheet(book:book, initial:preferences, track:trackID)
                        } else { CampusPageUnavailable("成长计划已更新") }
                    }
            } else {
                UniFeedback("路线已调整", systemImage:"map", description:Text("请返回选择其他路线。"))
            }
        }
        .navigationTitle("成长路线").navigationBarTitleDisplayMode(.inline).tint(UniColor.link)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            UniTopItem(placement:.topBarTrailing) {
                UniNavigationLink { StudyJournalView(book:book,step:nil) } label: {
                    Image(systemName:"chart.bar").accessibilityLabel("练习记录")
                }
            }
        }
    }

    private func timeline(_ route: StudyTrack, current: StudyStep?) -> some View {
        ScrollViewReader { proxy in
            StudyMilestones(steps: route.steps, nextID: current?.id,
                             reload: { await book.load(auth, reload: true) }) { anchor in
                banner(route).padding(.top, 12)
                let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                                              : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    Text("四年安排").uniFont(19, weight: .semibold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    if let current {
                        Button {
                            withAnimation(still ? nil : UniMotion.transition) {
                                proxy.scrollTo(current.id, anchor: anchor)
                            }
                        } label: {
                            Text("定位下一项").font(.subheadline.weight(.medium))
                                .foregroundStyle(UniColor.link).frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(TactileButton()).accessibilityIdentifier("study.route.next")
                    }
                }
                .padding(.top, 11).padding(.bottom, 3)
            } row: { item, reading in
                UniNavigationLink {
                    StudyPracticeView(book: book, key: item.id)
                } label: {
                    StudyMilestoneLabel(step: item, next: current?.id == item.id,
                                        currentTerm: item.term == book.workspace?.term,
                                        progress: book.workspace?.status(item.id),
                                        minutes: book.workspace?.totals.first { $0.id == item.id }?.minutes,
                                        reading: reading)
                }
                .buttonStyle(TactileButton(scale: 0.986))
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer(route, next: current) }
        }
    }

    private func banner(_ route:StudyTrack) -> some View {
        let done = Set(route.steps.filter { book.workspace?.status($0.id)?.state == .done }.map(\.id))
        let selected = book.workspace?.preferences.focus == route.id
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                Image("service_growth").renderingMode(.original).resizable().scaledToFit()
                    .frame(width: 45, height: 45).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(selected ? "当前路线" : "方向建议").uniFont(12, weight: .medium)
                        .foregroundStyle(UniColor.link)
                    Text(route.name).uniFont(20, weight: .semibold)
                        .foregroundStyle(UniColor.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(route.brief).uniFont(14).lineSpacing(4)
                .foregroundStyle(UniColor.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 5) {
                    ForEach(route.steps) { item in
                        Capsule().fill(done.contains(item.id) ? UniColor.link : UniColor.link.opacity(0.15))
                            .frame(height: 5)
                    }
                }
                .accessibilityHidden(true)
                Text("已完成 \(done.count) / \(route.steps.count) 项练习")
                    .uniFont(13, weight: .medium).monospacedDigit().foregroundStyle(UniColor.secondary)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .uniInsetCard(.aqua, radius: 23)
    }

    @ViewBuilder private func footer(_ route:StudyTrack,next:StudyStep?) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) :
                                        AnyLayout(HStackLayout(spacing: 12))
        layout {
            if let current = book.workspace {
                Button(current.preferences.focus == route.id ? "每周目标" : "选为主线") {
                    book.editIssue = nil
                    adjust = true
                }.buttonStyle(UniAction())
                if let next {
                    UniNavigationLink {
                        StudyPracticeView(book:book,key:next.id)
                    } label: {
                        Text("继续练习").frame(maxWidth:.infinity)
                    }.buttonStyle(UniAction(primary:true))
                } else {
                    UniNavigationLink("回看作品") { StudyJournalView(book:book,step:nil) }
                }
            } else { StudyLoginAction(book:book) }
        }
        .controlSize(.large).frame(maxWidth:.infinity).padding(.horizontal,16).padding(.vertical,10)
        .background(UniColor.surface).overlay(alignment: .top) { UniInsetRule() }
    }
}

private struct StudyPreferencesSheet: View {
    let book: StudyBook
    @State private var value: StudyPreferences
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth

    init(book: StudyBook, initial: StudyPreferences, track: String) {
        self.book = book
        var next = initial
        next.focus = track
        _value = State(initialValue:next)
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section("主线") {
                    UniSelectionField("成长路线", selection:$value.focus,
                                      [(Optional<String>.none, "按专业和方向推荐")] +
                                      book.tracks().map { (Optional($0.id), $0.name) })
                    UniCounter("每周 \(value.weeklyMinutes) 分钟",value:$value.weeklyMinutes,in:15...3360, step:15)
                }
                Section {
                    UniChoiceBar("偏好时段", selection:$value.timeBand, values:StudyBand.allCases) { $0.title }
                    let days = ["周一","周二","周三","周四","周五","周六","周日"]
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:58))],spacing:10) {
                        ForEach(0..<7,id:\.self) { n in
                            let chosen = (value.weekdayMask & (1 << n)) != 0
                            Button { value.weekdayMask ^= 1 << n } label: {
                                Text(days[n]).font(.subheadline.bold()).frame(maxWidth:.infinity,minHeight:44)
                                    .foregroundStyle(chosen ? Color.white : studyGreen)
                                    .background(chosen ? UniColor.jadeFill : studyGreen.opacity(0.09), in:Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }
                } header: { Text("每周空档") } footer: {
                    Text("至少选一天。推荐时段会避开本机课表和日程，保存偏好不会移动已有练习。")
                }
                if let issue = book.editIssue { Text(issue).foregroundStyle(UniColor.danger) }
            }
            .navigationTitle("每周目标").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                UniTopItem(placement:.confirmationAction) {
                    Button("保存") {
                        Task {
                            if await book.save(auth,action:{ _ = try await APIClient.shared.updateStudyPreferences(value) }) {
                                dismiss()
                            }
                        }
                    }.disabled(book.saving || value.weekdayMask == 0)
                }
            }
        }
        .interactiveDismissDisabled(book.saving)
        .tint(studyGreen)
    }
}
