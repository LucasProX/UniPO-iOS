import SwiftUI
import UniPOCore
import UniPOUI

extension Notification.Name {
    static let activityAgendaChanged = Self("unipo.activity.agenda.changed")
}

/// Only verified, matching account responses may move a device reminder.
struct ActivityDiaryChange {
    let viewer: TeamViewer
    let id: Int64
    let row: CampusAppointment?

    @MainActor static func receive(_ value:ActivityView, auth:AuthStore, viewer:TeamViewer,
                                   announce:Bool) throws {
        guard value.id > 0, viewer == TeamViewer(auth), !auth.isSessionRecoveryPending,
              let file = AgendaReminderFile(auth) else { return }
        if announce {
            let change = ActivityDiaryChange(viewer:viewer,id:value.id,row:CampusAppointment.event(value))
            NotificationCenter.default.post(name:.activityAgendaChanged,object:change)
        }
        try file.save { $0.reconcileActivity(value) }
    }

    /// Recheck only when this account has previously opted in. A partial or
    /// failed list cannot cancel alarms. Ignore stale results after any edit.
    @MainActor static func refresh(_ auth:AuthStore) async {
        guard auth.isAuthenticated, !auth.isSessionRecoveryPending, let file = AgendaReminderFile(auth),
              let prior = try? file.load(), prior.hasActivityReminder else { return }
        let viewer = TeamViewer(auth)
        do {
            let rows = try await APIClient.shared.appointments(.activity)
            guard !Task.isCancelled, viewer == TeamViewer(auth), !auth.isSessionRecoveryPending,
                  file == AgendaReminderFile(auth) else { return }
            var agenda = CampusAgenda()
            agenda.receive(.activity,items:rows)
            try file.save { if $0 == prior { $0.reconcile(agenda) } }
        } catch {
            // Keep the last confirmed schedule offline. The calendar displays
            // the source-specific retry affordance on its next refresh.
        }
    }
}

struct ActivityDiaryRow: View {
    let event: ActivityView
    let owner: Int64
    let start, end: Date
    @Environment(\.scenePhase) private var phase
    @State private var conflicts: [StudyBlock] = []
    @State private var failure: String?

    var body: some View {
        VStack(spacing:0) {
            UniNavigationLink {
                DiaryDay(day:start,owner:owner).id(owner)
            } label: {
                HStack(spacing:12) {
                    Image(systemName:"calendar")
                        .font(.title3).foregroundStyle(UniColor.link)
                        .frame(width:36,height:36)
                        .background(UniColor.link.opacity(0.09),in:RoundedRectangle(cornerRadius:11,style:.continuous))
                    VStack(alignment:.leading,spacing:4) {
                        Text(CampusAppointment.event(event) == nil ? "查看当天安排" : "已加入我的校历")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                        if let first = conflicts.first {
                            let suffix = conflicts.count > 1 ? "等 \(conflicts.count) 项" : ""
                            Text("与「\(first.title)」\(suffix)时间重叠")
                                .foregroundStyle(UniColor.secondary).font(.footnote)
                        } else if let failure {
                            Text(failure).font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text("查看当天课表和校园安排").font(.footnote).foregroundStyle(.secondary)
                        }
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength:4)
                    Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }.frame(minHeight:54).contentShape(Rectangle())
            }.buttonStyle(TactileButton(scale:0.985))
            TimelineView(.periodic(from:.now,by:15)) { tick in
                if let reminder = CampusAppointment.event(event,at:max(tick.date,Date()))?.reminder {
                    VStack(spacing:0) {
                        Divider().padding(.vertical,4)
                        DiaryAlertButton(reminder:reminder).font(.subheadline)
                    }
                }
            }
        }
        .padding(.horizontal,13).padding(.vertical,8)
        .background(UniColor.surface,
                    in:RoundedRectangle(cornerRadius:17,style:.continuous))
        .task(id:"\(owner):\(start.timeIntervalSince1970):\(end.timeIntervalSince1970):\(phase == .active)") {
            conflicts = []
            failure = nil
            guard phase == .active else { return }
            let library = ToolLibrary(owner:owner)
            guard library.error == nil else { failure = "暂时无法读取本机安排"; return }
            let span = StudyClock.calendar.dateComponents([.day],from:StudyClock.calendar.startOfDay(for:start),to:end)
            let days = min(366,max(1,(span.day ?? 0)+1))
            conflicts = library.practiceObligations(from:start,days:days)
                .filter { $0.start < end && start < $0.end }.sorted { $0.start < $1.start }
        }
    }
}
