import CryptoKit
import Foundation

public enum PilotBatch: String, Codable, CaseIterable { case A, B }
public enum PilotChannel: String, Codable, CaseIterable {
    case organic, wall, `class`, club, activity, sponsor, media, other
}
public enum PilotOrigin: String, Codable, CaseIterable { case active, reminder, staff, required }

/// The automatic API intentionally has no arbitrary name, subject, attributes or timestamps.
public enum PilotAction: String {
    case coreOpen = "core_open"
    case backgroundReady = "background_ready"
    case noMatch = "no_match"
}

public enum PilotTaskAction: String, CaseIterable {
    case open = "task_open"
    case source = "source_open"
    case done = "task_done"
    case undo = "task_undo"
}

public enum PilotIssue: Error {
    case invalid, inaccessible, inactive, alreadyActive, full
}

public struct PilotSession: Codable {
    public let person: String
    public let batch: PilotBatch
    public let channel: PilotChannel
    public let startedAt: Date
    public let days: Int
    public var expiresAt: Date { startedAt.addingTimeInterval(TimeInterval(days) * 86_400) }
    public var count: Int { events.count }

    fileprivate let scope: String
    fileprivate var events = [Event]()

    fileprivate struct Event: Codable {
        let id: String
        let time: Date
        let action: String
        let subject: String
        let origin: PilotOrigin
    }
}

/// Small on-device research log. No upload, background service, guest record or pre-consent buffer.
@MainActor
public final class PilotJournal {
    public static let shared = PilotJournal(
        folder: URL.applicationSupportDirectory.appending(path: "UniPO-Pilot"),
        environment: AppConfig.apiBaseURL.absoluteString,
        currentOwner: { AuthStore.shared.isSessionRecoveryPending ? nil : AuthStore.shared.profile?.id }
    )

    private let folder: URL
    private let environment: String
    private let currentOwner: @MainActor () -> Int64?
    private let now: () -> Date
    private var awaitingRemoval = Set<URL>()
    private let limit = 1_000

    init(folder: URL, environment: String, currentOwner: @escaping @MainActor () -> Int64?,
         now: @escaping () -> Date = Date.init) {
        self.folder = folder
        self.environment = environment
        self.currentOwner = currentOwner
        self.now = now
    }

    public static func validPerson(_ code: String) -> Bool { valid(code, prefix: "u_") }
    public static func validSubject(_ code: String) -> Bool { valid(code, prefix: "m_") }

    private static func valid(_ code: String, prefix: String) -> Bool {
        guard code.hasPrefix(prefix), (5...26).contains(code.utf8.count) else { return false }
        var digits = 0
        for byte in code.utf8.dropFirst(2) {
            if (48...57).contains(byte) {
                digits += 1
                if digits == 7 { return false }
            } else if (97...122).contains(byte) { digits = 0 }
            else { return false }
        }
        return true
    }

    public func start(owner: Int64, person: String, batch: PilotBatch, channel: PilotChannel,
                      consent: Bool, days: Int) throws {
        guard consent, Self.validPerson(person), (1...30).contains(days) else { throw PilotIssue.invalid }
        guard try session(owner: owner) == nil else { throw PilotIssue.alreadyActive }
        let scope = try scopeFor(owner)
        try save(PilotSession(person: person, batch: batch, channel: channel,
                              startedAt: now(), days: days, scope: scope))
    }

