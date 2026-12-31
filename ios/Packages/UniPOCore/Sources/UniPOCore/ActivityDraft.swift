import Foundation
import Observation

/// Only new events are saved. Updating or cancelling an existing event still
/// requires the user's original version and explicit confirmation.
public struct ActivityDraft: Codable, Equatable, Sendable {
    /// The identifier belongs to a single verified term. A later term with the
    /// same display name must never inherit the previous term's material.
    public struct Slot: Equatable, Codable, Sendable {
        public let space: PrivateNotebook.Space
        public let teamId: Int64?
        let role: String?
        let scopeType: String
        let scopeId: Int64

        fileprivate init(_ space: PrivateNotebook.Space, _ team: StudentDuty?, level: String, target: Int64) {
            self.space = space
            teamId = team?.id
            role = team?.role
            scopeType = level
            scopeId = target
        }
    }

    /// A permit cannot be decoded from disk. The caller obtains fresh organizer
    /// permissions and, for a student organization, a current confirmed duty.
    public struct Permit: Equatable, Sendable {
        public let slot: Slot
        public let team: StudentDuty?
        public let profile: ActivityOrganizerProfile

        public init?(space: PrivateNotebook.Space, team: StudentDuty?, profile: ActivityOrganizerProfile,
                     at date: Date = Date()) {
            guard space.owner > 0, space.school > 0, profile.canPublish, let level = profile.level,
                  !profile.allowedScopes.isEmpty, profile.maxRewardXp >= 0, profile.maxRewardCoins >= 0,
                  profile.allowedScopes.allSatisfy({ ["SCHOOL","COLLEGE","MAJOR"].contains($0) }) else { return nil }
            let target: Int64?
            switch level {
            case "ADMIN","SCHOOL": target = space.school
            case "COLLEGE": target = profile.collegeId
            case "MAJOR": target = profile.majorId
            default: return nil
            }
            guard let target, target > 0 else { return nil }
            if let team {
                guard team.schoolId == space.school, team.allows(.publish,at:date),
                      team.scopeType == level, team.scopeId == target,
                      profile.maxRewardXp == 0, profile.maxRewardCoins == 0 else { return nil }
            }
            slot = Slot(space,team,level:level,target:target)
            self.team = team
            self.profile = profile
        }

        public func valid(at date: Date = Date()) -> Bool {
            team?.allows(.publish,at:date) ?? true
        }

        public func accepts(_ copy: ActivityDraft, at date: Date = Date()) -> Bool {
            guard valid(at:date), copy.slot == slot, copy.input.teamId == slot.teamId,
                  copy.input.coverUrl == nil, profile.allowedScopes.contains(copy.input.audienceScope),
                  (0...profile.maxRewardXp).contains(copy.input.rewardXp),
                  (0...profile.maxRewardCoins).contains(copy.input.rewardCoins) else { return false }
            // An empty scope selection is a valid work in progress. A revoked
            // scope must never silently become a school-wide publication.
            switch profile.level {
            case "ADMIN", "SCHOOL": return true
            case "COLLEGE":
                return copy.input.audienceScope != "SCHOOL" &&
                    (copy.input.audienceCollegeId == nil || copy.input.audienceCollegeId == profile.collegeId)
            case "MAJOR":
                return copy.input.audienceScope == "MAJOR" &&
                    (copy.input.audienceMajorId == nil || copy.input.audienceMajorId == profile.majorId)
            default: return false
            }
        }
    }

    /// Preserve the server's cache version without storing absolute URLs,
    /// credentials or references to another service.
    public struct Media: Codable, Sendable, Equatable {
        public let id: Int64
        public let path: String

        public init?(path: String, matching id: Int64? = nil) {
            guard path.utf8.count <= 200,
                  path.range(of:#"^/api/(v1/)?media/[1-9][0-9]{0,18}/content(\?v=[A-Za-z0-9_.-]{1,120})?\z"#,
                             options:.regularExpression) != nil,
                  let local = MediaURL.localID(String(path.prefix { $0 != "?" })),
                  id == nil || local == id else { return nil }
            self.id = local
            self.path = path
        }
    }

    public let slot: Slot
    public let input: CreateActivityInput
    public let limitCapacity: Bool
    public let capacityText: String
    public let jpeg: Data?
    public let media: Media?

