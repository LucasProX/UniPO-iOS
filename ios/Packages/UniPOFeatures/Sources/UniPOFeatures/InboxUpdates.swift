import SwiftUI
import UniPOCore
import UniPOUI

extension Notification.Name {
    static let campusReportsChanged = Notification.Name("unipo.live.report-review")
    static let campusWordListChanged = Notification.Name("unipo.live.school-words")
    static let campusRoomsChanged = Notification.Name("unipo.live.rooms")
    static let campusFileWithdrawn = Notification.Name("unipo.live.direct.file.withdrawn")
    static let campusDirectReconnected = Notification.Name("unipo.live.direct.resumed")
    static let campusReceiptsChanged = Notification.Name("unipo.live.direct.read")
    static let campusDirectChanged = Notification.Name("unipo.live.direct")
}

struct FileWithdrawal {
    let conversation, message: Int64

    @MainActor func announce() {
        NotificationCenter.default.post(name:.campusFileWithdrawn,object:self)
    }
}

/// Coalesce short bursts without letting continuous room traffic starve refreshes.
/// Payloads never pass between views. Each destination reads its own authorized snapshot.
@MainActor final class InboxUpdates {
    private let socket = RealtimeClient.shared
    private var sessionID: String?
    private var changes = Set<String>()
    private var pending: Task<Void,Never>?

    func synchronize(auth: AuthStore, active: Bool) {
        guard active, !auth.isSessionRecoveryPending, let session = auth.session else { stop(); return }
        let revision = auth.authenticationRevision
        let school = auth.profile?.schoolId
        let key = "\(session.user.id):\(revision):\(school ?? 0)"
        guard key != sessionID else { return }
        stop()
        sessionID = key
        if let school {
            Task { _ = try? await APIClient.shared.schoolWordList(school:school, expectedRevision:revision) }
        }
        socket.onEvent = { [weak self, weak auth] event, payload in
            guard self?.sessionID == key, auth?.authenticationRevision == revision else { return }
            if event == "schoolWordListChanged" || event == "reportReview" {
                guard let school, auth?.profile?.schoolId == school,
                      (payload["schoolId"] as? NSNumber)?.int64Value == school else { return }
                if event == "reportReview" { self?.enqueue(event, key:key); return }
                guard let version = (payload["version"] as? NSNumber)?.int64Value, version > 0 else { return }
                Task { [weak self] in
                    _ = try? await APIClient.shared.schoolWordList(school:school, expectedRevision:revision, requiredVersion:version)
                    self?.enqueue(event,key:key)
                }
                return
            }
            if event == "attachmentRemoved" {
                if let conversation = payload["conversationId"] as? Int64, conversation > 0,
                   let message = payload["messageId"] as? Int64, message > 0 {
                    FileWithdrawal(conversation:conversation,message:message).announce()
                }
                self?.enqueue("message",key:key)
                return
            }
            guard ["group","message","messageRead","notification","comment","post"].contains(event) else { return }
            self?.enqueue(event, key: key)
        }
        socket.onReady = { [weak self, weak auth] in
            guard self?.sessionID == key, auth?.authenticationRevision == revision else { return }
            if let school, auth?.profile?.schoolId == school {
                Task { _ = try? await APIClient.shared.schoolWordList(school:school, expectedRevision:revision) }
            }
            self?.enqueue("ready", key: key)
        }
        socket.connect(token: session.token)
    }

    func stop() {
        sessionID = nil
        pending?.cancel()
        pending = nil
        changes.removeAll()
        socket.onReady = nil
        socket.onEvent = nil
        socket.disconnect()
    }

    private func enqueue(_ event: String, key: String) {
        changes.insert(event)
        guard pending == nil else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(360)) } catch { return }
            guard !Task.isCancelled, let self, self.sessionID == key else { return }
            let batch = self.changes
            self.changes.removeAll()
            self.pending = nil
            let center = NotificationCenter.default
            if batch.contains("reportReview") { center.post(name:.campusReportsChanged,object:nil) }
            if batch.contains("schoolWordListChanged") { center.post(name:.campusWordListChanged,object:nil) }
            if batch.contains("ready") {
                center.post(name:.campusDirectReconnected,object:nil)
            }
            if batch.contains("group") || batch.contains("ready") {
                center.post(name:.campusRoomsChanged,object:nil)
            }
            if batch.contains("messageRead") || batch.contains("ready") {
                center.post(name:.campusReceiptsChanged,object:nil)
            }
            if batch.contains("message") || batch.contains("ready") {
                center.post(name:.campusDirectChanged,object:nil)
            }
            center.post(name:.unipoNotificationsRead,object:nil)
        }
    }
}

@MainActor func campusRoomChanged() {
    NotificationCenter.default.post(name:.campusRoomsChanged,object:nil)
    NotificationCenter.default.post(name:.unipoNotificationsRead,object:nil)
}
