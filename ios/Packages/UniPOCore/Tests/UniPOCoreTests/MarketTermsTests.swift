import Foundation
import XCTest
@testable import UniPOCore

final class MarketTermsTests: XCTestCase {
    private let person = CampusPerson(id:9,uid:"view",nickname:"同学",avatarUrl:nil)
    private let instant = "2027-02-14T12:30:00+08:00"

    private func item(_ status: String, mine: Bool = false, original: Int? = 89000, price: Int = 46000,
                      photo: Int64? = nil, version: Int = 5, id: Int64 = 418, seller: CampusPerson? = nil) -> MarketItem {
        MarketItem(id:id,seller:seller ?? person,title:"相机",description:"含肩带",category:"数码电子",condition:"轻微使用",
                   priceCents:price,originalPriceCents:original,handover:"校门交接",location:"东门",status:status,version:version,
                   photos:photo.map { [CommunityPhoto(id:$0,url:"not-an-input")] } ?? [],
                   favoriteCount:5,favorite:false,mine:mine,createdAt:instant,updatedAt:instant)
    }
    private func entry(_ status: String, item: Int64 = 418, selling: Bool = false, received: Bool = false,
                       thanks: String? = nil, buyerID: Int64 = 10, listing: Int = 46000) -> MarketMeeting {
        let buyer = CampusPerson(id:buyerID,uid:"buyer",nickname:"买家",avatarUrl:nil)
        return MarketMeeting(id:71,itemId:item,title:"相机",priceCents:42000,buyer:buyer,seller:person,status:status,selling:selling,
                      meetAt:instant,place:"图书馆东门",listingCents:listing,proposedBySeller:true,revision:1,
                      receivedAt:received ? instant : nil,myThanks:thanks,peerThanks:nil)
    }

    private func thread(_ source: MessageSource?, id: Int64 = 27, peer: Int64 = 9, uid: String = "view") -> ConversationView {
        let author = AuthorView(id:peer,uid:uid,nickname:"同学",avatarUrl:nil,role:"USER",level:1,levelTitle:nil,
                                school:nil,college:nil,major:nil,grade:nil,online:nil)
        return ConversationView(id:id,peer:author,lastMessage:nil,unreadCount:0,lastMessageAt:nil,updatedAt:nil,
                                latestSource:card(),draftSource:source)
    }

    private func card(_ price: Int? = 46000, id: Int64 = 418,
                      type: String = "MARKET", title: String = "相机") -> MessageSource {
        MessageSource(type:type,id:id,title:title,priceCents:price,circleName:nil,circleId:nil)
    }

    func testMarketInquiryRejectsInvalidContactsBeforeCreatingAThread() {
        for listing in [item("OFFLINE"),item("REMOVED"),item("SOLD"),item("RESERVED"),item("LISTED",mine:true),
                        item("LISTED",price:-1),item("LISTED",price:10_000_001),item("LISTED",id:0),
                        item("LISTED",version:0)] {
            XCTAssertNil(MarketInquiry(item:listing,viewer:10))
        }
        for uid in ["", "  ", "view\n", String(repeating:"a",count:33)] {
            let peer = CampusPerson(id:9,uid:uid,nickname:"同学",avatarUrl:nil)
            XCTAssertNil(MarketInquiry(item:item("LISTED",seller:peer),viewer:10))
        }
        let invalid = CampusPerson(id:0,uid:"view",nickname:"同学",avatarUrl:nil)
        XCTAssertNil(MarketInquiry(item:item("LISTED",seller:invalid),viewer:10))
        XCTAssertNil(MarketInquiry(item:item("LISTED"),viewer:nil))
        XCTAssertNil(MarketInquiry(item:item("LISTED"),viewer:9))
        XCTAssertNil(MarketInquiry(item:item("LISTED",mine:true),viewer:9))
    }