    public init(permit: Permit, input original: CreateActivityInput, limitCapacity: Bool,
                capacityText: String, jpeg: Data?, media: Media?) {
        slot = permit.slot
        var input = original
        input.teamId = slot.teamId
        input.coverUrl = nil
        input.capacity = nil
        if slot.teamId != nil {
            input.organizerName = ""
            input.rewardXp = 0
            input.rewardCoins = 0
        }
        self.input = input
        self.limitCapacity = limitCapacity
        self.capacityText = capacityText
        self.jpeg = jpeg
        self.media = media
    }

    fileprivate var intact: Bool {
        guard ActivityCategory(rawValue:input.category) != nil,
              input.teamId == slot.teamId, input.coverUrl == nil, input.capacity == nil,
              input.startsAt.timeIntervalSinceReferenceDate.isFinite,
              input.endsAt.timeIntervalSinceReferenceDate.isFinite,
              input.signupDeadline.timeIntervalSinceReferenceDate.isFinite,
              slot.teamId == nil || (input.organizerName.isEmpty && input.rewardCoins == 0 && input.rewardXp == 0)
        else { return false }
        if let jpeg {
            guard jpeg.count <= 5 * 1024 * 1024, jpeg.starts(with:[0xff,0xd8,0xff]),
                  jpeg.suffix(2) == Data([0xff,0xd9]) else { return false }
        }
        if let media { return Media(path:media.path,matching:media.id) == media }
        return true
    }

    public struct Entry: Codable, Equatable, Sendable {
        public let version: UUID
        public let copy: ActivityDraft
    }
}

public extension APIClient {
    /// Resolve only slots that are actually present on this device (or the
    /// single editor being opened). An invalid team never falls back to a
    /// personal organizer, even when its former leader still has direct rights.
    func activityDraftPermits(space: PrivateNotebook.Space, candidates: Set<Int64>,
                              expectedRevision: UInt64) async throws -> [ActivityDraft.Permit] {
        guard space.owner > 0, space.school > 0,
              space == PrivateNotebook.Space(owner:space.owner,school:space.school),
              !candidates.isEmpty else { return [] }
        var targets: [StudentDuty?] = candidates.contains(0) ? [nil] : []
        if candidates.contains(where:{ $0 > 0 }) {
            let access: Capabilities = try await request(path:"users/me/capabilities",expectedRevision:expectedRevision)
            var seen = Set<Int64>()
            for duty in access.currentTeams where candidates.contains(duty.id) && duty.schoolId == space.school &&
                duty.allows(.publish) && seen.insert(duty.id).inserted {
                targets.append(duty)
            }
        }
        var permits: [ActivityDraft.Permit] = []
        for duty in targets {
            try Task.checkCancellation()
            let query = duty.map { [URLQueryItem(name:"teamId",value:String($0.id))] } ?? []
            do {
                let profile: ActivityOrganizerProfile = try await request(path:"activities/organizer-profile",
                                                                          query:query,expectedRevision:expectedRevision)
                if let permit = ActivityDraft.Permit(space:space,team:duty,profile:profile) { permits.append(permit) }
            } catch APIError.server(_,_,let status) where status == 403 || status == 404 { continue }
        }
        return permits.filter { $0.valid() }
    }
}

