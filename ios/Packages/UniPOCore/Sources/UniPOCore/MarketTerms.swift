import Foundation

/// A poster can only use the first photograph of this exact public listing.
/// The media URL is intentionally absent. Protected reads use the numeric ID.
public struct MarketPoster: Equatable, Sendable {
    public let itemID, photoID: Int64
    public let sellerUID: String
    private let sellerID: Int64
    private let mine: Bool
    private let version, price: Int
    private let title, handover: String

    public init?(_ item: MarketItem) {
        guard item.status == "LISTED", item.id > 0, item.seller.id > 0, item.version > 0,
              let cover = item.photos.first, cover.id > 0 else { return nil }
        itemID = item.id
        photoID = cover.id
        sellerUID = item.seller.uid
        sellerID = item.seller.id
        mine = item.mine
        version = item.version
        price = item.priceCents
        title = item.title
        handover = item.handover
    }

    public func permits(_ current: MarketItem, viewer: Int64) -> Bool {
        viewer > 0 && mine == (sellerID == viewer) && MarketPoster(current) == self
    }

    /// Check both sides of the download. A successful media response alone is
    /// insufficient because a buyer might still be allowed to read a sold item.
    @MainActor public func preview<Photo>(viewer: Int64, active: () -> Bool,
            read: (Int64) async throws -> MarketItem, image: (Int64) async throws -> Photo) async throws -> Photo {
        guard active(), !Task.isCancelled else { throw CancellationError() }
        let initial = try await read(itemID)
        guard active(), !Task.isCancelled else { throw CancellationError() }
        guard permits(initial,viewer:viewer) else { throw URLError(.resourceUnavailable) }
        let result = try await image(photoID)
        guard active(), !Task.isCancelled else { throw CancellationError() }
        let latest = try await read(itemID)
        guard active(), !Task.isCancelled else { throw CancellationError() }
        guard permits(latest,viewer:viewer) else { throw URLError(.resourceUnavailable) }
        return result
    }
}

public extension MarketItem {
    func needsAccessCheck(after mark: CommunityMark, value: PostSignalValue) -> Bool {
        !mine && !active && mark == saveMark && !value.on
    }

    /// A failed network read does not establish that a buyer lost access.
    static func lostAccess(_ issue: Error) -> Bool {
        guard case APIError.server(_,_,let status) = issue else { return false }
        return status == 403 || status == 404
    }

    var discountedFrom: Int? {
        guard let originalPriceCents, originalPriceCents > priceCents, priceCents >= 0 else { return nil }
        return originalPriceCents
    }

    /// A reservation can belong to another buyer. Only entries returned for this
    /// account, item and role may replace the standard product actions.
    var meetingLookup: String? {
        switch status {
        case "LISTED" where !mine, "RESERVED": return "active"
        case "SOLD": return mine ? "sell" : "buy"
        default: return nil
        }
    }

    func matchesMeeting(_ value: MarketMeeting) -> Bool {
        guard value.itemId == id, value.selling == mine, value.seller.id == seller.id,
              value.listingCents == priceCents, meetingLookup != nil else { return false }
        switch status {
        case "LISTED": return value.status == "REQUESTED"
        case "RESERVED": return value.status == "ACCEPTED"
        case "SOLD": return value.canReceive
        default: return false
        }
    }

    /// A completed deal outlives the receipt task. A favorite alone grants no contact.
    func completedDeal(_ value: MarketMeeting, viewer: Int64?) -> Bool {
        status == "SOLD" && value.status == "COMPLETED" && value.selling == mine &&
            value.seller.id == seller.id && value.seller.uid == seller.uid &&
            value.listingCents == priceCents && value.belongs(to:viewer,item:id)
    }

    /// Sellers can receive more than a page of proposals before accepting an earlier one.
    /// An empty page can still have a cursor when blocked people were filtered out.
    @MainActor func currentMeeting(viewer: Int64, fetch: (String, String?) async throws -> CommunityPage<MarketMeeting>) async throws -> MarketMeeting? {
        guard let mode = meetingLookup else { return nil }
        guard viewer > 0, mine == (viewer == seller.id) else { throw URLError(.cannotParseResponse) }
        var cursor: String?
        var visited = Set<String>()
        repeat {
            try Task.checkCancellation()
            let page = try await fetch(mode,cursor)
            try Task.checkCancellation()
            var candidate: MarketMeeting?
            for row in page.items {
                guard row.belongs(to:viewer,item:id), row.selling == mine,
                      row.seller.id == seller.id, row.seller.uid == seller.uid else { throw URLError(.cannotParseResponse) }
                if status == "SOLD" {
                    guard row.status == "COMPLETED" else { continue }
                    guard completedDeal(row,viewer:viewer) else { throw URLError(.cannotParseResponse) }
                } else if !matchesMeeting(row) { continue }
                guard candidate == nil else { throw URLError(.cannotParseResponse) }
                candidate = row
            }
            if let candidate { return candidate }
            guard page.hasMore else { return nil }
            guard let next = page.nextCursor, !next.isEmpty, visited.insert(next).inserted else {
                throw URLError(.cannotParseResponse)
            }
            cursor = next
        } while true
    }