    func testMarketInquiryRequiresTheRequestedPeerAndDraftNotTheLastMessage() throws {
        let inquiry = try XCTUnwrap(MarketInquiry(item:item("LISTED"),viewer:10))
        XCTAssertEqual(try inquiry.verified(thread(card())).id,27)
        for response in [thread(nil),thread(card(),id:0),thread(card(),peer:11),thread(card(),uid:"other"),
                         thread(card(id:417)),thread(card(type:"POST")),thread(card(title:" ")),
                         thread(card(title:"另一台相机")),thread(card(nil)),thread(card(-1)),thread(card(10_000_001))] {
            XCTAssertThrowsError(try inquiry.verified(response))
        }
    }

    func testMarketInquiryAcceptsFreeAndMaximumButRejectsAnUnreviewedPrice() throws {
        for amount in [0, 10_000_000] {
            let inquiry = try XCTUnwrap(MarketInquiry(item:item("LISTED",price:amount),viewer:10))
            XCTAssertEqual(try inquiry.verified(thread(card(amount))).draftSource?.priceCents,amount)
            XCTAssertThrowsError(try inquiry.verified(thread(card(200)))) { error in
                XCTAssertTrue(error.localizedDescription.contains(CampusMoney.price(amount)))
                XCTAssertTrue(error.localizedDescription.contains(CampusMoney.price(200)))
            }
        }
    }

    func testMarketInquiryKeepsListingPriceForOffersReservationsAndCompletedSales() throws {
        for state in ["REQUESTED","ACCEPTED","COMPLETED"] {
            for selling in [false,true] {
                let deal = entry(state,selling:selling,received:state == "COMPLETED")
                let viewer: Int64 = selling ? 9 : 10
                let inquiry: MarketInquiry
                if state == "COMPLETED" {
                    XCTAssertNil(MarketInquiry(meeting:deal,viewer:viewer))
                    inquiry = try XCTUnwrap(MarketInquiry(item:item("SOLD",mine:selling),viewer:viewer,meeting:deal))
                } else {
                    inquiry = try XCTUnwrap(MarketInquiry(meeting:deal,viewer:viewer))
                }
                let correct = thread(card(),peer:deal.peer.id,uid:deal.peer.uid)
                XCTAssertEqual(try inquiry.verified(correct),correct)
                XCTAssertThrowsError(try inquiry.verified(thread(card(deal.priceCents),peer:deal.peer.id,uid:deal.peer.uid)))
            }
        }
        let reserved = try XCTUnwrap(MarketInquiry(item:item("RESERVED"),viewer:10,meeting:entry("ACCEPTED")))
        XCTAssertEqual(try reserved.verified(thread(card())).peer.id,9)
        XCTAssertNil(MarketInquiry(item:item("RESERVED"),viewer:10,meeting:entry("ACCEPTED",buyerID:11)))
        XCTAssertNil(MarketInquiry(item:item("RESERVED"),viewer:10,meeting:entry("REQUESTED")))
        XCTAssertNil(MarketInquiry(item:item("SOLD"),viewer:10,meeting:entry("COMPLETED",item:419)))
        XCTAssertNil(MarketInquiry(item:item("LISTED"),viewer:10,meeting:entry("COMPLETED")))
        XCTAssertNil(MarketInquiry(meeting:entry("UNKNOWN"),viewer:10))
    }

    func testClosedNegotiationCanOpenAnOrdinaryThreadWithoutReusingItsLatestSource() throws {
        for status in ["DECLINED","CANCELLED"] {
            let inquiry = try XCTUnwrap(MarketInquiry(meeting:entry(status),viewer:10))
            let ordinary = try inquiry.verified(thread(nil))
            XCTAssertNil(ordinary.draftSource)
            XCTAssertEqual(ordinary.latestSource,card())
            XCTAssertThrowsError(try inquiry.verified(thread(card())))
            XCTAssertThrowsError(try inquiry.verified(thread(nil,peer:11)))
        }
    }

