import SwiftUI
import UniPOCore
import UniPOUI

struct DutyEntry: View {
    let access: Capabilities
    let workload: DeskLoads
    let open: () -> Void
    let jump: (DeskLoads.Route) -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var still

    private struct Summary {
        let mark: ServiceMark
        let state: String
        var detail: String? = nil
        var action: String? = nil
    }

    private var summary: Summary {
        switch workload.primary {
        case .letters:
            let mail = workload.letters
            let held = mail?.held ?? 0
            let waiting = mail?.waiting ?? 0
            let state = held > 0 ? "\(held) 封在审" : waiting > 0 ? "\(waiting) 封待领取" : "暂无待审来信"
            var detail: String?
            if held > 0, let date = mail?.firstDeadline, ActivityTime.parse(date) != nil {
                detail = ActivityTime.short(date) + " 前处理"
            }
            return Summary(mark: .mail, state: state,
                           detail: detail, action: mail?.callToAction)
        case .applications(let mode):
            let board = workload.identities
            if mode == "pending" {
                return Summary(mark: .shield,
                               state: "\(board?.pending ?? 0) 份待核验 · \(board?.active ?? 0) 份在任", action: "去核验")
            }
            if mode == "expiring" {
                return Summary(mark: .history,
                               state: "\(board?.expiring ?? 0) 份授权即将到期", action: "看交接")
            }
            return Summary(mark: .people,
                           state: "\(board?.active ?? 0) 份在任授权", action: "看授权")
        case .event(let event):
            let status = event.checkinOpen ? "签到中" : event.pending > 0
                ? "\(event.pending) 人待审" : "\(event.registered) 人已报名"
            let time = ActivityTime.short(event.startsAt)
            return Summary(mark: .ticket,
                           state: time.isEmpty ? status : status + "  ·  " + time,
                           detail: event.title, action: event.callToAction)
        case .publish:
            return Summary(mark: .create,
                           state: access.currentTeams.first?.name ?? access.deskTitle, action: "办活动")
        case nil:
            if let duty = access.currentTeams.first {
                return Summary(mark: .people,
                               state: duty.name + " · " + duty.position)
            }
            return Summary(mark: .school, state: access.deskTitle)
        }
    }