    func canDelete(viewer: Int64?, checked: Bool, deal: MarketMeeting?) -> Bool {
        guard mine, seller.id == viewer, seller.id > 0, canDelete != false else { return false }
        if editable { return true }
        guard status == "SOLD", checked else { return false }
        guard let deal else { return true } // Marked sold without a campus handover.
        return completedDeal(deal,viewer:viewer) && deal.receivedAt != nil
    }

    func editNotice(price: Int) -> String {
        let changed = price == priceCents ? "" : "售价将从 \(CampusMoney.price(priceCents)) 改为 \(CampusMoney.price(price))。"
        return changed + (status == "OFFLINE" ? "保存后仍为下架状态，重新上架后才会展示。" : "保存后，其他同学会看到更新后的物品信息。")
    }

    /// A legacy hold can be released with an explicit seller action. It never
    /// authorizes a new buyer inquiry or enables a new reservation.
    func canManageListing(as viewer: Int64?, target: String) -> Bool {
        guard mine, id > 0, version > 0, seller.id > 0, seller.id == viewer else { return false }
        switch target {
        case "LISTED": return status == "OFFLINE" || status == "RESERVED"
        case "OFFLINE": return status == "LISTED"
        case "SOLD": return status == "LISTED" || status == "OFFLINE" || status == "RESERVED"
        case "DELETE": return canDelete != false && (editable || status == "SOLD")
        default: return false
        }
    }

    func permitsRemoval(of confirmed: MarketItem, by viewer: Int64?) -> Bool {
        id == confirmed.id && version == confirmed.version && status == confirmed.status &&
        confirmed.canManageListing(as: viewer, target: "DELETE") && canManageListing(as: viewer, target: "DELETE")
    }

    func saleNotice(_ target: String) -> String {
        if status == "RESERVED" && target == "LISTED" {
            return "重新上架「\(title)」会结束原来的安排，让其他同学看到这件闲置。"
        }
        switch target {
        case "LISTED": return "重新上架「\(title)」，让其他同学看到这件闲置？"
        case "DELETE": return "删除「\(title)」后无法找回。"
        case "OFFLINE": return "下架「\(title)」后，其他同学将无法在市场中看到它。你可以随时重新上架。"
        case "SOLD": return "确认「\(title)」已售出？标记后不能重新上架。"
        default: return "确认修改「\(title)」的状态？"
        }
    }
}

public extension MarketMeeting {
    /// A seller may have several offers. A product filter alone is not proof
    /// that the row belongs to this viewer or that the displayed role is valid.
    func belongs(to viewer: Int64?, item: Int64? = nil) -> Bool {
        guard let viewer, viewer > 0, id > 0, itemId > 0, item == nil || item == itemId,
              buyer.id > 0, seller.id > 0, buyer.id != seller.id, revision >= 0,
              priceCents >= 0, priceCents <= listingCents, ActivityTime.parse(meetAt) != nil,
              !place.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              receivedAt.map({ ActivityTime.parse($0) != nil }) ?? true else { return false }
        return (selling ? seller.id : buyer.id) == viewer
    }

    var canReceive: Bool { !selling && status == "COMPLETED" && receivedAt == nil }
    var canThank: Bool { status == "COMPLETED" && receivedAt != nil && myThanks == nil }
    static var thanks: [String] { ["守约准时", "沟通愉快", "认真负责", "乐于分享"] }

    func confirms(_ previous: MarketMeeting, viewer: Int64?, action: String) -> Bool {
        guard belongs(to:viewer,item:previous.itemId), id == previous.id,
              selling == previous.selling, buyer.id == previous.buyer.id, seller.id == previous.seller.id,
              revision == previous.revision, priceCents == previous.priceCents, listingCents == previous.listingCents,
              place == previous.place, ActivityTime.parse(meetAt) == ActivityTime.parse(previous.meetAt) else { return false }
        switch action {
        case "ACCEPT": return previous.needsReply && status == "ACCEPTED"
        case "DECLINE": return previous.needsReply && status == "DECLINED"
        case "CANCEL": return previous.pending && status == "CANCELLED"
        case "RECEIVE": return previous.canReceive && status == "COMPLETED" && receivedAt != nil
        default: return previous.canThank && Self.thanks.contains(action) && status == "COMPLETED" && receivedAt != nil && myThanks == action
        }
    }

    var timeLabel: String {
        guard let date = ActivityTime.parse(meetAt) else { return meetAt }
        let formatter = DateFormatter()
        formatter.timeZone = ActivityTime.zone
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 E HH:mm"
        return formatter.string(from: date)
    }

    var priceLabel: String {
        switch status {
        case "REQUESTED", "DECLINED": return "提议价"
        case "ACCEPTED", "COMPLETED": return "面交价"
        default: return "当时报价"
        }
    }

    var meetingSummary: String {
        "\(priceLabel) \(CampusMoney.price(priceCents))  ·  \(timeLabel)  ·  \(place)"
    }

    func proposalExpired(at now: Date) -> Bool {
        status == "REQUESTED" && (ActivityTime.parse(meetAt) ?? .distantPast) <= now
    }

    func changesProposal(price: Int, date: Date, location: String) -> Bool {
        if price != priceCents || place != location.trimmingCharacters(in: .whitespacesAndNewlines) { return true }
        guard let original = ActivityTime.parse(meetAt) else { return true }
        return floor(original.timeIntervalSince1970) != floor(date.timeIntervalSince1970)
    }
}
