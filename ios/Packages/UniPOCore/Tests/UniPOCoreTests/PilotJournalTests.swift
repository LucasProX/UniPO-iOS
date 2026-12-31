import Foundation
import XCTest
@testable import UniPOCore

@MainActor
final class PilotJournalTests: XCTestCase {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var owner: Int64? = 21
    private var clock = Date(timeIntervalSince1970: 1_793_502_000.125)

    private func store(_ api: String = "https://synthetic.invalid/api/v1") -> PilotJournal {
        PilotJournal(folder: folder, environment: api, currentOwner: { self.owner }, now: { self.clock })
    }

    private func consent(_ journal: PilotJournal, for id: Int64 = 21, days: Int = 30) throws {
        try journal.start(owner: id, person: "u_demo01", batch: .A, channel: .wall,
                          consent: true, days: days)
    }

    func testDisabledByDefaultAndRejectsInvalidInputsBeforeCreatingFiles() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = store()
        XCTAssertNil(try journal.session(owner: 21))
        XCTAssertFalse(journal.record(.coreOpen, owner: nil))
        XCTAssertFalse(journal.record(.coreOpen, owner: 21))
        XCTAssertThrowsError(try journal.start(owner: 21, person: "u_demo01", batch: .B, channel: .other,
                                               consent: false, days: 1))
        XCTAssertThrowsError(try consent(journal, days: 0))
        XCTAssertThrowsError(try consent(journal, days: 31))
        for invalid in ["", "u_ab", "u_abc\n", "m_abc", "姓名", "u_name.csv", "u_abcdefghij1234567",
                        "u_Ａbc", "u_=1+2", "u_abc,xx", "u_" + String(repeating: "a", count: 25)] {
            XCTAssertThrowsError(try journal.start(owner: 21, person: invalid, batch: .B, channel: .other,
                                                   consent: true, days: 1))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(PilotJournal.validPerson("u_" + String(repeating: "a", count: 24)))
        XCTAssertTrue(PilotJournal.validSubject("m_abc"))
    }

    func testIdentityIsolationAndScopedWithdrawal() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = store(), second = store("https://other.invalid/api/v1")
        try consent(first)
        XCTAssertTrue(first.record(.coreOpen, owner: 21))
        XCTAssertNil(try second.session(owner: 21))
        try consent(second)
        XCTAssertFalse(first.record(.backgroundReady, owner: 22))
        owner = 22
        XCTAssertNil(try first.session(owner: 22))
        XCTAssertThrowsError(try first.preview(owner: 21))
        XCTAssertThrowsError(try first.withdraw(owner: 21))
        XCTAssertFalse(first.record(.coreOpen, owner: 21))
        try consent(first, for: 22)
        try first.withdraw(owner: 22)
        XCTAssertNil(try first.session(owner: 22))
        owner = nil
        XCTAssertFalse(first.record(.coreOpen, owner: 21))
        owner = 21
        XCTAssertEqual(try first.session(owner: 21)?.count, 1)
        XCTAssertEqual(try second.session(owner: 21)?.count, 0)
        try first.withdraw(owner: 21)
        XCTAssertFalse(first.record(.coreOpen, owner: 21))
        XCTAssertThrowsError(try first.preview(owner: 21))
        XCTAssertNotNil(try second.session(owner: 21))
    }

    func testPreviewUsesPilotHeaderStableEventsAndNoRegistrationOrIdentityMetadata() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = store()
        try consent(journal)
        XCTAssertThrowsError(try consent(journal))
        let header = "event_id,person,time,action,subject,origin,batch,channel\r\n"
        XCTAssertEqual(try journal.preview(owner: 21), header)
        XCTAssertTrue(journal.record(.backgroundReady, owner: 21))
        XCTAssertTrue(journal.record(.coreOpen, owner: 21, origin: .reminder))
        XCTAssertThrowsError(try journal.observe(.open, subject: "12345", origin: .active, owner: 21))
        XCTAssertThrowsError(try journal.observe(.open, subject: "m_a,b", origin: .active, owner: 21))
        for action in PilotTaskAction.allCases {
            try journal.observe(action, subject: "m_first", origin: .staff, owner: 21)
        }
        let csv = try journal.preview(owner: 21)
        XCTAssertEqual(csv, try store().preview(owner: 21))
        XCTAssertTrue(csv.hasPrefix(header))
        let data = csv.components(separatedBy: "\r\n").dropFirst().dropLast()
        XCTAssertEqual(data.count, 6)
        let expected = ["background_ready,,active,,", "core_open,,reminder,,", "task_open,m_first,staff,,",
                        "source_open,m_first,staff,,", "task_done,m_first,staff,,", "task_undo,m_first,staff,,"]
        var ids = [String]()
        for (row, tail) in zip(data, expected) {
            let fields = row.components(separatedBy: ",")
            XCTAssertEqual(fields.count, 8)
            let event = try XCTUnwrap(fields.first)
            XCTAssertNotNil(event.range(of: "^e_[0-9]{4}[a-z]{18}$", options: .regularExpression))
            XCTAssertEqual(row, "\(event),u_demo01,2026-11-01T11:00:00.125+08:00,\(tail)")
            ids.append(event)
        }
        XCTAssertEqual(ids.sorted(), ids)
        XCTAssertEqual(Set(ids).count, 6)
    }

    func testExpiryIsExclusiveAndDoesNotSlideOnUse() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = store()
        try consent(journal)
        clock.addTimeInterval(30 * 86_400 - 1)
        XCTAssertTrue(journal.record(.coreOpen, owner: 21))
        clock.addTimeInterval(1)
        XCTAssertThrowsError(try journal.preview(owner: 21))
        XCTAssertFalse(journal.record(.coreOpen, owner: 21))
        XCTAssertNil(try journal.session(owner: 21))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testPurgeWhileLoggedOutKeepsOtherLiveRecords() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = store()
        try consent(journal, days: 1)
        owner = 22
        try consent(journal, for: 22, days: 2)
        owner = nil
        clock.addTimeInterval(86_400)
        journal.purgeExpired()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
        owner = 22
        XCTAssertNotNil(try journal.session(owner: 22))
    }

    func testUnreadableDataCannotBeOverwrittenOrExportedButCanBeRemoved() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = store()
        try consent(journal)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: nil).first { $0.pathExtension == "json" })
        let bad = Data("invalid".utf8)
        try bad.write(to: file)
        XCTAssertThrowsError(try journal.preview(owner: 21))
        XCTAssertThrowsError(try consent(journal))
        XCTAssertFalse(journal.record(.noMatch, owner: 21))
        XCTAssertEqual(try Data(contentsOf: file), bad)
        try journal.withdraw(owner: 21)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testStoredFieldsAreRecheckedBeforeRenderingCSV() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let journal = store()
        try consent(journal)
        try journal.observe(.open, subject: "m_first", origin: .active, owner: 21)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: nil).first { $0.pathExtension == "json" })
        let raw = try String(contentsOf: file, encoding: .utf8)
        for (value, invalid) in [("m_first", "m_code,extra"), ("u_demo01", "name"),
                                 ("task_open", "confirmed"), ("task_open", "register")] {
            let altered = raw.replacingOccurrences(of: value, with: invalid)
            XCTAssertNotEqual(raw, altered)
            try Data(altered.utf8).write(to: file)
            XCTAssertThrowsError(try journal.preview(owner: 21))
        }
    }
}
