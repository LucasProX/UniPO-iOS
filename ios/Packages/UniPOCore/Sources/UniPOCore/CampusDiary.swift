import Foundation
import Observation

/// A separate instance per screen, scoped to an authenticated viewer and school.
/// A failed fetch preserves the last successful projection only inside that scope.
@MainActor @Observable
public final class CampusDiary {
    public typealias Fetch = (AppointmentSource) async throws -> [CampusAppointment]
    public private(set) var agenda = CampusAgenda()
    public private(set) var loading = false
    private var scope: String?
    private var generation = UUID()
    private let fetch: Fetch
    private let timeout: UInt64

    public init(timeout: UInt64 = 6_500_000_000,
                fetch: @escaping Fetch = { try await APIClient.shared.appointments($0) }) {
        self.fetch = fetch
        self.timeout = timeout
    }

    public func clear() {
        generation = UUID()
        scope = nil
        loading = false
        agenda = CampusAgenda()
    }

    public func applyActivity(id:Int64, row:CampusAppointment?, auth:AuthStore) {
        guard let account = auth.profile,
              scope == "\(account.id):\(account.schoolId ?? 0):\(auth.authenticationRevision)" else { return }
        generation = UUID()
        loading = false
        agenda.applyActivity(id:id,row:row)
    }

    public func refresh(_ auth: AuthStore, excluding: Set<AppointmentSource> = []) async {
        guard let account = auth.profile else { clear(); return }
        let stamp = auth.authenticationRevision
        let school = account.schoolId
        await reload(scope: "\(account.id):\(school ?? 0):\(stamp)",
                     sources: Set(AppointmentSource.allCases).subtracting(excluding)) {
            auth.authenticationRevision == stamp && auth.profile?.id == account.id && auth.profile?.schoolId == school
        }
    }

    func reload(scope key: String, sources: Set<AppointmentSource>, stillCurrent: () -> Bool) async {
        if key != scope { clear(); scope = key }
        let run = UUID()
        generation = run
        loading = true
        defer { if generation == run { loading = false } }
        guard !sources.isEmpty else { return }
        let fetch = fetch
        let deadline = timeout
        var waiting = sources
        await withTaskGroup(of: (AppointmentSource?, [CampusAppointment]?).self) { group in
            for source in sources {
                group.addTask { (source, try? await fetch(source)) }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: deadline)
                return (nil, nil)
            }
            for await (origin, entries) in group {
                guard !Task.isCancelled, generation == run, stillCurrent() else {
                    group.cancelAll()
                    if generation == run && !stillCurrent() { clear() }
                    break
                }
                guard let origin else {
                    for stale in waiting { agenda.receive(stale, items: nil) }
                    group.cancelAll()
                    break
                }
                agenda.receive(origin, items: entries)
                waiting.remove(origin)
                if waiting.isEmpty { group.cancelAll(); break }
            }
        }
    }
}

public extension CampusDiary {
    var warning: String? {
        if agenda.unavailable.isEmpty { return nil }
        let missing = agenda.unavailable.map(\.rawValue).sorted().joined(separator: "、")
        return missing + "未能同步，部分安排可能缺失或已变更。"
    }
}
