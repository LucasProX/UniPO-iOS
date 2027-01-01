import XCTest

#if DEBUG && targetEnvironment(simulator)
import CoreGraphics

/// Runs only in a fresh, dedicated personal-campus simulator. The connection
/// check deliberately uses an invalid endpoint and cannot contact a host.
final class TrialJourneyTests: XCTestCase {
    @MainActor
    private func button(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func require(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard element.exists || element.waitForExistence(timeout: 12) else {
            // An editor over the inbox is at the tail of the hierarchy. Prefer
            // visible control identifiers over the presenting stack's wrappers.
            let tree = XCUIApplication().debugDescription
            let controls = tree.split(separator:"\n").filter { line in
                line.contains("identifier:") || line.contains("NavigationBar,") ||
                line.contains("TextField,") || line.contains("TextView,") ||
                line.contains("Keyboard,") || line.contains("Button,")
            }.map { String($0).trimmingCharacters(in:.whitespaces) }.joined(separator:"\n")
            XCTFail("没有找到 \(element)\n\(controls.suffix(11500))", file:file, line:line)
            return
        }
    }

    // The personal simulator adds identifiers to the rendered Image, grade
    // and combined room heading. A post body mentioning a badge cannot pass.
    @MainActor
    private func requireMarks(_ app: XCUIApplication, inRoom: Bool,
                              file: StaticString = #filePath, line: UInt = #line) {
        let elements = app.descendants(matching: .any)
        let badge = inRoom ? "room.author.QY102" : "student.pin.QY102.pin_luna_tiny"
        let mark = elements.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                 badge, "满月签到徽章")).firstMatch
        require(mark, file:file, line:line)
        XCTAssertTrue(mark.frame.intersects(app.frame), "签到徽章没有出现在页面上", file:file, line:line)
        // The room intentionally combines the name, level, pin and crown
        // into one VoiceOver element. The feed presents the level separately.
        let level = inRoom ? mark : elements.matching(identifier:"student.level.QY102").firstMatch
        if !inRoom {
            require(level, file:file, line:line)
            XCTAssertTrue(level.frame.intersects(app.frame), "等级没有出现在页面上", file:file, line:line)
        }
        XCTAssertTrue(level.label.filter { !$0.isWhitespace }.contains("等级4"), file:file, line:line)
        if inRoom { XCTAssertTrue(mark.label.contains("群主"), file:file, line:line) }
    }

    // The fresh student has a public level and a separately controlled pin.
    // Scope both probes to what is actually rendered on this page.
    @MainActor private func requireOwnerMarks(_ surface: XCUIElement) {
        let elements = surface.descendants(matching: .any)
        let pin = elements.matching(identifier: "student.pin.QY101.pin_dawn_tiny").firstMatch
        let rank = elements.matching(identifier: "student.level.QY101").firstMatch
        require(pin)
        require(rank)
        XCTAssertTrue(pin.label.contains("初见签到徽章"))
        XCTAssertTrue(rank.label.filter { !$0.isWhitespace }.contains("等级3"))
        XCTAssertTrue(surface.frame.intersects(pin.frame) && surface.frame.intersects(rank.frame))
    }

    @MainActor private func checkDisplaySwitch(_ app: XCUIApplication, control: XCUIElement) {
        let preview = app.descendants(matching: .any).matching(identifier: "passport.preview").firstMatch
        require(preview)
        requireOwnerMarks(preview)
        let marks = preview.descendants(matching: .any)
        let pin = marks.matching(identifier: "student.pin.QY101.pin_dawn_tiny").firstMatch
        let rank = marks.matching(identifier: "student.level.QY101").firstMatch
        // A native switch may expose the whole row. Tap the actual control at the trailing edge.
        func flip() {
            requireEnabled(control)
            XCTAssertTrue(control.isHittable)
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        flip()
        XCTAssertTrue(rank.waitForNonExistence(timeout: 12), "隐藏等级后，公开名片预览仍显示等级")
        require(pin)
        XCTAssertTrue(pin.label.contains("初见签到徽章"))
        requireEnabled(control)

        // Wait for the fresh pin before checking the absence of a level. An
        // unloaded profile must not count as a successful privacy change.
        let passport = app.buttons["profile.passport"]
        back(app, "展示设置", returningTo: app.buttons["passport.calendar"])
        back(app, "我的名片", returningTo: passport)
        let header = app.descendants(matching: .any)
        require(header.matching(identifier: "student.pin.QY101.pin_dawn_tiny").firstMatch)
        XCTAssertFalse(header.matching(identifier: "student.level.QY101").firstMatch.exists)
        tap(passport)
        let settings = app.buttons["passport.preferences"]
        requireEnabled(settings)
        tap(settings)
        requirePage(app, "展示设置")
        require(pin)
        XCTAssertFalse(rank.exists)
        flip()
        requireOwnerMarks(preview)
        requireEnabled(control)
    }

    // A cached listing can draw before a fresh viewer has permission to act.
    @MainActor private func requireEnabled(_ element: XCUIElement,
                                           file: StaticString = #filePath, line: UInt = #line) {
        require(element, file: file, line: line)
        if !element.isEnabled {
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed,
                           "操作仍在核对权限 \(element)", file: file, line: line)
        }
        XCTAssertTrue(element.isEnabled, file: file, line: line)
    }

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        require(element, file: file, line: line)
        if !element.isHittable {
            let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"hittable == true"),object:element)
            guard XCTWaiter.wait(for:[ready],timeout:6) == .completed else {
                let tree = XCUIApplication().debugDescription
                XCTFail("控件暂不可点击 \(element) 区域 \(element.frame)\n\(tree.prefix(8800))",file:file,line:line)
                return
            }
        }
        element.tap()
    }

    // This tap is expected to be consumed. A separate explicit action below
    // can proceed only after the input closes and the original page survives.
    @MainActor private func dismissTyping(_ app: XCUIApplication, on control: XCUIElement,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }
        tap(control, file: file, line: line)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 8), file: file, line: line)
        XCTAssertTrue(control.exists, "首击不应触发按钮动作", file: file, line: line)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "unipo.dialog").firstMatch.exists,
                       "首击不应显示操作确认", file: file, line: line)
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String, anchor: XCUIElement,
                         file: StaticString = #filePath, line: UInt = #line) {
        require(anchor, file: file, line: line)
        // A newly booted simulator or a relaunch can briefly put a foreground
        // banner over the page. Do not accept a permission or dismiss any alert.
        let springboard = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let banner = springboard.descendants(matching:.any).matching(
            NSPredicate(format:"label CONTAINS[c] %@", "Apple Intelligence")).firstMatch
        if banner.exists && !banner.waitForNonExistence(timeout:15) {
            XCTFail("系统横幅尚未收起 \(name)", file:file, line:line)
            return
        }
        let alert = app.alerts.firstMatch
        if alert.exists {
            print("UniPO-Journey-Alert \(name) \(alert.debugDescription.prefix(1200))")
            if !alert.waitForNonExistence(timeout:15) {
                XCTFail("页面仍有弹窗 \(name)\n\(alert.debugDescription.prefix(2500))", file:file, line:line)
                return
            }
        }
        let editingChat = name == "trial-84-chat-keyboard" || name == "trial-85-group-mention"
        guard app.state == .runningForeground, anchor.exists, anchor.frame.intersects(app.frame),
              !app.alerts.firstMatch.exists,
              (editingChat ? app.keyboards.firstMatch.exists : !app.keyboards.firstMatch.exists),
              (name == "trial-77-draft-confirmation" ||
               !app.descendants(matching: .any).matching(identifier: "unipo.dialog").firstMatch.exists),
              !app.buttons["campus.guest.school"].exists else {
            XCTFail("体验校园页面未就绪 \(name)\n\(app.debugDescription.prefix(7000))", file:file, line:line)
            return
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        print("UniPO-Journey-Capture \(name)")
    }

    @MainActor
    private func requireProfile(_ app: XCUIApplication, id: Int, name: String) {
        require(app.buttons["trial.identities"])
        require(app.staticTexts["UID QY10\(id)"])
        require(app.staticTexts[name])
        XCTAssertTrue(app.buttons["trial.identities"].isHittable)
    }

    @MainActor
    private func openSelector(_ app: XCUIApplication) {
        tap(app.buttons["trial.identities"])
        require(app.buttons["trial.service"])
        require(app.buttons["trial.choose.1"])
        requirePage(app, "切换身份")
    }

    @MainActor
    private func choose(_ app: XCUIApplication, id: Int, name: String, onHome: Bool = false) {
        let person = app.buttons["trial.choose.\(id)"]
        // The list can be lazy. Advance from the visible rows without assuming
        // a particular device height or a fixed position for the reviewer.
        for _ in 0..<4 {
            if person.exists && person.isHittable { break }
            let visible = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "trial.choose."))
                .allElementsBoundByIndex.filter { $0.isHittable }
            guard let bottom = visible.last else { break }
            let start = bottom.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = start.withOffset(CGVector(dx: 0, dy: -app.frame.height * 0.32))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        tap(person)
        XCTAssertTrue(app.buttons["trial.service"].waitForNonExistence(timeout: 8))
        if !onHome {
            switch id {
            case 5: checkAppointment(app, position: "校学生会负责人")
            case 9: checkAppointment(app, position: "表白墙审核员")
            case 6: checkAppointment(app, position: "社团会长", captureFirst: true)
            case 11: checkAppointment(app, position: "专业联络人")
            default: break
            }
        }
        if !onHome { requireProfile(app, id: id, name: name) }
        XCTAssertFalse(app.buttons["duty.letter.done"].exists)
    }

    @MainActor
    private func checkAppointment(_ app: XCUIApplication, position: String, captureFirst: Bool = false) {
        let done = app.buttons["duty.letter.done"]
        let role = app.staticTexts["duty.letter.position"].firstMatch
        requireEnabled(done)
        require(role)
        XCTAssertEqual(role.label, position)
        if captureFirst {
            require(app.staticTexts["代码研习社"].firstMatch)
            require(app.staticTexts["管理本人发起的活动"].firstMatch)
            let expiration = app.staticTexts["duty.letter.expiration"].firstMatch
            require(expiration)
            for part in ["任期至", "年", "月", "日"] { XCTAssertTrue(expiration.label.contains(part)) }
            XCTAssertFalse(app.alerts.firstMatch.exists)
            XCTAssertFalse(app.staticTexts["核实社团、院学生会及专业联络人申请"].exists)
            capture(app, "trial-86-duty-letter", anchor: done)
        }
        tap(done)
        XCTAssertTrue(done.waitForNonExistence(timeout: 8))
    }

    @MainActor
    private func requirePage(_ app: XCUIApplication, _ title: String,
                             file:StaticString = #filePath, line:UInt = #line) {
        let bar = app.navigationBars[title]
        require(bar, file:file, line:line)
        XCTAssertLessThan(bar.frame.minY - app.frame.minY, 80, "导航栏应紧靠状态栏", file:file, line:line)
        let explore = app.tabBars.buttons["探索"].firstMatch
        XCTAssertFalse(explore.exists && explore.isHittable, "详情页不应沿用根页面底栏", file:file, line:line)
        XCTAssertFalse(bar.buttons["关闭"].exists, "推入页应该只有返回入口", file:file, line:line)
    }

    @MainActor
    private func back(_ app: XCUIApplication, _ title: String, returningTo destination:XCUIElement) {
        let bar = app.navigationBars[title]
        requirePage(app, title)
        let backButton = bar.buttons["BackButton"]
        requireEnabled(backButton)
        // A visible toolbar can precede its owner's content on return.
        // Send one tap, never another during or after the pop transition.
        tap(backButton)
        guard bar.waitForNonExistence(timeout: 14) else {
            let tree = app.debugDescription
            XCTFail("点返回后仍停在 \(title)\n\(tree.prefix(9500))")
            return
        }
        require(destination)
    }

    @MainActor
    private func checkPost(_ app: XCUIApplication, school: XCUIElement) {
        let row = app.buttons["campus.post.111"]
        require(row)
        XCTAssertFalse(app.buttons["post.options.111"].exists)
        tap(row)
        let detail = app.navigationBars["PO 详情"]
        requirePage(app, "PO 详情")
        let more = detail.buttons["更多操作"].firstMatch
        requireEnabled(more)
        tap(more)
        let report = app.buttons["举报这条 PO"]
        require(report)
        require(app.buttons["举报作者"])
        let menu = app.descendants(matching:.any).matching(identifier:"unipo.menu").firstMatch
        require(menu)
        capture(app,"trial-28-options",anchor:report)
        tap(report)
        let reportBar = app.navigationBars["举报"]
        require(reportBar)
        let privacy = app.buttons["report.category.privacy"]
        tap(privacy)
        XCTAssertTrue(privacy.isSelected)
        requireEnabled(app.buttons["report.submit"])
        require(app.buttons["report.category.outsider"])
        require(app.buttons["report.category.spam"])
        require(app.buttons["report.category.harmful"])
        capture(app,"trial-89-report-form",anchor:privacy)
        let photo = app.buttons["report.evidence.add"]
        revealDetail(app,photo)
        tap(reportBar.buttons["取消"])
        XCTAssertTrue(reportBar.waitForNonExistence(timeout:8))
        require(detail)
        require(app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "图二你下来")).firstMatch)
        XCTAssertFalse(app.staticTexts["同学分享 · 具体要求以原文为准"].exists)
        let child = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "我，腿麻了")).firstMatch
        let reply = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "笑死 我上周也蹲过它")).firstMatch
        XCTAssertFalse(child.exists)
        let expand = button(app,containing:"展开 2 条回复")
        tap(expand)
        require(child)
        require(reply)
        capture(app, "trial-11-post", anchor:detail)
        tap(button(app,containing:"收起回复"))
        XCTAssertTrue(child.waitForNonExistence(timeout:8))
        require(expand)
        back(app, "PO 详情", returningTo: school)
    }

    @MainActor private func edgeBack(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.5))
        start.press(forDuration: 0.04, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.06)
    }

    @MainActor private func contentBack(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.27, dy: 0.36))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.36))
        start.press(forDuration: 0.04, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.06)
    }

    @MainActor private func checkLostItemAndSearch(_ app: XCUIApplication, school: XCUIElement) {
        // Reading a post demotes exposed content on the next recommendation
        // refresh. The wall's lost-and-found lane is a stable way to find it.
        tap(app.buttons["campus.board.school"])
        let lost = app.buttons["campus.wall.ITEM"]
        tap(lost)
        let notice = app.buttons["campus.post.123"]
        XCTAssertFalse(app.buttons["post.options.123"].exists)
        require(notice)
        XCTAssertTrue(lost.isSelected)
        tap(notice)
        requirePage(app, "PO 详情")
        let text = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "谁的校园卡落在二食堂了")).firstMatch
        require(text)
        require(app.buttons["wall.item.related"])
        capture(app, "trial-68-lost", anchor: app.buttons["wall.item.chat"])
        tap(app.buttons["wall.item.related"])
        requirePage(app, "校园互助")
        back(app, "校园互助", returningTo: app.buttons["wall.item.chat"])
        require(text)
        // A swipe cannot discard a draft. A cancelled confirmation must
        // preserve it; explicitly discarding it must then return just once.
        let input = app.descendants(matching: .any).matching(identifier: "comment.input").firstMatch
        tap(input)
        input.typeText("123")
        let detail = app.navigationBars["PO 详情"]
        let backButton = detail.buttons["post.unsent.back"]
        require(backButton)
        XCTAssertTrue((input.value as? String)?.contains("123") == true)
        XCTAssertTrue(detail.buttons["BackButton"].waitForNonExistence(timeout: 6))
        edgeBack(app)
        require(detail)
        require(input)
        XCTAssertTrue((input.value as? String)?.contains("123") == true)
        contentBack(app)
        require(detail)
        require(input)
        XCTAssertTrue((input.value as? String)?.contains("123") == true)
        dismissTyping(app, on: backButton)
        tap(backButton)
        let keep = app.buttons["继续写"]
        tap(keep)
        XCTAssertTrue(keep.waitForNonExistence(timeout: 6))
        XCTAssertTrue((input.value as? String)?.contains("123") == true)
        dismissTyping(app, on: backButton)
        tap(backButton)
        tap(app.buttons["保留草稿并返回"])
        XCTAssertTrue(detail.waitForNonExistence(timeout: 8))
        require(school)
        XCTAssertTrue(lost.isSelected)
        // A saved reply must be recoverable from this exact post. A fresh
        // visit after explicitly discarding it must have normal back navigation.
        tap(notice)
        requirePage(app, "PO 详情")
        require(text)
        require(backButton)
        XCTAssertTrue((input.value as? String)?.contains("123") == true)
        dismissTyping(app, on: backButton)
        tap(backButton)
        tap(app.buttons["放弃本次输入"])
        XCTAssertTrue(input.waitForNonExistence(timeout: 8))
        require(school)
        XCTAssertTrue(lost.isSelected)
        tap(notice)
        require(text)
        require(input)
        XCTAssertFalse((input.value as? String)?.contains("123") == true)
        XCTAssertTrue(backButton.waitForNonExistence(timeout: 6))
        back(app, "PO 详情", returningTo: school)
        XCTAssertTrue(lost.isSelected)
        let forYou = app.buttons["campus.board.recommend"]
        tap(forYou)
        XCTAssertTrue(forYou.isSelected)
        let search = app.buttons["campus.search.open"]
        tap(search)
        let editor = app.textFields["campus.search.text"]
        require(editor)
        let close = app.buttons["campus.search.close"]
        require(app.staticTexts["搜索历史"])
        XCTAssertFalse(app.staticTexts["试试这些"].exists)
        XCTAssertFalse(app.staticTexts["校园直达"].exists)
        XCTAssertFalse(app.buttons["服务"].exists)
        require(app.keyboards.firstMatch)
        dismissTyping(app, on: close)
        require(editor)
        tap(editor)
        editor.typeText("PDF\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
        tap(app.buttons["清空"])
        let record = app.buttons.matching(identifier: "campus.search.history.item").firstMatch
        require(record)
        XCTAssertTrue(record.label.contains("PDF"))
        tap(close)
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        tap(search)
        require(app.keyboards.firstMatch)
        dismissTyping(app, on: close)
        require(record)
        capture(app, "trial-69-search", anchor: close)
        tap(close)
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        require(school)
        XCTAssertTrue(app.tabBars.buttons["校园"].isSelected)
    }

    @MainActor private func checkPollTime(_ app: XCUIApplication, returningTo publish: XCUIElement) {
        tap(app.buttons["发起投票"])
        let bar = app.navigationBars["发起投票"]
        require(bar)
        require(app.buttons["campus.poll.preview"])
        capture(app, "trial-88-poll-editor", anchor: app.buttons["campus.poll.preview"])
        let date = app.buttons["截止时间"]
        revealDetail(app, date)
        let original = date.value as? String
        XCTAssertFalse(original?.isEmpty ?? true)
        tap(date)
        let all = app.descendants(matching: .any)
        let year = all.matching(identifier: "date.year").firstMatch
        let month = all.matching(identifier: "date.month").firstMatch
        let day = all.matching(identifier: "date.day").firstMatch
        require(year)
        require(month)
        require(day)
        XCTAssertFalse(app.navigationBars["截止时间"].exists)
        XCTAssertGreaterThan(day.frame.midY, app.frame.midY)
        capture(app, "trial-87-time-wheel", anchor: day)
        let done = app.buttons["time.done"]
        requireEnabled(done)
        tap(app.buttons["time.clock.tab"])
        let minute = all.matching(identifier: "time.minute").firstMatch
        let hour = all.matching(identifier: "time.hour").firstMatch
        require(hour)
        require(minute)
        guard let before = Int(minute.value as? String ?? "") else {
            XCTFail("分钟滚轮缺少读数")
            return
        }
        let dy: CGFloat = before >= 30 ? 0.10 : 0.90
        let expected = String(format: "%02d", before + (before >= 30 ? -2 : 2))
        minute.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: dy)).tap()
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: minute)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 8), .completed)
        requireEnabled(done)
        XCTAssertEqual(minute.value as? String, expected)
        capture(app, "trial-71-time-wheel", anchor: minute)
        let start = minute.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: before >= 30 ? 0.25 : 0.75))
        let end = minute.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: before >= 30 ? 0.75 : 0.25))
        start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
        requireEnabled(done)
        XCTAssertNotEqual(minute.value as? String, expected)
        // Cancel by dragging the heading, not a wheel. The editor stays mounted.
        let heading = app.staticTexts["截止时间"].firstMatch
        require(heading)
        let grip = heading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.08, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: 136)),
                   withVelocity: .slow, thenHoldForDuration: 0.06)
        XCTAssertTrue(hour.waitForNonExistence(timeout: 8))
        require(date)
        XCTAssertEqual(date.value as? String, original)
        tap(date)
        require(day)
        tap(app.buttons["time.cancel"])
        XCTAssertTrue(day.waitForNonExistence(timeout: 8))
        XCTAssertEqual(date.value as? String, original)
        tap(date)
        require(day)
        requireEnabled(done)
        tap(done)
        XCTAssertTrue(day.waitForNonExistence(timeout: 8))
        XCTAssertEqual(date.value as? String, original)
        tap(bar.buttons["取消"])
        XCTAssertTrue(bar.waitForNonExistence(timeout: 8))
        require(publish)
    }

    @MainActor private func checkStudyStop(_ app: XCUIApplication) {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@",
                                    "study.route.step.", "当前阅读位置")
        let focus = app.descendants(matching: .any).matching(predicate).firstMatch
        require(focus)
        let startID = focus.identifier
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.69, dy: 0.74))
        start.press(forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -280)),
                    withVelocity: .slow, thenHoldForDuration: 0.12)
        let moved = app.descendants(matching: .any).matching(NSCompoundPredicate(andPredicateWithSubpredicates: [
            predicate, NSPredicate(format: "identifier != %@", startID)
        ])).firstMatch
        capture(app, "trial-75-trajectory", anchor: moved)
    }

    // All actions here use disposable PersonalCampus data. Never resolve or
    // delete a real case on an online account.
    @MainActor private func checkContentDesk(_ app:XCUIApplication) {
        let profiles = app.buttons["trial.identities"]
        openSelector(app)
        choose(app,id:5,name:"我先吃了")
        tap(button(app,containing:"校学生会工作台"))
        requirePage(app,"校学生会工作台")
        let terms = app.buttons["school.words.open"]
        require(terms)
        revealDetail(app,terms)
        tap(terms)
        requirePage(app,"本校词库")
        let input = app.descendants(matching:.any).matching(identifier:"school.words.entry").firstMatch
        capture(app,"trial-93-school-words",anchor:input)
        back(app,"本校词库",returningTo:terms)
        back(app,"校学生会工作台",returningTo:profiles)

        openSelector(app)
        choose(app,id:4,name:"青岚小站")
        tap(button(app,containing:"平台工作台"))
        requirePage(app,"平台工作台")
        let entry = app.buttons["report.queue.open"]
        require(entry)
        revealDetail(app,entry)
        XCTAssertFalse(terms.exists)
        tap(entry)
        requirePage(app,"举报审核")
        let urgent = app.buttons["report.level.RED"]
        let report = app.buttons["report.case.41904"]
        require(report)
        capture(app,"trial-94-reports",anchor:report)
        tap(urgent)
        XCTAssertTrue(urgent.isSelected)
        require(report)
        XCTAssertTrue(app.buttons["report.case.41901"].waitForNonExistence(timeout:8))
        tap(report)
        requirePage(app,"PO 详情")
        let review = app.buttons["report.review.open"]
        require(review)
        require(app.navigationBars["PO 详情"].buttons["更多操作"])
        capture(app,"trial-95-review-post",anchor:review)
        tap(review)
        let details = "处理单 #41904"
        require(app.navigationBars[details])
        let claim = app.buttons["report.claim"]
        require(claim)
        revealDetail(app,claim)
        tap(claim)
        let hide = app.buttons["report.action.HIDE_CONTENT"]
        let remove = app.buttons["report.action.DELETE_CONTENT"]
        require(hide)
        revealDetail(app,remove)
        capture(app,"trial-96-review-actions",anchor:remove)
        back(app,details,returningTo:review)
        // Operate only on the synthetic privacy ticket in this disposable campus.
        // Verify that claiming refreshes the same post menu and that the final
        // decision returns to the queue, not to a stale copy of the hidden PO.
        tap(app.navigationBars["PO 详情"].buttons["更多操作"])
        require(app.buttons["删除该帖"])
        tap(app.buttons["隐藏该帖"])
        let confirm = app.buttons["report.confirm"]
        require(confirm)
        XCTAssertFalse(confirm.isEnabled)
        tap(app.buttons["泄露他人隐私"])
        requireEnabled(confirm)
        tap(confirm)
        requirePage(app,"举报审核")
        XCTAssertTrue(report.waitForNonExistence(timeout:8))
        let history = app.buttons["工作记录"]
        tap(history)
        require(app.descendants(matching:.any).matching(identifier:"report.my.decisions").firstMatch)
        require(report)
        XCTAssertTrue(history.isSelected)
        XCTAssertTrue(report.label.contains("泄露他人隐私"))
        XCTAssertTrue(report.label.contains("已隐藏"))
        capture(app,"trial-99-review-history",anchor:report)
        back(app,"举报审核",returningTo:entry)
        back(app,"平台工作台",returningTo:profiles)
        openSelector(app)
        choose(app,id:1,name:"zzy")
    }

    @MainActor private func checkAnonymousSubmission(_ app:XCUIApplication) {
        let launch = app.tabBars.buttons["发布"]
        tap(launch)
        tap(app.buttons["publish.letter"])
        let all = app.descendants(matching:.any)
        let toggle = app.switches.matching(identifier:"letter.anonymous").firstMatch
        requireEnabled(toggle)
        revealDetail(app,toggle)
        if toggle.value as? String != "1" {
            toggle.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.50)).tap()
        }
        XCTAssertEqual(toggle.value as? String,"1")
        let field = all.matching(identifier:"compose.letter.body").firstMatch
        tap(field)
        field.typeText("Thanks for bringing my umbrella back.")
        let send = app.buttons["compose.editor.submit"]
        requireEnabled(send)
        dismissTyping(app,on:send)
        require(toggle)
        capture(app,"trial-97-anonymous-editor",anchor:toggle)
        tap(send)
        tap(app.buttons["确认投递"])
        let done = app.buttons["post.detail.close"]
        require(done)
        let pending = all.matching(identifier:"post.pending").firstMatch
        require(pending)
        require(all.matching(identifier:"letter.private.signature").firstMatch)
        XCTAssertFalse(send.exists)
        capture(app,"trial-98-letter-receipt",anchor:pending)
        tap(done)
        XCTAssertTrue(pending.waitForNonExistence(timeout:8))
        XCTAssertTrue(app.buttons["publish.letter"].waitForNonExistence(timeout:8))
        require(launch)
    }

    @MainActor private func checkDailyReceipt(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["我的"])
        requireProfile(app, id: 11, name: "陈卓")
        tap(app.buttons["profile.passport"])
        let daily = app.buttons["passport.daily"]
        requireEnabled(daily)
        XCTAssertEqual(daily.label, "签到")
        tap(daily)
        let done = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "passport.daily", "已签到")).firstMatch
        requireEnabled(done)
        let experience = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "今天 +", "经验")).firstMatch
        capture(app, "trial-79-receipt", anchor: experience)
    }

    // XCTest may report an idle app while the two tiles are still moving.
    // Sample the same products in successive snapshots, never toggle a second
    // time to correct an unfinished or incorrect transition.
    @MainActor
    private func waitForMarketLayout(_ item: XCUIElement, _ second: XCUIElement,
                                     originalWidth: CGFloat, rows: Bool,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let deadline = ProcessInfo.processInfo.systemUptime + 7
        var last: (CGRect, CGRect)?
        func stable(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.width - b.width) <= 0.5 && abs(a.height - b.height) <= 0.5 &&
                abs(a.minX - b.minX) <= 0.5 && abs(a.minY - b.minY) <= 0.5
        }
        repeat {
            let first = item.frame
            let next = second.frame
            // Checking just the centers can miss two partially overlapping
            // cards while the second listing is still moving along its arc.
            let arranged = rows
                ? first.width > originalWidth * 1.5 && next.minY >= first.maxY
                : abs(first.width - originalWidth) <= 2 && next.minX >= first.maxX
            guard arranged, !first.isEmpty, !next.isEmpty else {
                last = nil
                continue
            }
            if let last, stable(last.0, first), stable(last.1, next) { return }
            last = (first, next)
        } while ProcessInfo.processInfo.systemUptime < deadline
        XCTFail("闲置切换未落定，单列 \(rows)，双列原宽 \(originalWidth)，商品区域 \(item.frame) 和 \(second.frame)",
                file: file, line: line)
    }

    @MainActor
    private func checkExplore(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["探索"])
        let market = app.buttons["explore.service_market"]
        let mailbox = app.buttons["explore.letters"]
        require(mailbox)
        XCTAssertTrue(app.frame.contains(mailbox.frame))
        XCTAssertTrue(mailbox.isHittable)
        let services = ["market", "circle", "events", "notices", "growth", "tools"]
        let frames = services.map { name -> CGRect in
            let entry = app.buttons["explore.service_" + name]
            require(entry)
            XCTAssertTrue(entry.isHittable)
            return entry.frame
        }
        for frame in frames {
            XCTAssertTrue(app.frame.contains(frame), "探索入口超出首屏")
            XCTAssertGreaterThanOrEqual(frame.height, 44)
        }
        // This journey uses standard Dynamic Type on a fresh phone. A new
        // illustration must not force an extra row at normal phone widths.
        if app.frame.width >= 375 {
            for index in 0..<3 {
                XCTAssertEqual(frames[index].midY, frames[0].midY, accuracy: 2)
                XCTAssertEqual(frames[index + 3].midY, frames[3].midY, accuracy: 2)
                XCTAssertEqual(frames[index].minX, frames[index + 3].minX, accuracy: 2)
                XCTAssertLessThanOrEqual(frames[index].maxY, frames[index + 3].minY)
            }
        }
        capture(app, "trial-19-explore", anchor:market)
        tap(mailbox)
        requirePage(app, "表白墙")
        let published = app.descendants(matching:.any)
            .matching(NSPredicate(format:"label CONTAINS %@", "致艺术楼门口的蓝伞同学")).firstMatch
        require(published)
        let write = app.buttons["写一封信"].firstMatch
        require(write)
        XCTAssertTrue(write.isHittable)
        XCTAssertTrue(published.frame.intersects(app.frame))
        XCTAssertFalse(app.navigationBars["表白墙"].buttons["审核"].exists)
        XCTAssertFalse(app.buttons["领取"].firstMatch.exists)
        for pending in ["给深夜还亮着的那扇窗", "致帮我捡起一地画笔的你", "致合唱团的老朋友"] {
            let draft = app.descendants(matching:.any)
                .matching(NSPredicate(format:"label CONTAINS %@ OR value == %@",pending,pending)).firstMatch
            XCTAssertFalse(draft.exists)
        }
        capture(app, "trial-29-letter-wall", anchor:published)
        tap(published)
        requirePage(app, "校园来信")
        let letter = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "谢谢你把我丢在长椅上的速写本送回了门卫室")).firstMatch
        require(letter)
        XCTAssertFalse(app.buttons["领取"].firstMatch.exists)
        capture(app, "trial-41-letter", anchor: letter)
        back(app, "校园来信", returningTo: published)
        back(app, "表白墙", returningTo: mailbox)
        checkPollComparison(app)
        tap(market)
        let item = app.buttons["market.listing.801"]
        require(item)
        requirePage(app, "跳蚤市场")
        capture(app, "trial-12-market", anchor: item)
        let second = app.buttons["market.listing.802"]
        let toggle = app.buttons["market.layout"]
        require(second)
        let originalWidth = item.frame.width
        XCTAssertGreaterThan(second.frame.midX, item.frame.midX)
        tap(toggle)
        require(item)
        waitForMarketLayout(item, second, originalWidth: originalWidth, rows: true)
        XCTAssertGreaterThan(item.frame.width, originalWidth * 1.5)
        XCTAssertGreaterThan(second.frame.minY, item.frame.midY)
        capture(app, "trial-70-market-rows", anchor: item)
        tap(toggle)
        waitForMarketLayout(item, second, originalWidth: originalWidth, rows: false)
        XCTAssertEqual(item.frame.width, originalWidth, accuracy: 2)
        XCTAssertGreaterThan(second.frame.midX, item.frame.midX)
        checkMarketFilters(app)
        tap(item)
        let product = app.descendants(matching:.any).matching(identifier:"market.product.name").firstMatch
        require(product)
        requirePage(app, "物品详情")
        XCTAssertTrue(product.label.contains("14 英寸轻薄本"))
        let save = app.buttons["market.product.save.801"]
        requireEnabled(save)
        XCTAssertEqual(save.label, "收藏")
        let contact = app.buttons["market.product.contact.801"]
        requireEnabled(contact)
        XCTAssertEqual(contact.label, "感兴趣")
        XCTAssertFalse(app.buttons["market.product.meetings.801"].exists)
        capture(app, "trial-13-product", anchor: product)
        tap(save)
        let saved = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "market.product.save.801", "取消收藏")).firstMatch
        require(saved)
        // The inquiry is a normal conversation with a removable listing card.
        // Do not send a message, change the listing or create an appointment.
        tap(contact)
        let card = app.buttons["direct.draft.market.801"]
        requireEnabled(card)
        XCTAssertTrue(card.label.contains("14 英寸轻薄本"))
        require(app.buttons["移除来源"])
        let history = app.buttons["direct.search.open"]
        require(history)
        XCTAssertFalse(app.buttons["确认预约"].exists)
        capture(app, "trial-43-market-chat", anchor: card)
        tap(app.navigationBars.buttons["关闭"])
        XCTAssertTrue(history.waitForNonExistence(timeout: 8))
        require(saved)
        back(app, "物品详情", returningTo: item)
        checkSellerAndFavorites(app)
        // A restored toolbar item alone cannot prove that the original market
        // grid is ready, or that the favorite survived all four back actions.
        let savedTile = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "market.tile.save.801", "取消收藏")).firstMatch
        requireEnabled(item)
        requireEnabled(savedTile)
        XCTAssertTrue(item.isHittable && savedTile.isHittable)
        XCTAssertTrue(item.frame.intersects(savedTile.frame))
        let marketBack = app.navigationBars["跳蚤市场"].buttons.firstMatch
        requireEnabled(marketBack)
        XCTAssertEqual(marketBack.identifier, "BackButton")
        XCTAssertLessThan(marketBack.frame.midX, app.frame.midX)
        back(app, "跳蚤市场", returningTo: market)
        XCTAssertTrue(app.tabBars.buttons["探索"].isSelected)
        XCTAssertTrue(market.isHittable)
        let circles = app.buttons["explore.service_circle"]
        tap(circles)
        let circle = app.buttons["circle.entry.812"]
        require(circle)
        requirePage(app, "兴趣圈")
        capture(app, "trial-14-circles", anchor: circle)
        checkPhotographyCircle(app, entry: circle)
        back(app, "兴趣圈", returningTo: circles)
        let tools = app.buttons["explore.service_tools"]
        tap(tools)
        let field = app.textFields["tools.query"]
        requirePage(app, "工具箱")
        capture(app, "trial-15-tools", anchor: field)
        checkToolDetails(app, field: field)
        back(app, "工具箱", returningTo: tools)
        checkStudyAndNotices(app)
    }

    @MainActor
    private func checkPollComparison(_ app: XCUIApplication) {
        let entry = app.buttons["校园投票"].firstMatch
        tap(entry)
        requirePage(app, "校园投票")
        let closed = app.buttons["已结束"].firstMatch
        tap(closed)
        let ballot = app.descendants(matching: .any).matching(identifier: "campus.poll.open.840").firstMatch
        require(ballot)
        if !ballot.isHittable { revealDetail(app, ballot) }
        tap(ballot)
        let movie = app.buttons["poll.balance.left"]
        require(movie)
        XCTAssertTrue(movie.label.contains("草地电影"))
        XCTAssertTrue(app.buttons["poll.balance.right"].label.contains("树下音乐会"))
        let difference = app.descendants(matching: .any).matching(identifier: "poll.balance.difference").firstMatch
        XCTAssertFalse(difference.exists)
        tap(movie)
        require(difference)
        XCTAssertEqual(difference.label, "「草地电影」比「树下音乐会」多 2 票")
        let heading = app.descendants(matching: .any).matching(identifier: "poll.result.heading").firstMatch
        require(heading)
        XCTAssertEqual(heading.label, "得票明细")
        let share = app.descendants(matching: .any).matching(identifier: "poll.result.share").firstMatch
        require(share)
        XCTAssertTrue(share.isHittable)
        capture(app, "trial-80-poll-balance", anchor: difference)
        let music = app.buttons["poll.balance.right"]
        tap(music)
        require(difference)
        let fewer = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "「树下音乐会」比「草地电影」少 2 票"), object: difference
        )
        XCTAssertEqual(XCTWaiter.wait(for: [fewer], timeout: 5), .completed)
        tap(music)
        XCTAssertTrue(difference.waitForNonExistence(timeout: 5))
        // Both pages share the same title. Prove the return using the original
        // selected filter and list row, not a transient navigation title.
        tap(app.navigationBars["校园投票"].buttons["BackButton"])
        require(closed)
        require(ballot)
        XCTAssertTrue(closed.isSelected)
        back(app, "校园投票", returningTo: entry)
    }

    @MainActor
    private func checkMarketFilters(_ app: XCUIApplication) {
        let filters = app.buttons["market.filters"]
        tap(filters)
        requirePage(app, "筛选与排序")
        let summary = app.descendants(matching: .any).matching(identifier: "market.filter.summary").firstMatch
        require(summary)
        XCTAssertEqual(summary.label, "已载入 4 件 · 4 件符合")
        let used = app.buttons["market.filter.condition.轻微使用"]
        tap(used)
        XCTAssertTrue(used.isSelected)
        XCTAssertEqual(summary.label, "已载入 4 件 · 1 件符合")
        let gift = app.switches.matching(identifier: "market.filter.gift").firstMatch
        requireEnabled(gift)
        XCTAssertTrue(gift.isHittable)
        gift.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.50)).tap()
        XCTAssertEqual(summary.label, "已载入 4 件 · 0 件符合")
        tap(app.buttons["market.filter.condition.不限"])
        XCTAssertEqual(summary.label, "已载入 4 件 · 1 件符合")
        capture(app, "trial-81-filter-counts", anchor: summary)
        tap(app.buttons["market.filter.reset"])
        XCTAssertEqual(summary.label, "已载入 4 件 · 4 件符合")
        tap(used)
        back(app, "筛选与排序", returningTo: filters)
        require(app.buttons["market.listing.801"])
        require(app.buttons["market.listing.802"])
    }

    @MainActor
    private func checkSellerAndFavorites(_ app: XCUIApplication) {
        let own = app.buttons["market.listing.802"]
        tap(own)
        requirePage(app, "物品详情")
        let name = app.descendants(matching: .any).matching(identifier: "market.product.name").firstMatch
        require(name)
        XCTAssertTrue(name.label.contains("高数上下册"))
        require(app.buttons["下架"])
        let sell = app.buttons["标记售出"]
        requireEnabled(sell)
        XCTAssertFalse(app.buttons["market.product.save.802"].exists)
        XCTAssertFalse(app.buttons["感兴趣"].exists)
        capture(app, "trial-42-seller", anchor: sell)

        XCTAssertFalse(app.buttons["market.product.meetings.802"].exists)
        XCTAssertFalse(app.buttons["确认预约"].exists)
        back(app, "物品详情", returningTo: own)

        // Reopen through the collection to verify the write outlives the detail page.
        let mine = app.buttons["market.mine"]
        tap(mine)
        requirePage(app, "我的闲置")
        let favorites = app.buttons["market.favorites"]
        require(app.buttons["market.inquiries"])
        let book = app.descendants(matching: .any).matching(identifier: "market.inventory.802").firstMatch
        require(book)
        XCTAssertFalse(app.buttons["约面交"].exists)
        capture(app, "trial-82-inventory", anchor: book)
        tap(favorites)
        requirePage(app, "收藏的闲置")
        let laptop = app.buttons["market.saved.801"]
        require(laptop)
        XCTAssertTrue(laptop.label.contains("14 英寸轻薄本"))
        XCTAssertFalse(app.buttons["market.saved.802"].exists)
        capture(app, "trial-44-favorites", anchor: laptop)
        tap(laptop)
        requirePage(app, "物品详情")
        require(app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "market.product.save.801", "取消收藏")).firstMatch)
        back(app, "物品详情", returningTo: laptop)
        back(app, "收藏的闲置", returningTo: favorites)
        back(app, "我的闲置", returningTo: mine)
    }

    @MainActor
    private func checkPhotographyCircle(_ app: XCUIApplication, entry: XCUIElement) {
        tap(entry)
        let title = "路过的光 · 校园摄影"
        let topics = app.buttons["circle.topics.search"]
        require(topics)
        requirePage(app, title)
        let topic = app.buttons["circle.topic.822"]
        require(topic)
        XCTAssertTrue(topic.label.contains("刚收好三脚架，天红了"))
        requireMarks(app, inRoom: false)
        capture(app, "trial-37-circle", anchor: topic)
        tap(topic)
        let reply = app.buttons["circle.thread.822"]
        require(reply)
        requirePage(app, "话题详情")
        let origin = app.buttons["circle.thread.origin.812"]
        require(app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "刚收好三脚架，天红了")).firstMatch)
        require(app.buttons["circle.file.832"])
        capture(app, "trial-38-discussion", anchor: reply)

        // Use a native single pop. The circle behind it must come back with its
        // original topic, without a second copy of the circle landing page.
        back(app, "话题详情", returningTo: topics)
        requirePage(app, title)
        XCTAssertTrue(reply.waitForNonExistence(timeout: 8))
        XCTAssertTrue(topics.isHittable)
        require(topic)
        // The in-content circle link must return to the same list, too. The
        // final pop back to the directory detects a duplicated circle page.
        tap(topic)
        requirePage(app, "话题详情")
        require(reply)
        revealDetail(app, origin)
        XCTAssertTrue(origin.label.contains(title))
        tap(origin)
        requirePage(app, title)
        require(topics)
        XCTAssertTrue(reply.waitForNonExistence(timeout: 12))
        require(topic)
        tap(app.buttons["共享文件"].firstMatch)
        let files = app.buttons["circle.files.search"]
        require(files)
        XCTAssertTrue(topic.waitForNonExistence(timeout: 8))
        let file = app.buttons["circle.file.832"]
        require(file)
        require(app.buttons["circle.file.save.832"])
        XCTAssertTrue(file.label.contains("拍晚霞的三个小提示"))
        capture(app, "trial-39-resources", anchor: file)
        let toggle = app.buttons["circle.file.disclosure.832"]
        let details = app.descendants(matching: .any).matching(identifier: "circle.file.details.832").firstMatch
        XCTAssertFalse(details.exists)
        tap(toggle)
        capture(app, "trial-72-file-info", anchor: details)
        tap(toggle)
        XCTAssertTrue(details.waitForNonExistence(timeout: 6))
        tap(file)
        let preview = app.navigationBars["共享文件"]
        require(preview)
        require(preview.buttons["原文"])
        let text = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS %@", "对准天空测光，保留亮部细节")).firstMatch
        require(text)
        capture(app, "trial-40-resource-preview", anchor: text)
        tap(preview.buttons["完成"])
        XCTAssertTrue(preview.waitForNonExistence(timeout: 8))
        require(files)
        require(file)
        back(app, title, returningTo: entry)
    }

    @MainActor
    private func checkConversations(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["消息"])
        let direct = app.buttons["inbox.direct.881"]
        let group = app.buttons["inbox.room.861"]
        require(group)
        require(direct)
        XCTAssertFalse(direct.label.contains("跳蚤市场"))
        capture(app, "trial-20-inbox", anchor:direct)
        tap(app.buttons["inbox.actions.open"])
        let closeActions = app.buttons["inbox.actions.close"]
        require(closeActions)
        require(app.buttons["inbox.actions.create"])
        require(app.buttons["inbox.actions.friends"])
        capture(app, "trial-73-inbox-actions", anchor: app.buttons["inbox.actions.invited"])
        tap(closeActions)
        XCTAssertTrue(closeActions.waitForNonExistence(timeout: 8))
        require(direct)
        XCTAssertTrue(app.tabBars.buttons["消息"].isSelected)
        // Open the other inbox root and return. Only the same viewer keeps
        // their filter. Removing it must reload both direct and group rows.
        tap(app.buttons["只看未读"])
        require(app.buttons["查看全部会话"])
        for _ in 0..<2 {
            for category in ["通知", "赞和评论"] {
                let tab = app.buttons["inbox.category." + category]
                tap(tab)
                XCTAssertTrue(tab.isSelected)
                XCTAssertTrue(direct.waitForNonExistence(timeout: 3))
                XCTAssertFalse(group.exists)
                let inbox = app.buttons["inbox.category.会话"]
                tap(inbox)
                XCTAssertTrue(inbox.isSelected)
                XCTAssertFalse(app.staticTexts["登录后查看私信"].exists)
                XCTAssertFalse(app.buttons["去登录"].exists)
                require(app.buttons["查看全部会话"])
                require(direct)
                require(group)
            }
        }
        tap(app.buttons["查看全部会话"])
        require(app.buttons["只看未读"])
        require(group)
        tap(direct)
        let book = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "高数上下册")).firstMatch
        require(book)
        require(app.buttons["direct.inquiry.891"])
        require(app.buttons["direct.reply.892"])
        XCTAssertFalse(app.buttons["direct.inquiry.892"].exists)
        XCTAssertFalse(app.buttons["direct.inquiry.893"].exists)
        requirePage(app,"77")
        capture(app,"trial-21-direct",anchor:book)
        back(app,"77",returningTo:group)
        tap(group)
        let file = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "周六摄影路线")).firstMatch
        require(file)
        let room = app.navigationBars.firstMatch
        require(room)
        XCTAssertLessThan(room.frame.minY - app.frame.minY,80)
        XCTAssertFalse(app.tabBars.buttons["探索"].exists && app.tabBars.buttons["探索"].isHittable)
        requireMarks(app, inRoom:true)
        capture(app,"trial-22-group",anchor:file)
        _messagesGroupDetails(app)
        require(file)
        tap(room.buttons.firstMatch)
        require(direct)
        _messagesSearch(app, direct:direct, group:group)
    }

    @MainActor
    private func _messagesGroupDetails(_ app: XCUIApplication) {
        let elements = app.descendants(matching:.any)
        let info = elements.matching(identifier:"group.info.open").firstMatch
        let members = elements.matching(identifier:"group.info.members").firstMatch
        let files = elements.matching(identifier:"group.info.files").firstMatch
        let notice = elements.matching(identifier:"group.info.notice").firstMatch
        tap(info)
        requirePage(app,"群资料")
        require(members)
        require(files)
        capture(app,"trial-30-group-info",anchor:notice)

        tap(members)
        requirePage(app,"群成员")
        let owner = elements.matching(identifier:"group.member.2").firstMatch
        require(owner)
        XCTAssertTrue(owner.label.contains("77"))
        require(elements.matching(identifier:"group.member.7").firstMatch)
        // 9 applied but has not been admitted to this group.
        XCTAssertFalse(elements.matching(identifier:"group.member.9").firstMatch.exists)
        capture(app,"trial-31-members",anchor:owner)
        back(app,"群成员",returningTo:files)

        tap(files)
        requirePage(app,"聊天记录")
        let file = elements.matching(identifier:"group.history.attachment").firstMatch
        require(file)
        XCTAssertTrue(file.label.contains("周六摄影路线"))
        require(elements.matching(identifier:"group.history.context").firstMatch)
        capture(app,"trial-32-files",anchor:file)
        let reveal = elements.matching(identifier: "group.history.disclosure").firstMatch
        let expanded = elements.matching(identifier: "group.history.details").firstMatch
        XCTAssertFalse(expanded.exists)
        tap(reveal)
        capture(app, "trial-74-attachment", anchor: expanded)
        tap(file)
        let title = "周六摄影路线.md"
        requirePage(app,title)
        require(elements.matching(identifier:"chat.file.preview").firstMatch)
        let route = elements.matching(NSPredicate(
            format:"label CONTAINS %@ OR value CONTAINS %@", "银杏道拍人像", "银杏道拍人像")).firstMatch
        capture(app,"trial-33-file-preview",anchor:route)
        back(app,title,returningTo:file)
        require(expanded)
        XCTAssertEqual(reveal.value as? String, "已展开")
        XCTAssertTrue(app.buttons["文件"].isSelected)
        tap(reveal)
        XCTAssertTrue(expanded.waitForNonExistence(timeout: 6))
        checkFileSearchReturn(app, file: file, title: title, body: route)
        back(app,"聊天记录",returningTo:notice)

        tap(notice)
        requirePage(app,"群公告")
        let content = elements.matching(identifier:"group.notice.content").firstMatch
        require(content)
        XCTAssertTrue(content.label.contains("西门见") || (content.value as? String)?.contains("西门见") == true)
        requireEnabled(app.buttons["group.notice.acknowledge"])
        XCTAssertFalse(app.navigationBars["群公告"].buttons["编辑"].exists)
        capture(app,"trial-34-group-notice",anchor:content)
        // Reading the notice must not acknowledge it on the student's behalf.
        back(app,"群公告",returningTo:notice)
        XCTAssertTrue(notice.label.contains("待确认"))
        back(app,"群资料",returningTo:info)
    }

    @MainActor
    private func checkFileSearchReturn(_ app: XCUIApplication, file: XCUIElement, title: String,
                                       body: XCUIElement) {
        let field = app.textFields["搜索消息或文件名"]
        let keyboard = app.keyboards.firstMatch
        // The first pass starts with the keyboard open. The second submits the
        // same query via Search. Each preview must return with a single Back tap.
        for submitted in [false, true] {
            tap(field)
            require(keyboard)
            if !submitted {
                field.typeText("md")
                require(file)
                XCTAssertTrue(file.label.contains(title))
                dismissTyping(app, on: file)
                XCTAssertFalse(app.navigationBars[title].exists)
            } else {
                field.typeText("\n")
                XCTAssertTrue(keyboard.waitForNonExistence(timeout: 8))
            }
            require(file)
            XCTAssertEqual(field.value as? String, "md")
            tap(file)
            requirePage(app, title)
            require(body)
            back(app, title, returningTo: file)
            require(field)
            XCTAssertEqual(field.value as? String, "md")
            XCTAssertTrue(app.buttons["文件"].isSelected)
            XCTAssertTrue(file.label.contains(title))
            XCTAssertTrue(file.isHittable)
        }
    }

    @MainActor
    private func _messagesSearch(_ app: XCUIApplication, direct: XCUIElement, group: XCUIElement) {
        let elements = app.descendants(matching:.any)
        tap(elements.matching(identifier:"inbox.search.open").firstMatch)
        let inbox = app.navigationBars["搜索消息"]
        require(inbox)
        let files = elements.matching(identifier:"inbox.search.files").firstMatch
        // The search bar is present before UIKit finishes installing the
        // software keyboard. Wait for that state before exercising FIRST tap.
        require(app.keyboards.firstMatch)
        dismissTyping(app, on: files)
        require(inbox)
        XCTAssertFalse(files.isSelected)
        tap(files)
        XCTAssertTrue(files.isSelected)
        let hit = elements.matching(identifier:"inbox.search.group.861").firstMatch
        require(hit)
        XCTAssertTrue(hit.label.contains("周六摄影路线"))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:6))
        capture(app,"trial-35-inbox-search",anchor:hit)
        tap(inbox.buttons["关闭"])
        XCTAssertTrue(inbox.waitForNonExistence(timeout:8))

        tap(direct)
        requirePage(app,"77")
        tap(elements.matching(identifier:"direct.search.open").firstMatch)
        let history = app.navigationBars["查找聊天记录"]
        require(history)
        // A real source-only query avoids typing into a device-specific IME.
        dismissTyping(app, on: elements.matching(identifier:"inbox.source.MARKET").firstMatch)
        tap(elements.matching(identifier:"inbox.source.MARKET").firstMatch)
        let question = elements.matching(NSPredicate(
            format:"identifier == %@ AND label CONTAINS %@", "direct.history.context", "高数还在吗")).firstMatch
        require(question)
        require(elements.matching(identifier:"direct.history.filter").firstMatch)
        capture(app,"trial-36-direct-search",anchor:question)
        tap(history.buttons["关闭"])
        XCTAssertTrue(history.waitForNonExistence(timeout:8))
        back(app,"77",returningTo:group)
    }

    @MainActor
    private func checkChatKeyboard(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["消息"])
        let group = app.buttons["inbox.room.861"]
        let direct = app.buttons["inbox.direct.881"]
        let keyboard = app.keyboards.firstMatch
        let input = app.textViews["chat.input"]
        let send = app.buttons["chat.send"]
        let profile = app.navigationBars["个人主页"]
        let profileBack = profile.buttons["chat.profile.back"]
        let all = app.descendants(matching: .any)

        tap(direct)
        requirePage(app, "77")
        tap(app.buttons["direct.reply.892"])
        require(app.buttons["direct.inquiry.891"])
        XCTAssertFalse(app.navigationBars["前后消息"].exists)
        tap(all.matching(identifier: "direct.peer.893").firstMatch)
        require(profileBack)
        require(profile.buttons["更多用户操作"])
        XCTAssertFalse(profile.buttons["关闭"].exists)
        let message = app.buttons["chat.profile.message"]
        requireEnabled(message)
        tap(message)
        XCTAssertTrue(profile.waitForNonExistence(timeout: 8))
        requirePage(app, "77")
        tap(input)
        require(keyboard)
        input.typeText("18")
        requireEnabled(send)
        tap(send)
        let delivered = NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "direct.text.", "18")
        require(app.staticTexts.matching(delivered).firstMatch)
        XCTAssertTrue(keyboard.exists, "点按发送应保留当前键盘")
        input.typeText("12:30\n")
        let returned = NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "direct.text.", "12:30")
        require(app.staticTexts.matching(returned).firstMatch)
        XCTAssertTrue(keyboard.exists, "回车发送应保留当前键盘")
        XCTAssertFalse((input.value as? String ?? "").contains("12:30"))
        capture(app, "trial-84-chat-keyboard", anchor: input)
        let directSearch = app.buttons["direct.search.open"]
        dismissTyping(app, on: directSearch)
        requirePage(app, "77")
        back(app, "77", returningTo: group)

        tap(group)
        tap(app.buttons["group.reply.877"])
        require(app.staticTexts["group.text.876"].firstMatch)
        XCTAssertFalse(app.navigationBars["消息上下文"].exists)
        let avatar = all.matching(identifier: "group.peer.877").firstMatch
        tap(avatar)
        require(profileBack)
        require(profile.buttons["更多用户操作"])
        XCTAssertFalse(profile.buttons["关闭"].exists)
        tap(profileBack)
        XCTAssertTrue(profile.waitForNonExistence(timeout: 8))
        require(avatar)
        avatar.press(forDuration: 0.65)
        require(keyboard)
        XCTAssertFalse(profile.exists)
        XCTAssertTrue((input.value as? String ?? "").hasPrefix("@77 "))
        input.typeText("+1")
        requireEnabled(send)
        capture(app, "trial-85-group-mention", anchor: input)
        tap(send)
        let notified = NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "group.text.", "@77 +1")
        require(app.staticTexts.matching(notified).firstMatch)
        XCTAssertTrue(keyboard.exists)
        dismissTyping(app, on: app.buttons["group.info.open"])
        let bar = app.navigationBars.firstMatch
        require(button(app, containing: "校园摄影小组"))
        tap(bar.buttons["BackButton"])
        require(direct)
    }

    @MainActor
    private func checkDarkRoom(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["消息"])
        let group = app.buttons["inbox.room.861"]
        tap(group)
        let file = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "周六摄影路线")).firstMatch
        let response = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "那我带三脚架")).firstMatch
        require(file)
        require(response)
        let room = app.navigationBars.firstMatch
        require(room)
        require(button(app,containing:"校园摄影小组"))
        XCTAssertLessThan(room.frame.minY - app.frame.minY, 80)
        XCTAssertFalse(app.tabBars.buttons["探索"].exists && app.tabBars.buttons["探索"].isHittable)
        XCTAssertTrue(response.frame.intersects(app.frame))
        requireMarks(app, inRoom:true)
        capture(app,"trial-26-room-dark",anchor:file)
        tap(room.buttons.firstMatch)
        require(group)
        XCTAssertTrue(app.tabBars.buttons["消息"].isSelected)
    }

    @MainActor
    private func checkMoments(_ app: XCUIApplication, school: XCUIElement) {
        require(school)
        require(app.buttons["campus.post.111"])
        let tab = app.tabBars.buttons["校园"]
        require(tab)
        XCTAssertTrue(tab.isSelected)
        let title = app.buttons["campus.post.119"]
        let left = app.buttons["campus.post.119.photo.0"]
        let right = app.buttons["campus.post.119.photo.1"]
        let comments = app.buttons["campus.post.119.comments"]
        let bounds = app.frame
        // AX can expose an offscreen lazy row. Use measured distances and
        // short, settled vertical drags, never a fling or pull-to-refresh.
        for step in 0..<6 {
            let positioned = title.exists && title.frame.height > 0
            if step > 0, positioned, title.frame.minY >= bounds.minY + 0.18 * bounds.height,
               title.frame.maxY < bounds.midY, title.isHittable, comments.exists,
               comments.frame.maxY <= tab.frame.minY, comments.isHittable { break }
            let offset = positioned ? title.frame.minY - (bounds.minY + 0.26 * bounds.height)
                                    : 0.27 * bounds.height
            let distance = min(0.36 * bounds.height, max(-0.20 * bounds.height, offset))
            let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.55,dy:distance < 0 ? 0.37 : 0.72))
            start.press(forDuration:0.05,thenDragTo:start.withOffset(CGVector(dx:0,dy:-distance)),
                        withVelocity:.slow,thenHoldForDuration:0.18)
        }
        for element in [title,left,right,comments] {
            require(element)
            XCTAssertTrue(element.isHittable, "动态内容应在首页完整可见")
            XCTAssertTrue(bounds.contains(element.frame))
            XCTAssertLessThanOrEqual(element.frame.maxY,tab.frame.minY)
        }
        XCTAssertTrue(title.label.contains("从来没往湖对面走过"))
        XCTAssertEqual(left.label,"查看第 1 张，共 2 张图片")
        XCTAssertEqual(right.label,"查看第 2 张，共 2 张图片")
        XCTAssertLessThanOrEqual(left.frame.maxX,right.frame.minX + 1)
        XCTAssertEqual(left.frame.midY,right.frame.midY,accuracy:2)
        XCTAssertEqual(comments.label,"评论")
        XCTAssertEqual(comments.value as? String,"2")
        capture(app,"trial-25-moments",anchor:title)
        tap(title)
        requirePage(app,"PO 详情")
        for text in ["第二张是不是旧图书馆背后", "下午三点去，树影会刚好落在窗上"] {
            require(app.descendants(matching:.any).matching(NSPredicate(
                format:"label CONTAINS %@",text)).firstMatch)
        }
        back(app,"PO 详情",returningTo:school)
    }

    @MainActor
    private func checkPublish(_ app: XCUIApplication) {
        // Launch from a non-default tab so resetting to the home page fails.
        let explore = app.tabBars.buttons["探索"]
        let publish = app.tabBars.buttons["发布"]
        tap(explore)
        let market = app.buttons["explore.service_market"]
        require(market)
        XCTAssertTrue(explore.isSelected)
        XCTAssertFalse(publish.isSelected)
        tap(publish)
        let cancel = app.buttons["取消发布"]
        let write = app.buttons["publish.post"]
        require(cancel)
        require(write)
        require(app.descendants(matching: .any).matching(identifier: "publish.heading").firstMatch)
        require(app.buttons["草稿箱"])
        require(app.buttons["失物招领"])
        XCTAssertFalse(app.buttons["圈内话题"].exists)
        let letter = app.buttons["publish.letter"]
        let sale = app.buttons["发闲置"]
        let story = app.buttons["分享经验"]
        require(letter)
        require(sale)
        require(story)
        XCTAssertEqual(write.label, "发 PO")
        XCTAssertEqual(letter.label, "表白墙")
        XCTAssertTrue(write.isHittable && letter.isHittable && cancel.isHittable)
        XCTAssertLessThan(write.frame.midX, letter.frame.midX)
        XCTAssertEqual(write.frame.midY, letter.frame.midY, accuracy: 3)
        XCTAssertGreaterThan(sale.frame.minY, write.frame.maxY)
        XCTAssertEqual(sale.frame.midY, story.frame.midY, accuracy: 3)
        XCTAssertGreaterThan(cancel.frame.minY, app.frame.minY + app.frame.height * 0.23)
        XCTAssertLessThan(cancel.frame.midY, app.frame.minY + app.frame.height * 0.67)
        XCTAssertFalse(market.exists && market.isHittable, "发布层打开后底层不能响应点击")
        capture(app,"trial-27-publish",anchor:write)
        let handle = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: app.frame.width / 2, dy: cancel.frame.midY - app.frame.minY))
        handle.press(forDuration: 0.08, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: 146)))
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
        require(market)
        XCTAssertTrue(explore.isSelected)
        tap(publish)
        require(cancel)
        tap(app.buttons["校园互助"])
        require(app.buttons["问同学"])
        require(app.buttons["找搭子"])
        require(app.buttons["失物招领"])
        capture(app, "trial-60-publish-help", anchor: app.buttons["找搭子"])
        XCTAssertEqual(app.buttons.matching(identifier:"失物招领").count,1)
        XCTAssertFalse(app.buttons["记录校猫"].exists)
        XCTAssertFalse(app.buttons["补充地点"].exists)
        tap(app.buttons["校园互助"])
        XCTAssertTrue(app.buttons["问同学"].waitForNonExistence(timeout: 5))
        require(app.buttons["推荐菜品"])
        checkSpecialEditors(app,returningTo:write)
        checkEditors(app, post: write, letter: letter, sale: sale)
        tap(cancel)
        XCTAssertTrue(cancel.waitForNonExistence(timeout:8))
        require(market)
        require(explore)
        XCTAssertTrue(market.isHittable && explore.isHittable && explore.isSelected)
        XCTAssertFalse(publish.isSelected)
        XCTAssertFalse(app.tabBars.buttons["校园"].isSelected)
    }

    // Verify the actual secondary editors. No photo picker, camera, account
    // credentials or submission are needed to inspect a new draft.
    @MainActor private func checkSpecialEditors(_ app:XCUIApplication,returningTo menu:XCUIElement) {
        let all = app.descendants(matching:.any)
        tap(app.buttons["失物招领"])
        let lost = app.navigationBars["失物招领"]
        require(lost)
        let title = all.matching(identifier:"compose.post.title").firstMatch
        require(title)
        XCTAssertFalse(app.buttons["compose.card"].exists)
        XCTAssertFalse(app.buttons["校园卡"].exists)
        XCTAssertFalse(app.buttons["日常"].exists)
        require(app.buttons["遗失时间"])
        capture(app,"trial-90-lost-editor",anchor:title)
        tap(app.buttons["compose.editor.exit"])
        XCTAssertTrue(lost.waitForNonExistence(timeout:8))
        require(menu)
        tap(app.buttons["推荐菜品"])
        let dish = app.navigationBars["推荐菜品"]
        require(dish)
        let name = all.matching(identifier:"campus.dish.title").firstMatch
        capture(app,"trial-91-dish-editor",anchor:name)
        tap(dish.buttons["取消"])
        XCTAssertTrue(dish.waitForNonExistence(timeout:8))
        require(menu)
        tap(app.buttons["分享经验"])
        let theme = app.navigationBars["选择分享主题"]
        require(theme)
        let first = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","story.topic.")).firstMatch
        require(first)
        if app.keyboards.firstMatch.exists { dismissTyping(app,on:first) }
        tap(first)
        let story = app.navigationBars["分享经历"]
        require(story)
        let paper = all.matching(identifier:"story.title").firstMatch
        capture(app,"trial-92-story-editor",anchor:paper)
        tap(story.buttons["取消"])
        XCTAssertTrue(story.waitForNonExistence(timeout:8))
        require(menu)
    }

    @MainActor
    private func checkEditors(_ app: XCUIApplication, post: XCUIElement, letter: XCUIElement, sale: XCUIElement) {
        let elements = app.descendants(matching: .any)
        for isLetter in [false, true] {
            tap(isLetter ? letter : post)
            let nav = app.navigationBars[isLetter ? "校园来信" : "发一条校园 PO"]
            require(nav)
            let field = elements.matching(identifier: isLetter ? "compose.letter.body" : "compose.post.body").firstMatch
            require(field)
            let submit = app.buttons["compose.editor.submit"]
            require(submit)
            XCTAssertFalse(submit.isEnabled)
            XCTAssertEqual(submit.label, isLetter ? "投递" : "发布")
            let card = app.buttons["compose.card"]
            if isLetter {
                XCTAssertFalse(card.exists)
                capture(app, "trial-66-write-letter", anchor: field)
            } else {
                require(card)
                XCTAssertFalse(app.buttons["失物招领"].exists)
                XCTAssertFalse(app.buttons["表白墙"].exists)
                capture(app, "trial-65-write-post", anchor: field)
            }
            tap(app.buttons["compose.editor.exit"])
            XCTAssertTrue(nav.waitForNonExistence(timeout: 8))
            require(sale)
        }

        checkPollTime(app, returningTo: post)
        tap(sale)
        let nav = app.navigationBars["卖闲置"]
        require(nav)
        let gift = app.switches.matching(identifier: "market.editor.gift").firstMatch
        requireEnabled(gift)
        XCTAssertFalse(nav.buttons["关闭"].exists, "编辑器只能保留一个取消动作")
        let draft = app.buttons["market.editor.save"]
        let submit = app.buttons["market.editor.submit"]
        require(draft)
        require(submit)
        XCTAssertFalse(draft.isEnabled || submit.isEnabled)
        capture(app, "trial-67-write-sale", anchor: gift)
        XCTAssertTrue(gift.isHittable)
        gift.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.50)).tap()
        requireEnabled(draft)
        XCTAssertFalse(submit.isEnabled)
        tap(app.buttons["market.editor.cancel"])
        require(app.buttons["保存草稿并退出"])
        require(elements.matching(identifier: "unipo.dialog").firstMatch)
        capture(app, "trial-77-draft-confirmation", anchor: app.buttons["放弃本次修改"])
        tap(app.buttons["放弃本次修改"])
        XCTAssertTrue(nav.waitForNonExistence(timeout: 8))
        require(post)
        XCTAssertTrue(post.isHittable)
    }

    // Follow a single real lesson from the grid to the agenda, then cancel
    // the editor without writing to the timetable or requesting reminders.
    @MainActor
    private func _studySchedule(_ app: XCUIApplication, gridID: String) {
        guard let lessonID = gridID.split(separator:".").last else {
            XCTFail("找不到课表中的课程编号")
            return
        }
        let title = "中国近现代史纲要"
        let day = app.buttons["course.layout.day"]
        tap(day)
        let agenda = app.buttons["course.agenda.\(lessonID)"]
        require(agenda)
        XCTAssertTrue(day.isSelected)
        XCTAssertTrue(agenda.label.contains(title))
        let moment = app.buttons["course.timeline.\(lessonID)"]
        tap(moment)
        XCTAssertTrue(agenda.isSelected)
        XCTAssertTrue(moment.isSelected)
        capture(app, "trial-46-course-day", anchor:agenda)
        tap(agenda)
        let detail = app.navigationBars["课程详情"]
        require(detail)
        let edit = app.buttons["course.info.edit"]
        require(edit)
        if !edit.isHittable { app.scrollViews.firstMatch.swipeUp() }
        tap(edit)
        XCTAssertTrue(detail.waitForNonExistence(timeout:8))
        let editor = app.navigationBars["编辑课程"]
        require(editor)
        XCTAssertLessThan(editor.frame.minY - app.frame.minY, 80)
        let name = app.descendants(matching:.any).matching(identifier:"course.editor.name").firstMatch
        require(name)
        XCTAssertTrue(name.label.contains(title) || (name.value as? String)?.contains(title) == true)
        require(app.buttons["course.editor.save"])
        capture(app, "trial-45-course-edit", anchor:name)
        tap(editor.buttons["取消"])
        XCTAssertTrue(editor.waitForNonExistence(timeout:8))
        require(agenda)
        XCTAssertTrue(day.isSelected && agenda.label.contains(title))
        tap(app.buttons["course.layout.reading"])
        let grid = app.descendants(matching:.any).matching(identifier:gridID).firstMatch
        require(grid)
        XCTAssertTrue(grid.label.contains(title))
        XCTAssertTrue(grid.frame.intersects(app.frame))
    }

    // Use the club's actual event and wait for both permissions to resolve.
    // Neither of the pending registration's review buttons is tapped.
    @MainActor
    private func _studyClub(_ app: XCUIApplication) {
        let event = app.buttons["duty.event.702"]
        require(event)
        XCTAssertTrue(event.label.contains("简历诊所"))
        tap(event)
        let roster = app.navigationBars["报名名单"]
        require(roster)
        XCTAssertLessThan(roster.frame.minY - app.frame.minY, 80)
        let summary = app.descendants(matching:.any).matching(identifier:"activity.roster.summary").firstMatch
        require(summary)
        XCTAssertTrue(summary.label.contains("简历诊所"))
        let approve = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "activity.roster.approve.")).firstMatch
        require(approve)
        let rejectID = approve.identifier.replacingOccurrences(of:"activity.roster.approve.",with:"activity.roster.reject.")
        require(app.buttons[rejectID])
        capture(app, "trial-47-roster", anchor:summary)
        tap(app.buttons["activity.roster.close"])
        XCTAssertTrue(roster.waitForNonExistence(timeout:8))
        require(app.navigationBars["社团工作台"])
        let team = app.buttons["duty.team.607"]
        tap(team)
        requirePage(app,"学生社团")
        let name = app.descendants(matching:.any).matching(identifier:"team.detail.name").firstMatch
        require(name)
        XCTAssertTrue(name.label.contains("代码研习社"))
        require(app.buttons["team.detail.publish"])
        require(app.descendants(matching:.any).matching(identifier:"team.event.702").firstMatch)
        capture(app, "trial-48-team", anchor:name)
        back(app,"学生社团",returningTo:team)
        require(event)
    }

    // The catalogue and reading lists are lazy. Only move far enough to put
    // a known content control inside the visible portion of its own page.
    @MainActor private func revealDetail(_ app: XCUIApplication, _ element: XCUIElement,
                                         file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<4 {
            if element.exists && element.isHittable && element.frame.midY < app.frame.maxY - 54 { return }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.71, dy: 0.73))
            start.press(forDuration: 0.04, thenDragTo:
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.71, dy: 0.44)))
        }
        require(element, file: file, line: line)
        XCTAssertTrue(element.isHittable, file: file, line: line)
    }

    @MainActor private func checkToolDetails(_ app: XCUIApplication, field: XCUIElement) {
        let grades = app.buttons["tool.open.grades"]
        revealDetail(app, grades)
        grades.press(forDuration: 0.68)
        let menu = app.descendants(matching: .any).matching(identifier: "unipo.menu").firstMatch
        require(menu)
        XCTAssertFalse(app.navigationBars["绩点计算"].exists)
        capture(app, "trial-76-tool-menu", anchor: menu)
        let outsideY: CGFloat = menu.frame.midY > app.frame.midY ? 0.18 : 0.82
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: outsideY)).tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.navigationBars["绩点计算"].exists)
        tap(grades)
        requirePage(app, "绩点计算")
        tap(app.buttons["grades.example"])
        let summary = app.descendants(matching: .any).matching(identifier: "grades.summary").firstMatch
        require(summary)
        for value in ["3.580", "86.80", "10 学分"] {
            XCTAssertTrue(summary.label.contains(value), "示例成绩计算错误 \(summary.label)")
        }
        capture(app, "trial-58-grades", anchor: summary)
        back(app, "绩点计算", returningTo: app.buttons["tools.privacy"])
        tap(app.buttons["tools.privacy"])
        requirePage(app, "关于工具")
        let local = app.descendants(matching: .any).matching(identifier: "tools.privacy.device").firstMatch
        require(app.descendants(matching: .any).matching(identifier: "tools.privacy.records").firstMatch)
        capture(app, "trial-59-tools-privacy", anchor: local)
        back(app, "关于工具", returningTo: app.buttons["tools.privacy"])
        let compact = app.buttons["search.compact.open"]
        if !compact.exists {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.8))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -210)),
                       withVelocity: .slow, thenHoldForDuration: 0.14)
        }
        capture(app, "trial-78-tools-folded", anchor: compact)
        XCTAssertGreaterThanOrEqual(compact.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(compact.frame.height, 43.5)
        XCTAssertTrue(app.frame.contains(compact.frame))
        tap(compact)
        require(field)
        XCTAssertTrue(compact.waitForNonExistence(timeout: 7))
        XCTAssertTrue(field.isHittable)
        field.typeText("PDF")
        XCTAssertTrue((field.value as? String)?.contains("PDF") == true)
        XCTAssertFalse(compact.exists)
        dismissTyping(app, on: app.buttons["清空搜索"])
        XCTAssertTrue((field.value as? String)?.contains("PDF") == true)
        tap(app.buttons["清空搜索"])
        XCTAssertFalse((field.value as? String)?.contains("PDF") == true)
    }

    @MainActor private func checkStudyAndNotices(_ app: XCUIApplication) {
        let notices = app.buttons["explore.service_notices"]
        tap(notices)
        requirePage(app, "本校通知")
        let shuttle = app.descendants(matching: .any).matching(identifier:
            "bulletin.open.10000000-0000-4000-8000-000000000006").firstMatch
        require(shuttle)
        // The shuttle closes in six hours and can cross midnight in the school's timezone.
        XCTAssertTrue(shuttle.label.contains("今天截止") || shuttle.label.contains("明天截止"),
                      "返校班车需同时显示相对截止日和时间：\(shuttle.label)")
        let exam = app.descendants(matching: .any).matching(identifier:
            "bulletin.open.10000000-0000-4000-8000-000000000004").firstMatch
        require(exam)
        revealDetail(app, exam)
        capture(app, "trial-55-notices", anchor: exam)
        tap(exam)
        requirePage(app, "通知详情")
        let heading = app.descendants(matching: .any).matching(identifier: "bulletin.detail.title").firstMatch
        require(heading)
        XCTAssertTrue(heading.label.contains("英语四级报名资格核对"))
        capture(app, "trial-56-notice-detail", anchor: heading)
        back(app, "通知详情", returningTo: exam)
        checkBulletinDraft(app, exam: exam)
        back(app, "本校通知", returningTo: notices)

        let growth = app.buttons["explore.service_growth"]
        tap(growth)
        requirePage(app, "成长地图")
        let path = app.descendants(matching: .any).matching(identifier: "study.currentRoute").firstMatch
        require(path)
        capture(app, "trial-57-growth", anchor: path)
        tap(path)
        requirePage(app, "成长路线")
        capture(app, "trial-63-study-route", anchor: app.staticTexts["四年安排"])
        checkStudyStop(app)
        back(app, "成长路线", returningTo: path)
        back(app, "成长地图", returningTo: growth)
    }

    @MainActor private func checkBulletinDraft(_ app: XCUIApplication, exam: XCUIElement) {
        tap(exam)
        requirePage(app, "通知详情")
        let field = app.descendants(matching: .any).matching(identifier: "bulletin.correction.input").firstMatch
        revealDetail(app, field)
        tap(field)
        field.typeText("456")
        let bar = app.navigationBars["通知详情"]
        let close = bar.buttons["bulletin.correction.back"]
        require(close)
        XCTAssertTrue(bar.buttons["BackButton"].waitForNonExistence(timeout: 6))
        edgeBack(app)
        require(field)
        XCTAssertTrue((field.value as? String)?.contains("456") == true)
        dismissTyping(app, on: close)
        tap(close)
        tap(app.buttons["继续填写"])
        require(close)
        XCTAssertTrue((field.value as? String)?.contains("456") == true)
        dismissTyping(app, on: close)
        tap(close)
        tap(app.buttons["放弃反馈并返回"])
        XCTAssertTrue(bar.waitForNonExistence(timeout: 8))
        require(exam)

        // Re-open the same version to distinguish explicit discard from
        // submission. This copy of the reader talks only to the local campus.
        tap(exam)
        requirePage(app, "通知详情")
        revealDetail(app, field)
        XCTAssertFalse((field.value as? String)?.contains("456") == true)
        tap(field)
        field.typeText("789")
        require(close)
        let submit = app.buttons["bulletin.correction.submit"]
        for _ in 0..<3 {
            if submit.exists && submit.isHittable { break }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.42))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -120)),
                       withVelocity: .slow, thenHoldForDuration: 0.16)
        }
        requireEnabled(submit)
        dismissTyping(app, on: submit)
        XCTAssertTrue((field.value as? String)?.contains("789") == true)
        tap(submit)
        XCTAssertTrue(close.waitForNonExistence(timeout: 8))
        revealDetail(app, submit)
        XCTAssertTrue(submit.label.contains("已提交"), "未收到本次通知反馈的回执 \(submit.label)")
        XCTAssertFalse(submit.isEnabled)
        require(field)
        XCTAssertFalse((field.value as? String)?.contains("789") == true)
        back(app, "通知详情", returningTo: exam)
    }

    @MainActor private func checkPersonalPages(_ app: XCUIApplication) {
        let qr = app.buttons["profile.qr"]
        tap(qr)
        require(app.buttons["profile.qr.image"])
        capture(app, "trial-83-profile-qr", anchor: app.buttons["profile.qr.scan"])
        tap(app.buttons["profile.qr.close"])
        XCTAssertTrue(app.buttons["profile.qr.scan"].waitForNonExistence(timeout: 8))
        require(qr)
        let settings = app.buttons["设置"]
        let messages = app.buttons["settings.messages"]
        tap(settings)
        requirePage(app, "设置")
        require(app.buttons["settings.identity"])
        capture(app, "trial-49-settings", anchor: messages)
        tap(messages)
        requirePage(app, "消息与订阅偏好")
        let urgent = app.descendants(matching: .any).matching(identifier: "message.preferences.urgent").firstMatch
        capture(app, "trial-50-subscriptions", anchor: urgent)
        back(app, "消息与订阅偏好", returningTo: messages)
        back(app, "设置", returningTo: app.buttons["trial.identities"])

        let shelf = app.buttons["我的收藏"]
        tap(shelf)
        requirePage(app, "我的收藏")
        require(app.buttons["saved.discussions"])
        let post = app.buttons["collection.post.108"]
        require(post)
        capture(app, "trial-53-collection", anchor: post)
        back(app, "我的收藏", returningTo: shelf)
        let history = app.buttons["浏览历史"]
        tap(history)
        requirePage(app, "浏览历史")
        let recent = app.buttons.matching(identifier: "history.item.闲置").firstMatch
        require(recent)
        require(app.buttons.matching(identifier: "history.item.PO").firstMatch)
        require(app.buttons.matching(identifier: "history.item.兴趣圈").firstMatch)
        capture(app, "trial-54-history", anchor: recent)
        back(app, "浏览历史", returningTo: history)

        let passport = app.buttons["profile.passport"]
        tap(passport)
        requirePage(app, "我的名片")
        let preferences = app.buttons["passport.preferences"]
        let record = app.buttons["passport.calendar"]
        requireEnabled(preferences)
        require(record)
        capture(app, "trial-51-passport", anchor: record)
        tap(preferences)
        requirePage(app, "展示设置")
        let level = app.descendants(matching: .any).matching(identifier: "passport.level").firstMatch
        capture(app, "trial-52-display", anchor: level)
        checkDisplaySwitch(app, control: level)
        back(app, "展示设置", returningTo: record)
        let badge = app.buttons["passport.pin.DAWN"]
        revealDetail(app, badge)
        tap(badge)
        let badgeName = app.descendants(matching: .any).matching(identifier: "passport.pin.name").firstMatch
        require(badgeName)
        XCTAssertTrue(badgeName.label.contains("初见"))
        capture(app, "trial-64-pin", anchor: badgeName)
        tap(app.buttons["passport.badge.close"])
        XCTAssertTrue(badgeName.waitForNonExistence(timeout: 8))
        back(app, "我的名片", returningTo: passport)
        requireOwnerMarks(app)
    }

    @MainActor
    func testPersonalCampusJourney() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let school = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                      "campus.school", "青岚大学")).firstMatch
        require(school)
        let firstPost = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "图二你下来")).firstMatch
        require(firstPost)
        XCTAssertTrue(app.buttons["campus.timetable"].isHittable)
        requireMarks(app, inRoom:false)
        capture(app, "trial-01-home", anchor: firstPost)
        checkPost(app, school: school)
        checkLostItemAndSearch(app, school: school)
        tap(app.buttons["campus.timetable"])
        require(app.navigationBars["课程表"])
        require(app.buttons["course.week"])
        let rail = app.buttons.matching(identifier:"course.rail.day.1")
        require(rail.firstMatch)
        guard let monday = rail.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            XCTFail("找不到当前周可选的周一")
            return
        }
        if !monday.isSelected { tap(monday) }
        let entries = app.descendants(matching:.any)
            .matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label CONTAINS %@", "course.grid.", "中国近现代史纲要"))
        require(entries.firstMatch)
        guard let history = entries.allElementsBoundByIndex.first(where: { $0.frame.intersects(app.frame) }) else {
            XCTFail("课表没有把周一的中国近现代史纲要展示在可见区域")
            return
        }
        capture(app, "trial-09-timetable", anchor:history)
        let gridID = history.identifier
        tap(history)
        let course = app.navigationBars["课程详情"]
        require(course)
        XCTAssertLessThan(course.frame.minY - app.frame.minY, 80)
        capture(app, "trial-16-course", anchor: app.descendants(matching:.any).matching(identifier:"course.info.name").firstMatch)
        tap(course.buttons["关闭"])
        XCTAssertTrue(course.waitForNonExistence(timeout:8))
        tap(app.buttons["course.week"])
        let picker = app.navigationBars["选择教学周"]
        require(picker)
        XCTAssertLessThan(picker.frame.minY - app.frame.minY, 80)
        capture(app, "trial-17-weeks", anchor: picker)
        tap(picker.buttons["取消"])
        XCTAssertTrue(picker.waitForNonExistence(timeout:8))
        _studySchedule(app,gridID:gridID)
        back(app, "课程表", returningTo: school)
        checkExplore(app)
        checkConversations(app)

        tap(app.tabBars.buttons["我的"])
        requireProfile(app, id: 1, name: "zzy")
        let invitation = button(app, containing: "任职邀请")
        require(invitation)
        XCTAssertFalse(button(app, containing: "工作台").exists)
        requireOwnerMarks(app)
        capture(app, "trial-02-profile", anchor: invitation)
        checkPersonalPages(app)
        tap(app.buttons["profile.edit"])
        capture(app, "trial-18-edit", anchor: app.navigationBars["编辑资料"])
        back(app, "编辑资料", returningTo: app.buttons["trial.identities"])
        openSelector(app)
        capture(app, "trial-03-identities", anchor: app.buttons["trial.choose.1"])

        choose(app, id: 9, name: "佳佳")
        let reviewer = button(app, containing: "表白墙工作台")
        require(reviewer)
        require(app.buttons["审来信"])
        XCTAssertFalse(button(app, containing: "社团工作台").exists)
        XCTAssertFalse(invitation.exists)
        capture(app, "trial-04-reviewer", anchor: reviewer)
        tap(app.buttons["审来信"])
        require(app.navigationBars["表白墙审核"])
        let claim = app.buttons["领取"].firstMatch
        require(claim)
        XCTAssertTrue(claim.isHittable)
        XCTAssertFalse(app.staticTexts["给深夜还亮着的那扇窗"].exists)
        capture(app, "trial-05-letters", anchor: claim)
        back(app, "表白墙审核", returningTo: app.buttons["trial.identities"])

        tap(app.tabBars.buttons["探索"])
        let mailbox = app.buttons["explore.letters"]
        tap(mailbox)
        let reviewLink = app.navigationBars["表白墙"].buttons["审核"]
        tap(reviewLink)
        require(claim)
        back(app, "表白墙审核", returningTo: reviewLink)
        back(app, "表白墙", returningTo: mailbox)
        tap(app.tabBars.buttons["我的"])
        require(reviewer)
        openSelector(app)
        choose(app, id: 6, name: "周骏")
        let leader = button(app, containing: "社团工作台")
        require(leader)
        require(app.buttons["审报名"])
        XCTAssertFalse(reviewer.exists)
        capture(app, "trial-06-leader", anchor: leader)
        tap(leader)
        require(app.navigationBars["社团工作台"])
        let club = button(app, containing: "代码研习社")
        require(club)
        XCTAssertFalse(button(app, containing: "表白墙审核").exists)
        XCTAssertFalse(button(app, containing: "身份核验").exists)
        capture(app, "trial-07-club", anchor: club)
        tap(app.buttons["duty.letter.read"])
        checkAppointment(app, position: "社团会长")
        requirePage(app, "社团工作台")
        _studyClub(app)
        back(app, "社团工作台", returningTo: app.buttons["trial.identities"])

        openSelector(app)
        choose(app, id: 1, name: "zzy")
        require(invitation)
        XCTAssertFalse(leader.exists)
        XCTAssertFalse(reviewer.exists)
        openSelector(app)
        tap(app.buttons["trial.service"])
        let service = app.navigationBars["连接校园"]
        requirePage(app,"连接校园")
        capture(app, "trial-08-service", anchor: service)
        let address = app.textFields["trial.endpoint"]
        tap(address)
        address.typeText("http://127.0.0.1:1")
        dismissTyping(app, on: app.buttons["trial.testConnection"])
        tap(app.buttons["trial.testConnection"])
        require(app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@", "地址无效")).firstMatch)
        XCTAssertFalse(app.buttons["trial.connect"].exists)

        // Relaunch from local storage in the actual application's dark appearance.
        // The recommendation order may change after visible posts were seen.
        app.terminate()
        app.launchArguments += ["-campus.interface.appearance", "dark"]
        app.launch()
        require(school)
        let entry = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@",
            "分钟前", "小时前", "刚刚", "昨天")).firstMatch
        require(entry)
        capture(app,"trial-10-dark",anchor:entry)
        let publishTab = app.tabBars.buttons["发布"]
        tap(publishTab)
        let cancelPublish = app.buttons["取消发布"]
        require(cancelPublish)
        require(app.descendants(matching: .any).matching(identifier: "publish.heading").firstMatch)
        XCTAssertFalse(school.exists && school.isHittable, "发布时底层校名不能接管点按")
        require(app.buttons["publish.post"])
        require(app.buttons["失物招领"])
        XCTAssertFalse(app.buttons["圈内话题"].exists)
        let letterTile = app.buttons["publish.letter"]
        require(letterTile)
        XCTAssertEqual(letterTile.label, "表白墙")
        XCTAssertTrue(letterTile.isHittable)
        capture(app, "trial-61-publish-dark", anchor: letterTile)
        tap(cancelPublish)
        XCTAssertTrue(cancelPublish.waitForNonExistence(timeout: 8))
        require(school)
        XCTAssertTrue(app.tabBars.buttons["校园"].isSelected)
        XCTAssertFalse(publishTab.isSelected)
        tap(school)
        require(app.buttons["trial.choose.1"])
        choose(app, id: 9, name: "佳佳", onHome:true)
        tap(app.tabBars.buttons["我的"])
        requireProfile(app,id:9,name:"佳佳")
        require(button(app, containing:"表白墙工作台"))
        tap(app.buttons["设置"])
        requirePage(app, "设置")
        capture(app, "trial-62-settings-dark", anchor: app.buttons["settings.messages"])
        back(app, "设置", returningTo: app.buttons["trial.identities"])
        openSelector(app)
        // Keep the active reviewer at the top while inspecting students without
        // a desk. The light screenshot already shows the unfiltered roster.
        tap(app.buttons["普通同学"])
        XCTAssertTrue(app.buttons["trial.choose.6"].waitForNonExistence(timeout:8))
        for id in 12...18 { require(app.buttons["trial.choose.\(id)"]) }
        require(app.buttons["trial.choose.1"])
        capture(app,"trial-23-identities-dark",anchor:app.buttons["trial.choose.9"])
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.003, dy: 0.51))
        edge.press(forDuration: 0.06, thenDragTo:app.coordinate(withNormalizedOffset: CGVector(dx: 0.89, dy: 0.51)))
        XCTAssertTrue(app.navigationBars["切换身份"].waitForNonExistence(timeout: 8))
        requireProfile(app, id:9, name:"佳佳")
        tap(app.buttons["审来信"])
        requirePage(app,"表白墙审核")
        capture(app,"trial-24-letters-dark",anchor:app.buttons["领取"].firstMatch)

        // Only extend the original journey after its last frame. The original
        // member can reopen the photography group without joining or sending.
        back(app,"表白墙审核",returningTo:app.buttons["trial.identities"])
        openSelector(app)
        choose(app,id:1,name:"zzy")
        checkDarkRoom(app)

        app.terminate()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN",
                               "-campus.interface.appearance","light"]
        app.launch()
        require(school)
        checkChatKeyboard(app)

        // Scroll a fresh student's feed. Seen markers and browsing history
        // belong to this identity, never to the original light/dark journey.
        tap(app.tabBars.buttons["我的"])
        requireProfile(app,id:1,name:"zzy")
        checkContentDesk(app)
        openSelector(app)
        choose(app,id:11,name:"陈卓")
        app.terminate()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN",
                               "-campus.interface.appearance","light"]
        app.launch()
        checkMoments(app,school:school)
        checkPublish(app)
        checkAnonymousSubmission(app)
        checkDailyReceipt(app)
    }
}
#endif
