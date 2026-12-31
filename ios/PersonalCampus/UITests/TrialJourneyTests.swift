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
            let tree = XCUIApplication().debugDescription
            XCTFail("没有找到 \(element)\n\(tree.prefix(12000))", file:file, line:line)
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

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        require(element, file: file, line: line)
        if !element.isHittable {
            let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"hittable == true"),object:element)
            guard XCTWaiter.wait(for:[ready],timeout:6) == .completed else {
                XCTFail("控件暂不可点击 \(element)",file:file,line:line)
                return
            }
        }
        element.tap()
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String, anchor: XCUIElement,
                         file: StaticString = #filePath, line: UInt = #line) {
        require(anchor, file: file, line: line)
        guard app.state == .runningForeground, anchor.frame.intersects(app.frame),
              !app.alerts.firstMatch.exists, !app.keyboards.firstMatch.exists,
              !app.buttons["campus.guest.school"].exists else {
            XCTFail("体验校园页面未就绪 \(name)", file: file, line: line)
            return
        }
        // A freshly booted simulator can show a first-run Apple Intelligence banner
        // over the course toolbar. Wait it out, then capture only the application.
        let springboard = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let banner = springboard.descendants(matching:.any).matching(
            NSPredicate(format:"label CONTAINS[c] %@", "Apple Intelligence")).firstMatch
        if banner.exists {
            XCTAssertTrue(banner.waitForNonExistence(timeout:15), "系统横幅尚未收起",file:file,line:line)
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
        if !onHome { requireProfile(app, id: id, name: name) }
    }

    @MainActor
    private func requirePage(_ app: XCUIApplication, _ title: String,
                             file:StaticString = #filePath, line:UInt = #line) {
        let bar = app.navigationBars[title]
        require(bar, file:file, line:line)
        XCTAssertLessThan(bar.frame.minY - app.frame.minY, 80, "导航栏应紧靠状态栏", file:file, line:line)
        let explore = app.tabBars.buttons["探索"].firstMatch
        XCTAssertFalse(explore.exists && explore.isHittable, "详情页不应沿用根页面底栏", file:file, line:line)
        XCTAssertFalse(bar.buttons["关闭"].exists, "应使用系统返回", file:file, line:line)
    }

    @MainActor
    private func back(_ app: XCUIApplication, _ title: String, returningTo destination:XCUIElement) {
        let bar = app.navigationBars[title]
        requirePage(app, title)
        tap(bar.buttons.firstMatch)
        XCTAssertTrue(bar.waitForNonExistence(timeout: 8))
        require(destination)
    }

    @MainActor
    private func checkPost(_ app: XCUIApplication, school: XCUIElement) {
        let options = app.buttons["post.options.111"]
        tap(options)
        let open = app.buttons["查看全文"]
        require(open)
        require(app.buttons["私信作者"])
        // The command list opens next to the author on a narrow phone.
        // A sheet at the bottom would leave the original tap far behind.
        XCTAssertLessThan(open.frame.midY, app.frame.minY + app.frame.height * 0.62)
        capture(app,"trial-28-options",anchor:open)
        tap(open)
        let detail = app.navigationBars["PO 详情"]
        requirePage(app, "PO 详情")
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
        back(app, "校园来信", returningTo: published)
        back(app, "表白墙", returningTo: mailbox)
        tap(market)
        let item = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "market.listing.")).firstMatch
        require(item)
        requirePage(app, "跳蚤市场")
        capture(app, "trial-12-market", anchor: item)
        tap(item)
        let product = app.descendants(matching:.any).matching(identifier:"market.product.name").firstMatch
        require(product)
        requirePage(app, "物品详情")
        capture(app, "trial-13-product", anchor: product)
        back(app, "物品详情", returningTo: item)
        back(app, "跳蚤市场", returningTo: market)
        let circles = app.buttons["explore.service_circle"]
        tap(circles)
        let circle = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "circle.entry.")).firstMatch
        require(circle)
        requirePage(app, "兴趣圈")
        capture(app, "trial-14-circles", anchor: circle)
        back(app, "兴趣圈", returningTo: circles)
        let tools = app.buttons["explore.service_tools"]
        tap(tools)
        let field = app.textFields["tools.query"]
        requirePage(app, "工具箱")
        capture(app, "trial-15-tools", anchor: field)
        tap(app.buttons["tools.privacy"])
        back(app, "关于工具", returningTo: field)
        back(app, "工具箱", returningTo: tools)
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
        // Open the other inbox root and return. Only the same viewer keeps
        // their filter. Removing it must reload both direct and group rows.
        tap(app.buttons["只看未读"])
        require(app.buttons["查看全部会话"])
        tap(app.buttons["inbox.category.通知"])
        tap(app.buttons["inbox.category.会话"])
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
        tap(room.buttons.firstMatch)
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
        let write = app.buttons["发 PO"]
        require(cancel)
        require(write)
        require(app.buttons["草稿箱"])
        require(app.buttons["圈内话题"])
        let letter = app.buttons["表白墙"]
        let sale = app.buttons["发闲置"]
        let story = app.buttons["分享经验"]
        require(letter)
        require(sale)
        require(story)
        XCTAssertTrue(write.isHittable && cancel.isHittable)
        XCTAssertLessThan(write.frame.midX, letter.frame.midX)
        XCTAssertEqual(write.frame.midY, letter.frame.midY, accuracy: 3)
        XCTAssertGreaterThan(sale.frame.minY, write.frame.maxY)
        XCTAssertEqual(sale.frame.midY, story.frame.midY, accuracy: 3)
        capture(app,"trial-27-publish",anchor:write)
        tap(app.buttons["校园互助"])
        require(app.buttons["问同学"])
        require(app.buttons["找搭子"])
        require(app.buttons["失物招领"])
        tap(app.buttons["留下校园足迹"])
        require(app.buttons["记录校猫"])
        require(app.buttons["推荐菜品"])
        require(app.buttons["补充地点"])
        XCTAssertTrue(app.buttons["问同学"].waitForNonExistence(timeout: 5))
        tap(cancel)
        XCTAssertTrue(cancel.waitForNonExistence(timeout:8))
        require(market)
        require(explore)
        XCTAssertTrue(market.isHittable && explore.isHittable && explore.isSelected)
        XCTAssertFalse(publish.isSelected)
        XCTAssertFalse(app.tabBars.buttons["校园"].isSelected)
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
        back(app, "课程表", returningTo: school)
        checkExplore(app)
        checkConversations(app)

        tap(app.tabBars.buttons["我的"])
        requireProfile(app, id: 1, name: "zzy")
        let invitation = button(app, containing: "任职邀请")
        require(invitation)
        XCTAssertFalse(button(app, containing: "工作台").exists)
        capture(app, "trial-02-profile", anchor: invitation)
        tap(app.buttons["设置"])
        back(app, "设置", returningTo: app.buttons["trial.identities"])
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
        tap(school)
        require(app.buttons["trial.choose.1"])
        choose(app, id: 9, name: "佳佳", onHome:true)
        tap(app.tabBars.buttons["我的"])
        requireProfile(app,id:9,name:"佳佳")
        require(button(app, containing:"表白墙工作台"))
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

        // Scroll a fresh student's feed. Seen markers and browsing history
        // belong to this identity, never to the original light/dark journey.
        tap(app.tabBars.buttons["我的"])
        requireProfile(app,id:1,name:"zzy")
        openSelector(app)
        choose(app,id:11,name:"陈卓")
        app.terminate()
        app.launchArguments = ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN",
                               "-campus.interface.appearance","light"]
        app.launch()
        checkMoments(app,school:school)
        checkPublish(app)
    }
}
#endif