    func testPrivateMeetingDetailsRequireMatchingAccountRoleAndItem() {
        let buying = entry("REQUESTED")
        let selling = entry("ACCEPTED",selling:true)
        XCTAssertTrue(buying.belongs(to:10,item:418))
        XCTAssertTrue(selling.belongs(to:9))
        XCTAssertFalse(buying.belongs(to:10,item:417))
        XCTAssertFalse(buying.belongs(to:9))
        XCTAssertFalse(selling.belongs(to:10))
        XCTAssertFalse(selling.belongs(to:nil))
        XCTAssertFalse(selling.belongs(to:28,item:418))
    }

    func testOnlyCurrentNegotiationCanReplaceTheProductAction() {
        XCTAssertNil(item("LISTED",mine:true).meetingLookup)
        XCTAssertNil(item("OFFLINE").meetingLookup)
        XCTAssertTrue(item("LISTED").matchesMeeting(entry("REQUESTED")))
        XCTAssertFalse(item("RESERVED").matchesMeeting(entry("REQUESTED")))
        XCTAssertFalse(item("RESERVED").matchesMeeting(entry("ACCEPTED",item:417)))
        XCTAssertFalse(item("RESERVED").matchesMeeting(entry("ACCEPTED",selling:true)))
        XCTAssertTrue(item("RESERVED",mine:true).matchesMeeting(entry("ACCEPTED",selling:true)))
        XCTAssertTrue(item("SOLD").matchesMeeting(entry("COMPLETED")))
        XCTAssertFalse(item("SOLD").matchesMeeting(entry("COMPLETED",received:true)))
    }

    func testCounterofferUsesActualPriceAndOriginalClock() throws {
        let offer = entry("REQUESTED")
        let date = try XCTUnwrap(ActivityTime.parse(instant))
        XCTAssertTrue(offer.needsReply)
        XCTAssertTrue(offer.meetingSummary.contains("¥420"))
        XCTAssertFalse(offer.meetingSummary.contains("¥460"))
        XCTAssertTrue(offer.meetingSummary.contains("12:30"))
        XCTAssertFalse(offer.changesProposal(price:42000,date:date.addingTimeInterval(0.3),location:" 图书馆东门 "))
        XCTAssertTrue(offer.changesProposal(price:0,date:date,location:"图书馆东门"))
        XCTAssertTrue(offer.changesProposal(price:42000,date:date.addingTimeInterval(60),location:"图书馆东门"))
        XCTAssertTrue(offer.proposalExpired(at:date))
        XCTAssertFalse(entry("ACCEPTED").proposalExpired(at:date.addingTimeInterval(7200)))
    }

    func testSellerListingActionsFinishAtSoldAndReleaseLegacyHolds() {
        for (status, allowed) in [
            ("LISTED", ["OFFLINE", "SOLD", "DELETE"]), ("OFFLINE", ["LISTED", "SOLD", "DELETE"]),
            ("RESERVED", ["LISTED", "SOLD"]), ("SOLD", ["DELETE"]), ("REMOVED", [])
        ] {
            let listing = item(status, mine:true)
            for target in ["LISTED", "OFFLINE", "SOLD", "RESERVED", "DELETE", "ACCEPTED"] {
                XCTAssertEqual(listing.canManageListing(as:9, target:target), allowed.contains(target))
                XCTAssertFalse(listing.canManageListing(as:10, target:target))
                XCTAssertFalse(item(status).canManageListing(as:9, target:target))
                XCTAssertFalse(item(status, mine:true, version:0).canManageListing(as:9, target:target))
            }
        }
        XCTAssertTrue(item("RESERVED", mine:true).saleNotice("LISTED").contains("结束原来的安排"))
    }

