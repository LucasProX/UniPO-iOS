import Foundation
import XCTest
@testable import UniPOCore

final class TrialCommunityTests: XCTestCase {
    private struct Cards: Decodable { let items: [StudentPlate] }

    func testFollowAcknowledgesBothMethodsAndProfileReportsActualRelationship() throws {
        let c = TrialCampus(directory: nil)
        let session = try c.activate(1)
        let user = "users/QY102"
        let path = user + "/follow"
        let original: PublicUserProfile = try request(c, session, user)
        XCTAssertTrue(original.following)
        XCTAssertThrowsError(try request(c, session, path, "GET") as Bool)
        XCTAssertThrowsError(try request(c, session, "users/QY101/follow", "POST") as Bool)
        for method in ["DELETE", "DELETE", "POST", "POST"] {
            let accepted: Bool = try request(c, session, path, method)
            XCTAssertTrue(accepted)
            let updated: PublicUserProfile = try request(c, session, user)
            XCTAssertEqual(updated.following, method == "POST")
            XCTAssertEqual(updated.followedBy, original.followedBy)
            XCTAssertEqual(updated.stats.followers, original.stats.followers - (method == "DELETE" ? 1 : 0))
        }
        let _: BlockStatusView = try request(c, session, user + "/block", "POST")
        XCTAssertThrowsError(try request(c, session, path, "POST") as Bool)
        XCTAssertFalse(c.follows(1, 2))
    }

    func testPrivateGradeAndLevelSurviveUpgradeWithoutRemovingOwnerValues() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let old = TrialCampus(directory:dir)
        let author = try old.activate(2)
        let privateUser: UserProfile = try request(old,author,"users/me","PUT",["showGrade":false])
        let book: SocialPassport = try request(old,author,"social/passport")
        var display = book.display
        display.showLevel = false
        display.pin = "NONE"
        let _: SocialPassport = try request(old,author,"social/passport","PUT",display.payload)
        old.state.removeValue(forKey:"trialPassportHistory")
        try old.save()

        let c = TrialCampus(directory:dir)
        let viewer = try c.activate(1)
        let profile: PublicUserProfile = try request(c,viewer,"users/QY102")
        XCTAssertFalse(profile.mine)
        XCTAssertEqual(profile.profile.showGrade,false)
        XCTAssertNil(profile.profile.grade)
        XCTAssertNil(profile.profile.entryYear)
        XCTAssertEqual(profile.profile.level,0)
        XCTAssertEqual(profile.profile.xp,0)
        XCTAssertNil(profile.profile.levelTitle)
        let post: PostView = try request(c,viewer,"posts/111")
        XCTAssertEqual(post.author.level,0)
        XCTAssertNil(post.author.levelTitle)
        XCTAssertNil(post.author.grade)
        let people: [FollowUserView] = try request(c,viewer,"users/QY101/following")
        let contact = try XCTUnwrap(people.first { $0.publicUid == "QY102" })
        XCTAssertEqual(contact.level,0)
        XCTAssertNil(contact.grade)
        let line: RoomLine = try request(c,viewer,"groups/861/messages/877")
        XCTAssertEqual(line.author.role,.owner)
        let card = try XCTUnwrap(line.author.card)
        XCTAssertNil(card.visibleLevel)
        XCTAssertNil(card.visiblePin)

