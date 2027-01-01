"""Source-level guard for page presentation. XCUITest checks the actual navigation."""
import ast
import json
from pathlib import Path
import re
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
IOS = SCRIPTS.parent / "ios"
FEATURES = IOS / "Packages/UniPOFeatures/Sources/UniPOFeatures"


def capture_names():
    # Read the checked-in tuple without importing the simulator or PNG toolchain.
    tree = ast.parse((SCRIPTS / "ios_trial_evidence.py").read_text(encoding="utf-8-sig"))
    values = [node.value for node in tree.body if isinstance(node, ast.Assign)
              and any(isinstance(t, ast.Name) and t.id == "PHOTOS" for t in node.targets)]
    if len(values) != 1:
        raise ValueError("Expected one explicit screenshot catalogue")
    return ast.literal_eval(values[0])


def app_sources():
    for folder in (IOS / "UniPO", IOS / "PersonalCampus/Features",
                   IOS / "Packages/UniPOUI/Sources", FEATURES):
        for path in sorted(folder.rglob("*.swift")):
            yield path, path.read_text(encoding="utf-8-sig")


class PagePresentationTests(unittest.TestCase):
    def test_inbox_search_waits_for_the_software_keyboard_before_the_first_filter_tap(self):
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        block = journey.split("private func _messagesSearch(", 1)[1].split("tap(direct)", 1)[0]
        steps = ["require(inbox)", "require(app.keyboards.firstMatch)", "dismissTyping(app, on: files)",
                 "XCTAssertFalse(files.isSelected)", "tap(files)", "XCTAssertTrue(files.isSelected)",
                 '"inbox.search.group.861"', "require(hit)"]
        self.assertEqual([block.index(s) for s in steps], sorted(block.index(s) for s in steps))
        self.assertEqual(block.count("tap(files)"), 1)

    def test_no_business_sheet(self):
        # UIActivityViewController must keep its platform presentation context.
        # ToolImaging.sheet is a photo-processing method, not a View modifier.
        allowed = {"CampusCardShare.swift", "CampusYearView.swift"}
        found = set()
        for path, contents in app_sources():
            for match in re.finditer(r"(?<!ToolImaging)\.sheet\s*\(", contents):
                with self.subTest(file=path.name, position=match.start()):
                    self.assertIn(path.name, allowed)
                    self.assertRegex(contents[match.end():], r"^[^\n]*\{\s*(?:value in\s*|if let preview,[^{]*\{\s*)ShareSheet\(")
                    self.assertNotIn(path.name, found)
                    found.add(path.name)
        self.assertEqual(found, allowed)

    def test_no_partial_page_geometry(self):
        checked = 0
        for path, contents in app_sources():
            checked += 1
            with self.subTest(file=path.name):
                self.assertNotRegex(contents, r"\.presentation(?:Detents|DragIndicator|CornerRadius)\s*\(")
                self.assertNotRegex(contents, r"\.modalPresentationStyle\s*=\s*\.(?:pageSheet|formSheet)")
        self.assertGreater(checked, 0)

    def test_journey_matches_only_approved_screens(self):
        test = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        files = re.findall(r'\bcapture\(\s*app\s*,\s*"([^"]+)"', test)
        photos = capture_names()
        self.assertCountEqual([name + ".png" for name in files], photos)
        self.assertEqual(sorted(photos), list(photos))
        self.assertEqual(len(set(photos)), len(photos))

    def test_main_and_guest_navigation_use_native_tab_bar_buttons(self):
        guest = (IOS / "UniPOUITests/GuestNavigationTests.swift").read_text(encoding="utf-8-sig")
        main = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        tabs = ("校园", "探索", "发布", "消息", "我的")
        for contents in (guest, main):
            self.assertNotRegex(contents, r'app\.buttons\["(?:校园|探索|发布|消息|我的)"\]')
            self.assertIn('app.tabBars.buttons["探索"]', contents)
        for tab in tabs:
            self.assertIn(f'app.tabBars.buttons["{tab}"]', main)
        self.assertIn('for item in ["校园", "探索", "发布", "消息", "我的"]', guest)
        self.assertIn("app.tabBars.buttons[item]", guest)
        self.assertIn('XCTAssertEqual(button.isSelected, item == "探索", item)', guest)

    def test_native_dock_owns_appearance_and_restores_the_actual_route(self):
        dock = (FEATURES / "DockBar.swift").read_text(encoding="utf-8-sig")
        root = (FEATURES / "RootView.swift").read_text(encoding="utf-8-sig")
        self.assertRegex(dock, r"struct\s+DockBar\s*:\s*UIViewRepresentable\b")
        self.assertRegex(dock, r"let\s+bar\s*=\s*UITabBar\(\)")
        self.assertIn("UITabBarItem(", dock)
        self.assertIn("UITabBarDelegate", dock)
        self.assertEqual(re.findall(r'\bitem\("([^"]+)"', dock), ["校园", "探索", "发布", "消息", "我的"])
        self.assertNotRegex(dock, r"\b(?:HStack|Canvas|Button|UITabBarAppearance|UIBlurEffect)\s*[\({]")
        self.assertNotRegex(dock, r"\.(?:glassEffect|matchedGeometryEffect|backgroundImage|selectionIndicatorImage)\b")
        for item in ("item.accessibilityIdentifier", "item.accessibilityLabel", "badgeValue", "accessibilityValue",
                     "bar.selectedItem", "campusRepeatTab"):
            self.assertIn(item, dock)
        for method in ("onCompose", "onRequestAuth"):
            self.assertRegex(dock, rf"syncSelection\(in:\s*tabBar\)\s+owner\.{method}\(")
        self.assertRegex(root, r"TabView\(selection:\s*\$tab\)")
        for name in ("home", "explore", "messages", "profile"):
            self.assertRegex(root, rf"\.tag\(AppTab\.{name}\)\s*\.toolbar\(\.hidden,\s*for:\s*\.tabBar\)")
        self.assertRegex(root, r"if dockVisible\s*\{\s*DockBar\(")
        self.assertRegex(root, r"dockVisible:\s*Bool\s*\{\s*!\(tab\s*==\s*\.messages\s*&&\s*threadOpen\)")
        self.assertIn("NavigationStack", root)
        self.assertIn(".safeAreaInset(edge:.bottom", root.replace(" ", ""))

    def test_ios26_has_one_real_tab_view_with_glass_and_no_private_route_for_publish(self):
        root = (FEATURES / "RootView.swift").read_text(encoding="utf-8-sig")
        branches = root.split("private var rootTabs:",1)[1].split("private var legacyTabs:",1)[0]
        self.assertRegex(branches, r"if #available\(iOS 26\.0, \*\) \{\s*systemTabs\s*\} else \{\s*legacyTabs")
        self.assertEqual(branches.count("TabView(selection: systemSelection)"), 1)
        self.assertEqual(re.findall(r'\bTab\("([^"]+)"', branches), ["校园", "探索", "发布", "消息", "我的"])
        for requirement in (".badge(messageBadge)", ".tabBarMinimizeBehavior(.never)", "requestDockAction(nil)",
                            "requestDockAction(target)", "campusRepeatTab", "if !profileReady"):
            self.assertIn(requirement, branches)
        self.assertNotRegex(branches, r"\b(?:UITabBar|DockBar|withDock|tabRoot)\b|\.glassEffect\(")
        self.assertNotIn(".toolbar(.hidden,for:.tabBar)", branches.replace(" ", ""))
        for source in ("project.yml", "DebugInfo.plist", "UniPO/Resources/Info.plist"):
            with self.subTest(source=source):
                self.assertNotIn("UIDesignRequiresCompatibility", (IOS / source).read_text(encoding="utf-8-sig"))
        for path, source in app_sources():
            with self.subTest(source=path.name):
                self.assertNotRegex(source, r"\.toolbarBackground\([^)]*for:\s*\.(?:tabBar|navigationBar)\b")
                self.assertNotRegex(source, r"\b(?:UINavigationBar|UITabBar)\.appearance\(")

    def test_native_switches_and_custom_filters_have_distinct_roles(self):
        # Real switch semantics are required for VoiceOver and the motion test.
        # A system switch is intentionally different from a choice between views.
        expected = {"MarketBrowser.swift": "只看免费赠送", "QuickCourseSheet.swift": "启动时打开课表",
                    "CampusRoomInfo.swift": "消息免打扰", "ChannelEditor.swift": "仅管理人员可上传文件"}
        for path, source in app_sources():
            with self.subTest(file=path.name):
                if path.name in expected:
                    self.assertRegex(source, rf'Toggle\(\s*"{expected.pop(path.name)}"\s*,\s*isOn:')
                self.assertNotRegex(source, r"\b(?:ToggleStyle|ButtonToggleStyle|SegmentedPickerStyle)\b")
                self.assertNotRegex(source, r"\.toggleStyle\(\s*(?!\.switch\s*\))[^\s)]")
                self.assertNotRegex(source, r"\.pickerStyle\(\s*\.segmented\b|\.buttonStyle\(\s*\.bordered")
                self.assertNotRegex(source, r"(?m)^\s*Form\s*\{")
                # The keyboard accessory belongs to the system text input.
                if path.name != "Interaction.swift":
                    for placement in re.findall(r"\bToolbarItem(?:Group)?\(\s*placement:\s*\.(\w+)", source):
                        self.assertEqual(placement, "keyboard")
        self.assertEqual(expected, {})
        ui = IOS / "Packages/UniPOUI/Sources/UniPOUI"
        interaction = (ui / "Interaction.swift").read_text(encoding="utf-8-sig")
        for control in ("UniTopItem", "UniTopGroup", "UniAction", "UniChoiceBar", "UniEditor"):
            self.assertIn(f"struct {control}", interaction)
        self.assertNotIn(".sharedBackgroundVisibility(.automatic)", interaction)
        self.assertEqual(interaction.count(".sharedBackgroundVisibility(.hidden)"), 1)
        self.assertIn("content.tint(UniColor.inkSoft).buttonStyle(UniTopAction())", interaction)
        self.assertIn("UniTopItem(placement: placement)", interaction.split("struct UniTopGroup", 1)[1])
        bar = interaction.split("struct UniChoiceBar", 1)[1].split("struct UniEditor", 1)[0]
        self.assertIn("isAccessibilitySize", bar)
        self.assertIn("ScrollView(.horizontal", bar)
        self.assertIn(".uniTabMark(active)", bar)
        self.assertIn(".uniTabRail(", bar)
        self.assertIn(".isSelected", bar)
        self.assertIn(".accessibilityLabel(title)", bar)
        for filename in ("MarketBrowser", "ChannelSpace", "ChannelLibrary", "ChannelComposer"):
            self.assertIn("UniChoiceBar(", (FEATURES / (filename + ".swift")).read_text(encoding="utf-8-sig"))

    def test_native_navigation_and_app_drawn_actions_do_not_compete(self):
        ui = IOS / "Packages/UniPOUI/Sources/UniPOUI"
        chrome = (ui / "UniNavigation.swift").read_text(encoding="utf-8-sig")
        for marker in (".navigationBarBackButtonHidden(true)", "UniBarButton(.back)", "UniBarGlyph(kind)",
                       "interactivePopGestureRecognizer", "interactiveContentPopGestureRecognizer",
                       "gestureRecognizerShouldBegin", "guard !protected", "restore()",
                       "gesture.isEnabled = !protected", "pan.isEnabled = false",
                       "reconcile()", "invalidate()", "resumeContentPan()"):
            self.assertIn(marker, chrome)
        for path, code in app_sources():
            if path.name == "UniNavigation.swift":
                continue
            with self.subTest(component=path.name):
                self.assertNotRegex(code, r"(?m)^\s*(?:return\s+)?NavigationLink\s*[(\{]")
                self.assertNotRegex(code, r"\.navigationDestination\s*\(")
                # A modifier called inside a View extension may have implicit
                # self. A leading period is not required in that form.
                self.assertNotRegex(code, r"\b(?:alert|confirmationDialog|contextMenu)\s*\(")
        root = (FEATURES / "RootView.swift").read_text(encoding="utf-8-sig")
        self.assertIn(".allowsHitTesting(!showCompose)", root)
        self.assertNotRegex(root, r"fullScreenCover\(isPresented:\s*\$showCompose")
        panel = (FEATURES / "PublishMenu.swift").read_text(encoding="utf-8-sig")
        for marker in ("PublishOutline", "dismissDrag", "min(limit, menuHeight)",
                       "accessibilityAction(.escape)", ".fullScreenCover(item:$route"):
            self.assertIn(marker, panel)
        trial = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        for action in ("post.unsent.back", "wall.item.related", "wall.item.chat", "search.compact.open", "market.layout", "inbox.actions.close",
                       "circle.file.disclosure.832", "group.history.disclosure", "time.minute",
                       "study.route.step.", "passport.daily", "unipo.dialog", "unipo.menu", "edgeBack(app)"):
            self.assertIn(action, trial)

    def test_leave_options_distinguish_unsent_comments_from_unsaved_input(self):
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        detail = (FEATURES / "PostDetailView.swift").read_text(encoding="utf-8-sig")
        editor = (IOS / "Packages/UniPOCore/Sources/UniPOCore/PostReplyEditor.swift").read_text(encoding="utf-8-sig")
        self.assertIn("editor.exitDraft != nil", detail)
        self.assertIn("request.identity == identityKey", detail)
        self.assertIn("editor.resolveExit(", detail)
        self.assertIn("request == exitDraft", editor)
        self.assertIn("prior.key == version", editor)
        for marker in ("edgeBack(app)", "contentBack(app)", "继续写", "保留草稿并返回",
                       "放弃本次输入", "bulletin.correction.back", "放弃反馈并返回"):
            self.assertIn(marker, journey)

    def test_send_motion_observes_receipts_and_respects_disabled_animations(self):
        def feature(name):
            return (FEATURES / (name + ".swift")).read_text(encoding="utf-8-sig")
        send = feature("SocialMotion").split("struct SocialSendButton:", 1)[1].split("extension AnyTransition", 1)[0]
        for key in ("trigger: receipt", "accessibilityReduceMotion", "phase != .active", "正在发送"):
            self.assertIn(key, send)
        self.assertNotIn("launch &+=", send)
        self.assertIn("receipt:store.composerReceipt", feature("ChatEntry"))
        room = feature("CampusGroupChat").split("let sent = try await draft.send(", 1)[1]
        self.assertLess(room.index("guard sent,"), room.index("sendReceipt &+="))
        post = feature("PostDetailView").split("private func sendComment()", 1)[1]
        self.assertLess(post.index("editor.acknowledge("), post.index("commentReceipt &+="))

    def test_market_taps_once_and_observes_both_destinations(self):
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        settle, explore = journey.split("private func waitForMarketLayout", 1)[1].split("private func checkExplore", 1)
        self.assertIn("stable(last.0, first), stable(last.1, next)", settle)
        self.assertIn("abs(a.height - b.height) <= 0.5", settle)
        self.assertIn("next.minY >= first.maxY", settle)
        self.assertIn("next.minX >= first.maxX", settle)
        self.assertIn("last = nil", settle.split("guard arranged", 1)[1].split("if let last", 1)[0])
        self.assertIn("systemUptime < deadline", settle)
        self.assertNotIn("tap(", settle)
        self.assertNotIn("sleep", settle)
        toggle = explore.split("let originalWidth = item.frame.width", 1)[1].split("checkMarketFilters(app)", 1)[0]
        self.assertEqual(toggle.count("tap(toggle)"), 2)
        self.assertLess(toggle.index("rows: true)"), toggle.index("trial-70-market-rows"))
        self.assertLess(toggle.index("rows: false)"), toggle.index("XCTAssertEqual(item.frame.width, originalWidth, accuracy: 2)"))

    def test_collapsed_lens_has_its_own_layout_and_input_path(self):
        motion = (IOS / "Packages/UniPOUI/Sources/UniPOUI/UniSearchMotion.swift").read_text(encoding="utf-8-sig")
        self.assertIn("ZStack(alignment: .leading)", motion)
        self.assertIn("Color.clear.frame(width: travel * fraction", motion)
        self.assertIn('compact ? "search.compact.open" : "search.field.focus"', motion)
        self.assertNotIn(".offset(x: travel", motion)
        self.assertIn(".clipShape(window)", motion)
        self.assertIn("let width = visibleWidth(in: rect.width)", motion)
        self.assertIn("compact ? max(44, window.visibleWidth(in: width)) : 44", motion)
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        tested = journey.split('capture(app, "trial-78-tools-folded"', 1)[1].split("\n    }", 1)[0]
        for check in ("tap(compact)", "compact.frame.height", "field.isHittable", 'field.typeText("PDF")',
                      'tap(app.buttons["清空搜索"])'):
            self.assertIn(check, tested)

    def test_case_and_chat_identifiers_are_not_localized_as_counts(self):
        # A SwiftUI LocalizedStringKey prints 41904 as 41,904 in some regions.
        for name, stem in [("ModerationViews", "caseID"), ("CommunityReviews", "receipt.id"),
                           ("CommunityReviews", "id"), ("CampusRoomEditor", "room.id"),
                           ("CampusRoomInfo", "room.id")]:
            code = (FEATURES / f"{name}.swift").read_text(encoding="utf-8-sig")
            self.assertIn("\\(String(" + stem + "))", code)
            self.assertNotRegex(code, r'(?:处理单 #|记录编号 |群号 |Text\(\x22#)\\\(' + re.escape(stem) + r'\)')
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        self.assertIn('let details = "处理单 #41904"', journey)
        self.assertIn("require(app.navigationBars[details])", journey)

    def test_file_disclosure_waits_for_a_current_result_when_the_reader_returns(self):
        finder = (FEATURES / "RoomFinder.swift").read_text(encoding="utf-8-sig")
        for check in ("let restoring = lastWindow == windowKey", "list.clear(preservingWindow: restoring)",
                      "let applied = await list.applyWindow", "if applied, !Task.isCancelled, allowed, owner == requestKey",
                      "if next == .background { reset() }", ".onChange(of:timeline.seatEpoch)",
                      "GroupTimeline.denied(error)", "if !ok { reset() }"):
            self.assertIn(check, finder)
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        check = journey.split("private func checkFileSearchReturn(", 1)[1].split("private func _messagesSearch(", 1)[0]
        self.assertIn("for submitted in [false, true]", check)
        self.assertIn("dismissTyping(app, on: file)", check)
        self.assertIn('field.typeText("\\n")', check)
        self.assertEqual(check.count("back(app,"), 1)
        self.assertLess(check.index("require(body)"), check.index("back(app,"))
        self.assertIn('XCTAssertEqual(field.value as? String, "md")', check.split("back(app,", 1)[1])

    def test_new_bulletins_open_the_confirmed_edition_and_protect_unsent_corrections(self):
        source = (FEATURES / "SchoolBulletinViews.swift").read_text(encoding="utf-8-sig")
        editor = source.split("struct BulletinEditor: View", 1)[1]
        self.assertIn("if let publication { PublicationLanding(receipt: publication) }", editor)
        write = editor.split("let result = try await APIClient.shared.saveBulletin(draft)", 1)[1]
        steps = ["owner == identity", "result.current.id == draft.id", "result.current.version - 1 == draft.version",
                 "PrivateNotebook.shared.remove", "saved(result)", 'draft.version == 0 && draft.state != "WITHDRAWN"',
                 "SentPublication(.bulletin(result.current.id), in: auth)", "dismiss()"]
        self.assertEqual([write.index(x) for x in steps], sorted(write.index(x) for x in steps))
        landing = (FEATURES / "PublicationLanding.swift").read_text(encoding="utf-8-sig")
        self.assertIn(".onPreferenceChange(SchoolEditorCloseKey.self)", landing)
        self.assertIn("host != .pushed && !readerHandlesBack", landing)
        self.assertIn('Text("发送成功")', landing)

    def test_notice_correction_checks_the_writer_edition_and_actual_receipt(self):
        source = (FEATURES / "SchoolBulletinViews.swift").read_text(encoding="utf-8-sig").split("struct BulletinReader: View", 1)[1]
        for guard in ("feedback.belongs(to:id,owner:identity)", "feedback.write(value,on:item,owner:owner)",
                      "feedback.confirmEdition(item,owner:owner)", "submitted.canSubmit(item,owner:owner)",
                      "feedbackJob == job", "feedback == submitted", "generation == accepted",
                      "feedbackReceipt &+= 1", "readOnlyCorrection(failure)", "UniWritingMeter"):
            self.assertIn(guard, source)
        action = source.split("private func submitCorrection", 1)[1].split("private func save(", 1)[0]
        proof = action.index("submitted.received(result.current,owner:owner)")
        self.assertLess(action.index("correctBulletin(item,message:submitted.message)"), proof)
        self.assertLess(proof, action.index("feedback = BulletinFeedbackDraft()"))
        self.assertLess(action.index("generation == accepted"), action.index("feedbackReceipt &+= 1"))
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        correction = journey.split("private func checkBulletinDraft", 1)[1].split("private func checkPersonalPages", 1)[0]
        for step in ('field.typeText("456")', 'tap(app.buttons["继续填写"])', 'tap(app.buttons["放弃反馈并返回"])',
                     'field.typeText("789")', "tap(submit)", 'submit.label.contains("已提交")'):
            self.assertIn(step, correction)

    def test_the_clock_and_the_writer_wait_for_real_values(self):
        ui = IOS / "Packages/UniPOUI/Sources/UniPOUI"
        date = (ui / "UniDateField.swift").read_text(encoding="utf-8-sig")
        wheel = (ui / "UniTimeWheel.swift").read_text(encoding="utf-8-sig")
        for fragment in ("wheelDrags.isEmpty", "guard mayFinish else", ".disabled(!mayFinish)"):
            self.assertIn(fragment, date)
        tap = wheel.split("@objc func picked(", 1)[1]
        self.assertLess(tap.index("source.onSelect("), tap.index("setContentOffset("))
        self.assertIn("source.drags.contains(id)", wheel)
        for page in ("ComposeSheet", "ChannelComposer", "MarketEditor"):
            writer = (FEATURES / (page + ".swift")).read_text(encoding="utf-8-sig")
            self.assertIn("UniPhotoTransfer(", writer)
            self.assertRegex(writer, r"uploadImage\([^)]*expectedRevision:")
        transfer = (ui / "UniInputFeedback.swift").read_text(encoding="utf-8-sig").split("public struct UniPhotoTransfer:", 1)[1]
        self.assertIn("value: Double(ready), total: Double(total)", transfer)
        self.assertNotRegex(transfer, r"repeatForever|Timer\.|Task\.sleep")

    def test_content_controls_keep_accessible_custom_surfaces(self):
        ui = IOS / "Packages/UniPOUI/Sources/UniPOUI"
        for path, source in app_sources():
            with self.subTest(file=path.name):
                active = re.sub(r"(?m)^\s*//.*$", "", source)
                self.assertNotRegex(active, r"\b(?:Picker|DatePicker|Stepper|ProgressView|ContentUnavailableView)\s*[\.\(\{]")
                if path != ui / "UniRangeControl.swift":
                    self.assertNotRegex(active, r"\bSlider\s*[\.\(\{]")
                self.assertNotRegex(active, r"\.(?:glassEffect|glassProminent|glass)\b|\.(?:popover|alert|confirmationDialog|contextMenu)\s*\(|\.contextMenu\s*\{")
                self.assertNotRegex(active, r"\.searchable\s*\(|\.textFieldStyle\(\s*\.roundedBorder")
                self.assertNotRegex(active, r"\.listStyle\(\s*\.insetGrouped|\.background\(\s*\.bar\s*\)")
                if path.parent == FEATURES:
                    # Reusable plain lists keep their own swipe/refresh implementation.
                    self.assertLessEqual(len(re.findall(r"\bList\s*[\{\(]", active)),
                                         len(re.findall(r"\.listStyle\(\s*\.plain\s*\)", active)))
        feedback = (ui / "UniFeedback.swift").read_text(encoding="utf-8-sig")
        for part in ("accessibilityReduceMotion", "paused: reduced", "scene != .active",
                     "accessibilityValue", "total > 0", "value.isFinite", ".accessibilityLabel("):
            self.assertIn(part, feedback)
        self.assertNotIn("repeatForever", feedback)
        slider = (ui / "UniRangeControl.swift").read_text(encoding="utf-8-sig")
        self.assertEqual(slider.count("Slider(value: amount, in: bounds"), 2)
        self.assertIn("onEditingChanged: editingChanged", slider)
        self.assertIn("accessibilityAdjustableAction", slider)
        self.assertIn(".accessibilityValue(Text(spokenValue))", slider)
        self.assertNotIn("(fraction * 100)", slider)
        for item in ("ToolsPDF", "ToolsPhotos"):
            self.assertIn("(quality * 100).rounded()", (FEATURES / f"{item}.swift").read_text(encoding="utf-8-sig"))
        product = (FEATURES / "MarketProduct.swift").read_text(encoding="utf-8-sig")
        for part in ("if inlineActions", "if !inlineActions", "typeSize >= .xxLarge", "heightClass == .compact"):
            self.assertIn(part, product)

    def test_publish_keeps_the_two_illustrated_primary_actions_and_four_art_shortcuts(self):
        publish = (FEATURES / "PublishMenu.swift").read_text(encoding="utf-8-sig")
        self.assertIn('PublishTile(letter: false, ready: ready) { route = .post }', publish)
        self.assertIn('PublishTile(letter: true, ready: ready) { route = .confession }', publish)
        self.assertIn('Image(letter ? "publish_letter" : "publish_po").renderingMode(.original)', publish)
        tiles = re.findall(r'quick\("([^"]+)", "([a-z_]+)", \.(\w+),',publish)
        self.assertEqual(tiles, [("发闲置","service_market","sale"), ("失物招领","market_find","lost"),
                                 ("发起投票","service_poll","poll"), ("分享经验","service_growth","story")])
        for asset in ["publish_letter", "publish_po", *(t[1] for t in tiles)]:
            self.assertTrue((IOS / "UniPO/Resources/Assets.xcassets" / (asset + ".imageset") / (asset + ".png")).is_file())
        self.assertIn("organizer?.canPublish == true",publish)
        self.assertIn(".task(id: watch)",publish)
        self.assertIn("TeamViewer(auth)",publish)
        self.assertGreaterEqual(publish.count("verified == watch"), 2)
        self.assertIn("nextTeamExpiry",publish)
        self.assertIn("accessibilityReduceMotion",publish)
        self.assertNotIn("letter_dusk",publish)

    def test_explore_uses_original_service_art_with_matching_catalogues(self):
        explore = (FEATURES / "ExploreView.swift").read_text(encoding="utf-8-sig")
        icons = re.findall(r'Shortcut\("[^"]+", "(service_[a-z]+)"', explore)
        self.assertEqual(icons, ["service_market", "service_circle", "service_events",
                                 "service_notices", "service_growth", "service_tools"])
        tiles = explore.split("private func shortcutGrid", 1)[1].split("private var letters", 1)[0]
        self.assertIn("Image(door.asset).renderingMode(.original)", tiles)
        self.assertNotIn("ServiceGlyph(", tiles)
        self.assertIn('Image("publish_letter").renderingMode(.original)', explore)
        self.assertNotIn("letter_dusk", explore)
        self.assertFalse((IOS / "UniPO/Resources/Assets.xcassets/letter_dusk.imageset/letter_dusk.png").exists())
        for name in [*icons, "publish_letter"]:
            folder = IOS / "UniPO/Resources/Assets.xcassets" / (name + ".imageset")
            info = json.loads((folder / "Contents.json").read_text(encoding="utf-8-sig"))
            self.assertIn(name + ".png", [i.get("filename") for i in info["images"]])
            self.assertEqual((folder / (name + ".png")).read_bytes()[:8], b"\x89PNG\r\n\x1a\n")

    def test_marks_are_bound_to_visible_people_in_both_home_sources_and_chat(self):
        for name, needle in (("HomeView", "feed.items.map(\\.authorUID)"),
                             ("StudentMarks", "direct:card,level:true"),
                             ("ChannelTopicRow", "StudentMarks(uid:person.uid,level:true)"),
                             ("RoomTranscript", "StudentMarks(uid:author.uid,direct:card,level:true)"),
                             ("RoomPeople", "StudentMarks(uid:member.uid,direct:card,level:true)"),
                             ("ProfileView", "StudentMarks(uid:profile.publicUid,level:true,inlineRole:true)"),
                             ("PublicProfileView", ".studentPlates(value.isBlockedEitherWay?[]:[user.publicUid])"),
                             ("UserProfileLink", "ifStudentPlate.visibleUID(uid)")):
            code = (FEATURES / f"{name}.swift").read_text(encoding="utf-8-sig")
            self.assertIn(needle, re.sub(r"\s+", "", code), name)
        topic = (FEATURES / "ChannelTopicRow.swift").read_text(encoding="utf-8-sig")
        self.assertRegex(topic, r"if streamName != nil,\s*visible\s*\{\s*StudentMarks")
        self.assertNotRegex(topic, r"APIClient\.shared\.studentPlates")
        self.assertIn("ViewThatFits(in: .horizontal)", topic)

    def test_quick_menus_are_anchored_and_cancel_on_identity_changes(self):
        controls = (IOS / "Packages/UniPOUI/Sources/UniPOUI/UniMenu.swift").read_text(encoding="utf-8-sig")
        for expected in (".uniCommandLayer(", "LongPressGesture(", "allowed, enabled, phase == .active",
                         "accessibilityAction", "minHeight: compact ? 44 : 46"):
            self.assertIn(expected, controls)
        panel = (IOS / "Packages/UniPOUI/Sources/UniPOUI/UniCommandLayer.swift").read_text(encoding="utf-8-sig")
        for expected in ("ScrollView", "private var owner:", "isDescendant(of: view)",
                         "controller.modalPresentationStyle = .overFullScreen",
                         "page.present(controller, animated: false)", "page.presentedViewController == nil",
                         ".onChange(of: viewer)", "openedFor == viewer", "phase == .active",
                         ".onChange(of: enabled)", ".onChange(of: phase)", "dispose()", ".onDisappear"):
            self.assertIn(expected, panel)
        for unsupported in ("page.addChild(", "page.view.addSubview(", "UIWindow(", "makeKeyAndVisible("):
            self.assertNotIn(unsupported, panel)
        # Dismissing a menu can immediately open another writer. Never fire a
        # stale action when the source, presenter, window or account changed.
        choice = panel.split("func choose(_ action: (() -> Void)?, for ticket: UUID)", 1)[1]
        before, after = choice.split("host.dismiss(animated: false)", 1)
        after = after.split("func dispose()", 1)[0]
        self.assertNotIn("finish(action)", before)
        for check in ("!selecting", "session == ticket", "page.presentedViewController === host",
                      "host.presentedViewController == nil", "activationState == .foregroundActive"):
            self.assertIn(check, before)
        for check in ("self.session == ticket", "self.host === host", "self.owner === page",
                      "self.window === window", "page.presentedViewController == nil",
                      "activationState == .foregroundActive", "self.dispose()"):
            self.assertLess(after.index(check), after.index("finish(action)"))
        self.assertIn("session = nil", panel.split("private func detach()", 1)[1])
        measurement = panel.split("GeometryReader { body in", 1)[1].split(".scrollBounceBehavior", 1)[0]
        outline = panel.split("shape.strokeBorder(", 1)[1].split(".shadow(", 1)[0]
        for decoration in (measurement, outline):
            self.assertIn(".allowsHitTesting(false)", decoration)
            self.assertIn(".accessibilityHidden(true)", decoration)
        diagnostic = panel.split("func probe(_ point:", 1)[0].rsplit("#if ", 1)[1]
        self.assertTrue(diagnostic.startswith("DEBUG && UNIPO_PERSONAL && targetEnvironment(simulator)"))
        for path, source in app_sources():
            with self.subTest(file=path.name):
                self.assertNotRegex(source, r"\bMenu\s*[\(\{]")
        for page in ("ActivityViews", "InboxSearchView", "ConversationLookup"):
            source = (FEATURES / f"{page}.swift").read_text(encoding="utf-8-sig")
            for row, selected in re.findall(r'UniMenuOption\([^\n]*?\?(?:\s*)"checkmark"([^\n]*)\n([^\n]*)', source):
                self.assertIn(".isSelected", selected)
        for file in ("MarketEditor", "ToolsPhotos", "ChannelComposer"):
            source = (FEATURES / f"{file}.swift").read_text(encoding="utf-8-sig")
            self.assertIn("PhotoListEdit", source)
            self.assertNotRegex(source, r"(?:draft\.images|photos)\.(?:remove|swapAt)\((?:at:\s*)?index")
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        self.assertIn('XCTAssertFalse(app.buttons["post.options.111"].exists)', journey)
        self.assertIn('let row = app.buttons["campus.post.111"]', journey)
        self.assertIn('let more = detail.buttons["更多操作"].firstMatch', journey)
        self.assertIn('app.buttons["举报这条 PO"]', journey)
        self.assertNotIn('app.buttons["查看全文"]', journey)
        self.assertIn('app.buttons["inbox.category.会话"]', journey)
        self.assertIn('app.buttons["查看全部会话"]', journey)
        self.assertIn('for category in ["通知", "赞和评论"]', journey)
        self.assertIn('XCTAssertFalse(app.staticTexts["登录后查看私信"].exists)', journey)
        messages = (FEATURES / "MessagesView.swift").read_text(encoding="utf-8-sig")
        self.assertNotIn("!auth.isAuthenticated || !store.hasVerifiedIdentity", messages)
        self.assertIn("else if store.hasVerifiedIdentity", messages)
        activation = messages.split("private func activateInbox()", 1)[1].split("private func bootstrap()", 1)[0]
        self.assertLess(activation.index("store.synchronize(with: auth)"), activation.index("startup = Task"))
        self.assertIn("guard startup == nil", activation)
        self.assertIn("viewer == TeamViewer(auth)", activation)
        self.assertIn("startup?.cancel()", messages)

    def test_inbox_sections_keep_one_navigation_host_and_revoke_the_previous_list(self):
        host = (FEATURES / "InboxView.swift").read_text(encoding="utf-8-sig").split("struct InboxHeader:", 1)[0]
        self.assertNotIn("NavigationStack {", host)
        self.assertIn("header: header, section: section", host)
        messages = (FEATURES / "MessagesView.swift").read_text(encoding="utf-8-sig")
        self.assertIn(".onChange(of: section, initial: true)", messages)
        self.assertIn("if current == .messages { activateInbox() }", messages)
        self.assertIn("else if previous == .messages { leaveConversations() }", messages)
        leave = messages.split("private func leaveConversations()", 1)[1].split("private func restartInbox()", 1)[0]
        for action in ("stopInbox()", "store.suspend()", "rooms.clear()", "overrideRequestedConversation()"):
            self.assertIn(action, leave)
        for entry in ("activateInbox()", "bootstrap()", "reloadRooms(more:"):
            start = messages.split("private func " + entry, 1)[1].split("else { return", 1)[0]
            self.assertIn("section == .messages", start[:160])
        bootstrap = messages.split("private func bootstrap()", 1)[1].split("private func reloadRooms", 1)[0]
        self.assertNotIn("store.synchronize(with: auth)", bootstrap)
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        section = journey.split("private func checkConversations", 1)[1].split('tap(app.buttons["查看全部会话"])', 1)[0]
        self.assertIn("for _ in 0..<2", section)
        self.assertIn("direct.waitForNonExistence", section)
        self.assertIn("XCTAssertTrue(inbox.isSelected)", section)
        self.assertIn("require(direct)", section.split("tap(inbox)", 1)[1])
        self.assertIn("require(group)", section.split("tap(inbox)", 1)[1])

    def test_personal_recovery_and_long_text_do_not_hide_the_action(self):
        root = (FEATURES / "RootView.swift").read_text(encoding="utf-8-sig")
        picker = (IOS / "PersonalCampus/Features/TrialPicker.swift").read_text(encoding="utf-8-sig")
        self.assertIn("auth.trialReadFailed, auth.session == nil, TrialEnvironment.shared.offline", root)
        self.assertIn("if roster.isEmpty", picker)
        self.assertIn('accessibilityIdentifier("trial.retryLocal")', picker)
        self.assertIn("try auth.switchTrialIdentity(nil)", picker)
        join = (FEATURES / "ChannelThread.swift").read_text(encoding="utf-8-sig")
        join = join.split("private func joinPreview", 1)[1].split("private func join()", 1)[0]
        self.assertLess(join.index("ScrollView"), join.index("Text(entry.description)"))
        self.assertLess(join.index("safeAreaInset(edge: .bottom"), join.index('"加入并查看"'))
        self.assertIn("preserveBusyLabel: joining", join)
        growth = (FEATURES / "GrowthBackgroundForm.swift").read_text(encoding="utf-8-sig")
        self.assertIn("UniSearchField(", growth)
        self.assertIn("request.viewer == TeamViewer(auth)", growth)

    def test_motion_palette_is_ordered_and_respects_reduced_motion(self):
        ui = IOS / "Packages/UniPOUI/Sources/UniPOUI"
        theme = (ui / "Theme.swift").read_text(encoding="utf-8-sig")
        times = dict(re.findall(r"static let (feedback|change|transition)\s*=\s*Animation\.(?:linear\(\s*|timingCurve\([0-9., ]+)duration:\s*([0-9.]+)", theme))
        self.assertEqual(times.keys(), {"feedback", "change", "transition"})
        self.assertTrue(0 < float(times["feedback"]) < float(times["change"]) < float(times["transition"]))
        interaction = (ui / "Interaction.swift").read_text(encoding="utf-8-sig")
        for name in ("TactileButton", "UniTopAction", "UniAction", "UniChoiceBar"):
            segment = interaction.split(f"struct {name}", 1)[1].split("struct ", 1)[0]
            with self.subTest(control=name):
                self.assertIn("accessibilityReduceMotion", segment)
                self.assertRegex(segment, r"reduc\w*\s*\?\s*nil\s*:")
                self.assertIn("UniMotion.", segment)
        for filename in ("HomeBoardPicker", "ChannelDirectory", "LetterDeskView", "PublishMenu", "ChatMoment"):
            source = (FEATURES / (filename + ".swift")).read_text(encoding="utf-8-sig")
            with self.subTest(file=filename):
                self.assertIn("accessibilityReduceMotion", source)
                self.assertIn("UniMotion.", source)
                self.assertNotRegex(source, r"\.(?:spring|snappy|bouncy|easeInOut|easeOut)\s*\(")
        zoom = (FEATURES / "CommunityFeedback.swift").read_text(encoding="utf-8-sig")
        for effect in ("matchedTransitionSource", "navigationTransition"):
            self.assertRegex(zoom, rf"if #available\(iOS 18\.0,\s*\*\),\s*!reduce\s*\{{\s*{effect}\(")

    def test_extra_scenes_follow_original_journey_and_verify_the_content(self):
        contents = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        original, extra = contents.split('capture(app,"trial-24-letters-dark"', 1)
        for call in ["checkDarkRoom(app)", "checkMoments(app,school:school)", "checkPublish(app)"]:
            self.assertNotIn(call, original)
            self.assertIn(call, extra)
        self.assertLess(extra.index("checkDarkRoom(app)"), extra.index('"light"'))
        self.assertLess(extra.index('choose(app,id:11,'), extra.index("checkMoments(app,school:school)"))
        self.assertLess(extra.index('"light"'), extra.index("checkMoments(app,school:school)"))
        catalogue = capture_names()
        self.assertEqual(len(catalogue), 99)
        self.assertEqual(catalogue[24:29], ("trial-25-moments.png", "trial-26-room-dark.png", "trial-27-publish.png",
                                         "trial-28-options.png", "trial-29-letter-wall.png"))
        wall = contents.split("tap(mailbox)", 1)[1].split('back(app, "表白墙"', 1)[0]
        for expected in ['requirePage(app, "表白墙")', "致艺术楼门口的蓝伞同学", 'app.buttons["写一封信"]',
                         'XCTAssertFalse(app.buttons["领取"]', "trial-29-letter-wall"]:
            self.assertIn(expected, wall)
        for expected in ['"campus.post.119"', '"campus.post.119.photo.0"', '"campus.post.119.photo.1"',
                         '"campus.post.119.comments"', "第二张是不是旧图书馆背后", "下午三点去，树影会刚好落在窗上",
                         'comments.value as? String,"2"', 'app.buttons["取消发布"]', 'app.buttons["publish.post"]',
                         'app.buttons["publish.letter"]', 'XCTAssertEqual(write.label, "发 PO")',
                         'XCTAssertEqual(letter.label, "表白墙")',
                         'app.buttons["inbox.room.861"]', "周六摄影路线", "那我带三脚架"]:
            self.assertIn(expected, contents)
        self.assertNotIn('tap(app.buttons["表白墙"])', contents)
        self.assertIn('XCTAssertFalse(app.buttons["表白墙"].exists)', contents)
        self.assertIn('.accessibilityIdentifier(letter ? "publish.letter" : "publish.post")',
                      (FEATURES / "PublishMenu.swift").read_text(encoding="utf-8-sig"))
        self.assertIn(".accessibilityHidden(showCompose || auth.loginRequested)",
                      (FEATURES / "RootView.swift").read_text(encoding="utf-8-sig"))
        dismissed = contents.split("tap(cancel)", 1)[1]
        self.assertIn("explore.isSelected", dismissed)
        self.assertIn("XCTAssertFalse(publish.isSelected)", dismissed)

    def test_two_choices_compare_without_promising_a_third_place(self):
        detail = (FEATURES / "CampusDetail.swift").read_text(encoding="utf-8-sig")
        self.assertIn('leaders.contains { $0.rank == 3 } ? "前三名" : "得票明细"', detail)
        self.assertIn("同票并列", detail)
        self.assertIn("comparison(publicStandings(entry))", detail)
        self.assertIn("unaccounted == 0 ? ordered : []", detail)
        balance = (FEATURES / "PollResultMotion.swift").read_text(encoding="utf-8-sig")
        self.assertIn("second.votes == total - first.votes", balance)
        self.assertIn("still ? nil : UniMotion.settle", balance)
        self.assertIn("if !size.isAccessibilitySize { beam }", balance)
        self.assertNotIn("APIClient", balance)
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        poll = journey.split("private func checkPollComparison(", 1)[1].split("private func checkMarketFilters(", 1)[0]
        for expected in ("多 2 票", "少 2 票", "得票明细", "poll.result.share", "difference.waitForNonExistence"):
            self.assertIn(expected, poll)

    def test_launcher_groups_actions_without_announcing_the_grip_as_an_alert(self):
        for menu, parent, lock, hidden in (
            ("PublishMenu", "RootView", "!showCompose", "showCompose || auth.loginRequested"),
            ("InboxActions", "InboxView", "menu == nil", "menu != nil"),
        ):
            with self.subTest(menu=menu):
                source = (FEATURES / (menu + ".swift")).read_text(encoding="utf-8-sig")
                self.assertNotIn(".isModal", source)
                for key in (".accessibilityElement(children: .contain)", ".accessibilityAction(.escape)",
                            ".accessibilityFocused(", ".accessibilityAddTraits(.isHeader)"):
                    self.assertIn(key, source)
                host = (FEATURES / (parent + ".swift")).read_text(encoding="utf-8-sig")
                self.assertIn(f".allowsHitTesting({lock})", host)
                self.assertIn(f".accessibilityHidden({hidden})", host)
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        self.assertEqual(journey.count('matching(identifier: "publish.heading")'), 2)
        self.assertIn("school.exists && school.isHittable", journey)
        self.assertIn("market.exists && market.isHittable", journey)
        self.assertIn("!app.alerts.firstMatch.exists", journey)

    def test_letters_and_wheels_isolate_focus_without_claiming_alert_semantics(self):
        ui = IOS / "Packages/UniPOUI/Sources/UniPOUI"
        letter = (FEATURES / "DutyLetterView.swift").read_text(encoding="utf-8-sig")
        wheel = (ui / "UniDateField.swift").read_text(encoding="utf-8-sig")
        host = (ui / "UniCommandLayer.swift").read_text(encoding="utf-8-sig")
        for body in (letter, wheel):
            self.assertNotIn(".accessibilityAddTraits(.isModal)", body)
            self.assertIn(".accessibilityElement(children: .contain)", body)
            self.assertIn(".accessibilityAction(.escape", body)
            self.assertIn(".accessibilityFocused($reading)", body)
        self.assertIn(".accessibilityHidden(visible)", letter)
        self.assertIn(".allowsHitTesting(!visible)", letter)
        self.assertIn("BulletinDraft.campusStamp(end)", letter)
        self.assertIn("controller.view.accessibilityViewIsModal = true", host)
        self.assertIn(".uniCommandLayer($editing, kind: .wheel)", wheel)

    def test_market_handoff_ends_at_a_removable_private_message_card(self):
        core = IOS / "Packages/UniPOCore/Sources/UniPOCore"
        for folder in (FEATURES, core):
            for path in folder.glob("*.swift"):
                with self.subTest(file=path.name):
                    source = path.read_text(encoding="utf-8-sig")
                    self.assertNotRegex(source, r'约面交|确认预约|market/meetings|market/items/[^\n"]+/meetings')
                    if path.stem.startswith(("Market", "Exchange")):
                        self.assertNotIn("确认交接", source)
        product = (FEATURES / "MarketProduct.swift").read_text(encoding="utf-8-sig")
        self.assertIn('barButton("感兴趣", true) { contact(item) }', product)
        journey = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        for marker in ("market.product.contact.801", "direct.draft.market.801", "移除来源",
                       "market.inventory.802", "market.inquiries", "market.filter.summary",
                       "market.filter.gift", "poll.balance.difference"):
            self.assertIn(marker, journey)

    def test_deeper_journey_shows_content_and_preserves_source_identity(self):
        test = (IOS / "PersonalCampus/UITests/TrialJourneyTests.swift").read_text(encoding="utf-8-sig")
        self.assertEqual([name[6:8] for name in capture_names()], [f"{i:02d}" for i in range(1,100)])
        self.assertEqual(test.count("app.screenshot()"), 1)
        capture = test.split("private func capture(", 1)[1].split("let shot = XCTAttachment", 1)[0]
        for check in ("banner.waitForNonExistence", "alert.waitForNonExistence",
                      "!app.alerts.firstMatch.exists", "!app.keyboards.firstMatch.exists",
                      "anchor.frame.intersects(app.frame)", "app.state == .runningForeground"):
            self.assertIn(check, capture)
        self.assertNotIn(".tap()", capture)
        for detail in ("group.info.members", "group.info.files", "chat.file.preview", "circle.file.832",
                       "market.saved.801", "course.editor.name", "activity.roster.summary", "passport.level",
                       "collection.post.108", "history.item.闲置", "bulletin.detail.title", "grades.summary",
                       'shuttle.label.contains("今天截止")', 'shuttle.label.contains("明天截止")',
                       "student.pin.QY101.pin_dawn_tiny", "student.level.QY101", "requireOwnerMarks(app)",
                       "checkDisplaySwitch(app, control: level)", "rank.waitForNonExistence",
                       "trial-61-publish-dark", "trial-64-pin", "trial-65-write-post", "trial-66-write-letter",
                       "trial-67-write-sale", "market.editor.gift", "compose.editor.submit", "放弃本次修改"):
            self.assertIn(detail, test)
        switch = test.split("private func checkDisplaySwitch(", 1)[1].split("private func requireEnabled(", 1)[0]
        self.assertIn('back(app, "我的名片", returningTo: passport)', switch)
        self.assertIn('XCTAssertFalse(header.matching(identifier: "student.level.QY101").firstMatch.exists)', switch)
        self.assertEqual(test.count("requireOwnerMarks(app)"), 2)
        self.assertIn('back(app, "话题详情", returningTo: topics)', test)
        self.assertIn('"market.tile.save.801", "取消收藏"', test)
        self.assertIn("item.frame.intersects(savedTile.frame)", test)
        self.assertIn('XCTAssertEqual(marketBack.identifier, "BackButton")', test)
        pop = test.split('private func back(', 1)[1].split('private func checkPost(', 1)[0]
        self.assertEqual(pop.count('tap('), 1)
        self.assertIn('bar.waitForNonExistence', pop)
        self.assertIn('require(destination)', pop)
        self.assertIn('app.buttons["circle.thread.origin.812"]', test)
        self.assertIn("tap(origin)", test)
        self.assertIn('fromCircle: true', (FEATURES / "ChannelSpace.swift").read_text(encoding="utf-8-sig"))
        thread = (FEATURES / "ChannelThread.swift").read_text(encoding="utf-8-sig")
        self.assertIn('.navigationTitle("话题详情")', thread)
        self.assertRegex(thread, r"if fromCircle \{\s*Button \{ dismiss\(\) \}")
        for action in ('tap(app.buttons["通过"])', 'tap(app.buttons["领取"])', 'tap(app.buttons["确认预约"])'):
            self.assertNotIn(action, test)

    def test_attachment_name_parser_handles_every_scene(self):
        # Fail before starting a paid simulator if an Xcode attachment suffix
        # or a hyphen in a scene name would truncate an allowed screenshot.
        tree = ast.parse((SCRIPTS / "ios_trial_evidence.py").read_text(encoding="utf-8-sig"))
        matches = [node.value for node in tree.body if isinstance(node, ast.Assign)
                   and any(isinstance(t, ast.Name) and t.id == "CAPTURE_NAME" for t in node.targets)]
        self.assertEqual(len(matches), 1)
        self.assertIsInstance(matches[0], ast.Call)
        parser = re.compile(ast.literal_eval(matches[0].args[0]))
        for name in capture_names():
            stem = name.removesuffix(".png")
            with self.subTest(stem=stem):
                self.assertEqual(parser.findall(stem + "_0.png"), [stem])
                self.assertEqual(parser.findall("Screenshot_" + stem + "_0.png"), [stem])
        self.assertNotIn("trial-03-identities", parser.findall("trial-03-identities-unknown"))


if __name__ == "__main__":
    unittest.main()
