import XCTest
@testable import UniPOCore

@MainActor
final class ActivityTests: XCTestCase {
    private func activity(_ id: Int64, status: String = "NONE") -> [String: Any] {
        ["id": id, "title": "讲座 \(id)", "category": "LECTURE", "description": "介绍", "location": "图书馆",
         "startsAt": "2026-11-02T14:00:00+08:00", "endsAt": "2026-11-02T16:00:00+08:00",
         "signupDeadline": "2026-11-01T12:00:00+08:00", "organizerName": "计算机学院",
         "audienceScope": "SCHOOL", "audienceLabel": "全校", "capacity": 2, "registeredCount": 2,
         "waitlistCount": 1, "waitlistEnabled": true, "rewardXp": 30, "rewardCoins": 20, "phase": "OPEN",
         "myStatus": status, "eligible": true, "recentAttendees": [], "checkedIn": false,
         "checkinOpen": false, "canManage": false, "requireApproval": false, "checkinRevoked": false]
    }

    private func page(_ ids: [Int64], cursor: String? = nil) throws -> ActivityPage {
        var value: [String: Any] = ["items": ids.map { activity($0) }, "hasMore": cursor != nil, "limit": 20]
        if let cursor { value["nextCursor"] = cursor }
        return try JSONDecoder().decode(ActivityPage.self, from: JSONSerialization.data(withJSONObject: value))
    }

    func testDecodesServerViewAndDerivesLabels() throws {
        let view = try JSONDecoder().decode(ActivityView.self,
                                            from: JSONSerialization.data(withJSONObject: activity(1, status: "WAITLISTED")))
        XCTAssertTrue(view.isFull)
        XCTAssertTrue(view.isWaitlisted)
        XCTAssertEqual(view.categoryLabel, "讲座")
        XCTAssertEqual(view.phaseLabel, "报名中")
        XCTAssertEqual(ActivityTime.range(view.startsAt, view.endsAt), "11月2日 周一 14:00–16:00")
    }

    func testActivityLinksKeepSeparateCursorsAndOrderWhenPagesArriveLate() throws {
        var catalog = ActivityLinkCatalog()
        try catalog.apply(page([1, 2, 4], cursor:"next"), for:.school)
        try catalog.apply(page([2, 3]), for:.registered)
        try catalog.apply(page([1], cursor:"next"), for:.attended)
        XCTAssertEqual(catalog.sections.map(\.id), [.attended, .registered, .school])
        XCTAssertEqual(catalog.sections.map { $0.items.map(\.id) }, [[1], [2,3], [4]])
        try catalog.apply(page([2,5,5]), for:.attended, after:"next")
        XCTAssertEqual(catalog.sections.map { $0.items.map(\.id) }, [[1,2,5], [3], [4]])
        XCTAssertEqual(catalog.cursor(.school), "next")
        XCTAssertNil(catalog.cursor(.attended))
        XCTAssertThrowsError(try catalog.apply(page([9]), for:.attended, after:"next"))
    }

    func testActivityLinkEmptyPagesCanContinueButRepeatedCursorCannotAdvance() throws {
        var catalog = ActivityLinkCatalog()
        var cancelled = activity(5)
        cancelled["phase"] = "CANCELLED"
        let response: [String: Any] = ["items": [cancelled, activity(0)], "nextCursor":"A", "hasMore":true, "limit":20]
        let cancelledPage = try JSONDecoder().decode(ActivityPage.self, from: JSONSerialization.data(withJSONObject:response))
        try catalog.apply(cancelledPage, for:.school)
        XCTAssertEqual(catalog.sections.count, 1)
        XCTAssertTrue(catalog.sections[0].items.isEmpty)
        XCTAssertThrowsError(try catalog.apply(page([2],cursor:"A"), for:.school, after:"A"))
        XCTAssertNil(catalog.sections.first?.items.first)
        XCTAssertThrowsError(try catalog.apply(page([3],cursor:" "), for:.school, after:"A"))
        try catalog.apply(page([7]), for:.school, after:"A")
        XCTAssertEqual(catalog.sections.first?.items.first?.id, 7)
        XCTAssertNil(catalog.cursor(.school))
    }

    func testCreateBodyUsesShanghaiOffsetsAndOmitsEmptyOptionals() {
        var input = CreateActivityInput(now: Date(timeIntervalSince1970: 1_793_000_000))
        input.title = " 讲座 "
        input.notice = "  "
        let body = input.body
        XCTAssertEqual(body["title"] as? String, "讲座")
        XCTAssertNil(body["version"])
        XCTAssertNil(body["notice"])
        XCTAssertNil(body["capacity"])
        XCTAssertTrue((body["startsAt"] as? String)?.hasSuffix("+08:00") == true)
    }