        let back = try c.activate(2)
        let mine: PublicUserProfile = try request(c,back,"users/QY102")
        XCTAssertTrue(mine.mine)
        XCTAssertEqual(mine.profile.level,privateUser.level)
        XCTAssertEqual(mine.profile.grade,privateUser.grade)
        XCTAssertEqual(mine.profile.entryYear,privateUser.entryYear)
        let after: SocialPassport = try request(c,back,"social/passport")
        XCTAssertEqual(after.totalDays,book.totalDays)
        XCTAssertEqual(after.xp,book.xp)
        XCTAssertFalse(after.showLevel)
        var visible = after.display
        visible.showLevel = true
        visible.pin = "AUTO"
        let _: SocialPassport = try request(c,back,"social/passport","PUT",visible.payload)
        let _: UserProfile = try request(c,back,"users/me","PUT",["showGrade":true])
        let again = try c.activate(1)
        let publicCard: PublicUserProfile = try request(c,again,"users/QY102")
        let progress: PublicGrowth = try request(c,again,"users/QY102/growth")
        XCTAssertEqual(publicCard.profile.level,privateUser.level)
        XCTAssertEqual(publicCard.profile.xp,0)
        XCTAssertEqual(progress.xp,0)
        XCTAssertEqual(mine.profile.xp,book.xp)
        let restored: PostView = try request(c,again,"posts/111")
        XCTAssertEqual(restored.author.level,privateUser.level)
        XCTAssertEqual(restored.author.grade,privateUser.grade)
        let updated: RoomLine = try request(c,again,"groups/861/messages/877")
        XCTAssertEqual(updated.author.card?.visiblePin?.art,"pin_luna_tiny")
    }

    func testGroupQuoteNeverResurfacesFromAStaleEmbeddedReply() throws {
        let c = TrialCampus(directory:nil)
        _ = try c.activate(1)
        let raw = try XCTUnwrap(try c.trialGroups(.init("groups/861/messages/877")) as? TrialRow)
        func decode(_ fields: TrialRow) throws -> RoomLine {
            let json = try JSONSerialization.data(withJSONObject:raw.merging(fields) { _,new in new })
            return try JSONDecoder().decode(RoomLine.self,from:json)
        }
        XCTAssertEqual(try decode([:]).visibleReply?.id,876)
        let hidden = try decode(["replyMissing":true])
        XCTAssertNotNil(hidden.reply)
        XCTAssertNil(hidden.visibleReply)
        XCTAssertNil(try decode(["withdrawn":true]).visibleReply)
    }

    func testOnlyRosterManagersAndSelfSeePrivateSeatFields() throws {
        let c = TrialCampus(directory:nil)
        let sender = try c.activate(7)
        let _: Bool = try request(c,sender,"groups/861/read","POST",["noticeVersion":1])
        let sent: RoomLine = try request(c,sender,"groups/861/messages","POST",
            ["content":"明天在西门见","clientKey":"only-mine","mentionUid":"QY108","replyTo":872])
        XCTAssertEqual(sent.clientKey,"only-mine")
        XCTAssertNil(sent.author.joinedAt)
        XCTAssertFalse(sent.author.acknowledged)

        let owner = try c.activate(2)
        let applicants: CommunityPage<RoomPerson> = try request(c,owner,"groups/861/members","GET",[:],["mode":"requests"])
        XCTAssertEqual(applicants.items.first { $0.id == 9 }?.note,"想跟大家学拍人像。")
        let active: CommunityPage<RoomPerson> = try request(c,owner,"groups/861/members","GET",[:],["mode":"active"])
        let writer = try XCTUnwrap(active.items.first { $0.id == 7 })
        XCTAssertTrue(writer.acknowledged)
        XCTAssertNotNil(writer.joinedAt)
        XCTAssertGreaterThan(writer.version,0)
        let _: Bool = try request(c,owner,"groups/861/members","POST",
            ["uid":writer.uid,"version":writer.version,"action":"MUTE","minutes":15])
        let path = "groups/861/messages/\(sent.id)"
        let forOwner: RoomLine = try request(c,owner,path)
        XCTAssertNil(forOwner.author.mutedUntil)
        XCTAssertEqual(forOwner.author.version,0)
        XCTAssertNil(forOwner.clientKey)
        XCTAssertEqual(forOwner.visibleReply?.id,872)
        XCTAssertEqual(forOwner.mentionUid,"QY108")

        let viewer = try c.activate(1)
        XCTAssertThrowsError(try request(c,viewer,"groups/861/members","GET",[:],["mode":"requests"]) as CommunityPage<RoomPerson>)
        let roster: CommunityPage<RoomPerson> = try request(c,viewer,"groups/861/members","GET",[:],["mode":"active"])
        let visible = try XCTUnwrap(roster.items.first { $0.id == 7 })
        XCTAssertNil(visible.mutedUntil)
        XCTAssertNotNil(visible.joinedAt)
        XCTAssertFalse(visible.acknowledged)
        XCTAssertEqual(visible.version,0)
        let _: [String:Bool] = try request(c,viewer,"users/QY108/block","POST")
        let row: RoomLine = try request(c,viewer,path)
        XCTAssertNil(row.mentionUid)
        XCTAssertNil(row.mentionName)
        XCTAssertTrue(row.replyMissing)
        XCTAssertNil(row.visibleReply)
        XCTAssertNil(row.author.joinedAt)
        XCTAssertEqual(row.author.card?.visibleLevel,4)

        let back = try c.activate(7)
        let detail: RoomDetail = try request(c,back,"groups/861")
        XCTAssertTrue(detail.me?.muted == true)
        XCTAssertTrue(detail.me?.acknowledged == true)
        XCTAssertFalse(detail.canSend)
        let own: RoomLine = try request(c,back,path)
        XCTAssertEqual(own.mentionUid,"QY108")
        XCTAssertEqual(own.visibleReply?.id,872)
    }

    func testFeedAndGroupUseSameVisibleStudentCard() throws {
        let c = TrialCampus(directory:nil)
        let viewer = try c.activate(1)
        let batch = ["uids":["QY102","QY103","QY105","QY109","00000000"]]
        let cards: Cards = try request(c,viewer,"social/cards","POST",batch)
        XCTAssertEqual(cards.items.count,4)
        let owner = try XCTUnwrap(cards.items.first { $0.uid == "QY102" })
        XCTAssertEqual(owner.visiblePin?.art,"pin_luna_tiny")
        XCTAssertEqual(owner.visibleLevel,4)
        XCTAssertNil(owner.seal())
        XCTAssertEqual(cards.items.first { $0.uid == "QY103" }?.visiblePin?.title,"星火")
        XCTAssertEqual(cards.items.first { $0.uid == "QY105" }?.seal()?.role,"STUDENT_UNION")
        XCTAssertNil(cards.items.first { $0.uid == "QY109" }?.seal())
        let lines: CommunityPage<RoomLine> = try request(c,viewer,"groups/861/messages")
        let writer = try XCTUnwrap(lines.items.first { $0.id == 877 }?.author)
        XCTAssertEqual(writer.card,owner)
        XCTAssertEqual(writer.role,.owner)
        let account = try c.activate(2)
        let book: SocialPassport = try request(c,account,"social/passport")
        var display = book.display
        display.grant = try XCTUnwrap(book.credentials.first?.grantId)
        display.pin = "NONE"
        display.showLevel = false
        let hidden: SocialPassport = try request(c,account,"social/passport","PUT",display.payload)
        XCTAssertEqual(hidden.card.seal()?.role,"CLUB_LEAD")
        XCTAssertNil(hidden.card.visiblePin)
        XCTAssertNil(hidden.card.visibleLevel)
        let next = try c.activate(1)
        let fresh: RoomLine = try request(c,next,"groups/861/messages/877")
        XCTAssertEqual(fresh.author.card,hidden.card)
        let _: [String:Bool] = try request(c,next,"users/QY102/block","POST")
        let blocked: Cards = try request(c,next,"social/cards","POST",batch)
        XCTAssertFalse(blocked.items.contains { $0.uid == "QY102" })
        // Blocking the owner removes the entire room, even for an existing member.
        XCTAssertThrowsError(try request(c,next,"groups/861/messages") as CommunityPage<RoomLine>)
    }

    func testTrialAttendanceDaySevenUnlocksBothAndRespectsChoiceOnUpgrade() throws {
        let c = TrialCampus(directory:nil)
        let session = try c.activate(1)
        let before: SocialPassport = try request(c,session,"social/passport")
        XCTAssertEqual(before.totalDays,6)
        XCTAssertEqual(before.currentPin?.code,"DAWN")
        let reward: AttendanceReward = try request(c,session,"users/me/check-in","POST")
        XCTAssertEqual(reward.streak,7)
        XCTAssertEqual(reward.xpGained,63)
        let repeated: AttendanceReward = try request(c,session,"users/me/check-in","POST")
        XCTAssertEqual(repeated.xpGained,0)
        let after: SocialPassport = try request(c,session,"social/passport")
        XCTAssertEqual(after.totalDays,7)
        XCTAssertEqual(after.currentPin?.code,"WEEK")
        XCTAssertTrue(after.pins.contains { $0.code == "BUD" && $0.earned })
        var display = after.display
        display.pin = "NONE"
        display.showLevel = false
        let _: SocialPassport = try request(c,session,"social/passport","PUT",display.payload)
        c.state.removeValue(forKey:"trialPassportHistory")
        c.upgradeTrialPassports()
        let restored: SocialPassport = try request(c,session,"social/passport")
        XCTAssertEqual(restored.totalDays,7)
        XCTAssertNil(restored.card.visiblePin)
        XCTAssertNil(restored.card.visibleLevel)
        let newSession = try c.activate(99)
        let fresh: SocialPassport = try request(c,newSession,"social/passport")
        XCTAssertEqual(fresh.totalDays,0)
        XCTAssertNil(fresh.currentPin)
        XCTAssertNil(fresh.card.seal())
        let reviewer = try c.activate(9)
        let privateDuty: SocialPassport = try request(c,reviewer,"social/passport")
        XCTAssertTrue(privateDuty.credentials.isEmpty)
    }

    private func request<T: Decodable>(_ c: TrialCampus, _ session: AuthSession, _ path: String,
                                       _ method: String = "GET", _ body: TrialRow = [:], _ query: [String: String] = [:]) throws -> T {
        let params = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return try c.perform(TrialRequest(path, method, params, body), token: session.token)
    }

    func testOnlyRoomStaffSeeVisibleCandidatesAndSendInvitations() throws {
        let c = TrialCampus(directory:nil)
        let path = "groups/861/candidates"
        let member = try c.activate(1)
        XCTAssertThrowsError(try request(c,member,path,"POST",["text":"QY103"]) as CommunityPage<RoomCandidate>)
        XCTAssertThrowsError(try request(c,member,"groups/861/members","POST",["action":"INVITE","uid":"QY103"]) as Bool)
        let owner = try c.activate(2)
        let following: CommunityPage<RoomCandidate> = try request(c,owner,path,"POST",["text":""])
        XCTAssertEqual(Set(following.items.map(\.id)), Set<Int64>([1,6]))
        let found: CommunityPage<RoomCandidate> = try request(c,owner,path,"POST",["text":"QY103"])
        XCTAssertEqual(found.items.first?.state,"READY")
        let applicants: CommunityPage<RoomPerson> = try request(c,owner,"groups/861/members","GET",[:],["mode":"requests"])
        let pending = try XCTUnwrap(applicants.items.first { $0.id == 9 })
        XCTAssertNil(pending.card)
        let _: [String:Bool] = try request(c,owner,"users/QY103/block","POST")
        c.change("people",id:4) { $0["schoolId"] = 42 }
        c.change("people",id:5) { $0["status"] = "inactive" }
        for uid in ["QY103","QY104","QY105"] {
            let result: CommunityPage<RoomCandidate> = try request(c,owner,path,"POST",["text":uid])
            XCTAssertTrue(result.items.isEmpty)
            XCTAssertThrowsError(try request(c,owner,"groups/861/members","POST",["action":"INVITE","uid":uid]) as Bool)
        }
    }

    func testRemovedMemberNeedsOwnerUnbanAndFreshApproval() throws {
        let c = TrialCampus(directory:nil)
        let group = "groups/861", roster = group + "/members"
        let owner = try c.activate(2)
        let _: Bool = try request(c,owner,roster,"POST",["action":"PROMOTE","uid":"QY107","version":1])
        let _: Bool = try request(c,owner,roster,"POST",["action":"REMOVE","uid":"QY108","version":1])
        let removed: CommunityPage<RoomPerson> = try request(c,owner,roster,"GET",[:],["mode":"removed"])
        let seat = try XCTUnwrap(removed.items.first { $0.id == 8 })
        XCTAssertNil(seat.card)
        XCTAssertNil(seat.joinedAt)
        let candidates: CommunityPage<RoomCandidate> = try request(c,owner,group + "/candidates","POST",["text":seat.uid])
        XCTAssertEqual(candidates.items.first?.state,"UNAVAILABLE")
        XCTAssertThrowsError(try request(c,owner,roster,"POST",["action":"INVITE","uid":seat.uid]) as Bool)
        let removedUser = try c.activate(8)
        let discover: CommunityPage<CampusRoom> = try request(c,removedUser,"groups","GET",[:],["mode":"discover"])
        XCTAssertFalse(discover.items.contains { $0.id == 861 })
        XCTAssertThrowsError(try request(c,removedUser,group) as RoomDetail)
        XCTAssertThrowsError(try request(c,removedUser,group + "/membership","POST",["action":"APPLY"]) as Bool)
        let unban: TrialRow = ["action":"UNBAN","uid":seat.uid,"version":seat.version]
        let admin = try c.activate(7)
        XCTAssertThrowsError(try request(c,admin,roster,"POST",unban) as Bool)
        let leader = try c.activate(2)
        XCTAssertThrowsError(try request(c,leader,roster,"POST",["action":"UNBAN","uid":seat.uid,"version":1]) as Bool)
        let _: Bool = try request(c,leader,roster,"POST",unban)
        XCTAssertThrowsError(try request(c,leader,roster,"POST",unban) as Bool)
        let eligible = try c.activate(8)
        let detail: RoomDetail = try request(c,eligible,group)
        XCTAssertFalse(detail.joined)
        XCTAssertFalse(detail.canSend)
        XCTAssertNil(detail.me)
        let _: Bool = try request(c,eligible,group + "/membership","POST",["action":"APPLY","note":"重新申请"])
        let back = try c.activate(2)
        let requests: CommunityPage<RoomPerson> = try request(c,back,roster,"GET",[:],["mode":"requests"])
        let pending = try XCTUnwrap(requests.items.first { $0.id == 8 })
        XCTAssertNil(pending.card)
        XCTAssertGreaterThan(pending.version,seat.version)
        let _: Bool = try request(c,back,roster,"POST",["action":"APPROVE","uid":pending.uid,"version":pending.version])
        let readmitted = try c.activate(8)
        let thread: GroupThreadPage = try request(c,readmitted,group + "/thread")
        XCTAssertTrue(thread.detail.joined)
        XCTAssertEqual(thread.detail.room.role,.member)
        XCTAssertTrue(thread.items.isEmpty)
    }

    func testDeclinedInvitationAndRejectedRequestRespectCooldown() throws {
        let c = TrialCampus(directory:nil)
        let group = "groups/861", roster = group + "/members"
        let owner = try c.activate(2)
        let _: Bool = try request(c,owner,roster,"POST",["action":"REJECT","uid":"QY109","version":1])
        let _: Bool = try request(c,owner,roster,"POST",["action":"INVITE","uid":"QY103"])
        let invited = try c.activate(3)
        let offer: RoomDetail = try request(c,invited,group)
        let _: Bool = try request(c,invited,group + "/membership","POST",
                                  ["action":"DECLINE","version":offer.room.membershipVersion])
        for id in [Int64(3),Int64(9)] {
            let viewer = try c.activate(id)
            XCTAssertThrowsError(try request(c,viewer,group + "/membership","POST",["action":"APPLY"]) as Bool)
            let leader = try c.activate(2)
            let uid = "QY10\(id)"
            let list: CommunityPage<RoomCandidate> = try request(c,leader,group + "/candidates","POST",["text":uid])
            XCTAssertEqual(list.items.map(\.uid), [uid])
            XCTAssertEqual(list.items.first?.state,"UNAVAILABLE")
            XCTAssertThrowsError(try request(c,leader,roster,"POST",["action":"INVITE","uid":uid]) as Bool)
        }
        let elapsed = c.iso(-60)
        c.change("trialRooms",id:861) { room in
            var seats = room.trMap("seats")
            var former = seats.trMap("3")
            former["declinedUntil"] = elapsed
            seats["3"] = former
            room["seats"] = seats
        }
        let ready = try c.activate(3)
        let _: Bool = try request(c,ready,group + "/membership","POST",["action":"APPLY"])
    }

    func testDemotionAndOwnerTransferRevokeOutstandingInvites() throws {
        let c = TrialCampus(directory:nil)
        let group = "groups/861", roster = group + "/members"
        let leader = try c.activate(2)
        let _: Bool = try request(c,leader,roster,"POST",["action":"PROMOTE","uid":"QY107","version":1])
        let manager = try c.activate(7)
        let _: Bool = try request(c,manager,roster,"POST",["action":"INVITE","uid":"QY103"])
        let owner = try c.activate(2)
        let _: Bool = try request(c,owner,roster,"POST",["action":"DEMOTE","uid":"QY107","version":2])
        let former = try c.activate(3)
        let expired: RoomDetail = try request(c,former,group)
        XCTAssertEqual(expired.room.role,RoomRole.none)
        XCTAssertThrowsError(try request(c,former,group + "/membership","POST",["action":"ACCEPT","version":1]) as Bool)
        let from = try c.activate(2)
        let _: Bool = try request(c,from,roster,"POST",["action":"INVITE","uid":"QY103"])
        let _: Bool = try request(c,from,roster,"POST",["action":"TRANSFER","uid":"QY101","version":1])
        XCTAssertThrowsError(try request(c,from,roster,"POST",["action":"TRANSFER","uid":"QY108","version":1]) as Bool)
        let successor = try c.activate(1)
        let offer: RoomDetail = try request(c,successor,group)
        XCTAssertTrue(offer.transferOffered)
        let _: Bool = try request(c,successor,group + "/membership","POST",["action":"TAKE","version":offer.room.version])
        let invitations: CommunityPage<RoomPerson> = try request(c,successor,roster,"GET",[:],["mode":"invited"])
        XCTAssertTrue(invitations.items.isEmpty)
        let after = try c.activate(3)
        let absent: RoomDetail = try request(c,after,group)
        XCTAssertEqual(absent.room.role,RoomRole.none)
        XCTAssertThrowsError(try request(c,after,group + "/membership","POST",["action":"ACCEPT","version":absent.room.membershipVersion]) as Bool)
    }

    func testMarketChatSaleAndReopen() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let c = TrialCampus(directory: directory)
        let buyer = try c.activate(1)
        let listings: CommunityPage<MarketItem> = try request(c, buyer, "market/items")
        let item = try XCTUnwrap(listings.items.first { $0.id == 801 })
        XCTAssertEqual(item.originalPriceCents, 529900)
        let favorite: MarketItem = try request(c, buyer, "market/items/801/favorite", "PUT", [:], ["enabled": "true"])
        XCTAssertTrue(favorite.favorite)
        let ref: TrialRow = ["peerUid": item.seller.uid, "sourceType": "MARKET", "sourceId": item.id]
        let chat: ConversationView = try request(c, buyer, "messages/conversations", "POST", ref)
        XCTAssertEqual(chat.draftSource?.priceCents, item.priceCents)
        XCTAssertEqual(MediaURL.localID(chat.draftSource?.thumbnailUrl), item.photos.first?.id)
        let path = "messages/conversations/\(chat.id)/messages"
        let send: TrialRow = ["content": "今天能试电脑吗？", "clientMessageId": "ask-1", "sourceType": "MARKET",
                              "sourceId": item.id, "expectedSourcePriceCents": item.priceCents]
        let first: MessageView = try request(c, buyer, path, "POST", send)
        let repeated: MessageView = try request(c, buyer, path, "POST", send)
        XCTAssertEqual(first.id, repeated.id)
        let seller = try c.activate(item.seller.id)
        XCTAssertThrowsError(try request(c, buyer, "market/items/801") as MarketItem)
        let inbox: MessagePage = try request(c, seller, path + "/page")
        XCTAssertEqual(inbox.items.first?.source?.id, item.id)
        XCTAssertEqual(MediaURL.localID(inbox.items.first?.source?.thumbnailUrl), item.photos.first?.id)
        let reply: MessageView = try request(c, seller, path, "POST", ["content": "可以", "clientMessageId": "answer-1"])
        XCTAssertNil(reply.source)
        let sold: MarketItem = try request(c, seller, "market/items/801/status", "PUT", ["version": item.version, "status": "SOLD"])
        XCTAssertTrue(sold.mine)
        XCTAssertFalse(sold.favorite)
        let restored = TrialCampus(directory: directory)
        let back = try restored.activate(1)
        let saved: MarketItem = try request(restored, back, "market/items/801")
        XCTAssertTrue(saved.favorite)
        XCTAssertEqual(saved.status, "SOLD")
        let history: MessagePage = try request(restored, back, path + "/page")
        XCTAssertEqual(history.items.first?.content, "可以")
    }

    func testBookInquiryRendersOnlyTheMatchingProductThumbnail() throws {
        let c = TrialCampus(directory:nil)
        let seller = try c.activate(1)
        let chat: MessagePage = try request(c,seller,"messages/conversations/881/messages/page")
        let book = try XCTUnwrap(chat.items.first { $0.id == 891 }?.source)
        XCTAssertEqual(book.title,"高数上下册，附错题笔记")
        XCTAssertEqual(book.priceCents,1800)
        XCTAssertEqual(book.id,802)
        let path = try XCTUnwrap(book.thumbnailUrl)
        XCTAssertEqual(MediaURL.localID(path),502)
        let url = try XCTUnwrap(URL(string:path,relativeTo:TrialEnvironment.localURL)?.absoluteURL)
        let image = try c.download(url,token:seller.token)
        XCTAssertEqual(image.1,"image/webp")
        XCTAssertEqual(image.0,try TrialMedia.scene("book").0)
        XCTAssertEqual(chat.items.first { $0.id == 892 }?.replyToId, 891)
        XCTAssertEqual(chat.items.first { $0.id == 892 }?.source?.id, 802)
        XCTAssertNil(chat.items.first { $0.id == 893 }?.source)
        XCTAssertTrue(chat.items.filter { $0.id != 891 }.allSatisfy { $0.inlineInquiry == nil })
        let buyer = try c.activate(2)
        XCTAssertThrowsError(try c.download(url,token:seller.token))
        let back: MessagePage = try request(c,buyer,"messages/conversations/881/messages/page")
        XCTAssertEqual(MediaURL.localID(back.items.first { $0.id == 891 }?.source?.thumbnailUrl),502)
        let outsider = try c.activate(3)
        XCTAssertThrowsError(try request(c,outsider,"messages/conversations/881/messages/page") as MessagePage)
    }

    func testQuotedInquiryKeepsLookupButNeverRepeatsItsCard() throws {
        let c = TrialCampus(directory: nil)
        let seller = try c.activate(1)
        let path = "messages/conversations/881/messages"
        let reply: MessageView = try request(c, seller, path, "POST",
            ["content": "明天送到图书馆可以吗？", "replyToId": 891, "clientMessageId": "book-quote"])
        XCTAssertEqual(reply.source?.id, 802)
        XCTAssertNil(reply.inlineInquiry)
        let buyer = try c.activate(2)
        let nested: MessageView = try request(c, buyer, path, "POST",
            ["content": "好，西门见。", "replyToId": reply.id, "clientMessageId": "book-again"])
        XCTAssertEqual(nested.source?.id, 802)
        XCTAssertNil(nested.inlineInquiry)
        let ordinary: MessageView = try request(c, buyer, path, "POST",
            ["content": "对了，周末有空吗？", "clientMessageId": "unrelated"])
        XCTAssertNil(ordinary.source)
        let page: MessagePage = try request(c, buyer, path + "/page")
        XCTAssertEqual(page.items.filter { $0.source?.id == 802 }.count, 4)
        XCTAssertEqual(page.items.compactMap(\.inlineInquiry).map(\.id), [802])
        // 887 is a real line in a different conversation of the same buyer.
        XCTAssertThrowsError(try request(c, buyer, path, "POST",
            ["content": "其他会话", "replyToId": 887, "clientMessageId": "bad-quote"]) as MessageView)
    }

    func testCircleMembershipAndFileRights() throws {
        let c = TrialCampus(directory: nil)
        let session = try c.activate(1)
        let files: CommunityPage<ChannelFile> = try request(c, session, "circles/811/resources")
        let file = try XCTUnwrap(files.items.first)
        let url = "unipo://circle/811/file/\(file.id)"
        XCTAssertEqual(c.communityCard(url)?.trText("kind"), "FILE")
        let download = TrialRequest("circles/811/resources/\(file.id)/download")
        XCTAssertEqual(try c.communityDownload(download)?.0.count, file.sizeBytes)
        let before: CommunityPage<ChannelTopic> = try request(c, session, "circles/811/topics")
        XCTAssertEqual(before.items.first?.file?.id, file.id)
        let left: CampusCircle = try request(c, session, "circles/811/membership", "PUT", [:], ["joined": "false"])
        XCTAssertFalse(left.joined)
        XCTAssertNil(c.communityCard(url))
        XCTAssertThrowsError(try c.communityDownload(download))
        XCTAssertFalse(c.communityStream().contains { $0.trMap("topic").trNum("circleId") == 811 })
        let joined: CampusCircle = try request(c, session, "circles/811/membership", "PUT", [:], ["joined": "true"])
        XCTAssertTrue(joined.joined)
        let posted: ChannelTopic = try request(c, session, "circles/811/topics", "POST",
                                               ["title": "刷题搭子", "content": "明天一起写？", "labels": ["一起练习"]])
        XCTAssertEqual(posted.author.id, 1)
        XCTAssertTrue(c.communityStream().contains { $0.trText("id") == "T:\(posted.id)" })
    }

    func testMarketOffersAreReadOnlyAndDoNotAffectContactOrListingControls() throws {
        let c = TrialCampus(directory: nil)
        let seller = try c.activate(1)
        let fresh: CommunityPage<MarketMeeting> = try request(c, seller, "market/meetings")
        XCTAssertTrue(fresh.items.isEmpty)
        let old: TrialRow = ["id": 805, "itemId": 802, "sellerId": 1, "buyerId": 2,
                             "title": "高数上下册，附错题笔记", "priceCents": 1800, "listingCents": 1800,
                             "status": "REQUESTED", "proposedBySeller": false, "revision": 0,
                             "place": "北区一食堂门口", "meetAt": c.iso(93600)]
        c.state["trialMeetings"] = [old]
        let path = "market/meetings/805"
        XCTAssertThrowsError(try request(c, seller, path, "PUT", [:], ["action":"ACCEPT", "revision":"0"]) as MarketMeeting)
        let listed: MarketItem = try request(c, seller, "market/items/802")
        let buyer = try c.activate(2)
        let offer: TrialRow = ["listingVersion":listed.version, "place":"图书馆正门",
                               "offerCents":1500, "meetAt":c.iso(86400)]
        XCTAssertThrowsError(try request(c, buyer, "market/items/802/meetings", "POST", offer) as MarketMeeting)
        let history: CommunityPage<MarketMeeting> = try request(c, buyer, "market/meetings")
        XCTAssertEqual(history.items.map(\.id),[805])
        XCTAssertEqual(history.items.first?.status,"REQUESTED")
        let source: TrialRow = ["peerUid":listed.seller.uid, "sourceType":"MARKET", "sourceId":802]
        let thread: ConversationView = try request(c, buyer, "messages/conversations", "POST", source)
        XCTAssertEqual(thread.draftSource?.id,802)
        let owner = try c.activate(1)
        var item = listed
        for next in ["OFFLINE", "LISTED", "SOLD"] {
            let updated: MarketItem = try request(c, owner, "market/items/802/status", "PUT",
                                                  ["version":item.version,"status":next])
            XCTAssertEqual(updated.status,next)
            item = updated
        }
        let again = try c.activate(2)
        XCTAssertThrowsError(try request(c, again, "messages/conversations", "POST", source) as ConversationView)
        let saved: CommunityPage<MarketMeeting> = try request(c, again, "market/meetings")
        XCTAssertEqual(saved.items.first?.status,"CANCELLED")
        XCTAssertEqual(saved.items.first?.id,805)
        let summary: ExchangeSummary = try request(c, again, "market/summary")
        XCTAssertEqual([summary.needsReply,summary.toMeet,summary.toReceive],[0,0,0])
    }

    private func legacyMarketRow(_ c: TrialCampus, _ status: String, id: Int64 = 805,
                                 buyer: Int64 = 2) -> TrialRow {
        ["id":id, "itemId":802, "sellerId":1, "buyerId":buyer, "title":"高数上下册，附错题笔记",
         "priceCents":1800, "listingCents":1800, "status":status, "proposedBySeller":false,
         "revision":1, "place":"北区一食堂门口", "meetAt":c.iso(-86400)]
    }

    func testReservedSaleSettlesHistoryAndNeverInventsAReceipt() throws {
        let c = TrialCampus(directory:nil)
        let seller = try c.activate(1)
        c.change("trialItems",id:802) { $0["status"] = "RESERVED" }
        c.state["trialMeetings"] = [legacyMarketRow(c,"ACCEPTED"),legacyMarketRow(c,"REQUESTED",id:806,buyer:3)]
        let sold: MarketItem = try request(c,seller,"market/items/802/status","PUT",["status":"SOLD","version":1])
        XCTAssertEqual(sold.canDelete,false)
        XCTAssertEqual(c.trFind("trialMeetings",805)?.trText("status"),"COMPLETED")
        XCTAssertEqual(c.trFind("trialMeetings",806)?.trText("status"),"CANCELLED")
        XCTAssertNil(c.trFind("trialMeetings",805)?["receivedAt"])
        let buyer = try c.activate(2)
        let listing: MarketItem = try request(c,buyer,"market/items/802")
        XCTAssertEqual(listing.canDelete,false)
        let chat: MessagePage = try request(c,buyer,"messages/conversations/881/messages/page")
        let source = try XCTUnwrap(chat.items.first { $0.id == 891 }?.source)
        XCTAssertEqual(MediaURL.localID(source.thumbnailUrl),502)
        let photo = try XCTUnwrap(URL(string:"/api/media/502/content",relativeTo:TrialEnvironment.localURL)?.absoluteURL)
        XCTAssertEqual(try c.download(photo,token:buyer.token).0,try TrialMedia.scene("book").0)
        let other = try c.activate(3)
        XCTAssertThrowsError(try request(c,other,"market/items/802") as MarketItem)
        XCTAssertThrowsError(try c.download(photo,token:other.token))
        c.state["blocks"] = [["from":2,"to":1]]
        let owner = try c.activate(1)
        let visible: CommunityPage<MarketMeeting> = try request(c,owner,"market/meetings")
        XCTAssertFalse(visible.items.contains { $0.id == 805 })
        let copy: MarketItem = try request(c,owner,"market/items/802")
        XCTAssertEqual(copy.canDelete,false)
        let version = ["version":String(sold.version)]
        XCTAssertThrowsError(try request(c,owner,"market/items/802","DELETE",[:],version) as Bool)
        c.state["blocks"] = [TrialRow]()
        c.change("trialMeetings",id:805) { $0["receivedAt"] = c.iso() }
        let complete: MarketItem = try request(c,owner,"market/items/802")
        XCTAssertEqual(complete.canDelete,true)
        let removed: Bool = try request(c,owner,"market/items/802","DELETE",[:],version)
        XCTAssertTrue(removed)
        XCTAssertThrowsError(try request(c,owner,"market/items/802") as MarketItem)
        let mine: CommunityPage<MarketItem> = try request(c,owner,"market/items","GET",[:],["mode":"mine"])
        XCTAssertFalse(mine.items.contains { $0.id == 802 })
        let history: CommunityPage<MarketMeeting> = try request(c,owner,"market/meetings")
        XCTAssertEqual(history.items.first { $0.id == 805 }?.status,"COMPLETED")
        XCTAssertNotNil(history.items.first { $0.id == 805 }?.receivedAt)
    }

    func testReservedRelistRequiresOneMatchingRecordAndRetainsHistory() throws {
        let c = TrialCampus(directory:nil)
        let seller = try c.activate(1)
        c.change("trialItems",id:802) { $0["status"] = "RESERVED" }
        let current: MarketItem = try request(c,seller,"market/items/802")
        XCTAssertEqual(current.canDelete,false)
        let input: TrialRow = ["status":"LISTED","version":1]
        XCTAssertThrowsError(try request(c,seller,"market/items/802/status","PUT",input) as MarketItem)
        c.state["trialMeetings"] = [legacyMarketRow(c,"ACCEPTED"),legacyMarketRow(c,"ACCEPTED",id:806,buyer:3)]
        XCTAssertThrowsError(try request(c,seller,"market/items/802/status","PUT",input) as MarketItem)
        XCTAssertEqual(c.trFind("trialItems",802)?.trNum("version"),1)
        c.change("trialMeetings",id:806) { $0["status"] = "DECLINED" }
        c.state["blocks"] = [["from":1,"to":2]]
        let relisted: MarketItem = try request(c,seller,"market/items/802/status","PUT",input)
        XCTAssertEqual(relisted.status,"LISTED")
        XCTAssertEqual(relisted.canDelete,true)
        XCTAssertEqual(c.trFind("trialMeetings",805)?.trText("status"),"CANCELLED")
        XCTAssertEqual(c.trFind("trialMeetings",806)?.trText("status"),"DECLINED")
        XCTAssertEqual(c.rows("trialMeetings").count,2)
    }

    func testInactiveItemRechecksFavoritesAndBothPhotoSizes() throws {
        let c = TrialCampus(directory:nil)
        let buyer = try c.activate(2)
        let path = "messages/conversations/881/messages/page"
        let listed: MessagePage = try request(c,buyer,path)
        let source = try XCTUnwrap(listed.items.first { $0.id == 891 }?.source)
        XCTAssertEqual(source.itemNote,"轻微使用 · 教材书籍")
        XCTAssertEqual(source.thumbnailUrl,"/api/media/502/content?size=360")
        let full = try XCTUnwrap(URL(string:"/api/media/502/content",relativeTo:TrialEnvironment.localURL)?.absoluteURL)
        let thumb = try XCTUnwrap(URL(string:try XCTUnwrap(source.thumbnailUrl),relativeTo:TrialEnvironment.localURL)?.absoluteURL)
        XCTAssertThrowsError(try c.download(full,token:nil))
        XCTAssertThrowsError(try c.download(thumb,token:nil))
        let owner = try c.activate(1)
        let _: MarketItem = try request(c,owner,"market/items/802/status","PUT",["status":"OFFLINE","version":1])
        let student = try c.activate(2)
        XCTAssertThrowsError(try request(c,student,"market/items/802") as MarketItem) {
            XCTAssertTrue(MarketItem.lostAccess($0))
        }
        let history: MessagePage = try request(c,student,path)
        let prior = try XCTUnwrap(history.items.first { $0.id == 891 }?.source)
        XCTAssertEqual(prior.title,source.title)
        XCTAssertEqual(prior.priceCents,source.priceCents)
        XCTAssertNil(prior.thumbnailUrl)
        XCTAssertNil(prior.itemNote)
        let saved = try c.activate(5)
        let offline: MarketItem = try request(c,saved,"market/items/802")
        XCTAssertTrue(offline.favorite)
        XCTAssertThrowsError(try c.download(full,token:saved.token))
        XCTAssertThrowsError(try c.download(thumb,token:saved.token))
        let seller = try c.activate(1)
        let sold: MarketItem = try request(c,seller,"market/items/802/status","PUT",["status":"SOLD","version":offline.version])
        XCTAssertEqual(sold.canDelete,true)
        let favorite = try c.activate(5)
        XCTAssertNoThrow(try c.download(full,token:favorite.token))
        XCTAssertNoThrow(try c.download(thumb,token:favorite.token))
        let _: MarketItem = try request(c,favorite,"market/items/802/favorite","PUT",[:],["enabled":"false"])
        XCTAssertThrowsError(try c.download(full,token:favorite.token))
        XCTAssertThrowsError(try c.download(thumb,token:favorite.token))
        XCTAssertThrowsError(try request(c,favorite,"market/items/802") as MarketItem)
    }

    func testTrialListingChecksSourceAtCreationAndAgainAtSend() throws {
        let c = TrialCampus(directory:nil)
        let owner = try c.activate(1)
        let outgoing: TrialRow = ["peerUid":"QY102","sourceType":"MARKET","sourceId":802]
        XCTAssertThrowsError(try request(c,owner,"messages/conversations","POST",outgoing) as ConversationView)
        c.state["trialMeetings"] = [legacyMarketRow(c,"REQUESTED")]
        let existing: ConversationView = try request(c,owner,"messages/conversations","POST",outgoing)
        XCTAssertEqual(existing.draftSource?.id,802)
        let buyer = try c.activate(2)
        let source: TrialRow = ["peerUid":"QY101","sourceType":"MARKET","sourceId":802]
        let thread: ConversationView = try request(c,buyer,"messages/conversations","POST",source)
        let message: TrialRow = ["sourceType":"MARKET","sourceId":802,"expectedSourcePriceCents":1800,
                                 "clientMessageId":"old-price","content":"请问现在多少钱？"]
        let path = "messages/conversations/\(thread.id)/messages"
        let seller = try c.activate(1)
        let draft: TrialRow = ["title":"高数上下册修订版","priceCents":1700,"description":"错题本也附上",
                               "category":"教材书籍","condition":"轻微使用","imageIds":[502],
                               "handover":"校内面交","location":"校内","version":1]
        let edited: MarketItem = try request(c,seller,"market/items/802","PUT",draft)
        XCTAssertEqual(c.trFind("trialMeetings",805)?.trText("status"),"CANCELLED")
        let again = try c.activate(2)
        XCTAssertThrowsError(try request(c,again,path,"POST",message) as MessageView)
        let renewed: ConversationView = try request(c,again,"messages/conversations","POST",source)
        XCTAssertEqual(renewed.draftSource?.priceCents,1700)
        let sellerAgain = try c.activate(1)
        let _: MarketItem = try request(c,sellerAgain,"market/items/802/status","PUT",["status":"SOLD","version":edited.version])
        let after = try c.activate(2)
        var current = message
        current["expectedSourcePriceCents"] = 1700
        XCTAssertThrowsError(try request(c,after,path,"POST",current) as MessageView)
        XCTAssertThrowsError(try request(c,after,"messages/conversations","POST",source) as ConversationView)
        let history: MessagePage = try request(c,after,path + "/page")
        let prior = try XCTUnwrap(history.items.first { $0.id == 891 }?.source)
        XCTAssertEqual(prior.priceCents,1800)
        XCTAssertEqual(prior.title,"高数上下册，附错题笔记")
        XCTAssertNil(prior.thumbnailUrl)
    }

    func testTrialMarketUploadPhotosAndWatchDoNotLeakAcrossBlockOrSchool() throws {
        let c = TrialCampus(directory:nil)
        let owner = try c.activate(1)
        let bytes = Data([255,216,255,224,0,1,255,217])
        let photo: UploadResponse = try request(c,owner,"media/upload","POST",["data":bytes],["purpose":"market"])
        let create: TrialRow = ["title":"教材练习册","priceCents":1300,"category":"教材书籍","description":"单册",
                                "condition":"轻微使用","handover":"校内面交","location":"校内",
                                "expectedSchoolId":1,"imageIds":[photo.id]]
        let item: MarketItem = try request(c,owner,"market/items","POST",create)
        XCTAssertEqual(item.canDelete,true)
        let student = try c.activate(2)
        let original = try XCTUnwrap(URL(string:c.trMediaPath(photo.id),relativeTo:TrialEnvironment.localURL)?.absoluteURL)
        let thumb = try XCTUnwrap(URL(string:c.trMediaPath(photo.id) + "?size=360",relativeTo:TrialEnvironment.localURL)?.absoluteURL)
        XCTAssertEqual(try c.download(original,token:student.token).0,bytes)
        XCTAssertEqual(try c.download(thumb,token:student.token).0,bytes)
        let watch: MarketWatch = try request(c,student,"market/watches","POST",["itemId":item.id,"maxCents":1100])
        XCTAssertEqual(watch.itemTitle,item.title)
        let source: TrialRow = ["peerUid":"QY101","sourceType":"MARKET","sourceId":item.id]
        let chat: ConversationView = try request(c,student,"messages/conversations","POST",source)
        XCTAssertEqual(MediaURL.localID(chat.draftSource?.thumbnailUrl),photo.id)
        c.state["blocks"] = [["from":1,"to":2]]
        XCTAssertThrowsError(try c.download(original,token:student.token))
        XCTAssertThrowsError(try c.download(thumb,token:student.token))
        XCTAssertThrowsError(try request(c,student,"messages/conversations","POST",source) as ConversationView)
        let board: MarketWatchBoard = try request(c,student,"market/watches")
        XCTAssertNil(board.items.first?.itemTitle)
        c.state["blocks"] = [TrialRow]()
        c.change("people",id:1) { $0["schoolId"] = 2 }
        let listing: CommunityPage<MarketItem> = try request(c,student,"market/items")
        XCTAssertFalse(listing.items.contains { $0.id == item.id || $0.id == 802 })
        XCTAssertThrowsError(try request(c,student,"market/items/\(item.id)") as MarketItem)
        XCTAssertThrowsError(try c.download(original,token:student.token))
        XCTAssertThrowsError(try c.download(thumb,token:student.token))
        c.change("people",id:1) { $0["schoolId"] = 1 }
        let seller = try c.activate(1)
        let _: MarketItem = try request(c,seller,"market/items/\(item.id)/status","PUT",["version":item.version,"status":"SOLD"])
        let participant = try c.activate(2)
        XCTAssertThrowsError(try c.download(thumb,token:participant.token))
        let originalRow = try XCTUnwrap(c.trFind("trialItems",item.id))
        XCTAssertEqual(originalRow.trIDs("imageIds"),[photo.id])
    }

    func testLegacyNotificationsAndParticipationDoNotGrantPrivateCovers() throws {
        let c = TrialCampus(directory:nil)
        let buyer = try c.activate(2)
        c.change("trialItems",id:802) { $0["status"] = "SOLD" }
        c.state["trialMeetings"] = [legacyMarketRow(c,"REQUESTED")]
        let legacy: TrialRow = ["id":897,"userId":2,"category":"SYSTEM","type":"MARKET_MEET",
                                "title":"旧版时间确认","body":"旧版地点","read":false,
                                "target":"unipo://market/802/meetings","createdAt":c.iso()]
        c.trPut("trialNotifications",legacy)
        let page: AppNotificationPage = try request(c,buyer,"notifications")
        let notice = try XCTUnwrap(page.items.first { $0.id == 897 })
        XCTAssertEqual(notice.destination,.market(802))
        XCTAssertEqual(notice.title,"闲置状态更新")
        XCTAssertFalse(notice.body.contains("旧版"))
        let item: MarketItem = try request(c,buyer,"market/items/802")
        XCTAssertEqual(item.status,"SOLD")
        XCTAssertThrowsError(try c.photo(502,authenticated:true))
        let history: MessagePage = try request(c,buyer,"messages/conversations/881/messages/page")
        XCTAssertNil(history.items.first { $0.id == 891 }?.source?.thumbnailUrl)
        let source: TrialRow = ["peerUid":"QY101","sourceType":"MARKET","sourceId":802]
        XCTAssertThrowsError(try request(c,buyer,"messages/conversations","POST",source) as ConversationView)
        c.change("trialMeetings",id:805) { $0["status"] = "CANCELLED" }
        let updated: AppNotificationPage = try request(c,buyer,"notifications")
        let inaccessible = try XCTUnwrap(updated.items.first { $0.id == 897 })
        XCTAssertNil(inaccessible.destination)
        XCTAssertEqual(inaccessible.type,"MARKET")
        XCTAssertFalse(inaccessible.body.contains("旧版"))
        XCTAssertThrowsError(try request(c,buyer,"market/items/802") as MarketItem)
    }

    func testImageRequiresCorrectPurposeAndCurrentMembership() throws {
        let c = TrialCampus(directory: nil)
        let first = try c.activate(6)
        let bytes = Data([255, 216, 255, 224, 0, 1, 255, 217])
        let upload: UploadResponse = try request(c, first, "media/upload", "POST", ["data": bytes], ["purpose": "circle"])
        let draft: TrialRow = ["title": "周末练习", "content": "一起看题目", "imageIds": [upload.id]]
        let posted: ChannelTopic = try request(c, first, "circles/811/topics", "POST", draft)
        XCTAssertEqual(posted.photos?.first?.id, upload.id)
        XCTAssertThrowsError(try request(c, first, "market/items", "POST", draft) as MarketItem)
        let member = try c.activate(1)
        XCTAssertEqual(try c.photo(upload.id, authenticated: true).0, bytes)
        XCTAssertThrowsError(try c.photo(upload.id, authenticated: false))
        XCTAssertThrowsError(try request(c, member, "circles/812/topics", "POST", draft) as ChannelTopic)
        let left: CampusCircle = try request(c, member, "circles/811/membership", "PUT", [:], ["joined": "false"])
        XCTAssertFalse(left.joined)
        XCTAssertThrowsError(try c.photo(upload.id, authenticated: true))
    }

    func testGroupPollReplyAndNewMemberHistoryBoundary() throws {
        let c = TrialCampus(directory: nil)
        let first = try c.activate(1)
        let timeline: GroupThreadPage = try request(c, first, "groups/862/thread")
        try timeline.validate(group: 862, viewer: 1)
        let poll = try XCTUnwrap(timeline.items.first { $0.poll != nil })
        let voted: RoomLine = try request(c, first, poll.path + "/ballot", "PUT", ["choices": [1], "version": 0])
        XCTAssertEqual(voted.poll?.selected, Set([1]))
        let sent: RoomLine = try request(c, first, "groups/862/messages", "POST",
                                         ["clientKey": "hello", "content": "周三见", "replyTo": poll.id])
        XCTAssertEqual(sent.reply?.id, poll.id)
        let applicant = try c.activate(99)
        let applied: Bool = try request(c, applicant, "groups/862/membership", "POST", ["action": "APPLY", "note": "一起学"])
        XCTAssertTrue(applied)
        let owner = try c.activate(1)
        let pending: CommunityPage<RoomPerson> = try request(c, owner, "groups/862/members", "GET", [:], ["mode": "requests"])
        let candidate = try XCTUnwrap(pending.items.first { $0.id == 99 })
        let ok: Bool = try request(c, owner, "groups/862/members", "POST",
                                   ["action": "APPROVE", "uid": candidate.uid, "version": candidate.version])
        XCTAssertTrue(ok)
        let newcomer = try c.activate(99)
        let thread: GroupThreadPage = try request(c, newcomer, "groups/862/thread")
        try thread.validate(group: 862, viewer: 99)
        XCTAssertTrue(thread.detail.joined)
        XCTAssertTrue(thread.items.isEmpty)
        XCTAssertThrowsError(try request(c, newcomer, sent.path) as RoomLine)
    }

    func testEveningPollUsesRecordedChoicesAndDoesNotRecreateRemovedSamples() throws {
        let c = TrialCampus(directory:nil)
        let first = try c.activate(1)
        let ballot: CampusItem = try request(c, first, "campus/entries/840")
        XCTAssertTrue(ballot.closed && ballot.showsChoiceTotals)
        XCTAssertFalse(ballot.voted)
        let entries: CampusPage = try request(c, first, "campus/entries", "GET", [:],
                                              ["kind":"ENTRY","parentId":"840","mode":"top"])
        let ranking = CampusStanding.results(ballot:840, choices:entries.items)
        XCTAssertEqual(ranking.map(\.id),[8401,8402])
        XCTAssertEqual(ranking.map { $0.choice.points },[5,3])
        XCTAssertEqual(ballot.points,8)
        XCTAssertThrowsError(try request(c, first, "campus/entries/8401/vote", "POST") as CampusItem)
        var recorded: [Int64:Int] = [:]
        for participant in [2,3,5,6,7,8,9,10] as [Int64] {
            let viewer = try c.activate(participant)
            let rows: CampusPage = try request(c, viewer, "campus/entries", "GET", [:],
                                               ["kind":"ENTRY","parentId":"840"])
            let marked = rows.items.filter(\.voted)
            XCTAssertEqual(marked.count,1)
            if let choice = marked.first { recorded[choice.id,default:0] += 1 }
        }
        XCTAssertEqual(recorded,[8401:5,8402:3])
        c.state["trialEntries"] = c.rows("trialEntries").filter { $0.localID() != 8402 }
        c.addTrialEveningPoll()
        XCTAssertNil(c.trFind("trialEntries", 8402))
    }

    func testBallotAndSystemMessagesArePersonal() throws {
        let c = TrialCampus(directory: nil)
        let session = try c.activate(1)
        let ballot: CampusItem = try request(c, session, "campus/entries/841")
        let option = try XCTUnwrap(ballot.choicePreview?.first)
        let voted: CampusItem = try request(c, session, "campus/entries/\(option.id)/vote", "POST")
        XCTAssertTrue(voted.voted)
        XCTAssertThrowsError(try request(c, session, "campus/entries/8412/vote", "POST") as CampusItem)
        let mine: CampusPage = try request(c, session, "campus/entries", "GET", [:], ["kind": "POLL", "mode": "participated"])
        XCTAssertEqual(mine.items.map(\.id), [841])
        let alerts: AppNotificationPage = try request(c, session, "notifications")
        XCTAssertGreaterThan(alerts.unreadCount, 0)
        let read: Int = try request(c, session, "notifications/read-all", "POST")
        XCTAssertEqual(read, 0)
        let peer = try c.activate(2)
        let fresh: CampusItem = try request(c, peer, "campus/entries/841")
        XCTAssertFalse(fresh.voted)
    }

    func testDishReviewModerationFlagsAndWithdrawal() throws {
        let c = TrialCampus(directory: nil)
        let student = try c.activate(1)
        var draft = CampusDraft(kind: .review, parentId: 846)
        draft.title = "很喜欢这碗面"
        draft.body = "面条软硬适中，午饭排队十分钟。"
        draft.rating = 4
        var payload = try draft.payload()
        payload["expectedSchoolId"] = 9
        XCTAssertThrowsError(try request(c, student, "campus/entries", "POST", payload) as CampusItem)
        payload["expectedSchoolId"] = 1
        let pending: CampusItem = try request(c, student, "campus/entries", "POST", payload)
        XCTAssertEqual(pending.status, "PENDING")
        let path = "campus/entries/\(pending.id)"
        let approve: TrialRow = ["action": "APPROVE", "reason": "核实通过"]
        XCTAssertThrowsError(try request(c, student, path + "/review", "POST", approve) as CampusItem)
        let reviewer = try c.activate(4)
        let approved: CampusItem = try request(c, reviewer, path + "/review", "POST", approve)
        XCTAssertTrue(approved.live)
        let peer = try c.activate(2)
        let dish: CampusItem = try request(c, peer, "campus/entries/846")
        XCTAssertEqual(dish.averageRating, 4)
        let flagged: Bool = try request(c, peer, path + "/flag", "POST", ["reason": "信息有误"])
        XCTAssertTrue(flagged)
        let publicView: CampusItem = try request(c, peer, path)
        XCTAssertTrue(publicView.reasons.isEmpty)
        XCTAssertFalse(publicView.flagged)
        XCTAssertNil(publicView.decision)
        let staff = try c.activate(4)
        let queue: CampusPage = try request(c, staff, "campus/entries", "GET", [:], ["mode": "queue"])
        let flaggedItem = try XCTUnwrap(queue.items.first { $0.id == pending.id })
        XCTAssertTrue(flaggedItem.flagged)
        XCTAssertEqual(flaggedItem.reasons, ["信息有误"])
        let kept: CampusItem = try request(c, staff, path + "/review", "POST", ["action": "KEEP", "reason": "复核保留"])
        XCTAssertFalse(kept.flagged)
        let original = try c.activate(1)
        let withdrawn: CampusItem = try request(c, original, path + "/review", "POST", ["action": "WITHDRAW"])
        XCTAssertEqual(withdrawn.status, "WITHDRAWN")
        let updated: CampusItem = try request(c, original, "campus/entries/846")
        XCTAssertNil(updated.averageRating)
    }

    func testAnnualRecapUsesTheSelectedStudentsRecords() throws {
        let c = TrialCampus(directory: nil)
        let current = ActivityTime.calendar.component(.year, from: Date())
        let session = try c.activate(1)
        let currentYear: CampusYear = try request(c, session, "campus/year/\(current)")
        let previous: CampusYear = try request(c, session, "campus/year/\(current - 1)")
        XCTAssertEqual(currentYear.year, current)
        XCTAssertGreaterThanOrEqual(currentYear.attended + previous.attended, 1)
        XCTAssertGreaterThan(currentYear.completed + previous.completed, 0)
        XCTAssertEqual(currentYear.mutual + previous.mutual, 2)
        XCTAssertThrowsError(try request(c, session, "campus/year/\(current)", "GET", [:], ["term": "wrong"]) as CampusYear)
        let fresh = try c.activate(99)
        let recap: CampusYear = try request(c, fresh, "campus/year/\(current)")
        XCTAssertEqual(recap.mutual, 0)
        XCTAssertEqual(recap.attended, 0)
        XCTAssertEqual(recap.stories, 0)
    }

    func testPrivateAttachmentSearchAndRetractionAcrossIdentities() throws {
        let c = TrialCampus(directory: nil)
        let first = try c.activate(1)
        let bytes = Data("教室在信息楼二楼。".utf8)
        let body: TrialRow = ["clientMessageId": "private-file", "fileName": "上课地点.md",
                               "contentType": "text/markdown", "content": "", "data": bytes]
        let path = "messages/conversations/881"
        let line: MessageView = try request(c, first, path + "/attachments", "POST", body)
        XCTAssertTrue(line.attachment?.available == true)
        let fetch = TrialRequest(line.attachmentPath)
        let recipient = try c.activate(2)
        XCTAssertEqual(try c.communityDownload(fetch)?.0, bytes)
        let filter = InboxFilter(text: "上课", kind: .file)
        let query = try filter.request(for: .direct, cursor: nil)
        let results: InboxSearchPage = try request(c, recipient, "messages/conversations/search", "POST", query)
        let hit = try XCTUnwrap(results.items.first)
        try hit.validate(for: filter, in: .direct)
        XCTAssertEqual(hit.messageId, line.id)
        XCTAssertThrowsError(try request(c, recipient, line.attachmentPath, "DELETE") as Bool)
        _ = try c.activate(3)
        XCTAssertThrowsError(try c.communityDownload(fetch))
        let owner = try c.activate(1)
        let removed: Bool = try request(c, owner, line.attachmentPath, "DELETE")
        XCTAssertTrue(removed)
        let back = try c.activate(2)
        XCTAssertThrowsError(try c.communityDownload(fetch))
        let withdrawn: [Int64] = try request(c, back, path + "/attachments/removed", "POST", ["messageIds": [line.id]])
        XCTAssertEqual(withdrawn, [line.id])
        XCTAssertThrowsError(try request(c, back, path + "/messages", "POST", ["replyToId": line.id, "content": "收到"]) as MessageView)
    }

    func testGroupAttachmentIsSearchableOnlyWhileAvailable() throws {
        let c = TrialCampus(directory: nil)
        let sender = try c.activate(1)
        let data = Data("带一块备用电池和一个三脚架。".utf8)
        let body: TrialRow = ["content": "周六装备", "clientKey": "group-file", "data": data,
                              "fileName": "装备清单.txt", "contentType": "text/plain"]
        let file: RoomLine = try request(c, sender, "groups/861/attachments", "POST", body)
        XCTAssertTrue(file.attachment)
        let download = TrialRequest(file.path + "/download")
        let member = try c.activate(7)
        let filter = InboxFilter(text: "装备", kind: .file)
        let query = try filter.request(for: .groups, cursor: nil)
        let results: InboxSearchPage = try request(c, member, "groups/search", "POST", query)
        let hit = try XCTUnwrap(results.items.first)
        try hit.validate(for: filter, in: .groups)
        XCTAssertEqual(hit.messageId, file.id)
        XCTAssertEqual(try c.communityDownload(download)?.0, data)
        XCTAssertThrowsError(try request(c, member, file.path, "DELETE") as Bool)
        let owner = try c.activate(2)
        let removed: Bool = try request(c, owner, file.path, "DELETE")
        XCTAssertTrue(removed)
        XCTAssertThrowsError(try c.communityDownload(download))
        let hidden: InboxSearchPage = try request(c, owner, "groups/search", "POST", query)
        XCTAssertTrue(hidden.items.isEmpty)
    }
}
