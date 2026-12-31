import XCTest

#if DEBUG && targetEnvironment(simulator)
private extension XCUIElement {
    // XCTest normally polls after about one second, even for an already
    // visible element. Keep the full timeout for things still being loaded.
    @MainActor
    func availableInTour(within timeout: TimeInterval) -> Bool {
        exists || waitForExistence(timeout:timeout)
    }
}

/// Installed only in a temporary UI-test target. Every action uses the app's
/// own navigation, synthetic campus data and the simulator's normal animation speed.
final class TrialMotionTests: XCTestCase {
    @MainActor
    private func press(_ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard control.availableInTour(within: 12) else {
            XCTFail("找不到录屏操作入口 \(control)", file:file, line:line)
            return
        }
        if !control.isHittable {
            let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"hittable == true"), object:control)
            guard XCTWaiter.wait(for:[ready],timeout:6) == .completed else {
                XCTFail("入口暂时不可点击 \(control)", file:file, line:line)
                return
            }
        }
        control.tap()
    }

    @MainActor
    private func showStudentMarks(_ app: XCUIApplication, inRoom: Bool) {
        let elements = app.descendants(matching:.any)
        let badge = inRoom ? "room.author.QY102" : "student.pin.QY102.pin_luna_tiny"
        let mark = elements.matching(NSPredicate(format:"identifier == %@ AND label CONTAINS %@",
                                                 badge, "满月签到徽章")).firstMatch
        XCTAssertTrue(mark.availableInTour(within:8))
        XCTAssertTrue(mark.frame.intersects(app.frame))
        let grade = inRoom ? mark : elements.matching(identifier:"student.level.QY102").firstMatch
        if !inRoom {
            XCTAssertTrue(grade.availableInTour(within:8))
            XCTAssertTrue(grade.frame.intersects(app.frame))
        }
        XCTAssertTrue(grade.label.filter { !$0.isWhitespace }.contains("等级4"))
        if inRoom {
            XCTAssertTrue(mark.label.contains("群主"))
            Thread.sleep(forTimeInterval:0.8)
        }
    }

    @MainActor
    private func findGroupFile(_ app: XCUIApplication) {
        press(app.buttons["搜索群消息"])
        let history = app.navigationBars["聊天记录"]
        XCTAssertTrue(history.availableInTour(within:8))
        let files = app.buttons["文件"].firstMatch
        press(files)
        XCTAssertTrue(files.isSelected)
        let attachment = app.buttons["group.history.attachment"].firstMatch
        XCTAssertTrue(attachment.availableInTour(within:8))
        let field = app.textFields["搜索消息或文件名"]
        press(attachment)
        verifyGroupPreview(app, route:"未输入")
        XCTAssertTrue(history.availableInTour(within:8))
        XCTAssertTrue(attachment.availableInTour(within:8))
        XCTAssertTrue(files.isSelected)
        press(field)
        field.typeText("pdf")
        let empty = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "没有匹配的群消息")).firstMatch
        XCTAssertTrue(empty.availableInTour(within:8))
        XCTAssertFalse(attachment.exists)
        // Both routes must work with a single back tap. The second trip is
        // a new search, not a retry of the first return gesture.
        for submit in [false, true] {
            press(app.buttons["清空搜索"])
            press(field)
            field.typeText(submit ? "md\n" : "md")
            if submit {
                XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:8))
            } else {
                XCTAssertTrue(app.keyboards.firstMatch.availableInTour(within:8))
            }
            XCTAssertEqual(field.value as? String, "md")
            press(attachment)
            verifyGroupPreview(app, route:submit ? "搜索键" : "键盘可见")
            XCTAssertTrue(history.availableInTour(within:8))
            XCTAssertTrue(field.availableInTour(within:8))
            XCTAssertEqual(field.value as? String, "md")
            XCTAssertTrue(files.isSelected)
            // Returning revalidates the authorized result set, including
            // the normal 320 ms debounce for a nonempty query.
            XCTAssertTrue(attachment.availableInTour(within:8))
            let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"hittable == true"), object:attachment)
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:6), .completed)
        }
        press(history.buttons.firstMatch)
        XCTAssertTrue(history.waitForNonExistence(timeout:8))
    }

    @MainActor
    private func verifyGroupPreview(_ app: XCUIApplication, route: String) {
        let preview = app.navigationBars["周六摄影路线.md"]
        XCTAssertTrue(preview.availableInTour(within:8))
        // The following words are present only in the downloaded file body.
        let body = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@ OR value CONTAINS %@", "银杏道拍人像", "银杏道拍人像")).firstMatch
        XCTAssertTrue(body.availableInTour(within:8))
        XCTAssertTrue(body.frame.intersects(app.frame))
        Thread.sleep(forTimeInterval:0.8)
        let back = preview.buttons.firstMatch
        let keyboard = app.keyboards.firstMatch
        let before = keyboard.exists
        let target = back.frame
        press(back)
        guard preview.waitForNonExistence(timeout:8) else {
            let history = app.navigationBars["聊天记录"]
            let field = app.textFields["搜索消息或文件名"]
            let visible = history.exists && history.isHittable
            let active = field.exists && field.isHittable
            let hittable = back.exists && back.isHittable
            XCTFail("\(route)返回。历史 \(visible)，输入 \(active)，键盘 \(before)→\(keyboard.exists)，正文 \(body.exists)，返回 \(hittable) \(target)")
            return
        }
        XCTAssertFalse(body.exists)
    }

    @MainActor
    private func edgeBack(_ app: XCUIApplication, from title: String, cancelAtFirst: Bool = false) {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.availableInTour(within:8))
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.003,dy:0.53))
        let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.89,dy:0.53))
        if cancelAtFirst {
            // Hold a short drag still before release so momentum cannot turn
            // the cancellation into a completed pop on a high-refresh screen.
            start.press(forDuration:0.05, thenDragTo:start.withOffset(CGVector(dx:app.frame.width * 0.15,dy:0)),
                        withVelocity:.slow, thenHoldForDuration:0.25)
            XCTAssertTrue(bar.exists)
            XCTAssertTrue(app.buttons["trial.choose.9"].isSelected)
            XCTAssertFalse(app.tabBars.buttons["我的"].exists && app.tabBars.buttons["我的"].isHittable)
        }
        start.press(forDuration:0.07,thenDragTo:end)
        XCTAssertTrue(bar.waitForNonExistence(timeout:8))
    }

    @MainActor
    private func showPhotoPair(_ app: XCUIApplication) {
        let tab = app.tabBars.buttons["校园"]
        XCTAssertTrue(tab.availableInTour(within:8))
        XCTAssertTrue(tab.isSelected)
        let title = app.buttons["campus.post.119"]
        let left = app.buttons["campus.post.119.photo.0"]
        let right = app.buttons["campus.post.119.photo.1"]
        let comments = app.buttons["campus.post.119.comments"]
        let frame = app.frame
        // Do this before opening any details. Restoring the feed after a
        // detail can move a seen item. Never drag down to refresh here.
        for _ in 0..<4 {
            let measured = title.exists && title.frame.height > 0
            let top = measured ? title.frame.minY - frame.minY : frame.height
            if measured && top < frame.height * 0.44 && title.isHittable &&
                comments.exists && comments.frame.maxY <= tab.frame.minY && comments.isHittable { break }
            let distance = min(frame.height * 0.36,top - frame.height * 0.25)
            guard distance > 20 else { break }
            let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.56,dy:0.72))
            start.press(forDuration:0.05,thenDragTo:start.withOffset(CGVector(dx:0,dy:-distance)),
                        withVelocity:.slow,thenHoldForDuration:0.18)
        }
        XCTAssertTrue(title.availableInTour(within:8))
        XCTAssertTrue(title.label.contains("从来没往湖对面走过"))
        XCTAssertTrue(title.isHittable && left.isHittable && right.isHittable && comments.isHittable)
        XCTAssertLessThanOrEqual(left.frame.maxX,right.frame.minX + 1)
        XCTAssertEqual(left.frame.midY,right.frame.midY,accuracy:2)
        XCTAssertEqual(comments.value as? String,"2")
        press(tab) // The native re-selection should return to the top.
    }

    @MainActor
    private func showPublish(_ app: XCUIApplication) {
        let explore = app.tabBars.buttons["探索"]
        press(explore)
        let market = app.buttons["explore.service_market"]
        XCTAssertTrue(market.availableInTour(within:8))
        XCTAssertTrue(explore.isSelected)
        let publish = app.tabBars.buttons["发布"]
        press(publish)
        let cancel = app.buttons["取消发布"]
        XCTAssertTrue(cancel.availableInTour(within:8))
        XCTAssertTrue(app.buttons["发 PO"].isHittable && app.buttons["圈内话题"].isHittable)
        press(app.buttons["校园互助"])
        XCTAssertTrue(app.buttons["找搭子"].availableInTour(within:6))
        press(cancel)
        XCTAssertTrue(cancel.waitForNonExistence(timeout:8))
        XCTAssertTrue(market.availableInTour(within:8))
        XCTAssertTrue(explore.isSelected && !publish.isSelected)
    }

    @MainActor
    private func showFilters(_ app: XCUIApplication) {
        press(app.buttons["筛选与排序"])
        let filter = app.navigationBars["筛选与排序"]
        XCTAssertTrue(filter.availableInTour(within:8))
        let low = app.buttons["低价优先"]
        press(low)
        XCTAssertTrue(low.isSelected)
        let free = app.switches["只看免费赠送"].firstMatch
        XCTAssertTrue(free.availableInTour(within:8))
        XCTAssertTrue(free.isHittable)
        XCTAssertEqual(free.value as? String,"0")
        // SwiftUI may expose either the switch itself or the full labelled
        // row. Hit the switch near the trailing edge in both representations.
        let dx = max(0.5,1 - 27 / max(1,free.frame.width))
        free.coordinate(withNormalizedOffset:CGVector(dx:dx,dy:0.5)).tap()
        XCTAssertEqual(free.value as? String,"1")
        press(filter.buttons["取消"])
        XCTAssertTrue(filter.waitForNonExistence(timeout:8))
    }

    @MainActor
    func testCampusMotion() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN",
                               "-campus.interface.appearance","light"]
        app.launch()
        let school = app.buttons["campus.school"]
        XCTAssertTrue(school.availableInTour(within:12))
        XCTAssertTrue(school.label.contains("青岚大学"))
        XCTAssertFalse(app.buttons["campus.guest.school"].exists)
        XCTAssertTrue(app.state == .runningForeground && !app.alerts.firstMatch.exists)
        let first = app.buttons["campus.post.111"]
        XCTAssertTrue(first.availableInTour(within:10))
        showStudentMarks(app, inRoom:false)
        Thread.sleep(forTimeInterval:1.2)
        showPhotoPair(app)
        press(first)
        let expand = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "展开 2 条回复")).firstMatch
        press(expand)
        let reply = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "它只接受小鱼干交卷")).firstMatch
        XCTAssertTrue(reply.availableInTour(within:8))
        press(app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "收起回复")).firstMatch)
        edgeBack(app,from:"PO 详情")
        press(app.buttons["校园墙"].firstMatch)
        XCTAssertTrue(app.buttons["求助"].availableInTour(within:8))
        press(app.buttons["推荐"].firstMatch)
        XCTAssertTrue(app.buttons["推荐"].firstMatch.isSelected)
        press(app.buttons["campus.timetable"])
        let rail = app.buttons.matching(identifier:"course.rail.day.1")
        XCTAssertTrue(rail.firstMatch.availableInTour(within:8))
        guard let monday = rail.allElementsBoundByIndex.first(where:{ $0.isHittable }) else {
            XCTFail("当前周的周一不在可见窗口")
            return
        }
        if !monday.isSelected { press(monday) }
        let cells = app.descendants(matching:.any).matching(NSPredicate(format:
            "identifier BEGINSWITH %@ AND label CONTAINS %@","course.grid.","中国近现代史纲要"))
        XCTAssertTrue(cells.firstMatch.availableInTour(within:8))
        guard let history = cells.allElementsBoundByIndex.first(where:{ $0.frame.intersects(app.frame) }) else {
            XCTFail("未找到本周课程")
            return
        }
        press(history)
        press(app.navigationBars["课程详情"].buttons["关闭"])
        press(app.navigationBars["课程表"].buttons.firstMatch)
        showPublish(app)
        press(app.buttons["explore.letters"])
        let wall = app.navigationBars["表白墙"]
        XCTAssertTrue(wall.availableInTour(within:8))
        let letter = app.descendants(matching:.any)
            .matching(NSPredicate(format:"label CONTAINS %@", "致艺术楼门口的蓝伞同学")).firstMatch
        XCTAssertTrue(letter.availableInTour(within:8))
        XCTAssertTrue(letter.frame.intersects(app.frame))
        XCTAssertFalse(wall.buttons["审核"].exists)
        press(wall.buttons.firstMatch)
        XCTAssertTrue(wall.waitForNonExistence(timeout:8))
        press(app.buttons["explore.service_market"])
        showFilters(app)
        press(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "market.listing.")).firstMatch)
        let name = app.descendants(matching:.any).matching(identifier:"market.product.name").firstMatch
        XCTAssertTrue(name.availableInTour(within:10))
        press(app.navigationBars["物品详情"].buttons.firstMatch)
        press(app.navigationBars["跳蚤市场"].buttons.firstMatch)
        press(app.buttons["explore.service_circle"])
        let circle = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "circle.entry.")).firstMatch
        XCTAssertTrue(circle.availableInTour(within:10))
        press(app.navigationBars["兴趣圈"].buttons.firstMatch)
        press(app.tabBars.buttons["消息"])
        press(app.buttons["只看未读"])
        press(app.buttons["inbox.category.通知"])
        press(app.buttons["inbox.category.会话"])
        press(app.buttons["查看全部会话"])
        press(app.buttons["inbox.direct.881"])
        let book = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@", "高数上下册")).firstMatch
        XCTAssertTrue(book.availableInTour(within:10))
        let inquiry = app.buttons["direct.inquiry.891"]
        XCTAssertTrue(inquiry.availableInTour(within:8))
        XCTAssertFalse(app.buttons["direct.inquiry.892"].exists)
        press(app.buttons["direct.reply.892"])
        let context = app.navigationBars["前后消息"]
        XCTAssertTrue(context.availableInTour(within:8))
        XCTAssertTrue(book.availableInTour(within:8))
        press(context.buttons["定位原消息"])
        let originalText = "你的高数还在吗？想连错题本一起收。"
        let original = app.descendants(matching:.any).matching(NSPredicate(
            format:"label == %@ OR value == %@",originalText,originalText)).firstMatch
        XCTAssertTrue(original.availableInTour(within:8))
        XCTAssertTrue(original.frame.intersects(app.frame))
        press(context.buttons["关闭"])
        XCTAssertTrue(context.waitForNonExistence(timeout:8))
        XCTAssertTrue(inquiry.availableInTour(within:8))
        press(app.navigationBars["小满同学"].buttons.firstMatch)
        press(app.buttons["inbox.room.861"])
        let route = app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "周六摄影路线")).firstMatch
        XCTAssertTrue(route.availableInTour(within:8))
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(
            format:"label CONTAINS %@", "那我带三脚架")).firstMatch.availableInTour(within:8))
        showStudentMarks(app, inRoom:true)
        findGroupFile(app)
        press(app.navigationBars.firstMatch.buttons.firstMatch)
        XCTAssertTrue(app.buttons["inbox.direct.881"].availableInTour(within:8))
        press(app.tabBars.buttons["我的"])
        press(app.buttons["trial.identities"])
        let reviewer = app.buttons["trial.choose.9"]
        XCTAssertTrue(reviewer.availableInTour(within:8))
        press(app.buttons["普通同学"].firstMatch)
        XCTAssertTrue(reviewer.waitForNonExistence(timeout:6))
        let staff = app.buttons["有工作台"].firstMatch
        press(staff)
        XCTAssertTrue(staff.isSelected)
        press(reviewer)
        XCTAssertTrue(app.staticTexts["UID QY109"].availableInTour(within:8))
        press(app.buttons["审来信"])
        XCTAssertTrue(app.buttons["领取"].firstMatch.availableInTour(within:12))
        for restricted in ["给深夜还亮着的那扇窗", "那晚我抱着电脑走出实验楼"] {
            let text = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",restricted))
            XCTAssertFalse(text.firstMatch.exists)
        }
        Thread.sleep(forTimeInterval:1.25)
        edgeBack(app,from:"表白墙审核")
        press(app.buttons["trial.identities"])
        edgeBack(app,from:"切换身份",cancelAtFirst:true)
        XCTAssertTrue(app.buttons["审来信"].availableInTour(within:8))
        Thread.sleep(forTimeInterval:0.85)
    }
}
#endif