    func testListStoreDropsStaleTabResponsesAndDeduplicates() async throws {
        var pending: [(String, CheckedContinuation<ActivityPage, Error>)] = []
        let store = ActivityListStore { tab, _ in
            try await withCheckedThrowingContinuation { pending.append((tab, $0)) }
        }
        let first = Task { await store.refresh() }
        for _ in 0..<1000 where pending.count < 1 { await Task.yield() }
        let second = Task { await store.refresh(tab: "week") }
        for _ in 0..<1000 where pending.count < 2 { await Task.yield() }
        pending[1].1.resume(returning: try page([3, 3, 4], cursor: "next"))
        await second.value
        pending[0].1.resume(returning: try page([1]))
        await first.value
        XCTAssertEqual(store.tab, "week")
        XCTAssertEqual(store.items.map(\.id), [3, 4])
        XCTAssertTrue(store.hasMore)
    }

    func testSearchCountsScalarsAndOmitsUnsupportedCategories() {
        let full = String(repeating:"🦢",count:80)
        let filter = ActivityFilters(" \n\(full)　",category:.lecture)
        XCTAssertNil(filter.problem)
        XCTAssertEqual(filter.text,full)
        XCTAssertNotNil(ActivityFilters(full + "a").problem)
        XCTAssertNotNil(ActivityFilters(String(repeating:"e\u{301}",count:41)).problem)
        XCTAssertNil(ActivityFilters("👩🏻‍🎓").problem)
        XCTAssertNotNil(ActivityFilters("图\n书").problem)
        XCTAssertFalse(ActivityFilters("   ").isFiltering)
        XCTAssertFalse(String(reflecting:filter).contains("🦢"))
        for tab in ["upcoming","history","organized"] {
            XCTAssertEqual(filter.scoped(to:tab), ActivityFilters(full))
        }
        XCTAssertEqual(filter.scoped(to:"week"),filter)
    }

    func testListRefreshCannotUndoRegistrationAtUnchangedVersion() async throws {
        let initial = try view(1,patch:["version":3])
        let receipt = try view(1,patch:["version":3,"myStatus":"REGISTERED"])
        let page = ActivityPage(items:[initial],nextCursor:"next",hasMore:true,limit:20)
        var pending: CheckedContinuation<ActivityPage, Error>?
        var first = true
        let store = ActivityListStore { _,_ in
            if first { first = false; return page }
            return try await withCheckedThrowingContinuation { pending = $0 }
        }
        await store.refresh()
        let task = Task { await store.refresh() }
        for _ in 0..<1000 where pending == nil { await Task.yield() }
        let reply = try XCTUnwrap(pending)
        store.replace(receipt)
        XCTAssertFalse(store.isLoading)
        reply.resume(returning:page)
        await task.value
        XCTAssertEqual(store.items,[receipt])
        XCTAssertTrue(store.hasMore)
    }

    func testActivitySelectionRevokesLatePageBeforeNextDebounceAndReplaysDepth() async throws {
        let first = try page([1],cursor:"old")
        let fresh = try page([3],cursor:"fresh")
        let tail = try page([4])
        let old = ActivityFilters("机房",category:.lecture), next = ActivityFilters("操场",category:.sports)
        var delayed: CheckedContinuation<ActivityPage,Error>?
        var calls = [String]()
        let store = ActivityListStore(fetch:{ tab, cursor, filters in
            calls.append("\(tab)-\(filters.text)-\(cursor ?? "first")")
            if filters == old {
                guard cursor != nil else { return first }
                return try await withCheckedThrowingContinuation { delayed = $0 }
            }
            XCTAssertEqual(filters,next)
            return cursor == nil ? fresh : tail
        })
        await store.refresh(filters:old)
        let task = Task { await store.loadMore() }
        for _ in 0..<1000 where delayed == nil { await Task.yield() }
        let held = try XCTUnwrap(delayed)
        store.select(tab:"week",filters:next)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(store.hasMore)
        held.resume(returning:tail)
        await task.value
        XCTAssertTrue(store.items.isEmpty)
        await store.refresh()
        await store.loadMore()
        await store.refresh(restoring:true)
        XCTAssertEqual(store.items.map(\.id),[3,4])
        XCTAssertEqual(calls,["recommend-机房-first","recommend-机房-old","week-操场-first",
                               "week-操场-fresh","week-操场-first","week-操场-fresh"])
        await store.refresh(filters:ActivityFilters(String(repeating:"a",count:81)))
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertEqual(calls.count,6)
        store.clear()
        XCTAssertFalse(store.filters.isFiltering)
    }

