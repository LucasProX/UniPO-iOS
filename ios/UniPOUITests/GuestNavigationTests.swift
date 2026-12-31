import XCTest

#if DEBUG && targetEnvironment(simulator)
final class GuestNavigationTests: XCTestCase {
    @MainActor
    private func launchGuest(appearance: String = "system", largeText: Bool = false, fixtures: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.unipo.uitests.guest")
        app.launchArguments = [
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
            "-campus.interface.appearance", appearance,
            "-UIPreferredContentSizeCategoryName", largeText ? "UICTContentSizeCategoryAccessibilityL" : "UICTContentSizeCategoryL"
        ]
        if fixtures { app.launchArguments.append("-UniPOGuestFixtures") }
        app.launch()
        let guest = app.buttons["campus.guest.school"]
        XCTAssertTrue(guest.waitForExistence(timeout: 12), "仅允许访客页面留图")
        XCTAssertTrue(guest.label.contains("选择大学"))
        XCTAssertFalse(app.buttons["campus.school"].exists)
        XCTAssertTrue(app.buttons["campus.timetable"].isHittable)
        XCTAssertEqual(app.staticTexts["guest.fixture"].exists, fixtures)
        return app
    }

    @MainActor
    private func requireVisible(_ app: XCUIApplication, _ labels: [String],
                                file: StaticString = #filePath, line: UInt = #line) {
        for text in labels {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            guard row.waitForExistence(timeout: 6), row.label.contains(text), row.frame.intersects(app.frame) else {
                XCTFail("访客页面未显示预期内容 " + text, file: file, line: line)
                return
            }
        }
    }

