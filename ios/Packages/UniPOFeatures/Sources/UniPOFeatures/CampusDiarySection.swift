import SwiftUI
import UniPOCore
import UniPOUI

extension AppointmentSource {
    var icon: String {
        switch self {
        case .meetup: return "ticket"
        case .market: return "bag"
        case .activity: return "flag"
        case .bulletin: return "bell"
        case .practice: return "timer"
        case .guide: return "book"
        case .personal: return "checklist"
        }
    }
    var color: Color {
        switch self {
        case .meetup, .practice: return ExchangeColor.green
        case .market, .bulletin: return UniColor.gold
        case .personal: return ExchangeColor.purple
        default: return UniColor.blue
        }
    }
}

struct CampusDiarySection: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var library: ToolLibrary
    @State private var diary = CampusDiary()
    @State private var opened: CampusAppointment?
    @State private var refresh = 0
    @State private var localIssue: String?
    let day: Date?
    var fromTimetable = false

    private var local: [StudyBlock] {
        let base = day ?? Date()
        return library.practiceObligations(from: base, days: day == nil ? 22 : 1)
    }
    var body: some View {
        let rows = diary.agenda.shown(on: day)
        Section {
            let offline = local
            if diary.loading && rows.isEmpty { UniBusy("正在核对校园安排") }
            if rows.isEmpty && !diary.loading && diary.warning == nil {
                Text(day == nil ? "近期没有待办的校园安排" : "当天没有待办的校园安排")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(rows) { event in
                HStack(spacing:6) {
                    Button { opened = event } label: { row(event, offline: offline) }.buttonStyle(.plain)
                    if let reminder = event.reminder {
                        DiaryAlertButton(reminder:reminder,compact:true)
                            .disabled(diary.loading || diary.agenda.unavailable.contains(event.source))
                    }
                }
            }
            if let localIssue { Text(localIssue).font(.footnote).foregroundStyle(UniColor.secondary) }
            if let issue = diary.warning {
                Button { refresh += 1 } label: {
                    Label(issue + " 重新同步", systemImage: "arrow.clockwise")
                        .font(.footnote).multilineTextAlignment(.leading)
                }.disabled(diary.loading)
            }
        } header: {
            HStack {
                Text("校园安排")
                Spacer()
                Button { refresh += 1 } label: {
                    Image(systemName: "arrow.clockwise").padding(6)
                }.accessibilityLabel("刷新校园安排").disabled(diary.loading)
            }
        } footer: {
            if fromTimetable {
                VStack(alignment:.leading,spacing:4) {
                    Text("按北京时间显示，含已关注通知的截止时间。")
                    if rows.contains(where: { $0.source == .meetup || $0.source == .market }) {
                        Text("邀约与面交各预留 30 分钟。")
                    }
                }
                .font(.footnote).foregroundStyle(UniColor.secondary)
                .fixedSize(horizontal:false,vertical:true)
                .padding(.bottom,12)
            } else {
                Text("北京时间。自动汇总已确认的活动、邀约、面交、练习、成长计划和任务，以及你关注的通知截止时间。邀约与面交预留 30 分钟。")
            }
        }
        .task(id: "\(auth.authenticationRevision):\(auth.profile?.schoolId ?? 0):\(phase == .active):\(refresh)") {
            if phase == .active {
                let file = AgendaReminderFile(auth)
                let before = try? file?.load()
                await diary.refresh(auth)
                guard !Task.isCancelled, let file, file == AgendaReminderFile(auth) else { return }
                do {
                    try file.save { if before == $0 { $0.reconcile(diary.agenda) } }
                    localIssue = nil
                } catch { localIssue = error.localizedDescription }
            }
        }
        .onChange(of: auth.authenticationRevision) { _,_ in diary.clear(); opened = nil; refresh += 1 }
        .onChange(of: auth.profile?.schoolId) { _,_ in diary.clear(); opened = nil; refresh += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .unipoBulletinChanged)) { _ in refresh += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .unipoMeetupChanged)) { _ in refresh += 1 }
        .onReceive(NotificationCenter.default.publisher(for:.activityAgendaChanged)) { note in
            guard let change = note.object as? ActivityDiaryChange, change.viewer == TeamViewer(auth) else { return }
            diary.applyActivity(id:change.id,row:change.row,auth:auth)
            refresh += 1
        }
        .fullScreenCover(item: $opened, onDismiss: { refresh += 1 }) { event in
            if let link = event.link { CampusDestination.link(link).destination.environment(auth) }
            else { SchoolSheet { DiaryTerm(term: event.termStart) }.environment(auth) }
        }
    }

    private func row(_ row: CampusAppointment, offline: [StudyBlock]) -> some View {
        let b = row.block
        let overlapping = row.blocksTime && (offline + diary.agenda.rows.filter(\.blocksTime).map(\.block)).contains { $0.id != b.id && $0.start < b.end && $0.end > b.start }
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if let continued = AgendaTiming.continuation(on:day,from:b.start,to:b.end) {
                    Text(continued).font(.footnote.weight(.semibold)).monospacedDigit()
                        .frame(maxWidth:76,alignment:.leading)
                } else {
                    Text(b.start, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute())
                        .font(.body.weight(.semibold)).monospacedDigit()
                    Text(b.start, format: .dateTime.month(.defaultDigits).day())
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.frame(minWidth: 55, alignment: .leading)
            Capsule().fill(row.source.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 5) {
                Label(row.source.rawValue, systemImage: row.source.icon)
                    .font(.caption.weight(.semibold)).foregroundStyle(row.source.color)
                Text(b.title).font(.subheadline.weight(.medium)).lineLimit(2)
                if !row.detail.isEmpty && b.title != row.detail {
                    Text(row.detail).font(.footnote).lineLimit(2).foregroundStyle(.secondary)
                }
                if overlapping {
                    Label("时间重叠", systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(UniColor.gold)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
        }.environment(\.timeZone, ActivityTime.zone).padding(.vertical, 6).contentShape(Rectangle())
    }
}

private struct DiaryTerm: View {
    @State private var store = TermPlanStore()
    let term: String?
    var body: some View {
        ScrollView { TermPlanSection(store: store).padding() }
            .navigationTitle("学期清单").navigationBarTitleDisplayMode(.inline)
            .task { await store.load(termStart: term) }
    }
}

struct DiaryDay: View {
    let date: Date
    @StateObject private var local: ToolLibrary

    init(day: Date, owner: Int64) {
        date = day
        _local = StateObject(wrappedValue: ToolLibrary(owner: owner))
    }
    var body: some View {
        UniDirectory {
            Section("课表和本机安排") {
                let upcoming = local.practiceObligations(from: date, days: 1).filter {
                    AgendaTiming.covers(date,from:$0.start,to:$0.end)
                }.sorted { $0.start < $1.start }
                if let issue = local.error { Text(issue).font(.footnote).foregroundStyle(UniColor.danger) }
                else if upcoming.isEmpty { Text("当天没有本机安排").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(upcoming) { event in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(event.title).font(.body.weight(.medium))
                        Text(AgendaTiming.continuation(on:date,from:event.start,to:event.end) ??
                             ActivityTime.range(ActivityTime.iso(event.start), ActivityTime.iso(event.end)))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            CampusDiarySection(day: date)
        }.environmentObject(local)
        .navigationTitle(String(ActivityTime.short(ActivityTime.iso(date)).prefix(while: { $0 != " " })) + " 日程")
        .navigationBarTitleDisplayMode(.inline)
    }
}