    func testActivitySearchFollowsEmptyPageAndStopsBeforeRepeatingCursor() async throws {
        let empty = try page([],cursor:"next"), repeated = try page([7],cursor:"next")
        let store = ActivityListStore(fetch:{ _, cursor, _ in cursor == nil ? empty : repeated })
        await store.refresh(filters:ActivityFilters("活动"))
        XCTAssertTrue(store.hasMore)
        await store.loadMore()
        XCTAssertFalse(store.hasMore)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNotNil(store.errorMessage)
    }

    func testUnavailableRosterProfileIsRedactedAndRevokesOpenActions() throws {
        let old = try roster([1],next:"second")
        let target = try XCTUnwrap(old.items.first)
        XCTAssertTrue(target.profileAvailable)
        var row = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(target)) as? [String:Any])
        row["profileAvailable"] = false
        row["nickname"] = "敏感姓名"
        row["avatarUrl"] = "敏感图片"
        row["revokeReason"] = "敏感原因"
        row["major"] = "敏感专业"
        let unavailable = try JSONDecoder().decode(ActivityRosterEntry.self,from:JSONSerialization.data(withJSONObject:row))
        XCTAssertFalse(unavailable.profileAvailable)
        XCTAssertEqual(unavailable.nickname,"资料暂不可用")
        XCTAssertTrue(unavailable.uid.isEmpty)
        XCTAssertNil(unavailable.eligibilityVersion)
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(unavailable),as:UTF8.self).contains("敏感"))
        let minimal = Data(#"{"registrationId":1,"status":"PENDING","profileAvailable":false,"nickname":null,"uid":null}"#.utf8)
        let masked = try JSONDecoder().decode(ActivityRosterEntry.self,from:minimal)
        XCTAssertEqual(masked.statusLabel,"资料暂不可用")
        var latest = try roster([1]), keeper = ActivityRosterWindow()
        latest.canManage = true
        XCTAssertFalse(latest.canDisqualify(unavailable))
        XCTAssertFalse(latest.canReview(masked))
        XCTAssertFalse(latest.canRevokeCheckin(unavailable))
        var copy = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(try roster([1]))) as? [String:Any])
        copy["items"] = [row]
        try keeper.append(old)
        XCTAssertTrue(keeper.containsCurrent(target))
        try keeper.append(JSONDecoder().decode(ActivityRosterPage.self,from:JSONSerialization.data(withJSONObject:copy)))
        XCTAssertFalse(keeper.containsCurrent(target))
        XCTAssertFalse(keeper.containsCurrent(unavailable))
        XCTAssertEqual(keeper.entries.first?.nickname,"资料暂不可用")
    }

    func testFullEventAcceptsPendingBeforeDeadlineAndLimitsCheckinOnlyRole() throws {
        var json = activity(10)
        func make() throws -> ActivityView {
            try JSONDecoder().decode(ActivityView.self, from: JSONSerialization.data(withJSONObject: json))
        }
        json["waitlistEnabled"] = false
        XCTAssertFalse(try make().acceptsApplications)
        json["requireApproval"] = true
        json["teamId"] = 20
        json["teamPowers"] = ["CHECKIN"]
        let value = try make()
        XCTAssertTrue(value.acceptsApplications)
        XCTAssertTrue(value.canDisplayCheckin)
        XCTAssertFalse(value.canEdit)
        XCTAssertFalse(value.canCancel)
        XCTAssertFalse(value.allows(.roster))
        let deadline = try XCTUnwrap(ActivityTime.parse(value.signupDeadline))
        XCTAssertEqual(value.refreshInterval(now: deadline.addingTimeInterval(-4)), 4.5, accuracy: 0.01)
        let opens = try XCTUnwrap(ActivityTime.parse(value.startsAt)).addingTimeInterval(-1800)
        XCTAssertEqual(value.refreshInterval(now: opens.addingTimeInterval(-3)), 3.5, accuracy: 0.01)
        json["phase"] = "CLOSED"
        XCTAssertFalse(try make().acceptsApplications)
        json["phase"] = "ENDED"
        XCTAssertFalse(try make().canDisplayCheckin)
    }

    private func roster(_ ids: [Int], next: String? = nil, version: Int = 1,
                        powers: [String] = ["ROSTER","DISQUALIFY"], checked: Bool = false,
                        revoked: Bool = false) throws -> ActivityRosterPage {
        let items = ids.map { id -> [String:Any] in
            var row: [String:Any] = ["registrationId":id, "uid":"Q\(id)", "nickname":"同学",
                "status":"REGISTERED", "rewardXpGranted":0, "rewardCoinsGranted":0, "mine":false,
                "eligibilityVersion":version, "revocable":checked && !revoked]
            if checked { row["checkedInAt"] = "2026-11-02T14:00:00+08:00" }
            if revoked { row["checkinRevokedAt"] = "2026-11-02T14:01:00+08:00" }
            return row
        }
        var json: [String:Any] = ["items":items, "hasMore":next != nil, "registeredCount":4,
            "waitlistCount":0, "pendingCount":0, "checkedInCount":0, "teamPowers":powers,
            "canManage":false, "beforeStart":true]
        if let next { json["nextCursor"] = next }
        return try JSONDecoder().decode(ActivityRosterPage.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testRosterRejectsCrossRolePagesAndStaleSelection() throws {
        var window = ActivityRosterWindow()
        try window.append(roster([1, 2], next:"a"))
        let selected = try XCTUnwrap(window.entries.last)
        XCTAssertTrue(window.containsCurrent(selected))
        XCTAssertThrowsError(try window.append(roster([3], next:"a")))
        XCTAssertThrowsError(try window.append(roster([3], powers:["ROSTER"])))
        XCTAssertThrowsError(try window.append(roster([3], powers:["CHECKIN"])))
        XCTAssertEqual(window.depth, 1)
        try window.append(roster([2, 3], version:2, powers:["DISQUALIFY", "ROSTER"]))
        XCTAssertEqual(window.depth, 2)
        XCTAssertEqual(window.entries.map(\.id), [1,2,3])
        XCTAssertFalse(window.containsCurrent(selected))
        XCTAssertEqual(window.entries[1].eligibilityVersion, 2)
        XCTAssertThrowsError(try window.append(roster([4])))
    }

    func testReadOnlyCheckinAndRevokedLabelsTakePriority() throws {
        let page = try roster([1], powers:["ROSTER"], checked:true)
        let checked = try XCTUnwrap(page.items.first)
        XCTAssertEqual(checked.statusLabel, "已签到")
        XCTAssertFalse(page.canRevokeCheckin(checked))
        XCTAssertFalse(page.canDisqualify(checked))
        XCTAssertFalse(page.canReview(checked))
        XCTAssertEqual(try roster([1], checked:true, revoked:true).items.first?.statusLabel, "签到已撤销")
        XCTAssertEqual(try roster([1]).items.first?.statusLabel, "未签到")
    }

    func testListDoesNotReusePreviousCursorAfterFailureOrPermissionLoss() async throws {
        let first = try page([1], cursor:"next")
        var requests = 0
        let store = ActivityListStore { _, cursor in
            requests += 1
            if requests == 1 || requests == 3 { return first }
            if cursor != nil { throw APIError.server(code:"FORBIDDEN", message:"没有查看权限", status:403) }
            throw URLError(.timedOut)
        }
        await store.refresh()
        await store.refresh(tab:"organized")
        XCTAssertFalse(store.hasMore)
        XCTAssertTrue(store.items.isEmpty)
        await store.loadMore()
        XCTAssertEqual(requests, 2)
        await store.refresh()
        XCTAssertTrue(store.hasMore)
        await store.loadMore()
        XCTAssertFalse(store.hasMore)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.isLoadingMore)
    }

    func testClearedListIgnoresInFlightPage() async throws {
        let first = try page([1], cursor:"next")
        var pending: CheckedContinuation<ActivityPage, Error>?
        let store = ActivityListStore { _, cursor in
            guard cursor != nil else { return first }
            return try await withCheckedThrowingContinuation { pending = $0 }
        }
        await store.refresh()
        let more = Task { await store.loadMore() }
        for _ in 0..<1000 where pending == nil { await Task.yield() }
        let ref = try XCTUnwrap(pending)
        store.clear()
        ref.resume(returning: try page([2], cursor:"another"))
        await more.value
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(store.hasMore)
        XCTAssertFalse(store.isLoadingMore)
    }

    func testCheckinLinkAcceptsOnlyWellFormedUniPOLinks() {
        let token = String(repeating: "a", count: 21) + "_"
        XCTAssertEqual(CheckinLink(string: "unipo://checkin?activity=12&token=\(token)")?.activityID, 12)
        XCTAssertNil(CheckinLink(string: "https://checkin?activity=12&token=\(token)"))
        XCTAssertNil(CheckinLink(string: "unipo://checkin?activity=0&token=\(token)"))
        XCTAssertNil(CheckinLink(string: "unipo://checkin?activity=12&token=short"))
        XCTAssertNil(CheckinLink(string: "unipo://checkin?activity=12&token=\(String(repeating: "a", count: 21))%2F"))
    }

    func testOrganizerDisplayNeverExtendsAWindowOrKeepsThePreviousCode() throws {
        let token = String(repeating: "a", count: 22)
        func sample(_ open: Bool = true, code: String = "0123") -> ActivityOrganizerCheckin {
            ActivityOrganizerCheckin(qrPayload: "unipo://checkin?activity=17&token=\(token)", code: code,
                refreshAfterSeconds: 30, windowOpen: open, windowOpensAt: "2026-10-30T13:00:00+08:00",
                windowClosesAt: "2026-10-30T14:00:00+08:00", checkedInCount: 3, registeredCount: 8)
        }
        let end = try XCTUnwrap(BulletinDraft.parse("2026-10-30T06:00:00Z"))
        let inside = end.addingTimeInterval(-60)
        XCTAssertEqual(sample().visibleSeconds(for:17, now:inside, requestDuration:3),27)
        XCTAssertEqual(sample().visibleSeconds(for:17, now:end.addingTimeInterval(-2), requestDuration:3),2)
        XCTAssertEqual(sample().visibleSeconds(for:17, now:end, requestDuration:0),0)
        XCTAssertEqual(sample().visibleSeconds(for:17, now:inside, requestDuration:30),0)
        XCTAssertEqual(sample().visibleSeconds(for:18, now:inside, requestDuration:0),0)
        XCTAssertEqual(sample(false).visibleSeconds(for:17, now:inside, requestDuration:0),0)
        XCTAssertEqual(sample(code:"１２３４").visibleSeconds(for:17, now:inside, requestDuration:0),0)
    }

    func testUpdateInputClearsCapacityExplicitly() throws {
        let view = try JSONDecoder().decode(ActivityView.self, from: JSONSerialization.data(withJSONObject: activity(1)))
        var input = UpdateActivityInput(activity: view)
        XCTAssertEqual(input.capacity, 2)
        input.capacity = nil
        XCTAssertEqual(input.body["clearCapacity"] as? Bool, true)
        XCTAssertNil(input.body["capacity"])
        XCTAssertTrue((input.body["startsAt"] as? String)?.hasPrefix("2026-11-02T14:00:00") == true)
    }

    private func view(_ id: Int64, patch: [String: Any] = [:]) throws -> ActivityView {
        let json = activity(id).merging(patch) { _, fresh in fresh }
        return try JSONDecoder().decode(ActivityView.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testOnlyConfirmedActivityBeforeStartGetsAnOptionalLocalAlert() throws {
        let confirmed = try view(9,patch:["myStatus":"REGISTERED","version":5])
        let start = try XCTUnwrap(ActivityTime.parse(confirmed.startsAt))
        let now = start.addingTimeInterval(-600)
        let opened = try XCTUnwrap(CampusAppointment.event(confirmed,at:now)?.reminder)
        XCTAssertEqual(opened.version,5)
        XCTAssertEqual(opened.date,start)
        XCTAssertEqual(opened.link,.activity(9))
        XCTAssertFalse(AgendaTiming.valid(at:opened.date,lead:10,now:now))
        XCTAssertTrue(AgendaTiming.valid(at:opened.date,lead:5,now:now))
        XCTAssertNil(CampusAppointment.event(confirmed,at:start)?.reminder)
        XCTAssertNil(CampusAppointment.event(try view(9,patch:["myStatus":"REGISTERED","phase":"ONGOING"]),at:now)?.reminder)
        XCTAssertNil(CampusAppointment.event(try view(9,patch:["myStatus":"REGISTERED","checkedIn":true]),at:now)?.reminder)
        XCTAssertNotNil(CampusAppointment.event(try view(9,patch:["myStatus":"REGISTERED","phase":"CLOSED"]),at:now)?.reminder)
        for status in ["WAITLISTED","PENDING","DISQUALIFIED","REJECTED","NONE","CANCELLED"] {
            XCTAssertNil(CampusAppointment.event(try view(9,patch:["myStatus":status]),at:now))
        }
        for phase in ["CANCELLED","ENDED","UNKNOWN"] {
            XCTAssertNil(CampusAppointment.event(try view(9,patch:["myStatus":"REGISTERED","phase":phase]),at:now))
        }
        XCTAssertNil(CampusAppointment.event(try view(9,patch:["myStatus":"REGISTERED","checkinRevoked":true]),at:now))
        XCTAssertNil(AgendaReminders.Target(.activity(0)))
    }

    func testReschedulingMovesAlarmAndWithdrawalInvalidatesOldTapWithoutAffectingOtherItems() throws {
        let confirmed = try view(9,patch:["myStatus":"REGISTERED","version":5])
        let moved = try view(9,patch:["myStatus":"REGISTERED","version":6,"startsAt":"2026-11-02T15:00:00+08:00"])
        let withdrawn = try view(9,patch:["myStatus":"CANCELLED","version":6])
        let start = try XCTUnwrap(ActivityTime.parse(confirmed.startsAt))
        let now = start.addingTimeInterval(-7200)
        let target = try XCTUnwrap(AgendaReminders.Target(.activity(9)))
        let guide = try XCTUnwrap(AgendaReminders.Target(.guide("9")))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let host = URL(string:"https://example.invalid/api")!
        let file = try XCTUnwrap(AgendaReminderFile(base:host,owner:20,school:5,folder:root))
        let foreign = try XCTUnwrap(AgendaReminderFile(base:host,owner:20,school:6,folder:root))
        try file.update {
            try $0.set(target,date:start,lead:15,replacing:nil,now:now,edition:5)
            try $0.set(guide,date:start.addingTimeInterval(7200),lead:10,replacing:nil,now:now)
        }
        func ticket() throws -> DiaryTicket {
            DiaryTicket(file:file,fire:try XCTUnwrap(try file.load().pending(now:now).first))
        }
        let old = try ticket()
        let identifier = "unipo.course.diary." + old.id.uuidString
        XCTAssertEqual(LaunchNotice(identifier:identifier,info:old.payload),.diary(old))
        XCTAssertNil(LaunchNotice(identifier:identifier + "x",info:old.payload))
        XCTAssertNil(LaunchNotice(identifier:identifier,info:["courseOwner":"20","localDestination":"calendar"]))
        XCTAssertTrue(old.current(file:file))
        XCTAssertFalse(old.current(file:foreign))
        XCTAssertFalse(old.payload.values.contains(confirmed.title))
        XCTAssertFalse(old.payload.values.contains(confirmed.location))
        try file.update { $0.reconcileActivity(moved,now:now) }
        let latest = try ticket()
        XCTAssertEqual(old.id,latest.id)
        XCTAssertEqual(latest.second-old.second,3600)
        XCTAssertFalse(old.current(file:file))
        XCTAssertTrue(latest.current(file:file))
        try file.update { $0.reconcileActivity(confirmed,now:now) }
        XCTAssertTrue(latest.current(file:file))
        try file.update { $0.reconcileActivity(withdrawn,now:now) }
        XCTAssertFalse(latest.current(file:file))
        XCTAssertNil(try file.load()[target])
        XCTAssertEqual(try file.load()[guide]?.lead,10)
        try file.update { $0.reconcileActivity(moved,now:now) }
        XCTAssertFalse(try file.load().hasActivityReminder)
    }

    func testActivityCalendarDistinguishesPartialFailureFromConfirmedRemoval() throws {
        let event = try view(9,patch:["myStatus":"REGISTERED","version":4])
        let start = try XCTUnwrap(ActivityTime.parse(event.startsAt)), now = start.addingTimeInterval(-3600)
        let row = try XCTUnwrap(CampusAppointment.event(event,at:now))
        let key = try XCTUnwrap(AgendaReminders.Target(.activity(9)))
        var reminders = AgendaReminders()
        try reminders.set(key,date:start,lead:15,replacing:nil,now:now,edition:4)
        var agenda = CampusAgenda()
        agenda.receive(.guide,items:[])
        reminders.reconcile(agenda)
        XCTAssertTrue(reminders.hasActivityReminder)
        agenda.receive(.activity,items:[row])
        agenda.receive(.activity,items:nil)
        reminders.reconcile(agenda)
        XCTAssertTrue(reminders.hasActivityReminder)
        XCTAssertEqual(agenda.rows,[row])
        agenda.applyActivity(id:8,row:row)
        XCTAssertEqual(agenda.rows,[row])
        agenda.applyActivity(id:9,row:nil)
        XCTAssertTrue(agenda.rows.isEmpty)
        agenda.receive(.activity,items:[])
        reminders.reconcile(agenda)
        XCTAssertNil(reminders[key])
    }

    func testUpcomingListKeepsPendingAndWaitlistButRemovesWithdrawnEntries() async throws {
        let confirmed = try view(9,patch:["myStatus":"REGISTERED","version":6])
        let raw: [String:Any] = ["items":[activity(9,status:"REGISTERED")],"hasMore":false,"limit":20]
        let response = try JSONDecoder().decode(ActivityPage.self,from:JSONSerialization.data(withJSONObject:raw))
        let store = ActivityListStore(tab:"upcoming") { _,_ in response }
        await store.refresh()
        for status in ["PENDING","WAITLISTED"] {
            store.replace(try view(9,patch:["myStatus":status,"version":6]))
            XCTAssertEqual(store.items.first?.myStatus,status)
        }
        store.replace(confirmed)
        store.replace(try view(9,patch:["myStatus":"CANCELLED","version":5]))
        XCTAssertEqual(store.items,[confirmed])
        store.replace(try view(9,patch:["myStatus":"CANCELLED","version":6]))
        XCTAssertTrue(store.items.isEmpty)
    }

    func testActivityAgendaRejectsIncompletePagesBeforeApplyingReminderChanges() throws {
        let event = try view(9,patch:["myStatus":"REGISTERED"])
        let bad = try view(9,patch:["myStatus":"REGISTERED","startsAt":"invalid"])
        let pending = try view(12,patch:["myStatus":"PENDING"])
        let partial = ActivityPage(items:[event],nextCursor:nil,hasMore:true,limit:40)
        let inconsistent = ActivityPage(items:[event],nextCursor:"next",hasMore:false,limit:40)
        XCTAssertThrowsError(try partial.agendaPage())
        XCTAssertThrowsError(try inconsistent.agendaPage())
        XCTAssertThrowsError(try ActivityPage(items:[bad],nextCursor:nil,hasMore:false,limit:40).agendaPage())
        let short = try ActivityPage(items:[pending],nextCursor:"next",hasMore:true,limit:40).agendaPage()
        XCTAssertTrue(short.0.isEmpty)
        XCTAssertEqual(short.1,"next")
        let last = try ActivityPage(items:[event,pending],nextCursor:nil,hasMore:false,limit:40).agendaPage()
        XCTAssertEqual(last.0.map(\.link),[.activity(9)])
        XCTAssertNil(last.1)
    }

    func testActivityFormsOmitVersionOnLegacyResponses() throws {
        let old = try view(9)
        XCTAssertNil(old.version)
        XCTAssertNil(UpdateActivityInput(activity: old).body["version"])
        XCTAssertNil(CancelActivityInput(reason: "闭馆").body["version"])
    }

    func testEditingAndCancellationKeepOriginalVersionAcrossReloads() throws {
        var current = try view(9, patch: ["version": 7])
        var edit = UpdateActivityInput(activity: current)
        let cancel = CancelActivityInput(reason: "  闭馆  ", version: current.version)
        current = try view(9, patch: ["registeredCount": 1, "version": 7])
        XCTAssertEqual(edit.version, current.version)
        current = try view(9, patch: ["title": "改期", "version": 8])
        edit.title = "我的草稿"
        XCTAssertNotEqual(edit.version, current.version)
        XCTAssertEqual(edit.body["version"] as? Int, 7)
        XCTAssertEqual(cancel.body["version"] as? Int, 7)
        XCTAssertEqual(cancel.body["reason"] as? String, "闭馆")
        XCTAssertEqual(UpdateActivityInput(activity: current).body["version"] as? Int, 8)
    }

    func testFeatureDoesNotConsumeTheFirstOrdinaryDayAndBeijingCrossesMidnight() throws {
        let events = try [view(1), view(2), view(3, patch:["startsAt":"2026-11-02T15:50:00Z"]),
                          view(4, patch:["startsAt":"2026-11-02T16:10:00Z"])]
        let featured = ActivityLine.rows(events, featureFirst:true)
        XCTAssertEqual(featured.map(\.id), [1,2,3,4])
        XCTAssertEqual(featured.map(\.featured), [true,false,false,false])
        XCTAssertEqual(featured.map(\.beginsDay), [false,true,false,true])
        XCTAssertEqual(ActivityLine.rows(events, featureFirst:false).map(\.beginsDay), [true,false,false,true])
        XCTAssertEqual(ActivityTime.hours(events[2].startsAt, events[3].startsAt), "23:50–11月3日 00:10")
        let date = try XCTUnwrap(ActivityTime.parse(events[0].startsAt))
        XCTAssertEqual(ActivityTime.day(events[3].startsAt, now: date), "11月3日 周二")
        XCTAssertTrue(ActivityLine.rows([], featureFirst:true).isEmpty)
    }

    func testStatusAndWithdrawalAreSeparateActions() throws {
        let pending = try view(1, patch:["myStatus":"PENDING", "requireApproval":true])
        XCTAssertEqual(pending.signupLabel, "待审核")
        XCTAssertTrue(pending.canWithdraw)
        XCTAssertEqual(pending.withdrawalLabel, "撤回申请")
        let queue = try view(2, patch:["myStatus":"WAITLISTED","myWaitlistPosition":4])
        XCTAssertEqual(queue.signupLabel, "候补第 4 位")
        XCTAssertEqual(queue.withdrawalLabel, "退出候补")
        XCTAssertTrue(queue.canWithdraw)
        let checked = try view(3, patch:["myStatus":"REGISTERED","checkedIn":true])
        XCTAssertFalse(checked.canWithdraw)
        XCTAssertEqual(checked.signupLabel, "已签到")
        let ongoing = try view(4, patch:["myStatus":"REGISTERED","phase":"ONGOING"])
        XCTAssertFalse(ongoing.canWithdraw)
        XCTAssertEqual(ongoing.seatsLabel, "名额已满")
        XCTAssertEqual(try view(5,patch:["capacity":8]).seatsLabel, "剩 6 席")
    }

    func testActivityEditImpactMatchesNotificationAndWaitlistPolicy() throws {
        let initial = try view(1)
        var update = UpdateActivityInput(activity:initial)
        XCTAssertTrue(ActivityEditImpact(from:initial,to:update).changes.isEmpty)
        update.capacity = nil
        update.notice = "自带纸笔"
        let expanded = ActivityEditImpact(from:initial,to:update)
        XCTAssertEqual(expanded.promotions, 1)
        XCTAssertFalse(expanded.notifiesParticipants)
        XCTAssertEqual(expanded.changes.map(\.title), ["名额", "报名须知"])
        update.location = "体育馆"
        update.endsAt = update.endsAt.addingTimeInterval(300)
        let schedule = ActivityEditImpact(from:initial,to:update,replacingCover:true)
        XCTAssertTrue(schedule.notifiesParticipants)
        XCTAssertEqual(schedule.changes.first?.title, "活动时间")
        XCTAssertEqual(schedule.changes.last?.after, "新封面")
        XCTAssertNotNil(ActivityTextLimits.problem(title:String(repeating:"🙂",count:41), location:"", description:"", notice:""))
        XCTAssertNil(ActivityTextLimits.problem(title:String(repeating:"🙂",count:40), location:"", description:"", notice:""))
    }

    func testActivityCoverOmissionReplacementRemovalAndRestore() async throws {
        let source = "/api/media/83/content"
        let target = "/api/media/95/content"
        let draft = ActivityCoverDraft(original: source)
        var update = UpdateActivityInput(activity: try view(1,patch:["coverUrl":source]))
        var create = CreateActivityInput()
        XCTAssertNil(create.body["coverUrl"])
        XCTAssertNil(update.body["coverUrl"])
        XCTAssertEqual(draft.displayedURL,source)
        draft.remove()
        update.coverUrl = try await draft.resolve { _ in XCTFail("移除不应上传"); return "" }
        XCTAssertEqual(update.body["coverUrl"] as? String,"")
        create.coverUrl = update.coverUrl
        XCTAssertNil(create.body["coverUrl"])
        draft.restore()
        XCTAssertEqual(draft.displayedURL,source)
        draft.replace(with:Data([7]))
        var uploads = 0
        update.coverUrl = try await draft.resolve { bytes in
            uploads += 1
            XCTAssertEqual(bytes,Data([7]))
            return target
        }
        create.coverUrl = try await draft.resolve { _ in uploads += 1; return "" }
        XCTAssertEqual(uploads,1)
        XCTAssertEqual(update.body["coverUrl"] as? String,target)
        XCTAssertEqual(create.body["coverUrl"] as? String,target)
        draft.restore()
        XCTAssertFalse(draft.changed)
        XCTAssertNil(draft.jpeg)
    }

    func testActivityCoverCancellationDiscardsLateUploadAndRetryUsesSameSelection() async throws {
        let draft = ActivityCoverDraft()
        draft.replace(with:Data([9]))
        var pending: CheckedContinuation<String, Never>?
        let upload = Task {
            try await draft.resolve { _ in await withCheckedContinuation { pending = $0 } }
        }
        for _ in 0..<1000 where pending == nil { await Task.yield() }
        let reply = try XCTUnwrap(pending)
        XCTAssertTrue(draft.uploading)
        draft.remove()
        XCTAssertEqual(draft.jpeg,Data([9]))
        draft.cancelUpload()
        reply.resume(returning:"/api/media/81/content")
        do { _ = try await upload.value; XCTFail("不应使用已取消的上传结果") } catch is CancellationError {}
        XCTAssertFalse(draft.uploading)
        let retry = try await draft.resolve { _ in "/api/media/82/content" }
        XCTAssertEqual(retry,"/api/media/82/content")
    }
}