    func testDeletionHintOnlyRestrictsAndNeverReplacesTheConfirmedListing() throws {
        func returned(_ entry: MarketItem, hint: Bool) throws -> MarketItem {
            let before = try JSONEncoder().encode(entry)
            var row = try XCTUnwrap(JSONSerialization.jsonObject(with: before) as? [String:Any])
            row["canDelete"] = hint
            return try JSONDecoder().decode(MarketItem.self, from: JSONSerialization.data(withJSONObject: row))
        }
        let closed = item("SOLD", mine: true)
        XCTAssertNil(closed.canDelete)
        XCTAssertTrue(closed.permitsRemoval(of: closed, by: 9))
        let held = try returned(closed, hint: false)
        let released = try returned(closed, hint: true)
        XCTAssertFalse(held.canManageListing(as: 9, target: "DELETE"))
        XCTAssertFalse(held.permitsRemoval(of: closed, by: 9))
        XCTAssertFalse(released.permitsRemoval(of: held, by: 9))
        XCTAssertTrue(released.permitsRemoval(of: closed, by: 9))
        XCTAssertFalse(released.permitsRemoval(of: closed, by: 10))
        XCTAssertFalse(released.permitsRemoval(of: item("SOLD", mine: true, version: 4), by: 9))
        XCTAssertFalse(released.permitsRemoval(of: item("SOLD", mine: true, id: 7), by: 9))
        XCTAssertFalse(released.permitsRemoval(of: item("LISTED", mine: true), by: 9))
        for value in [item("SOLD"), item("RESERVED",mine:true), item("REMOVED",mine:true)] {
            XCTAssertFalse(try returned(value, hint:true).canManageListing(as: 9, target:"DELETE"))
        }
    }

    func testEditAndStatusEffectsAreDistinct() {
        XCTAssertTrue(item("LISTED").editNotice(price:46000).contains("更新后的物品信息"))
        XCTAssertTrue(item("LISTED").editNotice(price:0).contains("免费送"))
        XCTAssertTrue(item("OFFLINE").editNotice(price:45000).contains("仍为下架"))
        XCTAssertTrue(item("RESERVED").saleNotice("SOLD").contains("不能重新上架"))
        XCTAssertTrue(item("RESERVED").saleNotice("LISTED").contains("重新上架"))
        XCTAssertEqual(item("RESERVED").stateName, "暂不在售")
        XCTAssertTrue(item("LISTED").saleNotice("OFFLINE").contains("重新上架"))
        for state in ["LISTED", "OFFLINE", "SOLD", "RESERVED"] {
            let value = item(state)
            let prompts = ["LISTED", "OFFLINE", "SOLD", "DELETE"].map { value.saleNotice($0) } + [value.editNotice(price:0)]
            for message in prompts {
                XCTAssertFalse(["面交", "预约", "收货", "预留", "买家确认"].contains(where: { message.contains($0) }))
            }
        }
    }

    func testOnlyGenuineDiscountsAndAgreementsUseSaleLabels() {
        XCTAssertNil(item("LISTED",original:nil).discountedFrom)
        XCTAssertNil(item("LISTED",original:45999).discountedFrom)
        XCTAssertNil(item("LISTED",original:46000).discountedFrom)
        XCTAssertEqual(item("LISTED",original:46001).discountedFrom,46001)
        XCTAssertEqual(item("LISTED",price:0).discountedFrom,89000)
        for (status, label) in ["REQUESTED":"提议价","DECLINED":"提议价","ACCEPTED":"面交价",
                                "COMPLETED":"面交价","CANCELLED":"当时报价","UNKNOWN":"当时报价"] {
            XCTAssertEqual(entry(status).priceLabel,label)
            XCTAssertTrue(entry(status).meetingSummary.hasPrefix(label + " ¥420"))
        }
    }

    func testOnlyConfirmedUnsaveOfClosedItemRequiresNewReadAndDefinitiveDenialExits() {
        let off = PostSignalValue(false,0)
        for state in ["OFFLINE","SOLD"] {
            let row = item(state)
            XCTAssertTrue(row.needsAccessCheck(after:.listing(418),value:off))
            XCTAssertFalse(row.needsAccessCheck(after:.listing(418),value:PostSignalValue(true,1)))
            XCTAssertFalse(row.needsAccessCheck(after:.listing(317),value:off))
            XCTAssertFalse(row.needsAccessCheck(after:.fileSave(20,418),value:off))
            XCTAssertFalse(item(state,mine:true).needsAccessCheck(after:.listing(418),value:off))
        }
        for state in ["LISTED","RESERVED"] {
            XCTAssertFalse(item(state).needsAccessCheck(after:.listing(418),value:off))
        }
        for status in [400,403,404,409,429,500] {
            let response = APIError.server(code:"SERVER",message:"",status:status)
            XCTAssertEqual(MarketItem.lostAccess(response),[403,404].contains(status))
        }
        XCTAssertFalse(MarketItem.lostAccess(URLError(.timedOut)))
        XCTAssertFalse(MarketItem.lostAccess(CancellationError()))
    }