    var body: some View {
        let info = summary
        let large = type >= .xxLarge
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                           : AnyLayout(HStackLayout(spacing: 9))
        return layout {
            Button(action: open) {
                HStack(alignment: .top, spacing: 12) {
                    ServiceGlyph(info.mark, size: 22).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Text(access.workTitle).uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
                            Image(systemName: "chevron.forward")
                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(UniColor.secondary)
                        }
                        Text(info.state).uniFont(13, weight: .medium)
                            .foregroundStyle(UniColor.secondary).monospacedDigit()
                            .contentTransition(still ? .identity : .numericText())
                        if let detail = info.detail, !detail.isEmpty {
                            Text(detail).uniFont(13).foregroundStyle(UniColor.secondary)
                                .lineLimit(large ? nil : 2)
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale: 0.985))
            if let route = workload.primary, let action = info.action {
                Button { jump(route) } label: {
                    Text(action).font(.subheadline.weight(.semibold))
                        .foregroundStyle(UniColor.link)
                        .padding(.horizontal,12).padding(.vertical,8)
                        .background(UniColor.link.opacity(0.09),in:RoundedRectangle(cornerRadius:11,style:.continuous))
                        .frame(minWidth: 56, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .fixedSize(horizontal: !large, vertical: true)
                .accessibilityLabel(action)
                .accessibilityIdentifier("duty.primary.action")
                .buttonStyle(TactileButton(scale: 0.96))
            }
        }
        .padding(.vertical, 14)
    }
}

struct DutyTarget: View {
    @Environment(AuthStore.self) private var auth
    let destination: DeskLoads.Route
    let organizer: ActivityOrganizerProfile?
    var body: some View {
        switch destination {
        case .letters(let tray):
            LetterDeskView(start:tray)
        case .applications(let mode):
            IdentityQueue(mode:mode,title:mode == "pending" ? "待核验身份" : mode == "expiring" ? "任期交接" : "在任授权")
        case .publish:
            if let organizer, organizer.canPublish {
                CreateActivityView(profile:organizer)
            } else {
                SchoolSheet { Text("请重新确认你的活动发布权限") }
            }
        case .event(let task):
            DutyEventTarget(task:task).id("\(auth.authenticationRevision)-\(auth.profile?.schoolId ?? 0)-\(task.id)")
        }
    }
}

private struct DutyEventTarget: View {
    let task: OrganizerLoad.Event
    @Environment(\.scenePhase) private var phase
    @State private var refreshed: ActivityView?
    @State private var failure: String?

    var body: some View {
        Group {
            if let event = refreshed, phase == .active {
                if task.checkinOpen && event.checkinOpen {
                    OrganizerCheckinView(activity:event)
                } else {
                    ActivityRosterView(activity:event,pending:task.pending > 0)
                }
            } else if let failure {
                SchoolSheet { UniErrorState(failure) { Task { await read() } } }
            } else {
                SchoolSheet { UniBusy("正在确认活动权限") }
            }
        }.task(id:phase) {
            refreshed = nil
            if phase == .active { await read() }
        }
    }

    @MainActor private func read() async {
        failure = nil
        do {
            let activity = try await APIClient.shared.activity(id:task.id)
            guard !Task.isCancelled, phase == .active else { return }
            if activity.canManage { refreshed = activity }
            else { failure = "目前没有这场活动的管理权限" }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}

struct OrganizerRow: View {
    let task: OrganizerLoad.Event
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(alignment:.top,spacing:13) {
                if typeSize < .xxLarge, let date = ActivityTime.parse(task.startsAt) {
                    dateTile(date)
                }
                VStack(alignment:.leading,spacing:7) {
                    Text(task.title).font(.headline).foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal:false,vertical:true)
                    if typeSize >= .xxLarge || ActivityTime.parse(task.startsAt) == nil {
                        Text(ActivityTime.day(task.startsAt)).font(.footnote).foregroundStyle(UniColor.secondary)
                    }
                    HStack(spacing:5) {
                        Image(systemName:"clock").font(.caption).accessibilityHidden(true)
                        Text(ActivityTime.hours(task.startsAt,task.endsAt))
                            .monospacedDigit().fixedSize(horizontal:false,vertical:true)
                    }.font(.footnote).foregroundStyle(UniColor.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Rectangle().fill(UniColor.mist).frame(height:0.7).accessibilityHidden(true)
            ViewThatFits(in:.horizontal) {
                HStack(spacing:10) {
                    status.fixedSize(horizontal:true,vertical:false)
                    Spacer(minLength:0)
                    action.fixedSize(horizontal:true,vertical:false)
                }
                VStack(alignment:.leading,spacing:12) { status; action }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.top,16).padding(.bottom,13).contentShape(Rectangle())
    }

    private func dateTile(_ date:Date) -> some View {
        let calendar = ActivityTime.calendar
        let month = calendar.component(.month,from:date)
        let day = calendar.component(.day,from:date)
        return VStack(spacing:0) {
            Text("\(month)月").font(.caption.weight(.semibold))
            Text("\(day)").font(.system(.title3,design:.rounded,weight:.bold)).monospacedDigit()
        }
        .padding(.horizontal,6).padding(.vertical,6).frame(minWidth:49)
        .foregroundStyle(UniColor.link)
        .background(UniColor.link.opacity(0.085),in:RoundedRectangle(cornerRadius:12,style:.continuous))
        .accessibilityElement(children:.ignore).accessibilityLabel(ActivityTime.day(task.startsAt))
    }

    private var status: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:6)) :
            AnyLayout(HStackLayout(spacing:10))
        return layout {
            if task.checkinOpen {
                Text("签到中").fontWeight(.semibold).foregroundStyle(UniColor.link)
            }
            if task.pending > 0 {
                Text("\(task.pending) 人待审").fontWeight(.semibold).foregroundStyle(UniColor.link)
            }
            Text("报名 \(task.registered)")
            if task.waiting > 0 { Text("候补 \(task.waiting)") }
        }
        .font(.footnote).monospacedDigit().foregroundStyle(UniColor.secondary)
        .contentTransition(still ? .identity : .numericText())
    }

    private var action: some View {
        let actionable = task.pending > 0 || task.checkinOpen
        return HStack(spacing:5) {
            Text(task.callToAction).font(.subheadline.weight(.semibold))
            Image(systemName:"chevron.right").font(.caption2.bold()).accessibilityHidden(true)
        }
        .foregroundStyle(actionable ? UniColor.actionInk : UniColor.link)
        .padding(.horizontal,13).padding(.vertical,8)
        .background(actionable ? UniColor.actionFill : UniColor.paper,
                    in:RoundedRectangle(cornerRadius:11,style:.continuous))
    }
}
