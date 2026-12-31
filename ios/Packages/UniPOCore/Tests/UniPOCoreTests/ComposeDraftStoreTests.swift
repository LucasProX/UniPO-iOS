import XCTest
@testable import UniPOCore

final class ComposeDraftStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "ComposeDraftStoreTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func draft(title: String = "四级经验", link: PostLink? = nil) -> ComposeDraft {
        ComposeDraft(board: "college", title: title, content: "先报名再缴费", tags: ["四级"],
                     images: ["/api/media/1/content?v=a.jpg"], link: link)
    }

    func testRestoresOnlyForTheSameAccountAndEnvironment() {
        let store = ComposeDraftStore(defaults: defaults, environment: "http://test/api/v1")
        store.save(draft(link: .task(PostLinkRef(id: 9, title: "四级报名"))), owner: 7)
        let restored = store.load(owner: 7)
        XCTAssertEqual(restored?.title, "四级经验")
        XCTAssertEqual(restored?.link, .task(PostLinkRef(id: 9, title: "四级报名")))
        XCTAssertNil(ComposeDraftStore(defaults: defaults, environment: "https://prod/api/v1").load(owner: 7))
        XCTAssertNil(store.load(owner: 7), "另一个环境读过之后草稿已丢弃")
    }

    func testAnotherAccountNeverSeesTheDraft() {
        let store = ComposeDraftStore(defaults: defaults, environment: "e")
        store.save(draft(), owner: 7)
        XCTAssertNil(store.load(owner: 8))
        XCTAssertNil(store.load(owner: 7), "换号读取时就清掉了")
    }

    func testEmptyDraftClearsAndClearRemoves() {
        let store = ComposeDraftStore(defaults: defaults, environment: "e")
        store.save(draft(), owner: 7)
        store.save(ComposeDraft(board: "school", title: "  ", content: "", tags: [], images: [], link: nil), owner: 7)
        XCTAssertNil(store.load(owner: 7))
        store.save(draft(), owner: 7)
        store.clear()
        XCTAssertNil(store.load(owner: 7))
    }

    func testScopedDraftReplayAndLogout() {
        let store = ComposeDraftStore(defaults: defaults, environment: "e")
        var first = draft(title: "求助")
        first.submissionKey = UUID().uuidString
        store.save(first, owner: 7, scope: "help")
        store.save(draft(title: "讲座"), owner: 7, scope: "activity.1")
        XCTAssertEqual(store.load(owner: 7, scope: "help")?.submissionKey, first.submissionKey)
        XCTAssertNil(store.load(owner: 7, scope: "activity.2"))
        store.clear(scope: "help")
        XCTAssertEqual(store.load(owner: 7, scope: "activity.1")?.title, "讲座")
        store.clear()
        XCTAssertNil(store.load(owner: 7, scope: "activity.1"))
    }

    func testRarityFallsBackToCommon() {
        XCTAssertEqual(BadgeRarity(code: "EPIC").label, "史诗")
        XCTAssertEqual(BadgeRarity(code: "???"), .common)
        XCTAssertLessThan(BadgeRarity.rare.rank, BadgeRarity.legendary.rank)
    }

    private func student(id: Int64 = 7, school: Int64 = 2, college: Int64 = 17) throws -> UserProfile {
        let values:[String:Any] = ["id":id,"publicUid":"student","nickname":"同学","role":"USER","level":1,
                                    "schoolId":school,"collegeId":college]
        return try JSONDecoder().decode(UserProfile.self,from:JSONSerialization.data(withJSONObject:values))
    }

    @MainActor func testSingleDraftFromBeforeSchoolScopesNeedsAnExplicitDestination() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let legacy = #"{"owner":7,"environment":"test","draft":{"board":"college","title":"旧稿","content":"报名时间","tags":["四级"],"images":["a.jpg"],"linkKind":"task","linkID":7,"linkTitle":"四级报名"}}"#
        defaults.set(Data(legacy.utf8),forKey:"unipo.compose.draft")
        store.save(draft(title:"当前学校"),owner:7,scope:"2.post")
        store.save(draft(title:"另一学校"),owner:7,scope:"3.post")
        let found = try XCTUnwrap(store.legacy(owner:7))
        XCTAssertEqual(found.board,.college)
        XCTAssertEqual(store.entries(owner:7,school:2).map(\.title),["当前学校"])
        XCTAssertNil(store.legacy(owner:8))
        let other = ComposeDraftStore(defaults:defaults,environment:"elsewhere")
        XCTAssertNil(other.legacy(owner:7))
        XCTAssertThrowsError(try other.removeLegacy(owner:7,revision:found.revision))
        XCTAssertThrowsError(try store.recoverLegacy(revision:found.revision,profile:student(id:8),
                                                     school:2,board:.college,target:17))
        XCTAssertThrowsError(try store.recoverLegacy(revision:found.revision,profile:student(school:3),
                                                     school:2,board:.school,target:2))
        XCTAssertThrowsError(try store.recoverLegacy(revision:found.revision,profile:student(college:19),
                                                     school:2,board:.college,target:17))
        XCTAssertThrowsError(try store.recoverLegacy(revision:found.revision,profile:student(),
                                                     school:2,board:.major,target:0))
        XCTAssertEqual(found.revision,store.legacy(owner:7)?.revision)
        let scope = try store.recoverLegacy(revision:found.revision,profile:student(),
                                            school:2,board:.college,target:17)
        let copy = try XCTUnwrap(store.snapshot(owner:7,school:2,scope:scope)?.0)
        XCTAssertEqual(copy.title,"旧稿")
        XCTAssertEqual(copy.images,["a.jpg"])
        XCTAssertEqual(copy.tags,[CampusLane.daily.title])
        XCTAssertEqual(copy.labelText,"四级")
        XCTAssertEqual(copy.link,.task(PostLinkRef(id:7,title:"四级报名")))
        XCTAssertEqual(copy.board,"college")
        XCTAssertEqual(copy.boardTarget,17)
        XCTAssertNil(store.legacy(owner:7))
        XCTAssertThrowsError(try store.recoverLegacy(revision:found.revision,profile:student(),
                                                     school:2,board:.school,target:2))
        XCTAssertEqual(store.entries(owner:7,school:2).count,2)
        XCTAssertEqual(store.entries(owner:7,school:3).map(\.title),["另一学校"])
        XCTAssertEqual(try store.snapshot(owner:7,school:2,scope:"2.post")?.0.title,"当前学校")
    }

    @MainActor func testSingleDraftKeepsTypedLaneNamesAsAuthorLabels() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let profile = try student()
        for tags in [["四级","表白墙","感谢"], ["招领"], ["求助"], ["找搭子"], ["失物招领","校园趣事"]] {
            // The original format had neither a lane field nor a separate label editor.
            let draft: [String:Any] = ["board":"college","title":"聊一聊","content":"试试原来的标签",
                                       "tags":tags,"images":[String]()]
            let envelope: [String:Any] = ["owner":7,"environment":"test","draft":draft]
            let data = try JSONSerialization.data(withJSONObject:envelope)
            defaults.set(data,forKey:"unipo.compose.draft")
            let found = try XCTUnwrap(store.legacy(owner:7))
            let scope = try store.recoverLegacy(revision:found.revision,profile:profile,school:2,board:.college,target:17)
            let copy = try XCTUnwrap(store.snapshot(owner:7,school:2,scope:scope)?.0)
            XCTAssertEqual(copy.tags,[CampusLane.daily.title])
            XCTAssertEqual(CampusLabels.split(try XCTUnwrap(copy.labelText)),tags)
            XCTAssertNil(copy.wall)
            XCTAssertEqual(copy.boardTarget,17)
            XCTAssertEqual(copy.title,"聊一聊")
            XCTAssertNil(store.legacy(owner:7))
        }
    }

    @MainActor func testRecoveryPreservesStructuredFormsAndDoesNotReclassifyScopedCopies() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let profile = try student()
        let found = try XCTUnwrap(WallInput.make(tag:"失物招领",found:true,now:Date(timeIntervalSince1970:1_800_000_000)))
        let item = ComposeDraft(board:"school",title:"捡到一把伞",content:"已交值班室",
                                tags:["失物招领"],images:[],link:nil,wall:found)
        let letter = ComposeDraft(board:"school",title:"致同学",content:"谢谢你的帮忙",
                                  tags:["表白墙","感谢"],images:[],link:nil,labelText:"求助")
        for draft in [item,letter] {
            store.save(draft,owner:7)
            let legacy = try XCTUnwrap(store.legacy(owner:7))
            let scope = try store.recoverLegacy(revision:legacy.revision,profile:profile,school:2,board:.school,target:2)
            var expected = draft
            expected.boardTarget = 2
            XCTAssertEqual(try store.snapshot(owner:7,school:2,scope:scope)?.0,expected)
        }
        // An older school-scoped draft can have a lane without separate labels.
        let scoped = ComposeDraft(board:"college",title:"选课",content:"如何选课",
                                  tags:["求助"],images:[],link:nil)
        let (scope,_) = try store.copy(scoped,owner:7,school:2,board:.college,target:17)
        let reopened = try XCTUnwrap(store.snapshot(owner:7,school:2,scope:scope)?.0)
        XCTAssertEqual(reopened.tags,["求助"])
        XCTAssertNil(reopened.labelText)
    }

    @MainActor func testDelayedImportOrRemovalDoesNotConsumeReplacementWithTheSameText() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let value = draft()
        store.save(value,owner:7)
        let revision = try XCTUnwrap(store.legacy(owner:7)).revision
        store.save(value,owner:7)
        XCTAssertThrowsError(try store.removeLegacy(owner:7,revision:revision))
        XCTAssertThrowsError(try store.recoverLegacy(revision:revision,profile:student(),
                                                     school:2,board:.college,target:17))
        XCTAssertTrue(store.entries(owner:7,school:2).isEmpty)
        let latest = try XCTUnwrap(store.legacy(owner:7)).revision
        XCTAssertNotEqual(revision,latest)
        try store.removeLegacy(owner:7,revision:latest)
        XCTAssertNil(store.legacy(owner:7))
    }

    @MainActor func testLatePublicationAndOldDeleteCannotOverwriteANewerDraftInSameScope() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let scope = "2.post"
        var submitting = draft(title:"首稿")
        submitting.submissionKey = UUID().uuidString
        let original = try store.replace(submitting,owner:7,school:2,scope:scope,previous:nil)
        let menu = try XCTUnwrap(store.entries(owner:7,school:2).first)
        XCTAssertEqual(menu.revision,original)
        let later = try store.replace(draft(title:"改过了"),owner:7,school:2,scope:scope,previous:original)
        XCTAssertThrowsError(try store.replace(nil,owner:7,school:2,scope:scope,previous:original))
        XCTAssertThrowsError(try store.replace(nil,owner:7,school:2,scope:scope,previous:menu.revision))
        XCTAssertThrowsError(try store.replace(submitting,owner:7,school:2,scope:scope,previous:original))
        XCTAssertEqual(try store.snapshot(owner:7,school:2,scope:scope)?.0.title,"改过了")
        // The same text written again still carries a different generation.
        let sameText = try store.replace(submitting,owner:7,school:2,scope:scope,previous:later)
        XCTAssertNotEqual(sameText,original)
        XCTAssertThrowsError(try store.replace(nil,owner:7,school:2,scope:scope,previous:original))
        try store.replace(nil,owner:7,school:2,scope:scope,previous:sameText)
        XCTAssertTrue(store.entries(owner:7,school:2).isEmpty)
    }

    @MainActor func testCompletingProfileInAnotherSchoolCannotRebindOrRemoveTheOldDraft() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let scope = "2.first.college.0.daily"
        let revision = try store.replace(draft(title:"甲校草稿"),owner:7,school:2,scope:scope,previous:nil)
        XCTAssertThrowsError(try store.snapshot(owner:7,school:3,scope:scope))
        XCTAssertThrowsError(try store.snapshot(owner:8,school:2,scope:scope))
        XCTAssertThrowsError(try store.replace(nil,owner:7,school:3,scope:scope,previous:revision))
        XCTAssertThrowsError(try store.replace(nil,owner:7,school:3,scope:"3.post",previous:revision))
        XCTAssertEqual(try store.snapshot(owner:7,school:2,scope:scope)?.0.title,"甲校草稿")
        XCTAssertTrue(store.entries(owner:7,school:3).isEmpty)
    }

    @MainActor func testExplicitDestinationChangeForksWithoutReplacingEitherOriginalOrExistingTarget() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        var old = draft(title:"原学院")
        old.submissionKey = UUID().uuidString
        old.boardTarget = 18
        store.save(old,owner:7,scope:"2.college")
        store.save(draft(title:"原有专业草稿"),owner:7,scope:"2.major")
        let (key,revision) = try store.copy(old,owner:7,school:2,board:.major,target:23)
        let copy = try XCTUnwrap(store.snapshot(owner:7,school:2,scope:key)?.0)
        XCTAssertEqual(copy.board,"major")
        XCTAssertEqual(copy.boardTarget,23)
        XCTAssertNil(copy.submissionKey)
        XCTAssertEqual(copy.images,old.images)
        XCTAssertEqual(store.entries(owner:7,school:2).count,3)
        try store.replace(nil,owner:7,school:2,scope:key,previous:revision)
        XCTAssertEqual(store.entries(owner:7,school:2).count,2)
        XCTAssertEqual(store.load(owner:7,scope:"2.college"),old)
        XCTAssertEqual(store.load(owner:7,scope:"2.major")?.title,"原有专业草稿")
    }

    @MainActor func testClearedDraftBoxSelectionCannotOpenBlankOrConsumeAReplacement() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let profile = try student()
        let entries: [(String,ComposeBoard)] = [
            ("2.letter",.school), (ComposeBoard.college.firstPostScope(profile,lane:.daily),.college),
            ("2.first.major.18.DAILY",.major)
        ]
        for (scope,board) in entries {
            var saved = draft(title:board.title)
            saved.board = board.rawValue
            saved.boardTarget = board == .major ? 18 : board.target(profile)
            saved.tags = board == .school ? [LetterStamp.topic,"感谢"] : ["日常"]
            let first = try XCTUnwrap(store.replace(saved,owner:7,school:2,scope:scope,previous:nil))
            let selection = ComposeDraftStore.Selection(scope:scope,revision:first)
            let opening = try store.open(selection,owner:7,school:2)
            XCTAssertEqual(opening.saved?.0,saved)
            try store.replace(nil,owner:7,school:2,scope:scope,previous:opening.saved?.1)
            XCTAssertThrowsError(try store.open(selection,owner:7,school:2))
            XCTAssertNil(try store.snapshot(owner:7,school:2,scope:scope))
            let newer = try XCTUnwrap(store.replace(saved,owner:7,school:2,scope:scope,previous:nil))
            XCTAssertNotEqual(newer,first)
            XCTAssertThrowsError(try store.open(selection,owner:7,school:2))
            XCTAssertThrowsError(try store.replace(nil,owner:7,school:2,scope:scope,previous:first))
            XCTAssertEqual(try store.snapshot(owner:7,school:2,scope:scope)?.1,newer)
        }
    }

    @MainActor func testOrdinaryPostInLetterSlotIsNeverRelabelledOrOverwritten() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let key = "2.cG9zdA==.." + Data(LetterStamp.topic.utf8).base64EncodedString()
        var ordinary = ComposeDraft(board:"school",title:"普通 PO",content:"日常文字",tags:["日常"],
                                    images:["saved.jpg"],link:nil,labelText:"表白墙")
        ordinary.boardTarget = 2
        ordinary.submissionKey = UUID().uuidString
        let previous = try XCTUnwrap(store.replace(ordinary,owner:7,school:2,scope:key,previous:nil))
        let opening = try store.openEntry(owner:7,school:2,scope:key,firstBoard:nil,target:2,letter:true)
        XCTAssertNil(opening.saved)
        XCTAssertTrue(opening.preservedDifferentDraft)
        XCTAssertNotEqual(opening.scope,key)
        let letter = ComposeDraft(board:"school",title:"致朋友",content:"谢谢",tags:[LetterStamp.topic,"感谢"],
                                  images:[],link:nil,labelText:"")
        let revision = try XCTUnwrap(store.replace(letter,owner:7,school:2,scope:opening.scope,previous:nil))
        let again = try store.openEntry(owner:7,school:2,scope:key,firstBoard:nil,target:2,letter:true)
        XCTAssertEqual(again.saved?.0,letter)
        XCTAssertEqual(again.saved?.1,revision)
        let original = try store.open(.init(scope:key,revision:previous),owner:7,school:2)
        XCTAssertEqual(original.saved?.0,ordinary)
        try store.replace(nil,owner:7,school:2,scope:key,previous:previous)
        let remaining = try store.openEntry(owner:7,school:2,scope:key,firstBoard:nil,target:2,letter:true)
        XCTAssertEqual(remaining.scope,opening.scope)
        XCTAssertEqual(remaining.saved?.1,revision)
        XCTAssertFalse(remaining.preservedDifferentDraft)
    }

    @MainActor func testFirstPostEntryProtectsBoardAndTargetButKeepsCompatibleOlderDrafts() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let key = ComposeBoard.college.firstPostScope(try student(),lane:.daily)
        var value = draft()
        value.board = "school"
        value.boardTarget = 2
        value.tags = ["日常"]
        for index in 0...2 {
            if index == 1 { value.board = "college"; value.boardTarget = 99 }
            if index == 2 { value.boardTarget = 17; value.tags = [LetterStamp.topic] }
            store.save(value,owner:7,scope:key)
            let entry = try store.openEntry(owner:7,school:2,scope:key,firstBoard:.college,target:17,letter:false)
            XCTAssertTrue(entry.preservedDifferentDraft)
            XCTAssertNil(entry.saved)
            XCTAssertEqual(try store.snapshot(owner:7,school:2,scope:key)?.0,value)
        }
        var legacy = draft()
        legacy.tags = ["求助"]
        store.save(legacy,owner:7,scope:key)
        let entry = try store.openEntry(owner:7,school:2,scope:key,firstBoard:.college,target:17,letter:false)
        XCTAssertEqual(entry.saved?.0,legacy)
        XCTAssertEqual(entry.scope,key)
        XCTAssertFalse(entry.preservedDifferentDraft)
        let general = try store.openEntry(owner:7,school:2,scope:key,firstBoard:nil,target:2,letter:false)
        XCTAssertEqual(general.saved?.0,legacy)
    }

    @MainActor func testRecoverLegacySelectionOnlyReopensTheVerifiedCopy() async throws {
        let store = ComposeDraftStore(defaults:defaults,environment:"test")
        let old = ComposeDraft(board:"school",title:"旧来信",content:"愿一切顺利",tags:[LetterStamp.topic,"祝福"],
                               images:[],link:nil,labelText:"")
        store.save(old,owner:7)
        let version = try XCTUnwrap(store.legacy(owner:7)).revision
        let restored = try store.recoverLegacySelection(revision:version,profile:student(),school:2,board:.school,target:2)
        XCTAssertEqual(try store.open(restored,owner:7,school:2).saved?.0.tags,old.tags)
        XCTAssertThrowsError(try store.open(restored,owner:7,school:3))
        XCTAssertThrowsError(try store.open(restored,owner:8,school:2))
        XCTAssertThrowsError(try store.openEntry(owner:8,school:2,scope:restored.scope,firstBoard:nil,target:2,letter:true))
        let selected = try store.openEntry(owner:7,school:2,scope:restored.scope,firstBoard:nil,target:2,letter:true)
        XCTAssertEqual(selected.saved?.1,restored.revision)
        XCTAssertEqual(selected.scope,restored.scope)
        let other = try store.openEntry(owner:7,school:2,scope:restored.scope,firstBoard:nil,target:2,letter:false)
        XCTAssertNil(other.saved)
        XCTAssertNotEqual(other.scope,restored.scope)
    }

    func testInitialPublicationDestinationAndExactDraftResumption() throws {
        func profile(_ major:Int) throws -> UserProfile {
            let raw = #"{"id":7,"publicUid":"u7","nickname":"新生","role":"USER","level":1,"schoolId":2,"collegeId":17,"majorId":\#(major)}"#
            return try JSONDecoder().decode(UserProfile.self,from:Data(raw.utf8))
        }
        let student = try profile(18)
        let first = ComposeBoard.college.firstPostScope(student,lane:.daily)
        let second = ComposeBoard.major.firstPostScope(student,lane:.daily)
        let third = ComposeBoard.school.firstPostScope(student,lane:.all)
        let changed = try ComposeBoard.major.firstPostScope(profile(19),lane:.daily)
        XCTAssertEqual(Set([first,second,third,changed]).count,4)
        XCTAssertNil(ComposeBoard.major.target(try profile(0)))
        XCTAssertNil(ComposeBoard.college.target(nil))
        XCTAssertEqual(ComposeBoard.major.target(student),18)
        XCTAssertEqual(ComposeBoard.school.destination(student)?.body,["schoolId":2,"scopeId":2])
        XCTAssertEqual(ComposeBoard.college.destination(student)?.body,["schoolId":2,"scopeId":17])
        XCTAssertEqual(ComposeBoard.major.destination(student)?.body,["schoolId":2,"scopeId":18])
        XCTAssertNil(ComposeBoard.major.destination(try profile(0)))
        let store = ComposeDraftStore(defaults:defaults,environment:"scope")
        store.save(draft(title:"旧草稿"),owner:7,scope:"2.cG9zdA==.")
        var next = draft(title:"学院")
        next.boardTarget = 17
        store.save(next,owner:7,scope:first)
        XCTAssertNil(store.load(owner:7,scope:second))
        XCTAssertNil(store.load(owner:7,scope:third))
        XCTAssertEqual(store.load(owner:7,scope:first)?.boardTarget,17)
        XCTAssertEqual(store.entries(owner:7,school:2).count,2)
        store.clear(scope:first)
        XCTAssertEqual(store.load(owner:7,scope:"2.cG9zdA==.")?.title,"旧草稿")
    }
}