/// One atomic binary plist per publishing scope or team term. Serialization and the
/// multi-megabyte cover never block the UI thread. Every mutation compares the
/// file's current version with the version presented to this window.
public actor ActivityDraftStore {
    public static let shared = ActivityDraftStore()
    private let root: URL
    private let fs = FileManager.default
    private let fileLimit = 6 * 1024 * 1024

    init(folder: URL? = nil) {
        root = folder ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("UniPO-ActivityDrafts",isDirectory:true)
    }

    private func account(_ space: PrivateNotebook.Space) -> URL {
        root.appendingPathComponent(space.server,isDirectory:true)
            .appendingPathComponent(String(space.owner),isDirectory:true)
    }

    private func directory(_ space: PrivateNotebook.Space) -> URL {
        account(space).appendingPathComponent(String(space.school),isDirectory:true)
    }

    func file(_ slot: ActivityDraft.Slot) -> URL {
        let name = slot.teamId.map(String.init) ?? "0-\(slot.scopeType)-\(slot.scopeId)"
        return directory(slot.space).appendingPathComponent(name + ".plist")
    }

    /// Only filenames are enumerated before checking permissions. Personal
    /// scopes all return 0, so only the freshly authorized scope is opened.
    public func candidates(_ space: PrivateNotebook.Space) throws -> Set<Int64> {
        guard space.owner > 0, space.school > 0 else { return [] }
        let dir = directory(space)
        guard fs.fileExists(atPath:dir.path) else { return [] }
        return Set(try fs.contentsOfDirectory(atPath:dir.path).compactMap { name in
            if name.hasPrefix("0-"), name.hasSuffix(".plist") { return 0 }
            guard let id = Int64(name.dropLast(6)), id > 0, name == "\(id).plist" else { return nil }
            return id
        })
    }

    private func stored(_ slot: ActivityDraft.Slot) throws -> ActivityDraft.Entry? {
        let url = file(slot)
        guard fs.fileExists(atPath:url.path) else { return nil }
        let attrs = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true, let size = attrs.fileSize,
              size > 0, size <= fileLimit else { throw CocoaError(.fileReadCorruptFile) }
        let value = try PropertyListDecoder().decode(ActivityDraft.Entry.self,from:Data(contentsOf:url))
        guard value.copy.slot == slot, value.copy.intact else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }

    public func read(_ permit: ActivityDraft.Permit, expected: UUID? = nil) throws -> ActivityDraft.Entry? {
        guard permit.valid() else { throw CocoaError(.fileReadNoPermission) }
        let entry = try stored(permit.slot)
        if let entry, !permit.accepts(entry.copy) { throw CocoaError(.fileReadNoPermission) }
        if let expected, entry?.version != expected { throw CocoaError(.fileWriteFileExists) }
        return entry
    }

    public func save(_ copy: ActivityDraft, permit: ActivityDraft.Permit,
                     previous: UUID?) throws -> ActivityDraft.Entry {
        guard permit.accepts(copy) else { throw CocoaError(.fileWriteNoPermission) }
        guard copy.intact else { throw CocoaError(.fileWriteInvalidFileName) }
        let existing = try read(permit)
        guard existing?.version == previous else { throw CocoaError(.fileWriteFileExists) }
        if let existing, existing.copy == copy { return existing }
        let entry = ActivityDraft.Entry(version:UUID(),copy:copy)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(entry)
        guard data.count <= fileLimit else { throw CocoaError(.fileWriteOutOfSpace) }
        var dir = directory(permit.slot.space)
        try fs.createDirectory(at:dir,withIntermediateDirectories:true)
        try Task.checkCancellation()
        guard permit.valid() else { throw CocoaError(.fileWriteNoPermission) }
        #if os(iOS)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        try data.write(to:file(permit.slot),options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:file(permit.slot),options:.atomic)
        #endif
        return entry
    }

    public func discard(_ permit: ActivityDraft.Permit, version: UUID) throws {
        _ = try read(permit,expected:version)
        try fs.removeItem(at:file(permit.slot))
    }

    /// A successful server receipt is allowed to clean its own exact version
    /// even if the editor closed or its term expired while the request ran.
    @discardableResult public func published(_ permit: ActivityDraft.Permit, version: UUID) throws -> Bool {
        guard let current = try stored(permit.slot), current.version == version else { return false }
        try fs.removeItem(at:file(permit.slot))
        return true
    }

    public func erase(owner: Int64, server: URL = AppConfig.apiBaseURL) {
        guard owner > 0 else { return }
        let path = account(.init(owner:owner,server:server))
        if fs.fileExists(atPath:path.path) { try? fs.removeItem(at:path) }
    }
}

/// Autosave, backgrounding and an explicit save may all arrive together.
/// Serialize them per window. Another window must still pass the store's CAS.
@MainActor @Observable
public final class ActivityDraftSession {
    public let permit: ActivityDraft.Permit
    public private(set) var current: ActivityDraft.Entry?
    private let store: ActivityDraftStore
    @ObservationIgnored private var tail: Task<ActivityDraft.Entry?,Error>?
    @ObservationIgnored private var last = UUID()

    public init(permit: ActivityDraft.Permit, expected: UUID? = nil,
                store: ActivityDraftStore = .shared) async throws {
        self.permit = permit
        self.store = store
        current = try await store.read(permit,expected:expected)
    }

    @discardableResult public func commit(_ value: ActivityDraft?, whileValid: @escaping @MainActor () -> Bool)
        async throws -> ActivityDraft.Entry? {
        let previous = tail
        let id = UUID()
        last = id
        let work = Task<ActivityDraft.Entry?,Error> { @MainActor [self] in
            _ = await previous?.result
            guard whileValid(), permit.valid() else { throw CancellationError() }
            if let value {
                current = try await store.save(value,permit:permit,previous:current?.version)
            } else if let version = current?.version {
                try await store.discard(permit,version:version)
                current = nil
            }
            return current
        }
        tail = work
        defer { if last == id { tail = nil } }
        return try await work.value
    }
}
