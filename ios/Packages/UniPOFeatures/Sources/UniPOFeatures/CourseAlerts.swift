import SwiftUI
import UniPOCore
import UniPOUI

import UserNotifications

extension Notification.Name {
    static let localAgendaChanged = Notification.Name("unipo.device.agenda.changed")
}

extension AgendaReminderFile {
    @MainActor init?(_ auth: AuthStore) {
        self.init(base:AppConfig.apiBaseURL,owner:auth.profile?.id,school:auth.profile?.schoolId)
    }

    @MainActor func save(_ edit: (inout AgendaReminders) throws -> Void) throws {
        if try update(edit) {
            CourseAlerts.shared.reload(owner:owner)
            NotificationCenter.default.post(name:.localAgendaChanged,object:nil)
        }
    }
}

extension ToolLibrary {
    @discardableResult func saveTimetable(_ value: CampusSchedule, previous: CampusSchedule,
                                          reason: String = "更新课表前") -> Bool {
        var history = shelf.courseArchive ?? CourseArchive()
        if let stored = shelf.timetable, stored != previous {
            error = "课表已修改，请返回后重新核对"
            return false
        }
        do { try history.save(before: previous, after: value, reason: reason) }
        catch { self.error = error.localizedDescription; return false }
        return writeTimetable(value, history: history)
    }

    func restoreTimetable(_ preview: CourseRestorePreview) throws {
        guard let current = shelf.timetable, var history = shelf.courseArchive else {
            throw ToolIssue("当前课表已清除")
        }
        let selected = try history.restore(preview, current: current)
        guard writeTimetable(selected, history: history) else {
            throw ToolIssue(error ?? "未能写入课表，请检查设备空间")
        }
    }

    private func writeTimetable(_ value: CampusSchedule, history: CourseArchive) -> Bool {
        guard update({ state in
            state.timetable = value
            state.courseArchive = history.entries.isEmpty ? nil : history
        }) else { return false }
        let scope = ownerID
        Task { @MainActor in CourseAlerts.shared.refresh(owner:scope, term:value.current) }
        return true
    }
}

@MainActor final class CourseAlerts {
    static let shared = CourseAlerts()
    private let center = UNUserNotificationCenter.current()
    private let prefix = "unipo.course."
    private var task: Task<Void,Never>?
    private var scope: Int64?
    private var school: Int64?
    private var started = false

    func authorize() async -> Bool {
        let setting = await center.notificationSettings().authorizationStatus
        switch setting {
        case .authorized,.provisional,.ephemeral: return true
        case .notDetermined: return (try? await center.requestAuthorization(options:[.alert,.sound])) ?? false
        default: return false
        }
    }

    func authorized() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional || status == .ephemeral
    }

    func activate(owner:Int64?,school:Int64?) {
        let profileChanged = !started || scope != owner || self.school != school
        scope = owner
        self.school = school
        started = true
        let library = ToolLibrary(owner:owner)
        if library.error == nil || profileChanged {
            enqueue(owner:owner,term:library.shelf.timetable?.current)
        }
    }

    func refresh(owner:Int64?,term:CampusTerm?) {
        guard started, owner == scope else { return }
        enqueue(owner:owner,term:term)
    }

    /// Serialize rewrites, including the last in-flight add, so an earlier identity
    /// cannot re-register an old notification after the new identity is active.
    func reload(owner:Int64?) {
        guard started, owner == scope else { return }
        let library = ToolLibrary(owner:owner)
        guard library.error == nil else { return }
        enqueue(owner:owner,term:library.shelf.timetable?.current)
    }

    private struct Fire {
        let id, destination: String
        let at: Date
        var lesson: LessonTicket? = nil
        var diary: DiaryTicket? = nil
    }
    private func enqueue(owner:Int64?,term:CampusTerm?) {
        let previous = task
        let reminders = AgendaReminderFile(base:AppConfig.apiBaseURL,owner:owner,school:school)
        previous?.cancel()
        task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let pending = await center.pendingNotificationRequests()
            let visible = await center.deliveredNotifications()
            guard !Task.isCancelled else { return }
            let owned = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            let expired = visible.map(\.request.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers:owned)
            center.removeDeliveredNotifications(withIdentifiers:expired)
            let library = ToolLibrary(owner:owner)
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional || status == .ephemeral else { return }
            let room = min(48,max(0,60-pending.count+owned.count))
            var slots = (term?.lessons() ?? []).compactMap { lesson -> Fire? in
                guard lesson.course.lead >= 0 else { return nil }
                return Fire(id:lesson.id,destination:"schedule",at:lesson.start.addingTimeInterval(-Double(lesson.course.lead)*60),
                            lesson:LessonTicket(owner:owner,school:self.school,lesson:lesson))
            }
            for item in library.shelf.records {
                guard let lead = item.lead, lead >= 0, [ToolKind.calendar,.countdown,.jobs].contains(item.kind),
                      item.kind != .jobs || item.stage != "已结束" else { continue }
                slots.append(Fire(id:"item." + item.id.uuidString,destination:item.kind.rawValue,
                                  at:item.date.addingTimeInterval(-Double(lead)*60)))
            }
            if let reminders, let projection = try? reminders.load() {
                slots += projection.pending().map {
                    Fire(id:"diary." + $0.id.uuidString,destination:"calendar",at:$0.at,
                         diary:DiaryTicket(file:reminders,fire:$0))
                }
            }
            let now = Date()
            let relevant = slots.filter { $0.at > now }.sorted { $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at }
            var scheduled = 0
            for fire in relevant {
                guard !Task.isCancelled, scheduled < room else { return }
                // The calendar trigger has whole-second precision. Time spent
                // scheduling a previous alarm must not consume an expired slot.
                guard fire.at.timeIntervalSince1970.rounded(.down) > Date().timeIntervalSince1970 else { continue }
                let content = UNMutableNotificationContent()
                content.title = fire.destination == "schedule" ? "课程提醒" : "个人日程提醒"
                content.body = fire.destination == "schedule" ? "有一节课即将开始，点此查看课表。" : "有一项安排即将开始，点此查看。"
                content.sound = .default
                let routing = fire.lesson?.payload ?? fire.diary?.payload
                content.userInfo = routing ?? ["courseOwner":String(owner ?? 0),"localDestination":fire.destination]
                let at = fire.at
                var parts = StudyClock.calendar.dateComponents([.year,.month,.day,.hour,.minute,.second],from:at)
                parts.timeZone = StudyClock.calendar.timeZone
                let alarm = UNCalendarNotificationTrigger(dateMatching:parts,repeats:false)
                let request = UNNotificationRequest(identifier:prefix + fire.id,content:content,trigger:alarm)
                do {
                    try await center.add(request)
                    scheduled += 1
                } catch {
                    guard !Task.isCancelled, await authorized() else { return }
                    // One malformed request should not suppress later items.
                }
            }
        }
    }
}