    func testOnlyCompletedParticipantsKeepContactAfterReceipt() {
        let sold = item("SOLD"), mine = item("SOLD",mine:true)
        XCTAssertEqual(sold.meetingLookup,"buy")
        XCTAssertEqual(mine.meetingLookup,"sell")
        for received in [true,false] {
            let buyer = entry("COMPLETED",received:received), seller = entry("COMPLETED",selling:true,received:received)
            XCTAssertTrue(sold.completedDeal(buyer,viewer:10))
            XCTAssertTrue(mine.completedDeal(seller,viewer:9))
            XCTAssertFalse(sold.completedDeal(buyer,viewer:11))
            XCTAssertFalse(sold.completedDeal(seller,viewer:9))
            XCTAssertEqual(buyer.canReceive,!received)
            XCTAssertFalse(seller.canReceive)
            XCTAssertEqual(mine.canDelete(viewer:9,checked:true,deal:seller),received)
            XCTAssertFalse(mine.canDelete(viewer:9,checked:false,deal:seller))
        }
        for invalid in [entry("DECLINED"),entry("CANCELLED"),entry("COMPLETED",item:99),
                        entry("COMPLETED",buyerID:9),entry("COMPLETED",listing:49000)] {
            XCTAssertFalse(sold.completedDeal(invalid,viewer:10))
        }
        XCTAssertTrue(mine.canDelete(viewer:9,checked:true,deal:nil))
        XCTAssertFalse(mine.canDelete(viewer:9,checked:false,deal:nil))
        XCTAssertFalse(mine.canDelete(viewer:10,checked:true,deal:nil))
    }

    @MainActor func testAcceptedOldOfferIsFoundAcrossShortAndEmptyPages() async throws {
        let mine = item("SOLD",mine:true)
        var visits: [String?] = []
        let found = try await mine.currentMeeting(viewer:9) { mode,cursor in
            XCTAssertEqual(mode,"sell")
            visits.append(cursor)
            if cursor == nil { return CommunityPage(items:[self.entry("DECLINED",selling:true)],nextCursor:"c1",hasMore:true,limit:20) }
            if cursor == "c1" { return CommunityPage(items:[],nextCursor:"c2",hasMore:true,limit:20) }
            return CommunityPage(items:[self.entry("COMPLETED",selling:true)],nextCursor:nil,hasMore:false,limit:20)
        }
        XCTAssertEqual(visits,[nil,"c1","c2"])
        XCTAssertEqual(found?.peer.id,10)
        XCTAssertFalse(mine.canDelete(viewer:9,checked:true,deal:found))
        let noDeal = try await item("SOLD").currentMeeting(viewer:10) { _,_ in
            CommunityPage(items:[self.entry("DECLINED")],nextCursor:nil,hasMore:false,limit:20)
        }
        XCTAssertNil(noDeal)
    }

    @MainActor func testRejectMismatchedOrAmbiguousMeetingResponses() async throws {
        let done = entry("COMPLETED",selling:true)
        for rows in [[done,done],[entry("COMPLETED")],[entry("COMPLETED",selling:true,listing:50000)],[]] {
            do {
                _ = try await item("SOLD",mine:true).currentMeeting(viewer:9) { _,_ in
                    CommunityPage(items:rows,nextCursor:"cycle",hasMore:true,limit:20)
                }
                XCTFail("Invalid response should not enable contact or deletion")
            } catch let err as URLError { XCTAssertEqual(err.code,.cannotParseResponse) }
        }
    }