    public func session(owner: Int64) throws -> PilotSession? {
        let scope = try scopeFor(owner)
        let file = location(scope)
        if awaitingRemoval.contains(file) { try remove(file); return nil }
        let entry: PilotSession
        do { entry = try JSONDecoder().decode(PilotSession.self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        catch { throw PilotIssue.inaccessible }

        let date = now()
        guard entry.scope == scope, (1...30).contains(entry.days), entry.startedAt <= date,
              Self.validPerson(entry.person), entry.count <= limit else { throw PilotIssue.inaccessible }
        if date >= entry.expiresAt { try remove(file); return nil }
        // Revalidate disk values before building unquoted CSV, even if decoding succeeded.
        guard entry.events.allSatisfy({ event in
            Self.valid(event.id, prefix: "e_") && event.time >= entry.startedAt && event.time <= date
                && ((PilotAction(rawValue: event.action) != nil && event.subject.isEmpty)
                    || (PilotTaskAction(rawValue: event.action) != nil && Self.validSubject(event.subject)))
        }) else { throw PilotIssue.inaccessible }
        return entry
    }

    /// Silent opt-out for callers on the normal product path. Never impair core product use.
    @discardableResult
    public func record(_ action: PilotAction, owner: Int64?, origin: PilotOrigin = .active) -> Bool {
        guard let owner else { return false }
        do { try append(action.rawValue, subject: "", origin: origin, owner: owner); return true }
        catch { return false }
    }

    /// A participant's concurrent self-report during an accompanied walkthrough.
    public func observe(_ action: PilotTaskAction, subject: String, origin: PilotOrigin, owner: Int64) throws {
        guard Self.validSubject(subject) else { throw PilotIssue.invalid }
        try append(action.rawValue, subject: subject, origin: origin, owner: owner)
    }

    public func preview(owner: Int64) throws -> String {
        guard let entry = try session(owner: owner) else { throw PilotIssue.inactive }
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        format.timeZone = TimeZone(secondsFromGMT: 8 * 3_600)
        var csv = "event_id,person,time,action,subject,origin,batch,channel\r\n"
        for event in entry.events {
            // scripts/pilot.py permits batch and channel only on invitations and registrations.
            csv += [event.id, entry.person, format.string(from: event.time), event.action,
                    event.subject, event.origin.rawValue, "", ""].joined(separator: ",") + "\r\n"
        }
        return csv
    }

    public func withdraw(owner: Int64) throws {
        try remove(location(scopeFor(owner)))
    }

    /// Safe at app start and foreground entry, regardless of which account is currently signed in.
    public func purgeExpired() {
        struct Header: Decodable { let startedAt: Date; let days: Int; let scope: String }
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return }
        for file in files where file.pathExtension == "json" {
            guard let type = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  type.isRegularFile == true, type.isSymbolicLink != true else { continue }
            if awaitingRemoval.contains(file) { try? remove(file); continue }
            guard let data = try? Data(contentsOf: file),
                  let header = try? JSONDecoder().decode(Header.self, from: data),
                  header.scope.count == 64, header.scope.allSatisfy({ $0.isHexDigit }),
                  file.lastPathComponent == header.scope + ".json" else { continue }
            if !(1...30).contains(header.days)
                || now() >= header.startedAt.addingTimeInterval(Double(header.days) * 86_400) {
                try? remove(file)
            }
        }
    }

    private func scopeFor(_ owner: Int64) throws -> String {
        guard owner > 0, currentOwner() == owner else { throw PilotIssue.inactive }
        let bytes = Data("\(environment)\n\(owner)".utf8)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private func location(_ scope: String) -> URL { folder.appending(path: scope + ".json") }

    private func append(_ action: String, subject: String, origin: PilotOrigin, owner: Int64) throws {
        guard var entry = try session(owner: owner) else { throw PilotIssue.inactive }
        guard entry.count < limit else { throw PilotIssue.full }
        let time = now()
        guard time < entry.expiresAt else { try withdraw(owner: owner); throw PilotIssue.inactive }
        // Stable ordering if two events have the same millisecond. Random suffix is independent of identity.
        let suffix = String((0..<18).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
        let id = "e_" + String(format: "%04d", entry.count) + suffix
        entry.events.append(.init(id: id, time: time, action: action, subject: subject, origin: origin))
        try save(entry)
    }

    private func save(_ entry: PilotSession) throws {
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try directory.setResourceValues(resources)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        try JSONEncoder().encode(entry).write(to: location(entry.scope), options: options)
    }

    private func remove(_ file: URL) throws {
        awaitingRemoval.insert(file)
        do { try FileManager.default.removeItem(at: file) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { /* already removed */ }
        catch { throw PilotIssue.inaccessible }
        awaitingRemoval.remove(file)
    }
}
