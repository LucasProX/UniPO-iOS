/// A menu may outlive its row index while another image finishes importing.
/// Resolve the stable identifier at execution time. A missing or ambiguous
/// target is a no-op, so an old action can never add a removed photo back.
public enum PhotoListEdit: Sendable {
    case cover, earlier, later, remove

    @discardableResult
    public func apply<Item: Identifiable>(to items: inout [Item], id: Item.ID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items.lastIndex(where: { $0.id == id }) == index else { return false }
        switch self {
        case .cover:
            guard index > 0 else { return false }
            let current = items.remove(at: index)
            items.insert(current, at: 0)
        case .earlier:
            guard index > 0 else { return false }
            items.swapAt(index, index - 1)
        case .later:
            guard index + 1 < items.count else { return false }
            items.swapAt(index, index + 1)
        case .remove:
            items.remove(at: index)
        }
        return true
    }
}