    func testReceiptAndThanksUseOnlyTheAuthenticatedHistoricalMeeting() {
        let pending = entry("COMPLETED"), received = entry("COMPLETED",received:true)
        XCTAssertTrue(received.confirms(pending,viewer:10,action:"RECEIVE"))
        XCTAssertFalse(received.confirms(pending,viewer:9,action:"RECEIVE"))
        XCTAssertFalse(received.confirms(entry("COMPLETED",item:44),viewer:10,action:"RECEIVE"))
        XCTAssertFalse(received.confirms(entry("DECLINED"),viewer:10,action:"RECEIVE"))
        XCTAssertFalse(received.confirms(received,viewer:10,action:"RECEIVE"))
        for selling in [true,false] {
            let viewer: Int64 = selling ? 9 : 10
            let deal = entry("COMPLETED",selling:selling,received:true)
            let thanks = entry("COMPLETED",selling:selling,received:true,thanks:"沟通愉快")
            XCTAssertTrue(deal.canThank)
            XCTAssertFalse(thanks.canThank)
            XCTAssertTrue(thanks.confirms(deal,viewer:viewer,action:"沟通愉快"))
            XCTAssertFalse(thanks.confirms(deal,viewer:viewer,action:"乐于分享"))
            XCTAssertFalse(thanks.confirms(entry("COMPLETED",selling:selling),viewer:viewer,action:"沟通愉快"))
        }
    }

    func testPosterRequiresCurrentPublicListingAndSameCover() throws {
        for state in ["RESERVED","OFFLINE","SOLD","DELETED","REMOVED"] {
            XCTAssertNil(MarketPoster(item(state,photo:77)))
        }
        XCTAssertNil(MarketPoster(item("LISTED")))
        XCTAssertNil(MarketPoster(item("LISTED",photo:0)))
        let listing = item("LISTED",photo:77)
        let poster = try XCTUnwrap(MarketPoster(listing))
        XCTAssertTrue(poster.permits(listing,viewer:10))
        XCTAssertFalse(poster.permits(listing,viewer:9))
        XCTAssertFalse(poster.permits(item("LISTED",photo:77,version:6),viewer:10))
        XCTAssertFalse(poster.permits(item("LISTED",photo:78),viewer:10))
        XCTAssertFalse(poster.permits(item("LISTED",price:46999,photo:77),viewer:10))
    }

    @MainActor func testPosterNeverReleasesPhotoAfterCancellationOrRevocation() async throws {
        let listing = item("LISTED",photo:77), sold = item("SOLD",photo:77)
        let poster = try XCTUnwrap(MarketPoster(listing))
        for scenario in ["valid","withdrawn","changed","cancel","decode"] {
            var active = true, reads = 0, photos = 0
            do {
                let image = try await poster.preview(viewer:10,active:{active},read:{ id in
                    reads += 1
                    XCTAssertEqual(id,418)
                    if scenario == "withdrawn" || (scenario == "changed" && reads == 2) { return sold }
                    return listing
                },image:{ id in
                    photos += 1
                    XCTAssertEqual(id,77)
                    if scenario == "cancel" { active = false }
                    if scenario == "decode" { throw URLError(.cannotDecodeContentData) }
                    return Data([1,2])
                })
                XCTAssertEqual(scenario,"valid")
                XCTAssertEqual(image,Data([1,2]))
            } catch is CancellationError { XCTAssertEqual(scenario,"cancel") }
            catch let error as URLError {
                XCTAssertTrue(["withdrawn","changed","decode"].contains(scenario))
                XCTAssertEqual(error.code,scenario == "decode" ? .cannotDecodeContentData : .resourceUnavailable)
            }
            XCTAssertEqual(reads,["valid","changed"].contains(scenario) ? 2 : 1)
            XCTAssertEqual(photos,scenario == "withdrawn" ? 0 : 1)
        }
    }
}
