import Foundation
import UniPOCore

/// The seller manages the listing. Conversations carry the item as their
/// first message's removable source and never change its availability.
enum ListingChange: String {
    case relist = "LISTED"
    case takeDown = "OFFLINE"
    case sell = "SOLD"
    case delete = "DELETE"

    var label: String {
        switch self {
        case .relist: return "重新上架"
        case .takeDown: return "下架"
        case .sell: return "标记售出"
        case .delete: return "删除物品"
        }
    }

    func prompt(for item: MarketItem) -> String {
        item.saleNotice(rawValue)
    }

    func allowed(for item: MarketItem, viewer: Int64?) -> Bool {
        guard item.mine, item.id > 0, item.version > 0, item.seller.id > 0, item.seller.id == viewer else { return false }
        switch self {
        case .relist: return item.status == "OFFLINE"
        case .takeDown: return item.active
        case .sell: return item.active || item.status == "OFFLINE"
        case .delete: return item.editable || item.status == "SOLD"
        }
    }
}

extension MarketDraft {
    /// Older API versions require a location. A broad campus label lets the
    /// seller omit an address without losing the location in an existing draft.
    var listingDetails: MarketDraft {
        var result = self
        if result.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.location = "校内"
        }
        return result
    }
}
