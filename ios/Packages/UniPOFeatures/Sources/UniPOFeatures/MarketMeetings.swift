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
        item.canManageListing(as: viewer, target: rawValue)
    }
}