    /// Restrict every capture to the isolated guest host, ignoring system UI.
    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        guard app.state == .runningForeground, !app.alerts.firstMatch.exists,
              !app.keyboards.firstMatch.exists, !app.buttons["campus.school"].exists,
              !app.staticTexts["访客测试环境未隔离，停止启动"].exists else {
            XCTFail("访客页面未就绪，跳过截图")
            return
        }
        let attachment = XCTAttachment(data: app.screenshot().pngRepresentation,
                                       uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 6), "Missing \(element)", file: file, line: line)
        element.tap()
    }

    @MainActor
    private func openExplore(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["探索"])
        XCTAssertTrue(app.buttons["explore.service_market"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testHomeDoorsAndWallReturn() {
        let app = launchGuest(fixtures: true)
        XCTAssertTrue(app.buttons["校园墙"].isHittable)
        XCTAssertTrue(app.tabBars.buttons["探索"].isHittable)
        XCTAssertTrue(app.buttons["campus.editProfile"].isHittable)
        XCTAssertFalse(app.buttons["explore.service_market"].exists)
        requireVisible(app, ["图书馆门口的橘猫也来占座了", "第一份实习，我把课设写进了简历"])
        capture(app, "UniPOGuest01Home")
        tap(app.buttons["校园墙"])
        XCTAssertTrue(app.buttons["日常"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["校园墙"].isSelected)
        tap(app.buttons["求助"])
        XCTAssertTrue(app.buttons["求助"].isSelected)
        XCTAssertFalse(app.buttons["wall.letters"].exists)
        requireVisible(app, ["今晚能借个相机三脚架吗？", "大一能报名这次四级吗？"])
        capture(app, "UniPOGuest02Wall")
        tap(app.buttons["推荐"])
        XCTAssertTrue(app.buttons["campus.timetable"].isHittable)
        openExplore(app)
        XCTAssertFalse(app.buttons["explore.service_schedule"].exists)
        XCTAssertFalse(app.buttons["explore.service_poll"].exists)
        tap(app.buttons["explore.letters"])
        let mail = app.navigationBars["表白墙"]
        XCTAssertTrue(mail.waitForExistence(timeout:6))
        tap(mail.buttons.firstMatch)
        tap(app.tabBars.buttons["校园"])
        XCTAssertTrue(app.buttons["campus.timetable"].waitForExistence(timeout:6))
    }

    @MainActor
    func testActivityAndGuestCampusGate() {
        let app = launchGuest(fixtures: true)
        openExplore(app)
        tap(app.buttons["explore.service_events"])
        let activities = app.navigationBars["校园活动"]
        XCTAssertTrue(activities.waitForExistence(timeout: 6))
        let all = app.buttons["activity.tab.recommend"]
        let week = app.buttons["activity.tab.week"]
        XCTAssertTrue(all.waitForExistence(timeout: 6))
        XCTAssertTrue(all.isSelected)
        XCTAssertEqual(week.label, "近 7 天")
        XCTAssertFalse(app.buttons["activity.tab.upcoming"].exists)
        XCTAssertFalse(app.buttons["activity.tab.history"].exists)
        XCTAssertFalse(app.buttons["activity.tab.organized"].exists)
        tap(week)
        XCTAssertTrue(week.isSelected)
        XCTAssertFalse(all.isSelected)
        tap(all)
        XCTAssertTrue(all.isSelected)
        requireVisible(app, ["晚风里的吉他音乐会", "用 C++ 写一个小游戏", "本机样例"])
        capture(app, "UniPOGuest03Activities")
        let field = app.textFields["activity.keyword"]
        let category = app.buttons["activity.category"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertGreaterThanOrEqual(category.frame.height, 44)
        tap(category)
        tap(app.buttons["讲座"])
        XCTAssertEqual(category.value as? String, "讲座")
        tap(field)
        field.typeText("C++")
        tap(week)
        XCTAssertEqual(field.value as? String, "C++")
        XCTAssertEqual(category.value as? String, "讲座")
        tap(app.buttons["清空搜索"])
        XCTAssertFalse(app.buttons["清空搜索"].exists)
        tap(category)
        tap(app.buttons["全部类型"])
        XCTAssertEqual(category.value as? String, "全部类型")
        tap(activities.buttons.firstMatch)
        tap(app.buttons["校园共建"])
        XCTAssertTrue(app.staticTexts["登录后查看本校内容"].waitForExistence(timeout: 6))
        capture(app, "UniPOGuest04Campus")
        tap(app.navigationBars["校园共建"].buttons.firstMatch)
        tap(app.tabBars.buttons["校园"])
        XCTAssertTrue(app.buttons["campus.guest.school"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testLargeTypeGuestActivityReturnsToSelectedTab() {
        let app = launchGuest(appearance: "dark", largeText: true)
        openExplore(app)
        tap(app.buttons["explore.service_events"])
        let week = app.buttons["activity.tab.week"]
        tap(week)
        XCTAssertTrue(week.isSelected)
        tap(app.navigationBars["校园活动"].buttons.firstMatch)
        XCTAssertTrue(app.tabBars.buttons["探索"].isSelected)
        tap(app.tabBars.buttons["校园"])
        XCTAssertTrue(app.tabBars.buttons["校园"].isSelected)
        XCTAssertTrue(app.buttons["campus.editProfile"].isHittable)
        XCTAssertTrue(app.buttons["campus.timetable"].isHittable)
    }

    @MainActor
    func testSearchAndCalculateRequiredExamScore() {
        let app = launchGuest()
        openExplore(app)
        tap(app.buttons["explore.service_tools"])
        let search = app.textFields["tools.query"]
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        capture(app, "UniPOGuest05Tools")
        tap(search)
        search.typeText("GPA")
        XCTAssertEqual(search.value as? String, "GPA")
        XCTAssertTrue(app.buttons["tool.open.grades"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["tool.open.target"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["tool.open.photosPDF"].waitForNonExistence(timeout: 6))
        tap(app.buttons["tool.open.target"])
        for (id, value) in [("exam.coursework", "90"), ("exam.weight", "60"), ("exam.goal", "84")] {
            let field = app.textFields[id]
            tap(field)
            field.typeText(value)
        }
        let done = app.buttons["收起键盘"]
        if done.exists && done.isHittable { done.tap() }
        let score = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "期末至少需要 80 分"))
        XCTAssertTrue(score.firstMatch.waitForExistence(timeout: 6))
        tap(app.navigationBars["目标成绩"].buttons.firstMatch)
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        XCTAssertEqual(search.value as? String, "GPA")
        tap(app.buttons["tools.privacy"])
        tap(app.navigationBars["关于工具"].buttons.firstMatch)
        tap(app.navigationBars["工具箱"].buttons.firstMatch)
        XCTAssertTrue(app.buttons["explore.service_tools"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testGuestGrowthMapCanBeClosedWithoutLogin() {
        let app = launchGuest()
        openExplore(app)
        tap(app.buttons["explore.service_growth"])
        let map = app.buttons["study.guides"]
        XCTAssertTrue(map.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["study.preview.cet4"].waitForExistence(timeout: 6))
        capture(app, "UniPOGuest06Growth")
        tap(app.buttons["study.preview.cet4"])
        let guide = app.navigationBars["英语四级"]
        XCTAssertTrue(guide.waitForExistence(timeout: 6))
        requireVisible(app, ["通用资料，未核实本校办理条件"])
        tap(guide.buttons.firstMatch)
        XCTAssertTrue(app.navigationBars["成长地图"].waitForExistence(timeout: 6))
        tap(map)
        let library = app.navigationBars["成长指南"]
        XCTAssertTrue(library.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["study.guide.arrival"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["本机指南暂时不可用"].exists)
        capture(app, "UniPOGuest07GrowthMap")
        tap(library.buttons.firstMatch)
        tap(app.navigationBars["成长地图"].buttons.firstMatch)
        tap(app.tabBars.buttons["校园"])
        XCTAssertTrue(app.buttons["campus.guest.school"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testDockTargetsAndCancelledThenCompletedBackGesture() {
        let app = launchGuest(appearance: "dark", largeText: true)
        openExplore(app)
        for item in ["校园", "探索", "发布", "消息", "我的"] {
            let button = app.tabBars.buttons[item]
            XCTAssertTrue(button.isHittable, item)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, item)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, item)
            XCTAssertEqual(button.isSelected, item == "探索", item)
        }
        for gated in ["发布", "消息", "我的"] {
            let destination = app.tabBars.buttons[gated]
            tap(destination)
            let cancel = app.buttons["login.back"]
            XCTAssertTrue(cancel.waitForExistence(timeout: 8))
            tap(cancel)
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 8))
            XCTAssertTrue(app.buttons["explore.service_growth"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.tabBars.buttons["探索"].isSelected)
            XCTAssertFalse(destination.isSelected)
            XCTAssertFalse(app.buttons["取消发布"].exists)
        }
        tap(app.buttons["explore.service_growth"])
        tap(app.buttons["study.guides"])
        let library = app.navigationBars["成长指南"]
        XCTAssertTrue(library.waitForExistence(timeout: 6))
        // Anchor to the presented sheet's leading edge, which can be inset on newer systems.
        let start = library.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: 120))
        let width = library.frame.width
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: width * 0.15, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.25)
        XCTAssertTrue(library.exists)
        XCTAssertTrue(app.buttons["study.guide.arrival"].waitForExistence(timeout: 6))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: width * 0.8, dy: 0)))
        let growth = app.navigationBars["成长地图"]
        XCTAssertTrue(growth.waitForExistence(timeout: 6))
        XCTAssertTrue(library.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["study.guides"].waitForExistence(timeout: 6))
        tap(growth.buttons.firstMatch)
        XCTAssertTrue(app.tabBars.buttons["探索"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.tabBars.buttons["探索"].isSelected)
        tap(app.tabBars.buttons["校园"])
        XCTAssertTrue(app.buttons["campus.timetable"].waitForExistence(timeout: 6))
    }

    /// A row clipped to a few points below the translucent navigation bar can
    /// report isHittable even though its center is behind the bar. Drag inside
    /// the list (never from a partially visible button) until the central 44 pt
    /// target is clear. Keep the actual selection and return as separate checks.
    @MainActor
    private func selectWeek(_ number: Int, in app: XCUIApplication, bar: XCUIElement, style: String) {
        let list = app.scrollViews["course.week.list"]
        guard list.waitForExistence(timeout: 6) else {
            return XCTFail("Missing week list in \(style)")
        }
        let screen = app.frame
        let content = list.frame.intersection(screen)
        let top = max(content.minY, bar.frame.maxY)
        let viewport = CGRect(x: content.minX, y: top, width: content.width, height: content.maxY - top)
            .insetBy(dx: 6, dy: 12)
        guard viewport.height >= 100, viewport.width >= 44 else {
            return XCTFail("No usable week list in \(style) \(viewport)")
        }
        let row = app.buttons["course.week.choice.\(number)"]
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "course.week.choice."))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func point(_ y: CGFloat) -> XCUICoordinate {
            origin.withOffset(CGVector(dx: viewport.midX - screen.minX, dy: y - screen.minY))
        }
        for _ in 0..<18 {
            let frame = row.exists ? row.frame : .zero
            if frame.height >= 44, frame.width >= 44, frame.contains(CGPoint(x: viewport.midX, y: frame.midY)),
               frame.midY >= viewport.minY + 22, frame.midY <= viewport.maxY - 22, row.isHittable {
                XCTAssertGreaterThanOrEqual(frame.width, 44)
                XCTAssertGreaterThanOrEqual(frame.height, 44)
                print("Week \(number) \(style) row \(frame) viewport \(viewport)")
                point(frame.midY).tap()
                return
            }
            let distance: CGFloat
            if frame.height > 0 {
                distance = viewport.midY - frame.midY
                guard abs(distance) >= 10 else {
                    return XCTFail("Week \(number) centered but unavailable in \(style), row \(frame), list \(content), bar \(bar.frame)")
                }
            } else {
                guard let visible = rows.allElementsBoundByIndex.first(where: { $0.isHittable }),
                      let first = Int(visible.identifier.split(separator: ".").last ?? "") else { break }
                distance = first >= number ? viewport.height : -viewport.height
            }
            let drag = min(abs(distance), viewport.height * 0.48) * (distance > 0 ? 1 : -1)
            let start = point(viewport.midY - drag / 2)
            start.press(forDuration: 0.05, thenDragTo: point(viewport.midY + drag / 2),
                        withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTFail("Week \(number) unreachable in \(style), viewport \(viewport), row \(row.exists ? row.frame : .zero)")
    }

    @MainActor
    func testOneTapTimetableAtSystemSizeAndInBothLargeTypeAppearances() {
        for style in ["system", "light", "dark"] {
            let app = launchGuest(appearance: style, largeText: style != "system")
            tap(app.buttons["campus.timetable"])
            let board = app.navigationBars["课程表"]
            XCTAssertTrue(board.waitForExistence(timeout: 6))
            XCTAssertFalse(app.buttons["登录"].exists)
            let trigger = app.buttons["course.week"]
            XCTAssertTrue(trigger.waitForExistence(timeout: 6))
            let originalWeek = trigger.label
            let today = app.buttons["course.today"]
            XCTAssertTrue(today.waitForExistence(timeout: 6))
            let range = app.descendants(matching: .any)["course.week.range"]
            XCTAssertTrue(range.waitForExistence(timeout: 6))
            XCTAssertEqual(range.label.components(separatedBy: "年").count, 3)
            let originalRange = range.label
            tap(trigger)
            let picker = app.navigationBars["选择教学周"]
            XCTAssertTrue(picker.waitForExistence(timeout: 6))
            let tenth = app.buttons["course.week.choice.10"]
            selectWeek(10, in: app, bar: picker, style: style)
            XCTAssertTrue(picker.waitForNonExistence(timeout: 6), "Week selection did not dismiss in \(style)")
            XCTAssertEqual(trigger.label, "第 10 周")
            tap(trigger)
            XCTAssertTrue(picker.waitForExistence(timeout: 6))
            XCTAssertTrue(tenth.isSelected)
            tap(picker.buttons["取消"])
            XCTAssertTrue(picker.waitForNonExistence(timeout: 6))
            XCTAssertEqual(trigger.label, "第 10 周")
            if today.isEnabled {
                tap(today)
                let restored = NSPredicate(format: "label == %@", originalWeek)
                expectation(for: restored, evaluatedWith: trigger)
                waitForExpectations(timeout: 5)
                XCTAssertEqual(range.label, originalRange)
            }
            tap(board.buttons.firstMatch)
            XCTAssertTrue(app.buttons["campus.guest.school"].waitForExistence(timeout: 6))
            app.terminate()
        }
    }
}

/// Explicitly isolated from GuestNavigationTests and its attachment allowlist.
final class CampusSampleTests: XCTestCase {
    @MainActor
    private func sample(_ scene: String, _ name: String, expecting labels: [String], flags: [String] = []) {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.unipo.uitests.guest")
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-UniPOSample", scene] + flags
        app.launch()
        defer { app.terminate() }
        let marker = app.staticTexts["campus.sample." + scene]
        guard marker.waitForExistence(timeout: 12), marker.label.contains("本机样例") else {
            XCTFail("样例宿主未就绪")
            return
        }
        if scene == "courses" {
            let week = app.descendants(matching:.any)["course.week"]
            guard week.waitForExistence(timeout:6), week.label.contains("第 9 周") else {
                XCTFail("未进入正式课表的第 9 周")
                return
            }
        }
        for text in labels {
            let visible: XCUIElement
            if scene == "courses" {
                let root = flags.contains("-UniPOSampleLarge") ? "course.agenda." : "course.grid.9."
                let course = text == "中国近现代史纲要" ? "history" : "nets"
                visible = app.descendants(matching:.any)[root + course]
            } else if scene == "room", text == "我带反光板" {
                // The following message quotes the same text. Verify the original bubble.
                visible = app.staticTexts["我带反光板，有人带三脚架吗？"]
            } else {
                visible = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            }
            guard visible.waitForExistence(timeout: 6), visible.label.contains(text), visible.frame.intersects(app.frame) else {
                XCTFail("未呈现预期内容 " + text)
                return
            }
        }
        guard app.state == .runningForeground, marker.exists, !app.alerts.firstMatch.exists,
              !app.keyboards.firstMatch.exists, !app.buttons["campus.school"].exists,
              !app.staticTexts["校园样例未就绪，停止启动"].exists else {
            XCTFail("未保持只读样例状态")
            return
        }
        let attachment = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testFeed() {
        sample("feed", "UniPOSample01Feed", expecting: ["打开课程表", "捡到一把深蓝色的伞", "大二要开始投实习"])
    }

    @MainActor
    func testCourses() {
        sample("courses", "UniPOSample02Courses", expecting: ["中国近现代史纲要", "计算机网络系统设计实践基础"])
    }

    @MainActor
    func testBallot() {
        sample("ballot", "UniPOSample03Ballot", expecting: ["北图的小橘", "并列第一"])
    }

    @MainActor
    func testGuide() {
        sample("guide", "UniPOSample04Guide", expecting: ["什么时候开始", "大三可以先做什么", "三份技术实习"])
    }

    @MainActor
    func testRoom() {
        sample("room", "UniPOSample05Room", expecting: ["我带反光板", "银杏路取景点.pdf"])
    }

    @MainActor
    func testMarket() {
        sample("market", "UniPOSample06Market", expecting: ["图书馆纪念版藏书票", "入门民谣吉他"])
    }

    @MainActor
    func testDesks() {
        sample("desk", "UniPOSample07Desks", expecting: ["不显示工作台", "表白墙工作台", "社团工作台", "校学生会工作台"])
    }

    @MainActor
    func testDarkFeed() {
        sample("feed", "UniPOSample08DarkFeed", expecting: ["打开课程表", "捡到一把深蓝色的伞", "大二要开始投实习"], flags: ["-UniPOSampleDark"])
    }

    @MainActor
    func testLargeCourses() {
        sample("courses", "UniPOSample09LargeCourses", expecting: ["计算机网络系统设计实践基础"], flags: ["-UniPOSampleLarge"])
    }

    @MainActor
    func testInvalidSelectionFailsClosed() {
        let app = XCUIApplication(bundleIdentifier: "com.unipo.uitests.guest")
        defer { app.terminate() }
        let cases = [
            (["-UniPOSample", "not-a-scene"], "校园样例未就绪，停止启动"),
            (["-UniPOSample", "feed", "-UniPOGuestFixtures"], "访客测试环境未隔离，停止启动"),
            (["-UniPOGuestFixtures", "-UniPOGuestFixtures"], "访客测试环境未隔离，停止启动")
        ]
        for (flags, text) in cases {
            app.launchArguments = flags
            app.launch()
            XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["campus.guest.school"].exists)
            XCTAssertFalse(app.staticTexts["guest.fixture"].exists)
            XCTAssertFalse(app.staticTexts["campus.sample.feed"].exists)
            app.terminate()
        }
    }
}
#endif
